import 'dart:math' as math;

import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/pattern_engine.dart';
import 'package:advice_log/services/patterns/pattern_words.dart';
import 'package:advice_log/services/patterns/things.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/timings.dart';
import 'package:advice_log/services/translator.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

/// A possible link the app noticed across the journal: a complaint, the
/// thing that may go with it, a plain observation, and the days it rests
/// on. Always "possible": an observation about the user's own entries,
/// never a cause, a diagnosis or advice.
class SpottedLink {
  const SpottedLink({
    required this.complaintId,
    required this.thingId,
    required this.observation,
    required this.dates,
    required this.byModel,
  });

  /// Feature ids in the [DayTable]: "cx:pain|headache", "th:little_water".
  final String complaintId;
  final String thingId;

  /// One plain sentence, without counts: "Your headaches mostly came on
  /// days you drank very little water."
  final String observation;

  /// The days it rests on, oldest first: at least two different entries.
  final List<DateTime> dates;

  /// Read by the on-device model (false: the app's own rules).
  final bool byModel;

  String get id => '$thingId>$complaintId';

  Map<String, Object> toJson() => {
    'complaint': complaintId,
    'thing': thingId,
    'observation': observation,
    'dates': [for (final d in dates) _iso(d)],
    'model': byModel,
  };

  static SpottedLink? fromJson(Object? j) {
    if (j is! Map) return null;
    final c = j['complaint'], t = j['thing'], o = j['observation'];
    final d = j['dates'];
    if (c is! String || t is! String || o is! String || d is! List) {
      return null;
    }
    return SpottedLink(
      complaintId: c,
      thingId: t,
      observation: o,
      dates: [
        for (final x in d)
          if (DateTime.tryParse('$x') case final day?) day,
      ],
      byModel: j['model'] == true,
    );
  }

  @override
  String toString() => '$id: $observation ${dates.map(_iso).join(',')}';
}

