import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/pages/home/home_page.dart';
import 'package:advice_log/pages/medicines/today_medicines_card.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/widgets/soft_card.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'launch_harness.dart';

/// Home's order: the last entry, then today's doses; no empty "noticed"
/// card and no AI offer. Everything noticed is reached from History.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  useLaunchApp();

  Future<void> seed(WidgetTester tester) => tester.runAsync(() async {
    for (var i = 0; i < 6; i++) {
      final at = DateTime.now().subtract(Duration(days: i, minutes: 5));
      final chat = await Database.createChat(title: 'Fine $i', createdAt: at);
      await Database.updateChat(chat.copyWith(domainId: 'headache'));
      await Database.createMessage(
        chatId: chat.id,
        content: 'Fine day $i',
        isByUser: true,
        timestamp: at,
      );
    }
    await getIt<MedicineRepository>().save(
      Medicine(
        id: 'a',
        name: 'Amlodipine',
        dose: '5 mg',
        times: const ['08:00'],
        reminders: false,
        added: DateTime.now().subtract(const Duration(days: 7)),
      ),
    );
  });

  for (final phone in phones) {
    testWidgets('doses right after the last entry, ${phone.size.width}', (
      tester,
    ) async {
      await seed(tester);
      await startApp(tester, phone: phone);
      final home = find.byType(HomePage);
      final quote = find.text('“Fine day 0”');
      final doses = find.descendant(
        of: find.byType(TodayMedicinesCard),
        matching: find.byType(Card),
      );
      expect(doses, findsOneWidget);
      final card = tester.getRect(
        find.ancestor(of: quote, matching: find.byType(SoftCard)).first,
      );
      final gap = tester.getRect(doses).top - card.bottom;
      expect(gap, inInclusiveRange(0, 40));
      expect(
        find.descendant(of: home, matching: find.text('noticed.title'.tr())),
        findsNothing,
      );
      expect(find.byKey(const Key('turn_on_ai')), findsNothing);
    });
  }

  for (final locale in [english, dutch]) {
    testWidgets('$locale History leads to Everything noticed', (tester) async {
      await seed(tester);
      await startApp(tester, locale: locale);
      await tapAndSettle(
        tester,
        find.descendant(
          of: find.byKey(FloatingTabBar.barKey),
          matching: find.text('nav.history'.tr()),
        ),
      );
      final row = find.byKey(const Key('history_noticed'));
      await tester.scrollUntilVisible(
        row,
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tapAndSettle(tester, row);
      expect(find.text('noticed.all_title'.tr()), findsOneWidget);
      expect(find.byKey(const Key('turn_on_ai')), findsOneWidget);
    });
  }
}
