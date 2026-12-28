import 'package:advice_log/services/reply_fold.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/formatters.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

class MessageBubble extends StatefulWidget {
  const MessageBubble({
    super.key,
    required this.content,
    required this.isUser,
    this.timestamp,
  });

  final String content;
  final bool isUser;
  final DateTime? timestamp;

  /// `**bold**` and vetted links; see [_MessageBubbleState].
  static List<InlineSpan> parseRich(String text, {required Color linkColor}) =>
      _MessageBubbleState.parseRich(text, linkColor: linkColor);

  static List<TextSpan> parseBold(String text) =>
      _MessageBubbleState.parseBold(text);

  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble> {
  /// Whether the folded part of a reply (label warnings) is shown.
  bool _expanded = false;

  String get content => widget.content;
  bool get isUser => widget.isUser;
  DateTime? get timestamp => widget.timestamp;

  /// The text, with a folded part behind "Read more".
  List<Widget> _body(Color foreground, Color linkColor) {
    final style = TextStyle(color: foreground, fontSize: 15.5, height: 1.4);
    Widget text(String t) => Text.rich(
      TextSpan(children: parseRich(t.trim(), linkColor: linkColor)),
      style: style,
    );
    if (!ReplyFold.has(content)) return [text(content)];
    final parts = ReplyFold.parts(content);
    final out = <Widget>[];
    var toggled = false;
    for (final (piece, folded) in parts) {
      if (!folded) {
        out.add(text(piece));
        continue;
      }
      if (_expanded) out.add(text(piece));
      // One toggle for the whole reply, right after the first fold.
      if (!toggled) {
        toggled = true;
        out.add(
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 4),
                foregroundColor: linkColor,
              ),
              onPressed: () => setState(() => _expanded = !_expanded),
              child: Text(
                (_expanded ? 'chat.read_less' : 'chat.read_more').tr(),
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ),
        );
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final background = isUser ? scheme.primary : scheme.surfaceContainerLowest;
    final foreground = isUser ? scheme.onPrimary : scheme.onSurface;

    final bubble = GestureDetector(
      onLongPress: () {
        Clipboard.setData(ClipboardData(text: ReplyFold.plain(content)));
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('common.copied'.tr())));
      },
      child: Container(
        margin: const EdgeInsets.only(bottom: AppSpacing.sm + 2),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.78,
        ),
        decoration: BoxDecoration(
          color: background,
          border: isUser
              ? null
              : Border.all(color: scheme.outlineVariant.withValues(alpha: 0.6)),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(18),
            topRight: const Radius.circular(18),
            bottomLeft: Radius.circular(isUser ? 18 : 4),
            bottomRight: Radius.circular(isUser ? 4 : 18),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ..._body(foreground, isUser ? foreground : scheme.primary),
            if (timestamp != null) ...[
              const SizedBox(height: 4),
              Text(
                Formatters.time(context, timestamp!),
                style: TextStyle(
                  // 0.6 was too faint on the light bubble in dark mode.
                  color: foreground.withValues(alpha: 0.78),
                  fontSize: 12,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    if (isUser) {
      return Align(alignment: Alignment.centerRight, child: bubble);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        const AssistantAvatar(),
        const SizedBox(width: AppSpacing.sm),
        Flexible(child: bubble),
      ],
    );
  }

  /// Only official health sites open from a reply (the app's own "Read
  /// more" and source links); other links are shown as plain text.
  static final RegExp _link = RegExp(r'\[([^\]]+)\]\((https?://[^\s)]+)\)');

  /// nhs.uk stays for replies saved before English tips moved to
  /// InformedHealth and Mayo Clinic.
  static final RegExp _vetted = RegExp(
    r'^https://www\.(informedhealth\.org|mayoclinic\.org|mind\.org\.uk|'
    r'samaritans\.org|thuisarts\.nl|apotheek\.nl|gezondheidenwetenschap\.be|'
    r'nhs\.uk)/',
  );

  /// `**bold**` and vetted `[title](https://www.informedhealth.org/...)`
  /// links.
  static List<InlineSpan> parseRich(String text, {required Color linkColor}) {
    final spans = <InlineSpan>[];
    var index = 0;
    for (final m in _link.allMatches(text)) {
      if (m.start > index) {
        spans.addAll(parseBold(text.substring(index, m.start)));
      }
      // Other links show their title only, never as a link.
      if (!_vetted.hasMatch(m[2]!)) {
        spans.addAll(parseBold(m[1]!));
        index = m.end;
        continue;
      }
      final url = Uri.parse(m[2]!);
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.baseline,
          baseline: TextBaseline.alphabetic,
          child: Semantics(
            link: true,
            child: GestureDetector(
              onTap: () => launchUrl(url, mode: LaunchMode.externalApplication),
              child: Text(
                m[1]!,
                // The span around it already scales this widget with the
                // text size; scaling the text too would double it.
                textScaler: TextScaler.noScaling,
                style: TextStyle(
                  color: linkColor,
                  fontSize: 15.5,
                  height: 1.4,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.underline,
                  decorationColor: linkColor,
                ),
              ),
            ),
          ),
        ),
      );
      index = m.end;
    }
    if (index < text.length) spans.addAll(parseBold(text.substring(index)));
    return spans;
  }

  /// Renders `**bold**` segments that language models commonly produce.
  static List<TextSpan> parseBold(String text) {
    final spans = <TextSpan>[];
    final pattern = RegExp(r'\*\*(.+?)\*\*');
    var index = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > index) {
        spans.add(TextSpan(text: text.substring(index, match.start)));
      }
      spans.add(
        TextSpan(
          text: match.group(1),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
      );
      index = match.end;
    }
    if (index < text.length) spans.add(TextSpan(text: text.substring(index)));
    return spans;
  }
}

class AssistantAvatar extends StatelessWidget {
  const AssistantAvatar({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 28,
      height: 28,
      margin: const EdgeInsets.only(bottom: AppSpacing.sm + 2),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        shape: BoxShape.circle,
      ),
      child: Icon(Icons.spa_outlined, size: 16, color: scheme.primary),
    );
  }
}

class TypingIndicator extends StatefulWidget {
  const TypingIndicator({super.key});

  @override
  State<TypingIndicator> createState() => _TypingIndicatorState();
}

class _TypingIndicatorState extends State<TypingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'chat.thinking'.tr(),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          const AssistantAvatar(),
          const SizedBox(width: AppSpacing.sm),
          Container(
            margin: const EdgeInsets.only(bottom: AppSpacing.sm + 2),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLowest,
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.6),
              ),
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(18),
                topRight: Radius.circular(18),
                bottomLeft: Radius.circular(4),
                bottomRight: Radius.circular(18),
              ),
            ),
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) => Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(3, (i) {
                  final t = (_controller.value - i * 0.18) % 1.0;
                  final opacity = 0.3 + 0.7 * (t < 0.5 ? t * 2 : (1 - t) * 2);
                  return Container(
                    width: 7,
                    height: 7,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: scheme.primary.withValues(alpha: opacity),
                    ),
                  );
                }),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
