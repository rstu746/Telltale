import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/pages/medicines/dose_actions.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/reminder_service.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/bottom_action.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// Saves [m] and sets the reminders again. Shows a note when notifications are off.
Future<void> saveMedicine(BuildContext context, Medicine m) async {
  final repo = getIt<MedicineRepository>();
  await repo.save(m);
  if (getIt.isRegistered<ReminderService>()) {
    final ok = await getIt<ReminderService>().scheduleMedicines(repo.all());
    if (!ok && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('medicines.notifications_off'.tr())),
      );
    }
  }
}

/// The user's medicines: what they take every day and when needed, how it
/// went, and the doses of the last week.
class MedicinesPage extends StatefulWidget {
  const MedicinesPage({super.key});

  @override
  State<MedicinesPage> createState() => _MedicinesPageState();
}

class _MedicinesPageState extends State<MedicinesPage> {
  MedicineRepository get _repo => getIt<MedicineRepository>();

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final now = clock.now();
    final use = {
      for (final u in _repo.use(now.subtract(const Duration(days: 29)), now))
        u.medicine.id: u,
    };
    final all = _repo.all();
    final daily = [
      for (final m in all)
        if (m.isActive && m.kind == MedicineKind.scheduled) m,
    ];
    final needed = [
      for (final m in all)
        if (m.isActive && m.kind == MedicineKind.asNeeded) m,
    ];
    final stopped = [
      for (final m in all)
        if (!m.isActive) m,
    ];
    final recent = _repo
        .dosesIn(now.subtract(const Duration(days: 6)), now)
        .reversed
        .toList();
    final byId = {for (final m in all) m.id: m};
    final locale = context.locale.toString();
    final notMarked = _repo.notMarked(
      now.subtract(const Duration(days: 6)),
      now,
      now: now,
    );
    final rows = <({DateTime at, Dose? dose, PlannedDose? planned})>[
      for (final d in recent) (at: d.at, dose: d, planned: null),
      for (final p in notMarked) (at: p.on(p.day!), dose: null, planned: p),
    ]..sort((a, b) => b.at.compareTo(a.at));
    String since(MedicineUse u) =>
        DateFormat('d MMM', locale).format(u.countedFrom ?? now);
    Widget header(String text) => Padding(
      padding: const EdgeInsets.only(top: AppSpacing.lg, bottom: AppSpacing.xs),
      child: Text(
        text,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: scheme.onSurfaceVariant,
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(title: Text('medicines.title'.tr())),
      // Under the list, not floating over it: it never covers a row.
      bottomNavigationBar: BottomAction(
        icon: Icons.add,
        label: 'medicines.add'.tr(),
        onPressed: () async {
          await showMedicineSheet(context);
          _refresh();
        },
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.sm,
          AppSpacing.md,
          AppSpacing.lg,
        ),
        children: [
          Text(
            'medicines.intro'.tr(),
            style: TextStyle(color: scheme.onSurfaceVariant),
          ),
          MedicineOfferCard(
            margin: const EdgeInsets.only(top: AppSpacing.sm),
            onChanged: _refresh,
          ),
          if (all.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xl),
              child: Text(
                'medicines.none_yet'.tr(),
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16),
              ),
            ),
          if (daily.isNotEmpty) header('medicines.every_day'.tr()),
          for (final m in daily)
            Card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    leading: const Icon(Icons.medication_outlined),
                    title: Text(m.label),
                    subtitle: Text(
                      [
                        m.times.join(', '),
                        if (m.reason.isNotEmpty) m.reason,
                        // Counted from the day it was added, said as what
                        // was marked: not "13 of 41" as if 28 were missed.
                        if (use[m.id] case final u?
                            when u.planned > 0 && u.takenPlanned == 0)
                          'medicines.none_marked'.tr(
                            namedArgs: {'date': since(u)},
                          )
                        else if (use[m.id] case final u? when u.planned > 0)
                          'medicines.taken_of'.tr(
                            namedArgs: {
                              'taken': '${u.takenPlanned}',
                              'planned': '${u.planned}',
                              'date': since(u),
                            },
                          ),
                      ].join('\n'),
                    ),
                    isThreeLine: true,
                    trailing: m.reminders
                        ? Icon(
                            Icons.notifications_active_outlined,
                            color: scheme.primary,
                          )
                        : null,
                    onTap: () async {
                      await showMedicineSheet(context, medicine: m);
                      _refresh();
                    },
                  ),
                ],
              ),
            ),
          if (needed.isNotEmpty) header('medicines.when_needed'.tr()),
          for (final m in needed)
            Card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    leading: const Icon(Icons.medication_liquid_outlined),
                    title: Text(m.label),
                    subtitle: Text(
                      [
                        if (m.reason.isNotEmpty) m.reason,
                        // How often, never as a ratio: it is taken when
                        // needed.
                        switch (use[m.id]) {
                          final u? when u.doses > 0 =>
                            'medicines.needed_days'.plural(
                              u.days,
                              namedArgs: {
                                'times': 'medicines.times_count'.plural(
                                  u.doses,
                                ),
                                'days': '${u.days}',
                              },
                            ),
                          _ => 'medicines.needed'.plural(0),
                        },
                        // The last dose and the 24-hour total, for a
                        // painkiller taken again in the night.
                        ?recentUseText(context, m, now: now),
                      ].join('\n'),
                    ),
                    onTap: () async {
                      await showMedicineSheet(context, medicine: m);
                      _refresh();
                    },
                  ),
                  // Under the text: the name keeps the whole width.
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      0,
                      AppSpacing.md,
                      AppSpacing.sm,
                    ),
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: FilledButton.tonalIcon(
                        onPressed: () =>
                            logDose(context, m, onChanged: _refresh),
                        icon: const Icon(Icons.add),
                        label: Text('medicines.took_one'.tr()),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (all.isNotEmpty) ...[
            header('medicines.recent'.tr()),
            if (recent.isEmpty && notMarked.isEmpty)
              Text(
                'medicines.no_doses'.tr(),
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
            // Taken and not marked, newest first: a planned dose nobody
            // ticked says so plainly, with a way to mark it after all.
            for (final row in rows.take(30))
              if (row.dose case final d?)
                if (byId[d.medicineId] case final m?)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.check, color: scheme.primary),
                    title: Text(m.label),
                    subtitle: Text(
                      DateFormat.MMMEd(locale).add_Hm().format(d.at),
                    ),
                    trailing: TextButton(
                      onPressed: () async {
                        await _repo.undo(d.id);
                        _refresh();
                      },
                      child: Text('medicines.undo'.tr()),
                    ),
                  )
                else
                  const SizedBox.shrink()
              else if (row.planned case final p?)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.radio_button_unchecked,
                    color: scheme.onSurfaceVariant,
                  ),
                  title: Text(p.medicine.label),
                  subtitle: Text(
                    '${DateFormat.MMMEd(locale).add_Hm().format(p.on(p.day!))}'
                    ' · ${'medicines.not_marked'.tr()}',
                  ),
                  trailing: TextButton(
                    onPressed: () async {
                      await _repo.takeLate(p);
                      _refresh();
                    },
                    child: Text('medicines.mark_late'.tr()),
                  ),
                ),
          ],
          if (stopped.isNotEmpty) ...[
            header('medicines.stopped'.tr()),
            for (final m in stopped)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(m.label),
                subtitle: Text(
                  'medicines.stopped_on'.tr(
                    namedArgs: {
                      'date': DateFormat.yMMMd(locale).format(m.stopped!),
                    },
                  ),
                ),
                onTap: () async {
                  await showMedicineSheet(context, medicine: m);
                  _refresh();
                },
              ),
          ],
        ],
      ),
    );
  }
}

