import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/exercise_repository.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/complaint_severity.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/translator.dart';
import 'package:intl/intl.dart';

/// A later word on how an entry went: a tap on the Today card, a typed
/// update copied onto it, or a message added to it later ("headache gone
/// now").
typedef EntryUpdate = ({DateTime at, String text});

/// One line of "What helps": how a complaint went after a medicine or an
/// activity, counted from the user's own notes. It says what came after
/// what, never what works or what causes what.
class HelpLine {
  const HelpLine({
    required this.complaintKey,
    required this.complaint,
    required this.what,
    required this.times,
    required this.of,
    required this.prefix,
    required this.result,
    this.medicineId,
    this.activityId,
  });

  /// The complaint ([ComplaintCounts.entryKeys]) and its name.
  final String complaintKey;
  final String complaint;

  /// The medicine's name, or the activity in words ("a walk").
  final String what;

  /// Set for a medicine line.
  final String? medicineId;

  /// Set for an activity line: an [Activity.id], `sleep` or `rest`.
  final String? activityId;

  /// A medicine: the times it was better or gone, of the times the user
  /// noted how it went. An activity: days after it, and other days.
  final int times;
  final int of;

  /// "Headache after paracetamol:".
  final String prefix;

  /// "better or gone within 4 hours, 7 of 9 times".
  final String result;

  bool get isMedicine => medicineId != null;

  String get text => '$prefix $result';

  @override
  String toString() => text;
}

/// "What helps" (Plus): for each medicine the user takes and each activity
/// they do or write about, how their complaints went afterwards:
///
/// - after a dose (marked taken, or named in the entry about the
///   complaint), whether the complaint was noted as better or gone within
///   [hours] hours, else by the next day: from the Today card taps, typed
///   updates, later messages in the entry and a lower rating in a later
///   entry of the same episode. Doses without any word on how it went are
///   not counted;
/// - on days after an activity (exercise logged, from the health app or
///   written in the journal; a good night's sleep; rest), the average
///   rating of a complaint against the other days with it.
///
/// A line needs at least [minTimes] occasions (days on both sides for an
/// activity) and always shows the counts. Entries where urgent help was
/// advised are left out.
class WhatHelps {
  WhatHelps({Translate? translate, this._locale})
    : _t = translate ?? defaultTranslate;

  final Translate _t;
  final String? _locale;

  static const int minTimes = 3;

  /// The short window after a dose.
  static const int hours = 4;

  /// A complaint counts as there when a dose was taken if it was logged up
  /// to this long before it, or shortly after ("took paracetamol an hour
  /// ago for this headache").
  static const Duration _loggedBefore = Duration(hours: 12);
  static const Duration _loggedAfter = Duration(hours: 1);

  /// A dose named in an entry is the one marked taken when they are this
  /// close.
  static const Duration _sameDose = Duration(hours: 3);

  /// An activity line needs this much difference in the average rating.
  static const double minDifference = 1.0;

  /// Complaints never shown here.
  static const Set<String> _skipped = {'crisis', 'side-effects', 'medicine'};

  /// Words that say how something is going.
  static final RegExp _outcomeWords = RegExp(
    r"\b(better|worse|gone|still|same|eased|easing|improv\w*|cleared|"
    r"went away|disappeared|beter|slechter|erger|weg|nog steeds|nog altijd|"
    r"hetzelfde|minder|verdwenen|voorbij|(is|al|helemaal) over)\b",
  );

  /// "Gone", "went away", "hoofdpijn is weg", "helemaal over"; not "gone
  /// to bed".
  static final RegExp _gone = RegExp(
    r"\b(gone(?! (to|for|out|back|up|down|through))|went away|cleared( up)?|"
    r"disappeared|vanished|verdwenen|voorbij)\b|"
    r"(\b(is|zijn|al|helemaal|bijna|ging|gaat|trok|nu)|\w*pijn) weg\b|"
    r"\b(is|al|helemaal) over\b",
  );
  static final RegExp _notGone = RegExp(
    r"\b(not|isn ?t|hasn ?t|haven ?t|wasn ?t|never|niet|nooit)\s+"
    r"((quite|really|fully|completely|all|yet|helemaal|echt)\s+)?"
    r"(gone|went away|cleared|disappeared|vanished|weg|verdwenen|voorbij|"
    r"over)\b",
  );

