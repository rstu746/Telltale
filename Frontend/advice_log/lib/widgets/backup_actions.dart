import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/share_files.dart';

import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/services/backup_password.dart';
import 'package:advice_log/services/backup_service.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

/// Back up, restore and export, started from Settings.
class BackupActions {
  /// When a backup file was last saved by hand.
  static const String savedKey = 'backupSaved';

  static String _stamp() => DateFormat('yyyy-MM-dd').format(DateTime.now());

  static Future<void> backUp(BuildContext context) async {
    final password = await _askPassword(context, confirm: true);
    if (password == null || !context.mounted) return;
    final bytes = await _withProgress(
      context,
      getIt<BackupService>().createBackup(password),
    );
    if (bytes == null || !context.mounted) return;
    final name = 'telltale-backup-${_stamp()}.${BackupService.fileExtension}';
    final messenger = ScaffoldMessenger.of(context);
    // Straight to "Save to Files" (iCloud Drive or On My iPhone), as the
    // button says, not the share sheet with every app on the phone.
    try {
      final saved = await FilePicker.saveFile(
        fileName: name,
        bytes: bytes,
        dialogTitle: 'backup.subject'.tr(),
      );
      if (saved != null) {
        await Database.setSetting(savedKey, DateTime.now().toIso8601String());
        messenger.showSnackBar(SnackBar(content: Text('backup.saved'.tr())));
      }
      return;
    } catch (_) {
      // No save dialog on this phone: offer the share sheet instead.
    }
    final file = await ShareFiles.file(name);
    await file.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path)], subject: 'backup.subject'.tr()),
    );
    await ShareFiles.clear();
  }

  /// The system file picker; tests put a file of their own here.
  @visibleForTesting
  static Future<XFile?> Function() pickFile = _pickFile;

  static Future<XFile?> _pickFile() async =>
      (await FilePicker.pickFile())?.xFile;

  /// Restores a backup file the user picks; true when it was restored.
  ///
  /// With [into], from the start screen while no journal is open: it opens
  /// an empty one, once the file and password are known to be good, and the
  /// tabs are not there to refresh.
  static Future<bool> restore(
    BuildContext context, {
    Future<void> Function()? into,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final picked = await pickFile();
    if (picked == null || !context.mounted) return false;
    // A backup is a few megabytes; anything huge isn't one.
    if (await picked.length() > BackupService.maxFileBytes) {
      messenger.showSnackBar(
        SnackBar(content: Text('backup.error_format'.tr())),
      );
      return false;
    }
    if (!context.mounted) return false;
    final bytes = await picked.readAsBytes();
    if (!context.mounted) return false;
    final password = await _askPassword(context, confirm: false);
    if (password == null || !context.mounted) return false;

    final service = into == null ? getIt<BackupService>() : BackupService();
    BackupSummary? summary;
    try {
      summary = await _withProgress(context, service.inspect(bytes, password));
    } on BackupException catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('backup.error_${e.reason}'.tr())),
      );
      return false;
    }
    if (summary == null || !context.mounted) return false;

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          (into == null ? 'backup.restore_confirm_title' : 'start.restore')
              .tr(),
        ),
        content: Text(
          (into == null
                  ? 'backup.restore_confirm_body'
                  : 'start.restore_confirm_body')
              .tr(
                namedArgs: {
                  'entries': '${summary!.entries}',
                  'checkins': '${summary.checkIns}',
                },
              ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('common.cancel'.tr()),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: into == null
                ? TextButton.styleFrom(foregroundColor: MainColors.errorRed)
                : null,
            child: Text(
              (into == null ? 'backup.restore_action' : 'start.restore_action')
                  .tr(),
            ),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return false;
    await _withProgress(context, () async {
      await into?.call();
      await service.restore(bytes, password);
    }());
    if (into != null) return true;
    if (!context.mounted) return true;
    refreshAll(context);
    messenger.showSnackBar(SnackBar(content: Text('backup.restored'.tr())));
    return true;
  }

  static Future<void> exportCsv(BuildContext context) async {
    final files = getIt<BackupService>().exportCsv();
    final out = <XFile>[];
    for (final MapEntry(:key, :value) in files.entries) {
      final file = await ShareFiles.file('telltale-${_stamp()}-$key');
      // A byte-order mark so Excel reads accents correctly.
      await file.writeAsString('﻿$value', flush: true);
      out.add(XFile(file.path, mimeType: 'text/csv'));
    }
    await SharePlus.instance.share(
      ShareParams(files: out, subject: 'backup.export_subject'.tr()),
    );
    await ShareFiles.clear();
  }

  /// Runs [work] behind a small progress dialog (key derivation takes a
  /// moment on purpose).
  static Future<T?> _withProgress<T>(
    BuildContext context,
    Future<T> work,
  ) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: Center(child: CircularProgressIndicator()),
      ),
    );
    try {
      return await work;
    } finally {
      navigator.pop();
    }
  }

  static Future<String?> _askPassword(
    BuildContext context, {
    required bool confirm,
    String? title,
  }) => showDialog<String>(
    context: context,
    builder: (_) => _PasswordDialog(confirm: confirm, title: title),
  );

  /// A new backup password, typed twice, with the warning that nobody can
  /// open the backup without it. Null when cancelled.
  static Future<String?> askNewPassword(
    BuildContext context, {
    String? title,
  }) => _askPassword(context, confirm: true, title: title);

  /// Runs [work] behind the same progress dialog as a manual backup.
  static Future<T?> withProgress<T>(BuildContext context, Future<T> work) =>
      _withProgress(context, work);
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.confirm, this.title});

  /// New backup: enter twice, following [BackupPassword]'s rules.
  final bool confirm;

  /// Overrides the usual title.
  final String? title;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _password = TextEditingController();
  final _repeat = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    _repeat.dispose();
    super.dispose();
  }

  void _submit() {
    final value = _password.text;
    final problem = widget.confirm ? BackupPassword.problem(value) : null;
    if (problem != null) {
      setState(() => _error = problem.tr());
    } else if (widget.confirm && value != _repeat.text) {
      setState(() => _error = 'backup.password_mismatch'.tr());
    } else if (value.isEmpty) {
      return;
    } else {
      Navigator.pop(context, value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(
        widget.title ??
            (widget.confirm
                ? 'backup.password_title'.tr()
                : 'backup.password_restore_title'.tr()),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.confirm) ...[
            Text(
              'backup.password_body'.tr(),
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'backup.password_rule'.tr(),
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
          ],
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _password,
            obscureText: true,
            autofocus: true,
            decoration: InputDecoration(labelText: 'backup.password'.tr()),
            onSubmitted: (_) => widget.confirm ? null : _submit(),
          ),
          if (widget.confirm)
            TextField(
              controller: _repeat,
              obscureText: true,
              decoration: InputDecoration(
                labelText: 'backup.password_repeat'.tr(),
              ),
              onSubmitted: (_) => _submit(),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.sm),
              child: Text(
                _error!,
                style: const TextStyle(color: MainColors.errorRed),
              ),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('common.cancel'.tr()),
        ),
        TextButton(onPressed: _submit, child: Text('common.continue'.tr())),
      ],
    );
  }
}
