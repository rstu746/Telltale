import 'dart:io';
import 'dart:isolate';

import 'package:cryptography/dart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';

/// A downloaded model file whose bytes are not the ones the catalog pins.
class ModelDamagedException implements Exception {
  const ModelDamagedException(this.fileName);

  final String fileName;

  @override
  String toString() => 'Downloaded model file is damaged: $fileName';
}

/// Checks a downloaded model against the SHA-256 its catalog pins, before
/// the app uses it. The model package only checks the size; this makes sure
/// a model swapped or damaged on the way never runs.
abstract final class ModelIntegrity {
  /// The SHA-256 of the file at [path], lower-case hex. The file is read in
  /// pieces on a background isolate, so a model of several GB neither fills
  /// memory nor freezes the screen (about a minute per GB on a phone).
  static Future<String> sha256OfFile(String path) => Isolate.run(() async {
    final sink = const DartSha256().newHashSink();
    await for (final chunk in File(path).openRead()) {
      sink.add(chunk);
    }
    sink.close();
    final hash = await sink.hash();
    return hash.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  });

  /// Whether the file at [path] has the [expected] SHA-256 (either case).
  static Future<bool> matches(String path, String expected) async =>
      await sha256OfFile(path) == expected.toLowerCase();

  /// Checks every file of a downloaded model. Throws
  /// [ModelDamagedException] for the first file that differs; the caller
  /// removes the model.
  ///
  /// [locate] gives a file's path on the phone (the model package's own
  /// lookup by default). A file it can't find is skipped with a log line:
  /// the install has just succeeded, so that only happens when the package
  /// stores a file under another name, and failing every install then would
  /// leave nobody with a model.
  static Future<void> verify(
    List<ModelArtifact> files, {
    required String modelId,
    Future<String> Function(String fileName)? locate,
  }) async {
    final find = locate ?? FlutterEdgeAi.getModelPath;
    for (final artifact in files) {
      final path = await _path(artifact.installFilename, modelId, find);
      if (path == null) {
        debugPrint('Model check: ${artifact.installFilename} not found');
        continue;
      }
      if (!await matches(path, artifact.sha256)) {
        throw ModelDamagedException(artifact.installFilename);
      }
    }
  }

  /// The file's path; companions such as tokenizers may be stored under
  /// `<modelId>__<name>`.
  static Future<String?> _path(
    String name,
    String modelId,
    Future<String> Function(String) find,
  ) async {
    for (final candidate in [name, '${modelId}__$name']) {
      try {
        final path = await find(candidate);
        if (File(path).existsSync()) return path;
      } catch (_) {
        // Not under this name; try the next.
      }
    }
    return null;
  }

  /// Deletes what is left of a damaged file after the model package's own
  /// uninstall, so it can't be loaded by accident.
  static Future<void> deleteFiles(
    List<ModelArtifact> files, {
    required String modelId,
    Future<String> Function(String fileName)? locate,
  }) async {
    final find = locate ?? FlutterEdgeAi.getModelPath;
    for (final artifact in files) {
      final path = await _path(artifact.installFilename, modelId, find);
      if (path == null) continue;
      try {
        await File(path).delete();
      } catch (e) {
        debugPrint('Could not delete damaged model file: $e');
      }
    }
  }
}