/// Adds a medicine (named [name], when offered from the entries), or
/// edits [medicine].
Future<void> showMedicineSheet(
  BuildContext context, {
  Medicine? medicine,
  String? name,
}) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _MedicineSheet(medicine: medicine, name: name),
);

class _MedicineSheet extends StatefulWidget {
  const _MedicineSheet({this.medicine, this.name});

  final Medicine? medicine;
  final String? name;

  @override
  State<_MedicineSheet> createState() => _MedicineSheetState();
}

class _MedicineSheetState extends State<_MedicineSheet> {
  late final _name = TextEditingController(
    text: widget.medicine?.name ?? widget.name,
  );
  late final _dose = TextEditingController(text: widget.medicine?.dose);
  late final _reason = TextEditingController(text: widget.medicine?.reason);
  late MedicineKind _kind = widget.medicine?.kind ?? MedicineKind.scheduled;
  late List<String> _times = [...?widget.medicine?.times];
  late bool _reminders = widget.medicine?.reminders ?? false;

  @override
  void dispose() {
    _name.dispose();
    _dose.dispose();
    _reason.dispose();
    super.dispose();
  }

  static String _fmt(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _addTime() async {
    final t = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 8, minute: 0),
    );
    if (t == null) return;
    setState(() => _times = ({..._times, _fmt(t)}.toList()..sort()));
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) return;
    final m =
        (widget.medicine ??
                Medicine(
                  id: MedicineRepository.newId(),
                  name: name,
                  added: clock.now(),
                ))
            .copyWith(
              name: name,
              dose: _dose.text.trim(),
              kind: _kind,
              times: _kind == MedicineKind.scheduled ? _times : const [],
              reminders:
                  _kind == MedicineKind.scheduled &&
                  _times.isNotEmpty &&
                  _reminders,
              reason: _reason.text.trim(),
            );
    await saveMedicine(context, m);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final existing = widget.medicine;
    return Padding(
      padding: EdgeInsets.only(
        left: AppSpacing.md,
        right: AppSpacing.md,
        top: AppSpacing.md,
        bottom: MediaQuery.viewInsetsOf(context).bottom + AppSpacing.md,
      ),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              (existing == null ? 'medicines.add' : 'medicines.edit').tr(),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _name,
              autofocus: existing == null,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'medicines.name'.tr(),
                hintText: 'medicines.name_hint'.tr(),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _dose,
              decoration: InputDecoration(
                labelText: 'medicines.dose'.tr(),
                hintText: 'medicines.dose_hint'.tr(),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            SegmentedButton<MedicineKind>(
              segments: [
                ButtonSegment(
                  value: MedicineKind.scheduled,
                  label: Text('medicines.every_day'.tr()),
                ),
                ButtonSegment(
                  value: MedicineKind.asNeeded,
                  label: Text('medicines.when_needed'.tr()),
                ),
              ],
              selected: {_kind},
              onSelectionChanged: (s) => setState(() => _kind = s.first),
            ),
            if (_kind == MedicineKind.scheduled) ...[
              const SizedBox(height: AppSpacing.md),
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('medicines.times'.tr()),
                  for (final t in _times)
                    InputChip(
                      label: Text(t),
                      onDeleted: () => setState(() => _times.remove(t)),
                    ),
                  ActionChip(
                    avatar: const Icon(Icons.add, size: 18),
                    label: Text('medicines.add_time'.tr()),
                    onPressed: _addTime,
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('medicines.reminders'.tr()),
                value: _reminders && _times.isNotEmpty,
                onChanged: _times.isEmpty
                    ? null
                    : (v) => setState(() => _reminders = v),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            TextField(
              controller: _reason,
              textCapitalization: TextCapitalization.sentences,
              decoration: InputDecoration(
                labelText: 'medicines.reason'.tr(),
                hintText: 'medicines.reason_hint'.tr(),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),
            FilledButton(
              onPressed: _name.text.trim().isEmpty ? null : _save,
              child: Text('medicines.save'.tr()),
            ),
            if (existing != null && existing.isActive)
              TextButton(
                onPressed: () async {
                  await getIt<MedicineRepository>().stop(existing.id);
                  if (getIt.isRegistered<ReminderService>()) {
                    await getIt<ReminderService>().scheduleMedicines(
                      getIt<MedicineRepository>().all(),
                    );
                  }
                  if (context.mounted) Navigator.of(context).pop();
                },
                child: Text('medicines.stop'.tr()),
              ),
            if (existing != null)
              TextButton(
                style: TextButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                onPressed: () async {
                  await getIt<MedicineRepository>().delete(existing.id);
                  if (getIt.isRegistered<ReminderService>()) {
                    await getIt<ReminderService>().scheduleMedicines(
                      getIt<MedicineRepository>().all(),
                    );
                  }
                  if (context.mounted) Navigator.of(context).pop();
                },
                child: Text('medicines.delete'.tr()),
              ),
          ],
        ),
      ),
    );
  }
}
