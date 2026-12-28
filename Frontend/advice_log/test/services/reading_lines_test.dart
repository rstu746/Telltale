import 'dart:convert';
import 'dart:io';

import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/care_country.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/reading_lines.dart';
import 'package:advice_log/services/readings.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

String Function(String, {Map<String, String>? args}) _translator(String lang) {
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

/// Every reading its own line, with when and how it was measured, compared
/// with the last one.
void main() {
  Reading bp(String text) => Readings.find(
    text,
  ).firstWhere((r) => r.kind == ReadingKind.bloodPressure);

  group('the words give the context', () {
    test('Ruud\'s "bd vanochtend 138/86" is a reading, in the morning', () {
      final r = bp('bd vanochtend 138/86');
      expect((r.value, r.lower, r.time), (138, 86, ReadingTime.morning));
    });

    test('morning and evening in one message', () {
      final found = Readings.find(
        'BP 135/85 this morning, 128/80 this evening',
      );
      expect(
        [for (final r in found) r.time],
        [ReadingTime.morning, ReadingTime.evening],
      );
      final nl = Readings.find('Bloeddruk vanochtend 141/88, vanavond 133/84');
      expect(
        [for (final r in nl) r.time],
        [ReadingTime.morning, ReadingTime.evening],
      );
    });

    test('sitting, standing and lying down', () {
      expect(bp('BP sitting 132/84').position, ReadingPosition.sitting);
      expect(bp('bloeddruk staand 118/76').position, ReadingPosition.standing);
      expect(bp('BP lying down 125/80').position, ReadingPosition.lying);
      expect(bp('bloeddruk liggend 124/79').position, ReadingPosition.lying);
      expect(bp('bloeddruk 124/79').position, isNull);
    });

    test('fasting and after a meal', () {
      final fasting = Readings.find('Glucose nuchter 6,9').single;
      expect((fasting.fasting, fasting.afterMeal), (true, false));
      final before = Readings.find('BG 5.4 before breakfast').single;
      expect((before.fasting, before.time), (true, ReadingTime.morning));
      final after = Readings.find('glucose 9.1 2 hours after dinner').single;
      expect((after.fasting, after.afterMeal), (false, true));
    });

    test('without words, the part of the day is the entry\'s hour', () {
      final r = Reading(
        ReadingKind.bloodPressure,
        130,
        lower: 80,
        at: DateTime(2026, 12, 1, 7, 30),
      );
      expect(r.time, isNull);
      expect(r.partOfDay, ReadingTime.morning);
      expect(
        Reading(ReadingKind.pulse, 60, at: DateTime(2026, 12, 1, 21)).partOfDay,
        ReadingTime.evening,
      );
    });
  });

  group('lines', () {
    final en = ReadingLines(translate: _translator('en'));
    final nl = ReadingLines(translate: _translator('nl'));

    test('one line per reading, compared with the last, never a verdict', () {
      final earlier = [
        Reading(
          ReadingKind.bloodPressure,
          142,
          lower: 90,
          at: DateTime(2026, 11, 30, 8),
        ),
      ];
      final lines = ReadingLines.of(
        Readings.find('BP 138/86 this morning, pulse 64'),
        earlier: earlier,
      );
      expect(
        en.note(lines),
        'Noted:\n'
        '• blood pressure 138/86 (morning). Lower than your last.\n'
        // The pulse taken at the same sitting: its morning too.
        '• pulse 64 (morning)',
      );
      expect(
        nl.note(
          ReadingLines.of(
            Readings.find('bd vanochtend 138/86'),
            earlier: earlier,
          ),
          languageCode: 'nl',
        ),
        'Genoteerd: bloeddruk 138/86 (ochtend). Lager dan je vorige.',
      );
      expect(en.note(const []), isNull);
    });

    test('higher, the same, or mixed (nothing said)', () {
      ReadingChange? change(String now, String before) =>
          ReadingLine(bp('BP $now'), previous: bp('BP $before')).change;
      expect(change('150/95', '142/90'), ReadingChange.higher);
      expect(change('142/90', '142/90'), ReadingChange.same);
      expect(change('140/80', '135/88'), isNull);
    });

    test('later readings in one message compare with the earlier ones', () {
      final lines = ReadingLines.of(
        Readings.find('BP 135/85 this morning, 128/80 this evening'),
      );
      expect(lines.first.change, isNull);
      expect(lines.last.change, ReadingChange.lower);
    });
  });

  group('a blood pressure reading is noted, never explained', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('healthlog_lines');
      await Database.initForTesting(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    ChatRepository repo(String lang) => ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: _translator(lang)),
        guide: JournalGuide(translate: _translator(lang)),
        answers: () async => AnswerLibrary.fromJson(
          File(AnswerLibrary.asset).readAsStringSync(),
        ),
      ),
      SettingsRepository(),
    );

    for (final (lang, first, second, short) in [
      (
        'nl',
        'Bloeddruk 168/104 gemeten.',
        'bd vanochtend 164/102',
        'Genoteerd: bloeddruk 164/102 (ochtend). Lager dan je vorige.',
      ),
      (
        'en',
        'Blood pressure 168/104 today.',
        'BP this morning 171/104',
        'Noted: blood pressure 171/104 (morning). Higher than your last.',
      ),
    ]) {
      test(lang, () async {
        CareCountry.debugOverride = lang == 'nl'
            ? CareCountry.nl
            : CareCountry.uk;
        addTearDown(() => CareCountry.debugOverride = null);
        final r = repo(lang);
        final full = (await r.sendMessage(
          content: first,
          languageCode: lang,
        )).chat.messages.last.content;
        expect(full, isNot(contains(lang == 'nl' ? 'hoog' : 'high')));

        final next = (await r.sendMessage(
          content: second,
          languageCode: lang,
        )).chat.messages.last.content;
        expect(next, contains(short));
        expect(short.allMatches(next).length, 1);
        expect(
          next,
          isNot(contains(lang == 'nl' ? 'Bel direct' : 'Call your GP now')),
        );
        expect(next, isNot(contains('{')));
      });
    }

    for (final (lang, text, call) in [
      ('en', 'BP 186/112, pounding headache, feel sick', 'worth a call today'),
      ('nl', 'bloeddruk 192/124 en hoofdpijn', 'goed om vandaag'),
    ]) {
      test('$lang: 180/120 or more says whom to call, no verdict', () async {
        CareCountry.debugOverride = lang == 'nl'
            ? CareCountry.nl
            : CareCountry.uk;
        addTearDown(() => CareCountry.debugOverride = null);
        final reply = (await repo(lang).sendMessage(
          content: text,
          languageCode: lang,
        )).chat.messages.last.content;
        expect(reply, contains(call));
        expect(
          reply,
          contains(
            lang == 'nl' ? 'dienstdoende huisarts' : 'an out-of-hours doctor',
          ),
        );
        expect(
          reply,
          isNot(
            contains(RegExp(r'NHS|huisartsenpost|\b(999|111)\b|(?<!/)\b112\b')),
          ),
        );
        expect(reply, isNot(contains('{')));
      });
    }

    test('symptoms with a reading still get the safety reply', () async {
      final r = repo('en');
      final urgent = await r.sendMessage(
        content: 'BP 190/115, crushing chest pain and my arm is numb',
        languageCode: 'en',
      );
      expect(urgent.safety, SafetyLevel.emergency);
      expect(urgent.chat.messages.last.content, isNot(startsWith('Noted:')));
    });
  });
}
