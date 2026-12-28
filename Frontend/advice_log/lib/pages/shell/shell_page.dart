import 'dart:async' show unawaited;
import 'dart:io' show Platform;

import 'package:advice_log/pages/chat/chat_page.dart';
import 'package:advice_log/pages/doctor/doctor_page.dart';
import 'package:advice_log/pages/exercise/bloc/exercise_bloc.dart';
import 'package:advice_log/pages/history/history_page.dart';
import 'package:advice_log/pages/home/bloc/home_bloc.dart';
import 'package:advice_log/pages/home/home_page.dart';
import 'package:advice_log/pages/insights/bloc/insights_bloc.dart';
import 'package:advice_log/pages/journal/bloc/journal_bloc.dart';
import 'package:advice_log/pages/move/move_page.dart';
import 'package:advice_log/pages/settings/bloc/settings_bloc.dart';
import 'package:advice_log/pages/write/write_sheet.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/services/access.dart';
import 'package:advice_log/services/auto_backup_service.dart';
import 'package:advice_log/services/first_line.dart';
import 'package:advice_log/services/piece_edits.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/engagement_prompts.dart';
import 'package:advice_log/widgets/keyboard_dismiss.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Opens a log conversation and refreshes every tab when it closes.
/// With [send], [draft] is saved at once (from the Write sheet), dated
/// [at] when it is about an earlier day.
Future<void> openLog(
  BuildContext context, {
  String? chatId,
  String? draft,
  bool send = false,
  DateTime? at,
  List<String> things = const [],
  EntryDraft pieces = const EntryDraft([]),
  bool firstLine = false,
}) async {
  // From here on the log saves it, nobody else.
  if (firstLine) FirstLine.claim();
  await Navigator.of(context).pushNamed(
    Routes.chat.path,
    arguments: ChatPageArgs(
      chatId: chatId,
      draft: draft,
      send: send,
      at: at,
      things: things,
      pieces: pieces,
      firstLine: firstLine,
    ),
  );
  // Safety net: never leave the keyboard open over the tabs.
  hideKeyboard();
  if (context.mounted) refreshAll(context);
}

/// Loads every tab again: after a log, a delete, a restore, a language
/// change or coming back to the app.
void refreshAll(BuildContext context) {
  context.read<HomeBloc>().add(InitializeHomeEvent());
  context.read<JournalBloc>().add(LoadJournalEvent());
  context.read<InsightsBloc>().add(LoadInsightsEvent());
  context.read<ExerciseBloc>().add(
    LoadExerciseEvent(languageCode: context.locale.languageCode),
  );
  context.read<SettingsBloc>().add(LoadSettingsEvent());
}

/// Arguments for the shell route: the first entry written during
/// onboarding opens in the log.
class ShellArgs {
  const ShellArgs({this.firstEntry});

  final String? firstEntry;
}

class ShellPage extends StatefulWidget {
  const ShellPage({super.key});

  /// Switches the visible tab from anywhere below the shell.
  static void selectTab(BuildContext context, int index) =>
      context.findAncestorStateOfType<_ShellPageState>()?.select(index);

  @override
  State<ShellPage> createState() => _ShellPageState();
}

class _ShellPageState extends State<ShellPage> with WidgetsBindingObserver {
  int _index = 0;

  void select(int index) {
    // Never carry an open keyboard from one tab to the next: it covers the
    // tab bar and leaves no way out.
    hideKeyboard();
    setState(() => _index = index);
    // Move shows the latest health data.
    if (Routes.tabs[index] == Routes.move) _syncHealth();
  }

  void _syncHealth() {
    final health = getIt<HealthRepository>();
    if (health.isConnected) health.sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // iOS keeps the app in memory for days: back in the foreground, fetch
    // new health data (at most every 30 minutes) and redraw every tab.
    if (state == AppLifecycleState.resumed && mounted) {
      refreshAll(context);
      _autoBackup();
    }
  }

  /// Today's copy in the folder the user chose, if it is due. Runs in the
  /// background; a failure shows on the Me tab, never here.
  void _autoBackup() {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;
    unawaited(getIt<AutoBackupService>().runIfDue());
  }

  /// The line from onboarding ([FirstLine]) is saved once the trial or a
  /// plan is active: in the log, where its receipt and any urgent-help
  /// message show. Only with this page in front.
  PlusService? _plus;

  void _sendFirstLine() {
    if (!mounted || !Access.has) return;
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final line = FirstLine.due;
    if (line == null) return;
    openLog(context, draft: line, send: true, firstLine: true);
  }

