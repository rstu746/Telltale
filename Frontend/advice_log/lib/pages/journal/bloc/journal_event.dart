part of 'journal_bloc.dart';

abstract class JournalEvent {}

class LoadJournalEvent extends JournalEvent {}

class SearchJournalEvent extends JournalEvent {
  final String query;

  SearchJournalEvent(this.query);
}

class FilterJournalEvent extends JournalEvent {
  /// Null shows all domains.
  final HealthDomain? domain;

  FilterJournalEvent(this.domain);
}

class DeleteEntryEvent extends JournalEvent {
  final String chatId;

  DeleteEntryEvent(this.chatId, {this.onDeleted});

  /// Called once the entry is gone (to refresh the other tabs).
  final void Function()? onDeleted;
}
