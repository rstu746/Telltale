/// Conversational tone of the assistant (mirrors the backend `set_tone` node).
enum AiTone {
  neutral(
    'neutral',
    'You are a calm, professional health journaling assistant.',
  ),
  empathetic(
    'empathetic',
    'You are a warm, caring health journaling assistant who responds with empathy.',
  ),
  direct('direct', 'You are a concise and direct health journaling assistant.'),
  encouraging(
    'encouraging',
    'You are an upbeat, supportive health journaling assistant.',
  );

  const AiTone(this.id, this.instruction);

  final String id;

  /// System prompt fragment sent to the language model.
  final String instruction;

  String get labelKey => 'tone.$id';
  String get descriptionKey => 'tone.${id}_desc';

  static AiTone fromId(String? id) => AiTone.values.firstWhere(
    (tone) => tone.id == id,
    orElse: () => AiTone.neutral,
  );
}
