import 'package:advice_log/models/chat.dart';
import 'package:advice_log/pages/appointment/appointment_prep_page.dart';
import 'package:advice_log/pages/home/bloc/home_bloc.dart';
import 'package:advice_log/pages/reports/specialist_report_page.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:advice_log/services/visits.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/soft_card.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// Doctor: the next appointment as a ticket, a preview of the report with
/// one button to share it, my questions, and what the doctor said.
class DoctorPage extends StatefulWidget {
  const DoctorPage({super.key});

  @override
  State<DoctorPage> createState() => _DoctorPageState();
}

class _DoctorPageState extends State<DoctorPage> {
  Future<_Preview>? _preview;

  @override
  void initState() {
    super.initState();
    _preview = _Preview.load();
  }

  void _refresh() {
    if (!mounted) return;
    setState(() {
      _preview = _Preview.load();
    });
  }

  Future<void> _pickNext() async {
    final now = clock.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: Visits.next ?? now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 2),
    );
    if (picked == null) return;
    await Visits.setNext(picked);
    if (mounted) setState(() {});
  }

  Future<void> _addNote() async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => const _NoteDialog(),
    );
    if (text == null || text.trim().isEmpty) return;
    await Visits.addNote(text);
    if (!mounted) return;
    _refresh();
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('shell.note_saved'.tr())));
  }

  Future<void> _openReport() async {
    await Navigator.of(context).pushNamed(Routes.report.path);
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return BlocListener<HomeBloc, HomeState>(
      // A new entry or follow-up changes the preview.
      listener: (_, _) => _refresh(),
      child: Scaffold(
        appBar: AppBar(title: Text('doctor.title'.tr())),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.xs,
            AppSpacing.md,
            120,
          ),
          children: [
            _Ticket(
              onPick: _pickNext,
              onClear: () async {
                await Visits.setNext(null);
                if (mounted) setState(() {});
              },
            ),
            const SizedBox(height: AppSpacing.md),
            FutureBuilder<_Preview>(
              future: _preview,
              builder: (context, snap) =>
                  _ReportPreview(preview: snap.data, onOpen: _openReport),
            ),
            const SizedBox(height: AppSpacing.md),
            FilledButton.icon(
              key: const Key('share_report'),
              onPressed: _openReport,
              icon: const Icon(Icons.ios_share),
              label: Text('doctor.share'.tr()),
            ),
            const SizedBox(height: AppSpacing.lg - 4),
            _QuestionsRow(onClosed: _refresh),
            const SizedBox(height: AppSpacing.sm + 4),
            _AfterVisit(onAdd: _addNote, onChanged: _refresh),
            const SizedBox(height: AppSpacing.sm + 4),
            const SpecialistReportsCard(),
          ],
        ),
      ),
    );
  }
}

/// The next appointment as a ticket, with the period the report covers.
class _Ticket extends StatelessWidget {
  const _Ticket({required this.onPick, required this.onClear});

  final VoidCallback onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final locale = context.locale.toString();
    final next = Visits.next;
    final last = Visits.lastVisit;
    final dark = Theme.of(context).brightness == Brightness.dark;
    const fg = Colors.white;
    final from = last ?? Days.add(Days.start(clock.now()), -29);
    final period = last == null
        ? 'shell.since_default'.tr()
        : 'shell.since_last'.tr(
            namedArgs: {'date': DateFormat.yMMMd(locale).format(from)},
          );
    final days = next == null ? null : Days.between(clock.now(), next);
    return SoftCard(
      padding: EdgeInsets.zero,
      gradient: LinearGradient(
        colors: dark
            ? const [Color(0xFF0E5A50), Color(0xFF1E3D6E)]
            : const [Color(0xFF0F8A78), Color(0xFF3B6FD8)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg - 4,
              AppSpacing.lg - 4,
              AppSpacing.md,
              AppSpacing.md,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'shell.next_visit'.tr(),
                        style: TextStyle(
                          color: fg.withValues(alpha: 0.85),
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        next == null
                            ? 'shell.next_none'.tr()
                            : DateFormat('EEEE d MMMM', locale).format(next),
                        style: TextStyle(
                          color: fg,
                          fontSize: next == null ? 17 : 22,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      if (days != null && days >= 0) ...[
                        const SizedBox(height: 2),
                        Text(
                          days == 0
                              ? 'doctor.today'.tr()
                              : 'doctor.in_days'.plural(
                                  days,
                                  namedArgs: {'n': '$days'},
                                ),
                          style: TextStyle(color: fg.withValues(alpha: 0.85)),
                        ),
                      ],
                    ],
                  ),
                ),
                // Only decoration: at large text the words get its room.
                if (MediaQuery.textScalerOf(context).scale(10) <= 13)
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: fg.withValues(alpha: 0.18),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.event_outlined, color: fg),
                  ),
              ],
            ),
          ),
          // The tear line of the ticket.
          Row(
            children: [
              _Notch(left: true, dark: dark),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, c) => Row(
                    children: [
                      for (var i = 0; i < c.maxWidth ~/ 10; i++)
                        Container(
                          width: 5,
                          height: 1.5,
                          margin: const EdgeInsets.only(right: 5),
                          color: fg.withValues(alpha: 0.45),
                        ),
                    ],
                  ),
                ),
              ),
              _Notch(left: false, dark: dark),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg - 4,
              AppSpacing.sm,
              AppSpacing.sm,
              AppSpacing.sm,
            ),
            // At large text the button goes under the words instead of
            // squeezing them into a narrow column.
            child: _PeriodRow(
              stacked: MediaQuery.textScalerOf(context).scale(10) > 13,
              words: Text(
                period,
                style: TextStyle(
                  color: fg.withValues(alpha: 0.9),
                  fontSize: 13,
                ),
              ),
              buttons: [
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: fg),
                  onPressed: onPick,
                  child: Text(
                    (next == null ? 'shell.next_set' : 'shell.next_change')
                        .tr(),
                  ),
                ),
                if (next != null)
                  IconButton(
                    tooltip: 'shell.next_clear'.tr(),
                    color: fg,
                    onPressed: onClear,
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The period the report covers, with its buttons beside or under it.
class _PeriodRow extends StatelessWidget {
  const _PeriodRow({
    required this.stacked,
    required this.words,
    required this.buttons,
  });

  final bool stacked;
  final Widget words;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) => stacked
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            words,
            Row(mainAxisAlignment: MainAxisAlignment.end, children: buttons),
          ],
        )
      : Row(
          children: [
            Expanded(child: words),
            ...buttons,
          ],
        );
}

