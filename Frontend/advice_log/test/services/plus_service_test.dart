import 'dart:async';
import 'dart:io';

import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/access.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

class _FakeStore implements StoreGateway {
  final _events = StreamController<List<StoreEvent>>.broadcast();
  final bought = <PlusPlan>[];
  int restores = 0;

  /// What the store reports on a restore (its current entitlements).
  List<StoreEvent> entitlements = const [];

  /// The end the store gives a new purchase (null: not given).
  DateTime? Function(PlusPlan)? expiresOf;

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<List<PlusOffer>> offers() async => const [
    PlusOffer(PlusPlan.yearly, '£9.99'),
    PlusOffer(PlusPlan.lifetime, '£39.99'),
    PlusOffer(PlusPlan.trial, '£0.00'),
  ];

  @override
  Future<void> buy(PlusOffer offer) async {
    bought.add(offer.plan);
    _events.add([
      StoreEvent(
        offer.plan.productId,
        PurchaseStatus.purchased,
        clock.now(),
        expires: expiresOf?.call(offer.plan),
        original: clock.now(),
      ),
    ]);
  }

  @override
  Future<void> restore() async {
    restores++;
    if (entitlements.isNotEmpty) _events.add(entitlements);
  }

  @override
  Stream<List<StoreEvent>> get events => _events.stream;
}

/// A store whose calls don't return by themselves.
class _SilentStore extends _FakeStore {
  final asked = Completer<void>();

  @override
  Future<void> buy(PlusOffer offer) => asked.future;

  @override
  Future<void> restore() => asked.future;
}

/// A store that reports [status] while its call is still running
/// ([during]) or only later; nothing for plans in [silent].
class _TimedStore extends _FakeStore {
  _TimedStore(this.status, {required this.during, this.silent = const {}});

  final PurchaseStatus status;
  final bool during;
  final Set<PlusPlan> silent;

  void report(PlusPlan plan, [PurchaseStatus? s]) => _events.add([
    StoreEvent(plan.productId, s ?? status, clock.now(), original: clock.now()),
  ]);

  Future<void> _run(PlusPlan plan) async {
    if (silent.contains(plan)) return;
    if (during) {
      report(plan);
      await Future<void>.delayed(const Duration(milliseconds: 5));
    } else {
      Timer(const Duration(milliseconds: 5), () => report(plan));
    }
  }

  @override
  Future<void> buy(PlusOffer offer) => _run(offer.plan);

  @override
  Future<void> restore() => _run(PlusPlan.lifetime);
}

