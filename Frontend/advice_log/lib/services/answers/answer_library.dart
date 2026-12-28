import 'dart:convert';

import 'package:advice_log/services/care_country.dart';
import 'package:advice_log/services/text_utils.dart';

/// An answer about the app ("where is my data stored?"), shown word for
/// word. The app never answers health questions.
class LibraryAnswer {
  const LibraryAnswer({
    required this.id,
    required this.kind,
    required this.text,
    this.sources = const [],
  });

  final String id;

  /// "app": about this app, from its own facts.
  final String kind;
  final String text;

  /// (title, url) of pages to read more, titled "InformedHealth – Low back
  /// pain". Shown
  /// as further reading, never as the source of the text.
  final List<(String, String)> sources;

  bool get isAboutTheApp => kind == 'app';
}

/// Answers to questions about the app ("is this private?", "how do I
/// export?"), shipped with the app. Matching runs on the phone: nothing the
/// user writes is sent anywhere. Health questions are never answered: they
/// are for the GP or pharmacist (and go on the appointment list).
///
/// Each entry lists groups of patterns; every group must match ("export"
/// and "data"). The file is `assets/answers/answers.json`; only answers of
/// kind "app" are loaded.
class AnswerLibrary {
  AnswerLibrary(this._entries, {String Function()? country})
    : _country = country ?? (() => CareCountry.current.code);

  /// The user's country ("IE"; "" for none we know).
  final String Function() _country;

  /// The value for [languageCode] in the user's country ("en-IE"), else
  /// for the language. Never another language's: no English page under a
  /// Dutch text.
  T? _forCountry<T>(Map<String, T>? byKey, String languageCode) {
    if (byKey == null) return null;
    final country = _country();
    return (country.isEmpty ? null : byKey['$languageCode-$country']) ??
        byKey[languageCode];
  }

  factory AnswerLibrary.fromJson(String source) {
    final json = jsonDecode(source) as Map<String, dynamic>;
    final list = (json['answers'] as List).cast<Map<String, dynamic>>();
    return AnswerLibrary([
      for (final e in list)
        if (e['kind'] == 'app')
          _Entry(
            id: e['id'] as String,
            kind: e['kind'] as String? ?? 'health',
            groups: [
              for (final g in e['match'] as List)
                RegExp('\\b(${(g as List).join('|')})\\b'),
            ],
            answers: (e['answer'] as Map).cast<String, String>(),
            sources: {
              for (final l in (e['sources'] as Map? ?? const {}).entries)
                '${l.key}': [
                  for (final s in l.value as List)
                    ('${(s as Map)['title']}', '${s['url']}'),
                ],
            },
            needsQuestion: e['needsQuestion'] as bool? ?? true,
            generic: {
              for (final i in e['genericGroups'] as List? ?? const []) i as int,
            },
          ),
    ]);
  }

  static const String asset = 'assets/answers/answers.json';

  final List<_Entry> _entries;

  /// Something is being asked: a question mark, or "can I", "mag ik",
  /// "how long", "hoeveel"...
  static final RegExp _question = RegExp(
    r'\b(can i|can you|could i|should i|shall i|is it|is this|is that|are they|'
    r'do i|does it|will it|would it|how long|how many|how much|how often|'
    r'when can|when should|what can|what should|any tips|safe to|'
    // "Which" and "wanneer" also start a plain clause, often unpunctuated
    // when spoken ("a leg session which lasted an hour", "wanneer ik loop
    // doet het pijn"): a question only with the verb or noun after them.
    r'which (one|ones|should|can|could|do|does|would|will|'
    r'painkiller|painkillers|medicine|tablet|tablets|exercise|exercises|'
    r'stretch|stretches|doctor|food|foods)|'
    r'ok to|okay to|fine to|allowed to|wondering|mag ik|kan ik|moet ik|'
    r'zou ik|is het|is dit|is dat|hoe lang|hoeveel|hoe vaak|'
    r'wanneer (kan|kun|moet|mag|is|zal|ga|wordt|zou|heb|word|zijn)|'
    r'wat kan|wat moet|welke|mag dat|kan dat|kan het|vraag)\b',
  );

  static bool isQuestion(String text) =>
      text.contains('?') ||
      _whichStarts.hasMatch(text.toLowerCase()) ||
      _question.hasMatch(TextUtils.normalize(text.replaceAll("'", ' ')));

  /// "Which is better, ice or heat": a question when it starts a sentence;
  /// "a quad focused workout which is no surprise" is not.
  static final RegExp _whichStarts = RegExp(
    r'(^|[.!?\n]\s*)\s*which (is|are|was|were)\b',
  );

  /// The answer to [text] in [languageCode], or null. With [context] (the
  /// rest of the entry), every group may match in the entry, but the
  /// question itself must match at least one ("kan dat wachten?" after a
  /// blood pressure reading), so a question about something else doesn't
  /// get an answer about the entry. With [topicInQuestion], the question
  /// must name the topic, not only "how long" or "is that normal".
  /// [skip]: answers already given.
  LibraryAnswer? match(
    String text,
    String languageCode, {
    String context = '',
    Set<String> skip = const {},
    bool topicInQuestion = true,
  }) {
    final normalized = TextUtils.normalize(text.replaceAll("'", ' '));
    final whole = context.isEmpty
        ? normalized
        : TextUtils.normalize('$context\n$text'.replaceAll("'", ' '));
    final asked = isQuestion(text);
    for (final e in _entries) {
      if (skip.contains(e.id)) continue;
      if (e.needsQuestion && !asked) continue;
      if (!e.groups.every((g) => g.hasMatch(whole))) continue;
      // The question must name the topic itself: "is that normal?" after
      // back pain is not a question about back pain ("how long", "normal"
      // and "dose" are generic parts).
      if (context.isNotEmpty &&
          ![
            for (final (i, g) in e.groups.indexed)
              if (!topicInQuestion || !e.generic.contains(i)) g,
          ].any((g) => g.hasMatch(normalized))) {
        continue;
      }
      // The pages are in the language of the text, for the user's country
      // where there are any.
      final textLanguage = e.answers.containsKey(languageCode)
          ? languageCode
          : 'en';
      final answer = e.answers[textLanguage];
      if (answer == null) continue;
      return LibraryAnswer(
        id: e.id,
        kind: e.kind,
        text: answer,
        sources: _forCountry(e.sources, textLanguage) ?? const [],
      );
    }
    return null;
  }
}

class _Entry {
  const _Entry({
    required this.id,
    required this.kind,
    required this.groups,
    required this.answers,
    required this.sources,
    required this.needsQuestion,
    this.generic = const {},
  });

  final String id;
  final String kind;
  final List<RegExp> groups;
  final Map<String, String> answers;

  /// (title, url) per language to read more: InformedHealth or Mayo Clinic
  /// pages for English, Thuisarts or Apotheek.nl for Dutch.
  final Map<String, List<(String, String)>> sources;
  final bool needsQuestion;

  /// Groups that only say what kind of question it is ("how long").
  final Set<int> generic;
}
