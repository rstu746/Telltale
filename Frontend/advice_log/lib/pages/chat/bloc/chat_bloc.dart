import 'dart:async';

import 'package:advice_log/services/access.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/models/chat_with_messages.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/llm/ai_engine_router.dart';
import 'package:advice_log/services/first_line.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/services/entry_settling.dart';
import 'package:advice_log/services/entry_pieces.dart';
import 'package:advice_log/services/entry_receipt.dart';
import 'package:advice_log/services/piece_edits.dart';
import 'package:clock/clock.dart';
import 'package:advice_log/services/similarity_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

part 'chat_event.dart';
part 'chat_state.dart';

class ChatBloc extends Bloc<ChatEvent, ChatState> {
  final ChatRepository _chatRepository;

  /// [canLog]: whether new entries can be stored (a plan or the trial).
  ChatBloc(
    this._chatRepository, {
    bool Function()? canLog,
    SafetyService? safety,
  }) : _canLog = canLog ?? (() => Access.has),
       _safety = safety ?? SafetyService(),
       super(InitialChatState()) {
    on<InitialChatEvent>(_initialize);
    on<SendMessageEvent>(_sendMessage);
    on<RetryReplyEvent>(_retry);
    on<ConfirmClassificationEvent>(_confirmClassification);
    on<AnswerQuestionEvent>((event, emit) async {
      final chat = state.chat;
      if (chat == null) return;
      final updated = await _chatRepository.answerQuestion(
        chat.id,
        event.question,
        event.answer,
        languageCode: event.languageCode,
      );
      emit(_existing(updated, aiMode: state.aiMode));
    });
    on<DismissAlarmEvent>((event, emit) async {
      final chat = state.chat;
      if (chat == null) return;
      final updated = await _chatRepository.dismissAlarm(chat.id);
      emit(_existing(updated, aiMode: state.aiMode));
    });
    on<SettleGuessEvent>((event, emit) async {
      final chat = state.chat;
      if (chat == null) return;
      final updated = await _chatRepository.settleGuess(
        chat.id,
        event.guess,
        keep: event.keep,
      );
      emit(_existing(updated, aiMode: state.aiMode));
    });
    on<CorrectItemEvent>((event, emit) async {
      final chat = state.chat;
      if (chat == null) return;
      final updated = await _chatRepository.correctItem(chat.id, event.change);
      emit(_existing(updated, aiMode: state.aiMode));
    });
    on<EditPieceEvent>((event, emit) async {
      final chat = state.chat;
      if (chat == null || event.edits.isEmpty) return;
      final before = _chatRepository.snapshotOf(chat.id);
      ChatWithMessages? updated;
      for (final e in event.edits) {
        updated = await _chatRepository.editPiece(
          chat.id,
          e,
          languageCode: event.languageCode,
        );
      }
      emit(_existing(updated!, aiMode: state.aiMode, related: state.related));
      event.onDone?.call(before);
    });
    on<UndoPiecesEvent>((event, emit) async {
      final chat = state.chat;
      if (chat == null || chat.id != event.snapshot.chat.id) return;
      final updated = await _chatRepository.restorePieces(event.snapshot);
      emit(_existing(updated, aiMode: state.aiMode, related: state.related));
    });
    on<ChangeEntryEvent>(_changeEntry);
    on<UpdateDetailsEvent>(_updateDetails);
    on<SummarizeChatEvent>(_summarize);
    on<DeleteChatEvent>(_delete);
    on<EntryRefinedEvent>((event, emit) async {
      final chat = state.chat;
      // A turn under way shows the refined entry when it ends.
      if (chat == null || chat.id != event.chatId || state.isLoading) return;
      try {
        final updated = await _chatRepository.getChatWithMessages(chat.id);
        if (state.isLoading) return;
        emit(
          _existing(
            updated,
            aiMode: state.aiMode,
            related: state.related,
            canRetry: state.canRetry,
          ),
        );
      } catch (e) {
        debugPrint('Refined entry not shown: $e');
      }
    });
    // The models read the entry in the background after it was saved: what
    // they add shows on the receipt once they are done.
    _refined = _chatRepository.refined.listen(
      (id) => add(EntryRefinedEvent(id)),
    );
  }

  late final StreamSubscription<String> _refined;

  @override
  Future<void> close() async {
    await _refined.cancel();
    return super.close();
  }

  final bool Function() _canLog;
  final SafetyService _safety;

  AiMode get _aiMode => _chatRepository.aiMode;

  /// Words any safety rule picks up. They are always sent and answered as
  /// usual, plan or no plan: no paywall ever stands in front of safety
  /// text.
  bool _touchesSafety(String text) =>
      _safety.assess(text) != SafetyLevel.none ||
      _safety.strokeSigns(text) ||
      _safety.numbnessNeedsDoctorToday(text) ||
      _safety.rectalBleeding(text) ||
      _safety.backRedFlag(text) != null ||
      (_safety.aboutChild(text) && _safety.childNeedsDoctorToday(text));

