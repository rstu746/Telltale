import 'package:advice_log/pages/exercise/widgets/exercise_cards.dart';
import 'package:advice_log/pages/settings/credits_page.dart';
import 'package:advice_log/pages/settings/ai_page.dart';
import 'package:advice_log/pages/settings/auto_backup_page.dart';
import 'package:advice_log/pages/settings/widgets/country_tile.dart';
import 'package:advice_log/pages/plus/plus_page.dart';
import 'package:advice_log/pages/privacy/privacy_policy_page.dart';
import 'package:advice_log/pages/medicines/medicines_page.dart';
import 'package:advice_log/pages/packs/packs_page.dart';
import 'package:advice_log/pages/settings/conditions_page.dart';
import 'package:advice_log/pages/settings/timing_page.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/app_lock_service.dart';
import 'package:advice_log/services/engagement_service.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/services/reminder_service.dart';
import 'package:advice_log/widgets/backup_actions.dart';
import 'package:advice_log/widgets/formatters.dart';
import 'package:advice_log/widgets/health_widgets.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:advice_log/services/translator.dart';
import 'package:advice_log/pages/trackers/my_trackers_page.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'bloc/settings_bloc.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('shell.me'.tr())),
      body: BlocConsumer<SettingsBloc, SettingsState>(
        listener: (context, state) {
          if (state is SettingsResetState) {
            Navigator.of(
              context,
            ).pushNamedAndRemoveUntil(Routes.onboarding.path, (_) => false);
          }
        },
        builder: (context, state) => switch (state) {
          SettingsLoadedState() => _buildContent(context, state),
          _ => const Center(child: CircularProgressIndicator()),
        },
      ),
    );
  }

  Widget _buildContent(BuildContext context, SettingsLoadedState state) {
    final scheme = Theme.of(context).colorScheme;
    final bloc = context.read<SettingsBloc>();

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.xl,
      ),
      children: [
        ListenableBuilder(
          listenable: getIt<PlusService>(),
          builder: (context, _) {
            final plus = getIt<PlusService>();
            return Card(
              margin: const EdgeInsets.only(top: AppSpacing.sm),
              child: ListTile(
                leading: Icon(
                  plus.hasAccess
                      ? Icons.verified
                      : Icons.workspace_premium_outlined,
                  color: scheme.primary,
                ),
                title: Text('plans.settings'.tr()),
                subtitle: Text(planStatus(plus)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showPlus(context),
              ),
            );
          },
        ),
        _Section(
          title: 'shell.me_health'.tr(),
          children: [
            ListTile(
              leading: const Icon(Icons.favorite_outline),
              title: Text('conditions.title'.tr()),
              subtitle: Text('conditions.settings_body'.tr()),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const ConditionsPage()),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.extension_outlined),
              title: Text('packs.settings_title'.tr()),
              subtitle: Text('packs.settings_note'.tr()),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const PacksPage()),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.medication_outlined),
              title: Text('medicines.title'.tr()),
              subtitle: Text('medicines.settings_body'.tr()),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const MedicinesPage()),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.checklist),
              title: Text('trackers.insights_title'.tr()),
              subtitle: Text('trackers.invite_body'.tr()),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const MyTrackersPage()),
              ),
            ),
          ],
        ),
        _Section(
          title: 'reminders.section'.tr(),
          children: [
            SwitchListTile(
              secondary: const Icon(Icons.notifications_none),
              title: Text('reminders.daily'.tr()),
              subtitle: Text(
                state.dailyReminder
                    ? 'reminders.daily_on'.tr(
                        namedArgs: {'time': state.dailyReminderTime},
                      )
                    : 'reminders.daily_off'.tr(),
              ),
              value: state.dailyReminder,
              onChanged: (on) => _setDailyReminder(context, on),
            ),
            if (state.dailyReminder)
              ListTile(
                leading: const SizedBox(width: 24),
                title: Text('reminders.time'.tr()),
                trailing: Text(
                  state.dailyReminderTime,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                onTap: () => _setDailyReminder(context, true),
              ),
            SwitchListTile(
              secondary: const Icon(Icons.update),
              title: Text('reminders.follow_ups'.tr()),
              subtitle: Text('reminders.follow_ups_body'.tr()),
              value: state.followUps,
              onChanged: (on) async {
                final messenger = ScaffoldMessenger.of(context);
                if (!await getIt<ReminderService>().setFollowUps(on)) {
                  messenger.showSnackBar(
                    SnackBar(content: Text('reminders.denied'.tr())),
                  );
                }
                bloc.add(LoadSettingsEvent());
              },
            ),
            SwitchListTile(
              secondary: const Icon(Icons.calendar_view_week_outlined),
              title: Text('reminders.weekly'.tr()),
              subtitle: Text('reminders.weekly_hint'.tr()),
              value: getIt<ReminderService>().weeklyEnabled,
              onChanged: (on) async {
                final messenger = ScaffoldMessenger.of(context);
                if (!await getIt<ReminderService>().setWeekly(on)) {
                  messenger.showSnackBar(
                    SnackBar(content: Text('reminders.denied'.tr())),
                  );
                }
                bloc.add(LoadSettingsEvent());
              },
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                0,
                AppSpacing.md,
                AppSpacing.md,
              ),
              child: Text(
                'reminders.private_note'.tr(),
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
        _Section(
          title: 'settings.backup_privacy'.tr(),
          children: [
            // A daily copy in iCloud Drive or Google Drive: the journal is
            // otherwise only on this phone.
            const AutoBackupTile(),
            ListTile(
              leading: const Icon(Icons.backup_outlined),
              title: Text('backup.backup'.tr()),
              subtitle: Text('backup.backup_body'.tr()),
              onTap: () => BackupActions.backUp(context),
            ),
            ListTile(
              leading: const Icon(Icons.settings_backup_restore),
              title: Text('backup.restore'.tr()),
              subtitle: Text('backup.restore_body'.tr()),
              onTap: () => BackupActions.restore(context),
            ),
            ListTile(
              leading: const Icon(Icons.table_view_outlined),
              title: Text('backup.export'.tr()),
              subtitle: Text('backup.export_body'.tr()),
              onTap: () => BackupActions.exportCsv(context),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.lock_outline),
              title: Text('settings.app_lock'.tr()),
              subtitle: Text('settings.app_lock_body'.tr()),
              value: state.appLock,
              onChanged: (enable) => _setAppLock(context, enable),
            ),
            ListTile(
              leading: const Icon(Icons.lock_outline),
              title: Text('settings.privacy'.tr()),
              subtitle: Text(
                'settings.privacy_body_local'.tr(
                  namedArgs: {
                    'entries': '${state.stats['visibleChats'] ?? 0}',
                    'checkins': '${state.stats['totalCheckIns'] ?? 0}',
                  },
                ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.privacy_tip_outlined),
              title: Text('settings.privacy_policy'.tr()),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const PrivacyPolicyPage(),
                ),
              ),
            ),
          ],
        ),
        if (state.health case final health?)
          _HealthSection(health: health, syncing: state.healthSyncing),
        _Section(
          title: 'settings.more'.tr(),
          children: [
            ListTile(
              key: const Key('settings_ai'),
              leading: const Icon(Icons.auto_awesome_outlined),
              title: Text('shell.writing_help'.tr()),
              subtitle: Text('shell.ai_row_body'.tr()),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openAiPage(context),
            ),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text('report.title'.tr()),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).pushNamed(Routes.report.path),
            ),
            if (getIt<EngagementService>().canSendFeedback)
              ListTile(
                leading: const Icon(Icons.mail_outline),
                title: Text('settings.feedback'.tr()),
                subtitle: Text('settings.feedback_body'.tr()),
                onTap: () => getIt<EngagementService>().sendFeedback(
                  subject: 'engage.subject_feedback'.tr(),
                  languageCode: context.locale.languageCode,
                ),
              ),
          ],
        ),
        _Section(
          title: 'settings.language'.tr(),
          children: [
            RadioGroup<String>(
              groupValue: context.locale.languageCode,
              onChanged: (code) {
                if (code != null) {
                  // With the country: dates as in the UK and the
                  // Netherlands ("4 December", "4 december").
                  final locale = code == 'nl'
                      ? const Locale('nl', 'NL')
                      : const Locale('en', 'GB');
                  context.setLocale(locale).then((_) {
                    if (context.mounted) refreshAll(context);
                  });
                }
              },
              child: const Column(
                children: [
                  RadioListTile<String>(value: 'en', title: Text('English')),
                  RadioListTile<String>(value: 'nl', title: Text('Nederlands')),
                ],
              ),
            ),
            // Where they get care: the emergency and out-of-hours numbers.
            const CountryTile(),
          ],
        ),
        _Section(
          title: 'settings.your_data'.tr(),
          children: [
            ListTile(
              leading: const Icon(
                Icons.delete_sweep_outlined,
                color: MainColors.errorRed,
              ),
              title: Text('settings.clear'.tr()),
              subtitle: Text('settings.clear_body'.tr()),
              onTap: () async {
                if (await _confirm(
                      context,
                      'settings.clear'.tr(),
                      'settings.clear_confirm'.tr(),
                    ) &&
                    await getIt<AppLockService>().confirmOwner(
                      'lock.delete_reason'.tr(),
                    )) {
                  bloc.add(ClearHealthDataEvent());
                  if (context.mounted) refreshAll(context);
                }
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.restart_alt,
                color: MainColors.errorRed,
              ),
              title: Text('settings.reset'.tr()),
              subtitle: Text('settings.reset_body'.tr()),
              onTap: () async {
                if (await _confirm(
                      context,
                      'settings.reset'.tr(),
                      'settings.reset_confirm'.tr(),
                    ) &&
                    await getIt<AppLockService>().confirmOwner(
                      'lock.delete_reason'.tr(),
                    )) {
                  bloc.add(ResetAppEvent());
                }
              },
            ),
          ],
        ),
        _Section(
          title: 'settings.about'.tr(),
          children: [
            ListTile(
              leading: const Icon(Icons.health_and_safety_outlined),
              title: Text(defaultTranslate('common.disclaimer_title')),
              subtitle: Text(defaultTranslate('common.disclaimer')),
            ),
            ListTile(
              key: const Key('settings_credits'),
              leading: const Icon(Icons.info_outline),
              title: Text('settings.credits'.tr()),
              subtitle: Text('settings.credits_hint'.tr()),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const CreditsPage()),
              ),
            ),
            const VersionTile(),
          ],
        ),
      ],
    );
  }

  Future<void> _setDailyReminder(BuildContext context, bool on) async {
    final bloc = context.read<SettingsBloc>();
    final messenger = ScaffoldMessenger.of(context);
    final reminders = getIt<ReminderService>();
    TimeOfDay? time;
    if (on) {
      time = await showTimePicker(
        context: context,
        initialTime: reminders.dailyTime,
      );
      if (time == null) return;
    }
    if (!await reminders.setDaily(on, time: time)) {
      messenger.showSnackBar(SnackBar(content: Text('reminders.denied'.tr())));
    }
    bloc.add(LoadSettingsEvent());
  }

  Future<void> _setAppLock(BuildContext context, bool enable) async {
    final bloc = context.read<SettingsBloc>();
    final messenger = ScaffoldMessenger.of(context);
    final lock = getIt<AppLockService>();
    if (enable) {
      final result = await lock.enable('lock.enable_reason'.tr());
      if (result == AppLockResult.unavailable) {
        messenger.showSnackBar(
          SnackBar(content: Text('settings.app_lock_unavailable'.tr())),
        );
      }
    } else {
      await lock.turnOff('lock.disable_reason'.tr());
    }
    bloc.add(LoadSettingsEvent());
  }

  static Future<bool> _confirm(
    BuildContext context,
    String title,
    String body,
  ) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('common.cancel'.tr()),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: MainColors.errorRed),
            child: Text('common.confirm'.tr()),
          ),
        ],
      ),
    );
    return result ?? false;
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            4,
            AppSpacing.lg,
            4,
            AppSpacing.sm,
          ),
          child: Text(
            title.toUpperCase(),
            style: TextStyle(
              fontSize: 12,
              letterSpacing: 0.8,
              fontWeight: FontWeight.w700,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ],
    );
  }
}

