import 'dart:convert';

import 'package:advice_log/services/symptom_details.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/link_reactions.dart';
import 'package:advice_log/services/patterns/pattern_engine.dart';
import 'package:advice_log/services/patterns/pattern_finder.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:advice_log/services/patterns/pattern_work.dart';
import 'package:advice_log/services/patterns/quick_things.dart';
import 'package:advice_log/services/patterns/suspicions.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:advice_log/services/translator.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

/// What the app has noticed now: the links, how many journal entries it
/// read, and the counted days behind them (for the detail view and the
/// report).
class Spotted {
  const Spotted({
    required this.links,
    required this.entries,
    this.run,
    this.byModel = false,
  });

  final List<SpottedLink> links;

  /// The model finished reading across the entries at least once, and
  /// what is shown comes from its reads (false: the app's own rules, also
  /// while the model is installed but hasn't got through a read yet).
  final bool byModel;

  /// Journal entries so far: nothing is looked for before
  /// [PatternReader.minEntries].
  final int entries;

  /// The days, counted; null without the repositories.
  final PatternRun? run;

  int get toGo => entries >= PatternReader.minEntries
      ? 0
      : PatternReader.minEntries - entries;
}

/// The links the app noticed, kept with the journal (encrypted, backed up,
/// wiped with the data) and read again across the whole window when
/// something new was logged. The last links are given back to the model,
/// so it can keep, change or drop them.
abstract final class SpottedLinks {
  static const String key = 'spottedLinks';

  /// What the user added about a complaint on a day (where it was, what it
  /// felt like, what they were doing when it started), for the digest:
  /// day → "headache: behind the eyes". Replaceable in tests.
  static Map<DateTime, List<String>> Function(String Function(String key) name)?
  detailsOf = _details;

  static Map<DateTime, List<String>> _details(
    String Function(String key) name,
  ) {
    final out = <DateTime, List<String>>{};
    for (final d in SymptomDetails.allAnswers()) {
      if (d.answer == SymptomDetail.unsure) continue;
      (out[Days.start(d.at)] ??= []).add(
        // The complaint as the journal names it, so the model can match it.
        '${name(d.key)}: ${SymptomDetails.phrase(d, defaultTranslate)}',
      );
    }
    return out;
  }

  static Future<Spotted>? _running;

  /// The app's own rules' links for a data key, without a model.
  static (String, List<SpottedLink>)? _memo;

  /// What was stored last: the journal it was read from, when, the
  /// links, and whether a read by the model ever completed ([modelRead]);
  /// the day the model last read across the entries ([readDay],
  /// "2026-11-08") and the entries it read then ([readKey],
  /// [SpottedPatterns.entriesKey]).
  static ({
    String dataKey,
    int at,
    List<SpottedLink> links,
    bool modelRead,
    String readDay,
    String readKey,
  })
  stored() {
    const none = (
      dataKey: '',
      at: 0,
      links: <SpottedLink>[],
      modelRead: false,
      readDay: '',
      readKey: '',
    );
    final text = Database.getSetting<String>(key);
    if (text == null) return none;
    try {
      final raw = jsonDecode(text);
      if (raw is! Map) return none;
      final links = [
        for (final l in (raw['links'] as List? ?? const []))
          if (SpottedLink.fromJson(l) case final link?) link,
      ];
      return (
        dataKey: '${raw['key'] ?? ''}',
        at: raw['at'] is int ? raw['at'] as int : 0,
        links: links,
        // Stored before this was kept: a link by the model says it read.
        modelRead: raw['modelRead'] == true || links.any((l) => l.byModel),
        readDay: '${raw['readDay'] ?? ''}',
        readKey: '${raw['readKey'] ?? ''}',
      );
    } on FormatException {
      return none;
    }
  }

  static Future<void> _save(
    String dataKey,
    List<SpottedLink> links, {
    required bool modelRead,
    required String readDay,
    required String readKey,
  }) => Database.setSetting(
    key,
    jsonEncode({
      'key': dataKey,
      'at': clock.now().millisecondsSinceEpoch,
      'links': [for (final l in links) l.toJson()],
      'modelRead': modelRead,
      'readDay': readDay,
      'readKey': readKey,
    }),
  );

  /// Bumped whenever new links are stored, so what shows them can load
  /// them again.
  static final ValueNotifier<int> changed = ValueNotifier(0);

