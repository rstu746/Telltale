import 'dart:convert';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_severity.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/entry_settling.dart';

/// One row of the GP report's KEY NUMBERS table.
class KeyNumber {
  const KeyNumber({
    required this.key,
    required this.label,
    required this.days,
    required this.episodes,
    this.worst,
    this.previousDays,
  });

  /// [ComplaintCounts.keyOf] of the complaint.
  final String key;
  final String label;

  /// Days with an entry about it.
  final int days;

  /// Episodes on the timeline ([ComplaintTimeline]).
  final int episodes;

  /// The worst rating the patient gave it, 0 to 10; null when never rated.
  final int? worst;

  /// Days with it in the period before, of the same length; null when
  /// nothing was written then (no comparison).
  final int? previousDays;
}

/// One week of the timeline on page 2: Monday, and per complaint the days
/// and worst rating that week.
class ReportWeek {
  const ReportWeek(this.monday, this.items, {required this.logged});

  final DateTime monday;
  final List<({String key, String label, int days, int? worst})> items;

  /// Days that week with any entry.
  final int logged;
}

/// The counts of the GP visit report, from the same layer every screen
/// uses ([ComplaintCounts], [ComplaintTimeline], [ComplaintSeverity]), so
/// the report and the app agree.
class GpReport {
  const GpReport._();

  /// How far back "since last visit" goes at most.
  static const int maxDays = 365;

  /// Rows shown at most in KEY NUMBERS; the rest are counted in one line.
  static const int maxKeyNumbers = 10;

  /// The start of the default period: the day of the last visit, or the
  /// first entry, and never more than [maxDays] back.
  static DateTime defaultFrom({
    required DateTime now,
    DateTime? lastVisit,
    DateTime? firstEntry,
  }) {
    final today = DateTime(now.year, now.month, now.day);
    final earliest = Days.add(today, -(maxDays - 1));
    final start = lastVisit ?? firstEntry ?? today;
    final day = DateTime(start.year, start.month, start.day);
    return day.isBefore(earliest) ? earliest : day;
  }

  /// Every complaint in [entries] with its days, episodes, worst rating
  /// and the days in [previous] (null [previous]: nothing to compare with),
  /// most days first. Urgent ones are left out: they have their own
  /// section.
  static List<KeyNumber> keyNumbers(
    List<Chat> entries, {
    List<Chat>? previous,
    required String Function(Topic) label,
    String Function(Chat)? textOf,
    bool Function(Chat)? alarmed,
    String Function(String key)? translate,
  }) {
    final counts = ComplaintCounts.of(
      entries,
      label: label,
      textOf: textOf,
      alarmed: alarmed,
      translate: translate,
    );
    final spans = ComplaintCounts.spans(
      entries,
      label: label,
      textOf: textOf,
      alarmed: alarmed,
    );
    final before = previous == null || previous.isEmpty
        ? null
        : ComplaintCounts.spans(
            previous,
            label: label,
            textOf: textOf,
            alarmed: alarmed,
          );
    final timeline = ComplaintTimeline(
      entries,
      textOf: textOf,
      alarmed: alarmed,
    );
    final byId = {for (final c in entries) c.id: c};
    final episodes = <String, int>{};
    for (final e in timeline.episodes) {
      // Part of a long-term condition: counted under it, as the counts do.
      final condition = byId[e.entryIds.first]?.conditionLinks[e.key];
      final key = condition == null ? e.key : 'condition:$condition|${e.key}';
      episodes[key] = (episodes[key] ?? 0) + 1;
    }
    final worst = <String, int>{};
    for (final c in entries) {
      for (final r in ComplaintSeverity.listOf(
        c,
        textOf?.call(c) ?? '',
        label: label,
        alarmed: alarmed?.call(c) ?? false,
        givenOnly: true,
      )) {
        if (worst[r.key] == null || r.value > worst[r.key]!) {
          worst[r.key] = r.value;
        }
      }
    }
    final rows = [
      for (final c in counts)
        if (!c.key.startsWith('alarm|') &&
            // A run is something the user did, not a complaint.
            c.domain != HealthDomain.fitness &&
            spans[c.key] != null)
          KeyNumber(
            key: c.key,
            label: c.label,
            days: spans[c.key]!.days,
            // Written about on a day is at least one episode.
            episodes: (episodes[c.key] ?? 0) < 1 ? 1 : episodes[c.key]!,
            worst: worst[c.key],
            previousDays: before == null ? null : before[c.key]?.days ?? 0,
          ),
    ];
    rows.sort((a, b) {
      final byDays = b.days.compareTo(a.days);
      return byDays != 0 ? byDays : a.label.compareTo(b.label);
    });
    return rows;
  }

