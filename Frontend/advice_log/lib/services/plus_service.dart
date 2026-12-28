import 'dart:async';
import 'dart:convert';

import 'package:advice_log/services/database.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:in_app_purchase/in_app_purchase.dart';

/// The products, as set up in App Store Connect: a yearly subscription
/// (no introductory offer), a one-off lifetime purchase, and a free
/// "30-day Trial" item that unlocks everything for 30 days from when it was
/// taken and never turns into a plan by itself.
enum PlusPlan {
  yearly('healthlog.plus.yearly', Duration(days: 366)),

  /// No longer sold; kept so an earlier monthly subscription still counts.
  monthly('healthlog.plus.monthly', Duration(days: 31)),
  lifetime('healthlog.plus.lifetime', null),
  trial('healthlog.trial.30days', Duration(days: PlusService.trialDays));

  const PlusPlan(this.productId, this.period);

  final String productId;

  /// How long one payment lasts; null: for good.
  final Duration? period;

  /// The plans offered on the plans page, in that order.
  static const List<PlusPlan> sold = [yearly, lifetime];

  static PlusPlan? ofProduct(String id) =>
      values.where((p) => p.productId == id).firstOrNull;
}

/// A product as the store shows it, in the local currency ("£19.99").
class PlusOffer {
  const PlusOffer(this.plan, this.price, {this.details});

  final PlusPlan plan;
  final String price;

  /// The store's own object, needed to buy it.
  final ProductDetails? details;
}

/// What happened to a purchase the user started.
enum PlusOutcome { purchased, restored, cancelled, pending, failed }

/// The parts of the store the app uses, so Plus can be tested without one.
abstract class StoreGateway {
  Future<bool> isAvailable();
  Future<List<PlusOffer>> offers();
  Future<void> buy(PlusOffer offer);
  Future<void> restore();

  /// Purchases, restores and renewals as the store reports them, also the
  /// renewals of earlier purchases when the app starts.
  Stream<List<StoreEvent>> get events;
}

class StoreEvent {
  const StoreEvent(
    this.productId,
    this.status,
    this.at, {
    this.expires,
    this.revoked,
    this.original,
    this.complete,
  });

  final String productId;
  final PurchaseStatus status;
  final DateTime at;

  /// When the store says this period ends: the end of the free trial for a
  /// trial, of the paid month or year otherwise. Null when the store did
  /// not say (one-off purchases, older StoreKit).
  final DateTime? expires;

  /// When Apple refunded or revoked it, if it did.
  final DateTime? revoked;

  /// When it was first bought (a restore reports it again with a new
  /// date). The trial counts from here, so restoring never restarts it.
  final DateTime? original;

  /// Tells the store the purchase was handled.
  final Future<void> Function()? complete;
}

class AppStoreGateway implements StoreGateway {
  InAppPurchase get _iap => InAppPurchase.instance;

  /// The App Store and Google Play; elsewhere (desktop tests) there is no
  /// store.
  static bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  @override
  Future<bool> isAvailable() async {
    if (!_supported) return false;
    try {
      return await _iap.isAvailable();
    } catch (_) {
      return false;
    }
  }

  @override
  Future<List<PlusOffer>> offers() async {
    final response = await _iap.queryProductDetails({
      for (final p in PlusPlan.values) p.productId,
    });
    return [
      for (final d in response.productDetails)
        if (PlusPlan.ofProduct(d.id) case final plan?)
          PlusOffer(plan, d.price, details: d),
    ]..sort((a, b) => a.plan.index.compareTo(b.plan.index));
  }

  @override
  Future<void> buy(PlusOffer offer) => _iap.buyNonConsumable(
    // The trial is a free non-consumable; the plans are bought the same way
    // (in_app_purchase buys subscriptions with buyNonConsumable too).
    purchaseParam: PurchaseParam(productDetails: offer.details!),
  );

  @override
  Future<void> restore() => _iap.restorePurchases();

  @override
  Stream<List<StoreEvent>> get events => !_supported
      ? const Stream.empty()
      : _iap.purchaseStream.map(
          (list) => [
            for (final p in list)
              StoreEvent(
                p.productID,
                p.status,
                DateTime.fromMillisecondsSinceEpoch(
                  int.tryParse(p.transactionDate ?? '') ??
                      clock.now().millisecondsSinceEpoch,
                ),
                expires: transactionDate(
                  p.verificationData.localVerificationData,
                  'expiresDate',
                ),
                revoked: transactionDate(
                  p.verificationData.localVerificationData,
                  'revocationDate',
                ),
                original: transactionDate(
                  p.verificationData.localVerificationData,
                  'originalPurchaseDate',
                ),
                complete: p.pendingCompletePurchase
                    ? () => _iap.completePurchase(p)
                    : null,
              ),
          ],
        );

