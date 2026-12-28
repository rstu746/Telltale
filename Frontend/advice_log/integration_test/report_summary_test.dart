// Prints the whole-period summary the on-device model writes for a sample
// month, next to the one the app writes itself.
//
//   xvfb-run flutter test integration_test/report_summary_test.dart -d linux
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/health/health_patterns.dart';
import 'package:advice_log/services/llm/on_device_model_service.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'candidate_models.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a month for the doctor', (tester) async {
    await initializeDateFormatting('en');
    final dir = await Directory.systemTemp.createTemp('healthlog_report');
    await Database.initForTesting(dir.path);
    registerServices();
    final models = getIt<OnDeviceModelService>();
    await models.initialize();
    await models.install(testModel);

    final texts = jsonDecode(
      File('assets/translations/en.json').readAsStringSync(),
    );
    String t(String key, {Map<String, String>? args}) {
      Object? node = texts;
      for (final part in key.split('.')) {
        node = (node as Map)[part];
      }
      var s = node as String;
      args?.forEach((k, v) => s = s.replaceAll('{$k}', v));
      return s;
    }

    Chat entry(String id, int day, String domain, String tag, int sev) => Chat(
      id: id,
      title: tag,
      createdAt: DateTime(2026, 11, day, 9),
      domainId: domain,
      tag: tag,
      severity: sev,
    );
    final facts = PeriodFacts(
      from: DateTime(2026, 11, 1),
      to: DateTime(2026, 11, 30),
      entries: [
        entry('a', 2, 'headache', 'Headache', 3),
        entry('b', 4, 'headache', 'Headache', 4),
        entry('c', 6, 'sleep', 'Poor sleep', 2),
        entry('d', 9, 'headache', 'Headache', 2),
        entry('e', 12, 'respiratory', 'Common cold', 3),
        entry('f', 25, 'headache', 'Headache', 2),
      ],
      texts: {
        'a':
            'Dull headache behind the eyes since the afternoon, after a long day at the screen.',
        'b':
            'Throbbing headache after a short night (5 hours), 4/5, better after rest.',
        'c': 'Kept waking up, felt tired all day.',
        'd': 'Mild headache in the evening.',
        'e': 'Blocked nose and sore throat, no fever.',
        'f': 'Short headache after skipping lunch.',
      },
      followUps: {
        'a': FollowUpOutcome.better,
        'b': FollowUpOutcome.better,
        'e': FollowUpOutcome.same,
      },
      patterns: const [
        HealthPattern(
          domain: HealthDomain.headache,
          metric: PatternMetric.sleep,
          entryAverage: 365,
          otherAverage: 440,
          entryDays: 4,
        ),
      ],
    );
    final summary = PeriodSummary(translate: t, locale: 'en');
    final watch = Stopwatch()..start();
    final ai = await getIt<AssistantService>().summarizePeriod(
      digest: summary.digest(facts),
      languageCode: 'en',
    );
    // ignore: avoid_print
    print(
      '\nAPP SUMMARY:\n${summary.local(facts)}\n\n'
      'AI SUMMARY, ${testModel.displayName} (${(watch.elapsedMilliseconds / 1000).toStringAsFixed(1)} s):\n$ai\n',
    );
    expect(ai, isNotNull);
  }, timeout: const Timeout(Duration(minutes: 30)));
}
