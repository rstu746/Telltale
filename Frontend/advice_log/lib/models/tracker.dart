import 'package:flutter/material.dart';

/// What a tracker counts, once per day.
enum TrackerKind {
  /// How many ("painkiller tablets", "coffees").
  count,

  /// Yes or no ("migraine day", "period day").
  yesNo,

  /// 0 to 10 ("mood", "fatigue").
  score,

  /// A number with a unit ("weight in kg").
  number;

  static TrackerKind fromId(String? id) =>
      values.where((k) => k.name == id).firstOrNull ?? TrackerKind.count;
}

/// Where a challenge part gets its value from when the user does not note it
/// by hand.
enum TrackerAuto {
  /// Done on a day with a journal entry.
  entry,

  /// The minutes of exercise that day: from the health app, logged on the
  /// Exercise tab or written in an entry.
  exercise;

  static TrackerAuto? fromId(Object? id) =>
      values.where((a) => a.name == id).firstOrNull;
}

/// A tracker the user made: something to note once a day with one tap,
/// in their own words. Nothing is looked up or interpreted.
class Tracker {
  const Tracker({
    required this.id,
    required this.name,
    required this.kind,
    required this.added,
    this.icon = 'star',
    this.unit = '',
    this.endDay,
    this.target,
    this.words = const [],
    this.group,
    this.auto,
  });

  final String id;
  final String name;
  final TrackerKind kind;

  /// One of [TrackerIcons.all].
  final String icon;

  /// For [TrackerKind.number]: "kg", "L/min".
  final String unit;
  final DateTime added;

  /// A challenge's last day ("2027-01-18"); null for an ordinary tracker.
  /// A challenge runs from the day it was [added] to this day.
  final String? endDay;

  /// A challenge's daily goal for a count or a number ("8" glasses,
  /// "10000" steps). A yes/no challenge is met by a yes.
  final double? target;

  /// Words that point at a challenge in an entry ("sugar", "steps"), so
  /// the app can offer to note it. Lower case.
  final List<String> words;

  /// The named challenge a challenge tracker is part of ("75 Hard"), so
  /// Home shows its parts together; null for one on its own.
  final String? group;

  /// Filled in by the app ([ChallengeAutofill]); null for one the user
  /// notes. What the user sets by hand always stays.
  final TrackerAuto? auto;

  bool get isChallenge => endDay != null;

  IconData get iconData => TrackerIcons.of(icon);

  Tracker copyWith({
    String? name,
    TrackerKind? kind,
    String? icon,
    String? unit,
    String? endDay,
    double? target,
    List<String>? words,
    String? group,
  }) => Tracker(
    id: id,
    name: name ?? this.name,
    kind: kind ?? this.kind,
    icon: icon ?? this.icon,
    unit: unit ?? this.unit,
    added: added,
    endDay: endDay ?? this.endDay,
    target: target ?? this.target,
    words: words ?? this.words,
    group: group ?? this.group,
    auto: auto,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'kind': kind.name,
    'icon': icon,
    if (unit.isNotEmpty) 'unit': unit,
    'added': added.toIso8601String(),
    'end': ?endDay,
    'target': ?target,
    if (words.isNotEmpty) 'words': words,
    'group': ?group,
    'auto': ?auto?.name,
  };

  static Tracker? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'], name = json['name'];
    final added = DateTime.tryParse('${json['added']}');
    if (id is! String || name is! String || added == null) return null;
    return Tracker(
      id: id,
      name: name,
      kind: TrackerKind.fromId(json['kind'] as String?),
      icon: json['icon'] as String? ?? 'star',
      unit: json['unit'] as String? ?? '',
      added: added,
      endDay: switch (json['end']) {
        final String e when DateTime.tryParse(e) != null => e,
        _ => null,
      },
      target: switch (json['target']) {
        final num t when t > 0 => t.toDouble(),
        _ => null,
      },
      words: [
        for (final w in json['words'] as List? ?? const [])
          if (w is String && w.isNotEmpty) w,
      ],
      group: switch (json['group']) {
        final String g when g.isNotEmpty && g.length <= 40 => g,
        _ => null,
      },
      auto: TrackerAuto.fromId(json['auto']),
    );
  }
}

/// What was noted for a tracker on one day: a count, 1 for yes, a score
/// or a number. A day without a value was not noted (for yes/no: no).
class TrackerValue {
  const TrackerValue({
    required this.trackerId,
    required this.day,
    required this.value,
  });

  final String trackerId;

  /// "2026-12-05" ([CheckIn.dayKey]).
  final String day;
  final double value;

  DateTime get date => DateTime.parse(day);

  Map<String, dynamic> toJson() => {'t': trackerId, 'd': day, 'v': value};

  static TrackerValue? fromJson(Object? json) {
    if (json is! Map) return null;
    final t = json['t'], d = json['d'], v = json['v'];
    if (t is! String || d is! String || v is! num) return null;
    if (DateTime.tryParse(d) == null) return null;
    return TrackerValue(trackerId: t, day: d, value: v.toDouble());
  }
}

/// A ready-made tracker to pick: its name key under `trackers.`, kind and
/// icon.
class TrackerPreset {
  const TrackerPreset(this.id, this.kind, this.icon);

  final String id;
  final TrackerKind kind;
  final String icon;

  /// `trackers.preset_<id>`.
  String get nameKey => 'trackers.preset_$id';

  static const List<TrackerPreset> all = [
    TrackerPreset('migraine', TrackerKind.yesNo, 'bolt'),
    TrackerPreset('painkillers', TrackerKind.count, 'pill'),
    TrackerPreset('period', TrackerKind.yesNo, 'drop'),
    TrackerPreset('mood', TrackerKind.score, 'mood'),
    TrackerPreset('fatigue', TrackerKind.score, 'battery'),
    TrackerPreset('coffee', TrackerKind.count, 'coffee'),
  ];
}

/// The icons a tracker can have, by a stable name (stored, so they survive
/// an app update that changes the icon font).
class TrackerIcons {
  TrackerIcons._();

  static const Map<String, IconData> all = {
    'star': Icons.star_outline,
    'bolt': Icons.bolt,
    'pill': Icons.medication_outlined,
    'drop': Icons.water_drop_outlined,
    'mood': Icons.sentiment_satisfied_outlined,
    'battery': Icons.battery_3_bar,
    'coffee': Icons.coffee_outlined,
    'bed': Icons.bed_outlined,
    'walk': Icons.directions_walk,
    'food': Icons.restaurant_outlined,
    'glass': Icons.local_drink_outlined,
    'scale': Icons.monitor_weight_outlined,
    'heart': Icons.favorite_outline,
    'spa': Icons.spa_outlined,
    'sun': Icons.wb_sunny_outlined,
    'smoke': Icons.smoking_rooms_outlined,
  };

  static IconData of(String name) => all[name] ?? Icons.star_outline;
}
