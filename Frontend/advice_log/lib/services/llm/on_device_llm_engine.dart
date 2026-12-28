import 'dart:async';

import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';

/// Runs the downloaded model on the phone through LiteRT-LM.
/// No conversation text ever leaves the device.
class OnDeviceLlmEngine implements LlmEngine {
  OnDeviceLlmEngine(this._models);

  final OnDeviceModelService _models;

  /// The phone runs one generation at a time; calls queue up here.
  Future<void> _queue = Future.value();

  /// One sampler for every conversation: LiteRT-LM keeps the sampler of the
  /// first generation for the whole loaded model, so chat and JSON calls
  /// must agree. Low temperature keeps classifications stable and replies
  /// calm, which suits a health journal.
  static const double _temperature = 0.3;
  static const int _topK = 20;
  static const double _topP = 0.9;

  /// Rough characters-per-token ratio used to keep prompts in the window.
  static const double _charsPerToken = 3.5;

  @override
  LlmLocation get location => LlmLocation.device;

  @override
  String get displayName => _models.state.value.model?.displayName ?? '';

  int get _contextTokens => _models.state.value.model?.contextTokens ?? 2048;

  /// How long one answer may take, loading the model included. After it the
  /// app answers from its own lists, so a model that hangs never keeps an
  /// entry waiting.
  @visibleForTesting
  static Duration limit = const Duration(seconds: 60);

  /// A generation went over [limit] and still runs: the phone can't take
  /// another one until it ends.
  bool _stuck = false;

  Future<T> _serialized<T>(Future<T> Function() task) {
    final result = _queue.then((_) => limited(task));
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  @visibleForTesting
  Future<T> limited<T>(Future<T> Function() task) {
    if (_stuck) throw const LlmException('Still busy with an earlier answer');
    var late = false;
    final running = task().whenComplete(() {
      if (late) _stuck = false;
    });
    return running.timeout(
      limit,
      onTimeout: () {
        late = _stuck = true;
        throw const LlmException('Took too long');
      },
    );
  }

  @override
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  }) {
    return _serialized(() async {
      final maxOut = maxOutputTokens ?? 256;
      final turns = fitToWindow(
        system: system,
        history: history,
        contextTokens: _contextTokens,
        maxOutputTokens: maxOut,
      );
      if (turns.isEmpty || !turns.last.isUser) {
        throw const LlmException('Conversation must end with the user');
      }

      final model = await _load();
      InferenceChat? chat;
      try {
        chat = await model.openChat(
          systemInstruction: system,
          maxOutputTokens: maxOut,
          temperature: _temperature,
          topK: _topK,
          topP: _topP,
        );
        // LiteRT-LM merges replayed chunks into one pending message, so
        // earlier turns go in as a labelled transcript instead. This also
        // makes an entry resumed after an app restart behave like a live one.
        await chat.addQueryChunk(
          Message.text(text: buildPrompt(turns), isUser: true),
        );
        final reply = StringBuffer();
        await for (final response in chat.generateChatResponseAsync()) {
          if (response is TextResponse) {
            reply.write(response.token);
            if (!_stuck) onPartial?.call(cleanReply(reply.toString()));
          }
        }
        final text = cleanReply(reply.toString());
        if (text.isEmpty) throw const LlmException('Empty reply');
        return text;
      } on LlmException {
        rethrow;
      } catch (e) {
        throw LlmException('On-device generation failed: $e');
      } finally {
        await chat?.close();
      }
    });
  }

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) {
    return _serialized(() async {
      final model = await _load();
      final format = ResponseFormat.jsonSchema(schema);
      // Constrained decoding where the platform supports it; otherwise ask
      // for JSON and parse the reply.
      final constrained = model.refusalFor(format) == null;
      InferenceChat? chat;
      try {
        chat = await model.openChat(
          systemInstruction: constrained
              ? system
              : '$system Respond with one JSON object only, no prose.',
          maxOutputTokens: maxOutputTokens ?? 200,
          temperature: _temperature,
          topK: _topK,
          topP: _topP,
          responseFormat: constrained ? format : null,
        );
        await chat.addQueryChunk(Message.text(text: prompt, isUser: true));
        final reply = StringBuffer();
        await for (final response in chat.generateChatResponseAsync()) {
          if (response is TextResponse) reply.write(response.token);
        }
        final json = extractJson(reply.toString());
        if (json == null) throw const LlmException('Model returned no JSON');
        return json;
      } on LlmException {
        rethrow;
      } catch (e) {
        throw LlmException('On-device JSON generation failed: $e');
      } finally {
        await chat?.close();
      }
    });
  }

  Future<InferenceModel> _load() async {
    try {
      return await _models.model();
    } catch (e) {
      throw LlmException('Model not available: $e');
    }
  }

  /// The user message sent to the model: the latest message, preceded by
  /// the earlier turns as a transcript when there are any.
  @visibleForTesting
  static String buildPrompt(List<LlmTurn> turns) {
    final latest = turns.last.text;
    if (turns.length == 1) return latest;
    final transcript = turns
        .sublist(0, turns.length - 1)
        .map((t) => '${t.isUser ? 'User' : 'Assistant'}: ${t.text}')
        .join('\n');
    return 'Earlier in this conversation:\n$transcript\n\n'
        'The user now says: $latest\n\n'
        'Reply to the user\'s latest message, taking the earlier '
        'conversation into account.';
  }

  /// Keeps the most recent turns that fit the context window, always ending
  /// with the user's message and starting with a user turn.
  @visibleForTesting
  static List<LlmTurn> fitToWindow({
    required String system,
    required List<LlmTurn> history,
    required int contextTokens,
    required int maxOutputTokens,
  }) {
    int tokens(String text) => (text.length / _charsPerToken).ceil() + 4;

    // Leave room for the reply, the system prompt and a safety margin for
    // chat-template tokens and the runtime's smallest prefill block.
    var budget = contextTokens - maxOutputTokens - tokens(system) - 160;
    final kept = <LlmTurn>[];
    for (final turn in history.reversed) {
      final cost = tokens(turn.text);
      if (kept.isNotEmpty && cost > budget) break;
      kept.insert(0, turn);
      budget -= cost;
    }
    while (kept.length > 1 && !kept.first.isUser) {
      kept.removeAt(0);
    }
    return kept;
  }

  /// Strips chat-template artefacts some small models emit.
  @visibleForTesting
  static String cleanReply(String text) => text
      .replaceAll(RegExp(r'<\|?(end_of_turn|im_end|eot_id|endoftext)\|?>'), '')
      .replaceAll(RegExp(r'<end_of_turn>|<eos>'), '')
      .trim();
}