  /// The weeks from [from] to [to], Monday first, with what came up in
  /// each; weeks with no entry have no items.
  static List<ReportWeek> weeks(
    List<Chat> entries, {
    required DateTime from,
    required DateTime to,
    required String Function(Topic) label,
    String Function(Chat)? textOf,
    bool Function(Chat)? alarmed,
    String Function(String key)? translate,
  }) {
    DateTime monday(DateTime d) {
      final day = DateTime(d.year, d.month, d.day);
      return Days.add(day, -(day.weekday - 1));
    }

    final names = {
      for (final c in ComplaintCounts.of(
        entries,
        label: label,
        textOf: textOf,
        alarmed: alarmed,
        translate: translate,
      ))
        c.key: c.label,
    };
    final byWeek = <DateTime, List<Chat>>{};
    for (final c in entries) {
      (byWeek[monday(c.createdAt)] ??= []).add(c);
    }
    final out = <ReportWeek>[];
    for (var w = monday(from); !w.isAfter(to); w = Days.add(w, 7)) {
      final week = byWeek[w] ?? const <Chat>[];
      final spans = ComplaintCounts.spans(
        week,
        label: label,
        textOf: textOf,
        alarmed: alarmed,
      );
      final worst = <String, int>{};
      for (final c in week) {
        for (final r in ComplaintSeverity.listOf(
          c,
          textOf?.call(c) ?? '',
          label: label,
          alarmed: alarmed?.call(c) ?? false,
          givenOnly: true,
        )) {
          if (worst[r.key] == null || r.value > worst[r.key]!) {
            worst[r.key] = r.value;
          }
        }
      }
      final items = [
        for (final e in spans.entries)
          if (!e.key.startsWith('alarm|'))
            (
              key: e.key,
              label: names[e.key] ?? e.key,
              days: e.value.days,
              worst: worst[e.key],
            ),
      ]..sort((a, b) => b.days.compareTo(a.days));
      out.add(
        ReportWeek(
          w,
          items,
          logged: {
            for (final c in week)
              DateTime(c.createdAt.year, c.createdAt.month, c.createdAt.day),
          }.length,
        ),
      );
    }
    return out;
  }
}

/// What the user chose in the review before sharing: entries left out of
/// the report, alarms left out, and entries quoted in their own words.
/// Only the report changes; the journal keeps everything. Kept on the
/// phone (encrypted settings, in the backup).
class ReportChoices {
  const ReportChoices({
    this.removed = const {},
    this.alarmsRemoved = const {},
    this.ownWords = const {},
    this.kept = const {},
  });

  static const String key = 'reportChoices';

  /// Entries left out of the report.
  final Set<String> removed;

  /// Entries whose alarm is left out of the report (the entry stays).
  final Set<String> alarmsRemoved;

  /// Entries quoted in the patient's own words (opt-in per entry).
  final Set<String> ownWords;

  /// Entries the user looked at and kept: not asked about again.
  final Set<String> kept;

  static ReportChoices load() {
    try {
      final raw = Database.getSetting<String>(key);
      if (raw == null) return const ReportChoices();
      final j = jsonDecode(raw);
      if (j is! Map) return const ReportChoices();
      Set<String> set(String k) => {
        for (final x in (j[k] as List?) ?? const []) '$x',
      };
      return ReportChoices(
        removed: set('removed'),
        alarmsRemoved: set('alarmsRemoved'),
        ownWords: set('ownWords'),
        kept: set('kept'),
      );
    } catch (_) {
      // No database (tests of the builder alone) or an old value.
      return const ReportChoices();
    }
  }

  Future<void> save() => Database.setSetting(
    key,
    jsonEncode({
      'removed': removed.toList(),
      'alarmsRemoved': alarmsRemoved.toList(),
      'ownWords': ownWords.toList(),
      'kept': kept.toList(),
    }),
  );

  ReportChoices copyWith({
    Set<String>? removed,
    Set<String>? alarmsRemoved,
    Set<String>? ownWords,
    Set<String>? kept,
  }) => ReportChoices(
    removed: removed ?? this.removed,
    alarmsRemoved: alarmsRemoved ?? this.alarmsRemoved,
    ownWords: ownWords ?? this.ownWords,
    kept: kept ?? this.kept,
  );