/// Waits for what the service writes to disk, however busy the machine is.
Future<void> _until(bool Function() ready) async {
  for (var i = 0; i < 200 && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Directory dir;
  late _FakeStore store;
  late PlusService plus;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_plus');
    await Database.initForTesting(dir.path);
    store = _FakeStore();
    plus = PlusService(store)..start();
  });
  tearDown(() async {
    plus.dispose();
    await Hive.close();
    await dir.delete(recursive: true);
  });

  final start = DateTime(2026, 12, 1, 10);

  group('the store answers', () {
    const yearly = PlusOffer(PlusPlan.yearly, '£9.99');
    const lifetime = PlusOffer(PlusPlan.lifetime, '£39.99');

    PlusService serviceOf(StoreGateway store) {
      final service = PlusService(store)..start();
      addTearDown(service.dispose);
      return service;
    }

    for (final during in [true, false]) {
      final when = during ? 'before its call returns' : 'after its call';
      for (final (status, outcome) in [
        (PurchaseStatus.purchased, PlusOutcome.purchased),
        (PurchaseStatus.canceled, PlusOutcome.cancelled),
        (PurchaseStatus.error, PlusOutcome.failed),
      ]) {
        test('${status.name} $when', () async {
          final p = serviceOf(_TimedStore(status, during: during));
          expect(await p.buy(yearly), outcome);
          expect(p.hasPlan, status == PurchaseStatus.purchased);
        });
      }
      test('restored $when', () async {
        final p = serviceOf(
          _TimedStore(PurchaseStatus.restored, during: during),
        );
        expect(await p.restore(), PlusOutcome.restored);
        expect(p.hasPlan, isTrue);
      });
    }

    test('a late event for one plan does not answer another', () async {
      final timed = _TimedStore(
        PurchaseStatus.purchased,
        during: false,
        silent: {PlusPlan.yearly, PlusPlan.lifetime},
      );
      final p = serviceOf(timed);
      PlusOutcome? first, second;
      unawaited(p.buy(yearly).then((o) => first = o));
      unawaited(p.buy(lifetime).then((o) => second = o));
      await pumpEventQueue();
      timed.report(PlusPlan.yearly, PurchaseStatus.canceled);
      await pumpEventQueue();
      expect((first, second), (PlusOutcome.cancelled, null));
      timed.report(PlusPlan.lifetime);
      await _until(() => second != null);
      expect(second, PlusOutcome.purchased);
      // Once more, with nobody waiting.
      timed.report(PlusPlan.lifetime);
      await pumpEventQueue();
      expect(p.plan, PlusPlan.lifetime);
    });

    test('Ask to Buy ends the wait, and counts once it is approved', () async {
      final timed = _TimedStore(PurchaseStatus.pending, during: false);
      final p = serviceOf(timed);
      expect(
        await p.buy(yearly).timeout(const Duration(seconds: 2)),
        PlusOutcome.pending,
      );
      expect(p.hasPlan, isFalse);
      timed.report(PlusPlan.yearly, PurchaseStatus.purchased);
      await _until(() => p.hasPlan);
      expect(p.hasPlan, isTrue);
    });

    testWidgets('a restore the store never answers ends after a while', (
      tester,
    ) async {
      final p = serviceOf(_SilentStore());
      PlusOutcome? outcome;
      unawaited(p.restore().then((o) => outcome = o));
      await tester.pump(const Duration(seconds: 19));
      expect(outcome, isNull);
      await tester.pump(const Duration(seconds: 2));
      expect(outcome, PlusOutcome.cancelled);
    });

    testWidgets('a purchase may take as long as the App Store sheet is up', (
      tester,
    ) async {
      final silent = _SilentStore();
      final p = serviceOf(silent);
      PlusOutcome? outcome;
      unawaited(p.buy(yearly).then((o) => outcome = o));
      await tester.pump(const Duration(minutes: 10));
      expect(outcome, isNull);
      silent.asked.completeError(Exception('closed'));
      await tester.pump();
      expect(outcome, PlusOutcome.failed);
    });

    test('an event that can\'t be finished does not lose the next', () async {
      final timed = _TimedStore(
        PurchaseStatus.purchased,
        during: false,
        silent: {PlusPlan.lifetime},
      );
      final p = serviceOf(timed);
      final bought = p.buy(lifetime);
      await pumpEventQueue();
      timed._events.add([
        StoreEvent(
          PlusPlan.trial.productId,
          PurchaseStatus.restored,
          clock.now(),
          complete: () async => throw Exception('not finished'),
        ),
        StoreEvent(
          PlusPlan.lifetime.productId,
          PurchaseStatus.purchased,
          clock.now(),
        ),
      ]);
      expect(
        await bought.timeout(const Duration(seconds: 2)),
        PlusOutcome.purchased,
      );
      expect(p.plan, PlusPlan.lifetime);
    });
  });

  group('testers', () {
    test('a TestFlight build can unlock and lock again', () async {
      final test = PlusService(store, testBuild: () async => true)..start();
      addTearDown(test.dispose);
      await pumpEventQueue();
      expect(test.testBuild, isTrue);
      expect(test.hasAccess, isFalse);
      await test.setTesterPlus(true);
      expect(test.hasAccess, isTrue);
      await test.setTesterPlus(false);
      expect(test.hasAccess, isFalse);
      expect(test.lapsed, isFalse);
    });

    test('the App Store version ignores it, even if it was set', () async {
      final tester = PlusService(store, testBuild: () async => true)..start();
      await pumpEventQueue();
      await tester.setTesterPlus(true);
      tester.dispose();

      final appStore = PlusService(store, testBuild: () async => false)
        ..start();
      addTearDown(appStore.dispose);
      await pumpEventQueue();
      expect(appStore.testBuild, isFalse);
      expect(appStore.hasAccess, isFalse);
      await appStore.setTesterPlus(true);
      expect(appStore.hasAccess, isFalse);
    });

    test('off the phone (no iOS) it is never a test build', () async {
      expect(await PlusService.isTestBuild(), isFalse);
    });
  });

  group('the 30-day trial', () {
    Future<void> takeTrial() async {
      final trial = await plus.trialOffer();
      expect(trial, isNotNull);
      expect(trial!.price, '£0.00');
      expect(await plus.buy(trial), PlusOutcome.purchased);
    }

    test('no trial and no plan: no access', () {
      expect(plus.hasAccess, isFalse);
      expect(plus.inTrial, isFalse);
      expect(plus.trialStarted, isNull);
      expect(plus.trialDay, isNull);
      expect(plus.trialOver, isFalse);
      expect(plus.lapsed, isFalse);
    });

    test('day 1, 25 and 30 have access; day 31 does not', () async {
      await withClock(Clock.fixed(start), takeTrial);
      for (final (day, access) in [
        (1, true),
        (25, true),
        (30, true),
        (31, false),
      ]) {
        withClock(Clock.fixed(start.add(Duration(days: day - 1))), () {
          expect(plus.trialDay, day, reason: 'day $day');
          expect(plus.hasAccess, access, reason: 'day $day');
          expect(plus.inTrial, access, reason: 'day $day');
          expect(plus.trialOver, !access, reason: 'day $day');
          expect(plus.hasPlan, isFalse, reason: 'day $day');
          expect(plus.plan, isNull, reason: 'day $day');
          expect(plus.lapsed, !access, reason: 'day $day');
        });
      }
    });

    test('it never renews into a plan, and a restore does not restart '
        'it', () async {
      await withClock(Clock.fixed(start), takeTrial);
      final later = start.add(const Duration(days: 40));
      await withClock(Clock.fixed(later), () async {
        // A restore reports it again, with its first date.
        await plus.handleForTest([
          StoreEvent(
            PlusPlan.trial.productId,
            PurchaseStatus.restored,
            later,
            original: start,
          ),
        ]);
        expect(plus.trialStarted, start);
        expect(plus.hasAccess, isFalse);
        // Even without the first date, a later one never moves it.
        await plus.handleForTest([
          StoreEvent(PlusPlan.trial.productId, PurchaseStatus.restored, later),
        ]);
        expect(plus.trialStarted, start);
        expect(plus.hasAccess, isFalse);
        expect(plus.plan, isNull);
        expect(store.bought, [PlusPlan.trial]);
      });
    });

    test('a restore on a new phone brings the trial back with its own '
        'dates', () async {
      final day3 = start.add(const Duration(days: 2));
      await withClock(Clock.fixed(day3), () async {
        await plus.handleForTest([
          StoreEvent(
            PlusPlan.trial.productId,
            PurchaseStatus.restored,
            day3,
            original: start,
          ),
        ]);
        expect(plus.trialStarted, start);
        expect(plus.trialDay, 3);
        expect(plus.hasAccess, isTrue);
      });
    });

    test('a plan bought in the trial keeps access after it', () async {
      store.expiresOf = (p) => start.add(p.period!);
      await withClock(Clock.fixed(start), () async {
        await takeTrial();
        final yearly = (await plus.offers()).firstWhere(
          (o) => o.plan == PlusPlan.yearly,
        );
        await plus.buy(yearly);
      });
      withClock(Clock.fixed(start.add(const Duration(days: 60))), () {
        expect(plus.trialOver, isTrue);
        expect(plus.hasPlan, isTrue);
        expect(plus.hasAccess, isTrue);
        expect(plus.plan, PlusPlan.yearly);
        expect(plus.lapsed, isFalse);
      });
    });
  });

  test('only yearly and lifetime are sold; monthly still counts', () {
    expect(PlusPlan.sold, [PlusPlan.yearly, PlusPlan.lifetime]);
    expect(PlusPlan.ofProduct('healthlog.plus.monthly'), PlusPlan.monthly);
    expect(PlusPlan.ofProduct('healthlog.trial.30days'), PlusPlan.trial);
  });

  test('a yearly plan gives access for the year, then ends', () async {
    store.expiresOf = (p) => start.add(p.period!);
    await withClock(Clock.fixed(start), () async {
      expect(plus.hasAccess, isFalse);
      final offer = (await plus.offers()).first;
      expect(offer.plan, PlusPlan.yearly);
      expect(offer.price, '£9.99');
      expect(await plus.buy(offer), PlusOutcome.purchased);
      expect(plus.hasAccess, isTrue);
      expect(plus.plan, PlusPlan.yearly);
    });
    withClock(Clock.fixed(start.add(const Duration(days: 300))), () {
      expect(plus.hasAccess, isTrue);
    });
    // Expired (cancelled): over after the year and a few days' grace.
    withClock(Clock.fixed(start.add(const Duration(days: 400))), () {
      expect(plus.hasAccess, isFalse);
      expect(plus.hasPlan, isFalse);
      expect(plus.lapsed, isTrue);
    });
  });

  test(
    'a renewal extends it; an old restored purchase does not shorten it',
    () async {
      await withClock(Clock.fixed(start), () async {
        await plus.handleForTest([
          StoreEvent(
            PlusPlan.monthly.productId,
            PurchaseStatus.purchased,
            start,
          ),
        ]);
        final renewed = start.add(const Duration(days: 30));
        await plus.handleForTest([
          StoreEvent(
            PlusPlan.monthly.productId,
            PurchaseStatus.purchased,
            renewed,
          ),
        ]);
        await plus.handleForTest([
          StoreEvent(
            PlusPlan.monthly.productId,
            PurchaseStatus.restored,
            start,
          ),
        ]);
        expect(plus.activeUntil, renewed.add(const Duration(days: 31 + 3)));
      });
    },
  );

  test('without an end from the store, a first purchase counts two weeks', () {
    return withClock(Clock.fixed(start), () async {
      await plus.handleForTest([
        StoreEvent(PlusPlan.yearly.productId, PurchaseStatus.purchased, start),
      ]);
      expect(plus.activeUntil, start.add(const Duration(days: 14 + 3)));
    });
  });

  test('a missed renewal is fetched silently before access ends', () async {
    final firstEnd = start.add(PlusPlan.yearly.period!);
    await withClock(Clock.fixed(start), () async {
      await plus.handleForTest([
        StoreEvent(
          PlusPlan.yearly.productId,
          PurchaseStatus.purchased,
          start,
          expires: firstEnd,
        ),
      ]);
      // Months to go: nothing to ask.
      expect(await plus.checkRenewal(), isFalse);
    });
    // The second year was paid, but the app was closed.
    final paidUntil = firstEnd.add(PlusPlan.yearly.period!);
    store.entitlements = [
      StoreEvent(
        PlusPlan.yearly.productId,
        PurchaseStatus.restored,
        firstEnd,
        expires: paidUntil,
      ),
    ];
    final later = firstEnd.add(const Duration(days: 1));
    await withClock(Clock.fixed(later), () async {
      expect(await plus.checkRenewal(), isTrue);
      final expected = paidUntil.add(const Duration(days: 3));
      for (var i = 0; i < 200 && plus.activeUntil != expected; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(store.restores, 1);
      expect(plus.activeUntil, expected);
      // Once a day at most.
      expect(await plus.checkRenewal(), isFalse);
    });
  });

  test('a refund ends the plan', () async {
    await withClock(Clock.fixed(start), () async {
      await plus.handleForTest([
        StoreEvent(
          PlusPlan.yearly.productId,
          PurchaseStatus.purchased,
          start,
          expires: start.add(const Duration(days: 366)),
        ),
      ]);
      expect(plus.hasAccess, isTrue);
      await plus.handleForTest([
        StoreEvent(
          PlusPlan.yearly.productId,
          PurchaseStatus.purchased,
          start,
          revoked: start.add(const Duration(hours: 2)),
        ),
      ]);
    });
    withClock(Clock.fixed(start.add(const Duration(days: 1))), () {
      expect(plus.hasAccess, isFalse);
    });
  });

  test('dates come from the verified transaction', () {
    const json =
        '{"productId":"healthlog.plus.yearly",'
        '"expiresDate":1796122800000,"originalPurchaseDate":1764586800000}';
    expect(
      AppStoreGateway.transactionDate(json, 'expiresDate'),
      DateTime.fromMillisecondsSinceEpoch(1796122800000),
    );
    expect(
      AppStoreGateway.transactionDate(json, 'originalPurchaseDate'),
      DateTime.fromMillisecondsSinceEpoch(1764586800000),
    );
    expect(AppStoreGateway.transactionDate(json, 'revocationDate'), isNull);
    expect(AppStoreGateway.transactionDate('not json', 'expiresDate'), isNull);
  });

  test('lifetime is for good', () async {
    await withClock(Clock.fixed(start), () async {
      await plus.handleForTest([
        StoreEvent(
          PlusPlan.lifetime.productId,
          PurchaseStatus.purchased,
          start,
        ),
      ]);
      // A later subscription event does not replace it.
      await plus.handleForTest([
        StoreEvent(PlusPlan.monthly.productId, PurchaseStatus.restored, start),
      ]);
    });
    withClock(Clock.fixed(start.add(const Duration(days: 3000))), () {
      expect(plus.hasAccess, isTrue);
      expect(plus.hasPlan, isTrue);
      expect(plus.plan, PlusPlan.lifetime);
    });
  });

  group('Access', () {
    tearDown(() async {
      if (getIt.isRegistered<PlusService>()) {
        await getIt.unregister<PlusService>();
      }
    });

    test('follows the trial and the plan', () async {
      getIt.registerSingleton<PlusService>(plus);
      expect(Access.has, isFalse);
      await withClock(Clock.fixed(start), () async {
        await plus.buy((await plus.trialOffer())!);
        expect(Access.has, isTrue);
      });
      withClock(Clock.fixed(start.add(const Duration(days: 31))), () {
        expect(Access.has, isFalse);
      });
    });

    test('is open without the store (tests and tools)', () {
      expect(getIt.isRegistered<PlusService>(), isFalse);
      expect(Access.has, isTrue);
    });
  });
}
