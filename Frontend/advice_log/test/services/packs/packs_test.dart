import 'dart:io';

import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/packs/packs.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('packs_test');
    await Database.initForTesting(dir.path);
  });

  test("onboarding's focus chooses the packs until the user does", () async {
    expect(Packs.chosen(), isEmpty);
    await Database.setSetting('trackFocus', ['headache', 'gut', 'cycle']);
    expect(Packs.chosen(), {PackId.migraine, PackId.period});
    await Packs.set(PackId.period, false);
    await Packs.set(PackId.bloodPressure, true);
    expect(Packs.chosen(), {PackId.migraine, PackId.bloodPressure});
  });

  test('pack settings are cleared with the data', () async {
    await Packs.set(PackId.migraine, true);
    await Database.clearAllData();
    expect(Database.getSetting<List>(Packs.key), isNull);
  });
}
