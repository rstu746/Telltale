import 'dart:async';

import 'package:advice_log/services/timings.dart';
import 'package:advice_log/services/llm/model_integrity.dart';
import 'package:advice_log/services/llm/on_device_models.dart';
import 'package:background_downloader/background_downloader.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_edge_ai_litertlm/flutter_edge_ai_litertlm.dart';

enum OnDeviceStatus {
  /// The runtime is not available on this platform or device.
  unsupported,

  /// No model downloaded yet.
  notInstalled,
  downloading,
  installed,
  error,
}

@immutable
class OnDeviceState {
  final OnDeviceStatus status;

  /// The model that is installed, being downloaded, or failed.
  final OnDeviceModelOption? model;

  /// Download progress 0..100.
  final int progress;
  final String? error;

  const OnDeviceState(this.status, {this.model, this.progress = 0, this.error});

  bool get isReady => status == OnDeviceStatus.installed && model != null;
}

/// Downloads, activates, loads and removes the on-device language model.
///
/// Models are downloaded once from Hugging Face (public files, no account,
/// pinned to a commit and checked by size); after that everything runs
/// offline and no conversation data leaves the phone.
class OnDeviceModelService {
  OnDeviceModelService({
    required this._readSelectedId,
    required this._writeSelectedId,
  });

  final String? Function() _readSelectedId;
  final Future<void> Function(String? id) _writeSelectedId;

  final ValueNotifier<OnDeviceState> state = ValueNotifier(
    const OnDeviceState(OnDeviceStatus.notInstalled),
  );

  bool _initialized = false;

  /// Whether the runtime is registered (and on-device AI is supported).
  bool get isInitialized => _initialized;
  CancelToken? _cancelToken;
  InferenceModel? _loaded;
  Future<InferenceModel>? _loading;

  /// Registers the LiteRT-LM engine and restores the installed model.
  Future<void> initialize() async {
    if (_initialized) return;
    if (!_platformSupported) {
      state.value = const OnDeviceState(OnDeviceStatus.unsupported);
      return;
    }
    try {
      await _excludeModelsFromBackup();
      await FlutterEdgeAi.initialize(
        inferenceEngines: [LiteRtLmEngine()],
        embeddingBackends: const [LiteRtEmbeddingBackend()],
      );
      _initialized = true;
      final selected = OnDeviceModels.byId(_readSelectedId());
      if (selected != null && await _isInstalled(selected)) {
        // Re-activate the selected model (no download: the install call is
        // idempotent) so the runtime's active model always matches the app.
        await FlutterEdgeAi.installModelFromCatalog(selected.variant).install();
        state.value = OnDeviceState(OnDeviceStatus.installed, model: selected);
      } else {
        state.value = const OnDeviceState(OnDeviceStatus.notInstalled);
      }
    } catch (e) {
      debugPrint('On-device AI unavailable: $e');
      state.value = OnDeviceState(OnDeviceStatus.unsupported, error: '$e');
    }
  }

  /// Models are large and can be downloaded again, so they must not use
  /// the user's iCloud storage. flutter_edge_ai downloads through
  /// background_downloader, which marks each finished file as excluded from
  /// iCloud backup once this is set (it is stored, so it applies to every
  /// later download). Android excludes the files through backup rules in
  /// `res/xml`.
  static Future<void> _excludeModelsFromBackup() async {
    if (defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      await FileDownloader().configure(
        iOSConfig: (Config.excludeFromCloudBackup, true),
      );
    } catch (e) {
      debugPrint('Could not exclude models from iCloud backup: $e');
    }
  }

  /// LiteRT-LM runs natively on Android (arm64), iOS, macOS, Windows and
  /// Linux. Its web runtime is a preview, so the web build stays in guided
  /// mode.
  static bool get _platformSupported => !kIsWeb;

  Future<bool> _isInstalled(OnDeviceModelOption option) async {
    final installed = await FlutterEdgeAi.listInstalledModels();
    return installed.contains(option.modelId) ||
        installed.contains(option.fileName);
  }

