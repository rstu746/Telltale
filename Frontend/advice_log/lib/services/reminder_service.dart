import 'package:advice_log/services/days.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/medicine.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/translator.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// The parts of the notification plugin the app uses, so reminders can be
/// tested without a device.
abstract class NotificationGateway {
  /// [onTap] receives the payload of a tapped notification.
  Future<void> init(void Function(String? payload) onTap);

  /// Payload of the notification that launched the app, if any.
  Future<String?> launchPayload();

  Future<bool> requestPermission();

  Future<void> scheduleDaily(
    int id, {
    required int hour,
    required int minute,
    required String title,
    required String body,
    String? payload,
  });

  Future<void> scheduleOnce(
    int id,
    DateTime at, {
    required String title,
    required String body,
    String? payload,
  });

  /// Every week on [weekday] (DateTime.monday..sunday) at the time.
  Future<void> scheduleWeekly(
    int id, {
    required int weekday,
    required int hour,
    required int minute,
    required String title,
    required String body,
    String? payload,
  });

  Future<void> cancel(int id);
}

class LocalNotificationGateway implements NotificationGateway {
  final _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  /// Reminders are a phone feature; elsewhere every call is a no-op.
  static bool get _supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android);

  static const _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'reminders',
      'Reminders',
      channelDescription: 'Check-in and follow-up reminders',
    ),
    iOS: DarwinNotificationDetails(),
  );

  @override
  Future<void> init(void Function(String? payload) onTap) async {
    if (_ready || !_supported) return;
    tz_data.initializeTimeZones();
    try {
      final zone = await FlutterTimezone.getLocalTimezone();
      tz.setLocalLocation(tz.getLocation(zone.identifier));
    } catch (e) {
      debugPrint('Using UTC for reminders: $e');
    }
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        // Permission is asked when a reminder is turned on, not at launch.
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
      onDidReceiveNotificationResponse: (r) => onTap(r.payload),
    );
    _ready = true;
  }

  @override
  Future<String?> launchPayload() async {
    if (!_ready) return null;
    final details = await _plugin.getNotificationAppLaunchDetails();
    return details?.didNotificationLaunchApp == true
        ? details?.notificationResponse?.payload
        : null;
  }

  @override
  Future<bool> requestPermission() async {
    if (!_ready) return false;
    final ios = _plugin
        .resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin
        >();
    if (ios != null) {
      return await ios.requestPermissions(alert: true, sound: true) ?? false;
    }
    final android = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    if (android != null) {
      return await android.requestNotificationsPermission() ?? false;
    }
    return false;
  }

  @override
  Future<void> scheduleDaily(
    int id, {
    required int hour,
    required int minute,
    required String title,
    required String body,
    String? payload,
  }) async {
    if (!_ready) return;
    final now = tz.TZDateTime.now(tz.local);
    var at = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );
    // The next day by the calendar: the same clock time after a clock change.
    if (!at.isAfter(now)) {
      at = tz.TZDateTime(tz.local, at.year, at.month, at.day + 1, hour, minute);
    }
    await _plugin.zonedSchedule(
      id: id,
      scheduledDate: at,
      notificationDetails: _details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      title: title,
      body: body,
      payload: payload,
      matchDateTimeComponents: DateTimeComponents.time,
    );
  }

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
    if (!_ready) return;
    final now = tz.TZDateTime.now(tz.local);
    var at = tz.TZDateTime(
      tz.local,
      now.year,
      now.month,
      now.day,
      hour,
      minute,
    );
    while (at.weekday != weekday || !at.isAfter(now)) {
      at = tz.TZDateTime(tz.local, at.year, at.month, at.day + 1, hour, minute);
    }
    await _plugin.zonedSchedule(
      id: id,
      scheduledDate: at,
      notificationDetails: _details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      title: title,
      body: body,
      payload: payload,
      matchDateTimeComponents: DateTimeComponents.dayOfWeekAndTime,
    );
  }

  @override
  Future<void> scheduleOnce(
    int id,
    DateTime at, {
    required String title,
    required String body,
    String? payload,
  }) async {
    if (!_ready) return;
    await _plugin.zonedSchedule(
      id: id,
      scheduledDate: tz.TZDateTime.from(at, tz.local),
      notificationDetails: _details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      title: title,
      body: body,
      payload: payload,
    );
  }

  @override
  Future<void> cancel(int id) async {
    if (_ready) await _plugin.cancel(id: id);
  }
}

