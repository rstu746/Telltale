import 'dart:io';

import 'package:advice_log/main.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/pages/chat/chat_page.dart';
import 'package:advice_log/pages/chat/widgets/entry_pieces_view.dart';
import 'package:advice_log/pages/chat/widgets/receipt_card.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/entry_receipt.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../health/fake_health_source.dart';

const _chloe =
    'here we go. menstrual migraine, throbbing both sides 8/10, vomited once';

/// The complaints every screen counts for the entries, as Patterns and
/// the reports read them.
Set<String> _counted() => {
  for (final c in Database.getAllChats())
    for (final k in ComplaintCounts.entryKeys(c, label: (t) => t.tag)) k.key,
};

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

  /// Only the receipt of an entry logged with [text]. What is tapped on
  /// it is kept, and [_Receipt.apply] stores it the way the chat does.
  Future<_Receipt> receiptOf(
    WidgetTester tester,
    String text, {
    List<Topic> guesses = const [],
  }) async {
    phone(tester);
    final h = _Receipt();
    await tester.runAsync(() async {
      final turn = await getIt<ChatRepository>().sendMessage(
        content: text,
        languageCode: 'en',
      );
      h.id = turn.chat.id;
      if (guesses.isNotEmpty) {
        await Database.updateChat(
          Database.getChatById(h.id)!.copyWith(guessTopics: guesses),
        );
      }
      await tester.pumpWidget(
        localized(
          Builder(
            builder: (context) => MaterialApp(
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
              home: Scaffold(
                body: SingleChildScrollView(
                  child: ValueListenableBuilder<int>(
                    valueListenable: h.version,
                    builder: (context, _, _) => h.card(context),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    return h;
  }

  Finder chip(String text) => find.descendant(
    of: find.byType(ReceiptChip),
    matching: find.textContaining(text),
  );

  testWidgets("Chloe's 4 Dec line: a receipt, not a reply", (tester) async {
    final id = await openEntry(tester, _chloe);
    expect(find.text('“$_chloe”'), findsOneWidget);
    expect(find.byKey(const Key('entry_saved')), findsOneWidget);
    // The complaint, and how bad as its own piece to change.
    expect(chip('Migraine · new'), findsOneWidget);
    expect(find.textContaining('Bad · 8', findRichText: true), findsOneWidget);
    expect(chip('Vomiting'), findsOneWidget);
    expect(chip('Period day'), findsOneWidget);
    expect(find.text('Self-care info'), findsNothing);
    expect(find.text('When to get help'), findsOneWidget);
    // Severity was given: nothing to add.
    expect(find.text('Add severity'), findsNothing);
    expect(find.textContaining('How bad?', findRichText: true), findsNothing);
    // 8/10: no tips, only when to see the GP and the notes on the Visit
    // tab.
    final full = Database.getMessagesForChat(
      id,
    ).lastWhere((m) => !m.isByUser).content;
    expect(full, contains('visit'));
    expect(full, isNot(contains('medicine')));
    expect(full, isNot(contains('tips')));
  });

  testWidgets('opened again: starts with the own words, one rule, one add', (
    tester,
  ) async {
    await openEntry(
      tester,
      'Headache and sore knee since this morning, blood pressure 132/84. '
      'Slept badly, drank little water, walked 30 minutes and took ibuprofen',
    );
    // At the top, though the entry is longer than the screen.
    final words = find.byKey(const Key('entry_words'));
    final bar = tester.getBottomLeft(find.byType(AppBar)).dy;
    expect(tester.getTopLeft(words).dy, inInclusiveRange(bar, bar + 40));
    expect(find.textContaining('“Headache and sore knee'), findsOneWidget);
    // The day and time on top, nothing to categorise.
    final now = DateTime.now();
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.textContaining(DateFormat('EEEE d MMMM').format(now)),
      ),
      findsOneWidget,
    );
    expect(find.text('Check category'), findsNothing);
    expect(find.text('Tap anything to change it.'), findsOneWidget);
    for (final gone in ['Looks right', 'Fix', 'Add something I missed']) {
      expect(find.text(gone, skipOffstage: false), findsNothing);
    }
    expect(find.byType(AddPieceChip, skipOffstage: false), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('entry_saved')),
        matching: find.byIcon(Icons.close),
      ),
      findsNothing,
    );
    expect(find.text('When to get help', skipOffstage: false), findsOneWidget);
    // The one "Add" has everything, per complaint and for the entry.
    await tester.ensureVisible(find.byKey(const Key('entry_add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('entry_add')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Add to this entry'), findsOneWidget);
    for (final kind in ['complaint', 'medicine', 'activity', 'reading']) {
      expect(find.byKey(Key('add_$kind:')), findsOneWidget);
    }
  });

  testWidgets('right after saving: the receipt with "Looks right" stays', (
    tester,
  ) async {
    final h = await receiptOf(tester, 'Bad headache today');
    expect(h.id, isNotEmpty);
    expect(find.textContaining('Logged – '), findsOneWidget);
    expect(find.text('Looks right'), findsOneWidget);
    expect(find.text('Fix'), findsOneWidget);
    expect(find.text('Add something I missed'), findsOneWidget);
    expect(find.text('When to get help'), findsOneWidget);
  });

  testWidgets('what the user does not have is visibly not logged', (
    tester,
  ) async {
    await openEntry(tester, 'Bad headache today, no chest pain or dizziness');
    expect(
      find.text(
        "Not logged: chest pain, dizziness (you said you don't have them)",
      ),
      findsOneWidget,
    );
    expect(chip('Dizziness'), findsNothing);
    // The missing severity, asked as an empty piece.
    expect(find.textContaining('How bad?', findRichText: true), findsOneWidget);
  });

  testWidgets('"Add severity" asks once, and the chip shows it', (
    tester,
  ) async {
    final h = await receiptOf(tester, 'Bad headache today');
    await tester.tap(find.text('Add severity'));
    await settle(tester);
    // Only the severity: no renaming in this sheet.
    expect(find.text('Call it something else'), findsNothing);
    await tester.tap(find.byKey(const Key('severity_7')));
    await tester.tap(find.byKey(const Key('receipt_save')));
    await settle(tester);
    await h.apply(tester);
    expect(chip('Headache · 7/10'), findsOneWidget);
    expect(find.text('Add severity'), findsNothing);
  });

  testWidgets('a dotted guess counts nowhere until it is tapped', (
    tester,
  ) async {
    const guess = Topic(HealthDomain.headache, 'Dizziness');
    final h = await receiptOf(
      tester,
      'Headache after a long day',
      guesses: [guess],
    );
    expect(chip('Not sure: dizziness?'), findsOneWidget);
    expect(find.textContaining("Until then it isn't counted"), findsOneWidget);
    expect(_counted(), {'headache'});
    await tester.tap(chip('Not sure: dizziness?'));
    await settle(tester);
    await tester.tap(find.text('Yes, keep it'));
    await settle(tester);
    await h.apply(tester);
    expect(chip('Not sure: dizziness?'), findsNothing);
    expect(chip('Dizziness'), findsOneWidget);
    expect(_counted(), {'headache', 'dizziness'});
  });

  testWidgets('a correction on the receipt changes every count', (
    tester,
  ) async {
    final h = await receiptOf(tester, 'Stomach cramps again today');
    expect(_counted(), contains('digestive'));
    await tester.tap(chip('Stomach'));
    await settle(tester);
    await tester.tap(find.text('Call it something else'));
    await settle(tester);
    await tester.enterText(
      find.byKey(const Key('receipt_rename')),
      'Period cramps',
    );
    await tester.ensureVisible(find.text('Pain'));
    await tester.tap(find.text('Pain'));
    await tester.ensureVisible(find.byKey(const Key('receipt_remember')));
    await tester.tap(find.byKey(const Key('receipt_remember')));
    await settle(tester);
    await tester.enterText(
      find.byKey(const Key('receipt_phrase')),
      'stomach cramps',
    );
    await tester.ensureVisible(find.byKey(const Key('receipt_save')));
    await tester.tap(find.byKey(const Key('receipt_save')));
    await settle(tester);
    await h.apply(tester);
    expect(chip('Period cramps'), findsOneWidget);
    // The journal, Patterns and the reports count from the same entry.
    expect(_counted(), isNot(contains('digestive')));
    expect(_counted(), contains(ComplaintCounts.periodCrampsKey));
    // And the next entry in the same words is read the user's way.
    late Set<String> next;
    await tester.runAsync(() async {
      final turn = await getIt<ChatRepository>().sendMessage(
        content: 'Stomach cramps this morning',
        languageCode: 'en',
      );
      next = {for (final t in turn.chat.chat.topics) t.tag};
    });
    expect(next, contains('Period cramps'));
  });

  testWidgets('large text at twice the size: chips grow, nothing overflows', (
    tester,
  ) async {
    await openEntry(tester, _chloe, textScale: 2);
    expect(find.byKey(const Key('entry_saved')), findsOneWidget);
    expect(tester.takeException(), isNull);
    final migraine = chip('Migraine');
    await tester.ensureVisible(migraine);
    await tester.pumpAndSettle();
    final size = tester.getSize(
      find.ancestor(of: migraine, matching: find.byType(ReceiptChip)),
    );
    // A large tap target that grows with the text.
    expect(size.height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });
}

/// The receipt of one entry, as the chat shows it, without the chat.
class _Receipt {
  late String id;
  final version = ValueNotifier(0);
  final List<ReceiptCorrection> changes = [];
  final List<(Topic, bool)> settled = [];

  ChatRepository get _repo => getIt<ChatRepository>();

  Widget card(BuildContext context) {
    final receipt = _repo.receiptFor(Database.getChatById(id)!);
    Future<void> correct(ReceiptItem item, {bool severityOnly = false}) async {
      final change = await showReceiptCorrection(
        context,
        item,
        severityOnly: severityOnly,
      );
      if (change != null) changes.add(change);
    }

    return ReceiptCard(
      receipt: receipt,
      languageCode: 'en',
      onItem: correct,
      onGuess: (g) async {
        final keep = await showGuessQuestion(context, g.topic!);
        if (keep != null) settled.add((g.topic!, keep));
      },
      onFollowUp: (_) => correct(receipt.complaints.first, severityOnly: true),
    );
  }

  /// Stores what was tapped, as the chat's bloc does, and shows it.
  Future<void> apply(WidgetTester tester) async {
    await tester.runAsync(() async {
      for (final c in changes) {
        await _repo.correctItem(id, c);
      }
      for (final (t, keep) in settled) {
        await _repo.settleGuess(id, t, keep: keep);
      }
    });
    changes.clear();
    settled.clear();
    version.value++;
    await tester.pumpAndSettle();
  }
}
