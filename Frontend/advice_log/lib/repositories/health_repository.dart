import 'package:advice_log/services/days.dart';
import 'dart:convert';

import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/health/health_aggregator.dart';
import 'package:advice_log/services/health/health_context.dart';
import 'package:advice_log/services/health/health_sample.dart';
import 'package:advice_log/services/health/health_source.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';

enum HealthConnectResult { connected, unavailable, denied }

/// Imports daily summaries from Apple Health / Health Connect into the
/// encrypted on-device database. Read-only; nothing is uploaded.
class HealthRepository {
  HealthRepository(this._source, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final HealthSource _source;
  final DateTime Function() _clock;

  static const _connectedKey = 'healthConnected';
  static const _lastSyncKey = 'healthLastSync';
  static const _reportKey = 'healthSyncReport';
  static const _promptDismissedKey = 'healthPromptDismissed';
  static const _accessKey = 'healthAccessVersion';

  /// Raised when the app reads a new kind of data (2: all-day heart rate
  /// and step stretches), so access is asked for once more. The iPhone
  /// only shows the kinds not answered yet.
  static const int accessVersion = 2;

  /// Days imported when connecting (Health Connect only allows 30 days of
  /// history by default).
  static const int initialDays = 30;

  /// The last week is read again on every sync: watches (Garmin, Fitbit,
  /// Oura) often reach Apple Health / Health Connect days late.
  static const int overlapDays = 7;

  /// "Apple Health", or "Apple Gezondheid" in Dutch, as the iPhone calls
  /// it there.
  String get platformName => localName(_source.platformName);

  @visibleForTesting
  static String localName(String name, {String? languageCode}) =>
      name == 'Apple Health' &&
          (languageCode ?? Intl.defaultLocale ?? '').startsWith('nl')
      ? 'Apple Gezondheid'
      : name;

  /// Bumped after every import, so pages that show device data (Exercise)
  /// redraw even when another page started the sync.
  final ValueNotifier<int> updates = ValueNotifier(0);

  bool get isConnected => Database.getSetting<bool>(_connectedKey) ?? false;

  DateTime? get lastSync {
    final raw = Database.getSetting<String>(_lastSyncKey);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  /// The "connect your watch" card on Today was closed.
  bool get promptDismissed =>
      Database.getSetting<bool>(_promptDismissedKey) ?? false;

  Future<void> dismissPrompt() =>
      Database.setSetting(_promptDismissedKey, true);

  Future<bool>? _available;

  /// Whether Apple Health / Health Connect can be used on this device.
  Future<bool> isAvailable() => _available ??= _source.isAvailable();

  Future<void> installPlatformApp() => _source.install();

  Future<HealthConnectResult> connect() async {
    // Checked again: Health Connect may have been installed meanwhile.
    _available = null;
    if (!await isAvailable()) return HealthConnectResult.unavailable;
    if (!await _source.requestAccess()) return HealthConnectResult.denied;
    await Database.setSetting(_accessKey, accessVersion);
    await Database.setSetting(_connectedKey, true);
    await sync(force: true);
    return HealthConnectResult.connected;
  }

  Future<int>? _running;

  /// What the last sync found, for Settings: when, the newest day per kind
  /// of data, and what could not be read.
  HealthSyncReport? get report =>
      HealthSyncReport.fromJson(Database.getSetting<String>(_reportKey));

  /// Imports new data. Returns the number of days updated.
  Future<int> sync({bool force = false}) =>
      _running ??= _sync(force: force).whenComplete(() => _running = null);

  Future<int> _sync({bool force = false}) async {
    if (!isConnected) return 0;
    final now = _clock();
    final previous = lastSync;
    // At most every 30 minutes, also when the last attempt found nothing.
    final attempted = report?.at ?? previous;
    if (!force &&
        attempted != null &&
        !attempted.isAfter(now) &&
        now.difference(attempted) < const Duration(minutes: 30)) {
      return 0;
    }
    // Connected before the app read heart rate: ask for it once, and read
    // the whole month again so the new data fills in the old days too.
    var since = previous;
    if ((Database.getSetting<int>(_accessKey) ?? 1) < accessVersion) {
      await _source.requestAccess();
      await Database.setSetting(_accessKey, accessVersion);
      since = null;
    }
    final from = _windowStart(now, since);
    // One day more is read than kept: a night's sleep that began before
    // midnight would otherwise be cut short on the first day.
    final readFrom = since == null ? from : Days.add(from, -1);
    final firstKept = CheckIn.dayKey(from);
    try {
      final samples = await _source.read(readFrom, now);
      final failures = _source.failures;
      final days = HealthAggregator.aggregate(
        samples,
      ).where((d) => d.day.compareTo(firstKept) >= 0).toList();
      await Database.saveDailyMetrics(days);
      await _saveReport(
        HealthSyncReport(
          at: now,
          from: from,
          samples: samples.length,
          newest: HealthSyncReport.newestOf(samples),
          failures: failures,
        ),
      );
      if (days.isNotEmpty) updates.value++;
      // Nothing came back (an error, or the health app answering with
      // nothing, which iOS does instead of an error): the same days are read
      // again next time instead of moving on as if they were empty.
      if (samples.isEmpty) return 0;
      await Database.setSetting(_lastSyncKey, now.toIso8601String());
      return days.length;
    } catch (e) {
      debugPrint('Health sync failed: $e');
      await _saveReport(
        HealthSyncReport(at: now, from: from, failures: ['$e']),
      );
      return 0;
    }
  }

  /// First day to read: a week before the last sync, or the newest day that
  /// has data if that is earlier (so a gap is always filled in), but never
  /// more than [initialDays] back.
  DateTime _windowStart(DateTime now, DateTime? previous) {
    final earliest = Days.add(Days.start(now), -(initialDays - 1));
    if (previous == null) return earliest;
    var from = Days.add(Days.start(previous), -overlapDays);
    final newest = DateTime.tryParse(days().lastOrNull?.day ?? '');
    if (newest != null && newest.isBefore(from)) from = newest;
    return from.isBefore(earliest) ? earliest : from;
  }

  Future<void> _saveReport(HealthSyncReport r) =>
      Database.setSetting(_reportKey, jsonEncode(r.toJson()));

  /// Asks for access again (iOS only shows the sheet for data types not
  /// answered yet) and reads the last [initialDays] days again.
  Future<int> rereadAll() async {
    await resetSync();
    await _source.requestAccess();
    return sync(force: true);
  }

  /// Imports the full history again on the next sync (after the local
  /// copy was cleared).
  Future<void> resetSync() async {
    await Database.setSetting(_lastSyncKey, null);
    await Database.setSetting(_reportKey, null);
  }

  /// Stops importing and deletes everything imported. (Permissions are
  /// managed by iOS Settings / Health Connect.)
  Future<void> disconnect() async {
    await Database.setSetting(_connectedKey, false);
    await Database.setSetting(_lastSyncKey, null);
    await Database.setSetting(_reportKey, null);
    await Database.clearDailyMetrics();
  }

  List<DailyMetrics> days({DateTime? from, DateTime? to}) =>
      Database.getDailyMetrics(from: from, to: to);

  /// The last [count] days up to today.
  List<DailyMetrics> recent({int count = 30}) {
    final now = _clock();
    return days(
      from: now.subtract(Duration(days: count - 1)),
      to: now,
    );
  }

  /// Everything the screens need, or null when the platform has no health
  /// store (desktop, web, Android without Health Connect).
  Future<HealthOverview?> overview({int count = 30}) async {
    if (!isConnected && !await isAvailable()) return null;
    final now = _clock();
    final recentDays = isConnected ? recent(count: count) : <DailyMetrics>[];
    DailyMetrics? on(DateTime day) {
      final key = CheckIn.dayKey(day);
      return recentDays.where((d) => d.day == key).firstOrNull;
    }

    return HealthOverview(
      connected: isConnected,
      promptDismissed: promptDismissed,
      platformName: platformName,
      lastSync: lastSync,
      days: recentDays,
      today: on(now),
      yesterday: on(Days.add(now, -1)),
      baseline: HealthBaseline.from(
        recentDays.where((d) => d.day != CheckIn.dayKey(now)),
      ),
    );
  }

  /// A few lines about recent device data for the on-device assistant, or
  /// null when nothing is imported.
  String? promptContext() {
    if (!isConnected) return null;
    return HealthContext.describe(
      days: recent(),
      now: _clock(),
      platformName: platformName,
    );
  }
}

/// Snapshot of imported device data for the screens.
class HealthOverview {
  final bool connected;
  final bool promptDismissed;
  final String platformName;
  final DateTime? lastSync;

  /// Imported days, oldest first.
  final List<DailyMetrics> days;
  final DailyMetrics? today;
  final DailyMetrics? yesterday;

  /// Averages over the imported days before today.
  final HealthBaseline baseline;

  const HealthOverview({
    required this.connected,
    required this.promptDismissed,
    required this.platformName,
    required this.lastSync,
    required this.days,
    required this.today,
    required this.yesterday,
    required this.baseline,
  });

  bool get hasData => days.any((d) => !d.isEmpty);
}

/// What one sync found.
class HealthSyncReport {
  const HealthSyncReport({
    required this.at,
    required this.from,
    this.samples = 0,
    this.newest = const {},
    this.failures = const [],
  });

  final DateTime at;

  /// The first day asked for.
  final DateTime from;
  final int samples;

  /// The newest day ("2026-12-04") with data, per kind: steps, workouts,
  /// sleep, heart.
  final Map<String, String> newest;

  /// What could not be read, and why.
  final List<String> failures;

  /// The kinds this sync found nothing of while it did find others:
  /// usually not allowed in the health app, or nothing writes them.
  List<String> get missing => [
    for (final k in const ['workouts', 'sleep', 'heart'])
      if (!newest.containsKey(k)) k,
  ];

  static Map<String, String> newestOf(Iterable<HealthSample> samples) {
    String? kind(HealthMetric m) => switch (m) {
      HealthMetric.steps => 'steps',
      HealthMetric.workout => 'workouts',
      HealthMetric.sleepAsleep || HealthMetric.sleepInBed => 'sleep',
      HealthMetric.restingHeartRate || HealthMetric.heartRate => 'heart',
      _ => null,
    };
    final newest = <String, String>{};
    for (final s in samples) {
      final k = kind(s.metric);
      if (k == null) continue;
      final day = CheckIn.dayKey(s.from);
      if ((newest[k] ?? '').compareTo(day) < 0) newest[k] = day;
    }
    return newest;
  }

  Map<String, dynamic> toJson() => {
    'at': at.toIso8601String(),
    'from': from.toIso8601String(),
    'samples': samples,
    'newest': newest,
    'failures': failures,
  };

  static HealthSyncReport? fromJson(String? raw) {
    if (raw == null) return null;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      return HealthSyncReport(
        at: DateTime.parse(j['at'] as String),
        from: DateTime.parse(j['from'] as String),
        samples: (j['samples'] as num?)?.toInt() ?? 0,
        newest: {
          for (final e in ((j['newest'] as Map?) ?? const {}).entries)
            '${e.key}': '${e.value}',
        },
        failures: [for (final f in (j['failures'] as List?) ?? const []) '$f'],
      );
    } catch (_) {
      return null;
    }
  }
}
