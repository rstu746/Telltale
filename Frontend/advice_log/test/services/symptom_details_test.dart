import 'dart:convert';
import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/backup_service.dart';
import 'package:advice_log/services/clarifier.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/journal_guide.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/report_builder.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'llm_schemas_test.dart' show freeKeyedObjects;

Map<String, dynamic> _strings(String lang) =>
    jsonDecode(File('assets/translations/$lang.json').readAsStringSync())
        as Map<String, dynamic>;

String Function(String, {Map<String, String>? args}) _translator(String lang) {
  final data = _strings(lang);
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

/// A model that answers [json] with [reply], or throws when [fails].
class _PickingEngine implements LlmEngine {
  _PickingEngine(this.reply, {this.fails = false});

  final Map<String, dynamic> reply;
  final bool fails;
  String? prompt;
  Map<String, dynamic>? schema;

  @override
  LlmLocation get location => LlmLocation.device;

  @override
  String get displayName => 'Picker';

  @override
  Future<String> chat({
    required String system,
    required List<LlmTurn> history,
    double? temperature,
    int? maxOutputTokens,
    void Function(String partial)? onPartial,
  }) async => '';

  @override
  Future<Map<String, dynamic>> json({
    required String system,
    required String prompt,
    required Map<String, dynamic> schema,
    int? maxOutputTokens,
  }) async {
    this.prompt = prompt;
    this.schema = schema;
    if (fails) throw const LlmException('down');
    return reply;
  }
}

List<String> _ids(Topic t, {DetailCourse course = DetailCourse.fresh}) => [
  for (final q in SymptomDetails.questionsFor(t, course: course)) q.id,
];

void main() {
  late Directory dir;
  late ChatRepository repo;
  final today = DateTime(2026, 12, 10, 9);

  ChatRepository repository(String lang) => ChatRepository(
    AssistantService(
      engine: () => null,
      guided: GuidedAssistant(translate: _translator(lang)),
      guide: JournalGuide(translate: _translator(lang)),
    ),
    SettingsRepository(),
  );

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_details');
    await Database.initForTesting(dir.path);
    repo = repository('en');
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  /// An entry [daysAgo] days before [today], in [lang]; the stored chat
  /// and the reply.
  Future<(Chat, String)> say(
    String text, {
    int daysAgo = 0,
    String lang = 'en',
  }) async {
    final r = lang == 'en' ? repo : repository(lang);
    final turn = await withClock(
      Clock.fixed(today.subtract(Duration(days: daysAgo))),
      () => r.sendMessage(content: text, languageCode: lang),
    );
    return (
      Database.getChatById(turn.chat.chat.id)!,
      turn.chat.messages.last.content,
    );
  }

  List<ClarifyQuestion> details(Chat chat, {int daysAgo = 0}) => withClock(
    Clock.fixed(today.subtract(Duration(days: daysAgo))),
    () => [
      for (final q in repo.openQuestions(chat))
        if (q.kind == ClarifyKind.detail) q,
    ],
  );

  Future<Chat> answer(Chat chat, ClarifyQuestion q, ClarifyAnswer a) async =>
      (await repo.answerQuestion(chat.id, q, a)).chat;

  group('the vetted set per complaint', () {
    test('a headache: where, what it feels like, what came with it', () {
      const t = Topic(HealthDomain.headache, 'Headache');
      expect(ComplaintCounts.keyOf(t), 'headache');
      expect(_ids(t), [
        'headache_where',
        'headache_feel',
        'headache_with',
        'started',
        'lasts',
      ]);
      // Going on: when it started is in the journal.
      expect(_ids(t, course: DetailCourse.ongoing), isNot(contains('started')));
    });

    test('a knee: side, when, swelling; a back: where in the back', () {
      expect(_ids(const Topic(HealthDomain.pain, 'Knee pain')), [
        'joint_side',
        'joint_when',
        'joint_swelling',
        'started',
        'lasts',
      ]);
      expect(
        _ids(const Topic(HealthDomain.pain, 'Back pain')).first,
        'back_where',
      );
      // Two parts at once: only the general questions.
      expect(_ids(const Topic(HealthDomain.pain, 'Knee and back pain')), [
        'started',
        'lasts',
      ]);
    });

    test('stomach pain, dizziness, tiredness, a cough, a rash', () {
      expect(_ids(const Topic(HealthDomain.digestive, 'Stomach ache')), [
        'belly_where',
        'belly_feel',
        'belly_meals',
        'started',
        'lasts',
      ]);
      // Not a pain: only when it started.
      expect(_ids(const Topic(HealthDomain.digestive, 'Diarrhoea')), [
        'started',
      ]);
      expect(_ids(const Topic(HealthDomain.headache, 'Dizziness')).take(2), [
        'dizzy_feel',
        'dizzy_when',
      ]);
      expect(_ids(const Topic(HealthDomain.sleep, 'Fatigue')), [
        'fatigue_when',
        'started',
      ]);
      expect(_ids(const Topic(HealthDomain.respiratory, 'Cough')), [
        'cough_kind',
        'started',
      ]);
      expect(_ids(const Topic(HealthDomain.skin, 'Rash')), [
        'rash_itch',
        'rash_where',
        'started',
      ]);
    });

    test('nothing about what the alarm flow handles', () {
      for (final t in const [
        Topic(HealthDomain.heart, 'Chest pain'),
        Topic(HealthDomain.heart, 'Palpitations'),
        Topic(HealthDomain.respiratory, 'Shortness of breath'),
        Topic(HealthDomain.headache, 'Numbness in my arm'),
        Topic(HealthDomain.mental, 'Panic attack'),
      ]) {
        expect(_ids(t), isEmpty, reason: t.tag);
        expect(
          _ids(t, course: DetailCourse.back),
          isEmpty,
          reason: '${t.tag} back again',
        );
      }
    });

    test('every question and answer is in English and Dutch', () {
      for (final lang in ['en', 'nl']) {
        final t = _translator(lang);
        for (final q in SymptomDetails.all) {
          for (final variant in ['ongoing', 'back']) {
            expect(
              t(q.textKey(variant: variant), args: {'name': 'x'}),
              contains('x'),
            );
          }
          for (final o in q.options) {
            expect(t('detail.o.$o'), isNotEmpty);
            expect(t('detail.r.$o'), isNotEmpty);
          }
        }
        for (final k in [
          'skip',
          'other',
          'other_title',
          'other_hint',
          'other_save',
          'other_cancel',
          'report_title',
          'report_note',
        ]) {
          expect(t('detail.$k'), isNotEmpty);
        }
      }
      expect(
        _translator('nl')(
          'detail.q.headache_where',
          args: {'name': 'hoofdpijn'},
        ),
        'Je hoofdpijn: waar zit het?',
      );
      expect(
        _translator('nl')('detail.q.context_back', args: {'name': 'hoofdpijn'}),
        'Je hoofdpijn blijft terugkomen. Wat was je aan het doen toen deze '
        'begon?',
      );
    });
  });

  group('in an entry', () {
    test('two questions at most, in order, then nothing', () async {
      var (chat, _) = await say('Headache since lunch, 5/10');
      var open = details(chat);
      expect(open, hasLength(2));
      expect(open.first.what, 'headache_where');
      expect(open.first.options, contains('behind_eyes'));
      chat = await answer(
        chat,
        open.first,
        const ClarifyAnswer.detail('front'),
      );
      open = details(chat);
      expect(open.first.what, 'headache_feel');
      chat = await answer(
        chat,
        open.first,
        const ClarifyAnswer.detail('throbbing'),
      );
      // Two answered: no more questions in this entry.
      expect(details(chat), isEmpty);

      final told = SymptomDetails.forChat(chat.id);
      expect(told.map((d) => d.answer), ['front', 'throbbing']);
      expect(SymptomDetails.forDay(today).length, 2);
      expect(SymptomDetails.forComplaint('headache').length, 2);
      expect(
        SymptomDetails.entryLines(
          chat.id,
          (k) => 'Headache',
          _translator('en'),
        ),
        ['Headache: front of the head, throbbing'],
      );
    });

    test('Dutch: the same questions', () async {
      final (chat, _) = await say('Hoofdpijn sinds vanmiddag', lang: 'nl');
      final open = details(chat);
      expect(open.first.what, 'headache_where');
      expect(
        _translator('nl')(
          SymptomDetails.byId(open.first.what!)!.textKey(),
          args: {'name': 'hoofdpijn'},
        ),
        'Je hoofdpijn: waar zit het?',
      );
    });

    test('no questions where urgent help was advised', () async {
      final (chat, _) = await say(
        "Crushing chest pain spreading to my arm and I can't breathe",
      );
      expect(repo.openQuestions(chat), isEmpty);
    });

    test('what was told is not asked again the next days', () async {
      var (first, _) = await say('Headache all afternoon', daysAgo: 6);
      final q = details(first, daysAgo: 6).first;
      expect(q.what, 'headache_where');
      first = await withClock(
        Clock.fixed(today.subtract(const Duration(days: 6))),
        () => answer(first, q, const ClarifyAnswer.detail('temples')),
      );
      final (later, _) = await say('Headache again today');
      expect(
        details(later).map((q) => q.what),
        isNot(contains('headache_where')),
      );
    });

    test('a question skipped twice is not asked again', () async {
      for (final daysAgo in [20, 10]) {
        final (chat, _) = await say('Headache today', daysAgo: daysAgo);
        final q = details(
          chat,
          daysAgo: daysAgo,
        ).firstWhere((q) => q.what == 'headache_where');
        await answer(chat, q, ClarifyAnswer.skip);
        // Skipped: nothing kept, the next one comes.
        expect(SymptomDetails.forChat(chat.id), isEmpty);
      }
      final (chat, _) = await say('Headache today');
      expect(
        details(chat).map((q) => q.what),
        isNot(contains('headache_where')),
      );
    });

    test('"not sure" counts as answered, and is not shown', () async {
      var (chat, _) = await say('Headache since lunch');
      final q = details(chat).first;
      chat = await answer(chat, q, ClarifyAnswer.notSure);
      expect(details(chat).first.what, isNot(q.what));
      expect(SymptomDetails.forChat(chat.id).single.answer, 'unsure');
      expect(
        SymptomDetails.entryLines(chat.id, (k) => k, _translator('en')),
        isEmpty,
      );
    });
  });

  group('what were you doing', () {
    test('back again: asked after where, "keeps coming back"', () async {
      await say('Headache today', daysAgo: 5);
      final (chat, _) = await say('Headache again, came on this afternoon');
      final course = repo
          .timeline(since: today.subtract(const Duration(days: 14)))
          .byEntry[chat.id]!['headache']!
          .course;
      // Where it is on the map first, then what they were doing.
      expect(details(chat).first.what, SymptomDetails.headacheWhere.id);
      final first = details(chat)[1];
      expect(first.what, DetailQuestion.context);
      expect(course.name, 'recurring');
      expect(first.variant, 'back');
      expect(first.options, contains('screen'));
      expect(
        _translator('en')(
          SymptomDetails.contextQuestion.textKey(variant: 'back'),
          args: {'name': 'headache'},
        ),
        'Your headache keeps coming back. What were you doing when this one '
        'started?',
      );
    });

    test('going on: asked once in the episode, "still going"', () async {
      final (day1, _) = await say('Bad headache today', daysAgo: 1);
      final (day2, _) = await say('Still got that headache, day 2');
      final course = repo
          .timeline(since: today.subtract(const Duration(days: 14)))
          .byEntry[day2.id]!['headache']!
          .course;
      expect(course.name, 'continuing');
      expect(details(day2).first.what, SymptomDetails.headacheWhere.id);
      final q = details(day2)[1];
      expect(q.what, DetailQuestion.context);
      expect(q.variant, 'ongoing');
      await answer(day2, q, const ClarifyAnswer.detail('screen'));
      // Already told for this episode: not asked again on day 3.
      final (day3, _) = await say('Headache still there', daysAgo: -1);
      expect(
        details(day3, daysAgo: -1).map((q) => q.what),
        isNot(contains(DetailQuestion.context)),
      );
      expect(day3.continuesId ?? day2.id, isNot(day1.id == day3.id));
    });

    test('own words are kept and shown in quotes', () async {
      await say('Headache today', daysAgo: 5);
      var (chat, _) = await say('Headache again this afternoon');
      final q = details(
        chat,
      ).firstWhere((q) => q.what == DetailQuestion.context);
      chat = await answer(
        chat,
        q,
        const ClarifyAnswer.detail(SymptomDetail.other, text: ' on the train '),
      );
      final d = SymptomDetails.forChat(chat.id).single;
      expect(d.answer, SymptomDetail.other);
      expect(d.text, 'on the train');
      expect(
        SymptomDetails.entryLines(
          chat.id,
          (k) => 'Headache',
          _translator('en'),
        ),
        ['Headache: “on the train”'],
      );
    });
  });

  group('the replies say how it goes, never how often', () {
    test('EN and NL', () async {
      await say('Back pain after lifting boxes', daysAgo: 1);
      final (_, en) = await say('My back still hurts and now my shoulder too');
      expect(en, contains('Your back pain is still going (since '));
      expect(en, contains('Your shoulder pain is new.'));
      for (final tally in [
        RegExp(r'\b\d+ times\b'),
        RegExp(r'\(day \d+\)'),
        RegExp(r'Compared with'),
        RegExp(r'this week'),
      ]) {
        expect(en, isNot(matches(tally)));
      }
    });

    test('back again: the date it was last there', () async {
      await say('Headache today', daysAgo: 5);
      final (_, reply) = await say('Headache again, came on this afternoon');
      expect(reply, isNot(contains('times')));
      expect(reply, isNot(contains('(day')));
      expect(reply, contains('Your headache is back. Last time was '));
    });
  });

  group('the doctor report', () {
    test('what it was like and what the user was doing, no counts', () async {
      final entries = <Chat>[];
      for (final (daysAgo, where, doing) in [
        (12, 'front', 'screen'),
        (6, 'front', 'not_eaten'),
        (2, 'temples', 'screen'),
      ]) {
        final chat = Chat(
          id: 'h$daysAgo',
          title: 'Headache',
          createdAt: today.subtract(Duration(days: daysAgo)),
          domainId: 'headache',
          tag: 'Headache',
        );
        await Database.updateChat(chat);
        entries.add(chat);
        await SymptomDetails.record(chat, 'headache', 'headache_where', where);
        await SymptomDetails.record(
          chat,
          'headache',
          'headache_feel',
          'throbbing',
        );
        await SymptomDetails.record(chat, 'headache', 'context', doing);
      }
      final report = ReportBuilder(translate: _translator('en')).build(
        chats: entries,
        checkIns: const [],
        options: ReportOptions(
          from: today.subtract(const Duration(days: 14)),
          to: today,
        ),
        details: SymptomDetails.allAnswers(),
      );
      expect(report, contains('WHAT IT WAS LIKE'));
      expect(
        report,
        contains(
          '- Headache: usually front of the head; usually throbbing. '
          'When it started: at a screen or working, without having eaten',
        ),
      );
      final section = report.substring(report.indexOf('WHAT IT WAS LIKE'));
      final line = section.split('\n').firstWhere((l) => l.startsWith('- '));
      expect(line, isNot(matches(RegExp(r'\d'))));
    });

    test('nothing told: no section', () {
      final report = ReportBuilder(translate: _translator('en')).build(
        chats: const [],
        checkIns: const [],
        options: ReportOptions(from: today, to: today),
      );
      expect(report, isNot(contains('WHAT IT WAS LIKE')));
    });
  });

  group('kept with the journal', () {
    test('a backup brings the answers back; delete takes them', () async {
      var (chat, _) = await say('Headache since lunch');
      chat = await answer(
        chat,
        details(chat).first,
        const ClarifyAnswer.detail('behind_eyes'),
      );
      final backups = BackupService(iterations: 1000);
      final bytes = await backups.createBackup('correct horse battery');
      expect(
        backups.exportCsv()['symptom-details.csv'],
        contains('headache_where,behind_eyes'),
      );

      await Database.clearAllData();
      expect(SymptomDetails.allAnswers(onlyExisting: false), isEmpty);

      await backups.restore(bytes, 'correct horse battery');
      expect(SymptomDetails.forChat(chat.id).single.answer, 'behind_eyes');

      await Database.deleteChat(chat.id);
      expect(SymptomDetails.allAnswers(onlyExisting: false), isEmpty);
    });
  });

  group('the on-device model chooses among the vetted questions', () {
    Future<Chat> knee() async {
      final (chat, _) = await say('My knee hurts after the long walk');
      return chat;
    }

    test(
      'the first question stays fixed; its choice orders the rest',
      () async {
        final chat = await knee();
        final before = Clarifier.detailQuestions(chat).map((q) => q.what);
        expect(before.first, 'joint_side');
        final key = chat.topics
            .map(ComplaintCounts.keyOf)
            .firstWhere((k) => k.startsWith('body:knee'));
        final engine = _PickingEngine({
          'ask': ['$key/joint_swelling', '$key/lasts'],
        });
        final kept = await SymptomDetails.pick(
          engine,
          chat,
          'My knee hurts after the long walk',
          candidates: {
            key: ['joint_side', 'joint_when', 'joint_swelling', 'lasts'],
          },
        );
        expect(kept, isTrue);
        expect(engine.prompt, contains('$key/joint_swelling'));
        // A schema the on-device decoder takes: no free-keyed objects.
        expect(freeKeyedObjects(engine.schema!), isEmpty);
        expect(Clarifier.detailQuestions(chat).map((q) => q.what), [
          'joint_side',
          'joint_swelling',
        ]);
      },
    );

    test('the model is only asked when there is a choice to make', () async {
      final chat = await knee();
      // A knee has more vetted questions than the two that fit.
      expect(Clarifier.hasDetailChoice(chat), isTrue);
      await say('Headache today', daysAgo: 5);
      final (single, _) = await say('Headache again this afternoon');
      final open = Clarifier.detailQuestions(single, unlimited: true);
      expect(
        Clarifier.hasDetailChoice(single),
        open.length > SymptomDetails.maxPerEntry,
      );
    });

    test('anything outside the vetted lists is ignored', () async {
      final chat = await knee();
      final kept = await SymptomDetails.pick(
        _PickingEngine({
          'ask': ['Does it hurt when you kneel?', 'body:knee/diagnose'],
          'chips': [
            {
              'complaint': 'headache',
              'activities': ['screen', 'made up', 'heat', 'stressed'],
            },
          ],
        }),
        chat,
        'My knee hurts',
        candidates: {
          'body:knee': ['joint_side', 'joint_when'],
        },
      );
      expect(kept, isFalse);
      expect(SymptomDetails.pickOf(chat.id), isNull);
      expect(Clarifier.detailQuestions(chat).first.what, 'joint_side');
    });

    test('chips stay the full vetted list on screen', () async {
      await say('Headache today', daysAgo: 5);
      final (chat, _) = await say('Headache again this afternoon');
      final kept = await SymptomDetails.pick(
        _PickingEngine({
          'ask': <String>[],
          'chips': [
            {
              'complaint': 'headache',
              'activities': [
                'screen',
                'not_eaten',
                'made up',
                'heat',
                'stressed',
              ],
            },
          ],
        }),
        chat,
        'Headache again this afternoon',
        candidates: const {},
        contextKeys: const {'headache'},
      );
      expect(kept, isTrue);
      expect(SymptomDetails.pickOf(chat.id)!.chips['headache'], [
        'screen',
        'not_eaten',
        'heat',
        'stressed',
      ]);
      // Shown first, so it never changes under the user's finger.
      final context = details(
        chat,
      ).firstWhere((q) => q.what == DetailQuestion.context);
      expect(context.options, SymptomDetails.contextQuestion.options);
    });

    test('a model that fails leaves the fixed order', () async {
      final chat = await knee();
      final kept = await SymptomDetails.pick(
        _PickingEngine(const {}, fails: true),
        chat,
        'My knee hurts',
        candidates: {
          'body:knee': ['joint_side'],
        },
      );
      expect(kept, isFalse);
      expect(Clarifier.detailQuestions(chat).first.what, 'joint_side');
    });
  });
}
