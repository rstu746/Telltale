import 'package:advice_log/pages/onboarding/bloc/onboarding_bloc.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/widgets/soft_card.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'launch_harness.dart';

/// At the largest text: no word cut in two on the Doctor ticket, the Move
/// period buttons or the onboarding choices, and the distance stays inside
/// its ring.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  useLaunchApp();

  Future<void> openTab(WidgetTester tester, String key) => tapAndSettle(
    tester,
    find.descendant(
      of: find.byKey(FloatingTabBar.barKey),
      matching: find.text(key.tr()),
    ),
  );

  for (final locale in [english, dutch]) {
    for (final phone in phones) {
      final name = '$locale ${phone.size.width.round()}';
      for (final text in [2.0, 3.1]) {
        testWidgets('$name doctor ticket at ${text}x', (tester) async {
          await startApp(tester, locale: locale, phone: phone, text: text);
          await openTab(tester, 'nav.doctor');
          final ticket = find.ancestor(
            of: find.text('shell.next_visit'.tr()),
            matching: find.byType(SoftCard),
          );
          expect(cutWords(tester, ticket), isEmpty);
          expect(tester.takeException(), isNull);
        });
      }

      for (final text in [1.12, 1.24, 1.35, 2.0, 3.1]) {
        testWidgets('$name move period buttons at ${text}x', (tester) async {
          await startApp(tester, locale: locale, phone: phone, text: text);
          await openTab(tester, 'nav.move');
          final buttons = find.byWidgetPredicate((w) => w is SegmentedButton);
          await tester.scrollUntilVisible(
            buttons,
            200,
            scrollable: find.byType(Scrollable).last,
          );
          await settle(tester);
          expect(cutWords(tester, buttons), isEmpty);
          expect(tester.takeException(), isNull);
        });
      }

      testWidgets('$name distance stays inside its ring', (tester) async {
        await tester.runAsync(() async {
          // A long figure.
          final at = DateTime.now().subtract(const Duration(minutes: 5));
          final chat = await Database.createChat(title: 'Ride', createdAt: at);
          await Database.createMessage(
            chatId: chat.id,
            content: 'Cycled 128.5 km',
            isByUser: true,
            timestamp: at,
          );
        });
        await startApp(tester, locale: locale, phone: phone, text: 2);
        await openTab(tester, 'nav.move');
        final rings = find.byType(ActivityRing);
        for (final ring in rings.evaluate()) {
          final box = ring.renderObject! as RenderBox;
          final centre = box.localToGlobal(box.size.center(Offset.zero));
          final widget = ring.widget as ActivityRing;
          final inner = widget.size / 2 - widget.stroke;
          for (final p in tester.renderObjectList<RenderParagraph>(
            find.descendant(
              of: find.byWidget(widget),
              matching: find.byType(RichText),
            ),
          )) {
            if (p.text.style?.fontFamily == 'MaterialIcons') continue;
            // The drawn corners, after any scaling down.
            final r = MatrixUtils.transformRect(
              p.getTransformTo(null),
              Offset.zero & p.size,
            );
            for (final corner in [r.bottomLeft, r.bottomRight]) {
              expect(
                (corner - centre).distance,
                lessThanOrEqualTo(inner + 1),
                reason: p.text.toPlainText(),
              );
            }
          }
        }
        expect(rings, findsWidgets);
      });
    }

    for (final text in [2.0, 3.1]) {
      testWidgets('$locale onboarding choices at ${text}x', (tester) async {
        await startApp(
          tester,
          locale: locale,
          phone: phones.last,
          text: text,
          onboarded: false,
        );
        await tester.scrollUntilVisible(
          find.byType(Checkbox),
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tapAndSettle(tester, find.byType(Checkbox));
        await tapAndSettle(
          tester,
          find.widgetWithText(FilledButton, 'common.continue'.tr()),
        );
        // The whole page, however long it is at this size.
        tester.view.physicalSize = const Size(750, 9000);
        await settle(tester);
        final chips = find.byType(FilterChip);
        expect(chips, findsNWidgets(OnboardingState.focusOptions.length));
        expect(cutWords(tester, chips), isEmpty);
        // Every word of every choice is drawn, none faded or left off.
        for (final p in tester.renderObjectList<RenderParagraph>(
          find.descendant(of: chips, matching: find.byType(RichText)),
        )) {
          if (p.text.style?.fontFamily == 'MaterialIcons') continue;
          final words = p.text.toPlainText();
          expect(p.didExceedMaxLines, isFalse, reason: words);
          final drawn = p.getBoxesForSelection(
            TextSelection(
              baseOffset: words.length - 1,
              extentOffset: words.length,
            ),
          );
          expect(drawn, isNotEmpty, reason: words);
          expect(
            drawn.last.right,
            lessThanOrEqualTo(p.size.width + 0.5),
            reason: words,
          );
        }
        expect(tester.takeException(), isNull);
      });
    }
  }
}
