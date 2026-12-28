// Captures the screens of this round for one tester persona, from the
// database persona_week_test.dart left in OUT_DIR, in the persona's
// language: medicines on Today and their page, the Journal and Insights
// buttons, the appointment list (also in large text), the top of the
// doctor report and its share choice, the first page of the PDF, the top
// of All symptoms, and a new entry with the microphone.
//
// The PDF page is drawn to a PNG with `pdftoppm` (poppler-utils) when the
// machine has it; without it the report preview is saved in its place
// (12-report-pdf-page1-preview.png) and the log says so.
//
//   xvfb-run flutter test integration_test/new_features_screens_test.dart \
//     -d linux --dart-define=PERSONA_SCRIPT=/path/script.json \
//     --dart-define=OUT_DIR=/path/out
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:advice_log/main.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/pages/report/bloc/report_bloc.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/report_pdf.dart';
import 'package:advice_log/services/speech_input.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

const _script = String.fromEnvironment('PERSONA_SCRIPT');
const _outDir = String.fromEnvironment('OUT_DIR');
const _textScale = String.fromEnvironment('TEXT_SCALE', defaultValue: '1');

/// Speech "recognised on the phone", so the microphone button shows on a
/// desktop test machine. Nothing is ever listened to.
class _ScreenSpeech implements SpeechInput {
  @override
  Future<bool> available(String localeId) async => true;

  @override
  Future<bool> start(
    String localeId, {
    required void Function(String words, bool done) onWords,
    required void Function() onStopped,
  }) async => false;

  @override
  Future<void> stop() async {}
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final boundary = GlobalKey();

