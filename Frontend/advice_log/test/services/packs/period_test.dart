import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/packs/period.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

String _t(String key, {Map<String, String>? args}) => key;

void main() {
  group('period words', () {
    test('a period day is read in English and Dutch', () {
      expect(Period.mentionsDay('period started today'), isTrue);
      expect(Period.mentionsDay('ongesteld vandaag'), isTrue);
      expect(Period.mentionsDay('day 2 of my period'), isTrue);
      expect(Period.dayNumber('day 3 of my period'), 3);
      expect(Period.dayNumber('dag 2 van mijn menstruatie'), 2);
    });

    test('a period that is late, due or absent is not a period day', () {
      expect(Period.mentionsDay('ongesteld over 2 dagen'), isFalse);
      expect(Period.mentionsDay('my period is late'), isFalse);
      expect(Period.mentionsDay('no period this month'), isFalse);
      expect(Period.mentionsDay('nog niet ongesteld'), isFalse);
    });

    test('cramps need a period day and no denial', () {
      expect(Period.mentionsCramps('period started, bad cramps'), isTrue);
      expect(Period.mentionsCramps('ongesteld, buikkrampen'), isTrue);
      expect(Period.mentionsCramps('bad cramps after dinner'), isFalse);
    });

    test('"day 3" fills in the two days before', () {
      final at = DateTime(2026, 3, 10, 9);
      final days = PeriodDays.of([
        Chat(id: '1', title: 'day 3 of my period', createdAt: at),
      ], textOf: (c) => c.title);
      expect(days.days, hasLength(3));
      expect(days.starts.single, DateTime(2026, 3, 8));
    });
  });

  group('period cramps are their own complaint', () {
    late ChatRepository chats;
    setUp(() async {
      await initializeDateFormatting('en');
      final dir = await Directory.systemTemp.createTemp('period_test');
      await Database.initForTesting(dir.path);
      chats = ChatRepository(
        AssistantService(
          engine: () => null,
          guided: GuidedAssistant(translate: _t),
        ),
        SettingsRepository(),
      );
    });

    Future<Chat> log(String text, String lang) async {
      await chats.sendMessage(content: text, languageCode: lang);
      return (await chats.getAllChats()).reduce(
        (a, b) => a.createdAt.isAfter(b.createdAt) ? a : b,
      );
    }

    test('English: never stomach upset', () async {
      final c = await log('period started today, bad cramps', 'en');
      expect(c.tag, 'Period cramps');
      expect(c.domainId, HealthDomain.pain.name);
      expect(
        c.topics.map(ComplaintCounts.keyOf),
        contains(ComplaintCounts.periodCrampsKey),
      );
    });

    test('Dutch: menstruatiekrampen', () async {
      final c = await log('ongesteld vandaag, buikkrampen', 'nl');
      expect(c.tag, 'Menstruatiekrampen');
    });

    test('a plain period note is a period day, not a complaint', () async {
      final c = await log('period started today', 'en');
      expect(c.tag, 'Period');
      expect(c.domainId, HealthDomain.general.name);
    });
  });
}
