import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/services/reading_lines.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/translator.dart';
import 'package:intl/intl.dart';

/// What a guided question is trying to find out. Used to skip questions the
/// user has already answered.
enum _Topic { onset, severity, triggers, duration, other }

/// Offline assistant that walks the user through a structured health log
/// (onset, severity, triggers, related symptoms) without a language model.
class GuidedAssistant {
  GuidedAssistant({Translate? translate})
    : _translate = translate ?? defaultTranslate;

  final Translate _translate;

  /// The translation function, with the care country's wording.
  Translate get translate => _translate;

  static const Map<String, List<_Topic>> _flows = {
    'symptom': [_Topic.onset, _Topic.severity, _Topic.triggers, _Topic.other],
    'mental': [_Topic.onset, _Topic.severity, _Topic.triggers, _Topic.other],
    'sleep': [_Topic.duration, _Topic.other, _Topic.triggers, _Topic.severity],
    'lifestyle': [_Topic.duration, _Topic.severity, _Topic.other, _Topic.other],
  };

  static final RegExp _onset = RegExp(
    r"\b(since|started|starting|began|ago|yesterday|today|this morning|"
    r'last night|tonight|monday|tuesday|wednesday|thursday|friday|saturday|'
    r'sunday|last week|for \d+|for (a|two|three|few|several) (days?|weeks?|hours?)|'
    r'sinds|gisteren|vandaag|vanochtend|vannacht|geleden|begon|afgelopen)\b',
  );
  static final RegExp _severity = RegExp(
    r'\b(10|[0-9])\s*(/|out of|op de|van de)\s*10\b',
  );
  static final RegExp _triggers = RegExp(
    r'\b(after|when i|worse|better|helps|helped|triggered|because|'
    r'erger|beter|helpt|hielp|na het|door)\b',
  );
  static final RegExp _duration = RegExp(
    r'\b\d+(\.\d+)?\s*(h|hrs?|hours?|min|mins|minutes?|km|k|miles?|uur|'
    r'minuten|kilometer)\b',
  );

  /// Fixed replies the models never word: urgent help, and children.
  String safetyReply(SafetyLevel level) => _translate(
    level == SafetyLevel.crisis ? 'guided.crisis' : 'guided.emergency',
  );

  /// Repeated after an alarm earlier in the same entry, with the reason
  /// that fits it ([kind]: "chest", "headache", "stroke" or "other"): "it
  /// eased, probably stress" after chest pain needs a chest reason.
  String safetyReminder(SafetyLevel level, {String kind = 'other'}) =>
      _translate(
        level == SafetyLevel.crisis
            ? 'guided.crisis_reminder'
            : kind == 'back'
            ? 'safety2.reminder_back'
            : 'guided.emergency_reminder_$kind',
      );

  /// An alarm that may be over ([what]: "chest" or "breath"): saved, and
  /// call now if they have it now. The card under it asks "do you have it
  /// now?".
  String unsureAlarm(String what) => _translate(
    'safety2.unsure_reply',
    args: {'what': _translate('safety2.what_$what')},
  );

  /// The answer to "do you have it now?": the emergency advice, or logged
  /// without an alarm.
  String alarmNowAnswer({required bool yes}) =>
      _translate(yes ? 'guided.emergency' : 'safety2.answer_no');

  /// The dated note on an entry whose alarm was cleared: "This wasn't an
  /// emergency" ([dismissed]) or "no, it has gone".
  String alarmNote({required bool dismissed, required String date}) =>
      _translate(
        dismissed ? 'safety2.dismissed_note' : 'safety2.said_no_note',
        args: {'date': date},
      );

  /// A red flag with back pain ([flag]: "cauda", "weakness" or
  /// "night_weight"); [again]: said before in this entry.
  String backRedFlag(String flag, {bool again = false}) => _translate(
    again
        ? 'safety2.back_again'
        : 'safety2.back_${flag == 'night_weight' ? 'night' : flag}',
  );

  /// The first reply in the days after a remark about suicide or
  /// self-harm opens with this gentle check, with the crisis lines and the
  /// GP (CrisisFollowUp).
  String crisisCheck() => _translate('guided.crisis_check');

