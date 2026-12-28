import 'package:advice_log/pages/privacy/privacy_policy_page.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/access.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

/// What a plan includes, most useful first: (translation key, icon).
const List<(String, IconData)> _included = [
  ('journal', Icons.edit_note),
  ('patterns', Icons.timeline),
  ('reports', Icons.description_outlined),
  ('medicines', Icons.medication_outlined),
  ('trackers', Icons.tune),
  ('health', Icons.favorite_outline),
];

/// Opens the plans page; true when the user has access afterwards (a plan
/// or the trial).
Future<bool> showPlus(BuildContext context, {String? reason}) async {
  await Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => PlusPage(reason: reason)));
  return Access.has;
}

/// Before anything new is stored: true with a plan or the trial; otherwise
/// the plans page, then whether that changed it.
Future<bool> ensureCanLog(
  BuildContext context, {
  String reason = 'plans.reason_log',
}) async {
  if (Access.has) return true;
  return showPlus(context, reason: reason);
}

/// "Trial: 12 days left", "Yearly plan", "Trial ended on 4 Jan".
String planStatus(PlusService plus, {String? locale}) {
  final date = DateFormat.yMMMd(locale);
  if (plus.testerPlus) return 'plans.status_tester'.tr();
  if (plus.hasPlan) {
    return (plus.plan == PlusPlan.lifetime
            ? 'plans.status_lifetime'
            : 'plans.status_yearly')
        .tr();
  }
  if (plus.inTrial) {
    final left = PlusService.trialDays - (plus.trialDay ?? 1) + 1;
    return 'plans.status_trial'.tr(
      namedArgs: {'left': '$left', 'date': date.format(plus.trialEnds!)},
    );
  }
  if (plus.trialOver) {
    return 'plans.status_ended'.tr(
      namedArgs: {'date': date.format(plus.trialEnds!)},
    );
  }
  return 'plans.status_none'.tr();
}

/// The trial, the two plans with their prices from the App Store, what
/// stays available without a plan, restore, and the links Apple asks for.
/// No blur, no badges, nothing about AI.
class PlusPage extends StatefulWidget {
  const PlusPage({super.key, this.reason});

  /// What the user tried ("plans.reason_log"), shown at the top.
  final String? reason;

  @override
  State<PlusPage> createState() => _PlusPageState();
}

class _PlusPageState extends State<PlusPage> {
  PlusService get _plus => getIt<PlusService>();
  late Future<List<PlusOffer>> _offers = _plus.offers();
  PlusPlan _chosen = PlusPlan.yearly;
  bool _busy = false;

  static final Uri _terms = Uri.parse(
    'https://www.apple.com/legal/internet-services/itunes/dev/stdeula/',
  );
  static final Uri _manage = Uri.parse(
    'https://apps.apple.com/account/subscriptions',
  );

