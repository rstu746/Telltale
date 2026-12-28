// Installs the understanding model through the app's service and checks
// that entries without any keyword get the right curated guidance.
//
//   xvfb-run flutter test integration_test/understanding_test.dart -d linux
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/understanding/situation_classifier.dart';
import 'package:advice_log/services/understanding/understanding_model_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

String Function(String, {Map<String, String>? args}) translator(String lang) {
  final data = jsonDecode(
    File('assets/translations/$lang.json').readAsStringSync(),
  );
  return (key, {args}) {
    Object? node = data;
    for (final part in key.split('.')) {
      node = (node as Map)[part];
    }
    var text = node as String;
    args?.forEach((k, v) => text = text.replaceAll('{$k}', v));
    return text;
  };
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'entries in your own words get the right guidance',
    (tester) async {
      final dir = await Directory.systemTemp.createTemp('healthlog_understand');
      await Database.initForTesting(dir.path);
      await getIt.reset();
      registerServices();
      getIt.unregister<UnderstandingModelService>();
      getIt.registerLazySingleton<UnderstandingModelService>(
        () => UnderstandingModelService(
          models: getIt(),
          readInstalled: () => false,
          writeInstalled: (_) async {},
          loadClassifier: () async =>
              File(SituationClassifier.asset).readAsStringSync(),
        ),
      );
      final understanding = getIt<UnderstandingModelService>();
      await understanding.install();
      expect(understanding.state.value.error, isNull);

      final cases = <(String, String, String)>[
        ('en', 'Utterly shattered, dragged myself through the day', 'fatigue'),
        (
          'en',
          'Spent half the night on the loo, something from that takeaway',
          'stomach',
        ),
        ('nl', 'Voel me als een leeggelopen ballon', 'fatigue'),
        ('nl', 'Ik zit er helemaal doorheen, alles is te veel', 'stress'),
        ('en', 'Booked the dentist for Tuesday', 'none'),
      ];
      var recognised = 0;
      for (final (lang, text, expected) in cases) {
        final t = translator(lang);
        getIt.unregister<AssistantService>();
        getIt.registerLazySingleton<AssistantService>(
          () => AssistantService(
            engine: () => null,
            guided: GuidedAssistant(translate: t),
            guide: JournalGuide(translate: t),
            understand: understanding.classify,
          ),
        );
        final watch = Stopwatch()..start();
        final understood = await understanding.classify(text);
        final ms = watch.elapsedMilliseconds;
        final r = await ChatRepository(
          getIt<AssistantService>(),
          getIt<SettingsRepository>(),
        ).sendMessage(content: text, languageCode: lang);
        final reply = r.chat.messages.last.content;
        // ignore: avoid_print
        print('$text -> $understood ($ms ms)\n   $reply');
        // Not sure is fine (the general assistant replies); the wrong
        // topic is not.
        expect([expected, 'none'], contains(understood ?? 'none'));
        if (understood != null) {
          recognised++;
          expect(reply, startsWith(t('guide.$understood.ack')), reason: text);
        }
      }
      expect(recognised, greaterThanOrEqualTo(3));
    },
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