  static Set<String> _toggle(Set<String> s, String id, bool on) => {
    for (final x in s)
      if (x != id) x,
    if (on) id,
  };

  ReportChoices remove(String id, bool on) =>
      copyWith(removed: _toggle(removed, id, on), kept: _toggle(kept, id, !on));

  ReportChoices removeAlarm(String id, bool on) => copyWith(
    alarmsRemoved: _toggle(alarmsRemoved, id, on),
    kept: _toggle(kept, id, !on),
  );

  ReportChoices quote(String id, bool on) =>
      copyWith(ownWords: _toggle(ownWords, id, on));
}

/// What the review before sharing lists.
class ReportReview {
  const ReportReview._();

  /// Whether the app was unsure about an entry's complaints: the first
  /// reply asked something and the user never answered, so the first guess
  /// stands. A flag on the entry can replace this (a confidence level per
  /// tag); until then this is the app's own record of being unsure.
  static bool Function(Chat chat, List<Message> messages) isUnsure =
      defaultUnsure;

  static bool defaultUnsure(Chat chat, List<Message> messages) {
    if (!chat.isClassified) return false;
    // Guesses on the receipt not yet tapped: counted nowhere, but worth a
    // look before sharing.
    if (chat.guesses.isNotEmpty) return true;
    if (chat.classificationConfirmed) return false;
    final firstReply = messages.indexWhere((m) => !m.isByUser);
    if (firstReply < 0) return false;
    if (!EntrySettling.asks(messages[firstReply].content)) return false;
    return !messages.skip(firstReply + 1).any((m) => m.isByUser);
  }
}

/// Checks the optional summary the on-device model drafts from a numbered
/// fact list: every sentence must cite facts that exist ("[2]"), use only
/// numbers, complaints and medicines from those facts, and say no cause or
/// advice. What fails is left out; with fewer than [minSentences] left,
/// the app's own summary is used.
class SummaryVerifier {
  SummaryVerifier({
    required this.facts,
    this.knownNames = const {},
    this.languageCode = 'en',
  });

  /// The numbered facts the model was given, 1-based in the prompt.
  final List<String> facts;

  /// Every complaint and medicine name in the journal: a sentence that
  /// names one not in the facts it cites is left out.
  final Set<String> knownNames;
  final String languageCode;

  static const int minSentences = 2;
  static const int maxSentences = 5;

  static final RegExp _banned = RegExp(
    r'\b(because|caus\w*|due to|suggest\w*|likel\w*|probabl\w*|should|'
    r'indicat\w*|sign of|trigger\w*|diagnos\w*|'
    r'omdat|doordat|veroorza\w*|wijst op|duidt op|waarschijnlijk|'
    r'moet|moeten|zou moeten|zouden moeten|teken van|door de|komt door|'
    r'diagnose\w*)\b',
    caseSensitive: false,
  );

  static final RegExp _citation = RegExp(r'\[(\d+(?:\s*,\s*\d+)*)\]');
  static final RegExp _number = RegExp(r'\d+(?:[.,]\d+)?');

  /// The fact list as the model sees it.
  String get prompt =>
      [for (final (i, f) in facts.indexed) '[${i + 1}] $f'].join('\n');

