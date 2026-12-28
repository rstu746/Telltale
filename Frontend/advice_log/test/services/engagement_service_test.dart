import 'dart:async';
import 'dart:io';

import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/engagement_service.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

class _NoStore implements StoreGateway {
  @override
  Future<bool> isAvailable() async => false;
  @override
  Future<List<PlusOffer>> offers() async => const [];
  @override
  Future<void> buy(PlusOffer offer) async {}
  @override
  Future<void> restore() async {}
  @override
  Stream<List<StoreEvent>> get events => const Stream.empty();
}

void main() {
  late Directory dir;
  late PlusService plus;
  var entries = 0;
  late EngagementService service;
  final start = DateTime(2026, 12, 1, 9);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_engage');
    await Database.initForTesting(dir.path);
    plus = PlusService(_NoStore());
    entries = 0;
    service = EngagementService(plus, entryCount: () => entries);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  Future<EngagementPrompt?> openOn(DateTime day) =>
      withClock(Clock.fixed(day), service.onOpen);

  test('a new install is asked nothing', () async {
    expect(await openOn(start), isNull);
    expect(await openOn(start.add(const Duration(days: 2))), isNull);
  });

  test('after an update, what is new once', () async {
    await Database.setSetting('engageWhatsNewSeen', '0.2');
    expect(await openOn(start), EngagementPrompt.whatsNew);
    await service.sawWhatsNew();
    expect(await openOn(start), isNull);
  });

  test('after three weeks and five entries, how is it working', () async {
    await openOn(start);
    entries = 6;
    expect(await openOn(start.add(const Duration(days: 20))), isNull);
    final due = start.add(const Duration(days: 22));
    expect(await openOn(due), EngagementPrompt.checkIn);
    // "Not now": asked once more, two months later, then never again.
    await withClock(Clock.fixed(due), () => service.checkInDone(later: true));
    expect(await openOn(due.add(const Duration(days: 30))), isNull);
    final again = due.add(const Duration(days: 61));
    expect(await openOn(again), EngagementPrompt.checkIn);
    await withClock(Clock.fixed(again), () => service.checkInDone(later: true));
    expect(await openOn(again.add(const Duration(days: 400))), isNull);
  });

  test('when Plus ends, what could be better, once per ending', () async {
    await openOn(start);
    await withClock(Clock.fixed(start), () async {
      await plus.handleForTest([
        StoreEvent(PlusPlan.monthly.productId, PurchaseStatus.purchased, start),
      ]);
    });
    expect(await openOn(start.add(const Duration(days: 10))), isNull);
    final ended = start.add(const Duration(days: 40));
    expect(await openOn(ended), EngagementPrompt.lapse);
    await withClock(
      Clock.fixed(ended),
      () => service.lapseAnswered(LapseReason.price),
    );
    expect(await openOn(ended), isNull);
    expect(Database.getSetting<List>('engageLapseReasons'), hasLength(1));
  });
}
