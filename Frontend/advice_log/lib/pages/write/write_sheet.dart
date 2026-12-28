import 'dart:async' show unawaited;

import 'package:advice_log/pages/chat/widgets/piece_editor.dart';
import 'package:advice_log/pages/home/bloc/home_bloc.dart';
import 'package:advice_log/pages/shell/shell_page.dart';
import 'package:advice_log/pages/trackers/today_trackers_card.dart';
import 'package:advice_log/pages/write/write_inputs.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/entry_pieces.dart';
import 'package:advice_log/services/first_line.dart';
import 'package:advice_log/services/patterns/quick_things.dart';
import 'package:advice_log/services/piece_edits.dart';
import 'package:advice_log/services/speech_input.dart';
import 'package:advice_log/theme.dart';
import 'package:advice_log/widgets/scale_selector.dart';
import 'package:clock/clock.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

/// What the Write sheet hands back: the words, the day they are about,
/// an optional mood and energy for today, and what was tapped for the
/// day.
class WriteResult {
  const WriteResult({
    required this.text,
    this.at,
    this.mood,
    this.energy,
    this.things = const [],
    this.draft = const EntryDraft([]),
    this.inputsUsed = const {},
    this.firstLine = false,
  });

  final String text;

  /// Null for today; otherwise noon on the missed day.
  final DateTime? at;
  final int? mood;
  final int? energy;

  /// "Anything else today?": [QuickThings] choice ids, kept with the entry.
  final List<String> things;

  /// What was added with the input chips: complaints and how bad,
  /// medicine, exercise and readings. Joins the words in one entry.
  final EntryDraft draft;

  /// The input chips tapped, to show first next time.
  final Set<WriteInput> inputsUsed;

  /// The sheet started with the line from onboarding ([FirstLine]).
  final bool firstLine;
}

/// Opens the Write sheet. Saving closes it straight away and opens the
/// entry with the words already sent: the receipt and detail questions
/// come from the built-in rules, and nothing waits for the AI.
/// [day] starts it on a missed day (from History).
Future<void> showWriteSheet(BuildContext context, {DateTime? day}) async {
  final result = await showModalBottomSheet<WriteResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => WriteSheet(day: day),
  );
  if (result == null) return;
  // The sheet took the line; unless the log opens to save it, it waits.
  void giveBack() {
    if (result.firstLine) FirstLine.release();
  }

  for (final i in result.inputsUsed) {
    await WriteInput.used(i);
  }
  if (!context.mounted) return giveBack();
  if (result.mood != null && result.energy != null) {
    context.read<HomeBloc>().add(
      SaveCheckInEvent(mood: result.mood!, energy: result.energy!),
    );
  }
  if (result.text.trim().isEmpty && result.draft.isEmpty) return giveBack();
  final saved = result.draft.toSave(
    result.text,
    languageCode: context.locale.languageCode,
    label: (t) => t.label((k) => k.tr()),
    tr: (k) => k.tr(),
  );
  // As it is now, it waits until it is stored.
  if (result.firstLine) await FirstLine.keep(saved.content);
  if (!context.mounted) return giveBack();
  await openLog(
    context,
    draft: saved.content,
    send: true,
    at: result.at,
    things: result.things,
    pieces: saved.draft,
    firstLine: result.firstLine,
  );
}

class WriteSheet extends StatefulWidget {
  const WriteSheet({super.key, this.day});

  /// The day to write about; today when null.
  final DateTime? day;

  @override
  State<WriteSheet> createState() => _WriteSheetState();
}

