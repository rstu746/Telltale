import 'dart:async';
import 'dart:convert';

import 'package:advice_log/services/database.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

/// What took the time.
enum TimingKind {
  /// Saving an entry (sendMessage), up to the receipt.
  save,

  /// The models reading an entry again in the background.
  refine,

  /// The model reading the things in an entry.
  things,

  /// The model picking the second detail question.
  detailPick,

  /// One complaint's read across the journal.
  readerPass,

  /// Loading the on-device model (at start, or on first use).
  modelLoad,
}

/// One measured duration: what, how long, when, and whether it worked.
/// Never the words it was about.
class Timing {
  const Timing({
    required this.kind,
    required this.ms,
    required this.at,
    required this.ok,
  });

  final TimingKind kind;
  final int ms;
  final DateTime at;
  final bool ok;

  Map<String, Object> toJson() => {
    'k': kind.name,
    'ms': ms,
    'at': at.millisecondsSinceEpoch,
    'ok': ok,
  };

  static Timing? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind = TimingKind.values.asNameMap()[j['k']];
    final ms = j['ms'], at = j['at'];
    if (kind == null || ms is! int || at is! int) return null;
    return Timing(
      kind: kind,
      ms: ms,
      at: DateTime.fromMillisecondsSinceEpoch(at),
      ok: j['ok'] != false,
    );
  }
}

/// How long the slow things took on this phone: the last [max] durations,
/// in memory and kept in the settings, for the hidden Timing page (Settings,
/// About, the version tapped 7 times). Only the kind, the milliseconds, the
/// time and whether it worked: nothing the user wrote.
abstract final class Timings {
  static const String key = 'timings';

  /// Durations kept.
  static const int max = 50;

  static List<Timing>? _ring;

  /// Bumped on every new duration, for the Timing page.
  static final ValueNotifier<int> changed = ValueNotifier(0);

  /// The kept durations, oldest first.
  static List<Timing> all() => List.unmodifiable(_load());

  static List<Timing> _load() {
    if (_ring case final ring?) return ring;
    final ring = <Timing>[];
    try {
      final raw = Database.getSetting<String>(key);
      if (raw != null) {
        final list = jsonDecode(raw);
        if (list is List) {
          for (final j in list) {
            if (Timing.fromJson(j) case final t?) ring.add(t);
          }
        }
      }
    } catch (_) {
      // No database yet (tools, some tests), or an unreadable list: start
      // a new one.
    }
    if (ring.length > max) ring.removeRange(0, ring.length - max);
    return _ring = ring;
  }

  /// Runs [work] and keeps how long it took, also when it fails (then
  /// rethrown).
  static Future<T> measure<T>(
    TimingKind kind,
    Future<T> Function() work,
  ) async {
    final watch = Stopwatch()..start();
    try {
      final result = await work();
      record(kind, watch.elapsed);
      return result;
    } catch (_) {
      record(kind, watch.elapsed, ok: false);
      rethrow;
    }
  }

  /// Keeps one duration.
  static void record(TimingKind kind, Duration took, {bool ok = true}) {
    final ring = _load()
      ..add(
        Timing(kind: kind, ms: took.inMilliseconds, at: clock.now(), ok: ok),
      );
    if (ring.length > max) ring.removeRange(0, ring.length - max);
    changed.value++;
    unawaited(_save(ring));
  }

  static Future<void> _save(List<Timing> ring) async {
    try {
      await Database.setSetting(
        key,
        jsonEncode([for (final t in ring) t.toJson()]),
      );
    } catch (_) {
      // Kept in memory only.
    }
  }

  /// Forgets every duration.
  static Future<void> clear() async {
    _ring = [];
    changed.value++;
    await _save(const []);
  }

  /// Forgets what is in memory, so the next read loads the settings again
  /// (tests, a restore).
  @visibleForTesting
  static void reset() => _ring = null;

  /// The median and 95th percentile of [kind] in ms (nearest rank), and
  /// how many there were; null when there are none.
  static ({int p50, int p95, int n})? stats(TimingKind kind) {
    final ms = [
      for (final t in _load())
        if (t.kind == kind) t.ms,
    ]..sort();
    if (ms.isEmpty) return null;
    int at(double p) {
      final rank = (p * ms.length).ceil();
      return ms[(rank < 1 ? 1 : rank) - 1];
    }

    return (p50: at(0.5), p95: at(0.95), n: ms.length);
  }

  /// Everything as plain text, to copy: a summary per kind, then each
  /// duration, newest first.
  static String asText({String? title}) {
    String iso(DateTime d) => d.toIso8601String().split('.').first;
    final lines = <String>[
      ?title,
      for (final kind in TimingKind.values)
        if (stats(kind) case final s?)
          '${kind.name}: p50 ${s.p50} ms, p95 ${s.p95} ms, n=${s.n}',
      '',
      for (final t in _load().reversed)
        '${iso(t.at)} ${t.kind.name} ${t.ms} ms${t.ok ? '' : ' FAILED'}',
    ];
    return lines.join('\n');
  }
}
