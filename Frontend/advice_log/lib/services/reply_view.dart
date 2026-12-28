import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/translator.dart';

/// What of an entry's first reply still has to be read once the page shows
/// what was saved in its place.
///
/// Only texts that say nothing the page doesn't show itself are left out:
/// "Sorry about the headache", the question the saved pieces ask, "I've
/// added this to your journal". Everything else stays in view, also a text
/// added later or one in another language, so a text about support, a
/// doctor or urgent help is never stored without being shown.
class ReplyView {
  ReplyView({this._translate = defaultTranslate});

  final Translate _translate;

  /// Texts that can be left out.
  static List<String> get plainKeys => [
    'guided.added',
    'guided.thanks_name',
    'guided.thanks',
    'guided.done',
    'guided.check_in',
    'guided.hello',
    'guided.off_topic',
    'guided.same_advice',
    'guided.soreness_good',
    'guided.soreness_noted',
    'guided.soreness_usual',
    'guided.soreness_pain',
    'guided.update_better',
    'guided.update_same',
    'guided.course_continuing',
    'guided.course_recurring',
    'guided.course_fresh',
    for (final flow in const ['symptom', 'mental', 'sleep', 'lifestyle'])
      for (var i = 0; i < 4; i++) 'guided.$flow.$i',
    for (final kind in const ['good_day', 'training'])
      for (var i = 0; i < 3; i++) 'guided.$kind.$i',
    'guide.thanks',
    'guide.noted',
    'guide.link',
    for (final s in JournalGuide.situations) ...[
      'guide.${s.id}.ack',
      'guide.${s.id}.question',
    ],
    'guide.injury.question_arm',
    'guide.pain.question_kind',
    'guide.stress.question_mood',
    'guide.period_pain.ack',
    'guide.period_pain.question',
    // The card under the entry asks it.
    'questions.add_offer',
  ];

  /// Where the notes for the GP are: shown, but not advice to read first.
  static const List<String> _notesKeys = [
    'guide.visit',
    'guide.settle',
    'guide.settle_physio',
  ];

  /// The urgent advice of an alarm the user said is over or was none: the
  /// dated note on the entry takes its place.
  static const List<String> _alarmKeys = [
    'guided.emergency',
    'guided.emergency_stroke',
    'safety2.unsure_reply',
    'safety2.back_cauda',
  ];

  List<RegExp> _patterns(Iterable<String> keys) {
    final texts = {
      for (final k in keys)
        if (_translate(k).trim() case final t when t.isNotEmpty && t != k) t,
    }.toList()..sort((a, b) => b.length.compareTo(a.length));
    return [
      for (final t in texts)
        // "Thanks {name}, …": whatever stands in the place of the name.
        RegExp(
          '(?<=^|\\s)${t.split(RegExp(r'\{\w+\}')).map(RegExp.escape).join('[^\\n]{0,120}?')}(?=\\s|\$)',
        ),
    ];
  }

  /// The part of [reply] that has to stay in view, or null when there is
  /// nothing more in it than the page shows. [cleared]: the user said the
  /// entry's alarm is over, or was none.
  String? toRead(String reply, {bool cleared = false}) =>
      _without(reply, [...plainKeys, if (cleared) ..._alarmKeys]);

  /// Whether [reply] says something about support, a doctor or urgent help
  /// (or anything else the app doesn't know as plain): nothing may cover
  /// it, and it comes first on an entry opened again.
  bool hasAdvice(String reply, {bool cleared = false}) =>
      _without(reply, [
        ...plainKeys,
        ..._notesKeys,
        if (cleared) ..._alarmKeys,
      ]) !=
      null;

  String? _without(String reply, List<String> keys) {
    var rest = reply;
    for (final p in _patterns(keys)) {
      rest = rest.replaceAll(p, '');
    }
    rest = rest
        .split('\n')
        .map((l) => l.replaceAll(RegExp(' {2,}'), ' ').trim())
        .join('\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    return rest.isEmpty ? null : rest;
  }
}