  Future<void> _run(Future<PlusOutcome> Function() action) async {
    setState(() => _busy = true);
    var outcome = PlusOutcome.failed;
    try {
      outcome = await action();
    } catch (e) {
      debugPrint('Plans: $e');
    } finally {
      // Whatever happened, the buttons work again.
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    final message = switch (outcome) {
      PlusOutcome.purchased => 'plans.thanks',
      PlusOutcome.restored => 'plus.restored',
      PlusOutcome.pending => 'plus.pending',
      PlusOutcome.failed => 'plus.failed',
      PlusOutcome.cancelled => null,
    };
    if (message != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message.tr())));
    }
    if (_plus.hasAccess && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 13);
    final locale = context.locale.toString();
    return Scaffold(
      appBar: AppBar(title: Text('plans.title'.tr())),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          children: [
            if (widget.reason != null)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.md),
                child: Text(
                  widget.reason!.tr(),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            if (_plus.testBuild)
              Card(
                child: SwitchListTile(
                  secondary: Icon(
                    Icons.science_outlined,
                    color: scheme.primary,
                  ),
                  title: Text('plans.tester_title'.tr()),
                  subtitle: Text('plans.tester_body'.tr()),
                  value: _plus.testerPlus,
                  onChanged: (on) async {
                    await _plus.setTesterPlus(on);
                    if (mounted) setState(() {});
                  },
                ),
              ),
            // Where the user stands: trial, plan, or neither.
            Card(
              child: ListTile(
                leading: Icon(
                  _plus.hasAccess
                      ? Icons.verified
                      : Icons.workspace_premium_outlined,
                  color: scheme.primary,
                ),
                title: Text(planStatus(_plus, locale: locale)),
                subtitle: _plus.plan == PlusPlan.yearly
                    ? Text('plans.yearly_manage'.tr())
                    : null,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              'plans.tagline'.tr(),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.xs),
            for (final (key, icon) in _included)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(icon, color: scheme.primary),
                title: Text('plans.included.$key.title'.tr()),
                subtitle: Text('plans.included.$key.body'.tr()),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.md),
              child: Text('plans.always'.tr(), style: muted),
            ),
            if (!_plus.hasPlan)
              FutureBuilder<List<PlusOffer>>(
                future: _offers,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return const Padding(
                      padding: EdgeInsets.all(AppSpacing.lg),
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  return _offersView(context, snap.data ?? const []);
                },
              ),
            const SizedBox(height: AppSpacing.md),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: AppSpacing.sm,
              children: [
                TextButton(
                  onPressed: _busy ? null : () => _run(_plus.restore),
                  child: Text('plus.restore'.tr()),
                ),
                TextButton(
                  onPressed: () =>
                      launchUrl(_manage, mode: LaunchMode.externalApplication),
                  child: Text('plus.manage'.tr()),
                ),
                TextButton(
                  onPressed: () =>
                      launchUrl(_terms, mode: LaunchMode.externalApplication),
                  child: Text('plus.terms'.tr()),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const PrivacyPolicyPage(),
                    ),
                  ),
                  child: Text('plus.privacy'.tr()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _offersView(BuildContext context, List<PlusOffer> all) {
    final scheme = Theme.of(context).colorScheme;
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 13);
    final trial = all.where((o) => o.plan == PlusPlan.trial).firstOrNull;
    final plans = [
      for (final p in PlusPlan.sold)
        if (all.where((o) => o.plan == p).firstOrNull case final o?) o,
    ];
    if (plans.isEmpty && trial == null) {
      return Card(
        child: ListTile(
          leading: const Icon(Icons.storefront_outlined),
          title: Text('plans.unavailable'.tr()),
          subtitle: Text('plus.unavailable_body'.tr()),
          trailing: IconButton(
            tooltip: 'plus.retry'.tr(),
            icon: const Icon(Icons.refresh),
            onPressed: () => setState(() => _offers = _plus.offers()),
          ),
        ),
      );
    }
    final yearly = plans.where((o) => o.plan == PlusPlan.yearly).firstOrNull;
    final lifetime = plans
        .where((o) => o.plan == PlusPlan.lifetime)
        .firstOrNull;
    final chosen =
        plans.where((o) => o.plan == _chosen).firstOrNull ?? plans.firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The trial first, for whoever hasn't taken it.
        if (trial != null && _plus.trialStarted == null) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'plans.trial_title'.tr(
                      namedArgs: {'days': '${PlusService.trialDays}'},
                    ),
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text('plans.trial_body'.tr()),
                  const SizedBox(height: AppSpacing.sm),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: _busy
                        ? null
                        : () => _run(() => _plus.buy(trial)),
                    child: Text('plans.start_trial'.tr()),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        if (yearly != null && lifetime != null)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Text(
              'plans.price_line'.tr(
                namedArgs: {'yearly': yearly.price, 'lifetime': lifetime.price},
              ),
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        for (final o in plans)
          _OfferCard(
            offer: o,
            selected: o.plan == chosen?.plan,
            onTap: () => setState(() => _chosen = o.plan),
          ),
        if (chosen != null) ...[
          const SizedBox(height: AppSpacing.sm),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: _busy ? null : () => _run(() => _plus.buy(chosen)),
            child: Text(
              (chosen.plan == PlusPlan.lifetime
                      ? 'plans.buy_lifetime'
                      : 'plans.buy_yearly')
                  .tr(),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            (chosen.plan == PlusPlan.lifetime
                    ? 'plans.lifetime_terms'
                    : 'plans.yearly_terms')
                .tr(namedArgs: {'price': chosen.price}),
            style: muted,
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }
}

class _OfferCard extends StatelessWidget {
  const _OfferCard({
    required this.offer,
    required this.selected,
    required this.onTap,
  });

  final PlusOffer offer;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final plan = offer.plan;
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected ? scheme.primary : scheme.outlineVariant,
          width: selected ? 2 : 1,
        ),
      ),
      child: ListTile(
        onTap: onTap,
        leading: Icon(
          selected ? Icons.radio_button_checked : Icons.radio_button_off,
          color: selected ? scheme.primary : null,
        ),
        title: Text('plans.plan_${plan.name}'.tr()),
        subtitle: Text('plans.plan_${plan.name}_body'.tr()),
        trailing: Text(
          offer.price,
          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
        ),
      ),
    );
  }
}

/// Under the composer when the trial has ended and nothing new can be
/// stored. What was typed stays in the field; nothing is lost.
class PlanNeededCard extends StatelessWidget {
  const PlanNeededCard({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final started =
        !getIt.isRegistered<PlusService>() ||
        getIt<PlusService>().trialStarted != null;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        0,
      ),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text((started ? 'plans.log_ended' : 'plans.log_no_trial').tr()),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              onPressed: () => showPlus(context),
              child: Text(
                (started ? 'plans.see_plans' : 'plans.start_trial').tr(),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