class _Notch extends StatelessWidget {
  const _Notch({required this.left, required this.dark});

  final bool left;
  final bool dark;

  @override
  Widget build(BuildContext context) => Container(
    width: 10,
    height: 20,
    decoration: BoxDecoration(
      color: Theme.of(context).scaffoldBackgroundColor,
      borderRadius: left
          ? const BorderRadius.horizontal(right: Radius.circular(10))
          : const BorderRadius.horizontal(left: Radius.circular(10)),
    ),
  );
}

/// What the report holds, in three rows, without tallies.
class _Preview {
  const _Preview({
    required this.newNames,
    required this.stillNames,
    required this.quietNames,
    required this.medicines,
    required this.readings,
  });

  final List<String> newNames;
  final List<String> stillNames;
  final List<String> quietNames;
  final List<String> medicines;
  final List<String> readings;

  static Future<_Preview> load() async {
    if (!getIt.isRegistered<ChatRepository>()) {
      return const _Preview(
        newNames: [],
        stillNames: [],
        quietNames: [],
        medicines: [],
        readings: [],
      );
    }
    final repo = getIt<ChatRepository>();
    final chats = await repo.getAllChats();
    final now = clock.now();
    final from = Visits.lastVisit ?? Days.add(Days.start(now), -29);
    final length = Days.between(from, now) + 1;
    final before = Days.add(Days.start(from), -length);
    SymptomLog log(DateTime a, DateTime b) => SymptomLog(
      chats,
      from: a,
      to: b,
      textOf: repo.userWords,
      alarmed: repo.isAlarm,
    );
    final current = log(from, now).complaints;
    final earlier = {
      for (final c in log(before, Days.add(from, -1)).complaints) c.key,
    };
    final currentKeys = {for (final c in current) c.key};
    final inPeriod = [
      for (final Chat c in chats)
        if (!c.createdAt.isBefore(Days.start(from))) c,
    ];
    final meds = getIt.isRegistered<MedicineRepository>()
        ? [for (final m in getIt<MedicineRepository>().active) m.name]
        : const <String>[];
    final readingKinds = {
      for (final r in repo.readingsIn(inPeriod)) 'readings.kind_${r.kind.name}',
    };
    return _Preview(
      newNames: [
        for (final c in current)
          if (!earlier.contains(c.key)) c.label,
      ],
      stillNames: [
        for (final c in current)
          if (earlier.contains(c.key)) c.label,
      ],
      quietNames: [
        for (final c in log(before, Days.add(from, -1)).complaints)
          if (!currentKeys.contains(c.key)) c.label,
      ],
      medicines: meds,
      readings: [for (final k in readingKinds) k.tr()],
    );
  }
}

class _ReportPreview extends StatelessWidget {
  const _ReportPreview({required this.preview, required this.onOpen});

  final _Preview? preview;
  final VoidCallback onOpen;

