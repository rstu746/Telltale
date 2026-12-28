import 'dart:io' show Platform;

import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/plus_service.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

/// The one question the app may ask when it opens, at most one per open.
enum EngagementPrompt {
  /// After an update: what changed.
  whatsNew,

  /// Plus ended: what could be better?
  lapse,

  /// After three weeks of use: how is it working for you?
  checkIn,
}

/// Why Plus ended, as the user says it (kept on the phone).
enum LapseReason { price, missing, notUsing, other }

/// Keeping people and hearing from them, without analytics: nothing here
/// leaves the phone unless the user sends an email themselves.
class EngagementService {
  EngagementService(this._plus, {required this.entryCount});

  final PlusService _plus;

  /// How many entries there are.
  final int Function() entryCount;

  /// The release whose "What's new" the app shows once after updating.
  static const String release = '0.3';

  /// Where feedback emails go (`--dart-define=FEEDBACK_EMAIL=...`).
  static const String feedbackEmail = String.fromEnvironment('FEEDBACK_EMAIL');

  static const String _firstKey = 'engageFirstUsed';
  static const String _checkInKey = 'engageCheckIn';
  static const String _snoozeKey = 'engageCheckInSnoozed';
  static const String _lapseKey = 'engageLapseAsked';

  /// When access ended: the plan's end, or the trial's. Asked once each.
  String get _lapsedAt =>
      (_plus.activeUntil ?? _plus.trialEnds)?.toIso8601String() ?? '';
  static const String _reasonsKey = 'engageLapseReasons';
  static const String _seenKey = 'engageWhatsNewSeen';

  static const Duration checkInAfter = Duration(days: 21);
  static const Duration snoozeFor = Duration(days: 60);
  static const int checkInEntries = 5;

  bool get canSendFeedback => feedbackEmail.isNotEmpty;

  /// A question was asked this time the app is open.
  bool _asked = false;

  /// A question is due or was asked: other prompts wait for another time.
  bool get asking => _asked || _due(clock.now()) != null;

  /// Call when the app opens; returns the question to ask now, if any.
  Future<EngagementPrompt?> onOpen() async {
    final now = clock.now();
    if (Database.getSetting<String>(_firstKey) == null) {
      await Database.setSetting(_firstKey, now.toIso8601String());
    }
    if (Database.getSetting<String>(_seenKey) == null) {
      // A new install: nothing has changed for them.
      await Database.setSetting(_seenKey, release);
    }
    final prompt = _due(now);
    if (prompt != null) _asked = true;
    return prompt;
  }

  EngagementPrompt? _due(DateTime now) {
    final seen = Database.getSetting<String>(_seenKey);
    if (seen != null && seen != release) return EngagementPrompt.whatsNew;
    if (_plus.lapsed && Database.getSetting<String>(_lapseKey) != _lapsedAt) {
      return EngagementPrompt.lapse;
    }
    if (_checkInDue(now)) return EngagementPrompt.checkIn;
    return null;
  }

  bool _checkInDue(DateTime now) {
    final first = DateTime.tryParse(
      Database.getSetting<String>(_firstKey) ?? '',
    );
    if (first == null || now.difference(first) < checkInAfter) return false;
    if (entryCount() < checkInEntries) return false;
    if (Database.getSetting<String>(_checkInKey) != null) return false;
    final snoozed = DateTime.tryParse(
      Database.getSetting<String>(_snoozeKey) ?? '',
    );
    return snoozed == null || now.difference(snoozed) >= snoozeFor;
  }

  Future<void> sawWhatsNew() => Database.setSetting(_seenKey, release);

  /// The check-in was answered ("good" or "could be better") or put off.
  Future<void> checkInDone({required bool later}) async {
    final now = clock.now().toIso8601String();
    final snoozed = Database.getSetting<String>(_snoozeKey) != null;
    // "Not now" once; the second time it is not asked again.
    if (later && !snoozed) {
      await Database.setSetting(_snoozeKey, now);
    } else {
      await Database.setSetting(_checkInKey, now);
    }
  }

  /// Plus ended and the user told why (or skipped: [reason] null).
  Future<void> lapseAnswered(LapseReason? reason) async {
    await Database.setSetting(_lapseKey, _lapsedAt);
    if (reason != null) {
      await Database.setSetting(_reasonsKey, [
        ...?Database.getSetting<List>(_reasonsKey),
        '${clock.now().toIso8601String()}|${reason.name}',
      ]);
    }
  }

  /// Apple's rating prompt (Apple decides whether it shows; at most three
  /// times a year).
  Future<void> askForRating() async {
    try {
      final review = InAppReview.instance;
      if (await review.isAvailable()) await review.requestReview();
    } catch (_) {}
  }

  /// Opens the user's mail app with a feedback email: only the app
  /// version, the system and the language are filled in, and they see it
  /// before sending.
  Future<bool> sendFeedback({
    required String subject,
    required String languageCode,
    String body = '',
  }) async {
    if (!canSendFeedback) return false;
    var version = '';
    try {
      final info = await PackageInfo.fromPlatform();
      version = '${info.version} (${info.buildNumber})';
    } catch (_) {}
    final system = kIsWeb
        ? 'web'
        : '${Platform.operatingSystem} ${Platform.operatingSystemVersion}';
    final uri = Uri(
      scheme: 'mailto',
      path: feedbackEmail,
      query: _query({
        'subject': subject,
        'body': '$body\n\n\n---\nTelltale $version · $system · $languageCode',
      }),
    );
    try {
      return await launchUrl(uri);
    } catch (_) {
      return false;
    }
  }

  static String _query(Map<String, String> params) => params.entries
      .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
      .join('&');
}
