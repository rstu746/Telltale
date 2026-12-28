import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Settings → About → Licences and credits: where the body map's anatomy
/// comes from (CC BY 4.0 asks for it, and for saying it was changed), the
/// font, and the open-source licences.
class CreditsPage extends StatelessWidget {
  const CreditsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget block(String title, String body) => Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: theme.textTheme.titleMedium),
          const SizedBox(height: AppSpacing.xs),
          SelectableText(body, style: theme.textTheme.bodyMedium),
        ],
      ),
    );
    return Scaffold(
      appBar: AppBar(title: Text('settings.credits'.tr())),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          block(
            'settings.credits_anatomy_title'.tr(),
            'settings.credits_anatomy'.tr(),
          ),
          block(
            'settings.credits_font_title'.tr(),
            'settings.credits_font'.tr(),
          ),
          OutlinedButton(
            key: const Key('credits_software'),
            onPressed: () => showLicensePage(context: context),
            child: Text('settings.credits_software'.tr()),
          ),
        ],
      ),
    );
  }
}