  /// Downloads (if needed) and activates [option]. Progress is reported
  /// through [state].
  Future<void> install(OnDeviceModelOption option) async {
    await initialize();
    if (state.value.status == OnDeviceStatus.unsupported) return;
    if (state.value.status == OnDeviceStatus.downloading) return;

    await _unload();
    final previous = OnDeviceModels.byId(_readSelectedId());
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;
    state.value = OnDeviceState(OnDeviceStatus.downloading, model: option);
    try {
      await FlutterEdgeAi.installModelFromCatalog(option.variant)
          .withProgress((p) {
            if (!cancelToken.isCancelled) {
              state.value = OnDeviceState(
                OnDeviceStatus.downloading,
                model: option,
                progress: p.clamp(0, 100),
              );
            }
          })
          .withCancelToken(cancelToken)
          .install();
      // Hashing a model takes a while; the bar stays full meanwhile.
      state.value = OnDeviceState(
        OnDeviceStatus.downloading,
        model: option,
        progress: 100,
      );
      await _verify(option);
      await _writeSelectedId(option.id);
      state.value = OnDeviceState(OnDeviceStatus.installed, model: option);
      // Switching models: free the space the previous one used.
      if (previous != null && previous.id != option.id) {
        try {
          await FlutterEdgeAi.uninstallModel(previous.modelId);
        } catch (e) {
          debugPrint('Could not remove previous model: $e');
        }
      }
    } on DownloadCancelledException {
      await _restoreAfterFailure();
    } on ModelDamagedException catch (e) {
      debugPrint('$e');
      await _restoreAfterFailure();
      state.value = OnDeviceState(
        OnDeviceStatus.error,
        model: previous ?? option,
        error: '$e',
      );
    } catch (e) {
      debugPrint('Model install failed: $e');
      state.value = OnDeviceState(
        OnDeviceStatus.error,
        model: previous ?? option,
        error: '$e',
      );
    } finally {
      _cancelToken = null;
    }
  }

  /// Checks the downloaded files against the catalog's SHA-256 before the
  /// model is used; a damaged or swapped download is removed.
  Future<void> _verify(OnDeviceModelOption option) async {
    final files = option.variant.files;
    try {
      await ModelIntegrity.verify(files, modelId: option.modelId);
    } on ModelDamagedException {
      try {
        await FlutterEdgeAi.uninstallModel(option.modelId);
      } catch (e) {
        debugPrint('Could not remove damaged model: $e');
      }
      await ModelIntegrity.deleteFiles(files, modelId: option.modelId);
      rethrow;
    }
  }

  Future<void> _restoreAfterFailure() async {
    final previous = OnDeviceModels.byId(_readSelectedId());
    if (previous != null && await _isInstalled(previous)) {
      // Re-activate the model that was installed before (no download).
      await FlutterEdgeAi.installModelFromCatalog(previous.variant).install();
      state.value = OnDeviceState(OnDeviceStatus.installed, model: previous);
    } else {
      state.value = const OnDeviceState(OnDeviceStatus.notInstalled);
    }
  }

  void cancelDownload() => _cancelToken?.cancel('Cancelled by user');

  /// Deletes the downloaded model from the phone.
  Future<void> uninstall() async {
    final current = state.value.model;
    await _unload();
    if (current != null) {
      try {
        await FlutterEdgeAi.uninstallModel(current.modelId);
      } catch (e) {
        debugPrint('Uninstall failed: $e');
      }
    }
    await _writeSelectedId(null);
    state.value = const OnDeviceState(OnDeviceStatus.notInstalled);
  }

  /// Starts loading the model in the background (after app start, and
  /// when an entry opens), so the first read doesn't wait for it. Does
  /// nothing without an installed model; never throws.
  void warmUp() {
    if (!state.value.isReady) return;
    model().then<void>(
      (_) {},
      onError: (Object e) {
        debugPrint('Model warm-up failed: $e');
      },
    );
  }

  /// The loaded model, loading it on first use (a few seconds).
  Future<InferenceModel> model() {
    final current = state.value;
    if (!current.isReady) {
      return Future.error(StateError('No on-device model installed'));
    }
    if (_loaded case final model? when !model.isClosed) {
      return Future.value(model);
    }
    return _loading ??= Timings.measure(
      TimingKind.modelLoad,
      () => FlutterEdgeAi.getActiveModel(
        defaults: current.model!.variant.runtimeDefaults,
        maxTokens: current.model!.contextTokens,
        // Text only: the journal never sends images or audio, and skipping
        // the encoders saves memory and avoids loading parts a build may
        // lack.
        supportImage: false,
        supportAudio: false,
      ),
    ).then((m) => _loaded = m).whenComplete(() => _loading = null);
  }

  Future<void> _unload() async {
    final model = _loaded;
    _loaded = null;
    if (model != null && !model.isClosed) await model.close();
  }
}
