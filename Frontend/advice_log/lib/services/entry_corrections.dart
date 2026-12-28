import 'dart:convert';

import 'package:advice_log/models/exercise.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/readings.dart';

/// One reading the user added to an entry by tapping, or the context they
/// gave a reading the words named ("left arm", "this morning").
class ReadingCorrection {
  const ReadingCorrection(
    this.kind,
    this.value, {
    this.lower,
    this.time,
    this.position,
    this.arm,
  });

  final ReadingKind kind;
  final double value;
  final double? lower;
  final ReadingTime? time;
  final ReadingPosition? position;

  /// "left" or "right", for blood pressure.
  final String? arm;

  Reading toReading() => Reading(
    kind,
    value,
    lower: lower,
    time: time,
    position: position,
    arm: arm,
  );

  Map<String, Object?> toJson() => {
    'k': kind.name,
    'v': value,
    'l': ?lower,
    't': ?time?.name,
    'p': ?position?.name,
    'a': ?arm,
  };

  static ReadingCorrection? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = ReadingKind.values
        .where((k) => k.name == raw['k'])
        .firstOrNull;
    final v = raw['v'];
    if (kind == null || v is! num) return null;
    return ReadingCorrection(
      kind,
      v.toDouble(),
      lower: (raw['l'] as num?)?.toDouble(),
      time: ReadingTime.values.where((t) => t.name == raw['t']).firstOrNull,
      position: ReadingPosition.values
          .where((p) => p.name == raw['p'])
          .firstOrNull,
      arm: raw['a'] is String ? raw['a'] as String : null,
    );
  }
}

/// What the user changed on an entry for the parts every screen reads
/// from its words: a medicine, an exercise, a reading or a thing of the
/// day taken off ("that wasn't me"), and ones added by tapping. Complaints,
/// how bad they were, what they were like and what was tapped for the day
/// keep their own places (the entry, [SymptomDetails], [EntryThings]);
/// this only holds what the words alone would get wrong.
///
/// The readers apply it where they read the words: the receipt, the
/// readings, the exercise from the journal, the medicines in the doctor's
/// report and the patterns. Kept with the journal: encrypted, in backups,
/// wiped with the data and with the entry.
abstract final class EntryCorrections {
  static const String key = 'entryCorrections';

  static Map<String, Map<String, Object?>> _raw() {
    String? text;
    try {
      text = Database.getSetting<String>(key);
    } on Object {
      // No journal open (a plain unit test): nothing was changed.
      return {};
    }
    if (text == null || text.isEmpty) return {};
    Object? raw;
    try {
      raw = jsonDecode(text);
    } on FormatException {
      return {};
    }
    if (raw is! Map) return {};
    return {
      for (final e in raw.entries)
        if (e.value is Map)
          '${e.key}': {...(e.value as Map).cast<String, Object?>()},
    };
  }

  static Future<void> _write(Map<String, Map<String, Object?>> all) =>
      Database.setSetting(key, jsonEncode(all));

  /// The raw corrections of [chatId], for undo.
  static Map<String, Object?>? rawOf(String chatId) => _raw()[chatId];

  /// Puts back what [rawOf] gave for [chatId].
  static Future<void> restore(String chatId, Map<String, Object?>? raw) async {
    final all = _raw();
    if (raw == null || raw.isEmpty) {
      if (all.remove(chatId) == null) return;
    } else {
      all[chatId] = raw;
    }
    await _write(all);
  }

  /// Leaves out entries that no longer exist.
  static Future<void> forget(String chatId) => restore(chatId, null);

  static List<String> _list(Map<String, Object?>? m, String field) => [
    for (final v in (m?[field] as List?) ?? const []) '$v',
  ];

