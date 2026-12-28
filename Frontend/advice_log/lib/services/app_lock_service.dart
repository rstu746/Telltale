import 'package:advice_log/services/database.dart';
import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';

/// Face ID, Touch ID, fingerprint or the device passcode.
abstract class Authenticator {
  /// Whether the device has any screen lock that can be used.
  Future<bool> isAvailable();

  Future<bool> authenticate(String reason);
}

class DeviceAuthenticator implements Authenticator {
  final LocalAuthentication _auth = LocalAuthentication();

  @override
  Future<bool> isAvailable() async {
    try {
      return await _auth.isDeviceSupported();
    } catch (e) {
      debugPrint('Device authentication unavailable: $e');
      return false;
    }
  }

  @override
  Future<bool> authenticate(String reason) async {
    try {
      // Biometrics where available, with the passcode as fallback.
      return await _auth.authenticate(
        localizedReason: reason,
        persistAcrossBackgrounding: true,
      );
    } catch (e) {
      debugPrint('Authentication failed: $e');
      return false;
    }
  }
}

enum AppLockResult { enabled, unavailable, failed }

/// Optional lock: the journal asks for Face ID / the passcode when the app
/// opens and when it comes back after a short time in the background.
class AppLockService {
  AppLockService(this._auth, {DateTime Function()? clock})
    : _clock = clock ?? DateTime.now;

  final Authenticator _auth;
  final DateTime Function() _clock;

  static const _enabledKey = 'appLockEnabled';

  /// Quick app switches (copying something, answering a message) don't
  /// lock the journal.
  static const grace = Duration(minutes: 1);

  /// Whether the lock screen is showing.
  final ValueNotifier<bool> locked = ValueNotifier(false);

  DateTime? _backgroundedAt;
  bool _authenticating = false;

  bool get enabled => Database.getSetting<bool>(_enabledKey) ?? false;

  Future<bool> isAvailable() => _auth.isAvailable();

  /// Locks on app start when the lock is on.
  void lockOnStart() => locked.value = enabled;

  Future<AppLockResult> enable(String reason) async {
    if (!await _auth.isAvailable()) return AppLockResult.unavailable;
    if (!await _auth.authenticate(reason)) return AppLockResult.failed;
    await Database.setSetting(_enabledKey, true);
    return AppLockResult.enabled;
  }

  Future<void> disable() async {
    await Database.setSetting(_enabledKey, false);
    locked.value = false;
  }

  /// Turning the lock off from Settings: only after Face ID / the passcode,
  /// so someone handed the open phone can't switch it off unnoticed.
  Future<bool> turnOff(String reason) async {
    if (!await confirmOwner(reason)) return false;
    await disable();
    return true;
  }

  /// Asks for Face ID / the passcode before something only the owner should
  /// do (turning the lock off, deleting everything). Always true when the
  /// lock is off; a failed or cancelled check changes nothing.
  Future<bool> confirmOwner(String reason) async {
    if (!enabled) return true;
    if (_authenticating) return false;
    _authenticating = true;
    try {
      return await _auth.authenticate(reason);
    } finally {
      _authenticating = false;
    }
  }

  void onBackground() {
    // The system authentication sheet itself sends the app to the
    // background; that must not count.
    if (_authenticating) return;
    _backgroundedAt ??= _clock();
  }

  void onForeground() {
    final since = _backgroundedAt;
    _backgroundedAt = null;
    if (enabled && since != null && _clock().difference(since) >= grace) {
      locked.value = true;
    }
  }

  Future<bool> unlock(String reason) async {
    if (_authenticating) return false;
    _authenticating = true;
    try {
      final ok = await _auth.authenticate(reason);
      if (ok) locked.value = false;
      return ok;
    } finally {
      _authenticating = false;
    }
  }
}
