import 'package:advice_log/pages/chat/widgets/message_bubble.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String _shown(List<InlineSpan> spans) => spans
    .map(
      (s) => s is TextSpan
          ? s.toPlainText()
          : ((s as WidgetSpan).child as Semantics).child is GestureDetector
          ? '<link>'
          : '',
    )
    .join();

void main() {
  test('vetted sources become links; other links show only their title', () {
    final spans = MessageBubble.parseRich(
      'Lees meer op [Apotheek.nl – Ibuprofen](https://www.apotheek.nl/medicijnen/ibuprofen) '
      'and [elsewhere](https://example.com/x)',
      linkColor: Colors.blue,
    );
    expect(_shown(spans), 'Lees meer op <link> and elsewhere');
  });
}
