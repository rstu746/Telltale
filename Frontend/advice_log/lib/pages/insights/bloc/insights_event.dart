part of 'insights_bloc.dart';

abstract class InsightsEvent {}

class LoadInsightsEvent extends InsightsEvent {
  /// Null keeps the current period.
  final int? periodDays;

  LoadInsightsEvent({this.periodDays});
}

/// Asks the pattern finder to keep counting a link the user suspects.
class AddHunchEvent extends InsightsEvent {
  AddHunchEvent(this.hunch);

  final Hunch hunch;
}

class RemoveHunchEvent extends InsightsEvent {
  RemoveHunchEvent(this.hunch);

  final Hunch hunch;
}