  static PatternReader _reader() => getIt.isRegistered<PatternReader>()
      ? getIt<PatternReader>()
      : PatternReader(() => null);

  /// The links now, without waiting for the model: the stored ones, and
  /// a read by the model in the background ([PatternWork]) when the
  /// journal changed since. Until the model has got through a read (and
  /// without a model) the app's own rules read across the entries here,
  /// which is quick. Never a pair the user said doesn't fit them
  /// ([LinkReactions]), whoever noticed it.
  static Future<Spotted> current({Translate? translate, String? locale}) {
    return _running ??= () async {
      try {
        final s = await _current(translate ?? defaultTranslate, locale);
        return Spotted(
          links: LinkReactions.visible(s.links),
          entries: s.entries,
          run: s.run,
          byModel: s.byModel,
        );
      } finally {
        _running = null;
      }
    }();
  }

  static String? _suspectedFor;

  /// The app's own rules' pairs one day short, noted to ask about once per
  /// change of the journal ([Suspicions]).
  static Future<void> _suspect(PatternRun run, String dataKey) async {
    if (_suspectedFor == dataKey) return;
    _suspectedFor = dataKey;
    try {
      await Suspicions.update(run.table, run.words);
    } catch (e) {
      debugPrint('Noting links one day short failed: $e');
    }
  }

  static int _entries() =>
      Database.getAllChats().where(ComplaintCounts.isJournalEntry).length;

  static Future<Spotted> _current(Translate translate, String? locale) async {
    final entries = _entries();
    final run = await SpottedPatterns.current(
      translate: translate,
      locale: locale,
    );
    if (run == null) {
      return Spotted(links: stored().links, entries: entries);
    }
    if (entries < PatternReader.minEntries) {
      return Spotted(links: const [], entries: entries, run: run);
    }
    final dataKey = SpottedPatterns.dataKey();
    await _suspect(run, dataKey);
    final s = stored();
    final reader = _reader();
    if (s.dataKey == dataKey && (s.modelRead || !reader.hasModel)) {
      return Spotted(
        links: s.links,
        entries: entries,
        run: run,
        byModel: s.modelRead && reader.hasModel,
      );
    }
    if (reader.hasModel) {
      if (s.dataKey != dataKey) PatternWork.refresh();
      // What the model read last stays until it has read again: a link
      // doesn't come and go while it reads.
      if (s.modelRead) {
        return Spotted(
          links: s.links,
          entries: entries,
          run: run,
          byModel: true,
        );
      }
    }
    if (_memo case (final key, final links) when key == dataKey) {
      return Spotted(links: links, entries: entries, run: run);
    }
    // Kept in memory only: what is shown never waits for a write. The
    // background read stores them.
    final links = PatternReader.rules(
      run.table,
      run.words,
      translate: translate,
    );
    _memo = (dataKey, links);
    return Spotted(links: links, entries: entries, run: run);
  }

  /// Whether the model should read across the entries now, and why; null
  /// when not: no model, fewer than [PatternReader.minEntries] entries,
  /// nothing new or changed since its last read that got through, or it
  /// already read today. [ReadDue.first] until a read has got through
  /// (right after the 5th entry), [ReadDue.daily] after.
  static ReadDue? due() {
    if (!_reader().hasModel) return null;
    if (_entries() < PatternReader.minEntries) return null;
    final s = stored();
    if (s.readKey == SpottedPatterns.entriesKey()) return null;
    if (s.readDay == _iso(clock.now())) return null;
    return s.modelRead ? ReadDue.daily : ReadDue.first;
  }

