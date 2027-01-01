import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/readings.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

/// The user's own trackers and what they noted each day, on the phone
/// (encrypted settings, in the backup and the CSV export, gone with
/// "delete my health data").
class TrackerRepository {
  static const String trackersKey = 'trackers';
  static const String valuesKey = 'trackerValues';

  /// What the app filled in itself, as "tracker|day": value, so a value
  /// the user changed by hand is told apart and left alone.
  static const String autoKey = 'trackerAuto';

  /// The highest count a day can have: a slip of the thumb, not a record.
  static const int maxCount = 99;

  /// Goes up whenever a tracker or a value changes, so cards that show
  /// them (the challenges on Home) redraw.
  final ValueNotifier<int> changes = ValueNotifier(0);

  void _changed() => changes.value++;

  /// The challenges among the trackers; without [includeOver], only those
  /// not yet past their last day on [now].
  List<Tracker> challenges({DateTime? now, bool includeOver = false}) {
    final today = CheckIn.dayKey(now ?? clock.now());
    return [
      for (final t in all())
        if (t.endDay case final end?)
          if (includeOver || end.compareTo(today) >= 0) t,
    ];
  }

  List<Tracker> all() => [
    for (final j in Database.getSetting<List>(trackersKey) ?? const [])
      ?Tracker.fromJson(j),
  ];

  Tracker? byId(String id) {
    for (final t in all()) {
      if (t.id == id) return t;
    }
    return null;
  }

  /// Every value noted, oldest first; of one tracker with [trackerId].
  List<TrackerValue> values({String? trackerId}) => [
    for (final j in Database.getSetting<List>(valuesKey) ?? const [])
      if (TrackerValue.fromJson(j) case final v?)
        if (trackerId == null || v.trackerId == trackerId) v,
  ]..sort((a, b) => a.day.compareTo(b.day));

  /// Values of [trackerId] between [from] and [to] (inclusive days).
  List<TrackerValue> valuesIn(String trackerId, DateTime from, DateTime to) {
    final start = CheckIn.dayKey(from), end = CheckIn.dayKey(to);
    return [
      for (final v in values(trackerId: trackerId))
        if (v.day.compareTo(start) >= 0 && v.day.compareTo(end) <= 0) v,
    ];
  }

  /// What was noted for [trackerId] on [day] (today), or null.
  double? valueOn(String trackerId, {DateTime? day}) {
    final key = CheckIn.dayKey(day ?? clock.now());
    for (final v in values(trackerId: trackerId)) {
      if (v.day == key) return v.value;
    }
    return null;
  }

  static int _seq = 0;

  /// Unique also when two are made in the same microsecond (or a test clock).
  static String newId() => '${clock.now().microsecondsSinceEpoch}-${_seq++}';

  /// Adds [t] or replaces the tracker with its id.
  Future<void> save(Tracker t) async {
    final list = all();
    final i = list.indexWhere((x) => x.id == t.id);
    if (i == -1) {
      list.add(t);
    } else {
      list[i] = t;
    }
    await Database.setSetting(trackersKey, [for (final x in list) x.toJson()]);
    _changed();
  }

  /// Removes [id] and everything noted for it.
  Future<void> delete(String id) async {
    await Database.setSetting(trackersKey, [
      for (final t in all())
        if (t.id != id) t.toJson(),
    ]);
    await _saveValues([
      for (final v in values())
        if (v.trackerId != id) v,
    ]);
  }

  Future<void> _saveValues(List<TrackerValue> list) async {
    await Database.setSetting(valuesKey, [for (final v in list) v.toJson()]);
    _changed();
  }

  /// Fills in what the app knows: [found] per tracker id and day key, null
  /// for nothing. A day the user set or cleared by hand stays as it is.
  /// Returns whether anything changed.
  Future<bool> fillIn(Map<String, Map<String, double?>> found) async {
    final auto = <String, double>{
      for (final e in (Database.getSetting<Map>(autoKey) ?? const {}).entries)
        if (e.value is num) '${e.key}': (e.value as num).toDouble(),
    };
    final now = {for (final v in values()) '${v.trackerId}|${v.day}': v};
    var changed = false;
    for (final MapEntry(key: id, value: days) in found.entries) {
      for (final MapEntry(key: day, :value) in days.entries) {
        final key = '$id|$day';
        final current = now[key]?.value;
        if (current != auto[key] || current == value) continue;
        changed = true;
        if (value == null) {
          now.remove(key);
          auto.remove(key);
        } else {
          now[key] = TrackerValue(trackerId: id, day: day, value: value);
          auto[key] = value;
        }
      }
    }
    if (!changed) return false;
    final ids = {for (final t in all()) t.id};
    await Future.wait([
      Database.setSetting(autoKey, {
        for (final e in auto.entries)
          if (ids.contains(e.key.split('|').first)) e.key: e.value,
      }),
      _saveValues(now.values.toList()),
    ]);
    return true;
  }

  /// Notes [value] for [trackerId] on [day] (today); null clears the day.
  Future<void> setValue(String trackerId, double? value, {DateTime? day}) {
    final key = CheckIn.dayKey(day ?? clock.now());
    return _saveValues([
      for (final v in values())
        if (v.trackerId != trackerId || v.day != key) v,
      if (value != null)
        TrackerValue(trackerId: trackerId, day: key, value: value),
    ]);
  }

  /// One more (or, with a negative [delta], one less) for a count tracker
  /// on [day]; at 0 the day is cleared. Returns the new count.
  Future<int> addCount(Tracker t, int delta, {DateTime? day}) async {
    final now = (valueOn(t.id, day: day) ?? 0).round();
    final next = (now + delta).clamp(0, maxCount);
    await setValue(t.id, next == 0 ? null : next.toDouble(), day: day);
    return next;
  }

  /// Turns a yes/no tracker's day to yes, or back. Returns whether it is
  /// yes now.
  Future<bool> toggle(Tracker t, {DateTime? day}) async {
    final yes = (valueOn(t.id, day: day) ?? 0) > 0;
    await setValue(t.id, yes ? null : 1, day: day);
    return !yes;
  }

  static final Map<ReadingKind, RegExp> _readingNames = {
    ReadingKind.bloodPressure: RegExp(
      r'blood ?pressure|bloeddruk|\bbp\b|\brr\b',
    ),
    ReadingKind.pulse: RegExp(r'pulse|heart ?rate|hartslag|\bpols\b'),
    ReadingKind.glucose: RegExp(
      r'glucose|blood ?sugar|bloedsuiker|\bsuiker|\bglucos',
    ),
    ReadingKind.temperature: RegExp(r'temperat|fever|koorts|\btemp\b'),
  };

  /// The reading the app already keeps under [name] (blood pressure,
  /// pulse, glucose, temperature, written in an entry), or null: those are
  /// not made into a tracker of their own.
  static ReadingKind? readingFor(String name) {
    final n = name.toLowerCase();
    for (final e in _readingNames.entries) {
      if (e.value.hasMatch(n)) return e.key;
    }
    return null;
  }
}