  static Future<void> _update(
    String chatId,
    void Function(Map<String, Object?> m) change,
  ) async {
    final all = _raw();
    final m = all[chatId] ?? <String, Object?>{};
    change(m);
    m.removeWhere((_, v) => v == null || (v is List && v.isEmpty));
    if (m.isEmpty) {
      all.remove(chatId);
    } else {
      all[chatId] = m;
    }
    await _write(all);
  }

  static Future<void> _addTo(String chatId, String field, String value) =>
      _update(chatId, (m) {
        final list = _list(m, field);
        if (!list.contains(value)) list.add(value);
        m[field] = list;
      });

  static Future<void> _removeFrom(String chatId, String field, String value) =>
      _update(chatId, (m) {
        m[field] = [
          for (final v in _list(m, field))
            if (v != value) v,
        ];
      });

  // ------------------------------------------------------ things of the day

  /// [Thing] keys taken off [chatId]: not counted for its day, whatever the
  /// words or the model say.
  static Set<String> removedThings(String chatId) =>
      _list(_raw()[chatId], 'xt').toSet();

  /// Every entry's removed things: entry id → thing keys.
  static Map<String, Set<String>> allRemovedThings() => {
    for (final e in _raw().entries)
      if (_list(e.value, 'xt') case final l when l.isNotEmpty) e.key: l.toSet(),
  };

  static Future<void> removeThings(String chatId, Iterable<String> keys) =>
      _update(chatId, (m) {
        m['xt'] = {..._list(m, 'xt'), ...keys}.toList();
      });

  static Future<void> keepThings(String chatId, Iterable<String> keys) =>
      _update(chatId, (m) {
        final drop = keys.toSet();
        m['xt'] = [
          for (final k in _list(m, 'xt'))
            if (!drop.contains(k)) k,
        ];
      });

  // -------------------------------------------------------------- medicines

  static String _norm(String name) => name.trim().toLowerCase();

  /// Medicine names taken off [chatId] (lower case).
  static Set<String> removedMedicines(String chatId) =>
      _list(_raw()[chatId], 'xm').toSet();

  /// Medicine names added to [chatId] by tapping, as written.
  static List<String> addedMedicines(String chatId) =>
      _list(_raw()[chatId], 'am');

  /// Doses on the medicines list marked taken from [chatId].
  static List<String> doses(String chatId) => _list(_raw()[chatId], 'dose');

  static Future<void> removeMedicine(String chatId, String name) =>
      _update(chatId, (m) {
        final n = _norm(name);
        final added = _list(m, 'am');
        if (added.any((a) => _norm(a) == n)) {
          m['am'] = [
            for (final a in added)
              if (_norm(a) != n) a,
          ];
        } else {
          m['xm'] = {..._list(m, 'xm'), n}.toList();
        }
      });

  static Future<void> addMedicine(String chatId, String name) =>
      _update(chatId, (m) {
        final n = _norm(name);
        final removed = _list(m, 'xm');
        if (removed.contains(n)) {
          m['xm'] = [
            for (final r in removed)
              if (r != n) r,
          ];
        } else if (!_list(m, 'am').any((a) => _norm(a) == n)) {
          m['am'] = [..._list(m, 'am'), name.trim()];
        }
      });

  static Future<void> addDose(String chatId, String doseId) =>
      _addTo(chatId, 'dose', doseId);

  static Future<void> removeDose(String chatId, String doseId) =>
      _removeFrom(chatId, 'dose', doseId);

  /// [names] (from the words) as they stand after the corrections of
  /// [chatId]: removed ones out, added ones in, each once.
  static List<String> medicinesOf(String chatId, List<String> names) {
    final m = _raw()[chatId];
    final removed = _list(m, 'xm').toSet();
    final out = <String>[];
    for (final n in [...names, ..._list(m, 'am')]) {
      if (removed.contains(_norm(n))) continue;
      if (out.any((o) => _norm(o) == _norm(n))) continue;
      out.add(n);
    }
    return out;
  }

  // --------------------------------------------------------------- exercise

