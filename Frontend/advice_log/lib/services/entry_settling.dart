import 'package:advice_log/models/message.dart';
import 'package:advice_log/services/period_summary.dart';

/// When an entry's topics are settled.
///
/// The first message gives a first guess. When the assistant's first reply
/// asks something ("any pain afterwards?"), the entry is classified again
/// once the user has answered, from everything they wrote; only then are
/// the topics shown, and the cards that depend on them (similar entries,
/// "is this right?", questions about a condition) appear under the reply
/// to that answer. A first reply that asks nothing settles the entry at
/// once.
class EntrySettling {
  const EntrySettling._();

  /// How long an unanswered question holds the entry back.
  static const Duration patience = Duration(hours: 1);

  /// Whether an assistant reply asks the user something.
  static bool asks(String reply) => reply.contains('?');

  /// Index in [messages] of the assistant reply after which the entry's
  /// topics are settled, or null while the answer to the first reply's
  /// question (or the reply to that answer) is still to come. [confirmed]:
  /// the user set the topics themselves. With [now], a question left
  /// unanswered for [patience] stops holding the entry back: the first
  /// guess is shown, and can be corrected.
  static int? settledAt(
    List<Message> messages, {
    bool confirmed = false,
    DateTime? now,
  }) {
    int? next(bool Function(Message) test, int from) {
      for (var i = from; i < messages.length; i++) {
        if (test(messages[i])) return i;
      }
      return null;
    }

    final own = PeriodFacts.ownMessages(messages).toSet();
    bool isOwn(Message m) => own.contains(m);

    final firstWords = next(isOwn, 0);
    if (firstWords == null) return null;
    final firstReply = next((m) => !m.isByUser, firstWords + 1);
    if (firstReply == null) return null;
    if (confirmed || !asks(messages[firstReply].content)) return firstReply;
    final answer = next(isOwn, firstReply + 1);
    if (answer == null) {
      final waited = now?.difference(messages[firstReply].timestamp);
      return waited != null && waited > patience ? firstReply : null;
    }
    return next((m) => !m.isByUser, answer + 1);
  }

  /// Whether the user's latest message in [messages] answers the first
  /// reply's question and the entry is to be classified again: the answer
  /// is there, the reply to it not yet.
  static bool answering(List<Message> messages) {
    final own = PeriodFacts.ownMessages(messages);
    if (own.length != 2 || !identical(own.last, messages.last)) return false;
    final firstReply = messages
        .skipWhile((m) => !identical(m, own.first))
        .firstWhere((m) => !m.isByUser, orElse: () => own.first);
    return !firstReply.isByUser && asks(firstReply.content);
  }
}
