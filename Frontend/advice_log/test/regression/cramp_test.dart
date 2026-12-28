import 'dart:io';

import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/services/complaint_names.dart';
import 'package:advice_log/services/database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'harness.dart';

/// "Kramp" in the legs is a complaint, in Dutch as in English; cramps in
/// the belly stay a stomach complaint. In the pattern trial a cyclist's
/// "kramp in bovenbeen. Stukje gefietst." was only a bike ride.
void main() {
  late Directory dir;
  setUpAll(() => initializeDateFormatting('nl'));
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('cramp');
    await Database.initForTesting(dir.path);
    registerRepositories();
  });
  tearDown(() async {
    ComplaintNames.forget();
    await unregisterRepositories();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<Set<String>> topics(String text) async {
    useLanguage('nl');
    await repository('nl').sendMessage(content: text, languageCode: 'nl');
    final c = Database.getAllChats().single;
    return {for (final t in c.topics) '${t.domain.id}:${t.tag}'};
  }

  for (final (text, want) in [
    ('kramp in bovenbeen. Stukje gefietst.', {'pain', 'fitness'}),
    ('nachtelijke kramp in mn been', {'pain'}),
    ('benen vol kramp. fietstochtje', {'pain', 'fitness'}),
    ('op de racefiets gezeten, kramp in mn kuiten', {'pain', 'fitness'}),
    ('Kuitkramp vannacht', {'pain'}),
  ]) {
    test(text, () async {
      final got = await topics(text);
      expect({for (final t in got) t.split(':').first}, want, reason: '$got');
    });
  }

  test('cramps in the belly are a stomach complaint', () async {
    final got = await topics('krampen in mn buik na het eten');
    expect(got.single, startsWith('${HealthDomain.digestive.id}:'));
  });
}