  /// Low mood on several days ([kind] "days") or for weeks ("weeks"):
  /// where to get support, once a day. [parent]: a new parent, who can also
  /// turn to the consultatiebureau or health visitor.
  String moodSupport(String kind, {bool parent = false}) => [
    _translate('guided.mood_support_$kind'),
    if (parent) _translate('guided.mood_support_parent'),
  ].join(' ');

  String childReply({required bool urgent}) =>
      _translate(urgent ? 'guided.child_urgent' : 'guided.child');

  /// After the emergency reply for signs of a stroke: call even if they
  /// have passed.
  String strokeNote() => _translate('guided.emergency_stroke');

  /// Blood when they wipe or in their poo ([again]: said before in this
  /// entry).
  String rectalBlood({required bool again}) =>
      _translate(again ? 'guided.rectal_blood_again' : 'guided.rectal_blood');

  /// New one-sided numbness or tingling: a GP today ([again]: said
  /// before in this entry).
  String numbnessToday({required bool again}) => _translate(
    again ? 'guided.numbness_today_again' : 'guided.numbness_today',
  );

  String updateReply(FollowUpOutcome outcome, String title) =>
      _translate('guided.update_${outcome.name}', args: {'title': title});

  /// "Noted: blood pressure 138/86 (morning). Lower than your last.": the
  /// readings in the user's message, every one on its own line, so they
  /// see they were kept as numbers. Compared with the last reading of the
  /// same kind in [earlier] (the user's other entries). Never a verdict.
  /// Null without any.
  String? readingsNote(
    List<Reading> readings,
    String languageCode, {
    Iterable<Reading> earlier = const [],
  }) {
    final note = ReadingLines(translate: _translate).note(
      ReadingLines.of(readings, earlier: earlier),
      languageCode: languageCode,
    );
    if (note == null || !readings.any(isVeryHighPressure)) return note;
    // The one number the app still acts on: a referral, not a verdict.
    return '$note\n\n${_translate('readings2.very_high_net')}';
  }

  /// A blood pressure of 180/120 or more: the app only says whom to call.
  static bool isVeryHighPressure(Reading r) =>
      r.kind == ReadingKind.bloodPressure &&
      (r.value >= 180 || (r.lower ?? 0) >= 120);

  /// "Your back pain is still going (since 21 Nov). Your shoulder pain is
  /// new." Never a tally of how often: dates, in plain words. Null when
  /// everything is new (nothing to compare with).
  String? courseNote(Iterable<TimelineItem> items, String languageCode) {
    // A blood pressure reading is a measurement, not a complaint that
    // comes back.
    final list = [
      for (final i in items)
        // A run or soreness after one is not a complaint that comes back:
        // every training topic shares one key, so "your muscle soreness is
        // back" would date it from the last run.
        if (ComplaintCounts.isComplaint(i.topic) &&
            !RegExp(
              r'blood pressure|bloeddruk',
              caseSensitive: false,
            ).hasMatch(i.topic.tag))
          i,
    ];
    if (list.every((i) => i.course == Course.fresh)) return null;
    DateFormat date;
    try {
      date = DateFormat('d MMM', languageCode);
    } on Exception {
      // Date names not loaded (tests, an unknown language).
      date = DateFormat('d MMM');
    }
    // "Your back pain", not "Your Back pain"; "IBS" keeps its capitals.
    String label(TimelineItem i) {
      final name = i.topic.tag.isEmpty
          ? _translate(i.topic.domain.labelKey)
          : i.topic.tag;
      if (name.length < 2 || name[1] != name[1].toLowerCase()) return name;
      return name[0].toLowerCase() + name.substring(1);
    }

    final parts = [
      for (final i in list)
        switch (i.course) {
          Course.continuing => _translate(
            'guided.course_continuing',
            args: {
              'label': label(i),
              'date': date.format(i.episodeStart),
              'day': '${i.day}',
            },
          ),
          Course.recurring => _translate(
            'guided.course_recurring',
            args: {'label': label(i), 'date': date.format(i.previousAt!)},
          ),
          Course.fresh => _translate(
            'guided.course_fresh',
            args: {'label': label(i)},
          ),
        },
    ];
    return _translate('guided.course_line', args: {'items': parts.join(' ')});
  }

  /// A good day or a training session: acknowledged, nothing to fix.
  String goodDay({bool training = false, int seed = 0}) =>
      _translate('guided.${training ? 'training' : 'good_day'}.${seed % 3}');

