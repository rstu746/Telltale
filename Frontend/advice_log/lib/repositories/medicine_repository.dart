import 'package:advice_log/services/days.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/services/database.dart';
import 'package:clock/clock.dart';

/// A planned dose today: the medicine, its time, and the dose taken for it.
class PlannedDose {
  const PlannedDose(this.medicine, this.slot, this.taken, {this.day});

  final Medicine medicine;

  /// "08:00".
  final String slot;
  final Dose? taken;

  /// The day it was planned for (today when null).
  final DateTime? day;

  /// Not marked by the end of its window ([MedicineRepository.doseWindow]
  /// after its time): shown plainly as "Not marked", not as "yet".
  bool notMarked(DateTime now) =>
      taken == null &&
      now.isAfter(on(day ?? now).add(MedicineRepository.doseWindow));

  DateTime on(DateTime day) {
    final p = slot.split(':');
    return DateTime(
      day.year,
      day.month,
      day.day,
      int.parse(p[0]),
      int.parse(p[1]),
    );
  }
}

/// How a medicine went in a period: doses taken against planned, or how
/// often it was needed.
class MedicineUse {
  const MedicineUse({
    required this.medicine,
    required this.doses,
    required this.days,
    this.planned = 0,
    this.takenPlanned = 0,
    this.countedFrom,
  });

  final Medicine medicine;

  /// Doses logged in the period.
  final int doses;

  /// Days with at least one dose.
  final int days;

  /// For a scheduled medicine: planned doses up to now, and how many of
  /// them were marked taken.
  final int planned;
  final int takenPlanned;

  /// The first day [planned] counts from: the day the medicine was added
  /// when that is in the period ("13 of the 14 planned times since 2 Dec").
  final DateTime? countedFrom;
}

/// A when-needed medicine's last dose: "Last: 14:20".
class RecentUse {
  const RecentUse({required this.last});

  final DateTime last;
}

/// The user's medicines and the doses they marked as taken, on the phone
/// (encrypted settings, in the backup, gone with "delete my health data").
class MedicineRepository {
  static const String medicinesKey = 'medicines';
  static const String dosesKey = 'medicineDoses';

  /// Doses older than this are dropped.
  static const int keepDays = 400;

  /// How long after its time a planned dose can still be marked before it
  /// shows as "Not marked".
  static const Duration doseWindow = Duration(hours: 3);

  List<Medicine> all() => [
    for (final j in Database.getSetting<List>(medicinesKey) ?? const [])
      ?Medicine.fromJson(j),
  ];

  List<Medicine> get active => [
    for (final m in all())
      if (m.isActive) m,
  ];

  Medicine? byId(String id) {
    for (final m in all()) {
      if (m.id == id) return m;
    }
    return null;
  }

  List<Dose> doses() => [
    for (final j in Database.getSetting<List>(dosesKey) ?? const [])
      ?Dose.fromJson(j),
  ];

  Future<void> _saveMedicines(List<Medicine> list) =>
      Database.setSetting(medicinesKey, [for (final m in list) m.toJson()]);

  Future<void> _saveDoses(List<Dose> list) {
    final cutoff = clock.now().subtract(const Duration(days: keepDays));
    return Database.setSetting(dosesKey, [
      for (final d in list)
        if (d.at.isAfter(cutoff)) d.toJson(),
    ]);
  }

  static int _seq = 0;

  /// Unique also when two are made in the same microsecond (or a test clock).
  static String newId() => '${clock.now().microsecondsSinceEpoch}-${_seq++}';

  /// Adds [m] or replaces the medicine with its id.
  Future<void> save(Medicine m) async {
    final list = all();
    final i = list.indexWhere((x) => x.id == m.id);
    if (i == -1) {
      list.add(m);
    } else {
      list[i] = m;
    }
    await _saveMedicines(list);
  }

  /// Stops [id] today; it stays in the history and the report.
  Future<void> stop(String id) async {
    final m = byId(id);
    if (m == null) return;
    await save(m.copyWith(stopped: () => clock.now()));
  }

  /// Removes [id] and its doses (added by mistake).
  Future<void> delete(String id) async {
    await _saveMedicines([
      for (final m in all())
        if (m.id != id) m,
    ]);
    await _saveDoses([
      for (final d in doses())
        if (d.medicineId != id) d,
    ]);
  }

  /// Logs a dose of [m] at [at] (now), for the planned [slot] if any.
  Future<Dose> take(Medicine m, {String? slot, DateTime? at}) async {
    final dose = Dose(
      id: newId(),
      medicineId: m.id,
      at: at ?? clock.now(),
      slot: slot,
    );
    await _saveDoses([...doses(), dose]);
    return dose;
  }

  /// Gives doses another time: the entry they were marked from has one.
  Future<void> moveDoses(Map<String, DateTime> to) async {
    if (to.isEmpty) return;
    await _saveDoses([
      for (final d in doses())
        if (to[d.id] case final at?)
          Dose(id: d.id, medicineId: d.medicineId, at: at, slot: d.slot)
        else
          d,
    ]);
  }

