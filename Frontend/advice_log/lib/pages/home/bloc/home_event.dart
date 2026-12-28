part of 'home_bloc.dart';

abstract class HomeEvent {}

class InitializeHomeEvent extends HomeEvent {}

/// What the app noticed changed (the AI finished reading, or a link was
/// left out of the report): read it again.
class NoticedChangedEvent extends HomeEvent {}

class DismissHealthPromptEvent extends HomeEvent {}

/// The health app sync brought new days.
class HealthChangedEvent extends HomeEvent {}

/// "How is it today?" answered for an entry from yesterday.
class FollowUpEvent extends HomeEvent {
  final String chatId;

  /// Stored in the entry, e.g. "Update: feeling better today".
  final String note;

  FollowUpEvent(this.chatId, this.note);
}

/// "How are you doing now?" answered after a remark about suicide or
/// self-harm.
class CrisisCheckEvent extends HomeEvent {
  final String chatId;

  /// Stored in the entry, e.g. "Update: about the same today".
  final String note;

  CrisisCheckEvent(this.chatId, this.note);
}

class SaveCheckInEvent extends HomeEvent {
  final int mood;
  final int energy;

  SaveCheckInEvent({required this.mood, required this.energy});
}