  Future<void> _initialize(
    InitialChatEvent event,
    Emitter<ChatState> emit,
  ) async {
    if (event.isNewChat) {
      emit(NewChatState(aiMode: _aiMode));
      return;
    }
    try {
      final chat = await _chatRepository.getChatWithMessages(event.chatId!);
      // Left with a message and no reply (the app closed while it failed).
      emit(
        _existing(chat, canRetry: ChatRepository.awaitsReply(chat.messages)),
      );
    } catch (e) {
      emit(NewChatState(aiMode: _aiMode));
    }
  }

  /// The questions under the latest reply; while urgent help is advised,
  /// only "do you have it now?" (ChatRepository.alarmQuestions).
  /// Worked out here once per turn, not in the page's build. None either
  /// while the answer to the first reply's question is still to come: the
  /// entry is classified once that is answered.
  ///
  /// "You mentioned chest pain. Do you have it now?" comes first: the
  /// banner stays until it is answered.
  ///
  /// [onReceipt]: a journal entry shown as its receipt. The first reply is
  /// not in view there, so a question it asks ("Is it more sharp, dull or
  /// stiff?") does not hold back the receipt's own ("Which knee?").
  List<ClarifyQuestion> _questions(
    ChatWithMessages chat,
    SafetyLevel safety, {
    bool onReceipt = false,
  }) => safety != SafetyLevel.none
      ? _chatRepository.alarmQuestions(chat.chat)
      : Clarifier.capped(chat.chat.id, [
          // "A question for your GP or pharmacist. Add it to your list?"
          ..._chatRepository.listQuestions(chat.chat),
          if (onReceipt ||
              EntrySettling.settledAt(
                    chat.messages,
                    confirmed: chat.chat.classificationConfirmed,
                    now: clock.now(),
                  ) !=
                  null)
            ..._chatRepository.openQuestions(chat.chat),
        ]);

  ExistingChatState _existing(
    ChatWithMessages chat, {
    AiMode? aiMode,
    String? errorKey,
    List<RelatedEntry>? related,
    SafetyLevel? safety,
    bool canRetry = false,
  }) {
    final level = safety ?? _chatRepository.safetyFor(chat);
    final receipt = chat.chat.isClassified
        ? _chatRepository.receiptFor(chat.chat)
        : null;
    final questions = _questions(
      chat,
      level,
      onReceipt: receipt != null && !receipt.question,
    );
    return ExistingChatState(
      chat: chat,
      related: related ?? _chatRepository.findRelated(chat.id),
      safety: level,
      aiMode: aiMode ?? _aiMode,
      errorKey: errorKey,
      questions: questions,
      canRetry: canRetry,
      alarmNote: _chatRepository.alarmNote(
        chat.id,
        locale: Intl.getCurrentLocale(),
      ),
      receipt: receipt,
      // The pieces of a journal entry, not of a question to the app, and
      // not while urgent help is advised.
      pieces: receipt == null || receipt.question || level != SafetyLevel.none
          ? null
          : _chatRepository.piecesFor(
              chat.chat,
              asks: questions,
              receipt: receipt,
            ),
    );
  }

  Future<void> _sendMessage(
    SendMessageEvent event,
    Emitter<ChatState> emit,
  ) async {
    final text = event.message.trim();
    if (text.isEmpty || state.isLoading) {
      if (event.firstLine) FirstLine.release();
      return;
    }
    // Trial over and no plan: nothing new is stored, the words go back in
    // the field, and the page offers the plans. Safety words go through,
    // and so do questions about the user's own data or the app.
    if (!_canLog() &&
        !_touchesSafety(text) &&
        !await _chatRepository.isFreeQuestion(text)) {
      if (event.firstLine) FirstLine.release();
      final chat = state.chat;
      emit(
        chat == null
            ? NewChatState(aiMode: _aiMode, unsentText: text, needsPlan: true)
            : ExistingChatState(
                chat: chat,
                related: state.related,
                safety: state.safety,
                aiMode: state.aiMode,
                questions: state.questions,
                canRetry: state.canRetry,
                unsentText: text,
                needsPlan: true,
                receipt: state.receipt,
                pieces: state.pieces,
              ),
      );
      return;
    }
    final chatId = state.chat?.id;
    try {
      await _turn(
        emit,
        pending: text,
        run: (onPartial) => chatId == null && !event.draft.isEmpty
            // Built (partly) by tapping: the words and the taps, one entry.
            ? _chatRepository.saveEntry(
                content: text,
                languageCode: event.languageCode,
                onPartial: onPartial,
                at: event.at,
                things: event.things,
                draft: event.draft,
              )
            : _chatRepository.sendMessage(
                chatId: chatId,
                content: text,
                languageCode: event.languageCode,
                onPartial: onPartial,
                at: chatId == null ? event.at : null,
                things: chatId == null ? event.things : const [],
              ),
      );
    } finally {
      if (event.firstLine) FirstLine.release(tried: true);
    }
  }

