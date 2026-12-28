import 'package:advice_log/services/local_format.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';

/// A language model the user can download to run on their phone.
///
/// Only models with an open licence (Apache 2.0) that download without a
/// Hugging Face account are offered, so every user can install them.
class OnDeviceModelOption {
  final String id;
  final String displayName;

  /// Translation key of a short description.
  final String descriptionKey;
  final InferenceVariant variant;

  /// Context window (prompt + history + reply) in tokens.
  final int contextTokens;
  final bool recommended;

  const OnDeviceModelOption({
    required this.id,
    required this.displayName,
    required this.descriptionKey,
    required this.variant,
    required this.contextTokens,
    this.recommended = false,
  });

  int get sizeBytes => variant.file?.sizeBytes ?? 0;

  String get sizeLabel => '${LocalFormat.decimal(sizeBytes / 1e9)} GB';

  /// File name the model is stored under on the device.
  String get fileName => variant.file?.installFilename ?? id;

  /// Model id used by flutter_edge_ai: the file name without extension.
  String get modelId {
    final dot = fileName.lastIndexOf('.');
    return dot > 0 ? fileName.substring(0, dot) : fileName;
  }
}

class OnDeviceModels {
  /// Best quality: multilingual (good Dutch), structured output, 2.6 GB
  /// download, about 2.2 GB peak memory on CPU.
  static final OnDeviceModelOption gemma4 = OnDeviceModelOption(
    id: 'gemma-4-e2b',
    displayName: 'Gemma 4 E2B',
    descriptionKey: 'ai.model_gemma_desc',
    variant: LiteRtLmModels.gemma4E2bIt.generic,
    // Above 2048 tokens Gemma 4 runs its GPU activations at float32, which
    // needs much more GPU memory and makes phones fall back to the slower
    // CPU. Older turns are trimmed to fit (see OnDeviceLlmEngine).
    contextTokens: 2048,
    recommended: true,
  );

  /// Smaller download (1.6 GB) and a little faster; weaker at Dutch.
  /// Measured peak memory is similar to Gemma 4 (about 2.5 GB on CPU).
  static final OnDeviceModelOption qwen = OnDeviceModelOption(
    id: 'qwen-2.5-1.5b',
    displayName: 'Qwen 2.5 1.5B',
    descriptionKey: 'ai.model_qwen_desc',
    variant: LiteRtLmModels.qwen2_5_1_5bInstruct.q8Ekv4096,
    contextTokens: 2048,
  );

  static final List<OnDeviceModelOption> all = [gemma4, qwen];

  static OnDeviceModelOption? byId(String? id) {
    for (final option in all) {
      if (option.id == id) return option;
    }
    return null;
  }
}