  Future<void> undo(String doseId) => _saveDoses([
    for (final d in doses())
      if (d.id != doseId) d,
  ]);

  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

  /// The planned doses of [day] (today), in time order.
  List<PlannedDose> planned({DateTime? day}) {
    final d = _day(day ?? clock.now());
    final taken = [
      for (final x in doses())
        if (_day(x.at) == d && x.slot != null) x,
    ];
    final out = <PlannedDose>[];
    for (final m in active) {
      if (m.kind != MedicineKind.scheduled) continue;
      if (_day(m.added).isAfter(d)) continue;
      for (final slot in m.times) {
        Dose? dose;
        for (final x in taken) {
          if (x.medicineId == m.id && x.slot == slot) dose = x;
        }
        out.add(PlannedDose(m, slot, dose, day: d));
      }
    }
    out.sort((a, b) => a.slot.compareTo(b.slot));
    return out;
  }

  /// Planned doses in [from]–[to] (inclusive days) that were not marked by
  /// the end of their window, newest first; never before a medicine was
  /// added or after it was stopped.
  List<PlannedDose> notMarked(DateTime from, DateTime to, {DateTime? now}) {
    final at = now ?? clock.now();
    final out = <PlannedDose>[];
    for (
      var day = _day(to);
      !day.isBefore(_day(from));
      day = DateTime(day.year, day.month, day.day - 1)
    ) {
      for (final p in planned(day: day)) {
        if (p.notMarked(at)) out.add(p);
      }
    }
    out.sort((a, b) => b.on(b.day!).compareTo(a.on(a.day!)));
    return out;
  }

  /// Marks the planned dose [p] as taken at its own time (a dose the user
  /// forgot to tick).
  Future<Dose> takeLate(PlannedDose p) =>
      take(p.medicine, slot: p.slot, at: p.on(p.day ?? clock.now()));

  /// [m]'s last dose up to [now], or null when it was never taken.
  RecentUse? recentUse(Medicine m, {DateTime? now}) {
    final at = now ?? clock.now();
    final mine = [
      for (final d in doses())
        if (d.medicineId == m.id && !d.at.isAfter(at)) d.at,
    ];
    if (mine.isEmpty) return null;
    return RecentUse(last: mine.reduce((a, b) => a.isAfter(b) ? a : b));
  }

  /// Doses logged in [from]–[to] (inclusive days), oldest first.
  List<Dose> dosesIn(DateTime from, DateTime to) {
    final start = _day(from);
    final end = Days.add(to, 1);
    return [
      for (final d in doses())
        if (!d.at.isBefore(start) && d.at.isBefore(end)) d,
    ]..sort((a, b) => a.at.compareTo(b.at));
  }

  /// How each medicine went in [from]–[to]: the ones taken then or
  /// active, scheduled first.
  List<MedicineUse> use(DateTime from, DateTime to) {
    final now = clock.now();
    final start = _day(from);
    final end = to.isAfter(now) ? now : to;
    final inPeriod = dosesIn(from, to);
    final out = <MedicineUse>[];
    for (final m in all()) {
      final mine = [
        for (final d in inPeriod)
          if (d.medicineId == m.id) d,
      ];
      final activeThen =
          !m.added.isAfter(end) &&
          (m.stopped == null || !m.stopped!.isBefore(start));
      if (mine.isEmpty && !activeThen) continue;
      var planned = 0, takenPlanned = 0;
      DateTime? countedFrom;
      if (m.kind == MedicineKind.scheduled) {
        // Only from the day it was added: "13 of 41" for a medicine added
        // this week read as 28 missed tablets.
        final first = _day(m.added).isAfter(start) ? _day(m.added) : start;
        countedFrom = first;
        final last = m.stopped != null && m.stopped!.isBefore(end)
            ? m.stopped!
            : end;
        for (
          var day = first;
          !day.isAfter(_day(last));
          day = DateTime(day.year, day.month, day.day + 1)
        ) {
          for (final slot in m.times) {
            final p = slot.split(':');
            final at = DateTime(
              day.year,
              day.month,
              day.day,
              int.parse(p[0]),
              int.parse(p[1]),
            );
            if (at.isAfter(now)) continue;
            planned++;
            if (mine.any((d) => d.slot == slot && _day(d.at) == day)) {
              takenPlanned++;
            }
          }
        }
      }
      out.add(
        MedicineUse(
          medicine: m,
          doses: mine.length,
          days: {for (final d in mine) _day(d.at)}.length,
          planned: planned,
          takenPlanned: takenPlanned,
          countedFrom: countedFrom,
        ),
      );
    }
    out.sort((a, b) {
      if (a.medicine.kind != b.medicine.kind) {
        return a.medicine.kind.index.compareTo(b.medicine.kind.index);
      }
      return b.doses.compareTo(a.doses);
    });
    return out;
  }
}
