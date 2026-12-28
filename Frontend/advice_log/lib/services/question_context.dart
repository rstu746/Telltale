import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/local_classifier.dart';
import 'package:advice_log/services/question_router.dart';
import 'package:advice_log/services/stated_duration.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/translator.dart';
import 'package:intl/intl.dart';

/// What a question on the appointment list is about, added by code so
/// "shld i worry?" never stands there without a subject: the related
/// recent complaint, its side, how long it has been going on and the date
/// it was last written down. "Tingling in feet, both sides, 1 to 2 weeks
/// (5 Dec). Should I mention it?"
class QuestionContext {
  QuestionContext._();

  /// How far back a complaint counts as the one a question is about,
  /// when the question doesn't name it.
  static const int recentDays = 14;

  /// Gaps of at most this many days keep an episode going.
  static const int episodeGap = 7;

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// Whether [point] already starts with a context ("… (5 Dec). ").
  static final RegExp _hasContext = RegExp(r'\(\d{1,2} [^)]{2,12}\)\. ');

  /// [question] with its context in front, or [question] as it is when
  /// no complaint fits (or it already has one). With [onlyWithoutSubject],
  /// only a question that names no complaint gets it. [at] is when it was
  /// asked; [chats] are all entries.
  static String withContext(
    String question, {
    required DateTime at,
    required Iterable<Chat> chats,
    required String Function(Chat) textOf,
    required Translate translate,
    String? locale,
    bool onlyWithoutSubject = false,
  }) {
    if (_hasContext.hasMatch(question)) return question;
    // "Should I worry about these headaches?" says what it is about.
    if (onlyWithoutSubject && namesSubject(question)) return question;
    final found = complaintFor(question, at: at, chats: chats, textOf: textOf);
    if (found == null) return question;
    String t(String k, [Map<String, String>? args]) =>
        translate('questions.$k', args: args);
    final days = found.lastDay.difference(found.firstDay).inDays + 1;
    // "It started a week or two ago": what the user said, when longer.
    final stated = found.stated;
    final duration = stated != null && stated.minDays >= days
        ? stated.label(translate)
        : days <= 1
        ? t('duration.day')
        : days < 7
        ? t('duration.days', {'n': '$days'})
        : days < 14
        ? t('duration.week12')
        : days < 29
        ? t('duration.weeks24')
        : t('duration.month');
    final name = found.topic.tag.trim();
    return t('context_point', {
      'what': found.side == null ? name : '$name, ${t('side.${found.side}')}',
      'duration': duration,
      'date': DateFormat('d MMM', locale).format(found.lastDay),
      'question': question,
    });
  }

  /// Whether [question] names a complaint or a body part.
  static bool namesSubject(String question) =>
      QuestionRouter.namesComplaint(TextUtils.normalize(question)) ||
      LocalClassifier.bodyPartsIn(question).isNotEmpty;

  /// The complaint [question] is about: the one it names, else the most
  /// recent one in the last [recentDays] days. Null when it names a
  /// complaint the journal doesn't have, or there is none.
  static ({
    Topic topic,
    DateTime firstDay,
    DateTime lastDay,
    String? side,
    StatedDuration? stated,
  })?
  complaintFor(
    String question, {
    required DateTime at,
    required Iterable<Chat> chats,
    required String Function(Chat) textOf,
  }) {
    final n = TextUtils.normalize(question);
    final names = namesSubject(question);
    final entries = [
      for (final c in chats)
        if (ComplaintCounts.isJournalEntry(c) &&
            !ComplaintCounts.isAboutSomeoneElse(c) &&
            !c.createdAt.isAfter(at))
          c,
    ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    List<Topic> complaintsOf(Chat c) => [
      for (final k in ComplaintCounts.entryKeys(
        c,
        label: (t) => t.tag,
        text: textOf(c),
      ))
        if (ComplaintCounts.isComplaint(k.topic)) k.topic,
    ];
    Chat? chat;
    Topic? topic;
    for (final c in entries) {
      final complaints = complaintsOf(c);
      // Named: the complaint it names, or an entry with the same word
      // ("the tingling" for "Tingling in both feet at night").
      final words = TextUtils.normalize(textOf(c));
      final hit = names
          ? [
              ...complaints.where((t) => ComplaintCounts.isAbout(question, t)),
              if (complaints.isNotEmpty &&
                  _keyWords(n).any(
                    (w) => RegExp('\\b${RegExp.escape(w)}').hasMatch(words),
                  ))
                complaints.first,
            ]
          : at.difference(c.createdAt).inDays <= recentDays
          ? complaints
          : const <Topic>[];
      if (hit.isNotEmpty) {
        chat = c;
        topic = hit.first;
        break;
      }
      if (!names && at.difference(c.createdAt).inDays > recentDays) break;
    }
    if (chat == null || topic == null) return null;
    final key = ComplaintCounts.keyOf(topic);
    // The episode: earlier entries about it, with gaps of a week at most.
    var first = _day(chat.createdAt);
    final texts = [textOf(chat)];
    for (final c in entries) {
      if (!c.createdAt.isBefore(chat.createdAt)) continue;
      if (!complaintsOf(c).any((t) => ComplaintCounts.keyOf(t) == key)) {
        continue;
      }
      if (first.difference(_day(c.createdAt)).inDays > episodeGap) break;
      first = _day(c.createdAt);
      texts.add(textOf(c));
    }
    return (
      topic: topic,
      firstDay: first,
      lastDay: _day(chat.createdAt),
      side: _sideIn(texts.join('\n')),
      // Said in the first entry of the episode.
      stated: ComplaintTimeline.statedFor(key, texts.last),
    );
  }

  static const Set<String> _notKey = {
    'should',
    'would',
    'could',
    'mention',
    'about',
    'doctor',
    'worry',
    'worried',
    'normal',
    'there',
    'their',
    'which',
    'these',
    'those',
    'something',
    'anything',
    'still',
    'again',
    'really',
    'moeten',
    'zorgen',
    'huisarts',
    'dokter',
    'noemen',
    'vragen',
    'normaal',
    'iets',
    'nog',
  };

  /// The words of a question that may name what it is about.
  static Iterable<String> _keyWords(String normalized) =>
      normalized.split(' ').where((w) => w.length >= 5 && !_notKey.contains(w));

  static final RegExp _both = RegExp(
    r'\b(both|beide|allebei|beiden|both sides|aan beide kanten)\b',
  );
  static final RegExp _left = RegExp(r'\b(left|linker|links|linkse)\b');
  static final RegExp _right = RegExp(r'\b(right|rechter|rechts|rechtse)\b');

  /// "both", "left" or "right", as the user wrote it; null if not said.
  static String? _sideIn(String text) {
    final n = TextUtils.normalize(text).replaceAll(
      RegExp(r'\b(right now|right away|meteen|all right|alright)\b'),
      ' ',
    );
    if (_both.hasMatch(n)) return 'both';
    final left = _left.hasMatch(n);
    final right = _right.hasMatch(n);
    if (left && right) return 'both';
    if (left) return 'left';
    if (right) return 'right';
    return null;
  }
}
