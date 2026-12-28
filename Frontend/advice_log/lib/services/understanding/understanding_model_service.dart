import 'dart:async';

import 'package:advice_log/services/llm/model_integrity.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/understanding/situation_classifier.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';

/// The small on-device model (EmbeddingGemma 2, 270M, 165 MB) that
/// recognises what an entry is about when no keyword matches ("voel me
/// als een leeggelopen ballon" → tiredness). It turns text into numbers and
/// [SituationClassifier] picks the situation; it never writes text, so it
/// can't give advice itself. Everything runs on the phone.
class UnderstandingModelService {
  UnderstandingModelService({
    required this._models,
    required this._readInstalled,
    required this._writeInstalled,
    Future<String> Function()? loadClassifier,
  }) : _loadClassifier =
           loadClassifier ??
           (() => rootBundle.loadString(SituationClassifier.asset));

  final OnDeviceModelService _models;
  final bool Function() _readInstalled;
  final Future<void> Function(bool) _writeInstalled;
  final Future<String> Function() _loadClassifier;

  static final LiteRtEmbedderVariant variant =
      LiteRtEmbedders.embeddinggemma2Text270m.generic;

  int get sizeBytes => variant.model.sizeBytes;

  final ValueNotifier<OnDeviceState> state = ValueNotifier(
    const OnDeviceState(OnDeviceStatus.notInstalled),
  );

  CancelToken? _cancelToken;
  EmbeddingModel? _embedder;
  Future<EmbeddingModel>? _loading;
  SituationClassifier? _classifier;
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    await _models.initialize();
    if (!_models.isInitialized) {
      state.value = const OnDeviceState(OnDeviceStatus.unsupported);
      return;
    }
    _initialized = true;
    if (!_readInstalled()) return;
    try {
      // Re-activates the downloaded file; no download when it is there.
      await FlutterEdgeAi.installEmbedder().fromCatalog(variant).install();
      state.value = const OnDeviceState(OnDeviceStatus.installed);
    } catch (e) {
      debugPrint('Understanding model unavailable: $e');
      await _writeInstalled(false);
    }
  }

  Future<void> install() async {
    await initialize();
    final status = state.value.status;
    if (status == OnDeviceStatus.unsupported ||
        status == OnDeviceStatus.downloading) {
      return;
    }
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;
    state.value = const OnDeviceState(OnDeviceStatus.downloading);
    try {
      await FlutterEdgeAi.installEmbedder()
          .fromCatalog(variant)
          .withProgress((p) {
            if (!cancelToken.isCancelled) {
              state.value = OnDeviceState(
                OnDeviceStatus.downloading,
                progress: p.clamp(0, 100),
              );
            }
          })
          .withCancelToken(cancelToken)
          .install();
      await _verify();
      await _writeInstalled(true);
      state.value = const OnDeviceState(OnDeviceStatus.installed);
    } on DownloadCancelledException {
      state.value = const OnDeviceState(OnDeviceStatus.notInstalled);
    } catch (e) {
      debugPrint('Understanding model install failed: $e');
      state.value = OnDeviceState(OnDeviceStatus.error, error: '$e');
    } finally {
      _cancelToken = null;
    }
  }

  /// Checks the download against the catalog's SHA-256 before it is used;
  /// a damaged or swapped file is removed and the install reports an error.
  Future<void> _verify() async {
    try {
      await ModelIntegrity.verify(variant.files, modelId: variant.modelId);
    } on ModelDamagedException {
      try {
        await FlutterEdgeAi.uninstallEmbedder();
      } catch (e) {
        debugPrint('Could not remove damaged understanding model: $e');
      }
      await ModelIntegrity.deleteFiles(variant.files, modelId: variant.modelId);
      rethrow;
    }
  }

  void cancelDownload() => _cancelToken?.cancel('Cancelled by user');

  Future<void> uninstall() async {
    final embedder = _embedder;
    _embedder = null;
    if (embedder != null) await embedder.close();
    try {
      await FlutterEdgeAi.uninstallEmbedder();
    } catch (e) {
      debugPrint('Understanding model uninstall failed: $e');
    }
    await _writeInstalled(false);
    state.value = const OnDeviceState(OnDeviceStatus.notInstalled);
  }

  /// Loads the model in the background so the first entry doesn't wait.
  void warmUp() {
    if (!state.value.isInstalled) return;
    _load().then<void>(
      (_) {},
      onError: (Object e) => debugPrint('Understanding warm-up failed: $e'),
    );
  }

  Future<EmbeddingModel> _load() async {
    if (_embedder case final e?) return e;
    return _loading ??= FlutterEdgeAi.getActiveEmbedder(
      preferredBackend: PreferredBackend.cpu,
    ).then((e) => _embedder = e).whenComplete(() => _loading = null);
  }

  /// The situation [text] is about, or null when the model isn't installed
  /// or isn't sure (the general assistant then replies, as before).
  Future<String?> classify(String text) async {
    if (!state.value.isInstalled || text.trim().isEmpty) return null;
    try {
      final classifier = _classifier ??= SituationClassifier.fromJson(
        await _loadClassifier(),
      );
      final embedder = await _load();
      final vector = await embedder.embed(
        // The model reads at most 1024 tokens; entries are far shorter,
        // but a pasted wall of text shouldn't fail.
        EmbeddingInput.text(
          text.length > 1500 ? text.substring(text.length - 1500) : text,
        ),
        taskType: classifier.taskType,
      );
      return classifier.classify(vector)?.id;
    } catch (e) {
      debugPrint('Could not classify the entry: $e');
      return null;
    }
  }
}

extension on OnDeviceState {
  bool get isInstalled => status == OnDeviceStatus.installed;
}