  /// A date from the signed transaction StoreKit 2 verified on the phone
  /// (its JSON, in milliseconds); null when absent or not that format.
  @visibleForTesting
  static DateTime? transactionDate(String json, String field) {
    try {
      final map = jsonDecode(json);
      if (map is! Map) return null;
      final ms = map[field];
      return ms is num ? DateTime.fromMillisecondsSinceEpoch(ms.toInt()) : null;
    } catch (_) {
      return null;
    }
  }
}

/// Whether the user has access (a plan or the trial), and buying or
/// restoring it.
///
/// There is no server and no account: StoreKit verifies every transaction
/// on the phone. The trial runs [trialDays] days from when the free trial
/// item was first taken. A plan keeps when its current period ends, and
/// each renewal the store reports extends it. A cancelled subscription
/// simply isn't renewed; a refund ends it. When a period has ended without a
/// renewal arriving, the app asks the store once a day, silently, before
/// access ends.
///
/// Without access the user can still read, search and export everything,
/// and export a GP report of what they already wrote; safety messages are
/// never behind it.
class PlusService extends ChangeNotifier {
  PlusService(this._store, {this.forced, Future<bool> Function()? testBuild})
    : _testBuildCheck = testBuild ?? isTestBuild;

  final StoreGateway _store;

  /// Forced on or off for tests and screenshots
  /// (`--dart-define=PLUS=on|off`).
  final bool? forced;

  final Future<bool> Function() _testBuildCheck;

  /// A TestFlight (or Xcode) build: testers can switch Plus on without
  /// buying it. Always false in the App Store version, where Apple signs
  /// the app for production.
  bool get testBuild => _testBuild;
  bool _testBuild = false;

  static const MethodChannel _testBuildChannel = MethodChannel(
    'healthlog/test_build',
  );

  /// A copy built for testers outside a store (an Android APK installed by
  /// hand): `flutter build apk --dart-define=TEST_BUILD=true`.
  static const bool _builtForTesters = bool.fromEnvironment('TEST_BUILD');

  /// Asks iOS whether this copy came from TestFlight or Xcode rather than
  /// the App Store; false when it can't tell. A copy built for testers
  /// ([_builtForTesters]) is always a test build.
  static Future<bool> isTestBuild() async {
    if (_builtForTesters) return true;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return false;
    try {
      return await _testBuildChannel.invokeMethod<bool>('isTestBuild') ?? false;
    } catch (_) {
      return false;
    }
  }

  static const String _untilKey = 'plusUntil';
  static const String _planKey = 'plusPlan';
  static const String _everKey = 'plusEver';
  static const String _checkedKey = 'plusChecked';
  static const String _testerKey = 'plusTester';
  static const String _trialKey = 'trialStarted';

  /// A few days' grace for a renewal that the store reports late.
  static const Duration _grace = Duration(days: 3);

  /// The free trial, from when the trial item was taken.
  static const int trialDays = 30;

  /// A first subscription the store gave no end date for counts this long,
  /// until a renewal or a check with the store says more. Never a year on
  /// trust.
  static const int _unverifiedDays = 14;

  StreamSubscription<List<StoreEvent>>? _sub;

  /// Calls waiting for the store to say how it went, with the plan being
  /// bought (null: a restore).
  final List<(PlusPlan?, Completer<PlusOutcome>)> _waiting = [];

  /// How long after a period ended the app still asks the store for a
  /// renewal it missed.
  static const Duration _lookBack = Duration(days: 45);

  /// Listens for purchases and renewals; call once at start-up.
  void start() {
    _sub ??= _store.events.listen(_handle, onError: (_) {});
    unawaited(checkRenewal());
    unawaited(_checkTestBuild());
  }

  Future<void> _checkTestBuild() async {
    final test = await _testBuildCheck();
    if (test == _testBuild) return;
    _testBuild = test;
    notifyListeners();
  }

  /// Plus switched on by a tester in a TestFlight build; ignored anywhere
  /// else, even if the setting is still there.
  bool get testerPlus =>
      _testBuild && (Database.getSetting<bool>(_testerKey) ?? false);

  Future<void> setTesterPlus(bool on) async {
    if (!_testBuild) return;
    await Database.setSetting(_testerKey, on);
    notifyListeners();
  }