  /// A good night's sleep, written in the entry of the day after it.
  static final RegExp _goodSleep = RegExp(
    r"\b(slept (well|fine|great|really well|like a log|like a baby|through)|"
    r"good night ?s sleep|a good night|well rested|(goed|lekker|heerlijk|"
    r"prima) geslapen|doorgeslapen|uitgeslapen|goed uitgerust)\b",
  );

  /// Rest the user took ("took it easy", "rustig aan gedaan").
  static final RegExp _rest = RegExp(
    r"\b(rested|had a rest|took a rest|took it easy|taking it easy|"
    r"lay down|laid down|had a nap|took a nap|napped|rest day|"
    r"rustig aan gedaan|rust genomen|rust gehouden|op de bank gelegen|"
    r"even gelegen|gaan liggen|dutje gedaan|middagdutje|rustdag)\b",
  );

  /// A plan, a question or a negation before what was named.
  static final RegExp _notDone = RegExp(
    r"\b(not|no|didn ?t|did not|couldn ?t|can ?t|cannot|never|should|"
    r"need to|want to|will|going to|tomorrow|later|maybe|"
    r"niet|geen|nooit|moet|wil|zou|zal|morgen|straks|misschien|ga)\b",
  );
  static final RegExp _sentence = RegExp(r'[^.!?\n\u2029]+[.!?]?');

  static DateTime _day(DateTime d) => Days.start(d);

  /// Lower case, without punctuation; "isn't" reads "isn t".
  static String _plain(String text) =>
      TextUtils.normalize(text).replaceAll("'", ' ');

  /// The updates in an entry's [messages]: the follow-up notes, and the
  /// user's later messages that say how it is going. Answers given right
  /// after the first message (to the assistant's questions) are not
  /// updates.
  static List<EntryUpdate> updatesIn(List<Message> messages) {
    final own = [
      for (final m in messages)
        if (m.isByUser) m,
    ];
    if (own.isEmpty) return const [];
    final start = own.first.timestamp;
    return [
      for (final (i, m) in own.indexed)
        if (PeriodFacts.isNote(m, first: i == 0) ||
            (i > 0 &&
                m.timestamp.difference(start) >= const Duration(minutes: 20) &&
                _outcomeWords.hasMatch(_plain(m.content))))
          (at: m.timestamp, text: PeriodFacts.noteText(m.content)),
    ];
  }

  /// Whether [text] says better or gone (true), the same or worse (false).
  static bool betterOrGone(String text) {
    final t = _plain(text);
    if (_gone.hasMatch(t.replaceAll(_notGone, ' '))) return true;
    return PeriodFacts.outcomeOfText(text) == FollowUpOutcome.better;
  }

