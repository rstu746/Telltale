import 'package:advice_log/pages/plus/plus_page.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/plan_moments.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// The one place on Today that talks about plans: the trial offer, the
/// day-25 summary, the appointment reminder, the end of the trial (once),
/// then a single quiet line. Nothing with a plan. Self-contained, so it can
/// sit anywhere on Today.
///
/// Two of them on Home: the cards at the top, and with [lines] the quiet
/// lines (the trial offer and the line after the trial) under the cards,
/// so an offer never comes before the user's own entry. The trial offer
/// only in the first week, once a day, with a × that is remembered
/// ([PlanMoments.offerNow]).
class PlanNotice extends StatefulWidget {
  const PlanNotice({super.key, this.lines = false});

  /// The quiet lines only; without, the cards only.
  final bool lines;

  @override
  State<PlanNotice> createState() => _PlanNoticeState();
}

class _PlanNoticeState extends State<PlanNotice> {
  Future<TrialSummary>? _summary;

  Future<void> _closeOffer() async {
    await PlanMoments.closeOffer();
    if (mounted) setState(() {});
  }

  PlusService? get _plus =>
      getIt.isRegistered<PlusService>() ? getIt<PlusService>() : null;

  Future<void> _plans(PlanMoment moment) async {
    await PlanMoments.dismiss(moment);
    if (!mounted) return;
    await showPlus(context);
    if (mounted) setState(() {});
  }

  Future<void> _notNow(PlanMoment moment) async {
    await PlanMoments.dismiss(moment);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final plus = _plus;
    if (plus == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: plus,
      builder: (context, _) {
        final moment = PlanMoments.due(plus);
        if (moment == null) return const SizedBox.shrink();
        final line =
            moment == PlanMoment.startTrial || moment == PlanMoment.quietLine;
        if (line != widget.lines) return const SizedBox.shrink();
        final locale = context.locale.toString();
        return switch (moment) {
          PlanMoment.startTrial => _QuietLine(
            text: 'plans.today_start'.tr(
              namedArgs: {'days': '${PlusService.trialDays}'},
            ),
            action: 'plans.start_trial'.tr(),
            onTap: () => _plans(moment),
            onClose: _closeOffer,
          ),
          PlanMoment.quietLine => _QuietLine(
            text: 'plans.today_quiet'.tr(),
            action: 'plans.see_plans'.tr(),
            onTap: () => _plans(moment),
          ),
          PlanMoment.trialSummary => FutureBuilder<TrialSummary>(
            future: _summary ??= PlanMoments.summary(plus),
            builder: (context, snap) {
              final s = snap.data;
              if (s == null) return const SizedBox.shrink();
              return _NoticeCard(
                title: 'plans.summary_title'.tr(),
                body: [
                  'plans.summary_counts'.tr(
                    namedArgs: {
                      'entries': plural('plans.n_entries', s.entries),
                      'patterns': plural('plans.n_patterns', s.patterns),
                      'reports': plural('plans.n_reports', s.reports),
                    },
                  ),
                  'plans.summary_ends'.tr(
                    namedArgs: {
                      'date': DateFormat.MMMMd(locale).format(plus.trialEnds!),
                    },
                  ),
                ].join(' '),
                primary: 'plans.see_plans'.tr(),
                onPrimary: () => _plans(moment),
                onNotNow: () => _notNow(moment),
              );
            },
          ),
          PlanMoment.appointment => _NoticeCard(
            title: 'plans.appointment_title'.tr(
              namedArgs: {
                'day': DateFormat.EEEE(
                  locale,
                ).format(PlanMoments.nextAppointment!),
              },
            ),
            body: plus.hasAccess
                ? 'plans.appointment_body'.tr()
                : 'plans.appointment_body_ended'.tr(),
            primary: 'plans.open_report'.tr(),
            onPrimary: () async {
              await PlanMoments.dismiss(moment);
              if (!context.mounted) return;
              await Navigator.of(context).pushNamed(Routes.report.path);
              if (mounted) setState(() {});
            },
            onNotNow: () => _notNow(moment),
          ),
          PlanMoment.trialEnded => _NoticeCard(
            title: 'plans.ended_title'.tr(),
            body: 'plans.ended_body'.tr(),
            primary: 'plans.see_plans'.tr(),
            onPrimary: () => _plans(moment),
            onNotNow: () => _notNow(moment),
          ),
        };
      },
    );
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({
    required this.title,
    required this.body,
    required this.primary,
    required this.onPrimary,
    required this.onNotNow,
  });

  final String title;
  final String body;
  final String primary;
  final VoidCallback onPrimary;
  final VoidCallback onNotNow;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(body),
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                FilledButton(onPressed: onPrimary, child: Text(primary)),
                TextButton(
                  onPressed: onNotNow,
                  child: Text('plans.not_now'.tr()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One line and a text button: no card, no colour, no badge. With
/// [onClose], a small × that puts it away.
class _QuietLine extends StatelessWidget {
  const _QuietLine({
    required this.text,
    required this.action,
    required this.onTap,
    this.onClose,
  });

  final String text;
  final String action;
  final VoidCallback onTap;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: AppSpacing.xs,
              children: [
                Text(text, style: TextStyle(color: scheme.onSurfaceVariant)),
                TextButton(onPressed: onTap, child: Text(action)),
              ],
            ),
          ),
          if (onClose != null)
            IconButton(
              key: const Key('plan_line_close'),
              onPressed: onClose,
              tooltip: 'common.close'.tr(),
              icon: Icon(Icons.close, size: 18, color: scheme.onSurfaceVariant),
            ),
        ],
      ),
    );
  }
}
