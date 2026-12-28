import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/packs/migraine.dart';
import 'package:advice_log/services/packs/packs.dart';
import 'package:advice_log/theme.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The chosen packs on Today: a quick-tap for each (period day, migraine
/// now, a blood pressure reading) and, for migraine, this month's counts.
/// A quick-tap opens the log with the words filled in, so the entry goes
/// through the same receipt as anything typed.
class PackTodayCard extends StatefulWidget {
  const PackTodayCard({super.key});

  @override
  State<PackTodayCard> createState() => _PackTodayCardState();
}

class _PackTodayCardState extends State<PackTodayCard> {
  HeadacheStats? _month;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!Packs.has(PackId.migraine) || !getIt.isRegistered<ChatRepository>()) {
      return;
    }
    final chats = getIt<ChatRepository>();
    final meds = getIt<MedicineRepository>();
    final now = clock.now();
    final stats = HeadacheStats.of(
      entries: await chats.getAllChats(),
      textOf: chats.userWords,
      from: DateTime(now.year, now.month),
      to: Days.start(now),
      doses: meds.doses(),
      medicines: meds.all(),
    );
    if (mounted) setState(() => _month = stats);
  }

  Future<void> _log(String draft) async {
    await openLog(context, draft: draft);
    if (mounted) _load();
  }

  Future<void> _bp() async {
    final draft = await showDialog<String>(
      context: context,
      builder: (_) => const _BloodPressureDialog(),
    );
    if (draft != null && mounted) await _log(draft);
  }

  @override
  Widget build(BuildContext context) {
    final packs = Packs.chosen();
    if (packs.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final m = _month;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'packs.today_title'.tr(),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (m != null) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                'packs.month_line'.tr(
                  namedArgs: {'migraine': '${m.migraineDays.length}'},
                ),
              ),
              Text(
                'packs.month_acute'.tr(
                  namedArgs: {'n': '${m.anyAcuteDays.length}'},
                ),
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              children: [
                if (packs.contains(PackId.migraine))
                  ActionChip(
                    avatar: const Icon(Icons.bolt_outlined, size: 18),
                    label: Text('packs.quick_migraine'.tr()),
                    onPressed: () => _log('packs.draft_migraine'.tr()),
                  ),
                if (packs.contains(PackId.period))
                  ActionChip(
                    avatar: const Icon(Icons.water_drop_outlined, size: 18),
                    label: Text('packs.quick_period'.tr()),
                    onPressed: () => _log('packs.draft_period'.tr()),
                  ),
                if (packs.contains(PackId.bloodPressure))
                  ActionChip(
                    avatar: const Icon(Icons.monitor_heart_outlined, size: 18),
                    label: Text('packs.quick_bp'.tr()),
                    onPressed: _bp,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Upper, lower and an optional pulse; returns the words to log
/// ("Blood pressure 138/86, pulse 72").
class _BloodPressureDialog extends StatefulWidget {
  const _BloodPressureDialog();

  @override
  State<_BloodPressureDialog> createState() => _BloodPressureDialogState();
}

class _BloodPressureDialogState extends State<_BloodPressureDialog> {
  final _upper = TextEditingController();
  final _lower = TextEditingController();
  final _pulse = TextEditingController();

  @override
  void dispose() {
    _upper.dispose();
    _lower.dispose();
    _pulse.dispose();
    super.dispose();
  }

  int? _n(TextEditingController c, int min, int max) {
    final v = int.tryParse(c.text.trim());
    return v == null || v < min || v > max ? null : v;
  }

  @override
  Widget build(BuildContext context) {
    final upper = _n(_upper, 50, 300), lower = _n(_lower, 30, 200);
    final pulse = _n(_pulse, 20, 250);
    Widget field(TextEditingController c, String label) => Expanded(
      child: TextField(
        controller: c,
        keyboardType: TextInputType.number,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        decoration: InputDecoration(labelText: label.tr()),
        onChanged: (_) => setState(() {}),
      ),
    );
    return AlertDialog(
      title: Text('packs.bp_title'.tr()),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              field(_upper, 'packs.bp_upper'),
              const SizedBox(width: AppSpacing.sm),
              field(_lower, 'packs.bp_lower'),
            ],
          ),
          Row(children: [field(_pulse, 'packs.bp_pulse')]),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('packs.cancel'.tr()),
        ),
        FilledButton(
          onPressed: upper == null || lower == null || lower >= upper
              ? null
              : () {
                  final value = '$upper/$lower';
                  Navigator.of(context).pop(
                    pulse == null
                        ? 'packs.draft_bp'.tr(namedArgs: {'value': value})
                        : 'packs.draft_bp_pulse'.tr(
                            namedArgs: {'value': value, 'pulse': '$pulse'},
                          ),
                  );
                },
          child: Text('packs.next'.tr()),
        ),
      ],
    );
  }
}