  /// The log was left while the line was being saved: shows the entry, or
  /// saves the line after all.
  void _firstLineTried() {
    if (FirstLine.claimed) return;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
        if (FirstLine.waiting == null) refreshAll(context);
        _sendFirstLine();
      })
      ..ensureVisualUpdate();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Also when a page on top (the plans) closes.
    ModalRoute.of(context);
    if (_started) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _sendFirstLine());
    }
  }

  bool _started = false;

  @override
  void dispose() {
    _plus?.removeListener(_sendFirstLine);
    FirstLine.changes.removeListener(_firstLineTried);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FirstLine.changes.addListener(_firstLineTried);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final args = ModalRoute.of(context)?.settings.arguments;
      _started = true;
      if (getIt.isRegistered<PlusService>()) {
        _plus = getIt<PlusService>()..addListener(_sendFirstLine);
      }
      if (args is ShellArgs && (args.firstEntry ?? '').isNotEmpty) {
        // Without the trial it waits in the log until that has started.
        openLog(context, draft: args.firstEntry, send: true, firstLine: true);
      } else {
        _sendFirstLine();
      }
    });
    // One question at most, once the app has settled; not under
    // `flutter test` (widget tests and the tester screenshots).
    if (!Platform.environment.containsKey('FLUTTER_TEST')) {
      Future<void>.delayed(const Duration(seconds: 2), () {
        if (mounted) showDuePrompt(context);
      });
      Future<void>.delayed(const Duration(seconds: 5), _autoBackup);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Depend on the locale so every tab re-translates after a language
    // change (the pages are intentionally not const for the same reason).
    context.locale;
    // ignore: prefer_const_constructors
    final pages = <Widget>[HomePage(), HistoryPage(), DoctorPage(), MovePage()];

    return Scaffold(
      // The pages scroll under the floating tab bar.
      extendBody: true,
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: FloatingTabBar(
        index: _index,
        onSelect: select,
        onWrite: () => showWriteSheet(context),
      ),
    );
  }
}

/// A rounded tab bar that floats over the page, with Write as a raised
/// round button in the middle. Like the iOS tab bar, the labels keep their
/// size with larger text, so a word is never broken in two.
class FloatingTabBar extends StatelessWidget {
  const FloatingTabBar({
    super.key,
    required this.index,
    required this.onSelect,
    required this.onWrite,
  });

  final int index;
  final ValueChanged<int> onSelect;
  final VoidCallback onWrite;

  static const Key barKey = Key('tab_bar');

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tabs = Routes.tabs;
    Widget tab(int i) => Expanded(
      child: _TabItem(
        route: tabs[i],
        selected: index == i,
        onTap: () => onSelect(i),
      ),
    );
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: AppSpacing.sm),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          0,
          AppSpacing.md,
          AppSpacing.xs,
        ),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1,
          child: Container(
            key: barKey,
            height: 68,
            decoration: BoxDecoration(
              color: dark ? scheme.surfaceContainerHigh : Colors.white,
              borderRadius: BorderRadius.circular(28),
              boxShadow: softShadow(context, lift: 1.6),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                tab(0),
                tab(1),
                Expanded(child: _WriteButton(onTap: onWrite)),
                tab(2),
                tab(3),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.route,
    required this.selected,
    required this.onTap,
  });

  final AppRoute route;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 3),
              decoration: BoxDecoration(
                color: selected
                    ? scheme.primary.withValues(alpha: 0.12)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(
                selected
                    ? route.selectedIconData ?? route.iconData
                    : route.iconData,
                color: color,
                size: 24,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              route.name.tr(),
              maxLines: 1,
              overflow: TextOverflow.fade,
              softWrap: false,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: color,
                letterSpacing: -0.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The raised round Write button: opens the Write sheet, never a tab.
class _WriteButton extends StatelessWidget {
  const _WriteButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: Routes.write.name.tr(),
      excludeSemantics: true,
      child: OverflowBox(
        maxHeight: 96,
        alignment: Alignment.bottomCenter,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              shape: const CircleBorder(),
              elevation: 6,
              shadowColor: scheme.primary.withValues(alpha: 0.5),
              child: Ink(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    colors: [
                      scheme.primary,
                      Color.lerp(scheme.primary, MainColors.primaryBlue, 0.5)!,
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: InkWell(
                  key: const Key('write_button'),
                  customBorder: const CircleBorder(),
                  onTap: onTap,
                  child: SizedBox.square(
                    dimension: 60,
                    child: Icon(
                      Icons.edit_rounded,
                      color: scheme.onPrimary,
                      size: 28,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              Routes.write.name.tr(),
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: scheme.primary,
                letterSpacing: -0.2,
              ),
            ),
            const SizedBox(height: 9),
          ],
        ),
      ),
    );
  }
}
