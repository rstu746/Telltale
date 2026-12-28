/// Rules for a new backup password. A backup may sit in iCloud Drive or
/// Google Drive for years, so the password is all that protects it.
class BackupPassword {
  static const minLength = 10;

  /// Parts that make a password easy to guess, wherever they appear.
  static const _common = [
    'password',
    'passwort',
    'wachtwoord',
    'telltale',
    'healthlog',
    'qwerty',
    'azerty',
    'asdfgh',
    'letmein',
    'welcome',
    'welkom',
    'iloveyou',
    'admin',
    '123456',
    '654321',
  ];

  /// Null when [value] is fine, otherwise a translation key that says why
  /// not ('backup.password_short' or 'backup.password_weak').
  static String? problem(String value) {
    if (value.runes.length < minLength) return 'backup.password_short';
    final lower = value.toLowerCase();
    if (_common.any(lower.contains)) return 'backup.password_weak';
    final codes = lower.runes.toList();
    // One character or a short pattern over and over: "aaaaaaaaaa",
    // "1212121212", "abcabcabca".
    for (var period = 1; period <= 3; period++) {
      var repeats = true;
      for (var i = period; i < codes.length; i++) {
        if (codes[i] != codes[i - period]) {
          repeats = false;
          break;
        }
      }
      if (repeats) return 'backup.password_weak';
    }
    // A run up or down: "1234567890", "abcdefghij", "9876543210".
    bool run(int step) {
      for (var i = 1; i < codes.length; i++) {
        final d = codes[i] - codes[i - 1];
        // 9 → 0 continues "1234567890".
        final wraps = step == 1 && codes[i - 1] == 0x39 && codes[i] == 0x30;
        if (d != step && !wraps) return false;
      }
      return true;
    }

    if (run(1) || run(-1)) return 'backup.password_weak';
    return null;
  }
}
