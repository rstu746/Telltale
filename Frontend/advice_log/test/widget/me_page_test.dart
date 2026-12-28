import 'package:advice_log/pages/settings/ai_page.dart';
import 'package:advice_log/pages/settings/settings_page.dart';
import 'package:advice_log/widgets/on_device_model_picker.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'launch_harness.dart';

/// Me: plan, my health, reminders, backup and privacy, then the rest; the
/// AI downloads on a page of their own.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  useLaunchApp();

  Future<void> openMe(WidgetTester tester, Locale locale) async {
    await startApp(tester, locale: locale);
    // Tall enough that the whole list is built.
    tester.view.physicalSize = const Size(780, 9000);
    await tapAndSettle(tester, find.byTooltip('shell.me'.tr()));
  }

  for (final locale in [english, dutch]) {
    testWidgets('$locale Me keeps every row, in the new order', (tester) async {
      await openMe(tester, locale);
      final page = find.byType(SettingsPage);
      final order = [
        'plans.settings',
        'conditions.title',
        'packs.settings_title',
        'medicines.title',
        'trackers.insights_title',
        'reminders.daily',
        'reminders.follow_ups',
        'reminders.weekly',
        'backup.backup',
        'backup.restore',
        'backup.export',
        'settings.app_lock',
        'settings.privacy',
        'settings.privacy_policy',
        'shell.writing_help',
        'report.title',
        'settings.clear',
        'settings.reset',
        'common.disclaimer_title',
        'settings.credits',
      ];
      var above = 0.0;
      for (final key in order) {
        final row = find.descendant(of: page, matching: find.text(key.tr()));
        expect(row, findsOneWidget, reason: key);
        final y = tester.getTopLeft(row).dy;
        expect(y, greaterThan(above), reason: key);
        above = y;
      }
      expect(find.text('English'), findsOneWidget);
      expect(find.text('Nederlands'), findsOneWidget);
      expect(find.byType(OnDeviceModelPicker), findsNothing);

      await tapAndSettle(tester, find.byKey(const Key('settings_ai')));
      expect(find.byType(AiPage), findsOneWidget);
      expect(find.byType(OnDeviceModelPicker), findsOneWidget);
      expect(find.text('shell.writing_help_body'.tr()), findsOneWidget);
      expect(find.text('shell.ai_title'.tr()), findsOneWidget);

      // No word cut in two on a small phone.
      tester.view.physicalSize = const Size(750, 9000);
      await settle(tester);
      expect(cutWords(tester, find.byType(OnDeviceModelPicker)), isEmpty);
    });
  }
}
