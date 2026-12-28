import 'package:advice_log/services/llm/on_device_models.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';

/// Which on-device model to run: an app model id, or one of the candidates
/// below that are being evaluated.
const testModelId = String.fromEnvironment(
  'TEST_MODEL',
  defaultValue: 'gemma-4-e2b',
);

/// Other models from the LiteRT-LM catalog, evaluated for a model mix.
final candidateModels = {
  'qwen3-0.6b': OnDeviceModelOption(
    id: 'qwen3-0.6b',
    displayName: 'Qwen3 0.6B',
    descriptionKey: 'ai.model_qwen_desc',
    variant: LiteRtLmModels.qwen3_0_6b.dynamicInt4,
    contextTokens: 2048,
  ),
  'lfm2.5-230m': OnDeviceModelOption(
    id: 'lfm2.5-230m',
    displayName: 'LFM2.5 230M',
    descriptionKey: 'ai.model_qwen_desc',
    variant: LiteRtLmModels.lfm2_5_230m.int4,
    contextTokens: 2048,
  ),
  'gemma-4-e4b': OnDeviceModelOption(
    id: 'gemma-4-e4b',
    displayName: 'Gemma 4 E4B',
    descriptionKey: 'ai.model_gemma_desc',
    variant: LiteRtLmModels.gemma4E4bIt.generic,
    contextTokens: 2048,
  ),
};

OnDeviceModelOption get testModel =>
    OnDeviceModels.byId(testModelId) ?? candidateModels[testModelId]!;