  testWidgets('new feature screens', (tester) async {
    final script =
        jsonDecode(File(_script).readAsStringSync()) as Map<String, dynamic>;
    final lang = script['lang'] as String;
    final strings =
        jsonDecode(File('assets/translations/$lang.json').readAsStringSync())
            as Map<String, dynamic>;
    String t(String key) {
      Object? node = strings;
      for (final part in key.split('.')) {
        node = (node as Map)[part];
      }
      return node is Map ? node['other'] as String : node as String;
    }

    final shots = Directory('$_outDir/screens_new')
      ..createSync(recursive: true);
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    tester.platformDispatcher.textScaleFactorTestValue = double.parse(
      _textScale,
    );
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    Future<void> settle([int ms = 400]) async {
      await tester.runAsync(
        () => Future<void>.delayed(Duration(milliseconds: ms)),
      );
      await tester.pump();
    }

    Future<void> shot(String name) async {
      await settle(700);
      await tester.runAsync(() async {
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await render.toImage(pixelRatio: 1.5);
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File(
          '${shots.path}/$name.png',
        ).writeAsBytes(bytes!.buffer.asUint8List());
      });
      // ignore: avoid_print
      print('saved $name');
    }

    Future<bool> tap(Finder finder) async {
      if (finder.evaluate().isEmpty) {
        // ignore: avoid_print
        print('missing $finder');
        return false;
      }
      await tester.ensureVisible(finder.first);
      await tester.pump();
      await tester.tap(finder.first, warnIfMissed: false);
      await settle(700);
      return true;
    }

    Future<void> back() async {
      final nav = tester.state<NavigatorState>(find.byType(Navigator).last);
      nav.pop();
      await settle(600);
    }

    await tester.runAsync(() async {
      await Database.initForTesting('$_outDir/db');
      registerServices();
      getIt.unregister<SpeechInput>();
      getIt.registerLazySingleton<SpeechInput>(_ScreenSpeech.new);
      await getIt<OnDeviceModelService>().initialize();
      await EasyLocalization.ensureInitialized();
      final repo = getIt<MedicineRepository>();
      final now = DateTime.now();
      final para = Medicine(
        id: 'para',
        name: lang == 'nl' ? 'Paracetamol' : 'Paracetamol',
        dose: '500 mg',
        kind: MedicineKind.asNeeded,
        reason: lang == 'nl' ? 'hoofdpijn' : 'headaches',
        added: now.subtract(const Duration(days: 20)),
      );
      final daily = Medicine(
        id: 'daily',
        name: 'Amlodipine',
        dose: '5 mg',
        times: const ['08:00', '20:00'],
        reason: lang == 'nl' ? 'bloeddruk' : 'blood pressure',
        added: now.subtract(const Duration(days: 7)),
      );
      await repo.save(para);
      await repo.save(daily);
      for (final d in [2, 5, 6, 9]) {
        await repo.take(para, at: now.subtract(Duration(days: d, hours: 3)));
      }
      await repo.take(para, at: now.subtract(const Duration(hours: 9)));
      await repo.take(para, at: now.subtract(const Duration(hours: 3)));
      // Added a week ago, nearly every dose marked: one evening forgotten.
      for (var d = 1; d < 7; d++) {
        final day = now.subtract(Duration(days: d));
        await repo.take(
          daily,
          slot: '08:00',
          at: DateTime(day.year, day.month, day.day, 8, 5),
        );
        if (d != 3) {
          await repo.take(
            daily,
            slot: '20:00',
            at: DateTime(day.year, day.month, day.day, 20, 10),
          );
        }
      }
    });

    await tester.pumpWidget(
      RepaintBoundary(
        key: boundary,
        child: EasyLocalization(
          path: 'assets/translations',
          supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
          fallbackLocale: const Locale('en', 'GB'),
          startLocale: lang == 'nl'
              ? const Locale('nl', 'NL')
              : const Locale('en', 'GB'),
          useOnlyLangCode: true,
          child: const MainApp(),
        ),
      ),
    );
    await settle(1500);

    // Today: the medicines card.
    final today = find.text(t('medicines.today'));
    if (today.evaluate().isNotEmpty) {
      await tester.ensureVisible(today);
      await settle();
    }
    await shot('01-today-medicines');
    await tap(find.text(t('medicines.manage')));
    await shot('02-medicines-page');
    await tap(find.byType(FloatingActionButton));
    await shot('03-medicine-add-sheet');
    await back();
    await back();

    // Journal: the two buttons.
    await tap(find.text(t('nav.journal')));
    await shot('04-journal-top');

    // Insights: the two buttons at the top.
    await tap(find.text(t('shell.patterns')));
    await shot('05-insights-top');

    // The appointment list, then in large text.
    await tap(find.text(t('prep.title')));
    await settle(1500);
    await shot('06-appointment-list');
    await tester.drag(find.byType(Scrollable).last, const Offset(0, -900));
    await settle();
    await shot('07-appointment-list-bottom');
    await tap(find.byIcon(Icons.text_increase));
    await shot('08-appointment-large');
    await back();
    await back();

    // The doctor report: top, then the share choice.
    await tap(find.text(t('report.title')));
    await settle(1500);
    await shot('09-report-top');
    // Read the report while its page is open: the share choice below is
    // closed with back(), which can take the report page with it.
    // The share button sits under the report's bloc and, unlike the
    // preview lower down the list, is always built.
    final inReport = find.text(t('report.share'));
    final ready = inReport.evaluate().isEmpty
        ? null
        : BlocProvider.of<ReportBloc>(tester.element(inReport.first)).state;
    await tap(find.text(t('report.share')));
    await shot('10-report-share-choice');
    await back();

    // The first page of the PDF as the doctor gets it.
    var drawn = false;
    if (ready is ReportReadyState) {
      drawn =
          await tester.runAsync(() async {
            final bytes = await ReportPdf.build(
              ready.text,
              tables: ready.tables,
              footer: t('report.pdf_footer'),
              newPageBefore: ready.pageTwoHeading,
            );
            final pdf = File('${shots.path}/report.pdf');
            await pdf.writeAsBytes(bytes, flush: true);
            try {
              final r = await Process.run('pdftoppm', [
                '-png',
                '-r',
                '110',
                '-f',
                '1',
                '-l',
                '1',
                '-singlefile',
                pdf.path,
                '${shots.path}/12-report-pdf-page1',
              ]);
              return r.exitCode == 0;
            } on ProcessException {
              return false;
            }
          }) ??
          false;
    }
    if (drawn) {
      // ignore: avoid_print
      print('saved 12-report-pdf-page1');
    } else {
      // ignore: avoid_print
      print('pdftoppm not available: report preview saved instead of the PDF');
      await shot('12-report-pdf-page1-preview');
    }
    await back();

    // All symptoms, from the Journal.
    await tap(find.text(t('nav.journal')));
    await tap(find.text(t('symptoms.title')));
    await settle(1200);
    await shot('11-symptoms-top');
    await back();

    // A new entry: the microphone next to the field.
    await tap(find.text(t('nav.today')));
    await tap(find.text(t('home.quick_placeholder')));
    await settle(800);
    await shot('13-chat-microphone');
  }, timeout: const Timeout(Duration(minutes: 10)));
}
