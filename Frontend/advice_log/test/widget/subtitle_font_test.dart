import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/pages/medicines/medicines_page.dart';
import 'package:advice_log/pages/plus/plus_page.dart';
import 'package:advice_log/pages/settings/settings_page.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'launch_harness.dart';

/// The grey lines under a row use the app's font, as the titles do.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  useLaunchApp();

  for (final (name, page) in <(String, Widget Function())>[
    ('Me', () => const SettingsPage()),
    ('Plans', () => const PlusPage()),
    ('Medicines', () => const MedicinesPage()),
  ]) {
    testWidgets('$name: every text uses the app font', (tester) async {
      await tester.runAsync(
        () => getIt<MedicineRepository>().save(
          Medicine(
            id: 'a',
            name: 'Amlodipine',
            dose: '5 mg',
            times: const ['08:00'],
            reminders: false,
            added: DateTime.now(),
          ),
        ),
      );
      await startApp(tester);
      tester.view.physicalSize = const Size(780, 9000);
      appNavigator(
        tester,
      ).push(MaterialPageRoute<void>(builder: (_) => page()));
      await settle(tester);

      var checked = 0;
      final wrong = <String>[];
      for (final p in tester.renderObjectList<RenderParagraph>(
        find.descendant(
          of: find.byType(Scaffold).last,
          matching: find.byType(RichText),
        ),
      )) {
        final style = p.text.style;
        final text = p.text.toPlainText();
        // Icons are a font of their own.
        if (style?.fontFamily == 'MaterialIcons') continue;
        checked++;
        if (style?.fontFamily != appFontFamily) wrong.add(text);
      }
      expect(checked, greaterThan(3));
      expect(wrong, isEmpty);
    });
  }
}

NavigatorState appNavigator(WidgetTester tester) =>
    tester.state<NavigatorState>(find.byType(Navigator).first);
