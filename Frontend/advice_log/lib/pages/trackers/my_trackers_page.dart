import 'package:advice_log/pages/trackers/today_trackers_card.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Me → Your own trackers: today's taps and a way to add one.
class MyTrackersPage extends StatelessWidget {
  const MyTrackersPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('trackers.insights_title'.tr())),
    body: ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: const [TodayTrackersCard()],
    ),
  );
}