/// Daily check-in reminder and next-morning follow-ups on logged symptoms.
///
/// Notification texts are always generic ("How are you feeling today?"), so
/// nothing about your health shows on the lock screen.
class ReminderService {
  ReminderService(
    this._gateway, {
    Translate? translate,
    DateTime Function()? clock,
  }) : _t = translate ?? defaultTranslate,
       _clock = clock ?? DateTime.now;

  final NotificationGateway _gateway;
  final Translate _t;
  final DateTime Function() _clock;

  static const _dailyKey = 'reminderDaily';
  static const _dailyTimeKey = 'reminderDailyTime';
  static const _followUpsKey = 'reminderFollowUps';
  static const _doneKey = 'followUpsDone';
  static const _weeklyKey = 'reminderWeekly';

  static const int _weeklyId = 2;

  static const int _dailyId = 1;
  static const int followUpHour = 9;

  static const checkInPayload = 'checkin';
  static const medicinesPayload = 'medicines';
  static const weekPayload = 'week';

  /// Medicine reminders: one per distinct time, at most [_medicineSlots].
  static const int _medicineBase = 2000000;
  static const int _medicineSlots = 48;
  static const chatPayloadPrefix = 'chat:';

  /// Entries worth asking about the next day.
  static const Set<HealthDomain> followUpDomains = {
    HealthDomain.pain,
    HealthDomain.injury,
    HealthDomain.headache,
    HealthDomain.sleep,
    HealthDomain.digestive,
    HealthDomain.respiratory,
    HealthDomain.skin,
    HealthDomain.mental,
    HealthDomain.heart,
  };

  bool get dailyEnabled => Database.getSetting<bool>(_dailyKey) ?? false;
  bool get weeklyEnabled => Database.getSetting<bool>(_weeklyKey) ?? false;

  /// A weekly "your week in Telltale" on Sunday evening; the text says
  /// nothing about your health.
  Future<bool> setWeekly(bool enabled) async {
    if (enabled && !await _gateway.requestPermission()) return false;
    await Database.setSetting(_weeklyKey, enabled);
    await _gateway.cancel(_weeklyId);
    if (enabled) await _scheduleWeekly();
    return true;
  }

  Future<void> _scheduleWeekly() => _gateway.scheduleWeekly(
    _weeklyId,
    weekday: DateTime.sunday,
    hour: 18,
    minute: 0,
    title: _t('reminders.weekly_title'),
    // The name of the page it opens, as that page has it.
    body: _t('reminders.weekly_body', args: {'page': _t('noticed.trends')}),
    payload: weekPayload,
  );

  /// The weekly reminder again with the text and page of this version, when
  /// it is on. Asks nothing: a phone keeps a planned notification as it was
  /// planned, also after an update.
  Future<void> renewWeekly() async {
    if (!weeklyEnabled) return;
    try {
      await _scheduleWeekly();
    } catch (e) {
      debugPrint('Weekly reminder not renewed: $e');
    }
  }

  bool get followUpsEnabled =>
      Database.getSetting<bool>(_followUpsKey) ?? false;

