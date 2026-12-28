import 'dart:io';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/repositories/chat_repository.dart';
import 'package:advice_log/repositories/settings_repository.dart';
import 'package:advice_log/services/assistant_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/guided_assistant.dart';
import 'package:advice_log/services/reminder_service.dart';
import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

class FakeGateway implements NotificationGateway {
  final weekly = <int, String>{};

  @override
  Future<void> scheduleWeekly(
    int id, {
    required int weekday,
    required int hour,
    required int minute,
    required String title,
    required String body,
    String? payload,
  }) async {
    weekly[id] = '$weekday $hour:$minute $title';
    weeklyPayload = payload;
  }

  String? weeklyPayload;

  bool allowed = true;
  final daily = <int, (int, int, String)>{};
  final once = <int, (DateTime, String, String?)>{};
  final cancelled = <int>[];

  @override
  Future<void> init(void Function(String? payload) onTap) async {}

  @override
  Future<String?> launchPayload() async => null;

  @override
  Future<bool> requestPermission() async => allowed;

  @override
  Future<void> scheduleDaily(
    int id, {
    required int hour,
    required int minute,
    required String title,
    required String body,
    String? payload,
  }) async => daily[id] = (hour, minute, body);

  @override
  Future<void> scheduleOnce(
    int id,
    DateTime at, {
    required String title,
    required String body,
    String? payload,
  }) async => once[id] = (at, body, payload);

  @override
  Future<void> cancel(int id) async {
    cancelled.add(id);
    daily.remove(id);
    once.remove(id);
  }
}

void main() {
  late Directory dir;
  late FakeGateway gateway;
  late ReminderService reminders;
  final now = DateTime(2026, 11, 24, 18, 30);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_reminders');
    await Database.initForTesting(dir.path);
    gateway = FakeGateway();
    reminders = ReminderService(
      gateway,
      translate: (k, {args}) => k,
      clock: () => now,
    );
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Chat chat(String id, String domain, DateTime created) => Chat(
    id: id,
    title: 'Entry $id',
    createdAt: created,
    domainId: domain,
    tag: 'Tag',
  );

  test('daily reminder needs permission and keeps its time', () async {
    gateway.allowed = false;
    expect(await reminders.setDaily(true), isFalse);
    expect(reminders.dailyEnabled, isFalse);

    gateway.allowed = true;
    expect(
      await reminders.setDaily(
        true,
        time: const TimeOfDay(hour: 21, minute: 15),
      ),
      isTrue,
    );
    expect(reminders.dailyEnabled, isTrue);
    expect(reminders.dailyTime, const TimeOfDay(hour: 21, minute: 15));
    // Generic text only: nothing about health on the lock screen.
    expect(gateway.daily.values.single, (21, 15, 'reminders.daily_body'));

    await reminders.setDaily(false);
    expect(gateway.daily, isEmpty);
  });

  test('the weekly reminder says which page it opens; one from an earlier '
      'version is planned again', () async {
    await reminders.renewWeekly();
    expect(gateway.weekly, isEmpty, reason: 'off by default');

    await reminders.setWeekly(true);
    expect(gateway.weeklyPayload, ReminderService.weekPayload);

    gateway.weekly.clear();
    gateway.weeklyPayload = null;
    // Planning it again asks for nothing.
    gateway.allowed = false;
    await reminders.renewWeekly();
    expect(gateway.weekly, hasLength(1));
    expect(gateway.weeklyPayload, ReminderService.weekPayload);
  });

  test('follow-ups: only when on, only for symptoms, next morning', () async {
    final headache = chat('h', 'headache', now);
    await reminders.scheduleFollowUp(headache);
    expect(gateway.once, isEmpty, reason: 'off by default');

    await reminders.setFollowUps(true);
    await reminders.scheduleFollowUp(chat('f', 'fitness', now));
    expect(gateway.once, isEmpty, reason: 'a workout needs no follow-up');

    await reminders.scheduleFollowUp(headache);
    final (at, body, payload) = gateway.once.values.single;
    expect(at, DateTime(2026, 11, 25, 9));
    expect(body, 'reminders.follow_up_body');
    expect(payload, 'chat:h');

    await reminders.markFollowedUp('h');
    expect(gateway.once, isEmpty);
  });

  test('a follow-up id is the same on every run of the app', () {
    // Fixed values: String.hashCode may differ between runs, these may not.
    expect(
      ReminderService.followUpId('3f1c2a9e-8b7d-4c6e-9a5b-1d2e3f4a5b6c'),
      ReminderService.followUpId('3f1c2a9e-8b7d-4c6e-9a5b-1d2e3f4a5b6c'),
    );
    // FNV-1a of "h" is 0xed0c3757.
    expect(ReminderService.followUpId('h'), 1791);
    final ids = {
      for (var i = 0; i < 200; i++)
        ReminderService.followUpId(
          '3f1c2a9e-8b7d-4c6e-9a5b-${i.toString().padLeft(12, '0')}',
        ),
    };
    expect(ids.length, 200);
    expect(ids.every((id) => id >= 1000 && id < 1001000), isTrue);
  });

  test('deleting an entry cancels its follow-up', () async {
    await reminders.setFollowUps(true);
    final entry = await Database.createChat(title: 'Headache');
    await Database.updateChat(
      entry.copyWith(domainId: 'headache', tag: 'Headache'),
    );
    await reminders.scheduleFollowUp(Database.getChatById(entry.id)!);
    expect(gateway.once.keys, [ReminderService.followUpId(entry.id)]);

    final repo = ChatRepository(
      AssistantService(
        engine: () => null,
        guided: GuidedAssistant(translate: (k, {args}) => k),
      ),
      SettingsRepository(),
      onEntryDeleted: reminders.cancelFollowUp,
    );
    await repo.deleteChat(entry.id);
    expect(gateway.once, isEmpty);
    expect(Database.getChatById(entry.id), isNull);
  });

  test('pending follow-ups are yesterday\'s symptom entries', () async {
    final yesterday = DateTime(2026, 11, 23, 8);
    final chats = [
      chat('a', 'headache', yesterday),
      chat('b', 'fitness', yesterday),
      chat('c', 'pain', DateTime(2026, 11, 22, 8)),
      chat('d', 'sleep', yesterday).copyWith(updatedAt: now), // updated today
      chat('e', 'digestive', yesterday),
    ];
    expect(reminders.pendingFollowUps(chats).map((c) => c.id), ['a', 'e']);

    await reminders.markFollowedUp('a');
    expect(reminders.pendingFollowUps(chats).map((c) => c.id), ['e']);
  });
}
