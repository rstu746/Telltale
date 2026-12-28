import 'package:advice_log/services/days.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/widgets.dart';

class Formatters {
  /// "Today, 14:03", "Yesterday, 09:12" or "Mon 3 Nov".
  static String relativeDate(BuildContext context, DateTime date) {
    final locale = context.locale.toString();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(date.year, date.month, date.day);
    final time = DateFormat.Hm(locale).format(date);

    if (day == today) return '${'common.today'.tr()}, $time';
    if (day == Days.add(today, -1)) {
      return '${'common.yesterday'.tr()}, $time';
    }
    if (date.year == now.year) {
      return DateFormat('EEE d MMM', locale).format(date);
    }
    return DateFormat('d MMM yyyy', locale).format(date);
  }

  static String shortDate(BuildContext context, DateTime date) =>
      DateFormat('d MMM', context.locale.toString()).format(date);

  static String longDate(BuildContext context, DateTime date) =>
      DateFormat('d MMM yyyy', context.locale.toString()).format(date);

  static String time(BuildContext context, DateTime date) =>
      DateFormat.Hm(context.locale.toString()).format(date);
}