class _WriteSheetState extends State<WriteSheet> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  DateTime _day = Days.start(clock.now());
  int? _mood;
  int? _energy;
  bool _showLevels = false;

  /// "Anything else today?": kind of thing → the choice tapped.
  final Map<String, String> _things = {};

  /// The kind of thing whose two choices show in the row now.
  String? _choosing;

  /// Added with the input chips, in order.
  final List<PieceEdit> _pieces = [];

  /// How bad each tapped complaint is, by its place in [_pieces].
  final Map<int, int> _severities = {};

  /// Where each tapped complaint is, when it was marked on the body, by
  /// its place in [_pieces].
  final Map<int, List<PieceEdit>> _places = {};

  /// A tapped complaint whose "How bad?" was skipped.
  bool _skippedSeverity = false;

  /// The input chips, the ones used most recently first.
  final List<WriteInput> _inputs = WriteInput.ordered();

  /// The input chips tapped this time.
  final Set<WriteInput> _used = {};

  bool? _canSpeak;
  bool _listening = false;
  String _before = '';

  bool _firstLine = false;
  bool _saved = false;

  bool get _today => _day == Days.start(clock.now());

  @override
  void initState() {
    super.initState();
    if (widget.day case final d? when !d.isAfter(clock.now())) {
      _day = Days.start(d);
    }
    // The line from onboarding, when the trial had not started yet.
    if (widget.day == null) _text.text = FirstLine.waiting ?? '';
    _firstLine = _text.text.isNotEmpty;
    _text.addListener(() {
      setState(() {});
      // Closed without saving, it waits as it is now.
      if (_firstLine && !_saved) unawaited(FirstLine.keep(_text.text));
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_canSpeak == null && getIt.isRegistered<SpeechInput>()) {
      getIt<SpeechInput>().available(_speechLocale).then((ok) {
        if (mounted) setState(() => _canSpeak = ok);
      });
    }
  }

  @override
  void dispose() {
    if (_listening) getIt<SpeechInput>().stop();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  String get _speechLocale =>
      context.locale.languageCode == 'nl' ? 'nl_NL' : 'en_GB';

  final _boxKey = GlobalKey();

  /// While it listens, the words it hears stay on screen.
  void _showBox() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = _boxKey.currentContext;
      if (_listening && box != null && box.mounted) {
        Scrollable.ensureVisible(box);
      }
    });
  }

  Future<void> _toggleSpeech() async {
    final speech = getIt<SpeechInput>();
    if (_listening) {
      await speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    final now = _text.text.trimRight();
    _before = now.isEmpty ? '' : '$now ';
    setState(() => _listening = true);
    _showBox();
    final started = await speech.start(
      _speechLocale,
      onWords: (words, _) {
        if (!mounted) return;
        final t = '$_before$words';
        _text.value = TextEditingValue(
          text: t,
          selection: TextSelection.collapsed(offset: t.length),
        );
        _showBox();
      },
      onStopped: () {
        if (mounted) setState(() => _listening = false);
      },
    );
    if (!started && mounted) {
      setState(() => _listening = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('chat.speech_failed'.tr())));
    }
  }

  Future<void> _pickDay() async {
    final today = Days.start(clock.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: _day,
      firstDate: Days.add(today, -90),
      lastDate: today,
      helpText: 'write.which_day'.tr(),
    );
    if (picked != null && mounted) setState(() => _day = Days.start(picked));
  }

  String _dayLabel() {
    final days = Days.between(_day, clock.now());
    if (days <= 0) return 'write.today'.tr();
    if (days == 1) return 'write.yesterday'.tr();
    return DateFormat('EEE d MMM', context.locale.toString()).format(_day);
  }

  bool get _canSave =>
      _text.text.trim().isNotEmpty ||
      _pieces.isNotEmpty ||
      (_today && _mood != null && _energy != null);

  EntryDraft get _draft => EntryDraft([
    for (final (i, e) in _pieces.indexed) ...[
      e,
      if (e is AddComplaint && _severities[i] != null)
        SetSeverity(e.topic, _severities[i]!),
      ...?_places[i],
    ],
    if (_skippedSeverity) const SkipSeverity(),
  ]);

  /// One of the input chips: the same controls as on the receipt.
  Future<void> _input(WriteInput input) async {
    final lang = context.locale.languageCode;
    _used.add(input);
    switch (input) {
      case WriteInput.mood:
        setState(() => _showLevels = true);
        return;
      case WriteInput.sleep || WriteInput.food:
        final picked = await showThingsSheet(
          context,
          title: input.labelKey.tr(),
          kinds: input.thingKinds,
          chosen: _things,
        );
        if (picked == null || !mounted) return;
        setState(() {
          for (final MapEntry(:key, :value) in picked.entries) {
            if (value == null) {
              _things.remove(key);
            } else {
              _things[key] = value;
            }
          }
        });
        return;
      case WriteInput.pain:
        final edits = await showPieceEditor(
          context,
          add: const AddOption(PieceKind.complaint),
          languageCode: lang,
        );
        final added = edits?.whereType<AddComplaint>().firstOrNull;
        if (added == null || !mounted) return;
        final place = edits!.whereType<SetDetail>().toList();
        setState(() {
          _pieces.add(added);
          if (place.isNotEmpty) _places[_pieces.length - 1] = place;
        });
        if (EntryDraft.isFreeText(added.topic)) return;
        await _howBad(_pieces.length - 1);
        return;
      case WriteInput.exercise || WriteInput.medicine || WriteInput.reading:
        final edits = await showPieceEditor(
          context,
          add: AddOption(switch (input) {
            WriteInput.exercise => PieceKind.activity,
            WriteInput.medicine => PieceKind.medicine,
            _ => PieceKind.reading,
          }),
          languageCode: lang,
        );
        if (edits == null || !mounted) return;
        setState(() {
          _pieces.addAll(
            edits.where(
              (e) => e is AddMedicine || e is SetActivity || e is AddReading,
            ),
          );
        });
    }
  }

  /// "How bad is your headache?" for the tapped complaint at [i].
  Future<void> _howBad(int i) async {
    final topic = (_pieces[i] as AddComplaint).topic;
    final edits = await showEditorSheet(
      context,
      SeverityEditor(
        topic: topic,
        value: _severities[i],
        asked: true,
        languageCode: context.locale.languageCode,
      ),
    );
    if (edits == null || !mounted) return;
    setState(() {
      for (final e in edits) {
        if (e is SetSeverity) _severities[i] = e.value;
        if (e is SkipSeverity) _skippedSeverity = true;
      }
    });
  }

  void _removePiece(int i) => setState(() {
    _pieces.removeAt(i);
    Map<int, T> moved<T>(Map<int, T> m) => {
      for (final MapEntry(:key, :value) in m.entries)
        if (key != i) (key > i ? key - 1 : key): value,
    };
    final severities = moved(_severities), places = moved(_places);
    _severities
      ..clear()
      ..addAll(severities);
    _places
      ..clear()
      ..addAll(places);
  });

  void _save() {
    if (_listening) getIt<SpeechInput>().stop();
    _saved = true;
    // Before the page behind the sheet is in front and saves it itself.
    if (_firstLine) FirstLine.claim();
    Navigator.of(context).pop(
      WriteResult(
        text: _text.text.trim(),
        // Noon, so the entry stays on that day in any time zone.
        at: _today ? null : _day.add(const Duration(hours: 12)),
        mood: _today ? _mood : null,
        energy: _today ? _energy : null,
        things: [
          for (final k in QuickThings.all)
            if (_things[k.id] case final c?) c,
        ],
        draft: _draft,
        inputsUsed: _used,
        firstLine: _firstLine,
      ),
    );
  }

  void _tapKind(QuickThing k) {
    if (k.single) {
      setState(() {
        if (_things.remove(k.id) == null) _things[k.id] = k.choices.first.id;
      });
    } else {
      setState(() => _choosing = k.id);
    }
  }

  void _choose(QuickThing k, QuickChoice c) => setState(() {
    if (_things[k.id] == c.id) {
      _things.remove(k.id);
    } else {
      _things[k.id] = c.id;
    }
    _choosing = null;
  });

  /// "Anything else today?" in one row that scrolls sideways: a tap for a
  /// skipped meal, stress or exercise; water, sleep, coffee, alcohol and
  /// screens open their two choices in the same row.
  Widget _quickRow(ColorScheme scheme) {
    final choosing = QuickThings.all
        .where((k) => k.id == _choosing)
        .firstOrNull;
    final label = Padding(
      padding: const EdgeInsetsDirectional.only(end: AppSpacing.sm),
      child: Text(
        choosing != null
            ? '${choosing.labelKey.tr()}:'
            : (_today ? 'write.anything_else' : 'write.anything_else_day').tr(),
        style: TextStyle(
          color: scheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
          fontSize: 13,
        ),
      ),
    );
    final chips = <Widget>[
      if (choosing == null)
        for (final k in QuickThings.all)
          FilterChip(
            key: Key('quick_${k.id}'),
            label: Text(
              (QuickThings.choice(_things[k.id] ?? '')?.labelKey ?? k.labelKey)
                  .tr(),
            ),
            selected: _things.containsKey(k.id),
            showCheckmark: false,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => _tapKind(k),
          )
      else ...[
        for (final c in choosing.choices)
          ChoiceChip(
            key: Key('quick_${c.id}'),
            label: Text(c.labelKey.tr()),
            selected: _things[choosing.id] == c.id,
            visualDensity: VisualDensity.compact,
            onSelected: (_) => _choose(choosing, c),
          ),
        IconButton(
          key: const Key('quick_back'),
          tooltip: 'write.quick_done'.tr(),
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.close, size: 18),
          onPressed: () => setState(() => _choosing = null),
        ),
      ],
    ];
    return SingleChildScrollView(
      key: const Key('write_quick_row'),
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          label,
          for (final (i, c) in chips.indexed) ...[
            if (i > 0) const SizedBox(width: AppSpacing.xs + 2),
            c,
          ],
        ],
      ),
    );
  }

  /// The words, with the microphone inside the box. Its words ("Tap to
  /// speak") sit next to it, and the box turns red while it listens.
  Widget _box(ColorScheme scheme, {required bool keyboard}) {
    final speak = _canSpeak ?? false;
    final theme = Theme.of(context);
    // A short screen with the keyboard open: two lines leave room for the
    // microphone and Save.
    final media = MediaQuery.of(context);
    final short = keyboard && media.size.height - media.viewInsets.bottom < 500;
    // And at large text the words scroll inside the box, so the microphone
    // under them stays in view.
    final large = media.textScaler.scale(10) > 13;
    return ListenableBuilder(
      key: _boxKey,
      listenable: _focus,
      builder: (context, child) => Container(
        key: const Key('write_box'),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: theme.inputDecorationTheme.fillColor,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: _listening
                ? MainColors.errorRed
                : _focus.hasFocus
                ? scheme.primary
                : scheme.outlineVariant,
            width: _listening || _focus.hasFocus ? 1.5 : 1,
          ),
        ),
        child: child,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: const Key('write_text'),
            controller: _text,
            focusNode: _focus,
            minLines: short ? 2 : 3,
            maxLines: short && large
                ? 2
                : large
                ? 3
                : keyboard
                ? 5
                : 8,
            autofocus: !speak,
            textCapitalization: TextCapitalization.sentences,
            // Keeps the microphone under the cursor in view while typing.
            scrollPadding: EdgeInsets.fromLTRB(20, 20, 20, speak ? 80 : 20),
            decoration: InputDecoration(
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: EdgeInsets.fromLTRB(16, 14, 16, speak ? 4 : 14),
              hintText: _today
                  ? 'write.hint'.tr()
                  : 'write.hint_day'.tr(namedArgs: {'day': _dayLabel()}),
              hintMaxLines: 4,
              // Once written, the box is as high as the words.
              maintainHintSize: false,
            ),
          ),
          if (speak)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _toggleSpeech,
                      child: Text(
                        _listening
                            ? 'write.listening'.tr()
                            : 'write.tap_to_speak'.tr(),
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          color: _listening
                              ? MainColors.errorRed
                              : scheme.onSurfaceVariant,
                          fontWeight: _listening
                              ? FontWeight.w700
                              : FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  _MicButton(listening: _listening, onTap: _toggleSpeech),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final insets = MediaQuery.viewInsetsOf(context).bottom;
    final keyboard = insets > 0;
    final safe = keyboard ? 0.0 : MediaQuery.paddingOf(context).bottom;
    const side = AppSpacing.lg - 4;
    return Padding(
      padding: EdgeInsets.only(bottom: insets),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(side, 0, side, AppSpacing.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          header: true,
                          // Already large: it grows less than body text,
                          // so that it takes little room from the words.
                          child: MediaQuery.withClampedTextScaling(
                            maxScaleFactor: 1.3,
                            child: Text(
                              'write.title'.tr(),
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                      ActionChip(
                        key: const Key('write_day'),
                        avatar: const Icon(
                          Icons.calendar_today_outlined,
                          size: 16,
                        ),
                        label: Text(_dayLabel()),
                        tooltip: 'write.which_day'.tr(),
                        onPressed: _pickDay,
                      ),
                    ],
                  ),
                  SizedBox(height: keyboard ? AppSpacing.sm : AppSpacing.md),
                  _box(scheme, keyboard: keyboard),
                  const SizedBox(height: AppSpacing.sm + 4),
                  WriteInputChips(
                    // One row that scrolls while the keyboard is open.
                    scrolls: keyboard,
                    inputs: [
                      for (final i in _inputs)
                        if (i != WriteInput.mood || _today) i,
                    ],
                    onTap: _input,
                  ),
                  if (_pieces.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.sm),
                    DraftPieces(
                      edits: _pieces,
                      severities: _severities,
                      onRemove: _removePiece,
                      onTap: _howBad,
                    ),
                  ],
                  const SizedBox(height: AppSpacing.sm),
                  _quickRow(scheme),
                  if (_today) ...[
                    const SizedBox(height: AppSpacing.sm),
                    _levels(scheme),
                    const TodayTrackersCard(invite: false),
                  ],
                ],
              ),
            ),
          ),
          // Save stays in view, above the keyboard.
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border(
                top: BorderSide(
                  color: scheme.outlineVariant.withValues(alpha: 0.6),
                ),
              ),
            ),
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                side,
                AppSpacing.sm,
                side,
                safe > AppSpacing.sm + 4 ? safe : AppSpacing.sm + 4,
              ),
              child: FilledButton.icon(
                key: const Key('write_save'),
                onPressed: _canSave ? _save : null,
                icon: const Icon(Icons.check),
                label: Text('write.save'.tr()),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Mood and energy, folded away: optional.
  Widget _levels(ColorScheme scheme) {
    if (!_showLevels) {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: () => setState(() => _showLevels = true),
          icon: const Icon(Icons.add_reaction_outlined),
          label: Text('write.add_levels'.tr()),
        ),
      );
    }
    Widget label(String text, String? value) => Row(
      children: [
        Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
        const Spacer(),
        if (value != null)
          Text(value, style: TextStyle(color: scheme.onSurfaceVariant)),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          label(
            'home.checkin_mood'.tr(),
            _mood == null ? null : 'scale.mood_$_mood'.tr(),
          ),
          const SizedBox(height: AppSpacing.sm),
          ScaleSelector(
            kind: ScaleKind.mood,
            value: _mood,
            onChanged: (v) => setState(() => _mood = v),
          ),
          const SizedBox(height: AppSpacing.md),
          label(
            'home.checkin_energy'.tr(),
            _energy == null ? null : 'scale.energy_$_energy'.tr(),
          ),
          const SizedBox(height: AppSpacing.sm),
          ScaleSelector(
            kind: ScaleKind.energy,
            value: _energy,
            onChanged: (v) => setState(() => _energy = v),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
      ),
    );
  }
}

class _MicButton extends StatelessWidget {
  const _MicButton({required this.listening, required this.onTap});

  final bool listening;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = listening ? MainColors.errorRed : scheme.primary;
    return Semantics(
      button: true,
      label: listening ? 'chat.speech_stop'.tr() : 'chat.speech_start'.tr(),
      child: Material(
        color: color,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox.square(
            dimension: 48,
            child: Icon(
              listening ? Icons.stop_rounded : Icons.mic_rounded,
              color: listening ? Colors.white : scheme.onPrimary,
              size: 26,
            ),
          ),
        ),
      ),
    );
  }
}
