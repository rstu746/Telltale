import 'dart:io';

import 'package:advice_log/services/app_lock_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/widgets/app_lock_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

/// Every label in the accessibility tree as screen readers get it now.
List<String> readableLabels(WidgetTester tester) {
  final labels = <String>[];
  void visit(SemanticsNode node) {
    if (node.label.isNotEmpty) labels.add(node.label);
    node.visitChildren((child) {
      visit(child);
      return true;
    });
  }

  final root =
      tester.binding.renderViews.first.owner!.semanticsOwner?.rootSemanticsNode;
  if (root != null) visit(root);
  return labels;
}

class FakeAuthenticator implements Authenticator {
  FakeAuthenticator({this.available = true, this.succeeds = true});

  bool available;
  bool succeeds;
  int calls = 0;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> authenticate(String reason) async {
    calls++;
    return succeeds;
  }
}

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('healthlog_lock');
    await Database.initForTesting(dir.path);
  });
  tearDown(() async {
    await Hive.close();
    await dir.delete(recursive: true);
  });

  group('AppLockService', () {
    test('turning it on needs a screen lock and a successful check', () async {
      final auth = FakeAuthenticator(available: false);
      final lock = AppLockService(auth);
      expect(await lock.enable('r'), AppLockResult.unavailable);
      auth
        ..available = true
        ..succeeds = false;
      expect(await lock.enable('r'), AppLockResult.failed);
      expect(lock.enabled, isFalse);
      auth.succeeds = true;
      expect(await lock.enable('r'), AppLockResult.enabled);
      expect(lock.enabled, isTrue);
    });

    test('locks after a minute away, not after a quick switch', () async {
      var now = DateTime(2026, 11, 24, 9);
      final lock = AppLockService(FakeAuthenticator(), clock: () => now);
      await lock.enable('r');

      lock.onBackground();
      now = now.add(const Duration(seconds: 20));
      lock.onForeground();
      expect(lock.locked.value, isFalse);

      lock.onBackground();
      now = now.add(const Duration(minutes: 2));
      lock.onForeground();
      expect(lock.locked.value, isTrue);

      expect(await lock.unlock('r'), isTrue);
      expect(lock.locked.value, isFalse);
    });

    test('turning it off, or deleting everything, needs the owner', () async {
      final auth = FakeAuthenticator();
      final lock = AppLockService(auth);
      // Lock off: nothing to confirm, no prompt.
      auth.calls = 0;
      expect(await lock.confirmOwner('r'), isTrue);
      expect(auth.calls, 0);

      await lock.enable('r');
      auth.succeeds = false;
      expect(await lock.confirmOwner('r'), isFalse);
      expect(await lock.turnOff('r'), isFalse);
      expect(lock.enabled, isTrue);

      auth.succeeds = true;
      expect(await lock.confirmOwner('r'), isTrue);
      expect(await lock.turnOff('r'), isTrue);
      expect(lock.enabled, isFalse);
    });

    test('locks on start only when turned on', () async {
      final lock = AppLockService(FakeAuthenticator());
      lock.lockOnStart();
      expect(lock.locked.value, isFalse);
      await lock.enable('r');
      lock.lockOnStart();
      expect(lock.locked.value, isTrue);
      await lock.disable();
      expect(lock.locked.value, isFalse);
    });
  });

  testWidgets('the gate covers the journal until unlocked', (tester) async {
    final auth = FakeAuthenticator();
    var now = DateTime(2026, 11, 24, 9);
    final lock = AppLockService(auth, clock: () => now);
    await tester.runAsync(() => lock.enable('r'));
    auth
      ..succeeds = false
      ..calls = 0;

    await tester.pumpWidget(
      MaterialApp(
        home: AppLockGate(
          service: lock,
          child: const Scaffold(body: Text('My journal')),
        ),
      ),
    );
    await tester.pump();
    // Locked on start; the automatic unlock attempt failed.
    expect(find.text('lock.title'), findsOneWidget);
    expect(auth.calls, greaterThanOrEqualTo(1));

    auth.succeeds = true;
    await tester.tap(find.text('lock.unlock'));
    await tester.pump();
    expect(find.text('lock.title'), findsNothing);
    expect(find.text('My journal'), findsOneWidget);

    // In the app switcher the content is covered.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.byIcon(Icons.health_and_safety_outlined), findsOneWidget);

    // Back after two minutes: locked again.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(minutes: 2));
    auth.succeeds = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.text('lock.title'), findsOneWidget);
  });

  testWidgets(
    'while locked, screen readers and taps cannot reach the journal',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final auth = FakeAuthenticator();
      final lock = AppLockService(auth);
      await tester.runAsync(() => lock.enable('r'));
      auth.succeeds = false;
      var pressed = 0;
      final field = FocusNode();

      await tester.pumpWidget(
        MaterialApp(
          home: AppLockGate(
            service: lock,
            child: Scaffold(
              body: Column(
                children: [
                  const Text('SECRET JOURNAL ENTRY'),
                  ElevatedButton(
                    onPressed: () => pressed++,
                    child: const Text('Export everything'),
                  ),
                  TextField(focusNode: field),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('lock.title'), findsOneWidget);

      // Not in the accessibility tree: VoiceOver can't read it ...
      expect(readableLabels(tester), isNot(contains('SECRET JOURNAL ENTRY')));
      expect(readableLabels(tester), isNot(contains('Export everything')));
      expect(readableLabels(tester), contains('lock.title'));
      // ... and a semantic tap (VoiceOver double-tap) on the button below
      // does nothing.
      final button = tester.getSemantics(find.byType(ElevatedButton));
      expect(button.label, isNot(contains('Export everything')));
      tester.binding.renderViews.first.owner!.semanticsOwner!.performAction(
        button.id,
        SemanticsAction.tap,
      );
      await tester.pump();
      // A real tap on the same spot hits the lock screen, not the button.
      await tester.tap(find.byType(ElevatedButton), warnIfMissed: false);
      await tester.pump();
      expect(pressed, 0);
      // The text field below can't take keyboard focus.
      field.requestFocus();
      await tester.pump();
      expect(field.hasFocus, isFalse);

      // Unlocked: everything is back.
      auth.succeeds = true;
      await tester.tap(find.text('lock.unlock'));
      await tester.pump();
      expect(readableLabels(tester), contains('SECRET JOURNAL ENTRY'));
      await tester.tap(find.text('Export everything'));
      expect(pressed, 1);
      field.requestFocus();
      await tester.pump();
      expect(field.hasFocus, isTrue);

      // Locking again drops the keyboard focus.
      lock.locked.value = true;
      await tester.pump();
      expect(field.hasFocus, isFalse);

      field.dispose();
      semantics.dispose();
    },
  );

  testWidgets('the app switcher never shows the journal, lock on or off', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final lock = AppLockService(FakeAuthenticator());
    expect(lock.enabled, isFalse);
    await tester.pumpWidget(
      MaterialApp(
        home: AppLockGate(
          service: lock,
          child: const Scaffold(body: Text('My journal')),
        ),
      ),
    );
    expect(find.byIcon(Icons.health_and_safety_outlined), findsNothing);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.byIcon(Icons.health_and_safety_outlined), findsOneWidget);
    expect(readableLabels(tester), isNot(contains('My journal')));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byIcon(Icons.health_and_safety_outlined), findsNothing);
    expect(readableLabels(tester), contains('My journal'));
    // No lock was asked for.
    expect(find.text('lock.title'), findsNothing);
    semantics.dispose();
  });
}
