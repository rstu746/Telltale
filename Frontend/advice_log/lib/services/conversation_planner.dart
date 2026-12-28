/// What the assistant's next reply should do.
enum ReplyMove {
  /// First reply to a fresh topic: react and ask one specific question.
  ask,

  /// React, and ask one question only if it would change the advice.
  askOrAdvise,

  /// No more questions: connect the dots and give practical advice.
  advise,

  /// Advice was already given: respond naturally to the new message.
  followUp,
}

class ConversationPlan {
  final ReplyMove move;

  /// Questions the assistant already asked in this entry (never ask again).
  final List<String> askedQuestions;

  const ConversationPlan(this.move, this.askedQuestions);
}

/// Decides how the conversation moves on, so a small on-device model doesn't
/// keep interviewing the user. Deterministic and cheap; the model only words
/// the reply.
class ConversationPlanner {
  /// Follow-up questions per entry before the assistant gives advice. This
  /// is a journal first: one good question, then move on.
  static const int maxQuestions = 1;

  static final RegExp _sentence = RegExp(r'[^.!?\n]*\?');

  /// [turns] is the entry so far as (isUser, text), ending with the user's
  /// latest message. [hasEarlierContext] is true when the user logged
  /// something else recently that this entry may continue.
  static ConversationPlan plan(
    List<(bool, String)> turns, {
    bool hasEarlierContext = false,
  }) {
    final assistantTurns = [
      for (final (isUser, text) in turns)
        if (!isUser) text,
    ];
    final asked = [
      for (final text in assistantTurns)
        for (final m in _sentence.allMatches(text)) m.group(0)!.trim(),
    ].where((q) => q.length > 3).toList();
    final questionTurns = assistantTurns.where((t) => t.contains('?')).length;
    final advised = assistantTurns.any((t) => !t.contains('?'));
    final latest = turns.isEmpty ? '' : turns.last.$2;

    final ReplyMove move;
    if (assistantTurns.isEmpty && !hasEarlierContext && !latest.contains('?')) {
      // A fresh topic: understand it before advising.
      move = ReplyMove.ask;
    } else if (advised) {
      move = ReplyMove.followUp;
    } else if (questionTurns >= maxQuestions || latest.contains('?')) {
      // Enough questions, or the user asked something: answer it.
      move = ReplyMove.advise;
    } else {
      move = ReplyMove.askOrAdvise;
    }
    return ConversationPlan(move, asked);
  }
}
