part of 'home_bloc.dart';

abstract class HomeState {}

class InitialHomeState extends HomeState {}

class LoadingHomeState extends HomeState {}

class HomeInitializedState extends HomeState {
  final UserProfile profile;
  final List<Chat> recentChats;

  /// The newest journal entry and the user's own words in it.
  final Chat? latest;
  final String latestWords;

  /// What the app noticed across entries; null until it has looked.
  final NoticedSnapshot? noticed;
  final int totalEntries;
  final int entriesThisWeek;
  final CheckIn? todayCheckIn;

  /// What was counted in the last 30 days: the most frequent complaints
  /// with the number of days, so a new user sees the record grow.
  final List<CountedTotal> monthCounts;

  /// Days with an entry in the last 30 days.
  final int monthDaysLogged;

  /// Device data from Apple Health / Health Connect; null when the platform
  /// has none.
  final HealthOverview? health;

  /// Yesterday's symptom entries to ask about.
  final List<Chat> followUps;

  /// An entry of the last few days with a remark about suicide or
  /// self-harm, to check in about gently.
  final Chat? crisisCheck;

  HomeInitializedState({
    required this.profile,
    required this.recentChats,
    this.latest,
    this.latestWords = '',
    this.noticed,
    required this.totalEntries,
    required this.entriesThisWeek,
    required this.todayCheckIn,
    this.monthCounts = const [],
    this.monthDaysLogged = 0,
    this.health,
    this.followUps = const [],
    this.crisisCheck,
  });
}
