import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

part 'journal_event.dart';
part 'journal_state.dart';

class JournalBloc extends Bloc<JournalEvent, JournalState> {
  final ChatRepository _chatRepository;

  String _query = '';
  HealthDomain? _domain;

  JournalBloc(this._chatRepository) : super(JournalLoadingState()) {
    on<LoadJournalEvent>((event, emit) async => emit(await _load()));
    on<SearchJournalEvent>((event, emit) async {
      _query = event.query.trim();
      emit(await _load());
    });
    on<FilterJournalEvent>((event, emit) async {
      _domain = event.domain;
      emit(await _load());
    });
    on<DeleteEntryEvent>((event, emit) async {
      await _chatRepository.deleteChat(event.chatId);
      emit(await _load());
      event.onDeleted?.call();
    });
  }

  Future<JournalLoadedState> _load() async {
    final all = await _chatRepository.getAllChats();
    var chats = _query.isEmpty
        ? all
        : await _chatRepository.searchChats(_query);
    if (_domain != null) {
      chats = chats.where((c) => c.hasDomain(_domain!)).toList();
    }
    final domains = <HealthDomain>{for (final c in all) ...c.domains}.toList()
      ..sort((a, b) => a.index.compareTo(b.index));

    return JournalLoadedState(
      chats: chats,
      totalCount: all.length,
      query: _query,
      domainFilter: _domain,
      availableDomains: domains,
    );
  }
}
