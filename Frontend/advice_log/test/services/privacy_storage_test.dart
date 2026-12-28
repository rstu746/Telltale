import 'dart:io';

import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/models/user_profile.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/llm/on_device_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  group('Android backup rules', () {
    const ruleFiles = [
      'android/app/src/main/res/xml/backup_rules.xml',
      'android/app/src/main/res/xml/data_extraction_rules.xml',
    ];

    test('exclude every downloadable model from cloud backup', () {
      for (final path in ruleFiles) {
        final xml = File(path).readAsStringSync();
        for (final model in OnDeviceModels.all) {
          expect(
            xml,
            contains(
              '<exclude domain="root" path="app_flutter/${model.fileName}" />',
            ),
            reason: '$path must exclude ${model.displayName}',
          );
        }
      }
    });

    test('are referenced by the manifest', () {
      final manifest = File(
        'android/app/src/main/AndroidManifest.xml',
      ).readAsStringSync();
      expect(
        manifest,
        contains('android:fullBackupContent="@xml/backup_rules"'),
      );
      expect(
        manifest,
        contains('android:dataExtractionRules="@xml/data_extraction_rules"'),
      );
    });
  });

  group('Preferences storage', () {
    late Directory dir;
    final key = List<int>.generate(32, (i) => i);

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('healthlog_prefs');
    });

    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('moves the profile out of the plain settings box', () async {
      // Data as an earlier version stored it: profile in the plain box.
      Hive.init(dir.path);
      final legacy = await Hive.openBox('settings');
      await legacy.put('profile', {'name': 'Sam', 'onboardingComplete': true});
      await legacy.put('useCloudAi', false);
      await legacy.put('encryptionKey', key);
      await Hive.close();

      await Database.initForTesting(dir.path, key: key);

      expect(SettingsRepository().getProfile().name, 'Sam');
      expect(Database.getSetting<bool>('useCloudAi'), isFalse);
      // Only the fallback key may stay in the plain box.
      expect(Hive.box('settings').keys, ['encryptionKey']);
    });

    test('keeps the profile encrypted on disk', () async {
      await Database.initForTesting(dir.path, key: key);
      await SettingsRepository().saveProfile(
        const UserProfile(name: 'Sam Visible', onboardingComplete: true),
      );
      await Hive.close();

      final bytes = await File('${dir.path}/preferences.hive').readAsBytes();
      expect(
        String.fromCharCodes(bytes).contains('Sam Visible'),
        isFalse,
        reason: 'the name must not be readable in the preferences file',
      );
    });

    test(
      'a full reset clears preferences but keeps the fallback key',
      () async {
        Hive.init(dir.path);
        final plain = await Hive.openBox('settings');
        await plain.put('encryptionKey', key);
        await Hive.close();

        await Database.initForTesting(dir.path, key: key);
        await Database.setSetting('useCloudAi', true);
        await Database.clearAllData(includeSettings: true);

        expect(Database.getSetting<bool>('useCloudAi'), isNull);
        expect(Hive.box('settings').get('encryptionKey'), key);
      },
    );
  });
}
