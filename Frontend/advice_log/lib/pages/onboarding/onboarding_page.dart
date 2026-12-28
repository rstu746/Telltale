import 'dart:async';

import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/llm/on_device_models.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:advice_log/widgets/keyboard_dismiss.dart';
import 'package:advice_log/services/translator.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'bloc/onboarding_bloc.dart';

/// Four screens: what Telltale promises, what to keep track of (and the
/// next appointment), the optional on-device AI, and the first entry.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key});

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

class _OnboardingPageState extends State<OnboardingPage> {
  final _pageController = PageController();

  /// Saving entries needs a plan or the trial: a new user is offered the
  /// free trial on the last screen.
  static bool get _offerTrial {
    if (!getIt.isRegistered<PlusService>()) return false;
    final plus = getIt<PlusService>();
    return !plus.hasAccess && plus.trialStarted == null;
  }

  /// Finishes, and for a new user starts the free trial: the App Store's
  /// confirmation shows over Today. Without the store, or when the user
  /// cancels, the trial stays on offer under the composer and in Plans.
  void _finish(BuildContext context) {
    final trial = _offerTrial;
    context.read<OnboardingBloc>().add(CompleteOnboardingEvent());
    if (trial) unawaited(_startTrial());
  }

  static Future<void> _startTrial() async {
    final plus = getIt<PlusService>();
    final offer = await plus.trialOffer();
    if (offer != null) await plus.buy(offer);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goTo(BuildContext context, int step) {
    hideKeyboard();
    context.read<OnboardingBloc>().add(OnboardingStepChanged(step));
    _pageController.animateToPage(
      step,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => OnboardingBloc(getIt<SettingsRepository>()),
      child: BlocConsumer<OnboardingBloc, OnboardingState>(
        listenWhen: (a, b) => !a.completed && b.completed,
        listener: (context, state) {
          hideKeyboard();
          refreshAll(context);
          // The first entry opens in the log, which saves it.
          final draft = state.firstEntry.trim();
          Navigator.of(context).pushReplacementNamed(
            Routes.home.path,
            arguments: draft.isEmpty ? null : ShellArgs(firstEntry: draft),
          );
        },
        builder: (context, state) {
          final scheme = Theme.of(context).colorScheme;
          return Scaffold(
            body: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.lg,
                      AppSpacing.md,
                      AppSpacing.lg,
                      0,
                    ),
                    child: Row(
                      children: List.generate(
                        OnboardingState.stepCount,
                        (i) => Expanded(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 250),
                            height: 4,
                            margin: const EdgeInsets.symmetric(horizontal: 3),
                            decoration: BoxDecoration(
                              color: i <= state.step
                                  ? scheme.primary
                                  : scheme.outlineVariant,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: PageView(
                      controller: _pageController,
                      physics: const NeverScrollableScrollPhysics(),
                      children: [
                        _PromiseStep(state: state),
                        _TrackStep(state: state),
                        _AiStep(onLater: () => _goTo(context, state.step + 1)),
                        _FirstEntryStep(state: state, trial: _offerTrial),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(AppSpacing.lg),
                    child: _StepButtons(
                      back: state.step > 0
                          ? OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 52),
                              ),
                              onPressed: () => _goTo(context, state.step - 1),
                              child: Text('common.back'.tr()),
                            )
                          : null,
                      next: FilledButton(
                        onPressed: !state.canContinue
                            ? null
                            : state.isLastStep
                            ? () => _finish(context)
                            : () => _goTo(context, state.step + 1),
                        child: Text(
                          (!state.isLastStep
                                  ? 'common.continue'
                                  : _offerTrial
                                  ? 'plans.start_trial'
                                  : state.firstEntry.trim().isEmpty
                                  ? 'shell.ob_skip_entry'
                                  : 'shell.ob_save_entry')
                              .tr(),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Back and the main button side by side, or under each other with large
/// text, so no word on them is cut in two.
class _StepButtons extends StatelessWidget {
  const _StepButtons({required this.back, required this.next});

  final Widget? back;
  final Widget next;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.textScalerOf(context).scale(16) > 16 * 1.3) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          next,
          if (back case final back?) ...[
            const SizedBox(height: AppSpacing.sm),
            back,
          ],
        ],
      );
    }
    return Row(
      children: [
        if (back case final back?) ...[
          back,
          const SizedBox(width: AppSpacing.sm + 4),
        ],
        Expanded(child: next),
      ],
    );
  }
}

class _StepScaffold extends StatelessWidget {
  const _StepScaffold({
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.xl,
        AppSpacing.lg,
        AppSpacing.md,
      ),
      children: [
        // Large already: at the largest text sizes a long word would not
        // fit on a line and be cut in two.
        MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.5,
          child: Text(
            title,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              height: 1.2,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          subtitle,
          style: TextStyle(
            fontSize: 15,
            height: 1.45,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        ...children,
      ],
    );
  }
}

/// One line a day, a clear record, no account, stays on the phone; and
/// the tick box that it is a journal, not medical advice.
class _PromiseStep extends StatelessWidget {
  const _PromiseStep({required this.state});

  final OnboardingState state;

  static const _promises = [
    (Icons.edit_note, 'shell.ob_promise_line'),
    (Icons.description_outlined, 'shell.ob_promise_record'),
    (Icons.no_accounts_outlined, 'shell.ob_promise_account'),
    (Icons.phone_iphone, 'shell.ob_promise_phone'),
  ];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _StepScaffold(
      title: 'shell.ob_promise_title'.tr(),
      subtitle: 'shell.ob_promise_body'.tr(),
      children: [
        for (final (icon, key) in _promises)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Icon(icon, color: scheme.primary, size: 22),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Text(key.tr(), style: const TextStyle(height: 1.35)),
                ),
              ],
            ),
          ),
        const SizedBox(height: AppSpacing.sm),
        // Before anything is written: what Telltale is not.
        Card(
          color: MainColors.warningOrange.withValues(alpha: 0.10),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.xs,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.health_and_safety_outlined,
                      color: MainColors.warningOrange,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        defaultTranslate('common.disclaimer_title'),
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),
                Text(
                  defaultTranslate('common.disclaimer'),
                  style: const TextStyle(fontSize: 14, height: 1.45),
                ),
                CheckboxListTile(
                  value: state.disclaimerAccepted,
                  onChanged: (v) => context.read<OnboardingBloc>().add(
                    OnboardingDisclaimerAccepted(v ?? false),
                  ),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    defaultTranslate('shell.ob_tick'),
                    style: const TextStyle(
                      fontSize: 14,
                      height: 1.4,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// What to keep track of ("Not sure yet" too) and, if known, the next
/// appointment.
class _TrackStep extends StatelessWidget {
  const _TrackStep({required this.state});

  final OnboardingState state;

  Future<void> _pickDate(BuildContext context) async {
    final bloc = context.read<OnboardingBloc>();
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: state.nextVisit ?? now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 2),
    );
    if (picked != null) bloc.add(OnboardingNextVisitChanged(picked));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visit = state.nextVisit;
    return _StepScaffold(
      title: 'shell.ob_track_title'.tr(),
      subtitle: 'shell.ob_track_body'.tr(),
      children: [
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: [
            for (final id in OnboardingState.focusOptions)
              FilterChip(
                // Wraps at large text; a chip cuts it off otherwise.
                label: Text(
                  'shell.ob_track_$id'.tr(),
                  softWrap: true,
                  maxLines: 3,
                  overflow: TextOverflow.visible,
                ),
                selected: state.focus.contains(id),
                onSelected: (_) => context.read<OnboardingBloc>().add(
                  OnboardingFocusToggled(id),
                ),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.lg),
        Text(
          'shell.ob_visit_title'.tr(),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 4),
        Text(
          'shell.ob_visit_body'.tr(),
          style: TextStyle(color: scheme.onSurfaceVariant, height: 1.4),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: () => _pickDate(context),
              icon: const Icon(Icons.event_outlined),
              label: Text(
                visit == null
                    ? 'shell.next_set'.tr()
                    : DateFormat.yMMMMd(
                        context.locale.toString(),
                      ).format(visit),
              ),
            ),
            if (visit != null)
              TextButton(
                onPressed: () => context.read<OnboardingBloc>().add(
                  OnboardingNextVisitChanged(null),
                ),
                child: Text('shell.next_clear'.tr()),
              ),
          ],
        ),
      ],
    );
  }
}

/// The optional on-device AI: what it does, its size, Wi-Fi only, and
/// "Later". The download runs on while the user carries on.
class _AiStep extends StatelessWidget {
  const _AiStep({required this.onLater});

  final VoidCallback onLater;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (!getIt.isRegistered<OnDeviceModelService>()) {
      return _StepScaffold(
        title: 'ob_ai.title'.tr(),
        subtitle: 'ob_ai.body'.tr(),
        children: const [],
      );
    }
    final service = getIt<OnDeviceModelService>();
    final option = OnDeviceModels.all.firstWhere(
      (o) => o.recommended,
      orElse: () => OnDeviceModels.all.first,
    );
    return _StepScaffold(
      title: 'ob_ai.title'.tr(),
      subtitle: 'ob_ai.body'.tr(),
      children: [
        for (final (icon, key) in const [
          (Icons.link_rounded, 'ob_ai.point_links'),
          (Icons.help_outline_rounded, 'ob_ai.point_questions'),
          (Icons.phone_iphone, 'ob_ai.point_phone'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.md - 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: scheme.primary),
                const SizedBox(width: AppSpacing.md - 4),
                Expanded(
                  child: Text(key.tr(), style: const TextStyle(height: 1.4)),
                ),
              ],
            ),
          ),
        const SizedBox(height: AppSpacing.sm),
        ValueListenableBuilder<OnDeviceState>(
          valueListenable: service.state,
          builder: (context, state, _) {
            if (state.status == OnDeviceStatus.unsupported) {
              return Text(
                'ai.unsupported'.tr(),
                style: TextStyle(color: scheme.onSurfaceVariant),
              );
            }
            final busy = state.status == OnDeviceStatus.downloading;
            final done = state.status == OnDeviceStatus.installed;
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      option.displayName,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'ob_ai.size'.tr(namedArgs: {'size': option.sizeLabel}),
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        Icon(Icons.wifi, size: 18, color: scheme.primary),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(child: Text('ob_ai.wifi'.tr())),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    if (done)
                      Row(
                        children: [
                          Icon(Icons.check_circle, color: scheme.primary),
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(child: Text('ob_ai.ready'.tr())),
                        ],
                      )
                    else if (busy) ...[
                      LinearProgressIndicator(
                        value: state.progress == 0
                            ? null
                            : state.progress / 100,
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      Text(
                        'ob_ai.downloading'.tr(
                          namedArgs: {'p': '${state.progress}'},
                        ),
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ] else ...[
                      FilledButton.tonalIcon(
                        key: const Key('ob_ai_download'),
                        onPressed: () => unawaited(service.install(option)),
                        icon: const Icon(Icons.download_rounded),
                        label: Text('ob_ai.download'.tr()),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      TextButton(
                        key: const Key('ob_ai_later'),
                        onPressed: onLater,
                        child: Text('ob_ai.later'.tr()),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          'ob_ai.change_later'.tr(),
          style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
        ),
      ],
    );
  }
}

/// The first entry, in the user's own words, and the free trial for a
/// new user.
class _FirstEntryStep extends StatelessWidget {
  const _FirstEntryStep({required this.state, required this.trial});

  final OnboardingState state;

  /// The trial is offered: saving entries needs it.
  final bool trial;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _StepScaffold(
      title: 'shell.ob_entry_title'.tr(),
      subtitle: 'shell.ob_entry_body'.tr(),
      children: [
        TextFormField(
          initialValue: state.firstEntry,
          minLines: 3,
          maxLines: 6,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(hintText: 'shell.ob_entry_hint'.tr()),
          onChanged: (v) => context.read<OnboardingBloc>().add(
            OnboardingFirstEntryChanged(v),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          'shell.ob_entry_note'.tr(),
          style: TextStyle(color: scheme.onSurfaceVariant, height: 1.4),
        ),
        if (trial) ...[
          const SizedBox(height: AppSpacing.lg),
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'plans.trial_title'.tr(
                      namedArgs: {'days': '${PlusService.trialDays}'},
                    ),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text('shell.ob_trial_body'.tr()),
                  const SizedBox(height: 4),
                  Text(
                    'plans.trial_body'.tr(),
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