  /// Reads across the entries when a read is [due], one complaint at a
  /// time ([PatternReader.readByComplaint]), and stores what the model
  /// noticed. Called in the background by [PatternWork], never while an
  /// entry is saved; [stop] ends it early between complaints (an entry is
  /// being saved), and it is due again. Returns whether the model read.
  static Future<bool> read({
    Translate? translate,
    String? locale,
    bool Function()? stop,
  }) async {
    if (due() == null) return false;
    final reader = _reader();
    final t = translate ?? defaultTranslate;
    final entries = _entries();
    final run = await SpottedPatterns.current(translate: t, locale: locale);
    if (run == null) return false;
    final dataKey = SpottedPatterns.dataKey();
    final readKey = SpottedPatterns.entriesKey();
    final s = stored();
    // Not a pair the user said doesn't fit them: not given back to keep.
    final hidden = LinkReactions.hiddenIds();
    final previous = [
      for (final l in s.links)
        if (l.byModel && !hidden.contains(l.id)) l,
    ];
    final short = <(String, String)>[];
    final result = await reader.readByComplaint(
      table: run.table,
      words: run.words,
      entries: entries,
      previous: previous,
      details: detailsOf?.call(run.words.complaintName) ?? const {},
      languageCode: appLanguage(),
      stop: stop,
      onShort: (c, t) => short.add((c, t)),
    );
    // Read but one day short: asked about on the next entry with the
    // complaint.
    for (final (c, t) in short) {
      await Suspicions.note(c, t);
    }
    final read = result?.links;
    final complete = result?.complete ?? true;
    if (!complete && read!.isEmpty && !s.modelRead) {
      // Stopped before anything was read: nothing to keep, read again.
      return true;
    }
    final List<SpottedLink> links;
    if (read != null || s.modelRead) {
      // A read that failed keeps what the model read before; one that
      // worked keeps the earlier links whose days still hold.
      links = PatternReader.withRules(
        PatternReader.keep(
          read ?? const [],
          previous,
          run.table,
          words: run.words,
        ),
        PatternReader.rules(run.table, run.words, translate: t),
        table: run.table,
      );
    } else {
      // The model hasn't got through a read yet: the app's own rules.
      links = PatternReader.rules(run.table, run.words, translate: t);
    }
    // Something else may have been logged while the model read: stored
    // under the keys it read, so that is read again next time. A read
    // stopped early is not today's read: it runs again.
    await _save(
      dataKey,
      links,
      modelRead: read != null || s.modelRead,
      readDay: complete ? _iso(clock.now()) : s.readDay,
      readKey: read != null && complete ? readKey : s.readKey,
    );
    changed.value++;
    return true;
  }

  /// The noticed link an entry on [day] fits: its complaint that day and
  /// the thing that day or the day before. With [complaints] (the entry's
  /// complaint keys), only a link about one of them. Null when none.
  static SpottedLink? fits(Spotted s, DateTime day, {Set<String>? complaints}) {
    final run = s.run;
    if (run == null) return null;
    final d = Days.start(day);
    for (final l in LinkReactions.visible(s.links)) {
      if (complaints != null &&
          !complaints.contains(run.table.features[l.complaintId]?.ref)) {
        continue;
      }
      if (PatternReader.holds(run.table, l.complaintId, l.thingId, d)) {
        return l;
      }
    }
    return null;
  }

  /// "headaches on days you mentioned drinking little water": what a link
  /// is about, without counts.
  static String about(Spotted s, SpottedLink l, Translate t) {
    final run = s.run;
    final c = run?.table.features[l.complaintId];
    final e = run?.table.features[l.thingId];
    if (run == null || c == null || e == null) return l.observation;
    return t(
      'spotted.about',
      args: {
        'complaint': run.words.featureName(c),
        'days': run.words.exposureDays(e),
      },
    );
  }

  /// "12 Nov, 15 Nov, 19 Nov".
  static String days(SpottedLink l, String? locale) {
    String fmt(DateTime d) {
      try {
        return DateFormat.MMMd(locale).format(d);
      } catch (_) {
        return DateFormat.MMMd('en_US').format(d);
      }
    }

    return [for (final d in l.dates) fmt(d)].join(', ');
  }

  /// The counted days behind a link, when the counting backs it up, in
  /// plain words: "Counted: headache on 4 of the 5 days you mentioned
  /// coffee.". For the detail view and the doctor report only, never a
  /// headline, Home or a receipt.
  static String? counted(Spotted s, SpottedLink l, Translate t) {
    final run = s.run;
    if (run == null) return null;
    final c = PatternReader.counted(run.table, l);
    if (c == null) return null;
    return t(
      c.lag == Lag.sameDay ? 'spotted.counted' : 'spotted.counted_next',
      args: {
        'complaint': run.words.featureName(c.outcome),
        'a': '${c.a}',
        'n1': '${c.exposed}',
        'days': run.words.exposureDays(c.exposure),
      },
    );
  }

  /// The days of [l] whose thing the phone's health app measured (a short
  /// night, many steps, a long workout), that day or the day before, as
  /// the link counts it; not the ones only the entries said.
  static List<DateTime> measuredDays(Spotted s, SpottedLink l) {
    final t = s.run?.table;
    if (t == null) return const [];
    bool measured(DateTime day) {
      final r = t.rowOf(day);
      if (r != null && r[l.thingId] == true) {
        return r.measured.contains(l.thingId);
      }
      return t.rowOf(Days.add(day, -1))?.measured.contains(l.thingId) ?? false;
    }

    return [
      for (final d in l.dates)
        if (measured(d)) d,
    ];
  }

