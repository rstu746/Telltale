import 'package:advice_log/pages/history/history_page.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'launch_harness.dart';

void main() {
  // The app stores things while the test runs, in real time.
  LiveTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  useLaunchApp();

  for (final (locale, tab) in [(english, 'History'), (dutch, 'Terugblik')]) {
    testWidgets('$locale: an entry given another date: its new day '
        'opens', (tester) async {
      final now = DateTime.now();
      final at = DateTime(now.year, now.month, now.day - 1, 9);
      final to = DateTime(now.year, now.month - 2, 12, 9);
      late String id;
      final lang = locale.languageCode;
      await tester.runAsync(() async {
        final repo = getIt<ChatRepository>();
        id = (await repo.sendMessage(
          content: lang == 'en' ? 'Zebra headache' : 'Zebra hoofdpijn',
          languageCode: lang,
          at: at,
        )).chat.chat.id;
        await repo.sendMessage(
          content: lang == 'en' ? 'Tiger sore knee' : 'Tijger zere knie',
          languageCode: lang,
          at: at.add(const Duration(hours: 1)),
        );
      });
      Finder on(String text) => find.descendant(
        of: find.byType(HistoryPage),
        matching: find.textContaining(text),
      );
      final other = lang == 'en' ? 'Tiger' : 'Tijger';
      await startApp(tester, locale: locale);
      await tapAndSettle(tester, find.text(tab).last);
      expect(on('Zebra'), findsOneWidget);
      expect(on(other), findsOneWidget);

      await tapAndSettle(tester, on('Zebra'));
      final change = getIt<ChatRepository>().changeEntry(id, at: to);
      await settle(tester);
      await change;
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle(tester);

      expect(on('Zebra'), findsOneWidget);
      expect(on(other), findsNothing);
      final month = DateFormat.MMMM(lang).format(to);
      expect(on(RegExp(month, caseSensitive: false).pattern), findsWidgets);
    });
  }
}
