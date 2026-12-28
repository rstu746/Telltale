import 'dart:async';
import 'dart:io';

import 'package:advice_log/main.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/pages/chat/chat_page.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/entry_change.dart';
import 'package:advice_log/pages/chat/widgets/entry_edit_sheet.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../health/fake_health_source.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('healthlog_receipt');
    await Database.initForTesting(dir.path);
    await getIt.reset();
    registerServices();
    getIt.unregister<HealthSource>();
    getIt.registerLazySingleton<HealthSource>(
      () => FakeSource(const [], available: false),
    );
  });

  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
  }

  void phone(WidgetTester tester, {double textScale = 1}) {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  Widget localized(Widget child) => EasyLocalization(
    path: 'assets/translations',
    supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
    fallbackLocale: const Locale('en', 'GB'),
    startLocale: const Locale('en', 'GB'),
    useOnlyLangCode: true,
    child: child,
  );

  /// The app on a phone, with [text] logged, open on that entry. Nothing
  /// is tapped that stores something: the chat's own writes would run in
  /// the test's fake time.
  Future<String> openEntry(
    WidgetTester tester,
    String text, {
    double textScale = 1,
  }) async {
    phone(tester, textScale: textScale);
    late String id;
    await tester.runAsync(() async {
      await getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Chloe', onboardingComplete: true),
      );
      final turn = await getIt<ChatRepository>().sendMessage(
        content: text,
        languageCode: 'en',
      );
      id = turn.chat.id;
      await tester.pumpWidget(localized(const MainApp()));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .pushNamed(Routes.chat.path, arguments: ChatPageArgs(chatId: id));
    await settle(tester);
    return id;
  }

  testWidgets('another day for an entry, from its own words', (tester) async {
    final id = await openEntry(tester, 'Headache since this morning');
    expect(find.byKey(const Key('edit_entry')), findsOneWidget);
    // The page's own writes would run in the test's fake time: what the
    // sheet hands back is stored here, as the page does (ChatBloc).
    EntryEdit? edit;
    unawaited(
      showEntryEdit(
        tester.element(find.byKey(const Key('edit_entry'))),
        chat: Database.getChatById(id)!,
      ).then((e) => edit = e),
    );
    await tester.pumpAndSettle();
    final save = find.byKey(const Key('edit_save'));
    // Nothing changed: nothing to save.
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.tap(find.byKey(const Key('edit_day')));
    await tester.pumpAndSettle();
    final picker = tester.widget<CalendarDatePicker>(
      find.byType(CalendarDatePicker),
    );
    final today = Days.start(DateTime.now());
    expect(picker.lastDate, today);
    expect(picker.firstDate, Days.add(today, -EntryMove.daysBack));
    picker.onDateChanged(Days.add(today, -3));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(Days.start(edit!.at!), Days.add(today, -3));
    await tester.runAsync(
      () => getIt<ChatRepository>().changeEntry(id, at: edit!.at!),
    );
    tester
        .state<NavigatorState>(find.byType(Navigator).first)
        .pushReplacementNamed(
          Routes.chat.path,
          arguments: ChatPageArgs(chatId: id),
        );
    await settle(tester);
    expect(find.text('“Headache since this morning”'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.textContaining(
          DateFormat('EEEE d MMMM').format(edit!.at!),
        ),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a time still to come cannot be saved', (tester) async {
    final now = DateTime.now();
    final id = await openEntry(tester, 'Headache since this morning');
    final later = Database.getChatById(
      id,
    )!.copyWith(createdAt: now.add(const Duration(hours: 2)));
    final context = tester.element(find.byKey(const Key('edit_entry')));
    unawaited(showEntryEdit(context, chat: later));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('edit_to_come')), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byKey(const Key('edit_save'))).onPressed,
      isNull,
    );
  });

  testWidgets('the words can be corrected, not emptied', (tester) async {
    final id = await openEntry(tester, 'Headache since this morning');
    EntryEdit? edit;
    unawaited(
      showEntryEdit(
        tester.element(find.byKey(const Key('edit_entry'))),
        chat: Database.getChatById(id)!,
        words: 'Headache since this morning',
      ).then((e) => edit = e),
    );
    await tester.pumpAndSettle();
    final field = find.byKey(const Key('edit_words'));
    final save = find.byKey(const Key('edit_save'));
    await tester.enterText(field, ' ');
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    await tester.enterText(field, 'Sore knee since this morning');
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(edit!.at, isNull);
    expect(edit!.words, 'Sore knee since this morning');
  });
}
