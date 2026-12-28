part of 'journal_bloc.dart';

abstract class JournalState {}

class JournalLoadingState extends JournalState {}

class JournalLoadedState extends JournalState {
  final List<Chat> chats;
  final int totalCount;
  final String query;
  final HealthDomain? domainFilter;

  /// Domains present in the journal, for the filter chips.
  final List<HealthDomain> availableDomains;

  JournalLoadedState({
    required this.chats,
    required this.totalCount,
    required this.query,
    required this.domainFilter,
    required this.availableDomains,
  });

  bool get isFiltered => query.isNotEmpty || domainFilter != null;
}
