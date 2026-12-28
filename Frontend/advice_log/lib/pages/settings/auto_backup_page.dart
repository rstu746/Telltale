import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/auto_backup_service.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/backup_actions.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

String _when(BuildContext context, DateTime at) =>
    DateFormat('d MMM, HH:mm', context.locale.languageCode).format(at);

/// The "Automatic backup" row on the Me tab: its state at a glance, and the
/// page with the settings on tap.
class AutoBackupTile extends StatefulWidget {
  const AutoBackupTile({super.key});

  @override
  State<AutoBackupTile> createState() => _AutoBackupTileState();
}

class _AutoBackupTileState extends State<AutoBackupTile> {
  @override
  Widget build(BuildContext context) {
    final service = getIt<AutoBackupService>();
    if (!service.folder.available) return const SizedBox.shrink();
    final status = service.status();
    final subtitle = !status.on
        ? 'autobackup.tile_off'.tr()
        : status.error != null
        ? 'autobackup.tile_error'.tr()
        : status.lastAt == null
        ? 'autobackup.tile_on_never'.tr()
        : 'autobackup.tile_on'.tr(
            namedArgs: {'date': _when(context, status.lastAt!)},
          );
    return ListTile(
      leading: Icon(
        status.on ? Icons.cloud_done_outlined : Icons.cloud_upload_outlined,
        color: status.error != null ? MainColors.errorRed : null,
      ),
      title: Text('autobackup.title'.tr()),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        await Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => const AutoBackupPage()));
        if (mounted) setState(() {});
      },
    );
  }
}

/// Turn automatic backup on or off, pick the folder, back up now.
class AutoBackupPage extends StatefulWidget {
  const AutoBackupPage({super.key});

  @override
  State<AutoBackupPage> createState() => _AutoBackupPageState();
}

class _AutoBackupPageState extends State<AutoBackupPage> {
  final _service = getIt<AutoBackupService>();
  bool _busy = false;

  Future<void> _run(Future<AutoBackupResult> Function() work) async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final result = await BackupActions.withProgress(context, work());
    if (!mounted) return;
    setState(() => _busy = false);
    final folder = _service.status().folderName ?? '';
    final message = switch (result) {
      AutoBackupResult.done => 'autobackup.done'.tr(
        namedArgs: {'folder': folder},
      ),
      AutoBackupResult.empty => 'autobackup.empty'.tr(),
      AutoBackupResult.failed => _errorText(_service.status()),
      _ => null,
    };
    if (message != null) {
      messenger.showSnackBar(SnackBar(content: Text(message)));
    }
  }

  String _errorText(AutoBackupStatus status) => switch (status.error) {
    'access' => 'autobackup.error_access'.tr(
      namedArgs: {'folder': status.folderName ?? ''},
    ),
    'password' => 'autobackup.error_password'.tr(),
    _ => 'autobackup.error_failed'.tr(),
  };

  Future<PickedFolder?> _pick() async {
    try {
      return await _service.folder.pick();
    } on BackupFolderException {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('autobackup.error_failed'.tr())));
      }
      return null;
    }
  }

  Future<void> _turnOn() async {
    final picked = await _pick();
    if (picked == null || !mounted) return;
    final password = await BackupActions.askNewPassword(
      context,
      title: 'autobackup.password_title'.tr(),
    );
    if (password == null || !mounted) return;
    await _run(() => _service.turnOn(picked, password));
  }

  Future<void> _changeFolder() async {
    final picked = await _pick();
    if (picked == null || !mounted) return;
    await _run(() => _service.changeFolder(picked));
  }

  Future<void> _changePassword() async {
    final password = await BackupActions.askNewPassword(
      context,
      title: 'autobackup.password_title'.tr(),
    );
    if (password == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    await _run(() => _service.changePassword(password));
    messenger.showSnackBar(
      SnackBar(content: Text('autobackup.password_changed'.tr())),
    );
  }

  Future<void> _turnOff() async {
    final folder = _service.status().folderName ?? '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('autobackup.off_confirm_title'.tr()),
        content: Text(
          'autobackup.off_confirm_body'.tr(namedArgs: {'folder': folder}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('common.cancel'.tr()),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('autobackup.off'.tr()),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _service.turnOff();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final status = _service.status();
    final muted = TextStyle(color: scheme.onSurfaceVariant);
    return Scaffold(
      appBar: AppBar(title: Text('autobackup.title'.tr())),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          Text('autobackup.intro'.tr()),
          const SizedBox(height: AppSpacing.sm),
          Text('autobackup.why'.tr(), style: muted),
          const SizedBox(height: AppSpacing.md),
          if (!_service.folder.available)
            Text('autobackup.unavailable'.tr(), style: muted)
          else if (!status.on)
            FilledButton.icon(
              onPressed: _busy ? null : _turnOn,
              icon: const Icon(Icons.folder_open_outlined),
              label: Text('autobackup.choose'.tr()),
            )
          else ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.cloud_done_outlined, color: scheme.primary),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            'autobackup.status_on'.tr(
                              namedArgs: {'folder': status.folderName ?? ''},
                            ),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      status.lastAt == null
                          ? 'autobackup.never'.tr()
                          : 'autobackup.last'.tr(
                              namedArgs: {
                                'date': _when(context, status.lastAt!),
                              },
                            ),
                      style: muted,
                    ),
                    if (status.error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.xs),
                        child: Text(
                          _errorText(status),
                          style: const TextStyle(color: MainColors.errorRed),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            FilledButton.icon(
              onPressed: _busy ? null : () => _run(() => _service.backUpNow()),
              icon: const Icon(Icons.backup_outlined),
              label: Text('autobackup.now'.tr()),
            ),
            ListTile(
              leading: const Icon(Icons.folder_open_outlined),
              title: Text('autobackup.change_folder'.tr()),
              onTap: _busy ? null : _changeFolder,
            ),
            ListTile(
              leading: const Icon(Icons.password_outlined),
              title: Text('autobackup.change_password'.tr()),
              onTap: _busy ? null : _changePassword,
            ),
            ListTile(
              leading: const Icon(Icons.cloud_off_outlined),
              title: Text('autobackup.off'.tr()),
              onTap: _busy ? null : _turnOff,
            ),
          ],
          const SizedBox(height: AppSpacing.md),
          Text('autobackup.restore_how'.tr(), style: muted),
        ],
      ),
    );
  }
}
