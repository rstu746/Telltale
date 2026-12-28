import 'package:advice_log/services/local_format.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/llm/on_device_models.dart';
import 'package:advice_log/services/understanding/understanding_model_service.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Lists the downloadable on-device models with download / cancel / delete
/// actions and live progress. Used in Settings and onboarding.
class OnDeviceModelPicker extends StatelessWidget {
  const OnDeviceModelPicker({super.key});

  OnDeviceModelService get _service => getIt<OnDeviceModelService>();

  Future<void> _download(
    BuildContext context,
    OnDeviceModelOption option,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          'ai.download_title'.tr(namedArgs: {'model': option.displayName}),
        ),
        content: Text(
          'ai.download_body'.tr(namedArgs: {'size': option.sizeLabel}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('ai.download'.tr()),
          ),
        ],
      ),
    );
    if (ok == true) await _service.install(option);
  }

  Future<void> _delete(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('ai.delete_title'.tr()),
        content: Text('ai.delete_body'.tr()),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('common.cancel'.tr()),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: MainColors.errorRed),
            child: Text('common.delete'.tr()),
          ),
        ],
      ),
    );
    if (ok == true) await _service.uninstall();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<OnDeviceState>(
      valueListenable: _service.state,
      builder: (context, state, _) {
        if (state.status == OnDeviceStatus.unsupported) {
          return _Info(icon: Icons.info_outline, text: 'ai.unsupported'.tr());
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const _UnderstandingTile(),
            const Divider(height: 1),
            for (final option in OnDeviceModels.all)
              _ModelTile(
                name: option.displayName,
                details: '${option.sizeLabel} · ${option.descriptionKey.tr()}',
                installed:
                    state.model?.id == option.id &&
                    state.status == OnDeviceStatus.installed,
                downloading:
                    state.model?.id == option.id &&
                    state.status == OnDeviceStatus.downloading,
                progress: state.progress,
                recommended: option.recommended,
                disabled:
                    state.model?.id != option.id &&
                    state.status == OnDeviceStatus.downloading,
                downloadLabel: state.isReady ? 'ai.switch' : 'ai.download',
                onDownload: () => _download(context, option),
                onCancel: _service.cancelDownload,
                onDelete: () => _delete(context),
              ),
            if (state.status == OnDeviceStatus.error)
              _Info(
                icon: Icons.error_outline,
                color: MainColors.errorRed,
                text: 'ai.download_failed'.tr(),
              ),
          ],
        );
      },
    );
  }
}

class _ModelTile extends StatelessWidget {
  const _ModelTile({
    required this.name,
    required this.details,
    required this.installed,
    required this.downloading,
    required this.progress,
    required this.onDownload,
    required this.onCancel,
    required this.onDelete,
    this.recommended = false,
    this.disabled = false,
    this.downloadLabel = 'ai.download',
  });

  final String name;

  /// "2.6 GB · Best quality and good Dutch."
  final String details;
  final bool installed;
  final bool downloading;
  final int progress;
  final bool recommended;

  /// Another download is running.
  final bool disabled;
  final String downloadLabel;
  final VoidCallback onDownload;
  final VoidCallback onCancel;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final Widget action;
    if (installed) {
      action = TextButton(
        onPressed: onDelete,
        style: TextButton.styleFrom(foregroundColor: MainColors.errorRed),
        child: Text('common.delete'.tr()),
      );
    } else if (downloading) {
      action = TextButton(
        onPressed: onCancel,
        child: Text('common.cancel'.tr()),
      );
    } else {
      action = FilledButton.tonal(
        style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
        onPressed: disabled ? null : onDownload,
        child: Text(downloadLabel.tr()),
      );
    }

    // Also on a narrow phone, where "Onderwerpherkenning" would break in two
    // next to its button.
    final stacked =
        MediaQuery.textScalerOf(context).scale(10) > 12 ||
        MediaQuery.sizeOf(context).width < 380;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm + 4,
        AppSpacing.sm,
        AppSpacing.sm + 4,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          name,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                        if (installed)
                          _Tag(
                            text: 'ai.installed'.tr(),
                            color: MainColors.successGreen,
                          )
                        else if (recommended)
                          _Tag(
                            text: 'ai.recommended'.tr(),
                            color: scheme.primary,
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      details,
                      style: TextStyle(
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (!stacked) ...[const SizedBox(width: AppSpacing.sm), action],
            ],
          ),
          // Large text: the button under the text, which keeps its width.
          if (stacked)
            Align(alignment: AlignmentDirectional.centerEnd, child: action),
          if (downloading) ...[
            const SizedBox(height: AppSpacing.sm),
            LinearProgressIndicator(
              value: progress == 0 ? null : progress / 100,
              borderRadius: BorderRadius.circular(4),
            ),
            const SizedBox(height: 4),
            Text(
              'ai.downloading'.tr(namedArgs: {'p': '$progress'}),
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

/// The small model that recognises what an entry is about (165 MB).
class _UnderstandingTile extends StatelessWidget {
  const _UnderstandingTile();

  UnderstandingModelService get _service => getIt<UnderstandingModelService>();

  String get _size => '${LocalFormat.whole(_service.sizeBytes / 1e6)} MB';

  Future<void> _download(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          'ai.download_title'.tr(
            namedArgs: {'model': 'ai.understanding_name'.tr()},
          ),
        ),
        content: Text(
          'ai.understanding_download_body'.tr(namedArgs: {'size': _size}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('common.cancel'.tr()),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('ai.download'.tr()),
          ),
        ],
      ),
    );
    if (ok == true) await _service.install();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<OnDeviceState>(
      valueListenable: _service.state,
      builder: (context, state, _) {
        if (state.status == OnDeviceStatus.unsupported) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ModelTile(
              name: 'ai.understanding_name'.tr(),
              details: '$_size · ${'ai.understanding_desc'.tr()}',
              installed: state.status == OnDeviceStatus.installed,
              downloading: state.status == OnDeviceStatus.downloading,
              progress: state.progress,
              recommended: true,
              onDownload: () => _download(context),
              onCancel: _service.cancelDownload,
              onDelete: _service.uninstall,
            ),
            if (state.status == OnDeviceStatus.error)
              _Info(
                icon: Icons.error_outline,
                color: MainColors.errorRed,
                text: 'ai.download_failed'.tr(),
              ),
          ],
        );
      },
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _Info extends StatelessWidget {
  const _Info({required this.icon, required this.text, this.color});

  final IconData icon;
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: c),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 13, color: c)),
          ),
        ],
      ),
    );
  }
}
