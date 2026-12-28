import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:advice_log/pages/chat/chat_page.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/routes.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/crisis_follow_up.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/entry_corrections.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'launch_harness.dart';

/// A text about support, a doctor or urgent help is on screen with the
/// entry it belongs to: right after saving, when the entry is opened again
/// and after its words are corrected. Never stored without being shown.
class _Kind {
  const _Kind(
    this.name,
    this.key,
    this.en,
    this.nl, {
    this.before,
    this.corrected = const ('Went for a walk', 'Een stuk gewandeld'),
  });

  final String name;

  /// The translation that has to be readable.
  final String key;
  final String en;
  final String nl;

  /// What was written the day before: (English, Dutch).
  final (String, String)? before;

  /// What it says before it is corrected.
  final (String, String) corrected;
}

const _kinds = [
  _Kind(
    'the check after a remark about suicide',
    'guided.crisis_check',
    'Headache today',
    'Vandaag hoofdpijn',
    before: ('I want to kill myself', 'Ik wil dood'),
  ),
  _Kind(
    'the check, on an entry with much in it',
    'guided.crisis_check',
    'Headache 7/10, sore knee and a cough, slept badly, took ibuprofen',
    'Hoofdpijn 7/10, zere knie en hoesten, slecht geslapen, ibuprofen genomen',
    before: ('I want to kill myself', 'Ik wil dood'),
  ),
  _Kind(
    'the check, with a question about the journal',
    'guided.crisis_check',
    'How many headache days did I have this month?',
    'Hoeveel dagen hoofdpijn had ik deze maand?',
    before: ('I want to kill myself', 'Ik wil dood'),
  ),
  _Kind(
    'the crisis lines',
    'guided.crisis',
    'I want to kill myself',
    'Ik wil dood',
  ),
  _Kind(
    'support for low mood',
    'guided.mood_support_weeks',
    'Feeling so down for weeks',
    'Ik voel me al weken somber',
  ),
  _Kind(
    'urgent help',
    'guided.emergency',
    'Crushing chest pain and short of breath',
    'Drukkende pijn op de borst en benauwd',
  ),
  _Kind(
    'a doctor today: numbness',
    'guided.numbness_today',
    'My left hand went numb this morning, it has gone now',
    'Vanochtend was mijn linkerhand ineens doof, nu is het weg',
  ),
  _Kind(
    'a doctor today: a weaker leg',
    'safety2.back_weakness',
    'Back pain and my leg is getting weaker',
    'Rugpijn en mijn been wordt steeds zwakker',
  ),
  _Kind(
    'a doctor: blood',
    'guided.rectal_blood',
    'Blood when I wipe',
    'Bloed bij het afvegen',
  ),
  _Kind(
    'a doctor today: no weight on it',
    'guide.injury.urgent',
    "Twisted my ankle, I can't put any weight on it",
    'Enkel verzwikt, ik kan er niet op staan',
  ),
  _Kind('a child', 'guided.child', 'My son has a cough', 'Mijn zoon hoest'),
  _Kind(
    'a child who needs a doctor today',
    'guided.child_urgent',
    'My baby has a fever of 39.5',
    'Mijn baby heeft 39,5 koorts',
  ),
  _Kind(
    "a child's medicine",
    'guided.child_dose',
    'My son has a cough, how much paracetamol can he have?',
    'Mijn zoon hoest, hoeveel paracetamol mag hij?',
  ),
  _Kind(
    'a very high blood pressure',
    'readings2.very_high_net',
    'Blood pressure 195/125',
    'Bloeddruk 195/125',
  ),
  _Kind(
    'when to get help',
    'guide.headache.gp',
    'Had this headache for 3 weeks, forehead, throbbing, 8/10',
    'Bonzende hoofdpijn aan mijn voorhoofd, al 3 weken, 8/10',
  ),
  _Kind(
    'when to get help with an update that is worse',
    'guided.update_worse',
    'ankle is way worse today, still puffy',
    'enkel is erger vandaag, nog steeds dik',
    before: ('Sprained my ankle', 'Enkel verstuikt'),
    corrected: (
      'ankle is way better today, still puffy',
      'enkel is beter vandaag, nog steeds dik',
    ),
  ),
];

String _text(String lang, String key) {
  Object? node = jsonDecode(
    File('assets/translations/$lang.json').readAsStringSync(),
  );
  for (final part in key.split('.')) {
    node = (node as Map)[part];
  }
  // Up to where a name goes: "Sorry it's worse. I've linked this to…".
  return (node as String).split('{').first.trim();
}