  /// When the paid or trial period has ended and no renewal came in, asks
  /// the store what this Apple ID has now (no sign-in, no dialog); at most
  /// once a day. A renewal it reports extends Plus as usual.
  Future<bool> checkRenewal() async {
    if (forced != null || plan == null || plan == PlusPlan.lifetime) {
      return false;
    }
    final until = activeUntil;
    if (until == null) return false;
    final now = clock.now();
    final ended = until.subtract(_grace);
    if (now.isBefore(ended) || now.isAfter(until.add(_lookBack))) return false;
    final today = DateTime(now.year, now.month, now.day).toIso8601String();
    if (Database.getSetting<String>(_checkedKey) == today) return false;
    await Database.setSetting(_checkedKey, today);
    try {
      if (!await _store.isAvailable()) return false;
      await _store.restore();
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  /// A plan or the trial is active: everything can be used.
  bool get hasAccess => hasPlan || inTrial;

  /// A paid plan (yearly or lifetime) is active.
  bool get hasPlan {
    if (forced case final f?) return f;
    if (testerPlus) return true;
    if (plan == PlusPlan.lifetime) return true;
    final until = activeUntil;
    return until != null && clock.now().isBefore(until);
  }

  /// The trial is running (and no plan is forced off).
  bool get inTrial {
    if (forced != null) return false;
    final end = trialEnds;
    return end != null && clock.now().isBefore(end);
  }

  /// When the trial item was first taken, or null.
  DateTime? get trialStarted =>
      DateTime.tryParse(Database.getSetting<String>(_trialKey) ?? '');

  DateTime? get trialEnds => trialStarted?.add(const Duration(days: trialDays));

  /// The trial was taken and has ended.
  bool get trialOver {
    final end = trialEnds;
    return end != null && !clock.now().isBefore(end);
  }

  /// Whole days of the trial so far, counting the day it was taken as day
  /// 1; null without a trial.
  int? get trialDay {
    final start = trialStarted;
    if (start == null) return null;
    final now = clock.now();
    final a = DateTime(start.year, start.month, start.day);
    final b = DateTime(now.year, now.month, now.day);
    return b.difference(a).inDays + 1;
  }

  /// The paid plan, or null (the trial is not a plan).
  PlusPlan? get plan {
    final id = Database.getSetting<String>(_planKey);
    final p = id == null ? null : PlusPlan.ofProduct(id);
    return p == PlusPlan.trial ? null : p;
  }

  DateTime? get activeUntil =>
      DateTime.tryParse(Database.getSetting<String>(_untilKey) ?? '');

  /// Access was there before and has ended (for the "what could be better?"
  /// question).
  bool get lapsed =>
      forced == null &&
      ((Database.getSetting<bool>(_everKey) ?? false) ||
          trialStarted != null) &&
      !hasAccess;

  Future<bool> available() => _store.isAvailable();

  Future<List<PlusOffer>> offers() async {
    try {
      if (!await _store.isAvailable()) return const [];
      return await _store.offers();
    } catch (_) {
      return const [];
    }
  }

  /// Starts a purchase; completes when the store says how it went.
  Future<PlusOutcome> buy(PlusOffer offer) => _ask(
    offer.plan,
    () => _store.buy(offer),
    wait: const Duration(minutes: 5),
    onTimeout: () => PlusOutcome.pending,
  );

  /// "Restore purchases": the store reports what this Apple ID owns.
  Future<PlusOutcome> restore() => _ask(
    null,
    _store.restore,
    // Nothing to restore means no event at all.
    // Asking takes no dialog, so the call itself counts too.
    wait: const Duration(seconds: 20),
    waitForCall: false,
    onTimeout: () => hasAccess ? PlusOutcome.restored : PlusOutcome.cancelled,
  );

  /// The store may report the outcome before its own call returns, so each
  /// call holds on to its own completer.
  Future<PlusOutcome> _ask(
    PlusPlan? plan,
    Future<void> Function() call, {
    required Duration wait,
    required PlusOutcome Function() onTimeout,
    bool waitForCall = true,
  }) async {
    final done = Completer<PlusOutcome>();
    final waiting = (plan, done);
    _waiting.add(waiting);
    try {
      final called = call();
      // While the App Store's own sheet is up, a purchase takes as long as
      // the user does.
      if (waitForCall) await Future.any([called, done.future]);
      return await Future.any([
        done.future,
        called.then((_) => done.future),
      ]).timeout(wait, onTimeout: onTimeout);
    } catch (_) {
      return done.isCompleted ? await done.future : PlusOutcome.failed;
    } finally {
      _waiting.remove(waiting);
    }
  }

  Future<void> _handle(List<StoreEvent> events) async {
    for (final e in events) {
      // Each on its own: one that fails doesn't take the next with it.
      try {
        await _handleOne(e);
      } catch (error) {
        // Not handled, so not finished either: the store reports it again.
        debugPrint('Store event: $error');
        _finish(PlusPlan.ofProduct(e.productId), PlusOutcome.failed);
        continue;
      }
      unawaited(_complete(e));
    }
  }

  /// Tells the store the event was handled. When that fails, the store
  /// reports it again; the user has what they bought.
  Future<void> _complete(StoreEvent e) async {
    try {
      await e.complete?.call();
    } catch (error) {
      debugPrint('Store event not finished: $error');
    }
  }

  Future<void> _handleOne(StoreEvent e) async {
    final plan = PlusPlan.ofProduct(e.productId);
    switch (e.status) {
      case PurchaseStatus.purchased || PurchaseStatus.restored:
        if (plan == PlusPlan.trial) {
          await _startTrial(e.original ?? e.at);
        } else if (plan != null && e.revoked != null) {
          await _revoke(plan, e.revoked!);
        } else if (plan != null) {
          await _grant(plan, e.at, expires: e.expires);
        }
        _finish(
          plan,
          e.status == PurchaseStatus.purchased
              ? PlusOutcome.purchased
              : PlusOutcome.restored,
        );
      case PurchaseStatus.pending:
        // Ask to Buy: someone else approves it, maybe days later. That
        // arrives as a purchase of its own.
        _finish(plan, PlusOutcome.pending);
      case PurchaseStatus.canceled:
        _finish(plan, PlusOutcome.cancelled);
      case PurchaseStatus.error:
        _finish(plan, PlusOutcome.failed);
    }
  }

  /// The trial counts from the first time it was taken: an earlier date
  /// wins, so a restore or a reinstall never starts it again.
  Future<void> _startTrial(DateTime at) async {
    final started = trialStarted;
    if (started != null && !at.isBefore(started)) return;
    await Database.setSetting(_trialKey, at.toIso8601String());
    notifyListeners();
  }

  /// The trial item as the store offers it (free), or null.
  Future<PlusOffer?> trialOffer() async =>
      (await offers()).where((o) => o.plan == PlusPlan.trial).firstOrNull;

  /// Answers the calls this event is about: buying [plan], or a restore. A
  /// late event for one plan says nothing about buying another. Without a
  /// plan (some stores leave it out when cancelled) it is about any.
  void _finish(PlusPlan? plan, PlusOutcome outcome) {
    for (final (asked, done) in [..._waiting]) {
      if (plan != null && asked != null && asked != plan) continue;
      if (!done.isCompleted) done.complete(outcome);
    }
  }

  /// Plus for [plan] bought or renewed at [at], until [expires] (the
  /// store's end of this period) and a few days' grace. A later end is
  /// kept: a restore of an old transaction never shortens it.
  ///
  /// Without an end from the store, a first subscription counts for a
  /// couple of weeks only; the renewal or the store check after it extends
  /// it. Never a whole year on trust.
  Future<void> _grant(PlusPlan plan, DateTime at, {DateTime? expires}) async {
    final current = this.plan;
    if (current == PlusPlan.lifetime && plan != PlusPlan.lifetime) return;
    final hadPlus = Database.getSetting<bool>(_everKey) ?? false;
    await Database.setSetting(_everKey, true);
    if (plan.period == null) {
      await Database.setSetting(_planKey, plan.productId);
      notifyListeners();
      return;
    }
    final storeEnd =
        expires ??
        at.add(hadPlus ? plan.period! : const Duration(days: _unverifiedDays));
    final end = storeEnd.add(_grace);
    final until = activeUntil;
    if (until != null && until.isAfter(end) && current != null) return;
    await Database.setSetting(_planKey, plan.productId);
    await Database.setSetting(_untilKey, end.toIso8601String());
    notifyListeners();
  }

  /// A refund: Plus from that purchase ends when Apple revoked it.
  Future<void> _revoke(PlusPlan plan, DateTime at) async {
    if (plan != this.plan) return;
    if (plan.period == null) {
      await Database.setSetting(_planKey, null);
    } else {
      final until = activeUntil;
      if (until != null && !until.isAfter(at)) return;
      await Database.setSetting(_untilKey, at.toIso8601String());
    }
    notifyListeners();
  }

  /// For tests: as if the store reported these events.
  @visibleForTesting
  Future<void> handleForTest(List<StoreEvent> events) => _handle(events);
}
