import 'package:easy_localization/easy_localization.dart';
import 'package:intl/intl.dart' as intl;

/// Translation function, injectable so services stay testable without a
/// running [EasyLocalization] widget.
typedef Translate = String Function(String key, {Map<String, String>? args});

String defaultTranslate(String key, {Map<String, String>? args}) =>
    key.tr(namedArgs: args);

/// A count through [t] from a key with "one" and "other" forms (as
/// `'key'.plural(n)` reads them in a widget): "1 entry", "3 entries";
/// "1 notitie", "3 notities". [count] is given as `{count}` too.
String pluralOf(
  Translate t,
  String key,
  num count, {
  Map<String, String>? args,
}) => t(
  '$key.${count == 1 ? 'one' : 'other'}',
  args: {'count': '$count', ...?args},
);

/// "5 days, 6 entries" ("5 dagen, 6 notities"): a count of days always
/// with the count of entries on them, so no screen shows a bare number.
String daysAndEntries(Translate t, {required int days, required int entries}) =>
    t(
      'levels.days_and_entries',
      args: {
        'days': pluralOf(t, 'levels.count_days', days),
        'entries': pluralOf(t, 'levels.count_entries', entries),
      },
    );

/// The app's language now: "nl" or "en".
String appLanguage() =>
    intl.Intl.getCurrentLocale().toLowerCase().startsWith('nl') ? 'nl' : 'en';