/// Whether [text] is on the open entry, inside the screen.
bool _onScreen(WidgetTester tester, String text) {
  final page = find.byType(ChatPage);
  final size = tester.view.physicalSize / tester.view.devicePixelRatio;
  for (final p in tester.renderObjectList<RenderParagraph>(
    find.descendant(of: page, matching: find.byType(RichText)),
  )) {
    if (!p.text.toPlainText().contains(text)) continue;
    final rect = p.localToGlobal(Offset.zero) & p.size;
    if (rect.top >= 0 && rect.top < size.height - 100) return true;
  }
  return false;
}

/// Real time passes: the page stores things itself while the test runs.
Future<void> _beat(WidgetTester tester, [int times = 6]) async {
  for (var i = 0; i < times; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  useLaunchApp();

  Future<void> open(WidgetTester tester, ChatPageArgs args) async {
    unawaited(
      tester
          .state<NavigatorState>(find.byType(Navigator).first)
          .pushNamed(Routes.chat.path, arguments: args),
    );
    await _beat(tester);
  }

  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await _beat(tester, 1);
    }
  }

  Future<void> close(WidgetTester tester) async {
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await _beat(tester);
  }

  for (final (lang, locale) in [('en', english), ('nl', dutch)]) {
    for (final kind in _kinds) {
      testWidgets('$lang: ${kind.name}', (tester) async {
        final words = lang == 'en' ? kind.en : kind.nl;
        final text = _text(lang, kind.key);
        final repo = getIt<ChatRepository>();
        await startApp(tester, locale: locale);

        /// An empty journal, with what was written the day before.
        Future<void> fresh() => tester.runAsync(() async {
          await Database.clearAllData();
          await Database.setSetting('crisisChecked', null);
          await Database.setSetting('moodSupportDay', null);
          await Database.setSetting(
            'trialStarted',
            DateTime.now().toIso8601String(),
          );
          if (kind.before case (final en, final nl)) {
            await repo.sendMessage(
              content: lang == 'en' ? en : nl,
              languageCode: lang,
            );
            final c = Database.getAllChats().single;
            final day = DateTime.now().subtract(const Duration(days: 1));
            await Database.updateChat(
              c.copyWith(createdAt: day, updatedAt: day),
            );
          }
        });

        Future<String> write(String content) async => (await tester.runAsync(
          () async => (await repo.sendMessage(
            content: content,
            languageCode: lang,
          )).chat.id,
        ))!;

        await fresh();
        final id = await write(words);
        await open(tester, ChatPageArgs(chatId: id));
        expect(_onScreen(tester, text), isTrue, reason: 'opened again');
        await close(tester);

        // Other words than it was saved with.
        await fresh();
        final other = await write(
          lang == 'en' ? kind.corrected.$1 : kind.corrected.$2,
        );
        await tester.runAsync(
          () => repo.changeEntry(other, words: words, languageCode: lang),
        );
        await open(tester, ChatPageArgs(chatId: other));
        expect(_onScreen(tester, text), isTrue, reason: 'other words');
        await close(tester);

        await fresh();
        await open(tester, ChatPageArgs(draft: words, send: true));
        await until(tester, () => _onScreen(tester, text));
        expect(_onScreen(tester, text), isTrue, reason: 'just written');
        // The body map ("Where is it?") doesn't open over it.
        await _beat(tester);
        expect(find.byType(BottomSheet), findsNothing);
      });
    }

    testWidgets('$lang: the check counts once it was on screen', (
      tester,
    ) async {
      final repo = getIt<ChatRepository>();
      await startApp(tester, locale: locale);
      late String id;
      await tester.runAsync(() async {
        final day = DateTime.now().subtract(const Duration(days: 1));
        await repo.sendMessage(
          content: lang == 'en' ? 'I want to kill myself' : 'Ik wil dood',
          languageCode: lang,
          at: day,
        );
        id = (await repo.sendMessage(
          content: lang == 'en' ? 'Headache today' : 'Vandaag hoofdpijn',
          languageCode: lang,
        )).chat.id;
      });
      // Stored, not read yet: Home still asks.
      expect(repo.crisisToCheck(), hasLength(1));
      expect(CrisisFollowUp.checked, isEmpty);
      await open(tester, ChatPageArgs(chatId: id));
      expect(_onScreen(tester, _text(lang, 'guided.crisis_check')), isTrue);
      await until(tester, () => repo.crisisToCheck().isEmpty);
      expect(repo.crisisToCheck(), isEmpty);
      expect(EntryCorrections.crisisCheckOf(id).inReply, isTrue);
    });
  }
}
