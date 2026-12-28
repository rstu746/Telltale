import 'package:advice_log/services/plan_moments.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/database.dart';
import 'package:clock/clock.dart';

/// What the doctor said at a visit, in the user's own words.
class VisitNote {
  const VisitNote({required this.day, required this.text});

  final DateTime day;
  final String text;

  Map<String, String> toJson() => {'day': day.toIso8601String(), 'text': text};

  static VisitNote? fromJson(Object? j) {
    if (j is! Map) return null;
    final day = DateTime.tryParse('${j['day']}');
    final text = j['text'];
    if (day == null || text is! String || text.trim().isEmpty) return null;
    return VisitNote(day: day, text: text);
  }
}

/// The next appointment and notes from past visits, on the phone only
/// (encrypted settings, in the backup, gone with "delete my health data").
class Visits {
  Visits._();

  static const String nextKey = PlanMoments.nextAppointmentKey;
  static const String notesKey = 'visitNotes';

  /// The next appointment: the date on the appointment list when it has
  /// one, else the one set on the Visit tab or in onboarding. A date that
  /// has passed is not "next" any more.
  static DateTime? get next {
    final d =
        AppointmentPreps.load()?.appointment ??
        DateTime.tryParse('${Database.getSetting<String>(nextKey)}');
    if (d == null) return null;
    final now = clock.now();
    final today = DateTime(now.year, now.month, now.day);
    return DateTime(d.year, d.month, d.day).isBefore(today) ? null : d;
  }

  static Future<void> setNext(DateTime? day) async {
    // The same setting the plan moments read ("the report is ready").
    await PlanMoments.setNextAppointment(day);
    final prep = AppointmentPreps.load();
    if (prep != null) {
      await AppointmentPreps.save(prep.copyWith(appointment: () => day));
    }
  }

  /// Newest first.
  static List<VisitNote> get notes {
    final raw = Database.getSetting<List>(notesKey) ?? const [];
    return [
      for (final j in raw)
        if (VisitNote.fromJson(j) case final n?) n,
    ]..sort((a, b) => b.day.compareTo(a.day));
  }

  /// Notes what the doctor said today and closes the visit: the next
  /// appointment list and the next "since last visit" start from today.
  static Future<void> addNote(String text) async {
    final t = text.trim();
    if (t.isEmpty) return;
    final now = clock.now();
    final note = VisitNote(
      day: DateTime(now.year, now.month, now.day),
      text: t,
    );
    await Database.setSetting(notesKey, [
      for (final n in [note, ...notes]) n.toJson(),
    ]);
    await AppointmentPreps.done();
    await PlanMoments.setNextAppointment(null);
  }

  static Future<void> removeNote(VisitNote note) async {
    await Database.setSetting(notesKey, [
      for (final n in notes)
        if (!(n.day == note.day && n.text == note.text)) n.toJson(),
    ]);
  }

  /// The day of the last visit, if one was marked.
  static DateTime? get lastVisit => AppointmentPreps.lastAppointment;
}