  static String _names(List<String> names) => names.take(3).join(', ');

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final p = preview;
    final changed = p == null
        ? '…'
        : [
            if (p.newNames.isNotEmpty)
              'doctor.changed_new'.tr(namedArgs: {'names': _names(p.newNames)}),
            if (p.stillNames.isNotEmpty)
              'doctor.changed_still'.tr(
                namedArgs: {'names': _names(p.stillNames)},
              ),
            if (p.quietNames.isNotEmpty)
              'doctor.changed_quiet'.tr(
                namedArgs: {'names': _names(p.quietNames)},
              ),
          ].join('\n');
    final meds = p == null
        ? '…'
        : [...p.medicines.take(3), ...p.readings].join(', ');
    return SoftCard(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md + 2,
        AppSpacing.md + 2,
        AppSpacing.md + 2,
        AppSpacing.sm,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.description_outlined, color: scheme.primary),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'doctor.preview_title'.tr(),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          BlocBuilder<HomeBloc, HomeState>(
            builder: (context, state) {
              final noticed = state is HomeInitializedState
                  ? state.noticed
                  : null;
              final items = [
                for (final i in noticed?.items ?? const [])
                  if (i.inReport) i,
              ];
              return _PreviewRow(
                icon: Icons.auto_awesome_outlined,
                topic: items.firstOrNull?.topic ?? TopicColor.calm,
                title: 'doctor.row_patterns'.tr(),
                body: items.isEmpty
                    ? 'doctor.patterns_none'.tr()
                    : items.take(2).map((i) => i.sentence).join('\n'),
                onTap: onOpen,
              );
            },
          ),
          _PreviewRow(
            icon: Icons.swap_vert_rounded,
            topic: TopicColor.pain,
            title: 'doctor.row_changed'.tr(),
            body: changed.isEmpty ? 'doctor.changed_none'.tr() : changed,
            onTap: onOpen,
          ),
          _PreviewRow(
            icon: Icons.medication_outlined,
            topic: TopicColor.drink,
            title: 'doctor.row_meds'.tr(),
            body: meds.isEmpty ? 'doctor.meds_none'.tr() : meds,
            onTap: onOpen,
            last: true,
          ),
        ],
      ),
    );
  }
}

class _PreviewRow extends StatelessWidget {
  const _PreviewRow({
    required this.icon,
    required this.topic,
    required this.title,
    required this.body,
    required this.onTap,
    this.last = false,
  });

  final IconData icon;
  final TopicColor topic;
  final String title;
  final String body;
  final VoidCallback onTap;
  final bool last;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm + 4),
        decoration: BoxDecoration(
          border: last
              ? null
              : Border(
                  bottom: BorderSide(
                    color: scheme.outlineVariant.withValues(alpha: 0.5),
                  ),
                ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: topic.wash(context),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, size: 20, color: topic.of(context)),
            ),
            const SizedBox(width: AppSpacing.md - 4),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    body,
                    style: TextStyle(
                      color: scheme.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

/// "My questions": the appointment prep.
class _QuestionsRow extends StatelessWidget {
  const _QuestionsRow({required this.onClosed});

  final VoidCallback onClosed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final points = AppointmentPreps.load()?.points.length ?? 0;
    return SoftCard(
      padding: EdgeInsets.zero,
      child: ListTile(
        minTileHeight: 64,
        leading: Icon(Icons.checklist_rtl, color: scheme.primary),
        title: Text(
          'doctor.my_questions'.tr(),
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          points == 0 ? 'prep.cta_body'.tr() : 'prep.cta_points'.plural(points),
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () async {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const AppointmentPrepPage(),
            ),
          );
          onClosed();
        },
      ),
    );
  }
}

/// "After the visit: what did they say?" and the notes so far.
class _AfterVisit extends StatelessWidget {
  const _AfterVisit({required this.onAdd, required this.onChanged});

  final VoidCallback onAdd;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final locale = context.locale.toString();
    final notes = Visits.notes;
    final muted = TextStyle(color: scheme.onSurfaceVariant, fontSize: 13);
    return SoftCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.record_voice_over_outlined, color: scheme.primary),
              const SizedBox(width: AppSpacing.md - 4),
              Expanded(
                child: Text(
                  'doctor.after_visit'.tr(),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text('shell.doctor_said_body'.tr(), style: muted),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add),
            label: Text('shell.add_note'.tr()),
          ),
          for (final n in notes.take(3)) ...[
            const Divider(height: AppSpacing.lg),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        DateFormat.yMMMd(locale).format(n.day),
                        style: muted,
                      ),
                      const SizedBox(height: 2),
                      Text(n.text),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'common.delete'.tr(),
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () async {
                    await Visits.removeNote(n);
                    onChanged();
                  },
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog();

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('shell.doctor_said'.tr()),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('shell.note_hint_body'.tr()),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _text,
            autofocus: true,
            minLines: 3,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              hintText: 'shell.note_hint'.tr(),
              border: const OutlineInputBorder(),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text('common.cancel'.tr()),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _text.text),
        child: Text('common.save'.tr()),
      ),
    ],
  );
}
