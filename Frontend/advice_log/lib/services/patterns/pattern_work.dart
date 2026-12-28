import 'dart:async';
import 'dart:collection';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/device_power.dart';
import 'package:advice_log/services/patterns/spotted_patterns.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:advice_log/services/translator.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

/// What woke the background work up.
enum ReadTrigger {
  /// An entry was saved.
  saved,

  /// Something else changed (older entries read, a screen saw new data).
  changed,

  /// The app opened or came back, and has been left alone a moment.
  appOpen,

  /// The phone was plugged in.
  charging,
}

/// The AI work behind the patterns, kept off the path of saving an entry.
///
/// Saving hands the entry over and returns at once: the receipt and Today
/// show what the built-in word list read straight away, and what the model
/// reads later only updates the stored things and links (and tells the
/// widgets through [SpottedLinks.changed]).
///
/// One thing at a time, in the order logged. The model reads an entry only
/// when it has something to add to the word list
/// ([ThingReader.needsModel]). It reads across the entries far less often
/// ([SpottedLinks.due]): at most once a calendar day, only when entries
/// came in or changed since its last read, and then while the phone is
/// charging or once the app has been open a moment ([afterOpen]); the very
/// first read comes right after the 5th entry, so the first links don't
/// wait a day. Never within [quiet] of a save, and a read stops between
/// complaints when an entry is saved meanwhile. A failure is logged and
/// dropped: an entry the model didn't get to is read by the backfill later.
abstract final class PatternWork {
  static final Queue<(Chat, String)> _queue = Queue();
  static Future<void>? _running;
  static Timer? _later;
  static ReadTrigger? _pending;
  static DateTime? _lastSave;

  /// No read across the entries starts this soon after a save: the save's
  /// own background work (refining, the detail pick) has the model first.
  static Duration quiet = defaultQuiet;
  static const Duration defaultQuiet = Duration(seconds: 20);

  /// How long the app is left alone after opening before a due read starts.
  static Duration afterOpen = defaultAfterOpen;
  static const Duration defaultAfterOpen = Duration(seconds: 30);

  /// Whether the phone is charging; replaceable in tests.
  static Future<bool> Function() charging = DevicePower.isCharging;

  /// Takes a saved entry (its words [text]) to read in the background.
  /// Returns at once.
  static void entryLogged(Chat chat, String text) {
    SpottedPatterns.invalidate();
    _lastSave = clock.now();
    _queue.add((chat, text));
    _start(ReadTrigger.saved);
  }

  /// Something new came in: reads across the entries if a read is due
  /// and may run now. Returns at once.
  static void refresh() => _start(ReadTrigger.changed);

  /// The app opened or came back to the front: a due read starts once it
  /// has been left alone for [afterOpen]. Returns at once.
  static void appOpened() {
    _later?.cancel();
    _later = Timer(afterOpen, () => _start(ReadTrigger.appOpen));
  }

  /// The phone was plugged in: a due read starts. Returns at once.
  static void pluggedIn() => _start(ReadTrigger.charging);

  static StreamSubscription<Object>? _power;

  /// Starts reading when the phone is plugged in (once, at app start).
  static void watchPower() {
    _power ??= DevicePower.onPluggedIn(pluggedIn);
  }

  /// Completes when nothing is queued or running (for tests).
  static Future<void> get idle async {
    while (_running != null) {
      await _running;
    }
  }

  /// Drops what is queued and any later read (for tests).
  @visibleForTesting
  static void reset() {
    _queue.clear();
    _later?.cancel();
    _later = null;
    _pending = null;
    _lastSave = null;
    charging = DevicePower.isCharging;
    quiet = defaultQuiet;
    afterOpen = defaultAfterOpen;
  }

  static void _start(ReadTrigger trigger) {
    if (_running != null) {
      // Run again after this one, for the strongest reason given.
      if (_pending == null || trigger.index > _pending!.index) {
        _pending = trigger;
      }
      return;
    }
    _running = _work(trigger).whenComplete(() {
      _running = null;
      final next = _pending;
      _pending = null;
      if (next != null || _queue.isNotEmpty) {
        _start(next ?? ReadTrigger.saved);
      }
    });
  }

  static Future<void> _work(ReadTrigger trigger) async {
    final reader = getIt.isRegistered<ThingReader>()
        ? getIt<ThingReader>()
        : null;
    while (_queue.isNotEmpty) {
      final (chat, text) = _queue.removeFirst();
      if (reader == null || !reader.hasModel || !ThingReader.needsModel(text)) {
        continue;
      }
      try {
        await reader.readEntry(chat, text, languageCode: appLanguage());
        SpottedPatterns.invalidate();
      } catch (e) {
        debugPrint('Reading an entry for patterns failed: $e');
      }
    }
    try {
      await _readIfDue(trigger);
    } catch (e) {
      debugPrint('Reading across entries for patterns failed: $e');
    }
  }

  static Future<void> _readIfDue(ReadTrigger trigger) async {
    final due = SpottedLinks.due();
    if (due == null) return;
    // The first read comes right away; later ones wait for the charger or
    // a quiet moment after the app opened.
    if (due != ReadDue.first &&
        trigger != ReadTrigger.appOpen &&
        trigger != ReadTrigger.charging &&
        !await charging()) {
      return;
    }
    final saved = _lastSave;
    if (saved != null) {
      final wait = quiet - clock.now().difference(saved);
      if (wait > Duration.zero) {
        _later?.cancel();
        _later = Timer(wait, () => _start(trigger));
        return;
      }
    }
    final started = clock.now();
    await SpottedLinks.read(
      stop: () =>
          _queue.isNotEmpty ||
          (_lastSave != null && _lastSave!.isAfter(started)),
    );
  }
}
