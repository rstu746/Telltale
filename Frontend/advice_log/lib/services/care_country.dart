import 'dart:ui';

import 'package:advice_log/services/database.dart';

/// Where the user lives, for the units (miles in the UK). The app never
/// gives a phone number: one picked for a country is wrong for someone
/// travelling or living elsewhere, so every text says "your local
/// emergency number" instead.
enum CareCountry {
  uk('GB'),
  ie('IE'),
  nl('NL'),
  be('BE'),

  /// Anywhere else.
  other('');

  const CareCountry(this.code);

  /// The ISO 3166 code ('' for [other]).
  final String code;

  static const String settingKey = 'careCountry';

  /// Set in tests to pin the country; null in the app.
  static CareCountry? debugOverride;

  /// The user's choice, or a guess from the phone's region and language.
  static CareCountry get current {
    final pinned = debugOverride;
    if (pinned != null) return pinned;
    try {
      final saved = Database.getSetting<String>(settingKey);
      final chosen = values.where((c) => c.name == saved).firstOrNull;
      if (chosen != null) return chosen;
    } catch (_) {
      // No database (tests of the replies alone).
    }
    final locale = PlatformDispatcher.instance.locale;
    return guess(locale.countryCode, locale.languageCode);
  }

  /// Whether the user picked the country (not a guess).
  static bool get chosen {
    try {
      return Database.getSetting<String>(settingKey) != null;
    } catch (_) {
      return false;
    }
  }

  static Future<void> choose(CareCountry country) =>
      Database.setSetting(settingKey, country.name);

  /// The country of a phone set to [countryCode], or to Dutch without a
  /// region we know.
  static CareCountry guess(String? countryCode, String? languageCode) {
    final region = (countryCode ?? '').toUpperCase();
    for (final c in values) {
      if (c != other && c.code == region) return c;
    }
    // "nl" without a region: most likely the Netherlands.
    if (region.isEmpty && languageCode == 'nl') return nl;
    return other;
  }

  /// Distances in miles (the UK); km everywhere else we support.
  bool get usesMiles => this == uk;
}
