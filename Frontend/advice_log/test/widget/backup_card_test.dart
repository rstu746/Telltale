import 'dart:typed_data';

import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/pages/settings/auto_backup_page.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/auto_backup_service.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/engagement_service.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:advice_log/widgets/backup_actions.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../services/auto_backup_test.dart' show MemoryFolder, MemorySecrets;
import 'launch_harness.dart';

/// "Your diary is only on this phone": once there is something to lose,
/// until dismissed or backed up, and never on top of another question.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  useLaunchApp();

  final card = find.byKey(const Key('backup_card'));

  Future<void> seed(WidgetTester tester, int n) => tester.runAsync(() async {
    getIt.unregister<AutoBackupService>();
    getIt.registerLazySingleton<AutoBackupService>(
      () => AutoBackupService(
        folder: MemoryFolder(),
        secrets: MemorySecrets(),
        create: (_) async => Uint8List(1),
      ),
    );
    // The trial is running: no offer of it on Home.
    await Database.setSetting(
      'trialStarted',
      DateTime.now().subtract(const Duration(days: 7)).toIso8601String(),
    );
    for (var i = 0; i < n; i++) {
      final at = DateTime.now().subtract(Duration(days: i, minutes: 5));
      final chat = await Database.createChat(title: 'Fine $i', createdAt: at);
      await Database.createMessage(
        chatId: chat.id,
        content: 'Fine day $i',
        isByUser: true,
        timestamp: at,
      );
    }
  });

  for (final locale in [english, dutch]) {
    testWidgets('$locale shows at 5 entries, gone for good', (tester) async {
      await seed(tester, 5);
      await startApp(tester, locale: locale);
      expect(card, findsOneWidget);
      expect(find.text('home.backup_only_here'.tr()), findsOneWidget);
      await tapAndSettle(tester, find.byKey(const Key('backup_card_no')));
      expect(card, findsNothing);
      expect(Database.getSetting<bool>('backupCardDismissed'), isTrue);
      await tester.pumpWidget(const SizedBox());
      await startApp(tester, locale: locale);
      expect(card, findsNothing);
    });
  }

  testWidgets('not before 5 entries', (tester) async {
    await seed(tester, 4);
    await startApp(tester);
    expect(card, findsNothing);
  });

  testWidgets('the button opens the backup setup', (tester) async {
    await seed(tester, 5);
    await startApp(tester);
    await tapAndSettle(tester, find.byKey(const Key('backup_card_set_up')));
    expect(find.byType(AutoBackupPage), findsOneWidget);
    await tester.pageBack();
    await settle(tester);
    // Nothing set up there: the card is still here.
    expect(card, findsOneWidget);
  });

  for (final (name, arrange) in <(String, Future<void> Function())>[
    (
      'automatic backup on',
      () => Database.setSetting(AutoBackupService.settingKey, {
        'folder': 'id',
        'name': 'iCloud Drive',
      }),
    ),
    (
      'a backup saved by hand',
      () => Database.setSetting(
        BackupActions.savedKey,
        DateTime.now().toIso8601String(),
      ),
    ),
    (
      "what's new is due",
      () => Database.setSetting('engageWhatsNewSeen', '0.1'),
    ),
    (
      'the check-in question is due',
      () async {
        await Database.setSetting(
          'engageFirstUsed',
          DateTime.now().subtract(const Duration(days: 30)).toIso8601String(),
        );
        await Database.setSetting(
          'engageWhatsNewSeen',
          EngagementService.release,
        );
      },
    ),
    (
      'a plan notice is due',
      () => Database.setSetting(
        'trialStarted',
        DateTime.now().subtract(const Duration(days: 40)).toIso8601String(),
      ),
    ),
    (
      'a medicine is offered next to the ones already listed',
      () async {
        await getIt<MedicineRepository>().save(
          Medicine(
            id: 'a',
            name: 'Amlodipine',
            dose: '5 mg',
            times: const ['08:00'],
            reminders: false,
            added: DateTime.now(),
          ),
        );
        final chat = await Database.createChat(title: 'Took metformin');
        await Database.createMessage(
          chatId: chat.id,
          content: 'Took metformin 500 mg',
          isByUser: true,
          timestamp: DateTime.now(),
        );
      },
    ),
    (
      'a medicine is offered',
      () async {
        final chat = await Database.createChat(title: 'Took metformin');
        await Database.createMessage(
          chatId: chat.id,
          content: 'Took metformin 500 mg',
          isByUser: true,
          timestamp: DateTime.now(),
        );
      },
    ),
  ]) {
    testWidgets('not while $name', (tester) async {
      await seed(tester, 6);
      await tester.runAsync(arrange);
      await startApp(tester);
      expect(card, findsNothing);
    });
  }

  test('asking stays true once a question was asked', () async {
    await Database.setSetting('engageWhatsNewSeen', '0.1');
    final service = EngagementService(
      getIt<PlusService>(),
      entryCount: () => 0,
    );
    expect(await service.onOpen(), EngagementPrompt.whatsNew);
    await service.sawWhatsNew();
    expect(service.asking, isTrue);
  });
}
