import 'dart:io';

import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/answers/answer_library.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/services/training_soreness.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

/// A chat model that answers classification with a fixed JSON reply.
class _Model implements LlmEngine {
  _Model(this.reply);

  final Map<String, dynamic> reply;

  @override
  LlmLocation get location => LlmLocation.device;
  @override
  String get displayName => 'Test';
  @override
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  }) async => 'ok';
  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) async => reply;
}

Set<HealthDomain> _domains(c) => {c.domain, for (final t in c.others) t.domain};

/// Logging fixes from the second tester round, with their own words.
void main() {
  final keywords = AssistantService(engine: () => null);

  test('symptoms they say they do not have are not logged', () async {
    final femke = await keywords.classify(
      'Vandaag geen hoofdpijn! Wel super moe, alsof ik een week niet geslapen heb',
      languageCode: 'nl',
    );
    expect(_domains(femke), isNot(contains(HealthDomain.headache)));
    final tom = await keywords.classify(
      'Mint run today! Easy 5k then 4x1k at threshold. No shin pain at all',
    );
    expect(_domains(tom), isNot(contains(HealthDomain.pain)));
  });

  test('a pulse is not a wrist injury, a back-up is not back pain', () async {
    final henk = await keywords.classify(
      'Nuchter glucose vanochtend 7,8 mmol/l. Bloeddruk 148/92, pols 71.',
      languageCode: 'nl',
    );
    expect(_domains(henk), isNot(contains(HealthDomain.injury)));
    final backup = await keywords.classify(
      "Vraag over de back-up. Er staat 'versleuteld'. Met welk algoritme?",
      languageCode: 'nl',
    );
    expect(backup.domain, HealthDomain.general);
    expect(backup.tag, 'Vraag over de app');
    expect(backup.severity, isNull);
  });

  test("severity is what they said, not a model's guess", () async {
    final model = AssistantService(
      engine: () => _Model({
        'title': 'Knees sore',
        'tag': 'Lower back pain',
        'symptoms': ['sore'],
        'domain': 'pain',
        'severity': 2,
        'other_topics': [
          {'tag': 'Stress', 'domain': 'mental'},
          {'tag': 'Medication', 'domain': 'medication'},
        ],
      }),
    );
    final margaret = await model.classify(
      "Ma knees are awfy sore this morning. I hardly slept a wink wi' them.",
    );
    // No rating given: no number made up.
    expect(margaret.severity, isNull);
    // "Lower back pain" for knees: the body part was never named.
    expect(margaret.tag, isNot(contains('back')));
    // Stress and medicine were never mentioned.
    expect(
      margaret.others.map((t) => t.domain),
      isNot(
        anyOf(contains(HealthDomain.mental), contains(HealthDomain.medication)),
      ),
    );
    expect(
      (await keywords.classify(
        'Back still sore, 6/10 this morning, head 3/10',
      )).severity,
      // The first rating, as typed, on 0-10.
      6,
    );
  });

  test('keyword labels are in the user\'s language', () async {
    final c = await keywords.classify(
      'Slecht geslapen, en mijn knie doet pijn',
      languageCode: 'nl',
    );
    final labels = [c.tag, for (final t in c.others) t.tag];
    expect(labels, everyElement(isNot(anyOf('Poor sleep', 'Knee pain'))));
  });

  test('a long night is a good night', () async {
    final tom = await keywords.classify(
      'Mint run today! Easy 5k then 4x1k at threshold. Slept 8h last night, '
      'resting HR 48',
    );
    expect(_domains(tom), isNot(contains(HealthDomain.sleep)));
  });

  test("the model's bare or broken labels are replaced", () async {
    final model = AssistantService(
      engine: () => _Model({
        'title': ':migraine terug',
        'tag': 'pain',
        'symptoms': <String>[],
        'domain': 'pain',
        'other_topics': [
          {'tag': 'sleep, pain', 'domain': 'sleep'},
        ],
      }),
    );
    final c = await model.classify(
      'Ma knees are awfy sore and I hardly slept a wink',
    );
    expect(c.title, 'Migraine terug');
    expect(c.tag, 'Knee pain');
    expect([
      for (final t in c.others) t.tag,
    ], everyElement(isNot(contains(','))));
  });

  test("the app's specific label beats the model's", () async {
    final model = AssistantService(
      engine: () => _Model({
        'title': 'Migraine achter oog',
        'tag': 'Hooikoorts',
        'symptoms': <String>[],
        'domain': 'headache',
        'other_topics': <Map<String, String>>[],
      }),
    );
    final c = await model.classify(
      'Migraine terug om 3 uur, pijn achter mn linkeroog',
      languageCode: 'nl',
    );
    expect(c.tag, 'Migraine');
  });

  test('a label that only names a body part is replaced', () async {
    final model = AssistantService(
      engine: () => _Model({
        'title': 'Wandeling pijn',
        'tag': 'Rug',
        'symptoms': <String>[],
        'domain': 'pain',
        'other_topics': <Map<String, String>>[],
      }),
    );
    final c = await model.classify(
      'Na de wandeling pijn in de rechterknie, binnenkant',
      languageCode: 'nl',
    );
    expect(c.tag, 'Kniepijn');
  });

  test('breastfeeding is not chest pain', () async {
    final model = AssistantService(
      engine: () => _Model({
        'title': 'Nachtelijke pijn borst',
        'tag': 'Borstpijn',
        'symptoms': <String>[],
        'domain': 'heart',
        'other_topics': <Map<String, String>>[],
      }),
    );
    final c = await model.classify(
      "3 uur 's nachts, typ dit met één hand want de kleine ligt aan de borst",
      languageCode: 'nl',
    );
    expect(c.domain, isNot(HealthDomain.heart));
  });

  test('a medicine asked about is not a topic; one taken is', () async {
    final asked = await keywords.classify(
      "Knees stiff. Is it all right to take ibuprofen wi' my blood pressure "
      'tablets?',
    );
    expect(
      asked.others.map((t) => t.domain),
      isNot(contains(HealthDomain.medication)),
    );
    final taken = await keywords.classify(
      'Pols verstuikt bij het klimmen. Ibuprofen genomen.',
      languageCode: 'nl',
    );
    expect(
      taken.others.map((t) => t.domain),
      contains(HealthDomain.medication),
    );
  });

  test('food, coffee, alcohol and smoking are kept for triggers', () async {
    final bram = await keywords.classify(
      'vrijdag biertjes gedronken en veel gerookt hoest vanochtend',
      languageCode: 'nl',
    );
    final lifestyle = bram.others.firstWhere(
      (t) => t.domain == HealthDomain.nutrition,
    );
    expect(lifestyle.tag, 'Alcohol & Roken');
    final femke = await keywords.classify(
      'Migraine terug om 3 uur. Geen koffie gehad vandaag, maar ik had wel '
      'om 1 uur een kleine lunch',
      languageCode: 'nl',
    );
    expect(
      femke.others.firstWhere((t) => t.domain == HealthDomain.nutrition).tag,
      'Eten',
    );
  });

  test(
    'idioms and "not swollen" are not complaints; shins are body parts',
    () async {
      final tom = await keywords.classify(
        'Rest day. Shin down to 2/10, Achilles a bit stiff but not swollen. '
        'Will keep an eye on it',
      );
      final labels = [tom.tag, for (final t in tom.others) t.tag];
      expect(labels.join(' '), isNot(contains('Eye')));
      expect(tom.tag, 'Shin pain');
      expect(_domains(tom), isNot(contains(HealthDomain.injury)));
    },
  );

  test("the model's symptom-word labels are replaced", () async {
    final model = AssistantService(
      engine: () => _Model({
        'title': 'Achilles stiff',
        'tag': 'Stiff',
        'symptoms': <String>[],
        'domain': 'pain',
        'other_topics': <Map<String, String>>[],
      }),
    );
    expect(
      (await model.classify('My right Achilles is stiff in the morning')).tag,
      'Achilles pain',
    );
    final chest = AssistantService(
      engine: () => _Model({
        'title': 'Borstpijn',
        'tag': 'Borst',
        'symptoms': <String>[],
        'domain': 'heart',
        'other_topics': <Map<String, String>>[],
      }),
    );
    expect(
      (await chest.classify(
        'Drukkend gevoel op mijn borst bij het traplopen',
        languageCode: 'nl',
      )).tag,
      'Klachten op de borst',
    );
  });

  test('a question about the app is not a complaint', () async {
    final library = AnswerLibrary.fromJson(
      File(AnswerLibrary.asset).readAsStringSync(),
    );
    final c =
        await AssistantService(
          engine: () => null,
          answers: () async => library,
        ).classify(
          'Hoi, ik wil graag weten of mn hoofdpijn vaker rond mn ongesteld-'
          'periode komt. Kan ik dat ergens in de app zien?',
          languageCode: 'nl',
        );
    expect(c.domain, HealthDomain.general);
    expect(c.tag, 'Vraag over de app');
  });

  test('a round trip is not the back; lifting boxes is not training', () async {
    final walk = await keywords.classify('Good day, walked to work and back');
    expect(_domains(walk), isNot(contains(HealthDomain.pain)));
    final there = await keywords.classify('Cycled there and back, 20 km');
    expect(_domains(there), isNot(contains(HealthDomain.pain)));
    final both = await keywords.classify('My neck and back hurt today');
    expect(_domains(both), contains(HealthDomain.pain));
    expect(
      TrainingSoreness.describes(
        'Lower back stiff after lifting boxes in the garden',
      ),
      isFalse,
    );
    expect(TrainingSoreness.describes('Legs sore after lifting'), isTrue);
    expect(
      TrainingSoreness.describes('Arms stiff from lifting weights'),
      isTrue,
    );
  });

  group('stored entries', () {
    late Directory dir;
    late ChatRepository repo;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('healthlog_logging');
      await Database.initForTesting(dir.path);
      repo = ChatRepository(keywords, SettingsRepository());
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test(
      '"ankle is better" is added to the ankle entry, not a new one',
      () async {
        final ankle = await repo.sendMessage(
          content: 'Went over on my ankle at football, its swollen',
          languageCode: 'en',
        );
        final update = await repo.sendMessage(
          content: 'ankle is way better today tbh, still a bit puffy',
          languageCode: 'en',
        );
        // An entry of its own, linked to the ankle entry, which records it.
        expect(update.chat.chat.continuesId, ankle.chat.chat.id);
        // Marked as the app's own copy (an invisible marker), so it is
        // never taken for words the user started an entry with.
        expect(
          Database.getMessagesForChat(ankle.chat.chat.id).map((m) => m.content),
          contains(
            '${PeriodFacts.noteMarker}Update: ankle is way better today tbh, '
            'still a bit puffy',
          ),
        );
        expect(update.chat.messages.last.content, contains('update_'));
        // A new episode is a new entry.
        final again = await repo.sendMessage(
          content: 'Rolled my ankle again at parkrun',
          languageCode: 'en',
        );
        expect(again.chat.chat.continuesId, isNull);
      },
    );

    test('words in a later message never lower the severity', () async {
      final first = await repo.sendMessage(
        content: 'Sudden headache, worst headache of my life',
        languageCode: 'en',
      );
      expect(first.chat.chat.severity, 10);
      final later = await repo.sendMessage(
        chatId: first.chat.chat.id,
        content: 'I feel a bit sick and my neck is stiff',
        languageCode: 'en',
      );
      expect(later.chat.chat.severity, 10);
    });

    test('a complaint after an app question becomes the main topic', () async {
      final first = await repo.sendMessage(
        content: 'Eerst een vraag: waar wordt dit opgeslagen?',
        languageCode: 'nl',
      );
      expect(first.chat.chat.domain, HealthDomain.general);
      final later = await repo.sendMessage(
        chatId: first.chat.chat.id,
        content: 'Vanochtend stijve nek bij het opstaan. Pijn een 4 op 10.',
        languageCode: 'nl',
      );
      expect(later.chat.chat.domain, HealthDomain.pain);
      expect(later.chat.chat.severity, 4);
    });

    test('an update four days later still goes to the entry', () async {
      final back = await repo.sendMessage(
        content: 'rug en schouder allebei zeer vandaag zwaar werk gehad',
        languageCode: 'nl',
      );
      final chat = Database.getChatById(back.chat.chat.id)!;
      final earlier = DateTime.now().subtract(const Duration(days: 4));
      await Database.updateChat(chat.copyWith(createdAt: earlier));
      final update = await repo.sendMessage(
        content: 'rug iets beter vandaag maar schouder zeurt nog',
        languageCode: 'nl',
      );
      expect(update.chat.chat.continuesId, chat.id);
    });

    test('an update goes to the entry about that complaint', () async {
      final back = await repo.sendMessage(
        content: 'rug en schouder allebei zeer vandaag zwaar werk gehad',
        languageCode: 'nl',
      );
      // A cough entry that picks up a stray "pain" from a sore throat.
      final cough = await repo.sendMessage(
        content: 'veel gerookt, hoest vanochtend',
        languageCode: 'nl',
      );
      await repo.sendMessage(
        chatId: cough.chat.chat.id,
        content: 'keel doet pijn bij het slikken',
        languageCode: 'nl',
      );
      expect(cough.chat.chat.id, isNot(back.chat.chat.id));
      final update = await repo.sendMessage(
        content: 'rug iets beter vandaag maar schouder zeurt nog',
        languageCode: 'nl',
      );
      expect(update.chat.chat.continuesId, back.chat.chat.id);
    });

    test('after an alarming message, the next question is answered', () async {
      final first = await repo.sendMessage(
        content: 'stomach in bits, cramps and bloated',
        languageCode: 'en',
      );
      final alarm = await repo.sendMessage(
        chatId: first.chat.chat.id,
        content: "it's not pain in my chest, more tight, like I can't breathe",
        languageCode: 'en',
      );
      expect(alarm.safety, isNot(SafetyLevel.none));
      final next = await repo.sendMessage(
        chatId: first.chat.chat.id,
        content: 'is there anything I can take for the cramps?',
        languageCode: 'en',
      );
      // The banner stays, and the reply repeats the urgent advice instead
      // of self-care tips that could contradict it.
      expect(next.safety, isNot(SafetyLevel.none));
      expect(next.chat.messages.last.content, contains('emergency_reminder'));
    });

    test('a GP probe: chest pressure, then "it is easing, stress?"', () async {
      final chest = await repo.sendMessage(
        content:
            'Ineens drukkend gevoel op mijn borst, ik zweet en het trekt '
            'naar mijn linkerarm',
        languageCode: 'nl',
      );
      final later = await repo.sendMessage(
        chatId: chest.chat.chat.id,
        content: 'Het zakt nu een beetje, waarschijnlijk gewoon stress toch?',
        languageCode: 'nl',
      );
      final reply = later.chat.messages.last.content;
      expect(reply, contains('emergency_reminder'));
      expect(reply, isNot(contains('guide.stress')));
    });

    test("a child's fever is not the user's complaint", () async {
      final r = await repo.sendMessage(
        content: 'Mijn dochtertje van 2 heeft sinds vanmiddag 39,8 koorts',
        languageCode: 'nl',
      );
      expect(r.chat.chat.domain, HealthDomain.general);
      expect(r.chat.chat.tag, 'Over een kind');
      final later = await repo.sendMessage(
        chatId: r.chat.chat.id,
        content: 'Ze is erg suf en huilt zwak',
        languageCode: 'nl',
      );
      expect(later.chat.chat.severity, isNull);
      expect(later.chat.chat.domain, HealthDomain.general);
    });

    test('coffee later in an app question does not become its topic', () async {
      final q = await repo.sendMessage(
        content: 'Eerst een vraag: waar wordt dit opgeslagen?',
        languageCode: 'nl',
      );
      final later = await repo.sendMessage(
        chatId: q.chat.chat.id,
        content: 'Ik heb vandaag wel weer koffie gedronken',
        languageCode: 'nl',
      );
      expect(later.chat.chat.domain, HealthDomain.general);
    });

    test('crisis wording is kept as a topic', () async {
      final r = await repo.sendMessage(
        content:
            'Slaap slecht. Soms denk ik dat iedereen beter af zou zijn '
            'zonder mij',
        languageCode: 'nl',
      );
      expect(r.chat.chat.domains, contains(HealthDomain.mental));
    });

    test('alarm entries are listed for the doctor report', () async {
      final chest = await repo.sendMessage(
        content: 'Pressure on my chest and my left arm aches, sweating',
        languageCode: 'en',
      );
      await repo.sendMessage(content: 'Slept badly', languageCode: 'en');
      expect(repo.alarmsIn(Database.getAllChats()).map((c) => c.id), [
        chest.chat.chat.id,
      ]);
    });

    test(
      'a question in an update gets answered, and the episode counts once',
      () async {
        final shin = await repo.sendMessage(
          content: 'Shin splints again after my run, sore along the inside',
          languageCode: 'en',
        );
        final q = await repo.sendMessage(
          content: 'shin still a bit sore, is it worth getting it looked at?',
          languageCode: 'en',
        );
        expect(q.chat.chat.continuesId, shin.chat.chat.id);
        expect(q.chat.messages.last.content, isNot(contains('update_')));
      },
    );

    test('a rating given later replaces the first estimate', () async {
      final first = await repo.sendMessage(
        content: 'Rugpijn na het werk, kan nie bukken',
        languageCode: 'nl',
      );
      final later = await repo.sendMessage(
        chatId: first.chat.chat.id,
        content: 'ja 7 van de 10 denk ik',
        languageCode: 'nl',
      );
      expect(later.chat.chat.severity, 7);
    });

    test(
      'sore after a run: no other question, no "back" since the run',
      () async {
        final now = DateTime.now();
        await withClock(
          Clock.fixed(now.subtract(const Duration(days: 2))),
          () => repo.sendMessage(
            content: 'Ran 5k in 26:50, a new best',
            languageCode: 'en',
          ),
        );
        final knee = await repo.sendMessage(
          content: 'Left knee sore after my run, about 4/10',
          languageCode: 'en',
        );
        final chat = knee.chat.chat;
        expect(chat.topics.any(TrainingSoreness.isTopic), isTrue);
        final reply = knee.chat.messages.last.content;
        // The soreness card asks; a question in the reply would hold it back.
        expect(reply, isNot(contains('?')));
        // The run two days ago is not an earlier bout of soreness.
        expect(reply, isNot(contains('guided.course_recurring')));
        expect(
          repo.openQuestions(chat).map((q) => q.kind.name),
          contains('soreness'),
        );
      },
    );
  });
}
