import 'package:advice_log/services/app_lock_service.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Covers the app with a lock screen when [AppLockService] is locked, and
/// with a blank cover while the app is in the app switcher (lock on or
/// off), so journal content never shows in the system's app preview.
///
/// While covered, the app underneath is out of reach, not only out of
/// sight: it leaves the accessibility tree (VoiceOver and TalkBack can't
/// read or press it), takes no touches or keyboard focus, and its
/// animations stop.
class AppLockGate extends StatefulWidget {
  const AppLockGate({super.key, required this.service, required this.child});

  final AppLockService service;
  final Widget child;

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  bool _covered = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.service.locked.addListener(_onLockChanged);
    widget.service.lockOnStart();
    if (widget.service.locked.value) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
    }
  }

  @override
  void dispose() {
    widget.service.locked.removeListener(_onLockChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// A text field that had focus would keep taking typed text under the
  /// lock screen.
  void _onLockChanged() {
    if (widget.service.locked.value) _dropFocus();
  }

  static void _dropFocus() => FocusManager.instance.primaryFocus?.unfocus();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final service = widget.service;
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
        setState(() => _covered = true);
      case AppLifecycleState.paused:
        service.onBackground();
        setState(() => _covered = true);
      case AppLifecycleState.resumed:
        service.onForeground();
        setState(() => _covered = false);
        if (service.locked.value) _unlock();
      case AppLifecycleState.detached:
        break;
    }
  }

  Future<void> _unlock() async {
    if (!mounted) return;
    await widget.service.unlock('lock.reason'.tr());
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: widget.service.locked,
      builder: (context, locked, child) {
        final hidden = locked || _covered;
        return Stack(
          children: [
            // Kept built, so the place in the app is still there after
            // unlocking, but unreachable while hidden.
            ExcludeSemantics(
              excluding: hidden,
              child: IgnorePointer(
                ignoring: hidden,
                child: ExcludeFocus(
                  excluding: hidden,
                  child: TickerMode(enabled: !hidden, child: child!),
                ),
              ),
            ),
            if (locked)
              _LockScreen(onUnlock: _unlock)
            else if (_covered)
              const _Cover(),
          ],
        );
      },
      child: widget.child,
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover();

  @override
  Widget build(BuildContext context) => Positioned.fill(
    child: BlockSemantics(
      child: ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: Center(
          child: Icon(
            Icons.health_and_safety_outlined,
            size: 64,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
    ),
  );
}

class _LockScreen extends StatelessWidget {
  const _LockScreen({required this.onUnlock});

  final VoidCallback onUnlock;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Positioned.fill(
      child: BlockSemantics(
        child: Material(
          color: scheme.surface,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.lock_outline, size: 56, color: scheme.primary),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'lock.title'.tr(),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    'lock.body'.tr(),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  FilledButton.icon(
                    onPressed: onUnlock,
                    icon: const Icon(Icons.lock_open),
                    label: Text('lock.unlock'.tr()),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