/// Read-only import from Apple Health / Health Connect.
class _HealthSection extends StatelessWidget {
  const _HealthSection({required this.health, required this.syncing});

  final HealthOverview health;
  final bool syncing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bloc = context.read<SettingsBloc>();
    final platform = health.platformName;
    final explainer = Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      child: Text(
        'health.settings_explainer'.tr(namedArgs: {'platform': platform}),
        style: TextStyle(
          fontSize: 13,
          height: 1.4,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );

    if (!health.connected) {
      return _Section(
        title: 'health.settings_section'.tr(),
        children: [
          explainer,
          ListTile(
            leading: Icon(Icons.link, color: scheme.primary),
            title: Text('health.connect'.tr(namedArgs: {'platform': platform})),
            subtitle: Text(
              'health.garmin_tip'.tr(namedArgs: {'platform': platform}),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => connectHealth(context),
          ),
        ],
      );
    }

    final lastSync = health.lastSync;
    return _Section(
      title: 'health.settings_section'.tr(),
      children: [
        explainer,
        ListTile(
          leading: const Icon(
            Icons.check_circle,
            color: MainColors.successGreen,
          ),
          title: Text(
            'health.connected_to'.tr(namedArgs: {'platform': platform}),
          ),
          subtitle: Text(
            lastSync == null
                ? 'health.never_synced'.tr()
                : 'health.last_synced'.tr(
                    namedArgs: {
                      'date': Formatters.relativeDate(context, lastSync),
                      'days': '${health.days.where((d) => !d.isEmpty).length}',
                    },
                  ),
          ),
        ),
        // What the last sync found: "workouts up to 30 Nov" tells whether
        // the app or the source (a watch, Strava) stopped.
        if (getIt<HealthRepository>().report case final r?)
          ListTile(
            leading: Icon(
              r.failures.isEmpty
                  ? Icons.fact_check_outlined
                  : Icons.error_outline,
              color: r.failures.isEmpty ? null : MainColors.errorRed,
            ),
            title: Text('health.report_title'.tr()),
            subtitle: Text(
              [
                'health.report_when'.tr(
                  namedArgs: {
                    'date': Formatters.relativeDate(context, r.at),
                    'time': Formatters.time(context, r.at),
                  },
                ),
                if (r.newest.isEmpty)
                  'health.report_nothing'.tr(
                    namedArgs: {
                      'platform': platform,
                      'from': Formatters.relativeDate(context, r.from),
                    },
                  )
                else
                  [
                    for (final k in const [
                      'steps',
                      'workouts',
                      'sleep',
                      'heart',
                    ])
                      if (r.newest[k] case final day?)
                        'health.report_$k'.tr(
                          namedArgs: {
                            'date': Formatters.relativeDate(
                              context,
                              DateTime.parse(day),
                            ),
                          },
                        ),
                  ].join(' · '),
                // The iPhone never says that reading was not allowed: it
                // answers with nothing. So name what came back empty and
                // where to allow it.
                if (r.newest.isNotEmpty && r.missing.isNotEmpty)
                  'health.report_missing'.tr(
                    namedArgs: {
                      'what': andList([
                        for (final k in r.missing) 'health.kind_$k'.tr(),
                      ]),
                      'platform': platform,
                      'how':
                          (isIOSDevice
                                  ? 'health.allow_ios'
                                  : 'health.allow_android')
                              .tr(),
                    },
                  ),
                if (r.failures.isNotEmpty)
                  'health.report_failed'.tr(
                    namedArgs: {'what': r.failures.take(3).join('; ')},
                  ),
              ].join('\n'),
            ),
          ),
        ListTile(
          leading: const Icon(Icons.history),
          title: Text('health.resync'.tr()),
          subtitle: Text('health.resync_body'.tr()),
          onTap: syncing
              ? null
              : () async {
                  bloc.add(SyncHealthEvent(full: true));
                  await bloc.stream.firstWhere(
                    (s) => s is SettingsLoadedState && !s.healthSyncing,
                  );
                  if (context.mounted) refreshAll(context);
                },
        ),
        ListTile(
          leading: const Icon(Icons.sync),
          title: Text('health.sync_now'.tr()),
          trailing: syncing
              ? const SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : null,
          onTap: syncing
              ? null
              : () async {
                  bloc.add(SyncHealthEvent());
                  await bloc.stream.firstWhere(
                    (s) => s is SettingsLoadedState && !s.healthSyncing,
                  );
                  if (context.mounted) refreshAll(context);
                },
        ),
        ListTile(
          leading: const Icon(Icons.tips_and_updates_outlined),
          title: Text('health.permissions_title'.tr()),
          subtitle: Text(
            '${'health.permissions_body'.tr(namedArgs: {'platform': platform})} '
            '${'health.garmin_tip'.tr(namedArgs: {'platform': platform})}',
          ),
        ),
        ListTile(
          leading: const Icon(Icons.link_off, color: MainColors.errorRed),
          title: Text('health.disconnect'.tr()),
          subtitle: Text(
            'health.disconnect_body'.tr(namedArgs: {'platform': platform}),
          ),
          onTap: () async {
            if (await SettingsPage._confirm(
              context,
              'health.disconnect'.tr(),
              'health.disconnect_confirm'.tr(namedArgs: {'platform': platform}),
            )) {
              bloc.add(DisconnectHealthEvent());
              await bloc.stream.firstWhere((s) => s is SettingsLoadedState);
              if (context.mounted) refreshAll(context);
            }
          },
        ),
      ],
    );
  }
}

/// Where reading health data is allowed differs per phone.
bool get isIOSDevice => defaultTargetPlatform == TargetPlatform.iOS;
