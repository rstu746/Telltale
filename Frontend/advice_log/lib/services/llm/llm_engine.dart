import 'dart:convert';

/// The first JSON object in a model reply, or null.
Map<String, dynamic>? extractJson(String text) {
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start < 0 || end <= start) return null;
  try {
    final decoded = jsonDecode(text.substring(start, end + 1));
    return decoded is Map<String, dynamic> ? decoded : null;
  } catch (_) {
    return null;
  }
}

/// A single message in a conversation sent to a language model.
class LlmTurn {
  final bool isUser;
  final String text;

  const LlmTurn({required this.isUser, required this.text});
}

class LlmException implements Exception {
  final String message;
  const LlmException(this.message);

  @override
  String toString() => 'LlmException: $message';
}

/// Where the language model runs. Used for privacy messaging in the UI.
enum LlmLocation {
  /// On this phone. Nothing leaves the device.
  device,

  /// A remote API. Not used: the app has no cloud model. Kept so the
  /// privacy checks that refuse anything but [device] stay in place.
  cloud,
}

/// A language model the assistant can talk to.
///
/// The one implementation is [OnDeviceLlmEngine]: nothing leaves the phone.
abstract class LlmEngine {
  LlmLocation get location;

  /// Human readable model name, e.g. "Gemma 4 E2B".
  String get displayName;

  /// Generates a reply to [history] (oldest first; the last turn is the
  /// user's). [onPartial] receives the reply so far while it is generated.
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  });

  /// Generates a JSON object that follows [schema] (a JSON Schema object).
  /// Engines that can, constrain decoding to the schema.
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  });
}