  TimeOfDay get dailyTime {
    final raw = Database.getSetting<String>(_dailyTimeKey) ?? '20:00';
    final parts = raw.split(':');
    return TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1]));
  }

  Future<void> init(void Function(String? payload) onTap) =>
      _gateway.init(onTap);

  Future<String?> launchPayload() => _gateway.launchPayload();

  /// Turns the daily reminder on (at [time]) or off. Returns false when
  /// notifications aren't allowed.
  Future<bool> setDaily(bool enabled, {TimeOfDay? time}) async {
    if (enabled && !await _gateway.requestPermission()) return false;
    if (time != null) {
      await Database.setSetting(
        _dailyTimeKey,
        '${time.hour.toString().padLeft(2, '0')}:'
        '${time.minute.toString().padLeft(2, '0')}',
      );
    }
    await Database.setSetting(_dailyKey, enabled);
    await _gateway.cancel(_dailyId);
    if (enabled) {
      final at = dailyTime;
      await _gateway.scheduleDaily(
        _dailyId,
        hour: at.hour,
        minute: at.minute,
        title: _t('reminders.daily_title'),
        body: _t('reminders.daily_body'),
        payload: checkInPayload,
      );
    }
    return true;
  }

  /// One daily reminder for each time a medicine with reminders is
  /// planned. The text never names the medicine (it shows on the lock
  /// screen). Returns false when notifications aren't allowed.
  Future<bool> scheduleMedicines(Iterable<Medicine> medicines) async {
    final times = {
      for (final m in medicines)
        if (m.isActive && m.reminders && m.kind == MedicineKind.scheduled)
          ...m.times,
    }.toList()..sort();
    if (times.isNotEmpty && !await _gateway.requestPermission()) return false;
    for (var i = 0; i < _medicineSlots; i++) {
      await _gateway.cancel(_medicineBase + i);
    }
    for (final (i, t) in times.take(_medicineSlots).indexed) {
      final p = t.split(':');
      await _gateway.scheduleDaily(
        _medicineBase + i,
        hour: int.parse(p[0]),
        minute: int.parse(p[1]),
        title: _t('reminders.medicine_title'),
        body: _t('reminders.medicine_body'),
        payload: medicinesPayload,
      );
    }
    return true;
  }

  Future<bool> setFollowUps(bool enabled) async {
    if (enabled && !await _gateway.requestPermission()) return false;
    await Database.setSetting(_followUpsKey, enabled);
    return true;
  }

  /// The notification id of an entry's follow-up. String.hashCode is not
  /// the same from one app run to the next, so a follow-up planned
  /// yesterday could not be cancelled today: a fixed hash (FNV-1a) of the
  /// entry's uuid is.
  @visibleForTesting
  static int followUpId(String chatId) {
    var hash = 0x811c9dc5;
    for (final unit in chatId.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return 1000 + hash % 1000000;
  }

  /// The entry is gone: its follow-up must not come.
  Future<void> cancelFollowUp(String chatId) async {
    try {
      await _gateway.cancel(followUpId(chatId));
    } catch (e) {
      debugPrint('Follow-up not cancelled: $e');
    }
  }

  /// After a symptom entry: a gentle nudge the next morning at 09:00.
  Future<void> scheduleFollowUp(Chat chat) async {
    if (!followUpsEnabled || !followUpDomains.contains(chat.domain)) return;
    final now = _clock();
    final at = DateTime(now.year, now.month, now.day + 1, followUpHour);
    try {
      await _gateway.scheduleOnce(
        followUpId(chat.id),
        at,
        title: _t('reminders.follow_up_title'),
        body: _t('reminders.follow_up_body'),
        payload: '$chatPayloadPrefix${chat.id}',
      );
    } catch (e) {
      debugPrint('Follow-up not scheduled: $e');
    }
  }

  // ------------------------------------------------- in-app follow-ups

  Set<String> get _done => {
    ...?Database.getSetting<List>(_doneKey)?.cast<String>(),
  };

  /// Symptom entries from yesterday that haven't been followed up yet.
  List<Chat> pendingFollowUps(List<Chat> chats) {
    final today = CheckIn.dayKey(_clock());
    final yesterday = CheckIn.dayKey(Days.add(_clock(), -1));
    final done = _done;
    return chats
        .where(
          (c) =>
              c.isClassified &&
              followUpDomains.contains(c.domain) &&
              CheckIn.dayKey(c.createdAt) == yesterday &&
              CheckIn.dayKey(c.lastActivity) != today &&
              !done.contains(c.id),
        )
        .take(2)
        .toList();
  }

  Future<void> markFollowedUp(String chatId) async {
    final done = _done..add(chatId);
    // Old ids are only kept for a while.
    final list = done.toList();
    await Database.setSetting(
      _doneKey,
      list.length > 50 ? list.sublist(list.length - 50) : list,
    );
    await cancelFollowUp(chatId);
  }
}