  Future<void> _retry(RetryReplyEvent event, Emitter<ChatState> emit) async {
    final chat = state.chat;
    if (chat == null || state.isLoading) return;
    await _turn(
      emit,
      run: (onPartial) => _chatRepository.retryReply(
        chatId: chat.id,
        languageCode: event.languageCode,
        onPartial: onPartial,
      ),
    );
  }

  /// Shows the turn while it runs, then the entry; on a failure the message
  /// is kept (a new entry when it was the first) and can be tried again.
  Future<void> _turn(
    Emitter<ChatState> emit, {
    String? pending,
    required Future<ChatTurnResult> Function(void Function(String) onPartial)
    run,
  }) async {
    final previous = state;
    LoadingMessageState loading({String? partial}) => LoadingMessageState(
      chat: previous.chat,
      pendingMessage: pending,
      partialReply: partial,
      related: previous.related,
      safety: previous.safety,
      aiMode: _aiMode,
      questions: previous.questions,
      receipt: previous.receipt,
      pieces: previous.pieces,
    );
    emit(loading());

    try {
      final result = await run((partial) {
        if (!emit.isDone) emit(loading(partial: partial));
      });
      emit(
        _existing(
          result.chat,
          related: result.related,
          safety: result.safety,
          aiMode: result.mode,
        ),
      );
    } on ReplyFailedException catch (e) {
      debugPrint('Failed to send message: $e');
      try {
        final chat = await _chatRepository.getChatWithMessages(e.chatId);
        emit(_existing(chat, errorKey: 'chat.error_send', canRetry: true));
      } catch (_) {
        emit(_failed(previous, pending));
      }
    } catch (e) {
      debugPrint('Failed to send message: $e');
      emit(_failed(previous, pending));
    }
  }

  /// Nothing was stored: the entry as it was, the text back in the field.
  ChatState _failed(ChatState previous, String? pending) {
    final chat = previous.chat;
    return chat == null
        ? NewChatState(
            aiMode: _aiMode,
            errorKey: 'chat.error_send',
            unsentText: pending,
          )
        : _existing(
            chat,
            errorKey: 'chat.error_send',
            canRetry: previous.canRetry,
          );
  }

  Future<void> _confirmClassification(
    ConfirmClassificationEvent event,
    Emitter<ChatState> emit,
  ) async {
    final chat = state.chat;
    if (chat == null) return;
    final updated = await _chatRepository.confirmClassification(
      chat.id,
      domain: event.domain,
      tag: event.tag,
      others: event.others,
      links: event.links,
    );
    emit(_existing(updated, aiMode: state.aiMode));
  }

  Future<void> _updateDetails(
    UpdateDetailsEvent event,
    Emitter<ChatState> emit,
  ) async {
    final chat = state.chat;
    if (chat == null) return;
    final updated = await _chatRepository.updateDetails(
      chat.id,
      title: event.title,
      severity: event.severity,
    );
    emit(_existing(updated, aiMode: state.aiMode));
  }

  Future<void> _changeEntry(
    ChangeEntryEvent event,
    Emitter<ChatState> emit,
  ) async {
    final chat = state.chat;
    if (chat == null || state.isLoading) return;
    final before = state;
    emit(_busy(before));
    try {
      final updated = await _chatRepository.changeEntry(
        chat.id,
        at: event.at,
        words: event.words,
        languageCode: event.languageCode,
      );
      emit(
        _existing(
          updated,
          aiMode: before.aiMode,
          canRetry: ChatRepository.awaitsReply(updated.messages),
        ),
      );
      event.onDone?.call();
    } catch (e) {
      debugPrint('Entry not changed: $e');
      // Everything is as it was (ChatRepository puts it back).
      emit(
        _existing(
          await _chatRepository.getChatWithMessages(chat.id),
          aiMode: before.aiMode,
          errorKey: 'entry_view.change_failed',
          canRetry: before.canRetry,
        ),
      );
    }
  }

  /// [before], with work under way.
  ExistingChatState _busy(ChatState before) => ExistingChatState(
    chat: before.chat!,
    isLoading: true,
    related: before.related,
    safety: before.safety,
    aiMode: before.aiMode,
    questions: before.questions,
    canRetry: before.canRetry,
    receipt: before.receipt,
    pieces: before.pieces,
  );

  Future<void> _summarize(
    SummarizeChatEvent event,
    Emitter<ChatState> emit,
  ) async {
    final chat = state.chat;
    if (chat == null || state.isLoading) return;
    final before = state;
    emit(_busy(before));
    try {
      final updated = await _chatRepository.summarize(
        chat.id,
        languageCode: event.languageCode,
      );
      emit(
        _existing(updated, aiMode: before.aiMode, canRetry: before.canRetry),
      );
    } catch (e) {
      debugPrint('Failed to summarize: $e');
      emit(
        _existing(
          chat,
          aiMode: before.aiMode,
          errorKey: 'chat.error_summary',
          canRetry: before.canRetry,
        ),
      );
    }
  }

  Future<void> _delete(DeleteChatEvent event, Emitter<ChatState> emit) async {
    final chat = state.chat;
    if (chat != null) await _chatRepository.deleteChat(chat.id);
    emit(ChatDeletedState());
  }
}
