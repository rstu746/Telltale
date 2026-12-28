import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/on_device_model_picker.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Opens the page with the optional AI downloads.
Future<void> openAiPage(BuildContext context) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => const AiPage()));

/// The AI on this phone: what it does, and every download for it.
class AiPage extends StatelessWidget {
  const AiPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Depend on the locale so the models' words follow a language change.
    context.locale;
    return Scaffold(
      appBar: AppBar(
        // Whole also at large text.
        title: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text('shell.ai_title'.tr()),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.xl,
        ),
        children: [
          Text(
            'shell.writing_help_body'.tr(),
            style: TextStyle(height: 1.4, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacing.md),
          const Card(
            clipBehavior: Clip.antiAlias,
            child: OnDeviceModelPicker(),
          ),
        ],
      ),
    );
  }
}
