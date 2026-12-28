import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/pages/reports/specialist_report_page.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/reports/specialist_report.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'launch_harness.dart';

/// The headache report on screen: every day under its own weekday.
void main() {
  useLaunchApp();

  for (final (locale, scale) in [
    (english, 1.0),
    (dutch, 1.0),
    (english, 2.0),
  ]) {
    testWidgets('the calendar lines up, $locale at $scale', (tester) async {
      // Saturday 26 December 2026.
      await withClock(Clock.fixed(DateTime(2026, 12, 26, 20)), () async {
        await startApp(tester, locale: locale, phone: phones.last, text: scale);
        await tester.runAsync(() async {
          final at = DateTime(2026, 12, 17, 9);
          await getIt<ChatRepository>().sendMessage(
            content: 'Migraine, 6/10',
            languageCode: locale.languageCode,
            at: at,
          );
          final meds = getIt<MedicineRepository>();
          final m = Medicine(id: 's', name: 'Sumatriptan', added: at);
          await meds.save(m);
          await meds.take(m, at: at);
        });
        Navigator.of(tester.element(find.byType(Scaffold).last)).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                const SpecialistReportPage(type: SpecialistReportType.headache),
          ),
        );
        await settle(tester);
        await settle(tester);
        final december = find.byWidgetPredicate(
          (w) =>
              w is Table &&
              w.children.length == 5 &&
              w.children.first.children.length == 7,
        );
        await tester.scrollUntilVisible(
          find.textContaining('Sumatriptan'),
          300,
          scrollable: find.byType(Scrollable).last,
        );
        final table = december.last;
        double x(Finder f) => tester.getCenter(f).dx;
        Finder inTable(String text) => find.descendant(
          of: table,
          matching: find.text(text, findRichText: true),
        );
        final days = DateFormat.E(locale.languageCode);
        // The 17th is a Thursday, the 26th a Saturday.
        final thursday = x(inTable(days.format(DateTime(2026, 12, 17))));
        final saturday = x(inTable(days.format(DateTime(2026, 12, 26))));
        expect(x(inTable('17\nMA')), moreOrLessEquals(thursday, epsilon: 1));
        expect(x(inTable('10')), moreOrLessEquals(thursday, epsilon: 1));
        expect(x(inTable('26')), moreOrLessEquals(saturday, epsilon: 1));
        expect(saturday, greaterThan(thursday));
        expect(tester.takeException(), isNull);
      });
    });
  }
}