  /// Activities taken off [chatId] ([Activity.id]).
  static Set<String> removedActivities(String chatId) =>
      _list(_raw()[chatId], 'xa').toSet();

  /// Activities added by tapping, with their minutes.
  static List<(Activity, int?)> addedActivities(String chatId) => [
    for (final s in _list(_raw()[chatId], 'aa'))
      if (Activity.values.where((a) => a.id == s.split(':').first).firstOrNull
          case final a?)
        (a, int.tryParse(s.split(':').skip(1).firstOrNull ?? '')),
  ];

  static Future<void> setActivity(
    String chatId,
    Activity activity, {
    int? minutes,
  }) => _update(chatId, (m) {
    m['xa'] = [
      for (final a in _list(m, 'xa'))
        if (a != activity.id) a,
    ];
    m['aa'] = [
      for (final a in _list(m, 'aa'))
        if (a.split(':').first != activity.id) a,
      '${activity.id}:${minutes ?? ''}',
    ];
  });

  static Future<void> removeActivity(String chatId, Activity activity) =>
      _update(chatId, (m) {
        m['aa'] = [
          for (final a in _list(m, 'aa'))
            if (a.split(':').first != activity.id) a,
        ];
        m['xa'] = {..._list(m, 'xa'), activity.id}.toList();
      });

  /// [found] (from the words) after the corrections of [chatId]: an
  /// activity set by tapping wins with its minutes.
  static List<(Activity, int?)> activitiesOf(
    String chatId,
    List<(Activity, int?)> found,
  ) {
    final m = _raw()[chatId];
    final removed = _list(m, 'xa').toSet();
    final added = addedActivities(chatId);
    return [
      for (final f in found)
        if (!removed.contains(f.$1.id) && !added.any((a) => a.$1 == f.$1)) f,
      for (final a in added)
        if (!removed.contains(a.$1.id)) a,
    ];
  }

  // --------------------------------------------------------------- readings

  /// What identifies a reading in an entry: "bloodPressure:148/92".
  static String readingId(Reading r) =>
      '${r.kind.name}:${_num(r.value)}${r.lower == null ? '' : '/${_num(r.lower!)}'}';

  static String _num(double v) =>
      v == v.roundToDouble() ? '${v.round()}' : '$v';

  static Map<String, Object?> _map(Map<String, Object?>? m, String field) => {
    for (final e in ((m?[field] as Map?) ?? const {}).entries)
      '${e.key}': e.value,
  };

  /// [found] (from the words of [chatId]) after its corrections: readings
  /// taken off are out, added ones in, and the context the user gave (the
  /// arm, the time, sitting or standing) set.
  static List<Reading> readingsOf(String chatId, List<Reading> found) {
    final m = _raw()[chatId];
    if (m == null) return found;
    final removed = _list(m, 'xr').toSet();
    final context = _map(m, 'rc');
    Reading withContext(Reading r) {
      final c = ReadingCorrection.fromJson(context[readingId(r)]);
      if (c == null) return r;
      return Reading(
        r.kind,
        r.value,
        lower: r.lower,
        afterMeal: r.afterMeal,
        at: r.at,
        entryId: r.entryId,
        time: c.time ?? r.time,
        fasting: r.fasting,
        position: c.position ?? r.position,
        arm: c.arm ?? r.arm,
      );
    }

    return [
      for (final r in found)
        if (!removed.contains(readingId(r))) withContext(r),
      for (final raw in (m['ar'] as List?) ?? const [])
        if (ReadingCorrection.fromJson(raw) case final c?)
          if (!removed.contains(readingId(c.toReading())) &&
              !found.any((f) => readingId(f) == readingId(c.toReading())))
            withContext(c.toReading()),
    ];
  }

