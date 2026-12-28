import 'dart:io';

import 'package:advice_log/services/llm/model_integrity.dart';
import 'package:flutter_edge_ai/flutter_edge_ai.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  // Any other hash than the file's.
  const wrongSha =
      'a6b4aa2b5d4fb8c8bc1ac2f5b1b5c6b6e45f1a1e6f9b0a9e0d79a8c6d2f8c8d0';
  late String realSha;

  ModelArtifact artifact(String sha) => ModelArtifact(
    repo: 'test/model',
    revision: '0' * 40,
    path: 'model.litertlm',
    sha256: sha,
    sizeBytes: 12,
    installFilename: 'model.litertlm',
  );

  Future<String> locate(String name) async => '${dir.path}/$name';

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('model_integrity');
    await File('${dir.path}/model.litertlm').writeAsString('hello model\n');
    realSha = (await Process.run('sha256sum', [
      '${dir.path}/model.litertlm',
    ])).stdout.toString().split(' ').first;
  });
  tearDown(() => dir.delete(recursive: true));

  test('hashes a file like sha256sum does', () async {
    expect(
      await ModelIntegrity.sha256OfFile('${dir.path}/model.litertlm'),
      realSha,
    );
    expect(realSha, isNot(wrongSha));
  });

  test('a matching file passes, in either case', () async {
    await ModelIntegrity.verify(
      [artifact(realSha.toUpperCase())],
      modelId: 'model',
      locate: locate,
    );
    expect(File('${dir.path}/model.litertlm').existsSync(), isTrue);
  });

  test('a file that differs is refused and can be deleted', () async {
    await expectLater(
      ModelIntegrity.verify(
        [artifact(wrongSha)],
        modelId: 'model',
        locate: locate,
      ),
      throwsA(isA<ModelDamagedException>()),
    );
    await ModelIntegrity.deleteFiles(
      [artifact(wrongSha)],
      modelId: 'model',
      locate: locate,
    );
    expect(File('${dir.path}/model.litertlm').existsSync(), isFalse);
  });

  test('a tampered byte is caught', () async {
    await File('${dir.path}/model.litertlm').writeAsString('hello modem\n');
    expect(
      await ModelIntegrity.matches('${dir.path}/model.litertlm', realSha),
      isFalse,
    );
  });

  test('a companion stored as <modelId>__<name> is found', () async {
    await File(
      '${dir.path}/model.litertlm',
    ).rename('${dir.path}/emb__model.litertlm');
    await expectLater(
      ModelIntegrity.verify(
        [artifact(wrongSha)],
        modelId: 'emb',
        locate: locate,
      ),
      throwsA(isA<ModelDamagedException>()),
    );
  });
}
