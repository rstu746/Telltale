/// A part of a reply that is folded away behind "Read more" in the chat:
/// the label warnings of a painkiller note stay complete, but the reply
/// itself shows the key point in two or three short lines.
///
/// The fold is kept in the stored reply as markers, so the chat can show
/// it folded; [plain] gives the text without them (to copy, or to give a
/// model as history).
class ReplyFold {
  const ReplyFold._();

  static const String open = '[[more]]';
  static const String close = '[[/more]]';

  /// [text] folded away.
  static String wrap(String text) => '$open${text.trim()}$close';

  /// [text] without the fold markers.
  static String plain(String text) => text
      .replaceAll(open, '')
      .replaceAll(close, '')
      .replaceAll(RegExp(r'[ \t]{2,}'), ' ')
      .replaceAll(RegExp(r' +\n'), '\n');

  static bool has(String text) => text.contains(open);

  /// [text] in pieces, in order: (piece, whether it is folded away). A fold
  /// left open runs to the end.
  static List<(String, bool)> parts(String text) {
    final out = <(String, bool)>[];
    var rest = text;
    while (rest.isNotEmpty) {
      final start = rest.indexOf(open);
      if (start < 0) {
        out.add((rest, false));
        break;
      }
      if (start > 0) out.add((rest.substring(0, start), false));
      rest = rest.substring(start + open.length);
      final end = rest.indexOf(close);
      if (end < 0) {
        out.add((rest, true));
        break;
      }
      out.add((rest.substring(0, end), true));
      rest = rest.substring(end + close.length);
    }
    return [
      for (final p in out)
        if (p.$1.trim().isNotEmpty) p,
    ];
  }
}
