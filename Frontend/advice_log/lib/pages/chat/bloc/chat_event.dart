part of 'chat_bloc.dart';

abstract class ChatEvent {}

class InitialChatEvent extends ChatEvent {
  final String? chatId;
  bool get isNewChat => chatId == null;

  InitialChatEvent({this.chatId});
}

class SendMessageEvent extends ChatEvent {
  final String message;
  final String languageCode;

  /// A missed day written later: the entry is dated then (new entries
  /// only).
  final DateTime? at;

  /// Tapped on the Write sheet for the day (new entries only).
  final List<String> things;

  /// What was tapped on the Write sheet: joins the words in one entry.
  final EntryDraft draft;

  SendMessageEvent({
    required this.message,
    this.languageCode = 'en',
    this.at,
    this.things = const [],
    this.draft = const EntryDraft([]),
    this.firstLine = false,
  });

  /// The line from onboarding: the sender took it ([FirstLine.claim]), and
  /// it is given back once this is handled.
  final bool firstLine;
}

/// The user agreed with the suggested classification, or corrected it.
class ConfirmClassificationEvent extends ChatEvent {
  final HealthDomain? domain;
  final String? tag;

  /// Other topics of the entry; null keeps them as they are.
  final List<Topic>? others;

  /// Complaints linked to a long-term condition; null keeps them.
  final Map<String, String>? links;

  ConfirmClassificationEvent({this.domain, this.tag, this.others, this.links});
}

class UpdateDetailsEvent extends ChatEvent {
  final String? title;
  final int? severity;

  UpdateDetailsEvent({this.title, this.severity});
}

class SummarizeChatEvent extends ChatEvent {
  final String languageCode;

  SummarizeChatEvent({this.languageCode = 'en'});
}

class DeleteChatEvent extends ChatEvent {}

/// "Try again" after a failed reply: answers the kept message once more.
class RetryReplyEvent extends ChatEvent {
  final String languageCode;

  RetryReplyEvent({this.languageCode = 'en'});
}

/// "This wasn't an emergency" on the banner, confirmed.
class DismissAlarmEvent extends ChatEvent {}

/// The user tapped an answer to one of the app's questions.
class AnswerQuestionEvent extends ChatEvent {
  final ClarifyQuestion question;
  final ClarifyAnswer answer;
  final String languageCode;

  AnswerQuestionEvent(this.question, this.answer, {this.languageCode = 'en'});
}

/// A dotted guess on the receipt tapped: kept as a complaint, or left out.
class SettleGuessEvent extends ChatEvent {
  final Topic guess;
  final bool keep;

  SettleGuessEvent(this.guess, {required this.keep});
}

/// One change from the receipt's corrections sheet.
class CorrectItemEvent extends ChatEvent {
  final ReceiptCorrection change;

  CorrectItemEvent(this.change);
}

/// The models refined the entry [chatId] in the background after it was
/// saved (ChatRepository.refined): the page shows it again.
class EntryRefinedEvent extends ChatEvent {
  final String chatId;

  EntryRefinedEvent(this.chatId);
}

/// One piece of the entry changed on its receipt. [onDone] gets how the
/// pieces stood before, for "Undo".
class EditPieceEvent extends ChatEvent {
  final List<PieceEdit> edits;
  final String languageCode;
  final void Function(EntrySnapshot before)? onDone;

  EditPieceEvent(this.edits, {this.languageCode = 'en', this.onDone});
}

/// "Undo": the pieces as they were.
class UndoPiecesEvent extends ChatEvent {
  final EntrySnapshot snapshot;

  UndoPiecesEvent(this.snapshot);
}

/// The entry corrected: another date and time ([at]), other first [words].
/// [onDone]: it is stored.
class ChangeEntryEvent extends ChatEvent {
  final DateTime? at;
  final String? words;
  final String languageCode;
  final void Function()? onDone;

  ChangeEntryEvent({
    this.at,
    this.words,
    this.languageCode = 'en',
    this.onDone,
  });
}