String _iso(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

/// Reads across the whole journal for possible links, the way a person
/// would read between the lines: headaches on the days with very little
/// water, a sore knee after the long runs. With the on-device model when
/// it is installed; with a small set of built-in rules otherwise.
///
/// It never reads one entry on its own: it starts at [minEntries] entries,
/// reads the whole window one complaint at a time ([readByComplaint]),
/// and every link must rest on at least
/// two different days whose entries hold both the complaint and the thing
/// (that day or the day before). A link whose days don't hold up, or whose
/// words name a cause, an illness or advice, is dropped.
class PatternReader {
  PatternReader(this._engine);

  final LlmEngine? Function() _engine;

  /// No patterns before this many journal entries.
  static const int minEntries = 5;

  /// The days read, back from today.
  static const int windowDays = 45;

  /// Links kept at most.
  static const int maxLinks = 5;

  /// Days a link must rest on.
  static const int minDays = 2;

  /// Days a link needs, the model's and the app's own: two days that
  /// shared an entry ("wine with dinner, tired") are too often chance. In
  /// the pattern trial every false link on a control rested on two.
  static const int minLinkDays = 3;

  /// Characters of digest the model gets at most (newest days kept).
  static const int maxDigest = 2400;

  /// Complaints read, one at a time, most days first.
  static const int maxComplaints = 3;

  /// Links one complaint's read gives at most.
  static const int maxLinksPerComplaint = 2;

  /// Characters of one complaint's digest at most.
  static const int maxComplaintDigest = 1500;

  /// Days without the complaint given for contrast at most.
  static const int contrastDays = 6;

  /// Tokens one complaint's reply may take: two links with a sentence
  /// and their dates.
  static const int complaintOutputTokens = 300;

  bool get hasModel => _engine() != null;

  /// The links in [table]: the model's when it is installed and its read
  /// works, the built-in rules' otherwise. [previous]: the model's earlier
  /// links, given back so it can keep, change or drop them. [details]:
  /// what the user added about a complaint on a day (where, what it felt
  /// like, what they were doing), when known.
  Future<List<SpottedLink>> read({
    required DayTable table,
    required PatternWords words,
    required int entries,
    required Translate translate,
    List<SpottedLink> previous = const [],
    Map<DateTime, List<String>> details = const {},
    String languageCode = 'en',
  }) async {
    if (entries < minEntries) return const [];
    return (await readByComplaint(
          table: table,
          words: words,
          entries: entries,
          previous: previous,
          details: details,
          languageCode: languageCode,
        ))?.links ??
        rules(table, words, translate: translate);
  }

  /// What the model reads in [table], one complaint at a time: the
  /// [maxComplaints] complaints with the most days in the window, each
  /// with only its own days (and the day before and after) and a few days
  /// without it, for at most [maxLinksPerComplaint] links. Smaller reads
  /// than one over everything, so each fits the model's window with room
  /// to answer, and one that fails costs only its complaint.
  ///
  /// Grounded as [readByModel]. Null without a model or when every read
  /// failed (what was shown before stays). [stop] is asked before each
  /// complaint (an entry is being saved): then the read ends early, and
  /// [complete] is false.
  Future<({List<SpottedLink> links, bool complete})?> readByComplaint({
    required DayTable table,
    required PatternWords words,
    required int entries,
    List<SpottedLink> previous = const [],
    Map<DateTime, List<String>> details = const {},
    String languageCode = 'en',
    bool Function()? stop,
    void Function(String complaintId, String thingId)? onShort,
  }) async {
    if (entries < minEntries) {
      return (links: const <SpottedLink>[], complete: true);
    }
    final engine = _engine();
    if (engine == null) return null;
    final names = nameMap(table, words);
    final out = <SpottedLink>[];
    var worked = 0, tried = 0;
    final complaints = topComplaints(table);
    for (final c in complaints) {
      if (stop?.call() ?? false) {
        return worked == 0 && tried > 0 ? null : (links: out, complete: false);
      }
      tried++;
      final label = _label(table, words, c.id);
      final text = complaintDigest(table, words, c.id, details: details);
      try {
        final json = await Timings.measure(
          TimingKind.readerPass,
          () => engine.json(
            system: system(languageCode, links: maxLinksPerComplaint),
            prompt: complaintPrompt(
              label,
              text,
              [
                for (final l in previous)
                  if (l.complaintId == c.id) l,
              ],
              table,
              words,
            ),
            schema: complaintSchema,
            maxOutputTokens: complaintOutputTokens,
          ),
        );
        worked++;
        final found = ground(
          json,
          table,
          names,
          words: words,
          complaintLabel: (id) => _label(table, words, id),
          onShort: onShort,
        );
        // Only links about the complaint read: another one in its days
        // gets its own read.
        out.addAll(
          found
              .where(
                (l) => l.complaintId == c.id && !out.any((x) => x.id == l.id),
              )
              .take(maxLinksPerComplaint),
        );
      } on LlmException catch (e) {
        debugPrint('Reading ${c.id} failed; what was shown stays: $e');
      } catch (e) {
        debugPrint('Reading ${c.id} failed: $e');
      }
    }
    if (tried > 0 && worked == 0) return null;
    return (links: out, complete: true);
  }

  /// The complaints (and low mood or energy) to read, most days in the
  /// window first, each on at least [minDays] days: fewer can't show a
  /// link. At most [maxComplaints].
  static List<Feature> topComplaints(DayTable t) {
    final from = Days.add(t.rows.last.day, -(windowDays - 1));
    final days = <String, int>{};
    final newest = <String, int>{};
    for (final (i, r) in t.rows.indexed) {
      if (r.day.isBefore(from)) continue;
      for (final e in r.values.entries) {
        if (!e.value) continue;
        final f = t.features[e.key];
        if (f == null || !_isComplaint(f)) continue;
        days[f.id] = (days[f.id] ?? 0) + 1;
        newest[f.id] = i;
      }
    }
    final ids = [
      for (final e in days.entries)
        if (e.value >= minDays) e.key,
    ];
    ids.sort((a, b) {
      final byDays = days[b]!.compareTo(days[a]!);
      if (byDays != 0) return byDays;
      final byNewest = newest[b]!.compareTo(newest[a]!);
      return byNewest != 0 ? byNewest : a.compareTo(b);
    });
    return [for (final id in ids.take(maxComplaints)) t.features[id]!];
  }

  static bool _isComplaint(Feature f) =>
      f.kind == FeatureKind.complaint ||
      f.kind == FeatureKind.moodLow ||
      f.kind == FeatureKind.energyLow;

  /// What the model reads in [table] in one read over every complaint,
  /// grounded; null without a model, or when the read failed (cut off,
  /// refused, an error): then nothing was read, and what was shown before
  /// stays. The app reads one complaint at a time ([readByComplaint]),
  /// which is smaller and fails less; this stays for comparing the two.
  Future<List<SpottedLink>?> readByModel({
    required DayTable table,
    required PatternWords words,
    required int entries,
    List<SpottedLink> previous = const [],
    Map<DateTime, List<String>> details = const {},
    String languageCode = 'en',
    void Function(String complaintId, String thingId)? onShort,
  }) async {
    if (entries < minEntries) return const [];
    final engine = _engine();
    if (engine == null) return null;
    final names = nameMap(table, words);
    final text = digest(table, words, details: details);
    try {
      final json = await engine.json(
        system: system(languageCode),
        prompt: prompt(text, previous, table, words),
        schema: schema,
        // Up to five links, each with a sentence and its dates: 200
        // tokens cut the reply off before the JSON was complete. With
        // the digest capped at maxDigest this fits a 2048-token window.
        maxOutputTokens: 600,
      );
      return ground(
        json,
        table,
        names,
        words: words,
        complaintLabel: (id) => _label(table, words, id),
        onShort: onShort,
      );
    } on LlmException catch (e) {
      debugPrint('Pattern reading failed; what was shown stays: $e');
    } catch (e) {
      debugPrint('Pattern reading failed: $e');
    }
    return null;
  }

  /// What to show after a read: the links [read] now, and the model's
  /// [previous] links that still hold on [t] (at least [minLinkDays] of their
  /// days still have the complaint, and the thing that day or the day
  /// before). So a link doesn't come and go from one entry to the next
  /// while its days haven't changed. At most [maxLinks], the newest days
  /// first.
  static List<SpottedLink> keep(
    List<SpottedLink> read,
    List<SpottedLink> previous,
    DayTable t, {
    required PatternWords words,
  }) {
    final out = [...read];
    final from = Days.add(t.rows.last.day, -(windowDays - 1));
    for (final l in previous) {
      if (!l.byModel || out.any((x) => x.id == l.id)) continue;
      final c = t.features[l.complaintId], th = t.features[l.thingId];
      if (c == null || th == null || !c.outcome || !th.exposure) continue;
      final days = [
        for (final d in l.dates)
          if (!d.isBefore(from) && holds(t, l.complaintId, l.thingId, d)) d,
      ];
      if (separateTimes(t, l.thingId, days) < minLinkDays) continue;
      if (!fits(l.observation, _label(t, words, l.complaintId))) continue;
      out.add(
        SpottedLink(
          complaintId: l.complaintId,
          thingId: l.thingId,
          observation: l.observation,
          dates: days,
          byModel: true,
        ),
      );
    }
    if (out.length <= maxLinks) return out;
    // Too many: the ones with the newest days stay (this read's before
    // older ones on a tie), in the order they were.
    final order = {for (var i = 0; i < out.length; i++) out[i].id: i};
    final kept = {
      for (final l
          in [...out]..sort((a, b) {
            final byDay = b.dates.last.compareTo(a.dates.last);
            return byDay != 0 ? byDay : order[a.id]!.compareTo(order[b.id]!);
          }))
        l.id,
    }.take(maxLinks).toSet();
    return [
      for (final l in out)
        if (kept.contains(l.id)) l,
    ];
  }

  static String _label(DayTable t, PatternWords w, String id) {
    final f = t.features[id];
    return f == null ? '' : w.featureName(f);
  }

  // ------------------------------------------------------------- the model

  static const Map<String, dynamic> schema = {
    'type': 'object',
    'properties': {
      'links': {
        'type': 'array',
        'maxItems': maxLinks,
        'items': {
          'type': 'object',
          'properties': {
            'complaint': {'type': 'string'},
            'thing': {'type': 'string'},
            'observation': {'type': 'string'},
            'dates': {
              'type': 'array',
              'items': {'type': 'string'},
            },
          },
          'required': ['complaint', 'thing', 'observation', 'dates'],
        },
      },
    },
    'required': ['links'],
  };

  /// The same as [schema], for one complaint's read.
  static const Map<String, dynamic> complaintSchema = {
    'type': 'object',
    'properties': {
      'links': {
        'type': 'array',
        'maxItems': maxLinksPerComplaint,
        'items': {
          'type': 'object',
          'properties': {
            'complaint': {'type': 'string'},
            'thing': {'type': 'string'},
            'observation': {'type': 'string'},
            'dates': {
              'type': 'array',
              'items': {'type': 'string'},
            },
          },
          'required': ['complaint', 'thing', 'observation', 'dates'],
        },
      },
    },
    'required': ['links'],
  };

  static String system(String languageCode, {int links = maxLinks}) {
    final language = languageCode == 'nl' ? 'Dutch' : 'English';
    return 'You read a personal health journal, day by day, the way a '
        'thoughtful friend would, and notice possible links between a '
        'complaint and something else in the person\'s days: what they ate '
        'or drank (or didn\'t), sleep, work and stress, exercise, weather, '
        'screens, people, their period. Read between the lines and use what '
        'commonly goes together (for example very little water and '
        'headaches, late nights and migraines, long runs and knee pain, '
        'skipped meals and dizziness), but only where these entries show '
        'it on at least two different days. '
        'For each link give "complaint" and "thing" copied exactly from the '
        'names in the journal, the "dates" (YYYY-MM-DD) of the days it '
        'rests on, and one short, warm "observation" in $language '
        'addressed to the person ("you"), about their own entries, without '
        'numbers, e.g. "Your headaches mostly came on days you drank very '
        'little water." '
        'Never say something causes, triggers or is linked to something. '
        'Never name an illness, condition or diagnosis, never give advice, '
        'never predict. At most $links links; none is fine.';
  }

  /// One complaint's read: the complaint, its days, and its links from
  /// before.
  static String complaintPrompt(
    String complaint,
    String digest,
    List<SpottedLink> previous,
    DayTable t,
    PatternWords w,
  ) {
    final before = [
      for (final l in previous)
        if (t.features[l.complaintId] != null && t.features[l.thingId] != null)
          '- ${_label(t, w, l.complaintId)} / ${_label(t, w, l.thingId)}: '
              '${l.observation}',
    ];
    return [
      'Complaint to look at: $complaint',
      'Journal (the days with it, the day before and after, and some days '
          'without it):',
      digest,
      if (before.isNotEmpty) ...[
        '',
        'Links you noticed before (keep, update or drop each, as the '
            'journal now shows):',
        ...before,
      ],
    ].join('\n');
  }

  static String prompt(
    String digest,
    List<SpottedLink> previous,
    DayTable t,
    PatternWords w,
  ) {
    final before = [
      for (final l in previous)
        if (t.features[l.complaintId] != null && t.features[l.thingId] != null)
          '- ${_label(t, w, l.complaintId)} / ${_label(t, w, l.thingId)}: '
              '${l.observation}',
    ];
    return [
      'Journal:',
      digest,
      if (before.isNotEmpty) ...[
        '',
        'Links you noticed before (keep, update or drop each, as the '
            'journal now shows):',
        ...before,
      ],
    ].join('\n');
  }

  /// The journal day by day, compact: complaints with what the user added
  /// about them, and everything else the day held. Newest days kept when
  /// it is too long.
  static String digest(
    DayTable t,
    PatternWords w, {
    Map<DateTime, List<String>> details = const {},
  }) {
    final from = Days.add(t.rows.last.day, -(windowDays - 1));
    final lines = <String>[
      for (final r in t.rows)
        if (r.logged && !r.day.isBefore(from))
          _line(t, w, r, details[Days.start(r.day)] ?? const []),
    ];
    final kept = <String>[];
    var size = 0;
    for (final l in lines.reversed) {
      if (size + l.length + 1 > maxDigest) break;
      kept.insert(0, l);
      size += l.length + 1;
    }
    return kept.join('\n');
  }

  /// One day of a digest: its complaints with what the user added about
  /// them ([said]), and everything else the day held.
  static String _line(DayTable t, PatternWords w, DayRow r, List<String> said) {
    final complaints = <String>[], other = <String>[];
    for (final e in r.values.entries) {
      if (!e.value) continue;
      final f = t.features[e.key];
      if (f == null) continue;
      final name = w.featureName(f);
      if (_isComplaint(f)) {
        complaints.add(name);
      } else {
        other.add(name);
      }
    }
    return '${_iso(r.day)}: '
        'complaints: ${complaints.isEmpty ? 'none' : complaints.join(', ')}'
        '${said.isEmpty ? '' : ' (${said.join('; ')})'}; '
        'also: ${other.isEmpty ? 'nothing else noted' : other.join(', ')}';
  }

  /// The digest for one complaint: the logged days with it, the day
  /// before and after each, and up to [contrastDays] other logged days
  /// spread over the window, to compare with. What the user added is kept
  /// for this complaint only. Within [maxChars]: the days without it go
  /// first, then the oldest.
  static String complaintDigest(
    DayTable t,
    PatternWords w,
    String complaintId, {
    Map<DateTime, List<String>> details = const {},
    int maxChars = maxComplaintDigest,
  }) {
    final from = Days.add(t.rows.last.day, -(windowDays - 1));
    final logged = [
      for (final (i, r) in t.rows.indexed)
        if (r.logged && !r.day.isBefore(from)) i,
    ];
    final withIt = {
      for (final i in logged)
        if (t.rows[i][complaintId] == true) i,
    };
    final near = {
      for (final i in withIt) ...[i - 1, i, i + 1],
    }.where((i) => i >= 0 && i < t.rows.length && t.rows[i].logged).toSet();
    final others = [
      for (final i in logged)
        if (!near.contains(i)) i,
    ];
    // Spread over the window, newest kept when there are few.
    final contrast = <int>[];
    if (others.length <= contrastDays) {
      contrast.addAll(others);
    } else {
      for (var k = 0; k < contrastDays; k++) {
        contrast.add(
          others[others.length - 1 - (k * others.length ~/ contrastDays)],
        );
      }
    }
    final label = _label(t, w, complaintId).toLowerCase();
    String line(int i) {
      final r = t.rows[i];
      final said = [
        for (final s in details[Days.start(r.day)] ?? const <String>[])
          if (label.isNotEmpty && s.toLowerCase().startsWith(label)) s,
      ];
      return _line(t, w, r, said);
    }

    // The complaint's own days first, newest first, then the contrast.
    final picked = <int>[];
    var size = 0;
    for (final i in [
      ...(near.toList()..sort((a, b) => b.compareTo(a))),
      ...contrast,
    ]) {
      final l = line(i).length + 1;
      if (size + l > maxChars) continue;
      picked.add(i);
      size += l;
    }
    picked.sort();
    return [for (final i in picked) line(i)].join('\n');
  }

  /// Every name in [t] as the digest writes it, to the feature id.
  static Map<String, String> nameMap(DayTable t, PatternWords w) => {
    for (final f in t.features.values) _norm(w.featureName(f)): f.id,
  };

  static String _norm(String s) => TextUtils.normalize(
    s,
  ).replaceFirst(RegExp(r'^(a|an|the|een|de|het) '), '').trim();

  /// Words an observation must never use: a cause, a diagnosis, a
  /// prediction, advice, a judgement.
  static final RegExp forbidden = RegExp(
    r'\b(caus\w*|trigger\w*|because|due to|leads? to|led to|result\w* in|'
    r'linked|link|diagnos\w*|detect\w*|predict\w*|monitor\w*|'
    r'should|must|try|avoid|risk|disease|disorder|syndrome|condition|'
    r'intoleran\w*|allerg\w*|deficien\w*|you have|you suffer|'
    r'oorzaak|veroorza\w*|doordat|leidt|leidde|diagnose\w*|voorspel\w*|'
    r'moet|moeten|probeer|vermijd\w*|risico|ziekte|aandoening|syndroom|'
    r'intolerantie|allergie\w*|tekort|je hebt|je lijdt)\b',
    caseSensitive: false,
  );

  /// A count in a headline: "3 of 5", "twice", "vier keer".
  static final RegExp _tally = RegExp(
    r'\d|\b(times|twice|keer|tweemaal)\b',
    caseSensitive: false,
  );

  /// Illnesses and conditions an observation must not name (unless it is
  /// the user's own complaint, as they called it).
  static final RegExp conditionWords = RegExp(
    r'\b(dehydrat\w*|uitdroging|anaemi\w*|anemi\w*|bloedarmoede|diabet\w*|'
    r'suikerziekte|hypertension|high blood pressure|hoge bloeddruk|ibs|'
    r'prikkelbare darm|coeliac|celiac|coeliakie|arthritis|artritis|artrose|'
    r'tendinitis|tendonitis|peesontsteking|fibromyalgi\w*|endometriose|'
    r'endometriosis|pcos|thyroid|schildklier|insomni\w*|slapeloosheid|'
    r'depressi\w*|anxiety disorder|angststoornis|burn ?out|'
    r'long covid|pots|lupus|sinusitis|concussion|hersenschudding|'
    r'migraine|tension headache|spanningshoofdpijn|cluster|vertigo|'
    r'reflux|gerd|ulcer|maagzweer|asthma|astma|eczema|eczeem)\b',
    caseSensitive: false,
  );

  /// The model's links, kept only where they hold up: both names are in
  /// the journal, at least [minDays] cited days whose entries hold the
  /// complaint that day and the thing that day or the day before (other
  /// days are left out of the link), and words that describe only.
  /// [onShort] hears of a link left out because fewer than [minDays] of
  /// its days held, though at least one did.
  static List<SpottedLink> ground(
    Map<String, dynamic> json,
    DayTable t,
    Map<String, String> names, {
    required PatternWords words,
    required String Function(String id) complaintLabel,
    void Function(String complaintId, String thingId)? onShort,
  }) {
    final list = json['links'];
    if (list is! List) return const [];
    final out = <SpottedLink>[];
    for (final item in list) {
      if (item is! Map) continue;
      final c = item['complaint'], th = item['thing'];
      final o = item['observation'], d = item['dates'];
      if (c is! String || th is! String || o is! String || d is! List) {
        continue;
      }
      final cId = _find(names, c), tId = _find(names, th);
      if (cId == null || tId == null || cId == tId) continue;
      final cf = t.features[cId], tf = t.features[tId];
      if (cf == null || tf == null || !cf.outcome || !tf.exposure) continue;
      if (circular(cf, tf, words)) continue;
      final days = <DateTime>{};
      for (final x in d) {
        final day = DateTime.tryParse('$x');
        if (day != null && holds(t, cId, tId, Days.start(day))) {
          days.add(Days.start(day));
        }
      }
      final times = separateTimes(t, tId, days);
      if (times < minLinkDays) {
        // One time short: worth asking about on the next entry.
        if (times == minLinkDays - 1) onShort?.call(cId, tId);
        continue;
      }
      final observation = o.trim();
      if (!fits(observation, complaintLabel(cId))) continue;
      final link = SpottedLink(
        complaintId: cId,
        thingId: tId,
        observation: observation,
        dates: days.toList()..sort(),
        byModel: true,
      );
      if (out.any((x) => x.id == link.id)) continue;
      out.add(link);
      if (out.length >= maxLinks) break;
    }
    return out;
  }

  /// A link that says one complaint with another ("neck pain with
  /// shoulder pain", "poor sleep and headaches") or a thing with itself
  /// ("short nights and poor sleep"): not something the user did or had
  /// that a complaint came after.
  static bool circular(Feature complaint, Feature thing, PatternWords w) {
    if (thing.kind == FeatureKind.complaint) return true;
    final name = '${complaint.ref} ${w.featureName(complaint)}'.toLowerCase();
    final aboutSleep = RegExp(r'sleep|slaap|insomn|slept|geslapen');
    final sleepThing =
        thing.kind == FeatureKind.sleepShort ||
        thing.id == 'th:late_night' ||
        thing.id == 'th:night_shift' ||
        thing.id == 'th:${BuiltInThings.shortNight}';
    return sleepThing && aboutSleep.hasMatch(name);
  }

  /// [model]'s links, then the app's own [rules] it left out: a rule link
  /// whose complaint and thing the model didn't name and whose days no
  /// model link about that complaint already covers ([sameDays]), at most
  /// [maxRuleLinksPerComplaint] per complaint and [maxLinks] in all. The
  /// model reads more, the rules miss less: in the trial the rules found
  /// long runs and gardening the model read past.
  ///
  /// With [table]: a rule link on the same days as a model link takes its
  /// place when its thing fits those days clearly better ([sharper]):
  /// "cramp after long rides" (the length only in the phone) rather than
  /// "cramp on days you cycled", which also had the short rides without.
  static List<SpottedLink> withRules(
    List<SpottedLink> model,
    List<SpottedLink> rules, {
    DayTable? table,
  }) {
    final out = [...model];
    for (final r in rules) {
      final same = out.where((l) => l.complaintId == r.complaintId);
      if (same.any((l) => l.thingId == r.thingId)) continue;
      final onSameDays = same
          .where((l) => covered(r.dates, by: l.dates) >= sameDays)
          .toList();
      if (onSameDays.isNotEmpty) {
        if (table != null) {
          final m = onSameDays.first;
          final rf = _fit(table, r), mf = _fit(table, m);
          if (covered(m.dates, by: r.dates) >= sameDays &&
              rf >= mf + sharper &&
              rf >= mf * sharperTimes) {
            out[out.indexOf(m)] = r;
          }
        }
        continue;
      }
      if (out.length >= maxLinks) continue;
      if (same.length >= maxRuleLinksPerComplaint) continue;
      out.add(r);
    }
    return out;
  }

  /// How much more, and how many times as well, a rule link's thing must
  /// fit the complaint's days as the model's ([strengthOf]) to take its
  /// place in [withRules]. In the trial: long rides 0.26, all cycling 0.14.
  static const double sharper = 0.08;
  static const double sharperTimes = 1.5;

  static double _fit(DayTable t, SpottedLink l) {
    if (!t.features.containsKey(l.complaintId) ||
        !t.features.containsKey(l.thingId)) {
      return double.negativeInfinity;
    }
    return math.max(
      strengthOf(evidence(t, l.complaintId, l.thingId)),
      strengthOf(evidence(t, l.complaintId, l.thingId, dayBefore: false)),
    );
  }

  static String? _find(Map<String, String> names, String name) {
    // The model sometimes copies what the user added in brackets too:
    // "headache (behind the eyes; throbbing)".
    final n = _norm(name.replaceAll(RegExp(r'\s*\(.*'), ''));
    if (n.isEmpty) return null;
    if (names[n] case final id?) return id;
    // "headaches" for "headache", "late nights" for "a late night".
    for (final e in names.entries) {
      if (e.key.isEmpty) continue;
      if (n == '${e.key}s' || e.key == '${n}s') return e.value;
    }
    return null;
  }

  /// The complaint was in the entries of [day], and the thing that day or
  /// the day before.
  static bool holds(
    DayTable t,
    String complaintId,
    String thingId,
    DateTime day,
  ) {
    final r = t.rowOf(day);
    if (r == null || r[complaintId] != true) return false;
    if (r[thingId] == true) return true;
    return t.rowOf(Days.add(day, -1))?[thingId] == true;
  }

  /// How many separate times the thing came with or before the complaint
  /// on [days] (each a day [holds] for): every day of the thing counts
  /// once. Pizza on Thursday doesn't make both Thursday's stomach ache and
  /// the same ache still there on Friday a time each. The day before is
  /// tried first, so a thing on two days in a row with the complaint the
  /// day after each counts twice.
  static int separateTimes(
    DayTable t,
    String thingId,
    Iterable<DateTime> days,
  ) {
    final used = <DateTime>{};
    for (final d in days.toList()..sort()) {
      for (final day in [Days.add(d, -1), d]) {
        if (!used.contains(day) && t.rowOf(day)?[thingId] == true) {
          used.add(day);
          break;
        }
      }
    }
    return used.length;
  }

  /// [text] describes only: short, no cause, diagnosis, advice or
  /// prediction, no illness named other than the user's own [complaint],
  /// no percentages and no counts (a headline never tallies: the counts
  /// are for the detail view and the doctor report).
  static bool fits(String text, String complaint) {
    if (text.isEmpty || text.length > 220) return false;
    if (text.contains('%') || _tally.hasMatch(text)) return false;
    if (forbidden.hasMatch(text)) return false;
    final own = complaint.toLowerCase();
    for (final m in conditionWords.allMatches(text)) {
      if (!own.contains(m[0]!.toLowerCase())) return false;
    }
    return true;
  }

  // ------------------------------------------------- without a model: rules

  /// What commonly goes together, as the app reads it without a model:
  /// the things (by key or feature id) and the complaints (by words in
  /// their key or name).
  static final List<(Set<String>, RegExp, String)> builtIn = [
    (
      {'th:little_water'},
      RegExp(r'head|migrain|dizz|duizel|hoofd|tired|fatigue|moe'),
      'water',
    ),
    (
      {'sleep_short', 'th:late_night', 'th:night_shift'},
      RegExp(r'head|migrain|hoofd|tired|fatigue|moe|crash'),
      'sleep',
    ),
    (
      {
        'th:running',
        'th:gym',
        'th:team_sport',
        'th:lifting',
        'act_long',
        'act:run',
        'act:running',
      },
      RegExp(
        r'knee|knie|joint|gewricht|back|rug|ankle|enkel|hip|heup|shin|scheen|calf|kuit',
      ),
      'load',
    ),
    (
      {'th:skipped_meal'},
      RegExp(
        r'dizz|duizel|draaierig|light ?head|faint|flauw|head|hoofd|nause|'
        r'misselijk|shak|trill',
      ),
      'meal',
    ),
    (
      {'th:dairy', 'th:cheese'},
      RegExp(
        r'stomach|digest|tummy|belly|bloat|buik|maag|darm|opgeblazen|'
        r'nause|misselijk|diarr',
      ),
      'dairy',
    ),
    (
      {'th:coffee', 'th:energy_drink'},
      RegExp(r'sleep|slaap|insomn|palpit|hartklop|racing|jitter'),
      'caffeine',
    ),
    (
      {'th:alcohol'},
      // The day after drinking too: tired, flat, low. And the stomach.
      RegExp(
        r'head|hoofd|migrain|sleep|slaap|tired|fatigue|exhaust|moe|uitgeput|'
        r'energ|mood|stemming|somber|neerslachtig|stomach|digest|tummy|belly|'
        r'bloat|buik|maag|opgeblazen',
      ),
      'alcohol',
    ),
    (
      {'th:gardening'},
      RegExp(r'back|rug|knee|knie|hip|heup|shoulder|schouder|wrist|pols'),
      'garden',
    ),
    (
      {'th:swimming'},
      RegExp(r'itch|jeuk|rash|uitslag|skin|huid|eczem|eye|oog|ogen|ear|oor'),
      'pool',
    ),
    (
      {'th:driving', 'th:travel'},
      RegExp(r'neck|nek|shoulder|schouder|back|rug|stiff|stijf'),
      'driving',
    ),
    (
      {'th:cycling', 'act_long', 'act:cycling'},
      RegExp(
        r'cramp|kramp|thigh|dij|bovenbeen|calf|kuit|knee|knie|saddle|zadel',
      ),
      'cycling',
    ),
    (
      {'th:screens', 'th:gaming', 'th:tv'},
      RegExp(r'head|hoofd|eye|oog|ogen|migrain'),
      'screens',
    ),
    (
      {'th:stress', 'th:deadline', 'th:argument', 'th:long_workday', 'busy'},
      RegExp(r'stomach|buik|maag|gut|darm|head|hoofd|sleep|slaap|crash'),
      'stress',
    ),
    (
      {'period_window'},
      RegExp(r'head|hoofd|migrain|mood|stemming|cramp|kramp'),
      'period',
    ),
  ];

  /// Rule links one complaint gets at most.
  static const int maxRuleLinksPerComplaint = 2;

  /// How much more often a complaint must have come with a thing (that
  /// day or the day after) than on the other days before the app says
  /// they went together ([strengthOf]). Two days that happen to share an
  /// entry ("wine with dinner, tired") are not a link when the complaint
  /// came just as often without the thing.
  static const double minRuleStrength = 0.15;

  /// Days a built-in link needs: as many as the model's.
  static const int minRuleDays = minLinkDays;

  /// A link about a complaint whose days are at least this much the days
  /// of a stronger one about it ([covered]) rests on the same days: one
  /// line.
  static const double sameDays = 0.8;

  /// The built-in links in [t]: each complaint and thing of a rule that
  /// came together on at least [minRuleDays] different days, in the app's own
  /// fixed words. The strongest first ([evidence]: how much more often the
  /// complaint came with the thing than on the other days, then the number
  /// of days), at most [maxRuleLinksPerComplaint] per complaint. Two things
  /// that rest on the same days ([sameDays]) are one line naming both
  /// ("…on days you mentioned screens and a deadline"), or, when they
  /// can't be named together, the stronger alone.
  static List<SpottedLink> rules(
    DayTable t,
    PatternWords w, {
    required Translate translate,
  }) {
    final from = Days.add(t.rows.last.day, -(windowDays - 1));
    final found = <_RuleLink>[];
    for (final (things, complaintWords, group) in builtIn) {
      for (final o in t.features.values) {
        final isComplaint =
            o.kind == FeatureKind.complaint ||
            o.kind == FeatureKind.moodLow ||
            o.kind == FeatureKind.energyLow;
        final aboutSleep = o.kind == FeatureKind.sleepShort;
        if (!isComplaint && !aboutSleep) continue;
        final name = '${o.ref} ${w.featureName(o)} ${o.id}'.toLowerCase();
        if (!complaintWords.hasMatch(name)) continue;
        for (final thingId in things) {
          if (thingId == o.id) continue;
          final e = t.features[thingId];
          if (e == null) continue;
          final days = [
            for (final r in t.rows)
              if (!r.day.isBefore(from) && holds(t, o.id, thingId, r.day))
                r.day,
          ];
          if (separateTimes(t, thingId, days) < minRuleDays) continue;
          // The same day or the day after, whichever fits better: dairy
          // and the stomach go together the same day, a drink and a
          // tired head the day after.
          final sameDay = evidence(t, o.id, thingId, dayBefore: false);
          final either = evidence(t, o.id, thingId);
          final link = _RuleLink(
            o,
            e,
            days,
            group,
            strengthOf(sameDay) > strengthOf(either) ? sameDay : either,
          );
          if (link.strength < minRuleStrength) continue;
          found.add(link);
        }
      }
    }
    // One line per complaint and kind of thing: "run days" and "days you
    // mentioned running" are the same link said twice. A long workout
    // says more than "run days" when it covers most of the same days:
    // "Knee pain often came after long runs". By the days and how long a
    // workout is, never by the order things were read, so the choice
    // holds from one entry to the next.
    double rank(_RuleLink f) {
      if (f.thing.kind != FeatureKind.activityLong) {
        return f.days.length.toDouble();
      }
      var best = f.days.length.toDouble();
      for (final o in found) {
        if (o.group == f.group &&
            o.complaint.id == f.complaint.id &&
            o.days.length > best &&
            f.days.length * 3 >= o.days.length * 2) {
          best = o.days.length + 0.5;
        }
      }
      return best;
    }

    final ranked = {for (final f in found) f.id: rank(f)};
    final byGroup = <String, _RuleLink>{};
    for (final f in found) {
      final key = '${f.complaint.id}|${f.group}';
      final now = byGroup[key];
      if (now == null ||
          ranked[f.id]! > ranked[now.id]! ||
          ranked[f.id] == ranked[now.id] && f.strength > now.strength) {
        byGroup[key] = f;
      }
    }
    final order = {for (final (i, f) in found.indexed) f.id: i};
    final chosen = byGroup.values.toList()
      ..sort((a, b) {
        final byStrength = b.level.compareTo(a.level);
        if (byStrength != 0) return byStrength;
        final byDays = b.days.length.compareTo(a.days.length);
        return byDays != 0 ? byDays : order[a.id]!.compareTo(order[b.id]!);
      });
    final kept = <_RuleLink>[];
    final also = <String, _RuleLink>{};
    for (final f in chosen) {
      if (kept.any(
        (k) => k.complaint.id == f.complaint.id && k.thing.id == f.thing.id,
      )) {
        continue;
      }
      final same = kept
          .where(
            (k) =>
                k.complaint.id == f.complaint.id &&
                covered(f.days, by: k.days) >= sameDays,
          )
          .firstOrNull;
      if (same != null) {
        // The same days: named together when both can be, else the
        // stronger one alone.
        if (!also.containsKey(same.id) && _sayable(same) && _sayable(f)) {
          also[same.id] = f;
        }
        continue;
      }
      final forComplaint = kept
          .where((k) => k.complaint.id == f.complaint.id)
          .length;
      if (forComplaint >= maxRuleLinksPerComplaint) continue;
      kept.add(f);
      if (kept.length >= maxLinks) break;
    }
    return [
      for (final k in kept)
        SpottedLink(
          complaintId: k.complaint.id,
          thingId: k.thing.id,
          observation: _ruleSentence(
            w,
            translate,
            k.complaint,
            k.thing,
            also: also[k.id]?.thing,
          ),
          dates: k.days,
          byModel: false,
        ),
    ];
  }

  /// How much of [days] are days of [by] too: 1 when it adds no day of
  /// its own. Only grows as [by] gains days, so a line that went into a
  /// stronger one doesn't come back on its own while its days stay the
  /// same.
  static double covered(List<DateTime> days, {required List<DateTime> by}) {
    if (days.isEmpty) return 0;
    final other = by.toSet();
    return days.where(other.contains).length / days.length;
  }

  /// Things named as "days you mentioned …", which two can share.
  static bool _sayable(_RuleLink f) =>
      f.thing.kind == FeatureKind.thing || f.thing.kind == FeatureKind.mention;

  /// How the complaint came with the thing (that day, or the day before
  /// too unless [dayBefore] is false) against the other days, over the last [windowDays]: only days whose
  /// entries say whether the complaint was there count.
  static ({int withDays, int withHits, int otherDays, int otherHits}) evidence(
    DayTable t,
    String complaintId,
    String thingId, {
    bool dayBefore = true,
  }) {
    final from = Days.add(t.rows.last.day, -(windowDays - 1));
    var withDays = 0, withHits = 0, otherDays = 0, otherHits = 0;
    for (final r in t.rows) {
      if (r.day.isBefore(from)) continue;
      final hit = r[complaintId];
      if (hit == null) continue;
      final on =
          r[thingId] == true ||
          dayBefore && t.rowOf(Days.add(r.day, -1))?[thingId] == true;
      if (on) {
        withDays++;
        if (hit) withHits++;
      } else {
        otherDays++;
        if (hit) otherHits++;
      }
    }
    return (
      withDays: withDays,
      withHits: withHits,
      otherDays: otherDays,
      otherHits: otherHits,
    );
  }

  /// How much more often the complaint came with the thing than without
  /// it, from -1 to 1; a few days either way move it only a little.
  static double strengthOf(
    ({int withDays, int withHits, int otherDays, int otherHits}) e,
  ) =>
      (e.withHits + 0.5) / (e.withDays + 1) -
      (e.otherHits + 0.5) / (e.otherDays + 1);

  static String _ruleSentence(
    PatternWords w,
    Translate t,
    Feature complaint,
    Feature thing, {
    Feature? also,
  }) {
    final who = w.subject(complaint);
    final args = {'complaint': who.text};
    String key(String k) => who.plural ? '${k}_plural' : k;
    // "days after a short night, or just after" says the same thing
    // twice, so a short night gets its own sentence.
    final s = switch (thing.kind) {
      FeatureKind.sleepShort => t(key('spotted.rule_short_night'), args: args),
      // "Your knee pain often came after long runs."
      FeatureKind.activityLong => t(
        key('spotted.rule_after'),
        args: {...args, 'what': w.longName(thing)},
      ),
      _ => t(
        key('spotted.rule'),
        args: {
          ...args,
          'days': also == null
              ? w.exposureDays(thing)
              : w.exposureDaysOfBoth(thing, also),
        },
      ),
    };
    return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
  }

  /// The counts behind [link] when the finder's own counting backs it up
  /// ("4 of 5"), for the detail view and the report only; null otherwise.
  static PatternCount? counted(DayTable t, SpottedLink link) {
    final e = t.features[link.thingId], o = t.features[link.complaintId];
    if (e == null || o == null) return null;
    const engine = PatternEngine();
    PatternCount? best;
    for (final lag in const [Lag.sameDay, Lag.nextDay]) {
      final c = engine.count(t, e, o, lag);
      if (c == null || !PatternEngine.confirms(c)) continue;
      if (best == null || c.p < best.p) best = c;
    }
    return best;
  }
}

/// A built-in link before it is put into words.
class _RuleLink {
  _RuleLink(this.complaint, this.thing, this.days, this.group, this.counts)
    : strength = PatternReader.strengthOf(counts);

  final Feature complaint;
  final Feature thing;
  final List<DateTime> days;
  final String group;
  final ({int withDays, int withHits, int otherDays, int otherHits}) counts;
  final double strength;

  /// [strength] in steps of a tenth: links about as strong go by their
  /// days.
  int get level => (strength * 10).round();

  String get id => '${thing.id}>${complaint.id}';
}
