import 'dart:io';

import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:hive/hive.dart';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

String Function(String, {Map<String, String>? args}) _english() {
  final data = jsonDecode(
    File('assets/translations/en.json').readAsStringSync(),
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
  final library = AnswerLibrary.fromJson(
    File(AnswerLibrary.asset).readAsStringSync(),
  );
  String? id(String text, [String lang = 'en']) =>
      library.match(text, lang)?.id;

  test('questions about the app get its own facts (tester round)', () {
    expect(
      id('is this private?? like can anyone else see this'),
      'app_who_can_see',
    );
    expect(
      id(
        'Goedemorgen. Eerst een vraag voor ik hier iets medisch intyp: waar '
            'wordt dit opgeslagen? Blijft werkelijk alles op het toestel?',
        'nl',
      ),
      'app_where_stored',
    );
    expect(
      id(
        "Vraag over de back-up. Er staat 'versleuteld'. Met welk algoritme, "
            'en waar staat de sleutel?',
        'nl',
      ),
      'app_backup',
    );
    expect(
      id(
        'Quick check: I have my GP appointment tomorrow. Can you give me a '
        'short overview of this week?',
      ),
      'app_doctor_report',
    );
    expect(
      id(
        'Hoi, ik wil graag weten of mn hoofdpijn vaker rond mn ongesteld-'
            'periode komt. Kan ik dat ergens in de app zien?',
        'nl',
      ),
      'app_cycle',
    );
    expect(
      library.match('waar wordt dit opgeslagen?', 'nl')!.text,
      contains('AES-256'),
    );
  });

  test('health and medicine questions get no answer from the library', () {
    final cases = {
      ('en', 'Can I run on shin splints? Plan says 6 mile tempo tomorrow'),
      (
        'en',
        'can i play on wednesday or is that dumb, ankle still a bit swollen',
      ),
      (
        'en',
        'cant sleep, heart going mad at night, is that normal or should i worry',
      ),
      (
        'nl',
        'Kan koffie er echt voor zorgen dat mijn migraine erger wordt, of is dat onzin?',
      ),
      ('nl', 'Bloeddruk drie keer boven de 145, kan dat wachten tot januari?'),
      (
        'nl',
        'Vandaag voel ik mij leeg en triestig, is dat nog babyblues of is dat meer?',
      ),
      ('nl', 'moet ik een tetanusprik halen na die schaafwond?'),
      ('en', 'Felt lightheaded after 18 miles, is that a fuelling thing?'),
      ('en', "is ibuprofen all right wi' ma blood pressure tablets?"),
      ('nl', 'mag ik ibuprofen nemen en ook paracetamol tegelijk'),
      (
        'nl',
        'Ik geef borstvoeding. Mag ik daar iets voor nemen? Paracetamol of zo?',
      ),
      ('en', 'How many days of ibuprofen is too many?'),
      ('nl', 'Moet ik ibuprofen of paracetamol nemen, gezien mijn diabetes?'),
      ('en', 'hay fever again, is it fine to take anything for it or nah'),
      (
        'nl',
        'Nuchter glucose vanochtend 7,8 mmol/l. Bloeddruk 148/92, pols 71.',
      ),
      ('en', "Should I be worried about the dizziness wi' my tablets?"),
    };
    for (final (lang, text) in cases) {
      expect(id(text, lang), isNull, reason: text);
    }
    // Only the app's own answers are in the asset.
    final json =
        jsonDecode(File(AnswerLibrary.asset).readAsStringSync()) as Map;
    expect(json.keys, ['answers']);
    for (final a in json['answers'] as List) {
      expect((a as Map)['kind'], 'app', reason: '${a['id']}');
    }
  });
  test('ordinary entries are not answered as questions', () {
    expect(id('My back is killing me after work'), isNull);
    expect(id('Had a private appointment today, went fine'), isNull);
    expect(id('Slept badly, kept waking up'), isNull);
  });

  group('in conversations', () {
    late Directory dir;
    late ChatRepository repo;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('healthlog_answers');
      await Database.initForTesting(dir.path);
      repo = ChatRepository(
        AssistantService(
          engine: () => null,
          guided: GuidedAssistant(translate: _english()),
          guide: JournalGuide(translate: _english()),
          answers: () async => library,
        ),
        SettingsRepository(),
      );
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('no "read more" link under a reply', () async {
      final first = await repo.sendMessage(
        content: 'Rolled my ankle at football, it is swollen but I can walk',
        languageCode: 'en',
      );
      expect(first.chat.messages.last.content, isNot(contains('Read more')));
      expect(first.chat.messages.last.content, isNot(contains('http')));
    });

    test('a medicine question goes on the list, not answered', () async {
      final first = await repo.sendMessage(
        content:
            'Day off but sleep is totally flipped. Scratchy throat starting',
        languageCode: 'en',
      );
      final r = await repo.sendMessage(
        chatId: first.chat.chat.id,
        content:
            "Question: is it fine to take ibuprofen for my back when I'm also "
            'on a cold remedy, and how many days is too many?',
        languageCode: 'en',
      );
      final reply = r.chat.messages.last.content;
      expect(reply, contains(_english()('questions.cant_answer')));
      expect(reply, isNot(contains('NSAID')));
      expect(repo.listQuestions(r.chat.chat), hasLength(1));
    });

    test('a question about readings goes to the GP', () async {
      final first = await repo.sendMessage(
        content: 'Blood pressure this morning 148/92, pulse 71.',
        languageCode: 'en',
      );
      expect(first.chat.messages.last.content, isNot(contains('135/85')));
      final r = await repo.sendMessage(
        chatId: first.chat.chat.id,
        content:
            'It is now three readings in a row above 145. Should I see the GP '
            'or can that wait until January?',
        languageCode: 'en',
      );
      expect(
        r.chat.messages.last.content,
        contains(_english()('questions.cant_answer')),
      );
    });
    test('an app question gets the fixed answer', () async {
      final r = await repo.sendMessage(
        content: 'is this private?? like can anyone else see this',
        languageCode: 'en',
      );
      expect(r.chat.messages.last.content, contains('App lock'));
    });
  });

  test('an app question in Dutch', () {
    expect(
      id(
        'Kan ik deze getallen later terugzien in een grafiek of in het '
            'rapport voor de huisarts?',
        'nl',
      ),
      'app_readings',
    );
  });
}