  /// "From Apple Health: 12 Nov, 15 Nov.", for the days of a link the
  /// health app measured; null when there are none.
  static String? source(
    Spotted s,
    SpottedLink l,
    Translate t, {
    String? locale,
  }) {
    final days = measuredDays(s, l);
    if (days.isEmpty) return null;
    final app = getIt.isRegistered<HealthRepository>()
        ? getIt<HealthRepository>().platformName
        : 'Health';
    return t(
      'spotted.from_health',
      args: {
        'app': app,
        'days': SpottedLinks.days(
          SpottedLink(
            complaintId: l.complaintId,
            thingId: l.thingId,
            observation: l.observation,
            dates: days,
            byModel: l.byModel,
          ),
          locale,
        ),
      },
    );
  }

  /// Days on the other side needed before saying anything about them.
  static const int minOtherDays = 4;

  /// "On days you mentioned drinking plenty of water, it rarely came.": a
  /// second sentence for a link, without numbers, only where the table
  /// backs it up: on the other days (the ones with plenty of water or a
  /// good night where the user said so, else the days without the thing)
  /// the complaint came at most half as often, over at least
  /// [minOtherDays] days. Null otherwise.
  static String? contrast(Spotted s, SpottedLink l, Translate t) {
    final run = s.run;
    if (run == null) return null;
    final c = contrastOf(run.table, l.complaintId, l.thingId);
    if (c == null) return null;
    final thing = run.table.features[l.thingId];
    final days = switch (c.otherSide) {
      final other? => t('spotted.other_${other.replaceFirst('th:', '')}'),
      null => switch (thing?.kind) {
        FeatureKind.sleepShort => t('spotted.other_no_short_night'),
        FeatureKind.thing => t(
          'spotted.other_no_thing',
          args: {'what': run.words.thingName(thing!.ref)},
        ),
        _ => t('spotted.other_days'),
      },
    };
    return t(
      c.rare ? 'spotted.contrast_rare' : 'spotted.contrast_less',
      args: {'days': days},
    );
  }

  /// How often [complaintId] came on the other days against the days with
  /// [thingId] (that day or the day before), over the last
  /// [PatternReader.windowDays]: null unless at most half as often over at
  /// least [minOtherDays] days. [otherSide]: the feature of the days
  /// compared, when the user named the other side (plenty of water, a
  /// good night). [rare]: at most a quarter of those days.
  static ({bool rare, String? otherSide})? contrastOf(
    DayTable t,
    String complaintId,
    String thingId,
  ) {
    if (t.rows.isEmpty || t.features[thingId] == null) return null;
    final from = Days.add(t.rows.last.day, -(PatternReader.windowDays - 1));
    bool on(String id, DateTime d) =>
        t.rowOf(d)?[id] == true || t.rowOf(Days.add(d, -1))?[id] == true;
    final other = QuickThings.otherSide[thingId];
    var withDays = 0, withHits = 0;
    var plainDays = 0, plainHits = 0;
    var sideDays = 0, sideHits = 0;
    for (final r in t.rows) {
      if (r.day.isBefore(from)) continue;
      final hit = r[complaintId];
      if (hit == null) continue;
      if (on(thingId, r.day)) {
        withDays++;
        if (hit) withHits++;
        continue;
      }
      plainDays++;
      if (hit) plainHits++;
      if (other != null && on(other, r.day)) {
        sideDays++;
        if (hit) sideHits++;
      }
    }
    if (withDays == 0 || withHits == 0) return null;
    final useSide = other != null && sideDays >= minOtherDays;
    final days = useSide ? sideDays : plainDays;
    final hits = useSide ? sideHits : plainHits;
    if (days < minOtherDays) return null;
    // hits / days <= (withHits / withDays) / 2, without fractions.
    if (hits * withDays * 2 > withHits * days) return null;
    return (rare: hits * 4 <= days, otherSide: useSide ? other : null);
  }
}

/// Why a read across the entries is due.
enum ReadDue {
  /// No read by the model has got through yet: right away, so the first
  /// links don't wait.
  first,

