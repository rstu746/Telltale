import 'dart:io';

import 'package:advice_log/main.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/pages/chat/chat_page.dart';
import 'package:advice_log/pages/chat/widgets/entry_pieces_view.dart';
import 'package:advice_log/pages/chat/widgets/piece_editor.dart';
import 'package:advice_log/pages/chat/widgets/receipt_card.dart';
import 'package:advice_log/pages/write/write_sheet.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/widgets/body_map/body_map_picker.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/body_map/body_view.dart';
import 'package:advice_log/services/body_map/body_mesh.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:advice_log/services/piece_edits.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../health/fake_health_source.dart';

/// The pieces of an entry on screen: built with taps on the Write sheet,
/// and changed on the receipt after saving.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;

  final models = <BodyLayer, BodyModel>{};

  setUpAll(() async {
    // The body map's mesh, read once as the app reads its asset.
    for (final l in BodyLayer.values) {
      final m = BodyModel.parse(
        l,
        File(l.asset).readAsBytesSync().buffer.asByteData(),
      );
      BodyModel.keep(m);
      models[l] = m;
    }
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
    dir = await Directory.systemTemp.createTemp('healthlog_pieces_ui');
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

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
  }

  /// The Write sheet on its own; [onResult] gets what Save hands back.
  Future<void> openWriteSheet(
    WidgetTester tester,
    void Function(WriteResult?) onResult, {
    double textScale = 1,
  }) async {
    phone(tester, textScale: textScale);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        localized(
          Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () async {
                      onResult(
                        await showModalBottomSheet<WriteResult>(
                          context: context,
                          isScrollControlled: true,
                          builder: (_) => const WriteSheet(),
                        ),
                      );
                    },
                    child: const Text('open'),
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
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('Write: an entry built with taps alone can be saved', (
    tester,
  ) async {
    WriteResult? result;
    await openWriteSheet(tester, (r) => result = r);
    for (final i in [
      'pain',
      'mood',
      'sleep',
      'food',
      'exercise',
      'medicine',
      'reading',
    ]) {
      expect(find.byKey(Key('input_$i')), findsOneWidget);
    }
    // Nothing yet: nothing to save.
    expect(
      tester
          .widget<FilledButton>(find.byKey(const Key('write_save')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const Key('input_pain')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('complaint_headache')));
    await tester.pumpAndSettle();
    // How bad, straight after: the same control as on the receipt.
    await tester.tap(find.byKey(const Key('severity_6')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('receipt_save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Headache · Moderate 6'), findsOneWidget);
    await tester.tap(find.byKey(const Key('input_exercise')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('activity_walk')));
    await tester.tap(find.byKey(const Key('minutes_30')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('piece_save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('draft_1')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('write_save')));
    await tester.tap(find.byKey(const Key('write_save')));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.text, isEmpty);
    final edits = result!.draft.edits;
    expect(edits.whereType<AddComplaint>().single.topic.tag, 'Headache');
    expect(edits.whereType<SetSeverity>().single.value, 6);
    expect(edits.whereType<SetActivity>().single.minutes, 30);
  });

  testWidgets('Write: a tapped piece can be taken off again', (tester) async {
    WriteResult? result;
    await openWriteSheet(tester, (r) => result = r);
    await tester.tap(find.byKey(const Key('input_medicine')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('med_name')), 'Paracetamol');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('piece_save')));
    await tester.pumpAndSettle();
    expect(find.text('Paracetamol'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove Paracetamol'));
    await tester.pumpAndSettle();
    expect(find.text('Paracetamol'), findsNothing);
    await tester.enterText(find.byKey(const Key('write_text')), 'Tired');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('write_save')));
    await tester.tap(find.byKey(const Key('write_save')));
    await tester.pumpAndSettle();
    expect(result!.draft.isEmpty, isTrue);
  });

  testWidgets('Write: large text, the input chips wrap and nothing '
      'overflows', (tester) async {
    await openWriteSheet(tester, (_) {}, textScale: 2);
    expect(find.byKey(const Key('write_inputs')), findsOneWidget);
    expect(tester.takeException(), isNull);
    final size = tester.getSize(find.byKey(const Key('input_pain')));
    expect(size.height, greaterThanOrEqualTo(44));
  });

  /// Only the receipt of an entry logged with [text], with its pieces as
  /// the chat shows them. What is changed is kept and [_Pieces.apply]
  /// stores it as the chat's bloc does, with real time running.
  Future<_Pieces> receiptOf(WidgetTester tester, String text) async {
    phone(tester);
    final h = _Pieces();
    await tester.runAsync(() async {
      final turn = await getIt<ChatRepository>().sendMessage(
        content: text,
        languageCode: 'en',
      );
      h.id = turn.chat.id;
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

  /// The app with [text] logged, open on that entry.
  Future<String> openEntry(
    WidgetTester tester,
    String text, {
    double textScale = 1,
  }) async {
    phone(tester, textScale: textScale);
    late String id;
    await tester.runAsync(() async {
      await getIt<SettingsRepository>().saveProfile(
        const UserProfile(name: 'Sam', onboardingComplete: true),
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

  Finder asks() =>
      find.byWidgetPredicate((w) => w is PieceChip && w.piece.isAsk);

  testWidgets('receipt: questions are empty pieces, two at most, in the '
      'chat', (tester) async {
    await openEntry(tester, 'Headache since this morning');
    expect(find.byKey(const Key('entry_pieces')), findsOneWidget);
    expect(asks(), findsWidgets);
    expect(asks().evaluate().length, lessThanOrEqualTo(2));
    final howBad = find.textContaining('How bad?', findRichText: true);
    expect(howBad, findsOneWidget);
    // Tapping it opens the same scale as everywhere; nothing is stored
    // until Save.
    await tester.ensureVisible(howBad);
    await tester.pumpAndSettle();
    await tester.tap(howBad);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('severity_7')), findsOneWidget);
    expect(find.byKey(const Key('piece_skip')), findsOneWidget);
  });

  testWidgets('receipt: changing how bad is stored, and an asked piece '
      'can be skipped', (tester) async {
    final h = await receiptOf(tester, 'Headache since this morning');
    expect(asks().evaluate().length, inInclusiveRange(1, 2));
    await tester.tap(find.textContaining('How bad?', findRichText: true));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('severity_7')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('receipt_save')));
    await tester.pumpAndSettle();
    await h.apply(tester);
    expect(Database.getChatById(h.id)!.severity, 7);
    expect(find.textContaining('Bad · 7', findRichText: true), findsOneWidget);
    // Another question may move up, never more than two.
    expect(asks().evaluate().length, lessThanOrEqualTo(2));
    final left = asks().evaluate().length;
    if (left > 0) {
      await tester.tap(
        find.descendant(of: asks().first, matching: find.byIcon(Icons.close)),
      );
      await tester.pumpAndSettle();
      await h.apply(tester);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('receipt: a pain placed on the body map becomes knee pain, '
      'and the place shows on the piece', (tester) async {
    final h = await receiptOf(tester, 'It hurts quite a bit today');
    final where = find.textContaining('Where?', findRichText: true);
    expect(where, findsOneWidget);
    expect(asks().evaluate().length, lessThanOrEqualTo(2));
    await tester.tap(where);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('where_map')), findsOneWidget);
    // Nothing marked yet: nothing to save.
    final save = find.byKey(const Key('piece_save'));
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    Offset at(BodyCamera cam, List<double> p) {
      final canvas = find.byKey(const Key('body_map_canvas'));
      final frame = BodyFrame.build(
        models[BodyLayer.muscles]!,
        cam,
        tester.getSize(canvas),
      );
      return tester.getTopLeft(canvas) + frame.project(p).$1;
    }

    final pat = BodySpots.landmark('patella_left');
    await tester.tapAt(at(BodyCamera.whole(), [pat[0], pat[1], 0.06]));
    await tester.pumpAndSettle();
    await tester.tapAt(
      at(BodyCamera.of(BodyZone.knee, 'left', yaw: 0), [
        pat[0],
        pat[1] - 0.045,
        0.06,
      ]),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    final answer = h.edits.whereType<AnswerAsk>().single.answer;
    expect(answer.option, 'part_knee');
    expect(answer.marks.single.region, 'knee');
    await h.apply(tester);
    final chat = Database.getChatById(h.id)!;
    expect(chat.topics.map(ComplaintCounts.keyOf), contains('body:knee'));
    // The knee's own "where" piece shows the mark.
    expect(find.byType(BodyMapThumbnail), findsWidgets);
  });

  testWidgets('Write: a pain shown on the body is named by its place, '
      'with no list to go through', (tester) async {
    WriteResult? result;
    await openWriteSheet(tester, (r) => result = r);
    await tester.tap(find.byKey(const Key('input_pain')));
    await tester.pumpAndSettle();
    // Straight to the body from the first list.
    await tester.tap(find.byKey(const Key('complaint_on_body')));
    await tester.pumpAndSettle();
    expect(find.text('Where does it hurt?'), findsOneWidget);
    expect(find.byKey(const Key('where_map')), findsOneWidget);
    final save = find.byKey(const Key('piece_save'));
    expect(tester.widget<FilledButton>(save).onPressed, isNull);

    Offset at(BodyCamera cam, List<double> p) {
      final canvas = find.byKey(const Key('body_map_canvas'));
      final frame = BodyFrame.build(
        models[BodyLayer.muscles]!,
        cam,
        tester.getSize(canvas),
      );
      return tester.getTopLeft(canvas) + frame.project(p).$1;
    }

    final pat = BodySpots.landmark('patella_left');
    await tester.tapAt(at(BodyCamera.whole(), [pat[0], pat[1], 0.06]));
    await tester.pumpAndSettle();
    await tester.tapAt(
      at(BodyCamera.of(BodyZone.knee, 'left', yaw: 0), [
        pat[0],
        pat[1] - 0.045,
        0.06,
      ]),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    // Then how bad, for the knee pain.
    expect(find.text('How bad is your knee?'), findsOneWidget);
    await tester.tap(find.byKey(const Key('severity_5')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('receipt_save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Knee pain'), findsWidgets);
    await tester.ensureVisible(find.byKey(const Key('write_save')));
    await tester.tap(find.byKey(const Key('write_save')));
    await tester.pumpAndSettle();

    final edits = result!.draft.edits;
    expect(edits.whereType<AddComplaint>().single.topic.tag, 'Knee pain');
    expect(edits.whereType<SetSeverity>().single.value, 5);
    final details = {
      for (final d in edits.whereType<SetDetail>()) d.question: d.option,
    };
    expect(details['pain_where'], 'part_knee');
    expect(details['joint_side'], 'left');

    // Saved as the app saves it: knee pain, on the left, with the mark.
    late String id;
    await tester.runAsync(() async {
      final saved = result!.draft.toSave(
        result!.text,
        languageCode: 'en',
        label: (t) => t.tag,
        tr: (k) => k,
      );
      final turn = await getIt<ChatRepository>().saveEntry(
        content: saved.content,
        languageCode: 'en',
        draft: saved.draft,
      );
      id = turn.chat.chat.id;
    });
    final chat = Database.getChatById(id)!;
    expect(chat.topics.map(ComplaintCounts.keyOf), ['body:knee']);
    expect(chat.severity, 5);
    final known = {
      for (final d in SymptomDetails.forChat(id))
        if (d.isKnown) d.question: d,
    };
    expect(known['joint_side']!.answer, 'left');
    expect(known['joint_side']!.marks.single.region, 'knee');
  });

  testWidgets('Write: the list is one tap back from the body', (tester) async {
    await openWriteSheet(tester, (_) {});
    await tester.tap(find.byKey(const Key('input_pain')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('complaint_on_body')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('complaint_list')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('complaint_headache')), findsOneWidget);
    expect(find.byKey(const Key('where_map')), findsNothing);
  });

  testWidgets('receipt: large text, pieces grow and nothing overflows', (
    tester,
  ) async {
    await openEntry(
      tester,
      'Headache behind my eyes, took ibuprofen, walked 30 minutes',
      textScale: 2,
    );
    await tester.ensureVisible(find.byKey(const Key('entry_pieces')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final chip = find.byType(PieceChip).first;
    await tester.ensureVisible(chip);
    await tester.pumpAndSettle();
    expect(tester.getSize(chip).height, greaterThanOrEqualTo(48));
    expect(tester.takeException(), isNull);
  });
}

/// The receipt of one entry with its pieces, without the chat.
class _Pieces {
  late String id;
  final version = ValueNotifier(0);
  final List<PieceEdit> edits = [];

  ChatRepository get _repo => getIt<ChatRepository>();

  Widget card(BuildContext context) {
    final chat = Database.getChatById(id)!;
    final receipt = _repo.receiptFor(chat);
    final asks = Clarifier.capped(id, _repo.openQuestions(chat));
    return ReceiptCard(
      receipt: receipt,
      languageCode: 'en',
      pieces: _repo.piecesFor(chat, asks: asks, receipt: receipt),
      onPiece: (p) async {
        edits.addAll(await showPieceEditor(context, piece: p) ?? const []);
      },
      onSkip: (p) => edits.add(
        p.ask == null
            ? const SkipSeverity()
            : AnswerAsk(p.ask!, ClarifyAnswer.skip),
      ),
    );
  }

  /// Stores what was changed, as the chat's bloc does, and shows it.
  Future<void> apply(WidgetTester tester) async {
    await tester.runAsync(() async {
      for (final e in edits) {
        await _repo.editPiece(id, e, languageCode: 'en');
      }
    });
    edits.clear();
    version.value++;
    await tester.pumpAndSettle();
  }
}