  /// The lines for [entries] ([textOf]: what the user wrote in each, as
  /// [ChatRepository.userWords] gives it), medicine lines first, each
  /// kind with the most occasions first.
  List<HelpLine> find(
    Iterable<Chat> entries, {
    required String Function(Chat) textOf,
    List<EntryUpdate> Function(Chat)? updatesOf,
    bool Function(Chat)? alarmed,
    List<Medicine> medicines = const [],
    List<Dose> doses = const [],
    List<({DateTime at, Activity activity})> sessions = const [],
  }) {
    final list = [
      for (final c in entries)
        if (c.isClassified && !(alarmed?.call(c) ?? false)) c,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    if (list.isEmpty) return const [];
    final words = {for (final c in list) c.id: textOf(c)};
    String label(Topic t) => ComplaintNames.of(t, (k) => _t(k));

    // The complaints of each entry, keyed the way Insights counts them.
    final keysOf = <String, List<String>>{};
    for (final c in list) {
      keysOf[c.id] = {
        for (final k in ComplaintCounts.entryKeys(
          c,
          label: label,
          text: words[c.id],
        ))
          if (!k.key.startsWith('alarm|') &&
              k.topic.domain.id != 'fitness' &&
              !_skipped.contains(k.key.split('|').last))
            k.key,
      }.toList();
    }
    final names = {
      for (final c in ComplaintCounts.of(
        list,
        label: label,
        textOf: (c) => words[c.id] ?? '',
        translate: (k) => _t(k),
      ))
        c.key: c.label,
    };
    // Only what the user typed or tapped: "4.0/10 on average" says they
    // gave those numbers.
    final rated = {
      for (final c in list)
        c.id: {
          for (final e in ComplaintSeverity.of(
            c,
            words[c.id] ?? '',
            label: label,
            givenOnly: true,
          ).entries)
            if (keysOf[c.id]!.contains(e.key)) e.key: e.value,
        },
    };
    final timeline = ComplaintTimeline(list, textOf: (c) => words[c.id] ?? '');

    return [
      ..._medicineLines(
        list,
        keysOf,
        names,
        timeline,
        updatesOf ?? (_) => const [],
        medicines,
        rated,
        [...doses, ..._namedDoses(list, words, medicines, doses)],
      ),
      ..._activityLines(list, rated, names, words, sessions),
    ];
  }

  /// Doses named in the first message of an entry ("took paracetamol for
  /// it"), at the entry's time, unless one was marked taken around then.
  List<Dose> _namedDoses(
    List<Chat> entries,
    Map<String, String> words,
    List<Medicine> medicines,
    List<Dose> logged,
  ) {
    final out = <Dose>[];
    for (final m in medicines) {
      final name = _plain(m.name);
      if (name.length < 3) continue;
      final named = RegExp('\\b${RegExp.escape(name)}\\b');
      for (final c in entries) {
        final first = (words[c.id] ?? '').split(ComplaintTimeline.messageBreak);
        if (!_mentions(first.first, named)) continue;
        final marked = logged.any(
          (d) =>
              d.medicineId == m.id &&
              d.at.difference(c.createdAt).abs() <= _sameDose,
        );
        if (!marked) {
          out.add(Dose(id: 'named-${c.id}', medicineId: m.id, at: c.createdAt));
        }
      }
    }
    return out;
  }

  /// Whether [text] says [what] was done: not in a question, a plan or a
  /// negation.
  static bool _mentions(String text, RegExp what) {
    for (final m in _sentence.allMatches(text)) {
      final s = m.group(0)!;
      if (s.trim().endsWith('?')) continue;
      final n = _plain(s);
      final hit = what.firstMatch(n);
      if (hit == null) continue;
      if (!_notDone.hasMatch(n.substring(0, hit.start))) return true;
    }
    return false;
  }

  List<HelpLine> _medicineLines(
    List<Chat> entries,
    Map<String, List<String>> keysOf,
    Map<String, String> names,
    ComplaintTimeline timeline,
    List<EntryUpdate> Function(Chat) updatesOf,
    List<Medicine> medicines,
    Map<String, Map<String, int>> ratings,
    List<Dose> doses,
  ) {
    final out = <HelpLine>[];
    for (final m in medicines) {
      final mine = [
        for (final d in doses)
          if (d.medicineId == m.id) d,
      ]..sort((a, b) => a.at.compareTo(b.at));
      // Per complaint: the entry about it when a dose was taken, with the
      // first dose for it (a second dose for the same headache is the same
      // occasion).
      final occasions = <String, Map<Chat, DateTime>>{};
      for (final d in mine) {
        final from = d.at.subtract(_loggedBefore);
        final to = d.at.add(_loggedAfter);
        final latest = <String, Chat>{};
        for (final c in entries) {
          if (c.createdAt.isBefore(from) || c.createdAt.isAfter(to)) continue;
          for (final k in keysOf[c.id]!) {
            latest[k] = c;
          }
        }
        for (final e in latest.entries) {
          (occasions[e.key] ??= {}).putIfAbsent(e.value, () => d.at);
        }
      }
      for (final MapEntry(key: key, value: occ) in occasions.entries) {
        bool? went(Chat c, DateTime at, DateTime until) => _wentBetter(
          c,
          key,
          at,
          until,
          entries,
          ratings,
          timeline,
          updatesOf,
        );
        // Within a few hours when the user said so often enough; else by
        // the end of the next day (the Today card asks the next morning).
        for (final withinHours in const [true, false]) {
          final seen = [
            for (final MapEntry(key: c, value: at) in occ.entries)
              ?went(
                c,
                at,
                withinHours
                    ? at.add(const Duration(hours: hours))
                    : Days.add(at, 2),
              ),
          ];
          if (seen.length < minTimes) continue;
          final better = seen.where((b) => b).length;
          final complaint = names[key] ?? key;
          out.add(
            HelpLine(
              complaintKey: key,
              complaint: complaint,
              what: m.name,
              medicineId: m.id,
              times: better,
              of: seen.length,
              prefix: _t(
                'helps.after_medicine',
                args: {'complaint': complaint, 'medicine': m.name},
              ),
              result: _t(
                withinHours ? 'helps.result_hours' : 'helps.result_day',
                args: {
                  'hours': '$hours',
                  'n': '$better',
                  'of': '${seen.length}',
                },
              ),
            ),
          );
          break;
        }
      }
    }
    out.sort((a, b) => b.of.compareTo(a.of));
    return out;
  }

  /// How complaint [key] of entry [c] went between [after] and [until]:
  /// true when it was noted better or gone, false when only the same or
  /// worse, null when nothing was noted.
  bool? _wentBetter(
    Chat c,
    String key,
    DateTime after,
    DateTime until,
    List<Chat> entries,
    Map<String, Map<String, int>> ratings,
    ComplaintTimeline timeline,
    List<EntryUpdate> Function(Chat) updatesOf,
  ) {
    bool inWindow(DateTime t) => t.isAfter(after) && !t.isAfter(until);
    final seen = <bool>[
      for (final u in updatesOf(c))
        if (inWindow(u.at)) betterOrGone(u.text),
    ];
    // A later entry of the same episode, rated lower or not.
    final plain = key.split('|').last;
    final episode = timeline.byEntry[c.id]?[plain]?.episodeStart;
    final before = ratings[c.id]?[key];
    if (before != null && episode != null) {
      for (final later in entries) {
        final then = ratings[later.id]?[key];
        if (!later.createdAt.isAfter(c.createdAt) ||
            !inWindow(later.createdAt) ||
            then == null) {
          continue;
        }
        final item = timeline.byEntry[later.id]?[plain];
        if (item?.course != Course.continuing ||
            item?.episodeStart != episode) {
          continue;
        }
        seen.add(then < before);
      }
    }
    if (seen.isEmpty) return null;
    return seen.any((b) => b);
  }

  List<HelpLine> _activityLines(
    List<Chat> entries,
    Map<String, Map<String, int>> ratings,
    Map<String, String> names,
    Map<String, String> words,
    List<({DateTime at, Activity activity})> sessions,
  ) {
    // The days that come "after" each activity: the day after exercise or
    // rest; for a good night's sleep, the day it was written.
    final after = <String, Set<DateTime>>{};
    for (final s in sessions) {
      (after[s.activity.id] ??= {}).add(Days.add(s.at, 1));
    }
    for (final c in entries) {
      final text = words[c.id] ?? '';
      if (_mentions(text, _goodSleep)) {
        (after['sleep'] ??= {}).add(_day(c.createdAt));
      }
      if (_mentions(text, _rest)) {
        (after['rest'] ??= {}).add(Days.add(c.createdAt, 1));
      }
    }
    // The highest rating of each complaint per day.
    final rated = <String, Map<DateTime, int>>{};
    for (final c in entries) {
      for (final MapEntry(key: k, value: s) in ratings[c.id]!.entries) {
        final days = rated[k] ??= {};
        final d = _day(c.createdAt);
        if ((days[d] ?? 0) < s) days[d] = s;
      }
    }
    final number = NumberFormat('0.0', _locale);
    final out = <(HelpLine, double)>[];
    for (final MapEntry(key: key, value: days) in rated.entries) {
      for (final MapEntry(key: activity, value: afterDays) in after.entries) {
        // A good night is not a remedy for poor sleep: the same thing.
        if (activity == 'sleep' &&
            const {'sleep', 'fatigue'}.contains(key.split('|').last)) {
          continue;
        }
        final on = [
          for (final e in days.entries)
            if (afterDays.contains(e.key)) e.value,
        ];
        final other = [
          for (final e in days.entries)
            if (!afterDays.contains(e.key)) e.value,
        ];
        if (on.length < minTimes || other.length < minTimes) continue;
        double mean(List<int> v) => v.reduce((a, b) => a + b) / v.length;
        final a = mean(on), b = mean(other);
        if ((a - b).abs() < minDifference) continue;
        final complaint = names[key] ?? key;
        final what = _t('helps.activity_$activity');
        out.add((
          HelpLine(
            complaintKey: key,
            complaint: complaint,
            what: what,
            activityId: activity,
            times: on.length,
            of: other.length,
            prefix: _t(
              'helps.after_activity',
              args: {'complaint': complaint, 'activity': what},
            ),
            result: _t(
              'helps.result_activity',
              args: {
                'after': number.format(a),
                'other': number.format(b),
                'n': '${on.length}',
                'm': '${other.length}',
              },
            ),
          ),
          a - b,
        ));
      }
    }
    // Lower ratings after it first, then the most days.
    out.sort((x, y) {
      final lower = (x.$2 < 0 ? 0 : 1).compareTo(y.$2 < 0 ? 0 : 1);
      return lower != 0 ? lower : y.$1.times.compareTo(x.$1.times);
    });
    return [for (final (line, _) in out) line];
  }

  /// "What helps" from everything on the phone: the journal, the doses
  /// marked taken, and exercise (logged, from the health app, or written
  /// in the journal). [from]–[to] narrows it to a period (the report);
  /// [entries] are the journal when the caller has it already.
  static List<HelpLine> onPhone({
    Translate? translate,
    String? locale,
    DateTime? from,
    DateTime? to,
    ChatRepository? chatRepository,
    Iterable<Chat>? entries,
  }) {
    final chats =
        chatRepository ??
        (getIt.isRegistered<ChatRepository>() ? getIt<ChatRepository>() : null);
    if (chats == null) return const [];
    final start = from == null ? null : _day(from);
    final end = to == null ? null : Days.add(to, 1);
    bool inPeriod(DateTime t) =>
        (start == null || !t.isBefore(start)) &&
        (end == null || t.isBefore(end));
    final medicines = getIt.isRegistered<MedicineRepository>()
        ? getIt<MedicineRepository>()
        : null;
    return WhatHelps(translate: translate, locale: locale).find(
      [
        for (final c in entries ?? Database.getAllChats())
          if (inPeriod(c.createdAt)) c,
      ],
      textOf: chats.userWords,
      alarmed: chats.isAlarm,
      updatesOf: (c) => updatesIn(Database.getMessagesForChat(c.id)),
      medicines: medicines?.all() ?? const [],
      doses: [
        for (final d in medicines?.doses() ?? const <Dose>[])
          if (inPeriod(d.at)) d,
      ],
      sessions: getIt.isRegistered<ExerciseRepository>()
          ? [
              for (final s in getIt<ExerciseRepository>().allSessions())
                if (inPeriod(s.at)) (at: s.at, activity: s.activity),
            ]
          : const [],
    );
  }
}
