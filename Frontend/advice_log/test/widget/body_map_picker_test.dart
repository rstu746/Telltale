import 'dart:io';
import 'dart:math' as math;

import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/pages/chat/widgets/clarify_card.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/body_map/body_mesh.dart';
import 'package:advice_log/services/body_map/body_view.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/body_map/body_map_picker.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final models = <BodyLayer, BodyModel>{};

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    EasyLocalization.logger.enableBuildModes = [];
    await EasyLocalization.ensureInitialized();
  });

  setUpAll(() async {
    for (final l in BodyLayer.values) {
      final m = BodyModel.parse(
        l,
        File(l.asset).readAsBytesSync().buffer.asByteData(),
      );
      BodyModel.keep(m);
      models[l] = m;
    }
  });

  Future<void> pump(
    WidgetTester tester,
    Widget child, {
    Locale locale = const Locale('en', 'GB'),
    Brightness brightness = Brightness.light,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = const Size(780, 1688);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      await tester.pumpWidget(
        EasyLocalization(
          path: 'assets/translations',
          supportedLocales: const [Locale('en', 'GB'), Locale('nl', 'NL')],
          fallbackLocale: const Locale('en', 'GB'),
          startLocale: locale,
          useOnlyLangCode: true,
          child: Builder(
            builder: (context) => MaterialApp(
              locale: context.locale,
              supportedLocales: context.supportedLocales,
              localizationsDelegates: context.localizationDelegates,
              theme: brightness == Brightness.dark ? darkThemeData : themeData,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(textScale)),
                child: child!,
              ),
              home: Scaffold(
                body: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  /// Where [p] (metres) is on screen in the picker seen by [cam].
  Offset at(
    WidgetTester tester,
    BodyCamera cam,
    List<double> p, {
    BodyLayer layer = BodyLayer.muscles,
    Set<int> hidden = const {},
    String? hiddenSide,
  }) {
    final canvas = find.byKey(const Key('body_map_canvas'));
    final frame = BodyFrame.build(
      models[layer]!,
      cam,
      tester.getSize(canvas),
      hidden: hidden,
      hiddenSide: hiddenSide,
    );
    return tester.getTopLeft(canvas) + frame.project(p).$1;
  }

  String said(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('map_said'))).data ?? '';

  String zoneLabel(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const Key('map_zone_label'))).data ?? '';

  testWidgets('tap the knee, mark a spot, tap it again to remove it', (
    tester,
  ) async {
    final changes = <List<BodyMark>>[];
    await pump(tester, BodyMapPicker(onChanged: changes.add));
    final pat = BodySpots.landmark('patella_left');
    await tester.tapAt(at(tester, BodyCamera.whole(), [pat[0], pat[1], 0.06]));
    await tester.pumpAndSettle();
    expect(zoneLabel(tester), 'Left knee');
    expect(changes, isEmpty);

    final spot = at(tester, BodyCamera.of(BodyZone.knee, 'left', yaw: 0), [
      pat[0],
      pat[1] - 0.045,
      0.06,
    ]);
    await tester.tapAt(spot);
    await tester.pumpAndSettle();
    final mark = changes.last.single;
    expect(mark.region, 'knee');
    expect(mark.side, 'left');
    expect(mark.structure, isNotNull);
    expect(mark.concept, startsWith('FMA'));
    expect(said(tester), startsWith('Left knee'));

    // A second spot, then the first one off again.
    await tester.tapAt(spot + const Offset(0, -40));
    await tester.pumpAndSettle();
    expect(changes.last, hasLength(2));
    await tester.tapAt(spot);
    await tester.pumpAndSettle();
    expect(changes.last, hasLength(1));
    expect(changes.last.single, isNot(mark));

    // Back to the whole body.
    await tester.tap(find.byKey(const Key('map_whole_body')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('map_zone_label')), findsNothing);
  });

  testWidgets('turn and area: the words follow', (tester) async {
    final changes = <List<BodyMark>>[];
    await pump(
      tester,
      BodyMapPicker(zone: BodyZone.knee, side: 'left', onChanged: changes.add),
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('map_view_label'))).data,
      'Front',
    );
    await tester.tap(find.byKey(const Key('map_turn_right')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const Key('map_view_label'))).data,
      anyOf('Inner side', 'Outer side'),
    );
    await tester.tap(find.byKey(const Key('map_area')));
    await tester.pumpAndSettle();
    final pat = BodySpots.landmark('patella_left');
    await tester.tapAt(
      at(
        tester,
        BodyCamera.of(BodyZone.knee, 'left', yaw: math.pi / 2),
        [0.03, pat[1] + 0.03, 0.0],
        hidden: BodyZone.knee.hiddenLimb(),
        hiddenSide: 'right',
      ),
    );
    await tester.pumpAndSettle();
    expect(changes.last.single.area, isTrue);
    expect(said(tester), contains('(wider area)'));
  });

  testWidgets('the layers: muscles, skeleton, organs', (tester) async {
    final changes = <List<BodyMark>>[];
    await pump(
      tester,
      BodyMapPicker(zone: BodyZone.head, onChanged: changes.add),
    );
    expect(find.byKey(const Key('map_layer_muscles')), findsOneWidget);
    await tester.tap(find.byKey(const Key('map_layer_skeleton')));
    await tester.pumpAndSettle();
    final eye = BodySpots.landmark('eye_left');
    await tester.tap(find.byKey(const Key('map_turn_left')));
    await tester.pumpAndSettle();
    await tester.tapAt(
      at(
        tester,
        BodyCamera.of(BodyZone.head, null, yaw: -math.pi / 2),
        [0.08, eye[1] + 0.012, eye[2] - 0.045],
        layer: BodyLayer.skeleton,
      ),
    );
    await tester.pumpAndSettle();
    final m = changes.last.single;
    expect(m.layer, BodyLayer.skeleton);
    expect(m.kind, 'bone');
    // The shell over the head does not catch the tap, and the words stay
    // plain.
    expect(said(tester), 'Left temple');
  });

  for (final (locale, knee, layer, place) in [
    (const Locale('en', 'GB'), 'Left knee', 'Show', 'Left knee'),
    (const Locale('nl', 'NL'), 'Linkerknie', 'Toon', 'Linkerknie'),
  ]) {
    testWidgets('screen readers: parts and places ($locale)', (tester) async {
      final handle = tester.ensureSemantics();
      final changes = <List<BodyMark>>[];
      await pump(tester, BodyMapPicker(onChanged: changes.add), locale: locale);
      final target = find.bySemanticsLabel(knee);
      expect(target, findsOneWidget);
      final size = tester.getSize(target);
      expect(size.width, greaterThanOrEqualTo(44));
      expect(size.height, greaterThanOrEqualTo(44));
      expect(find.bySemanticsLabel(layer), findsOneWidget);
      // Through the screen reader: zoom in, then mark a place by name.
      tester.semantics.tap(find.semantics.byLabel(knee));
      await tester.pumpAndSettle();
      expect(zoneLabel(tester), knee);
      final places = find.semantics.byPredicate(
        (n) =>
            n.label.startsWith(place) &&
            n.getSemanticsData().hasAction(SemanticsAction.tap),
      );
      expect(places.evaluate(), isNotEmpty);
      tester.semantics.tap(places.first);
      await tester.pumpAndSettle();
      expect(changes.last, hasLength(1));
      expect(said(tester), startsWith(place));
      handle.dispose();
    });
  }

  testWidgets('large text and dark mode fit', (tester) async {
    await pump(
      tester,
      BodyMapPicker(zone: BodyZone.knee, side: 'left', onChanged: (_) {}),
      brightness: Brightness.dark,
      textScale: 2,
    );
    expect(tester.takeException(), isNull);
    expect(find.byKey(const Key('map_layer')), findsOneWidget);
  });

  testWidgets('the thumbnail says where, in words', (tester) async {
    final pat = BodySpots.landmark('patella_left');
    final mark = BodyMark(
      region: 'knee',
      side: 'left',
      point: [pat[0], pat[1] - 0.045, 0.06],
      normal: const [0, 0, 1],
      structure: 'Left patellar ligament',
      kind: 'tendon',
    );
    final handle = tester.ensureSemantics();
    await pump(tester, BodyMapThumbnail(marks: [mark]));
    expect(find.bySemanticsLabel(RegExp('^left knee')), findsOneWidget);
    handle.dispose();
  });

  group('the question card', () {
    Future<List<ClarifyAnswer>> show(
      WidgetTester tester,
      ClarifyQuestion q, {
      Locale locale = const Locale('en', 'GB'),
    }) async {
      final answers = <ClarifyAnswer>[];
      await pump(
        tester,
        ClarifyCard(question: q, onAnswer: answers.add),
        locale: locale,
      );
      return answers;
    }

    testWidgets('a pain: where does it hurt, on the whole body', (
      tester,
    ) async {
      final answers = await show(
        tester,
        const ClarifyQuestion(
          ClarifyKind.detail,
          Topic(HealthDomain.pain, 'Pain'),
          [],
          what: 'pain_where',
        ),
      );
      expect(find.byKey(const Key('clarify_map')), findsOneWidget);
      final done = find.byKey(const Key('map_done'));
      expect(tester.widget<FilledButton>(done).onPressed, isNull);

      final pat = BodySpots.landmark('patella_left');
      await tester.tapAt(
        at(tester, BodyCamera.whole(), [pat[0], pat[1], 0.06]),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(
        at(tester, BodyCamera.of(BodyZone.knee, 'left', yaw: 0), [
          pat[0],
          pat[1] - 0.045,
          0.06,
        ]),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(done);
      await tester.tap(done);
      expect(answers.single.option, 'part_knee');
      expect(answers.single.marks.single.region, 'knee');
    });

    testWidgets('Dutch: where is your headache, on the head', (tester) async {
      final answers = await show(
        tester,
        ClarifyQuestion(
          ClarifyKind.detail,
          const Topic(HealthDomain.headache, 'Hoofdpijn'),
          const [],
          what: 'headache_where',
          options: SymptomDetails.headacheWhere.options,
        ),
        locale: const Locale('nl', 'NL'),
      );
      expect(find.text('Je hoofdpijn: waar zit het?'), findsOneWidget);
      expect(find.byKey(const Key('clarify_map')), findsOneWidget);
      // The head only: no way out to the whole body.
      expect(find.byKey(const Key('map_whole_body')), findsNothing);
      expect(find.text('Overal'), findsOneWidget);
      expect(find.text('Weet ik niet'), findsOneWidget);
      await tester.ensureVisible(find.text('Overal'));
      await tester.tap(find.text('Overal'));
      expect(answers.single.marks, isEmpty);
      await tester.tap(find.text('Overslaan'));
      expect(answers.last, ClarifyAnswer.skip);
    });
  });
}
