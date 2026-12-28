import 'package:intl/intl.dart';

/// Numbers and dates the way the user's language writes them: "2,7" and
/// "2.690" in Dutch, "2.7" and "2,690" in English; "14 Nov" / "14 nov".
///
/// Without a [locale] it follows the app's language ([Intl.defaultLocale],
/// set by the app when the language changes), so services can use it
/// without a BuildContext.
class LocalFormat {
  static String _locale(String? locale) {
    final l = locale ?? Intl.defaultLocale ?? Intl.systemLocale;
    // "nl_NL", "nl-NL" and "nl" all write numbers the Dutch way.
    return Intl.verifiedLocale(
          l.replaceAll('-', '_'),
          NumberFormat.localeExists,
          onFailure: (_) => 'en',
        ) ??
        'en';
  }

  /// A number with [digits] decimals: "2.7" / "2,7", "5.0" / "5,0".
  static String decimal(num value, {int digits = 1, String? locale}) {
    final f = NumberFormat.decimalPattern(_locale(locale))
      ..minimumFractionDigits = digits
      ..maximumFractionDigits = digits;
    return f.format(value);
  }

  /// A rounded whole number with thousands separators: "2,690" / "2.690".
  static String whole(num value, {String? locale}) =>
      NumberFormat.decimalPattern(_locale(locale)).format(value.round());

  /// A short date: "14 Nov" / "14 nov" (no full stop after the month).
  static String shortDate(DateTime date, {String? locale}) =>
      DateFormat('d MMM', _dateLocale(locale)).format(date).replaceAll('.', '');

  /// A date with the month written out: "14 November" / "14 november".
  static String longDate(DateTime date, {String? locale}) =>
      DateFormat('d MMMM', _dateLocale(locale)).format(date);

  static String _dateLocale(String? locale) {
    final l = (locale ?? Intl.defaultLocale ?? Intl.systemLocale).replaceAll(
      '-',
      '_',
    );
    return DateFormat.localeExists(l)
        ? l
        : DateFormat.localeExists(l.split('_').first)
        ? l.split('_').first
        : 'en';
  }
}
