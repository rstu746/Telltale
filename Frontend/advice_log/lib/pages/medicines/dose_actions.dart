import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/pages/medicines/medicines_page.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/medicine_mentions.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// "Last: 14:20" for a when-needed medicine, or null when it was never
/// taken. Only what was logged: no counting against a daily limit.
String? recentUseText(BuildContext context, Medicine m, {DateTime? now}) {
  if (!getIt.isRegistered<MedicineRepository>()) return null;
  final at = now ?? clock.now();
  final r = getIt<MedicineRepository>().recentUse(m, now: at);
  if (r == null) return null;
  final locale = context.locale.toString();
  final sameDay =
      r.last.year == at.year &&
      r.last.month == at.month &&
      r.last.day == at.day;
  final time = sameDay
      ? DateFormat.Hm(locale).format(r.last)
      : DateFormat.MMMEd(locale).add_Hm().format(r.last);
  return 'medicines.last_dose'.tr(namedArgs: {'time': time});
}

/// A card that offers to add a medicine the user wrote about but has not
/// added ("You mentioned metformin. Add it to your medicines?"), once:
/// "Add" or "No thanks" and it is not offered again. Nothing when there
/// is nothing to offer.
class MedicineOfferCard extends StatefulWidget {
  const MedicineOfferCard({super.key, this.onChanged, this.margin});

  final VoidCallback? onChanged;
  final EdgeInsetsGeometry? margin;

  @override
  State<MedicineOfferCard> createState() => _MedicineOfferCardState();
}

class _MedicineOfferCardState extends State<MedicineOfferCard> {
  @override
  Widget build(BuildContext context) {
    if (!getIt.isRegistered<MedicineRepository>()) {
      return const SizedBox.shrink();
    }
    final String? name;
    try {
      name = MedicineMentions.next(getIt<MedicineRepository>().all());
    } catch (_) {
      return const SizedBox.shrink();
    }
    if (name == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    Future<void> done() async {
      await MedicineMentions.markDone(name!);
      if (mounted) setState(() {});
      widget.onChanged?.call();
    }

    return Card(
      margin: widget.margin,
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.medication_outlined, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'medicines.offer'.tr(namedArgs: {'name': name}),
                    style: TextStyle(color: scheme.onSecondaryContainer),
                  ),
                ),
              ],
            ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: done,
                  child: Text('medicines.offer_no'.tr()),
                ),
                FilledButton.tonal(
                  onPressed: () async {
                    await MedicineMentions.markDone(name!);
                    if (!context.mounted) return;
                    await showMedicineSheet(context, name: name);
                    if (mounted) setState(() {});
                    widget.onChanged?.call();
                  },
                  child: Text('medicines.offer_add'.tr()),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Marks a dose of [m] as taken now (for the planned [slot]) and offers to
/// undo it.
Future<void> logDose(
  BuildContext context,
  Medicine m, {
  String? slot,
  VoidCallback? onChanged,
}) async {
  final repo = getIt<MedicineRepository>();
  final dose = await repo.take(m, slot: slot);
  onChanged?.call();
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          'medicines.logged'.tr(
            namedArgs: {
              'name': m.name,
              'time': DateFormat.Hm(context.locale.toString()).format(dose.at),
            },
          ),
        ),
        action: SnackBarAction(
          label: 'medicines.undo'.tr(),
          onPressed: () async {
            await repo.undo(dose.id);
            onChanged?.call();
          },
        ),
      ),
    );
}
