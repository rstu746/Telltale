import 'package:advice_log/pages/chat/widgets/message_bubble.dart';
import 'package:advice_log/services/reply_fold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The painkiller note shows its key point; the label warnings stay
/// complete behind "Read more" / "Meer lezen".
void main() {
  testWidgets('the warnings are folded until "Read more" is tapped', (
    tester,
  ) async {
    final content =
        'Ibuprofen can ease pain and swelling. '
        '${ReplyFold.wrap("Don't take ibuprofen if you've had a stomach ulcer.")}'
        '\n\nIf it gets worse, see your GP.';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: MessageBubble(content: content, isUser: false)),
      ),
    );
    expect(find.textContaining('ease pain and swelling'), findsOneWidget);
    expect(find.textContaining('see your GP'), findsOneWidget);
    expect(find.textContaining('stomach ulcer'), findsNothing);
    expect(find.textContaining('[[more]]'), findsNothing);

    final toggle = find.byType(TextButton);
    expect(toggle, findsOneWidget);
    // Large enough to tap.
    expect(tester.getSize(toggle).height, greaterThanOrEqualTo(48));
    await tester.tap(toggle);
    await tester.pump();
    expect(find.textContaining('stomach ulcer'), findsOneWidget);

    await tester.tap(find.byType(TextButton));
    await tester.pump();
    expect(find.textContaining('stomach ulcer'), findsNothing);
  });

  testWidgets('a reply without a fold has no toggle', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MessageBubble(content: 'Drink some water.', isUser: false),
        ),
      ),
    );
    expect(find.byType(TextButton), findsNothing);
  });
}