  static Future<void> addReading(String chatId, ReadingCorrection r) =>
      _update(chatId, (m) {
        final id = readingId(r.toReading());
        m['xr'] = [
          for (final x in _list(m, 'xr'))
            if (x != id) x,
        ];
        m['ar'] = [
          for (final raw in (m['ar'] as List?) ?? const [])
            if (ReadingCorrection.fromJson(raw) case final c?
                when readingId(c.toReading()) != id)
              c.toJson(),
          r.toJson(),
        ];
      });

  static Future<void> removeReading(String chatId, Reading r) =>
      _update(chatId, (m) {
        final id = readingId(r);
        final added = [
          for (final raw in (m['ar'] as List?) ?? const [])
            if (ReadingCorrection.fromJson(raw) case final c?) c,
        ];
        if (added.any((c) => readingId(c.toReading()) == id)) {
          m['ar'] = [
            for (final c in added)
              if (readingId(c.toReading()) != id) c.toJson(),
          ];
        } else {
          m['xr'] = {..._list(m, 'xr'), id}.toList();
        }
      });

  /// The arm, time or position of a reading in [chatId].
  static Future<void> setReadingContext(
    String chatId,
    Reading r, {
    ReadingTime? time,
    ReadingPosition? position,
    String? arm,
  }) => _update(chatId, (m) {
    final context = _map(m, 'rc');
    final id = readingId(r);
    final before = ReadingCorrection.fromJson(context[id]);
    context[id] = ReadingCorrection(
      r.kind,
      r.value,
      lower: r.lower,
      time: time ?? before?.time,
      position: position ?? before?.position,
      arm: arm ?? before?.arm,
    ).toJson();
    m['rc'] = context;
  });

  // ---------------------------------------------------- what the user set

  /// "How bad?" was skipped on [chatId]: not asked again there.
  static bool severitySkipped(String chatId) => _raw()[chatId]?['sk'] == true;

  static Future<void> skipSeverity(String chatId) =>
      _update(chatId, (m) => m['sk'] = true);

  /// Complaints (keys) the user set something of by hand: what the models
  /// find later never replaces them.
  static Set<String> pinned(String chatId) =>
      _list(_raw()[chatId], 'pin').toSet();

  static Future<void> pin(String chatId, String complaintKey) =>
      _addTo(chatId, 'pin', complaintKey);

  // ------------------------------------------------ what the reply asked

  /// The entries with a remark about suicide or self-harm that the first
  /// reply of [chatId] asked about ("how are you doing now?"), and whether
  /// it still does: a correction can give it another reply.
  static ({List<String> about, bool inReply}) crisisCheckOf(String chatId) {
    final m = _raw()[chatId];
    return (about: _list(m, 'cc'), inReply: m?['cc?'] == true);
  }

  static Future<void> setCrisisCheck(
    String chatId,
    List<String> about, {
    required bool inReply,
  }) => _update(chatId, (m) {
    m['cc'] = about;
    m['cc?'] = inReply && about.isNotEmpty ? true : null;
  });

  // ------------------------------------------------ a change under way

  /// A change of an entry's date or words that has not finished, with how
  /// it was before (EntryRecord): entry id → the change. Here, with the
  /// entry, so it is encrypted and gone with it.
  static Map<String, Map<String, Object?>> pending() => {
    for (final e in _raw().entries)
      if (e.value['todo'] case final Map m) e.key: m.cast<String, Object?>(),
  };

  /// The corrections [stored] in a backup, without a change under way: how
  /// that entry was before belongs to the phone it was made on.
  static Object? withoutPending(Object? stored) {
    Object? all;
    try {
      all = stored is String ? jsonDecode(stored) : null;
    } on FormatException {
      return stored;
    }
    if (all is! Map) return stored;
    return jsonEncode({
      for (final e in all.entries)
        if (e.value is! Map)
          '${e.key}': e.value
        else if ({...(e.value as Map)}..remove('todo') case final m
            when m.isNotEmpty)
          '${e.key}': m,
    });
  }

  static Future<void> setPending(String chatId, Map<String, Object?>? change) =>
      _update(chatId, (m) => m['todo'] = change);
}
