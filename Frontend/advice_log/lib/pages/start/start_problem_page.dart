import 'package:advice_log/services/database.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/backup_actions.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Shown instead of the app when the journal could not be opened.
///
/// [locked]: there is a journal, but its key is gone. The user can restore
/// a backup or start a new journal; either way the old files are moved
/// aside, never deleted. Otherwise something went wrong for now (the
/// Keychain did not answer): only "Try again".
class StartProblemApp extends StatelessWidget {
  const StartProblemApp({
    super.key,
    required this.locked,
    required this.onRetry,
    this.openJournal = Database.init,
  });

  final bool locked;

  /// Starts the app again from the beginning.
  final Future<void> Function() onRetry;

  /// Opens the journal, after the old files were moved aside.
  final Future<void> Function() openJournal;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: themeData,
    darkTheme: darkThemeData,
    locale: context.locale,
    supportedLocales: context.supportedLocales,
    localizationsDelegates: context.localizationDelegates,
    debugShowCheckedModeBanner: false,
    onGenerateTitle: (_) => 'app_title'.tr(),
    home: _StartProblemPage(
      locked: locked,
      onRetry: onRetry,
      openJournal: openJournal,
    ),
  );
}

class _StartProblemPage extends StatefulWidget {
  const _StartProblemPage({
    required this.locked,
    required this.onRetry,
    required this.openJournal,
  });

  final bool locked;
  final Future<void> Function() onRetry;
  final Future<void> Function() openJournal;

  @override
  State<_StartProblemPage> createState() => _StartProblemPageState();
}

class _StartProblemPageState extends State<_StartProblemPage> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      debugPrint('Start: $e');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('start.failed'.tr())));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The new journal is open: its files are not moved aside again when the
  /// rest of a restore has to be tried again.
  bool _opened = false;

  Future<void> _newJournal() async {
    if (_opened) return;
    await Database.putJournalAside();
    await widget.openJournal();
    _opened = true;
  }

  Future<void> _restore() async {
    if (await BackupActions.restore(context, into: _newJournal)) {
      await _openApp();
    }
  }

  Future<void> _startNew() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('start.new_confirm_title'.tr()),
        content: Text('start.new_confirm_body'.tr()),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text('common.cancel'.tr()),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: Text('start.new'.tr()),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await _newJournal();
    await _openApp();
  }

  /// If this page comes back after it, its buttons do their work again.
  Future<void> _openApp() async {
    await widget.onRetry();
    _opened = false;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final small = TextStyle(
      color: scheme.onSurfaceVariant,
      fontSize: 14,
      height: 1.4,
    );
    const gap = SizedBox(height: AppSpacing.lg);
    const below = SizedBox(height: AppSpacing.sm);
    final kind = widget.locked ? 'locked' : 'error';
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.lg),
          children: [
            const SizedBox(height: AppSpacing.lg),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Icon(
                widget.locked ? Icons.key_off_outlined : Icons.lock_clock,
                size: 40,
                color: scheme.primary,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'start.${kind}_title'.tr(),
              style: const TextStyle(
                fontSize: 24,
                fontWeight: FontWeight.w800,
                height: 1.2,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              'start.${kind}_body'.tr(),
              style: const TextStyle(fontSize: 16, height: 1.45),
            ),
            gap,
            if (widget.locked) ...[
              FilledButton(
                key: const Key('start_restore'),
                onPressed: _busy ? null : () => _run(_restore),
                child: Text('start.restore'.tr(), textAlign: TextAlign.center),
              ),
              below,
              Text('start.restore_body'.tr(), style: small),
              gap,
              OutlinedButton(
                key: const Key('start_new'),
                onPressed: _busy ? null : () => _run(_startNew),
                child: Text('start.new'.tr(), textAlign: TextAlign.center),
              ),
              below,
              Text('start.new_body'.tr(), style: small),
              gap,
              TextButton(
                key: const Key('start_retry'),
                onPressed: _busy ? null : () => _run(widget.onRetry),
                child: Text('start.retry'.tr()),
              ),
            ] else
              FilledButton(
                key: const Key('start_retry'),
                onPressed: _busy ? null : () => _run(widget.onRetry),
                child: Text('start.retry'.tr()),
              ),
          ],
        ),
      ),
    );
  }
}
