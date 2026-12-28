import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/foundation.dart';

/// Whether the phone is charging, for work that can wait for it (the AI
/// reading across the journal). Never throws: without an answer the phone
/// counts as not charging.
abstract final class DevicePower {
  static Battery? _battery;

  static Battery get _plugin => _battery ??= Battery();

  static bool _charging(BatteryState s) =>
      s == BatteryState.charging ||
      s == BatteryState.full ||
      s == BatteryState.connectedNotCharging;

  /// Plugged in now (charging, or full on the charger).
  static Future<bool> isCharging() async {
    try {
      return _charging(
        await _plugin.batteryState.timeout(const Duration(seconds: 2)),
      );
    } catch (e) {
      debugPrint('Battery state unknown: $e');
      return false;
    }
  }

  /// Calls [then] each time the phone is plugged in. Null when the phone
  /// can't tell.
  static StreamSubscription<BatteryState>? onPluggedIn(void Function() then) {
    try {
      var was = false;
      return _plugin.onBatteryStateChanged.listen((s) {
        final now = _charging(s);
        if (now && !was) then();
        was = now;
      }, onError: (Object e) => debugPrint('Battery state unknown: $e'));
    } catch (e) {
      debugPrint('Battery state unknown: $e');
      return null;
    }
  }
}
