part of 'chat_bloc.dart';

abstract class ChatState {
  final ChatWithMessages? chat;
  final bool isLoading;
  final List<RelatedEntry> related;
  final SafetyLevel safety;

  /// Which assistant answers (on-device model, guided questions or cloud).
  final AiMode aiMode;

  /// Message being sent, shown immediately while waiting for the reply.
  final String? pendingMessage;

  /// The reply generated so far, while the model is still writing.
  final String? partialReply;

  /// Translation key of an error to show once.
  final String? errorKey;

  /// The app's open questions about the entry, worked out once per turn
  /// (not on every streamed token).
  final List<ClarifyQuestion> questions;

  /// The reply to the last message failed. The message is kept and can be
  /// answered again ("Try again").
  final bool canRetry;

  /// Text that could not be sent before any entry was made, to put back in
  /// the input field.
  final String? unsentText;

  /// The dated note on an entry whose alarm the user cleared ("This
  /// wasn't an emergency"). On the entry only, never in the report.
  final String? alarmNote;

  /// The trial has ended and there is no plan: what was typed was not
  /// stored (it is in [unsentText]) and the page offers the plans. Never
  /// set for words a safety rule picks up; those are sent as always.
  final bool needsPlan;

  /// What was stored from the entry, shown instead of the chat reply.
  final EntryReceipt? receipt;

  /// The receipt's pieces, each to tap and change, the open detail and
  /// day questions folded in as empty ones.
  final EntryPieces? pieces;

  ChatState({
    this.chat,
    this.isLoading = false,
    this.related = const [],
    this.safety = SafetyLevel.none,
    this.aiMode = AiMode.guided,
    this.pendingMessage,
    this.partialReply,
    this.errorKey,
    this.questions = const [],
    this.canRetry = false,
    this.unsentText,
    this.alarmNote,
    this.needsPlan = false,
    this.receipt,
    this.pieces,
  });
}

class InitialChatState extends ChatState {}

class NewChatState extends ChatState {
  NewChatState({
    super.aiMode,
    super.errorKey,
    super.unsentText,
    super.needsPlan,
  });
}

class ExistingChatState extends ChatState {
  ExistingChatState({
    required ChatWithMessages super.chat,
    super.isLoading,
    super.related,
    super.safety,
    super.aiMode,
    super.errorKey,
    super.questions,
    super.canRetry,
    super.alarmNote,
    super.unsentText,
    super.needsPlan,
    super.receipt,
    super.pieces,
  });
}

class LoadingMessageState extends ChatState {
  LoadingMessageState({
    super.chat,
    super.pendingMessage,
    super.partialReply,
    super.related,
    super.safety,
    super.aiMode,
    super.questions,
    super.receipt,
    super.pieces,
  }) : super(isLoading: true);
}

class ChatDeletedState extends ChatState {}
