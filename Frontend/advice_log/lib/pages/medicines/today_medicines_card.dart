import 'package:advice_log/widgets/chip_label.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/pages/medicines/dose_actions.dart';
import 'package:advice_log/pages/medicines/medicines_page.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/theme.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Today: the planned doses with one tap to mark them taken, and a button
/// per when-needed medicine. Hidden without medicines.
class TodayMedicinesCard extends StatefulWidget {
  const TodayMedicinesCard({super.key});

  @override
  State<TodayMedicinesCard> createState() => _TodayMedicinesCardState();
}

class _TodayMedicinesCardState extends State<TodayMedicinesCard> {
  MedicineRepository get _repo => getIt<MedicineRepository>();

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!getIt.isRegistered<MedicineRepository>()) {
      return const SizedBox.shrink();
    }
    final active = _repo.active;
    // A medicine the user wrote about but has not added: offered once.
    if (active.isEmpty) {
      return MedicineOfferCard(
        margin: const EdgeInsets.only(bottom: AppSpacing.md),
        onChanged: _refresh,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final now = clock.now();
    final planned = _repo.planned();
    final needed = [
      for (final m in active)
        if (m.kind == MedicineKind.asNeeded) m,
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.md),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.medication_outlined, color: scheme.primary),
                  const SizedBox(width: AppSpacing.sm),
                  // At large text the button goes under the title
                  // instead of breaking it mid-word.
                  Expanded(
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'medicines.today'.tr(),
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        TextButton(
                          onPressed: () async {
                            await Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const MedicinesPage(),
                              ),
                            );
                            _refresh();
                          },
                          child: Text('medicines.manage'.tr()),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              for (final p in planned)
                _PlannedRow(
                  dose: p,
                  late: p.taken == null && p.on(now).isBefore(now),
                  notMarked: p.notMarked(now),
                  onTake: () => logDose(
                    context,
                    p.medicine,
                    slot: p.slot,
                    onChanged: _refresh,
                  ),
                  onUndo: () async {
                    await _repo.undo(p.taken!.id);
                    _refresh();
                  },
                ),
              if (needed.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.sm),
                Wrap(
                  spacing: AppSpacing.sm,
                  runSpacing: 4,
                  children: [
                    for (final m in needed)
                      // Not an ActionChip: a long name wraps at large
                      // text and a chip cuts it off (see IconChipButton).
                      IconChipButton(
                        icon: Icons.add,
                        text: m.label,
                        onPressed: () =>
                            logDose(context, m, onChanged: _refresh),
                      ),
                  ],
                ),
                // When the last one was, and how many in 24 hours: for a
                // painkiller taken again in the night.
                for (final m in needed)
                  if (recentUseText(context, m, now: now) case final line?)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '${m.name}: $line',
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
              ],
              MedicineOfferCard(
                margin: const EdgeInsets.only(top: AppSpacing.sm),
                onChanged: _refresh,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlannedRow extends StatelessWidget {
  const _PlannedRow({
    required this.dose,
    required this.late,
    required this.notMarked,
    required this.onTake,
    required this.onUndo,
  });

  final PlannedDose dose;
  final bool late;

  /// Past its window and still not marked: "Not marked", plainly.
  final bool notMarked;
  final VoidCallback onTake;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final taken = dose.taken != null;
    final time = Text(
      dose.slot,
      style: TextStyle(
        fontWeight: FontWeight.w600,
        color: scheme.onSurfaceVariant,
      ),
    );
    // One word for the button and the state: "Ingenomen", then
    // "Ingenomen om 08:10" (tap to undo).
    final Widget button = taken
        ? TextButton.icon(
            onPressed: onUndo,
            icon: Icon(Icons.check_circle, color: scheme.primary),
            label: Text(
              'medicines.taken_at'.tr(
                namedArgs: {
                  'time': DateFormat.Hm(
                    context.locale.toString(),
                  ).format(dose.taken!.at),
                },
              ),
            ),
          )
        : FilledButton.tonal(
            onPressed: onTake,
            child: Text('medicines.take'.tr()),
          );
    final details = [
      Text(dose.medicine.label),
      if (!taken && (late || notMarked))
        Text(
          (notMarked ? 'medicines.not_marked' : 'medicines.missed').tr(),
          style: TextStyle(fontSize: 13, color: scheme.tertiary),
        ),
    ];
    // Large text: time, name and button under each other, so nothing
    // breaks mid-word ("Amlodipin-e").
    if (MediaQuery.textScalerOf(context).scale(10) > 15) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            time,
            ...details,
            Align(alignment: AlignmentDirectional.centerEnd, child: button),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(52),
            child: time,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: details,
            ),
          ),
          button,
        ],
      ),
    );
  }
}