  /// New or changed entries since the last read, and none today yet: when
  /// the phone charges or the app has been open a moment.
  daily,
}

String _iso(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

/// The links the user chose to leave out of the doctor report. Every other
/// noticed link goes in, to discuss.
abstract final class ReportPatterns {
  static const String key = 'patternsLeftOut';

  static Set<String> leftOut() {
    final text = Database.getSetting<String>(key);
    if (text == null) return {};
    try {
      final raw = jsonDecode(text);
      return raw is List ? {for (final s in raw) '$s'} : {};
    } on FormatException {
      return {};
    }
  }

  /// "cx:pain|headache" → "headache", as report focuses keep them.
  static String _keyOf(String id) =>
      (id.startsWith('cx:') ? id.substring(3) : id).split('|').last;

  static bool inReport(SpottedLink l) => !leftOut().contains(l.id);

  static Future<void> setInReport(SpottedLink l, bool inReport) async {
    final now = leftOut();
    if (inReport) {
      now.remove(l.id);
    } else {
      now.add(l.id);
    }
    await Database.setSetting(key, jsonEncode(now.toList()..sort()));
  }

  /// The "Patterns to discuss" lines of a report: each noticed link the
  /// user didn't leave out, with its days and, where the counting backs it
  /// up, the counts. Only links about [complaints] (keys) when given.
  /// Never a condition, never what it might mean.
  static List<String> lines(
    Spotted s, {
    required Translate translate,
    String? locale,
    Set<String>? complaints,
  }) {
    final out = <String>[];
    final hidden = LinkReactions.hiddenIds();
    for (final l in s.links) {
      if (!inReport(l) || hidden.contains(l.id)) continue;
      if (complaints != null &&
          complaints.isNotEmpty &&
          !complaints.contains(_keyOf(l.complaintId))) {
        continue;
      }
      out.add(
        [
          translate('spotted.report_possible'),
          l.observation,
          ?SpottedLinks.contrast(s, l, translate),
          translate(
            'spotted.report_days',
            args: {'days': SpottedLinks.days(l, locale)},
          ),
          ?SpottedLinks.counted(s, l, translate),
          if (LinkReactions.of(l.id) == LinkReaction.right)
            translate('spotted.report_recognised'),
        ].join(' '),
      );
    }
    return out;
  }
}

/// The finder's latest counting of the days, shared by Today, the receipt
/// and the report, and counted again only when something was logged.
abstract final class SpottedPatterns {
  static PatternRun? _last;
  static String? _lastKey;
  static Future<PatternRun?>? _running;

  /// Forget the last run (after an entry, a check-in or a restore).
  static void invalidate() {
    _last = null;
    _lastKey = null;
  }

  /// The latest run, counted again when the journal changed; null without
  /// the repositories (tools and some tests).
  static Future<PatternRun?> current({Translate? translate, String? locale}) {
    if (!getIt.isRegistered<ChatRepository>() ||
        !getIt.isRegistered<CheckInRepository>()) {
      return Future.value();
    }
    final key = dataKey();
    if (_last != null && key == _lastKey) return Future.value(_last);
    return _running ??= () async {
      try {
        final run = await PatternFinder.run(
          chats: getIt<ChatRepository>(),
          checkIns: getIt<CheckInRepository>(),
          health: getIt.isRegistered<HealthRepository>()
              ? getIt<HealthRepository>()
              : null,
          translate: translate,
          locale: locale,
        );
        _last = run;
        _lastKey = key;
        return run;
      } finally {
        _running = null;
      }
    }();
  }

  /// What the journal looks like now: [entriesKey], and the day.
  static String dataKey() =>
      [entriesKey(), Days.start(clock.now()).millisecondsSinceEpoch].join('|');

  /// What the entries look like now: how many and their last change, the
  /// check-ins, and what the model read in them. The same until something
  /// is written, changed or read.
  static String entriesKey() {
    final chats = Database.getAllChats();
    var latest = 0;
    for (final c in chats) {
      final t = (c.updatedAt ?? c.createdAt).millisecondsSinceEpoch;
      if (t > latest) latest = t;
    }
    return [
      chats.length,
      latest,
      Database.getAllCheckIns().length,
      // What the model read and what was tapped: a fingerprint, so
      // "plenty of water" in place of "little water" counts again.
      EntryThings.fingerprint(
        Database.getSetting<String>(EntryThings.key) ?? '',
      ),
    ].join('|');
  }
}