  /// The sentences of [draft] that pass, without their citations, or null
  /// when fewer than [minSentences] pass.
  List<String>? check(String draft) {
    final sentences = draft
        .replaceAll('\n', ' ')
        // "on 5 days. [2]" is "on 5 days [2]."
        .replaceAllMapped(
          RegExp(r'([.!?])\s*(\[\d+(?:\s*,\s*\d+)*\])'),
          (m) => ' ${m[2]}${m[1]}',
        )
        .split(RegExp(r'(?<=[.!?])\s+(?=[A-Z0-9À-Þ\["“])'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty);
    final out = <String>[];
    for (final s in sentences) {
      if (out.length == maxSentences) break;
      if (_passes(s) case final clean?) out.add(clean);
    }
    return out.length < minSentences ? null : out;
  }

  String? _passes(String sentence) {
    final cited = <int>{};
    for (final m in _citation.allMatches(sentence)) {
      for (final n in m.group(1)!.split(',')) {
        cited.add(int.parse(n.trim()));
      }
    }
    if (cited.isEmpty || cited.any((n) => n < 1 || n > facts.length)) {
      return null;
    }
    final text = sentence
        .replaceAll(_citation, '')
        .replaceAllMapped(RegExp(r'\s+([.,;:!?])'), (m) => m[1]!)
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
    if (!RegExp(r'[a-zA-Zà-ÿ]{2}').hasMatch(text)) return null;
    if (_banned.hasMatch(text)) return null;
    final source = [for (final n in cited) facts[n - 1]].join(' ');
    // Every number must be in the facts it cites ("8/10": 8 and 10).
    final allowed = {
      for (final m in _number.allMatches(source)) _norm(m.group(0)!),
    };
    for (final m in _number.allMatches(text)) {
      if (!allowed.contains(_norm(m.group(0)!))) return null;
    }
    // Every complaint, medicine and month name must be in those facts.
    final lowerSource = source.toLowerCase();
    final lower = text.toLowerCase();
    for (final name in knownNames) {
      final n = name.toLowerCase().trim();
      if (n.length < 3) continue;
      if (_mentions(lower, n) && !_mentions(lowerSource, n)) return null;
    }
    for (final month in _months) {
      if (_mentions(lower, month) && !_mentions(lowerSource, month)) {
        return null;
      }
    }
    return text;
  }

  static bool _mentions(String text, String word) => RegExp(
    '(^|[^a-zà-ÿ])${RegExp.escape(word)}(\$|[^a-zà-ÿ])',
  ).hasMatch(text);

  static String _norm(String n) => n.replaceAll(',', '.');

  static const List<String> _months = [
    'january',
    'february',
    'march',
    'april',
    'june',
    'july',
    'august',
    'september',
    'october',
    'november',
    'december',
    'januari',
    'februari',
    'maart',
    'mei',
    'juni',
    'juli',
    'augustus',
    'oktober',
  ];
}

/// The on-device model writing from a digest (the numbered facts).
typedef SummaryWriter =
    Future<String?> Function(
      String digest, {
      required String languageCode,
      String Function(int maxChars)? shorter,
    });

/// Asks [write] for a summary of [verifier]'s facts and keeps only the
/// sentences that pass; null when fewer than two pass (the app's own
/// summary is used then).
Future<String?> writeSummaryDraft(
  SummaryWriter write,
  SummaryVerifier verifier, {
  required String languageCode,
}) async {
  if (verifier.facts.isEmpty) return null;
  final text = await write(verifier.prompt, languageCode: languageCode);
  if (text == null) return null;
  return verifier.check(text)?.join(' ');
}

/// Why an entry is in the review before sharing.
enum ReviewKind {
  /// The app was unsure about its complaints.
  unsure,

  /// Urgent help was advised and the user has not looked at it since.
  alarm,

  /// It can be quoted in the patient's own words (opt-in).
  ownWords,
}

/// One line of the review before sharing.
class ReviewItem {
  const ReviewItem({
    required this.kind,
    required this.chatId,
    required this.at,
    required this.text,
  });

  final ReviewKind kind;
  final String chatId;
  final DateTime at;

  /// The entry's title (unsure), or the user's own words (alarm, own words).
  final String text;
}

/// A kind of report the user can make. The GP report is always there;
/// other reports (for a pack: headache, blood pressure) register here.
class ReportType {
  const ReportType({
    required this.id,
    required this.titleKey,
    this.route,
    this.needsPlan = false,
  });

  final String id;
  final String titleKey;

  /// Where the report opens; null for the GP report page itself.
  final String? route;

  /// Only with a plan or the trial. The GP report never needs one.
  final bool needsPlan;

  static const ReportType gp = ReportType(id: 'gp', titleKey: 'gp.title');

  static final List<ReportType> _all = [gp];

  /// Every report type, the GP report first.
  static List<ReportType> get all => List.unmodifiable(_all);

  /// Adds a report type (replaces one with the same id).
  static void register(ReportType type) {
    _all
      ..removeWhere((t) => t.id == type.id)
      ..add(type);
  }
}

/// The translate function pack lines are written with.
typedef PackTranslate =
    String Function(String key, {Map<String, String>? args});

/// Writes the lines of one pack for a period.
typedef PackLineSource =
    List<String> Function(DateTime from, DateTime to, PackTranslate t);

/// One line per active pack on page 1 of the GP report ("Migraine pack
/// since 3 Oct: 9 attacks"). Packs register a source; without any the
/// section is left out.
class PackLines {
  const PackLines._();

  static final List<PackLineSource> _sources = [];

  static void register(PackLineSource source) => _sources.add(source);

  static void clear() => _sources.clear();

  static List<String> of(DateTime from, DateTime to, PackTranslate t) => [
    for (final s in _sources) ...s(from, to, t),
  ];
}
