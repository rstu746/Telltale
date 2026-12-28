import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/llm/on_device_llm_engine.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';

/// What can write text for the user right now.
enum AiMode {
  /// Downloaded model on the phone ("Writing help"). Private.
  onDevice,

  /// No model: rules only. Private.
  guided,
}

/// The optional on-device model, used only for "Writing help": the report's
/// summary paragraph when the user asks for it. Replies, tags and patterns
/// never come from a model.
class AiEngineRouter {
  AiEngineRouter({required this.onDeviceModels, required this._onDevice});

  final OnDeviceModelService onDeviceModels;
  final OnDeviceLlmEngine _onDevice;

  AiMode get mode =>
      onDeviceModels.state.value.isReady ? AiMode.onDevice : AiMode.guided;

  /// The model, or null when it isn't downloaded.
  LlmEngine? get engine => mode == AiMode.onDevice ? _onDevice : null;

  String get modelName => engine?.displayName ?? '';
}
