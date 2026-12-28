import 'package:advice_log/services/packs/packs.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Me → Condition packs: which packs are on (onboarding's answers until
/// the user chooses here).
class PacksPage extends StatefulWidget {
  const PacksPage({super.key});

  @override
  State<PacksPage> createState() => _PacksPageState();
}

class _PacksPageState extends State<PacksPage> {
  static String _name(PackId p) => switch (p) {
    PackId.migraine => 'packs.migraine',
    PackId.bloodPressure => 'packs.blood_pressure',
    PackId.period => 'packs.period',
  };

  @override
  Widget build(BuildContext context) {
    final chosen = Packs.chosen();
    return Scaffold(
      appBar: AppBar(title: Text('packs.settings_title'.tr())),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          Text('packs.settings_note'.tr()),
          const SizedBox(height: AppSpacing.sm),
          for (final p in PackId.values)
            SwitchListTile(
              title: Text(_name(p).tr()),
              value: chosen.contains(p),
              onChanged: (on) async {
                await Packs.set(p, on);
                if (mounted) setState(() {});
              },
            ),
        ],
      ),
    );
  }
}