  /// Muscles sore from training: noted, with no advice; the card under
  /// it asks whether it is the usual soreness ([goodDay]: they said they
  /// feel good).
  String soreness({bool goodDay = false}) =>
      _translate(goodDay ? 'guided.soreness_good' : 'guided.soreness_noted');

  /// The soreness card answered "pain or an injury": noted as [names],
  /// and what it is like.
  String sorenessIsPain(List<String> names, String languageCode) {
    final and = languageCode == 'nl' ? ' en ' : ' and ';
    final list = names.length <= 1
        ? names.join()
        : '${names.take(names.length - 1).join(', ')}$and${names.last}';
    return _translate('guided.soreness_pain', args: {'names': list});
  }

  /// The answer to the soreness card: the usual soreness, or not sure
  /// (then when to get it checked).
  String sorenessAnswer({required bool unsure}) =>
      _translate(unsure ? 'guided.soreness_unsure' : 'guided.soreness_usual');

  /// The one question a first reply asks when the entry has no complaint
  /// yet: is anything bothering them.
  String checkIn() => _translate('guided.check_in');

  /// "Hello?", "are you there?": a short answer, not the advice again.
  String hello() => _translate('guided.hello');

  /// "Thanks", "ok": nothing to add.
  String thanks() => _translate('guided.thanks');

  /// A request that has nothing to do with health (a recipe, the weather).
  String offTopic() => _translate('guided.off_topic');

  /// The same reply would be given again: ask what changed instead.
  String sameAdvice() => _translate('guided.same_advice');

  /// After the child reply, when a dose was asked: who to ask.
  String childDose() => _translate('guided.child_dose');

  /// Fixed answer when the user asks whether something is a serious
  /// condition ("is this cancer?") or about their mental health.
  String diagnosisReply({bool mental = false}) =>
      _translate(mental ? 'guided.diagnosis_mental' : 'guided.diagnosis');

  /// "Is this a cold?": the app can't say what it is; a pharmacist or GP
  /// can. The entry is logged as usual.
  String cannotSay() => _translate('guided.cannot_say');

  /// Replies to the latest user message.
  ///
  /// [previousReplies] are the assistant's earlier messages in this entry and
  /// [userText] is everything the user has written so far.
  String reply({
    required HealthDomain domain,
    required List<String> previousReplies,
    required String userText,
    required SafetyLevel safety,
    String name = '',
  }) {
    if (safety == SafetyLevel.crisis) return _translate('guided.crisis');
    if (safety == SafetyLevel.emergency) return _translate('guided.emergency');

    final flow = _flowFor(domain);
    final topics = _flows[flow]!;
    final normalized = TextUtils.normalize(userText);
    // "No headache today, back is fine", "my manager is a pain in the
    // neck": nothing to ask about.
    final nothingWrong =
        domain == HealthDomain.general &&
        TextUtils.withoutNonComplaints(userText) !=
            userText.toLowerCase().replaceAll('’', "'");

    String? question;
    for (var i = 0; i < topics.length; i++) {
      final candidate = _translate('guided.$flow.$i');
      final alreadyAsked = previousReplies.any((r) => r.contains(candidate));
      if (!nothingWrong && !alreadyAsked && !_answered(topics[i], normalized)) {
        question = candidate;
        break;
      }
    }

    if (previousReplies.isEmpty) {
      final greeting = name.isEmpty
          ? _translate('guided.added')
          : _translate('guided.thanks_name', args: {'name': name});
      return question == null ? greeting : '$greeting $question';
    }
    return question ?? _translate('guided.done');
  }

  static String _flowFor(HealthDomain domain) => switch (domain) {
    HealthDomain.mental => 'mental',
    HealthDomain.fitness || HealthDomain.nutrition => 'lifestyle',
    HealthDomain.sleep => 'sleep',
    _ => 'symptom',
  };

  static bool _answered(_Topic topic, String text) => switch (topic) {
    _Topic.onset => _onset.hasMatch(text),
    _Topic.severity => _severity.hasMatch(text),
    _Topic.triggers => _triggers.hasMatch(text),
    _Topic.duration => _duration.hasMatch(text),
    _Topic.other => false,
  };
}
