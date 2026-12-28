import 'dart:io';

import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/medicine_mentions.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

void main() {
  Medicine med(String name) => Medicine(
    id: name,
    name: name,
    dose: '',
    kind: MedicineKind.asNeeded,
    added: DateTime(2026, 11, 1),
  );

  group('names in the entries', () {
    test('English and Dutch, in the user\'s spelling, each once', () {
      expect(MedicineMentions.inText("I'm on metformin and took ibuprofen"), [
        'Metformin',
        'Ibuprofen',
      ]);
      expect(
        MedicineMentions.inText(
          'Ik slik metformine 2x 500 mg. Metformine helpt wel.',
        ),
        ['Metformine'],
      );
    });

    test('not where the user says they do not take it', () {
      expect(MedicineMentions.inText('I took no paracetamol today'), isEmpty);
      expect(MedicineMentions.inText('Geen ibuprofen genomen'), isEmpty);
      expect(MedicineMentions.inText('Gestopt met omeprazol'), isEmpty);
    });

    test('not offered when added already, or offered before', () {
      final texts = [
        'Ik slik metformine en soms paracetamol',
        'Took Metformin again, and amlodipine',
      ];
      expect(MedicineMentions.offers(texts: texts, have: const []), [
        'Metformine',
        'Paracetamol',
        'Amlodipine',
      ]);
      expect(
        MedicineMentions.offers(
          texts: texts,
          have: [med('Paracetamol 500 mg')],
          done: {'metformin'},
        ),
        ['Amlodipine'],
      );
    });
  });

  group('taken, as the patient wrote it', () {
    test('English: taken counts; questions, "no" and "about" do not', () {
      expect(MedicineMentions.takenIn('Took 2 paracetamol this morning.'), [
        'Paracetamol',
      ]);
      expect(MedicineMentions.takenIn('No ibuprofen today.'), isEmpty);
      expect(MedicineMentions.takenIn("Didn't take ibuprofen."), isEmpty);
      expect(
        MedicineMentions.takenIn('Can I take ibuprofen with my tablets?'),
        isEmpty,
      );
      expect(
        MedicineMentions.takenIn('I have a question about ibuprofen.'),
        isEmpty,
      );
    });

    test('Dutch: taken counts; questions, "geen" and "vraag over" do not', () {
      expect(
        MedicineMentions.takenIn(
          'heb 2 ibuprofen genomen van 400 '
          'mag dat eigenlijk met mijn bloeddrukpillen?',
        ),
        ['Ibuprofen'],
      );
      expect(MedicineMentions.takenIn('Geen ibuprofen genomen.'), isEmpty);
      expect(
        MedicineMentions.takenIn('Mag ik ibuprofen met mijn pillen?'),
        isEmpty,
      );
      expect(
        MedicineMentions.takenIn('Ik heb een vraag over ibuprofen.'),
        isEmpty,
      );
    });
  });

  group('offered once', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('mentions');
      await Database.initForTesting(dir.path);
    });
    tearDown(() async {
      await Hive.close();
      await dir.delete(recursive: true);
    });

    test('from the user\'s own words; "No thanks" is final', () async {
      final now = DateTime(2026, 12, 4, 12);
      await withClock(Clock.fixed(now), () async {
        final c = await Database.createChat(
          title: 'Knee',
          createdAt: DateTime(2026, 12, 2),
        );
        await Database.createMessage(
          chatId: c.id,
          content: 'Knee sore again, took naproxen',
          isByUser: true,
        );
        // The app's reply naming a medicine is not the user's.
        await Database.createMessage(
          chatId: c.id,
          content: 'Some people use paracetamol for this.',
          isByUser: false,
        );
        expect(MedicineMentions.next(const []), 'Naproxen');
        await MedicineMentions.markDone('Naproxen');
        expect(MedicineMentions.next(const []), isNull);

        // Older than 30 days: not offered.
        final old = await Database.createChat(
          title: 'Old',
          createdAt: DateTime(2026, 10, 1),
        );
        await Database.createMessage(
          chatId: old.id,
          content: 'Ik nam omeprazol',
          isByUser: true,
        );
        expect(MedicineMentions.next(const []), isNull);
      });
    });
  });
}
