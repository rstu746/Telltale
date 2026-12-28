import 'package:advice_log/services/access.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/health_repository.dart';
import 'package:advice_log/services/patterns/pattern_engine.dart';
import 'package:advice_log/services/patterns/pattern_finder.dart';
import 'package:advice_log/services/symptom_log.dart';
import 'package:advice_log/services/translator.dart';
import 'package:clock/clock.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

abstract class SymptomsEvent {}

/// Loads a period: the last [days] days, or [from] to [to].
class LoadSymptomsEvent extends SymptomsEvent {
  LoadSymptomsEvent({this.days, this.from, this.to});

  final int? days;
  final DateTime? from;
  final DateTime? to;
}

/// Shows one complaint (all with null).
class SelectSymptomEvent extends SymptomsEvent {
  SelectSymptomEvent(this.key);

  final String? key;
}

class SearchSymptomsEvent extends SymptomsEvent {
  SearchSymptomsEvent(this.query);

  final String query;
}

/// Asks the app to keep counting a link the user suspects.
class AddHunchEvent extends SymptomsEvent {
  AddHunchEvent(this.hunch);

  final Hunch hunch;
}

class RemoveHunchEvent extends SymptomsEvent {
  RemoveHunchEvent(this.hunch);

  final Hunch hunch;
}

abstract class SymptomsState {}

class SymptomsLoadingState extends SymptomsState {}

class SymptomsReadyState extends SymptomsState {
  SymptomsReadyState({
    required this.log,
    required this.presetDays,
    this.selected,
    this.query = '',
    this.finder,
  });

  final SymptomLog log;

  /// 7, 30, 90 or 365; null for a period picked by date.
  final int? presetDays;
  final String? selected;
  final String query;

  /// What the pattern finder found over the last year, whatever period is
  /// shown (null while it counts).
  final PatternRun? finder;

  List<SymptomMention> get shown => log.filter(key: selected, query: query);

  List<String> get findings => log.findings(key: selected);

  SymptomsReadyState copyWith({
    String? Function()? selected,
    String? query,
    PatternRun? finder,
  }) => SymptomsReadyState(
    log: log,
    presetDays: presetDays,
    selected: selected == null ? this.selected : selected(),
    query: query ?? this.query,
    finder: finder ?? this.finder,
  );
}

/// Every symptom mentioned in a period, to look through and to look for
/// patterns in.
class SymptomsBloc extends Bloc<SymptomsEvent, SymptomsState> {
  SymptomsBloc(
    this._chats,
    this._checkIns, {
    this._health,
    Translate? translate,
    this.locale,
  }) : _t = translate ?? defaultTranslate,
       super(SymptomsLoadingState()) {
    on<LoadSymptomsEvent>((event, emit) async {
      final now = clock.now();
      final today = DateTime(now.year, now.month, now.day);
      final preset = event.from == null ? (event.days ?? 30) : null;
      final from = event.from ?? today.subtract(Duration(days: preset! - 1));
      final to = event.to ?? now;
      final previous = state is SymptomsReadyState
          ? state as SymptomsReadyState
          : null;
      final log = SymptomLog(
        await _chats.getAllChats(),
        from: from,
        to: to,
        textOf: _chats.userWords,
        alarmed: _chats.isAlarm,
        translate: _t,
        locale: locale,
        checkIns: _checkInsIn(from, to),
        metrics: _metricsIn(from, to),
        doses: SymptomLog.dosesFor(from, to),
      );
      final keep = previous?.selected;
      // The finder reads a year whatever the period, so a new period keeps
      // what it found.
      emit(
        SymptomsReadyState(
          log: log,
          presetDays: preset,
          selected: log.complaints.any((c) => c.key == keep) ? keep : null,
          query: previous?.query ?? '',
          finder: previous?.finder,
        ),
      );
      // Patterns need a plan or the trial; reading the entries never does.
      if (previous?.finder != null || !Access.has) return;
      final run = await PatternFinder.run(
        chats: _chats,
        checkIns: _checkIns,
        health: _health,
        translate: _t,
        locale: locale,
      );
      final after = state;
      if (after is SymptomsReadyState) emit(after.copyWith(finder: run));
    });
    on<SelectSymptomEvent>((event, emit) {
      final s = state;
      if (s is! SymptomsReadyState) return;
      emit(s.copyWith(selected: () => event.key));
    });
    on<SearchSymptomsEvent>((event, emit) {
      final s = state;
      if (s is! SymptomsReadyState) return;
      emit(s.copyWith(query: event.query));
    });
    on<AddHunchEvent>((event, emit) async {
      await Hunches.add(event.hunch);
      await _recount(emit);
    });
    on<RemoveHunchEvent>((event, emit) async {
      await Hunches.remove(event.hunch);
      await _recount(emit);
    });
  }

  /// The same days counted again with the hunches as stored now.
  Future<void> _recount(Emitter<SymptomsState> emit) async {
    final run = switch (state) {
      SymptomsReadyState(:final finder?) => finder,
      _ => null,
    };
    if (run == null) return;
    final again = await run.withHunches(Hunches.all());
    // The period or complaint may have changed meanwhile: keep that.
    final now = state;
    if (now is SymptomsReadyState) emit(now.copyWith(finder: again));
  }

  final ChatRepository _chats;
  final CheckInRepository _checkIns;
  final HealthRepository? _health;
  final Translate _t;
  final String? locale;

  List<CheckIn> _checkInsIn(DateTime from, DateTime to) {
    final start = DateTime(from.year, from.month, from.day);
    final end = DateTime(to.year, to.month, to.day + 1);
    return [
      for (final c in _checkIns.getAll())
        if (!c.timestamp.isBefore(start) && c.timestamp.isBefore(end)) c,
    ]..sort((a, b) => a.timestamp.compareTo(b.timestamp));
  }

  /// Device data from the health app, when connected.
  List<DailyMetrics> _metricsIn(DateTime from, DateTime to) {
    final health = _health;
    if (health == null || !health.isConnected) return const [];
    return health.days(from: from, to: to);
  }
}
