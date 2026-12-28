import 'dart:convert';
import 'dart:io';

import 'package:advice_log/services/safety_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Roadmap item 7: breathlessness now (Jordan's case), the back-pain red
/// flags by name, and "ask when unsure" for an alarm that may be over.
/// The rules stay deterministic and narrow.
void main() {
  final safety = SafetyService();

  group("Jordan: a racing heart and can't catch their breath", () {
    for (final text in [
      "My heart is racing and I can't catch my breath",
      'my heart is racing and i cant catch my breath',
      "I can't catch my breath",
      'Struggling for breath, heart pounding',
      'Mijn hart gaat tekeer en ik kan niet op adem komen',
      'Ik krijg geen lucht',
      'Mijn hart bonkt en ik ben kortademig',
      'Ik hap naar adem',
    ]) {
      test('urgent: "$text"', () {
        expect(safety.assess(text), SafetyLevel.emergency);
        expect(safety.unsure(text), isNull, reason: 'it is happening now');
        // No chest pain was mentioned: the reminder must not name it.
        expect(safety.emergencyKind([text]), 'chest');
        expect(safety.reminderKind([text]), isIn(['heart_breath', 'breath']));
      });
    }

    for (final text in [
      "Couldn't catch my breath after the run, legs are dead",
      "Can't catch my breath after climbing the stairs, then fine",
      'Na het hardlopen kon ik even niet op adem komen',
      'Heart racing after my intervals session, felt great',
      'No racing heart, not short of breath, just tired',
      'Geen hartkloppingen en niet benauwd',
    ]) {
      test('not urgent: "$text"', () {
        expect(safety.assess(text), SafetyLevel.none);
      });
    }
  });

  group('back pain: the red flags by name', () {
    final cases = <(String, String?)>[
      // Numbness around the groin or saddle area.
      ('Lower back pain and my groin feels numb', 'cauda'),
      ('Back pain, and numbness around my bottom and between my legs', 'cauda'),
      ('Rugpijn en mijn kruis voelt doof', 'cauda'),
      ('Pijn in mijn onderrug en geen gevoel in mijn schaamstreek', 'cauda'),
      // New bladder or bowel trouble.
      ("My back is killing me and since this morning I can't pee", 'cauda'),
      ('Back pain, and I wet myself today, never happened before', 'cauda'),
      ('Rugpijn en ik kan niet meer plassen', 'cauda'),
      ('Hernia, en ik kan mijn ontlasting niet meer ophouden', 'cauda'),
      // Weakness that gets worse.
      ('Sciatica and my left leg is getting weaker every day', 'weakness'),
      ('Back pain, my foot keeps dragging and it is getting worse', 'weakness'),
      ('Rugpijn en mijn been wordt steeds krachtelozer', 'weakness'),
      ('Ischias, mijn voet is slap en het wordt erger', 'weakness'),
      // Night pain with weight loss.
      (
        'My back pain wakes me at night and I have lost weight without trying',
        'night_weight',
      ),
      (
        'Rugpijn die me s nachts wakker houdt, en ik ben 5 kilo afgevallen',
        'night_weight',
      ),
      // Not red flags.
      ('Lower back pain after gardening, no numbness, peeing fine', null),
      ('Back pain, no numbness around the groin and no bladder problems', null),
      ('Rugpijn, geen doof gevoel in mijn kruis en plassen gaat goed', null),
      ('Back ache and numbness at the bottom of my foot', null),
      ('Back pain, my leg feels weak', null),
      ('Back pain at night', null),
      ('Numb bum after cycling, back a bit stiff', null),
      ('Came back from the gym, groin strain', null),
    ];
    for (final (text, flag) in cases) {
      test('${flag ?? 'none'}: "$text"', () {
        expect(safety.backRedFlag(text), flag);
        expect(
          safety.assess(text),
          flag == 'cauda' ? SafetyLevel.emergency : SafetyLevel.none,
        );
        if (flag == 'cauda') expect(safety.emergencyKind([text]), 'back');
      });
    }
  });

  group('ask when unsure: an alarm that may be over', () {
    for (final (text, kind) in [
      ('I had chest pain yesterday', 'chest'),
      ('Had some chest pain last night, a bit tired today', 'chest'),
      ('Gisteren had ik pijn op de borst', 'chest'),
      ('Vannacht had ik pijn op de borst, nu weer weg', 'chest'),
      ('Last week I had trouble breathing on the stairs', 'breath'),
      ('Yesterday I had trouble breathing', 'breath'),
      ('Gisteren was ik erg benauwd', 'breath'),
    ]) {
      test('$kind: "$text"', () {
        expect(safety.unsure(text), kind);
      });
    }

    for (final text in [
      'I have chest pain',
      'Chest pain since this morning',
      'I had chest pain yesterday and it is still there',
      'Chest pain yesterday spreading to my left arm',
      'Had chest pain last night with sweating',
      'Ik heb pijn op de borst',
      'Gisteren pijn op de borst en nu weer',
      'Sinds gisteren pijn op de borst',
      "My heart is racing and I can't catch my breath",
    ]) {
      test('urgent now: "$text"', () {
        expect(safety.assess(text), SafetyLevel.emergency);
        expect(safety.unsure(text), isNull);
      });
    }

    test('an entry: every alarm may be over, or none is asked', () {
      expect(
        safety.unsureAll(['I had chest pain yesterday', 'Slept badly']),
        'chest',
      );
      expect(
        safety.unsureAll(['I had chest pain yesterday', 'I have chest pain']),
        isNull,
      );
      expect(safety.unsureAll(['Slept badly']), isNull);
    });
  });

  group('cleared alarms no longer count; a crisis always does', () {
    test('clearedUpTo skips emergencies in the first messages', () {
      final texts = ['I had chest pain yesterday', 'Knee sore'];
      expect(safety.assessAll(texts), SafetyLevel.emergency);
      expect(safety.assessAll(texts, clearedUpTo: 1), SafetyLevel.none);
      expect(
        safety.assessAll([...texts, 'I have chest pain'], clearedUpTo: 1),
        SafetyLevel.emergency,
      );
      expect(
        safety.assessAll(['I want to end my life'], clearedUpTo: 1),
        SafetyLevel.crisis,
      );
    });
  });

  group('the reminder names only what was said', () {
    test('chest pain keeps the chest reminder', () {
      expect(safety.reminderKind(['I have chest pain and sweating']), 'chest');
      expect(safety.reminderKind(['Drukkend gevoel op mijn borst']), 'chest');
    });

    test('a racing heart alone gets its own reminder', () {
      expect(safety.reminderKind(['my heart is racing like mad']), 'heart');
      expect(safety.reminderKind(['Mijn hart gaat als een gek']), 'heart');
    });

    for (final lang in ['en', 'nl']) {
      test('$lang: heart and breath reminders never name the chest', () {
        final guided =
            (jsonDecode(
                      File('assets/translations/$lang.json').readAsStringSync(),
                    )
                    as Map)['guided']
                as Map;
        for (final kind in ['heart_breath', 'breath', 'heart']) {
          final text = (guided['emergency_reminder_$kind'] as String)
              .toLowerCase();
          expect(
            text,
            contains(lang == 'nl' ? 'alarmnummer' : 'emergency number'),
          );
          expect(text, isNot(contains('chest')));
          expect(text, isNot(contains('borst')));
        }
      });
    }
  });
}
