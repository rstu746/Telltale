import 'package:advice_log/widgets/chip_label.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/appointment_prep.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:advice_log/theme.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// The list for the next appointment: points from the user's own entries
/// since the last one, to edit, reorder and show at the desk.
class AppointmentPrepPage extends StatefulWidget {
  const AppointmentPrepPage({super.key});

  @override
  State<AppointmentPrepPage> createState() => _AppointmentPrepPageState();
}

class _AppointmentPrepPageState extends State<AppointmentPrepPage> {
  AppointmentPrep? _prep;

  /// All points shown, not only the most important ones.
  bool _all = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final saved = AppointmentPreps.load();
    if (saved != null) {
      setState(() => _prep = saved);
      return;
    }
    final chats = await getIt<ChatRepository>().getAllChats();
    final since = AppointmentPreps.defaultSince(
      firstEntry: chats.isEmpty
          ? null
          : chats
                .map((c) => c.createdAt)
                .reduce((a, b) => a.isBefore(b) ? a : b),
    );
    final prep = AppointmentPrep(since: since, points: await _suggest(since));
    await AppointmentPreps.save(prep);
    if (mounted) setState(() => _prep = prep);
  }

  Future<List<PrepPoint>> _suggest(DateTime since) async {
    final chats = getIt<ChatRepository>();
    final all = await chats.getAllChats();
    final now = clock.now();
    final start = DateTime(since.year, since.month, since.day);
    final inPeriod = <Chat>[
      for (final c in all)
        if (!c.createdAt.isBefore(start)) c,
    ];
    return AppointmentPreps.suggest(
      chats: inPeriod,
      since: since,
      to: now,
      textOf: chats.userWords,
      alarmOf: chats.alarmOf,
      notListed: AppointmentPreps.notListed,
      translate: (k, {args}) => k.tr(namedArgs: args),
      locale: mounted ? context.locale.toString() : null,
      readings: chats.readingsIn(inPeriod),
      medicines: getIt.isRegistered<MedicineRepository>()
          ? getIt<MedicineRepository>().use(since, now)
          : const [],
      doses: SymptomLog.dosesFor(since, now),
      // What the app answered: an answered question drops off the list.
      repliesOf: (c) {
        final out = <PrepExchange>[];
        final messages = Database.getMessagesForChat(c.id);
        for (var i = 0; i < messages.length; i++) {
          if (!messages[i].isByUser) continue;
          final reply = messages
              .skip(i + 1)
              .takeWhile((m) => !m.isByUser)
              .map((m) => m.content)
              .join('\n');
          out.add((said: messages[i].content, reply: reply));
        }
        return out;
      },
    );
  }

  Future<void> _update(AppointmentPrep prep) async {
    setState(() => _prep = prep);
    await AppointmentPreps.save(prep);
  }

  Future<void> _refresh({DateTime? since}) async {
    final prep = _prep!;
    final from = since ?? prep.since;
    final points = AppointmentPreps.merge(prep.points, await _suggest(from));
    await _update(prep.copyWith(since: from, points: points));
    if (!mounted || since != null) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('prep.refreshed'.tr())));
  }

  Future<void> _pickSince() async {
    final now = clock.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _prep!.since,
      firstDate: DateTime(2020),
      lastDate: now,
    );
    if (picked != null) await _refresh(since: picked);
  }

  Future<void> _pickAppointment() async {
    final now = clock.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _prep!.appointment ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 2),
    );
    if (picked != null) {
      await _update(_prep!.copyWith(appointment: () => picked));
    }
  }

  /// Edits [point], or adds a new one when null. Returns nothing; saves.
  Future<void> _edit([PrepPoint? point]) async {
    final controller = TextEditingController(text: point?.text ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(point == null ? 'prep.add'.tr() : 'prep.edit'.tr()),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 2,
          maxLines: 6,
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(hintText: 'prep.add_hint'.tr()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text('prep.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: Text('prep.save'.tr()),
          ),
        ],
      ),
    );
    controller.dispose();
    final text = result?.trim() ?? '';
    if (text.isEmpty || !mounted) return;
    final points = [..._prep!.points];
    if (point == null) {
      points.add(
        PrepPoint(id: AppointmentPreps.newId(), text: text, kind: PrepKind.own),
      );
    } else {
      final i = points.indexWhere((p) => p.id == point.id);
      // An edited point is the user's own now: an update keeps it.
      if (i != -1) {
        points[i] = PrepPoint(id: point.id, text: text, kind: PrepKind.own);
      }
    }
    await _update(_prep!.copyWith(points: points));
  }

  Future<void> _remove(PrepPoint point) async {
    final before = _prep!.points;
    await _update(
      _prep!.copyWith(
        points: [
          for (final p in before)
            if (p.id != point.id) p,
        ],
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('prep.removed'.tr()),
          action: SnackBarAction(
            label: 'prep.undo'.tr(),
            onPressed: () => _update(_prep!.copyWith(points: before)),
          ),
        ),
      );
  }

  Future<void> _addIdea(String key) async {
    final text = 'prep.$key'.tr();
    if (_prep!.points.any((p) => p.text == text)) return;
    await _update(
      _prep!.copyWith(
        points: [
          ..._prep!.points,
          PrepPoint(
            id: AppointmentPreps.newId(),
            text: text,
            kind: PrepKind.own,
          ),
        ],
      ),
    );
  }

  Future<void> _done() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('prep.done_title'.tr()),
        content: Text('prep.done_body'.tr()),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text('prep.cancel'.tr()),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text('prep.done_ok'.tr()),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await AppointmentPreps.done();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('prep.done_snack'.tr())));
    setState(() => _prep = null);
    await _load();
  }

  /// The points on screen: the most important ones, or all of them.
  List<PrepPoint> _visible(AppointmentPrep prep) =>
      _all ? prep.points : AppointmentPreps.shown(prep.points);

  void _showLarge() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => LargePrepPage(points: _visible(_prep!)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prep = _prep;
    return Scaffold(
      appBar: AppBar(
        // "Appointment list" shrinks to fit next to the A+ button
        // instead of being cut off at large text.
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text('prep.title'.tr()),
        ),
        actions: [
          if (prep != null && prep.points.isNotEmpty)
            IconButton(
              tooltip: 'prep.large'.tr(),
              icon: const Icon(Icons.text_increase),
              onPressed: _showLarge,
            ),
          // Not against the edge of the screen.
          const SizedBox(width: AppSpacing.sm),
        ],
      ),
      body: prep == null
          ? const Center(child: CircularProgressIndicator())
          : _body(context, prep),
    );
  }

  Widget _body(BuildContext context, AppointmentPrep prep) {
    final scheme = Theme.of(context).colorScheme;
    final date = DateFormat.yMMMd(context.locale.toString());
    return ReorderableListView.builder(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.xl,
      ),
      buildDefaultDragHandles: false,
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'prep.intro'.tr(),
            style: TextStyle(color: scheme.onSurfaceVariant, height: 1.4),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.xs,
            children: [
              // Not ActionChips: the words wrap at large text and a chip
              // cuts them off (see IconChipButton).
              IconChipButton(
                icon: Icons.history,
                text: 'prep.since'.tr(
                  namedArgs: {'date': date.format(prep.since)},
                ),
                onPressed: _pickSince,
              ),
              IconChipButton(
                icon: Icons.event_outlined,
                text: prep.appointment == null
                    ? 'prep.appointment_set'.tr()
                    : 'prep.appointment_on'.tr(
                        namedArgs: {'date': date.format(prep.appointment!)},
                      ),
                onPressed: _pickAppointment,
              ),
              IconChipButton(
                icon: Icons.refresh,
                text: 'prep.refresh'.tr(),
                onPressed: _refresh,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          if (prep.points.length > AppointmentPreps.shownCount(prep.points))
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Text(
                'prep.top_note'.tr(),
                style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
              ),
            ),
          if (prep.points.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
              child: Text(
                'prep.empty'.tr(namedArgs: {'date': date.format(prep.since)}),
              ),
            ),
        ],
      ),
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // The rest of the list, folded away: a GP visit is short.
          if (prep.points.length > AppointmentPreps.shownCount(prep.points))
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                style: TextButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: () => setState(() => _all = !_all),
                icon: Icon(_all ? Icons.expand_less : Icons.expand_more),
                label: Text(
                  _all
                      ? 'prep.show_less'.tr()
                      : 'prep.show_all'.tr(
                          namedArgs: {'count': '${prep.points.length}'},
                        ),
                ),
              ),
            ),
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: _edit,
            icon: const Icon(Icons.add),
            label: Text('prep.add'.tr()),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            'prep.ideas'.tr(),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          Text(
            'prep.ideas_body'.tr(),
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
          ),
          const SizedBox(height: AppSpacing.xs),
          // Rows that wrap: long questions stay readable.
          for (final key in AppointmentPreps.questionIdeas)
            if (!prep.points.any((p) => p.text == 'prep.$key'.tr()))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.add_circle_outline, color: scheme.primary),
                title: Text('prep.$key'.tr()),
                onTap: () => _addIdea(key),
              ),
          const Divider(height: AppSpacing.lg),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: prep.inReport,
            title: Text('prep.in_report'.tr()),
            subtitle: Text('prep.in_report_body'.tr()),
            onChanged: (v) => _update(prep.copyWith(inReport: v)),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (prep.points.isNotEmpty)
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: _showLarge,
              icon: const Icon(Icons.text_increase),
              label: Text('prep.large'.tr()),
            ),
          const SizedBox(height: AppSpacing.sm),
          TextButton.icon(
            onPressed: _done,
            icon: const Icon(Icons.event_available),
            label: Text('prep.done'.tr()),
          ),
        ],
      ),
      itemCount: _visible(prep).length,
      onReorderItem: (from, to) {
        final points = [...prep.points];
        points.insert(to, points.removeAt(from));
        _update(prep.copyWith(points: points));
      },
      itemBuilder: (context, i) {
        final p = _visible(prep)[i];
        return Card(
          key: ValueKey(p.id),
          margin: const EdgeInsets.only(bottom: AppSpacing.sm),
          color: p.kind == PrepKind.alarm ? scheme.tertiaryContainer : null,
          child: ListTile(
            contentPadding: const EdgeInsets.only(left: AppSpacing.md),
            title: Text(
              'prep.kind_${p.kind.name}'.tr(),
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: scheme.onSurfaceVariant,
              ),
            ),
            subtitle: Text(
              p.text,
              style: TextStyle(color: scheme.onSurface, height: 1.35),
            ),
            onTap: () => _edit(p),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'prep.remove'.tr(),
                  icon: const Icon(Icons.close),
                  onPressed: () => _remove(p),
                ),
                ReorderableDragStartListener(
                  index: i,
                  child: const Padding(
                    padding: EdgeInsets.all(AppSpacing.sm),
                    child: Icon(Icons.drag_handle),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The list in large text, to read from or show at the desk.
class LargePrepPage extends StatelessWidget {
  const LargePrepPage({super.key, required this.points});

  final List<PrepPoint> points;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text('prep.large_title'.tr())),
      body: ListView.separated(
        padding: const EdgeInsets.all(AppSpacing.lg),
        itemCount: points.length,
        separatorBuilder: (_, _) => const Divider(height: AppSpacing.xl),
        itemBuilder: (context, i) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 40,
              child: Text(
                '${i + 1}.',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w700,
                  color: scheme.primary,
                ),
              ),
            ),
            Expanded(
              child: Text(
                points[i].text,
                style: const TextStyle(fontSize: 24, height: 1.35),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A card that opens the appointment list; [onClosed] runs when it closes
/// (the report rebuilds with the new points).
class AppointmentPrepCard extends StatelessWidget {
  const AppointmentPrepCard({super.key, this.onClosed, this.margin});

  final VoidCallback? onClosed;
  final EdgeInsetsGeometry? margin;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final points = AppointmentPreps.load()?.points.length ?? 0;
    return Card(
      margin: margin,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        leading: Icon(Icons.checklist_rtl, color: scheme.primary),
        title: Text(
          'prep.cta'.tr(),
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
          onClosed?.call();
        },
      ),
    );
  }
}
