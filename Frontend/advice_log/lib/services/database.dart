import 'package:clock/clock.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../models/chat.dart';
import '../models/check_in.dart';
import '../models/daily_metrics.dart';
import '../models/message.dart';
import 'complaint_names.dart';
import 'journal_files.dart';
import 'levels.dart';

/// Local, encrypted storage for everything the app keeps.
///
/// Everything stays on the phone: the app has no cloud model and no server.
///
/// Hive only appends to its files, so a deleted value stays on disk
/// (encrypted) until the file is compacted. Deletions compact the boxes
/// they touch, so "deleted" means gone from the file too.
class Database {
  static const String _chatsBoxName = 'chats';
  static const String _messagesBoxName = 'messages';
  static const String _checkInsBoxName = 'check_ins';
  static const String _metricsBoxName = 'daily_metrics';

  /// Plain box that only holds the fallback encryption key on platforms
  /// without secure storage. It must be readable before decryption.
  static const String _settingsBoxName = 'settings';

  /// Encrypted box for the profile and preferences.
  static const String _preferencesBoxName = 'preferences';
  static const String _fallbackKeyName = 'encryptionKey';
  static const String _encryptionKeyName = 'healthbot_encryption_key';
  static const _uuid = Uuid();

  static late Box<Chat> _chatsBox;
  static late Box<Message> _messagesBox;
  static late Box<CheckIn> _checkInsBox;
  static late Box<DailyMetrics> _metricsBox;
  static late Box _settingsBox;
  static late Box _preferencesBox;

  /// Message keys per chat, so reading one entry's messages does not scan
  /// every message on the phone. Built when the boxes open and kept in step
  /// by every write below (the messages box is only written here).
  static final Map<String, Set<dynamic>> _messageKeysByChat = {};
  static final Map<dynamic, String> _chatOfMessageKey = {};

  static void _indexMessage(dynamic key, String chatId) {
    final previous = _chatOfMessageKey[key];
    if (previous == chatId) return;
    if (previous != null) _messageKeysByChat[previous]?.remove(key);
    _chatOfMessageKey[key] = chatId;
    (_messageKeysByChat[chatId] ??= <dynamic>{}).add(key);
  }

  static void _unindexMessage(dynamic key) {
    final chatId = _chatOfMessageKey.remove(key);
    if (chatId == null) return;
    final keys = _messageKeysByChat[chatId];
    keys?.remove(key);
    if (keys != null && keys.isEmpty) _messageKeysByChat.remove(chatId);
  }

  static void _buildMessageIndex() {
    _messageKeysByChat.clear();
    _chatOfMessageKey.clear();
    for (final key in _messagesBox.keys) {
      final m = _messagesBox.get(key);
      if (m != null) _indexMessage(key, m.chatId);
    }
  }

  /// The encrypted files, checked before Hive may open them.
  static late JournalFiles _files;

  static JournalFiles _filesIn(String path) => JournalFiles(path, const [
    _chatsBoxName,
    _messagesBoxName,
    _checkInsBoxName,
    _preferencesBoxName,
  ]);

  /// Initialize the database with encryption.
  ///
  /// Throws [JournalLockedException], with nothing opened or changed, when
  /// there is a journal but no key that fits it.
  static Future<void> init() async {
    await Hive.initFlutter();
    _registerAdapters();
    _files = _filesIn((await getApplicationDocumentsDirectory()).path);

    _settingsBox = await Hive.openBox(_settingsBoxName);
    final encryptionKey = await _loadEncryptionKey();
    _checkFiles(HiveAesCipher(encryptionKey));
    final (metricsPath, moved) = await _deviceDataDirectory(encryptionKey);
    await _openBoxes(HiveAesCipher(encryptionKey), metricsPath: metricsPath);
    await _migratePlainSettings();
    await _migrateScales();
    // Moved data is imported again in full on the next sync.
    if (moved) await _preferencesBox.delete('healthLastSync');
  }

  /// The key fits, and what Hive would cut off a damaged file is kept.
  static void _checkFiles(HiveCipher? cipher) {
    if (!_files.openWith(cipher)) {
      throw const JournalLockedException('the key is for another journal');
    }
    final damaged = _files.keepDamaged(cipher, clock.now());
    if (damaged.isNotEmpty) debugPrint('Damaged, copy kept: $damaged');
    try {
      _files.deleteOldCopies(clock.now());
    } on FileSystemException catch (e) {
      // Tried again at the next start.
      debugPrint('Old copy not removed: $e');
    }
  }

  /// After [JournalLockedException]: moves the journal that can't be opened
  /// aside (it is never deleted), so [init] can start an empty one.
  ///
  /// Closes every box first: after an [init] that stopped halfway, an open
  /// one would keep writing to the file that was moved.
  static Future<void> putJournalAside() async {
    await Hive.close();
    _files.putAside(clock.now());
  }

  /// Journals moved or copied aside go only when the user deletes all their data.
  static void deletePutAsideJournals() => _files.deletePutAside();

  /// Data imported from Apple Health / Health Connect lives in its own
  /// folder that is excluded from iCloud and Google backups (Apple does not
  /// allow HealthKit data in iCloud). It can always be imported again.
  static Future<(String?, bool)> _deviceDataDirectory(List<int> key) async {
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory('${support.path}/device-data');
      await dir.create(recursive: true);
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        await const MethodChannel(
          'healthlog/backup_exclusion',
        ).invokeMethod<bool>('exclude', dir.path);
      }
      // Earlier versions kept it with the journal; it is imported again on
      // the next sync.
      final moved = await Hive.boxExists(_metricsBoxName);
      if (moved) await Hive.deleteBoxFromDisk(_metricsBoxName);
      // Left by a journal with another key, or damaged at the start.
      final metrics = JournalFiles(dir.path, const [_metricsBoxName]);
      final foreign = !metrics.openWith(HiveAesCipher(key));
      if (foreign) metrics.delete();
      return (dir.path, moved || foreign);
    } catch (e) {
      debugPrint('Device data stays in the default folder: $e');
      return (null, false);
    }
  }

  /// The changes that wait for each other ([oneAtATime]).
  static Future<void> _busy = Future.value();

  /// The change that runs now, if any.
  static Future<void>? _changing;

  /// The entries being saved and answered now ([alongside]).
  static final Map<Future<void>, String?> _saving = {};
  static final Object _ownTurn = Object();

  /// Runs [change], which reads entries and writes them back in steps
  /// (a correction, a delete, a restored backup), when no other change and
  /// no saving runs: each starts from what the one before left. A change
  /// inside another is part of it.
  static Future<T> oneAtATime<T>(Future<T> Function() change) async {
    if (Zone.current[_ownTurn] == true) return change();
    final before = _busy;
    final done = Completer<void>();
    _busy = done.future;
    try {
      await before;
      while (_saving.isNotEmpty) {
        await Future.wait([..._saving.keys]);
      }
      _changing = done.future;
      return await runZoned(change, zoneValues: {_ownTurn: true});
    } finally {
      _changing = null;
      done.complete();
    }
  }

  /// Runs [save] once no change runs, but next to other savings: words
  /// just written are stored right away, also while the on-device model
  /// still answers another entry. Two for the same entry ([chatId]) go one
  /// after the other.
  static Future<T> alongside<T>(
    Future<T> Function() save, {
    String? chatId,
  }) async {
    if (Zone.current[_ownTurn] == true) return save();
    while (true) {
      final wait =
          _changing ??
          (chatId == null
              ? null
              : _saving.entries
                    .where((e) => e.value == chatId)
                    .firstOrNull
                    ?.key);
      if (wait == null) break;
      await wait;
    }
    final done = Completer<void>();
    _saving[done.future] = chatId;
    try {
      return await runZoned(save, zoneValues: {_ownTurn: true});
    } finally {
      _saving.remove(done.future);
      done.complete();
    }
  }

  /// Rewrites the files of the entries and the preferences without what
  /// was changed or deleted: Hive keeps the old words until then.
  static Future<void> dropOldWords() async {
    await _chatsBox.compact();
    await _messagesBox.compact();
    await _preferencesBox.compact();
  }

  /// Initialize against a plain directory (used by tests).
  @visibleForTesting
  static Future<void> initForTesting(String path, {List<int>? key}) async {
    ComplaintNames.forget();
    _busy = Future.value();
    _changing = null;
    _saving.clear();
    Hive.init(path);
    _registerAdapters();
    _files = _filesIn(path);
    _settingsBox = await Hive.openBox(_settingsBoxName);
    final cipher = key == null ? null : HiveAesCipher(key);
    _checkFiles(cipher);
    await _openBoxes(cipher);
    await _migratePlainSettings();
    await _migrateScales();
  }

  /// The scale severities and levels are stored on: 10 for 0–10. Before,
  /// an entry's severity and the check-in's mood and energy were 1–5.
  static const int scaleVersion = 10;
  static const String _scaleKey = 'scaleVersion';

  /// Entries and check-ins from before 0–10 are doubled once, which is
  /// what every screen already showed (a stored 3 was shown as 6/10).
  static Future<void> _migrateScales() async {
    if (_preferencesBox.get(_scaleKey) == scaleVersion) return;
    for (final c in _chatsBox.values.toList()) {
      if (c.severity case final s?) {
        await _chatsBox.put(c.id, c.copyWith(severity: (s * 2).clamp(0, 10)));
      }
    }
    for (final c in _checkInsBox.values.toList()) {
      await _checkInsBox.put(
        c.day,
        CheckIn(
          day: c.day,
          mood: c.mood == null ? null : Levels.fromFiveStep(c.mood!),
          energy: c.energy == null ? null : Levels.fromFiveStep(c.energy!),
          sleep: c.sleep,
          timestamp: c.timestamp,
          note: c.note,
          byHand: c.byHand,
        ),
      );
    }
    await _preferencesBox.put(_scaleKey, scaleVersion);
  }

  static void _registerAdapters() {
    if (!Hive.isAdapterRegistered(0)) Hive.registerAdapter(ChatAdapter());
    if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(MessageAdapter());
    if (!Hive.isAdapterRegistered(2)) Hive.registerAdapter(CheckInAdapter());
    if (!Hive.isAdapterRegistered(3)) {
      Hive.registerAdapter(DailyMetricsAdapter());
    }
  }

  static Future<void> _openBoxes(
    HiveCipher? cipher, {
    String? metricsPath,
  }) async {
    _chatsBox = await Hive.openBox<Chat>(
      _chatsBoxName,
      encryptionCipher: cipher,
    );
    _messagesBox = await Hive.openBox<Message>(
      _messagesBoxName,
      encryptionCipher: cipher,
    );
    _checkInsBox = await Hive.openBox<CheckIn>(
      _checkInsBoxName,
      encryptionCipher: cipher,
    );
    _preferencesBox = await Hive.openBox(
      _preferencesBoxName,
      encryptionCipher: cipher,
    );
    _metricsBox = await Hive.openBox<DailyMetrics>(
      _metricsBoxName,
      encryptionCipher: cipher,
      path: metricsPath,
    );
    _buildMessageIndex();
  }

  /// Earlier versions kept the profile and preferences in the plain settings
  /// box. Move them into the encrypted preferences box.
  static Future<void> _migratePlainSettings() async {
    final legacyKeys = _settingsBox.keys
        .where((key) => key != _fallbackKeyName)
        .toList();
    if (legacyKeys.isEmpty) return;
    for (final key in legacyKeys) {
      if (!_preferencesBox.containsKey(key)) {
        await _preferencesBox.put(key, _settingsBox.get(key));
      }
    }
    await _settingsBox.deleteAll(legacyKeys);
    await _settingsBox.compact();
  }

  /// The AES key is kept in the platform keystore (Keychain / Keystore).
  /// Older versions of the app stored it in the plain settings box; it is
  /// migrated to secure storage on first launch.
  static Future<List<int>> _loadEncryptionKey() {
    const secureStorage = FlutterSecureStorage();
    return loadEncryptionKey(
      read: () => secureStorage.read(key: _encryptionKeyName),
      write: (v) => secureStorage.write(key: _encryptionKeyName, value: v),
      settings: _settingsBox,
      phone:
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.android,
      journalExists: _files.hasContent,
      opens: (key) => _files.openWith(HiveAesCipher(key)),
    );
  }

  /// Reads the key with [read] and [write] (the keystore), or makes one.
  ///
  /// On a phone the keystore is always there: when it fails (locked device
  /// at launch, a keychain hiccup) it is tried again, and if it still fails
  /// the app stops with an error rather than keeping a new key in the plain
  /// settings box next to the data it protects. Only desktop and tests fall
  /// back to the plain box. A key that older versions already kept there is
  /// still used (the data is encrypted with it) until it can be moved.
  ///
  /// A new key is only made when there is no journal yet
  /// ([journalExists]): with one, a missing key means the journal can't be
  /// opened, and [JournalLockedException] is thrown. [opens] tells whether
  /// a key fits the journal, to choose between two stored ones.
  @visibleForTesting
  static Future<List<int>> loadEncryptionKey({
    required Future<String?> Function() read,
    required Future<void> Function(String value) write,
    required Box settings,
    required bool phone,
    bool journalExists = false,
    bool Function(List<int> key)? opens,
    int attempts = 3,
    Duration retryAfter = const Duration(milliseconds: 300),
  }) async {
    // With a journal, only a key that opens it counts: one left behind must
    // never replace the journal's own in the keystore.
    final legacyKey = settings.get(_fallbackKeyName);
    var plain = legacyKey == null ? null : List<int>.from(legacyKey);
    if (plain != null && journalExists && opens != null && !opens(plain)) {
      plain = null;
    }
    Object? error;
    for (var i = 0; i < (phone ? attempts : 1); i++) {
      if (i > 0) await Future<void>.delayed(retryAfter);
      try {
        final stored = _keyFrom(await read());
        error = null;
        if (stored != null) {
          // The Keychain outlives the app: its key can be from an earlier
          // install, with the journal's own key still in the plain box.
          if (plain != null && opens != null && !opens(stored)) return plain;
          return stored;
        }
        // Asked again: it may be a hiccup of the keystore.
        if (plain == null && journalExists) continue;
        final key = plain ?? Hive.generateSecureKey();
        await write(base64Url.encode(key));
        if (plain != null) await settings.delete(_fallbackKeyName);
        return key;
      } catch (e) {
        error = e;
      }
    }
    if (plain != null) return plain;
    if (journalExists && (error == null || !phone)) {
      throw const JournalLockedException('no key in the keystore');
    }
    if (phone) {
      throw StateError('The keystore could not be read: $error');
    }
    // Desktop and tests: secure storage may be missing.
    debugPrint('Secure storage unavailable, using fallback key store: $error');
    final key = Hive.generateSecureKey();
    await settings.put(_fallbackKeyName, key);
    return key;
  }

  /// The key as stored, or null for nothing or something that is no key.
  static List<int>? _keyFrom(String? stored) {
    if (stored == null) return null;
    try {
      final key = base64Url.decode(stored);
      return key.length == 32 ? key : null;
    } on FormatException {
      return null;
    }
  }

  /// Close all boxes
  static Future<void> close() async {
    await _chatsBox.close();
    await _messagesBox.close();
    await _checkInsBox.close();
    await _metricsBox.close();
    await _preferencesBox.close();
    await _settingsBox.close();
  }

  // ============ Chat CRUD Operations ============

  /// Create a new chat
  static Future<Chat> createChat({
    required String title,
    DateTime? createdAt,
  }) async {
    final now = createdAt ?? clock.now();
    final chat = Chat(
      id: _uuid.v4(),
      title: title,
      createdAt: now,
      updatedAt: now,
      visible: true,
    );

    await _chatsBox.put(chat.id, chat);
    return chat;
  }

  /// Get all chats, newest entry first. Sorted by when the entry was made,
  /// not by its last message: a follow-up note on an old entry must not
  /// move it above newer ones (Today's recent logs, the Journal's months).
  static List<Chat> getAllChats({bool includeHidden = false}) {
    final chats = _chatsBox.values
        .where((chat) => includeHidden || chat.visible)
        .toList();
    chats.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    // One name per complaint on every screen, from the whole journal.
    if (!includeHidden) ComplaintNames.learn(chats);
    return chats;
  }

  /// Get a specific chat by ID
  static Chat? getChatById(String id) {
    return _chatsBox.get(id);
  }

  /// Update a chat
  static Future<void> updateChat(Chat updatedChat) async {
    await _chatsBox.put(updatedChat.id, updatedChat);
  }

  /// Delete a chat (and all its messages)
  static Future<void> deleteChat(String chatId) async {
    await _chatsBox.delete(chatId);
    await deleteAllMessagesForChat(chatId);
    // What the user told about its complaints goes with it.
    for (final key in const [
      'symptomDetails',
      'symptomDetailPicks',
      'challengeOffers',
    ]) {
      final kept = getSetting<Map>(key);
      if (kept != null && kept.containsKey(chatId)) {
        await setSetting(key, {
          for (final e in kept.entries)
            if (e.key != chatId) e.key: e.value,
        });
      }
    }
    // And what was changed on its receipt.
    final corrections = getSetting<String>('entryCorrections');
    if (corrections != null && corrections.contains('"$chatId"')) {
      final all = jsonDecode(corrections);
      if (all is Map && all.remove(chatId) != null) {
        await setSetting('entryCorrections', jsonEncode(all));
      }
    }
    // What a model read in its words, and what was tapped for its day.
    final things = getSetting<String>('entryThings');
    if (things != null && things.contains('"$chatId"')) {
      final all = jsonDecode(things);
      if (all is Map && all.remove(chatId) != null) {
        await setSetting('entryThings', jsonEncode(all));
      }
    }
    await dropOldWords();
  }

  // ============ Message CRUD Operations ============

  /// Create a new message
  static Future<Message> createMessage({
    required String chatId,
    required String content,
    required bool isByUser,
    DateTime? timestamp,
    String? inResponseToId,
  }) async {
    final message = Message(
      chatId: chatId,
      content: content,
      timestamp: timestamp ?? clock.now(),
      isByUser: isByUser,
      inResponseToId: inResponseToId,
    );

    final key = await _messagesBox.add(message);
    _indexMessage(key, chatId);
    return message;
  }

  /// Get all messages for a specific chat, oldest first.
  static List<Message> getMessagesForChat(String chatId) {
    return [
      for (final key in _messageKeysByChat[chatId] ?? const <dynamic>{})
        ?_messagesBox.get(key),
    ]..sort((a, b) => a.timestamp.compareTo(b.timestamp));
  }

  /// Delete all messages for a chat
  static Future<void> deleteAllMessagesForChat(String chatId) async {
    final keys = (_messageKeysByChat[chatId] ?? const <dynamic>{}).toList();
    await _messagesBox.deleteAll(keys);
    keys.forEach(_unindexMessage);
  }

  // ============ Check-in Operations ============

  /// Save (or replace) the check-in for the day of [checkIn].
  static Future<void> saveCheckIn(CheckIn checkIn) async {
    await _checkInsBox.put(checkIn.day, checkIn);
  }

  static CheckIn? getCheckInForDay(DateTime day) {
    return _checkInsBox.get(CheckIn.dayKey(day));
  }

  /// All check-ins, oldest first.
  static List<CheckIn> getAllCheckIns() {
    return _checkInsBox.values.toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
  }

  // ============ Device health data ============

  /// Save (or replace) imported daily summaries, keyed by day.
  static Future<void> saveDailyMetrics(Iterable<DailyMetrics> days) async {
    await _metricsBox.putAll({for (final d in days) d.day: d});
  }

  /// Imported days between [from] and [to] (inclusive), oldest first.
  static List<DailyMetrics> getDailyMetrics({DateTime? from, DateTime? to}) {
    final start = from == null ? null : CheckIn.dayKey(from);
    final end = to == null ? null : CheckIn.dayKey(to);
    return _metricsBox.values
        .where(
          (m) =>
              (start == null || m.day.compareTo(start) >= 0) &&
              (end == null || m.day.compareTo(end) <= 0),
        )
        .toList()
      ..sort((a, b) => a.day.compareTo(b.day));
  }

  static Future<void> clearDailyMetrics() => _metricsBox.clear();

  // ============ Settings ============

  /// Profile and preferences, stored encrypted.
  static T? getSetting<T>(String key) => _preferencesBox.get(key) as T?;

  static Future<void> setSetting(String key, dynamic value) async {
    await _preferencesBox.put(key, value);
  }

  // ============ Utility Methods ============

  /// Search chats by title, tag or message content
  static List<Chat> searchChats(String query) {
    if (query.isEmpty) return getAllChats();
    final q = query.toLowerCase();
    final matchingChatIds = _messagesBox.values
        .where((m) => m.content.toLowerCase().contains(q))
        .map((m) => m.chatId)
        .toSet();

    return getAllChats()
        .where(
          (chat) =>
              chat.title.toLowerCase().contains(q) ||
              (chat.tag?.toLowerCase().contains(q) ?? false) ||
              chat.otherTags.any((t) => t.toLowerCase().contains(q)) ||
              matchingChatIds.contains(chat.id),
        )
        .toList();
  }

  /// Get database statistics
  static Map<String, int> getDatabaseStats() {
    return {
      'totalChats': _chatsBox.length,
      'visibleChats': getAllChats().length,
      'totalMessages': _messagesBox.length,
      'totalCheckIns': _checkInsBox.length,
      'healthDays': _metricsBox.length,
    };
  }

  /// Clear all health data (use with caution). The profile is kept unless
  /// [includeSettings] is true.
  static Future<void> clearAllData({bool includeSettings = false}) =>
      oneAtATime(() => _clearAllData(includeSettings: includeSettings));

  static Future<void> _clearAllData({required bool includeSettings}) async {
    ComplaintNames.forget();
    await _chatsBox.clear();
    await _messagesBox.clear();
    _buildMessageIndex();
    await _checkInsBox.clear();
    await _metricsBox.clear();
    // Health data kept as settings: exercise logged by hand and the
    // training plan. Also keys older versions wrote ('watchList',
    // 'reportPatternNotes', 'lastPatternSearch', 'acuteMedicineLimit'), so
    // nothing of them stays behind.
    for (final key in const [
      'watchList',
      'exerciseSessions',
      'trainingPlan',
      'showCalories',
      'exerciseAlarmChecked',
      'conditions',
      'complaintPrefs',
      'reportPatternNotes',
      'lastPatternSearch',
      'patternHunches',
      'entryThings',
      'moodSupportDay',
      // What the user changed on an entry's receipt (EntryCorrections).
      'entryCorrections',
      'patternsLeftOut',
      'spottedLinks',
      'patternReactions',
      'patternSuspicions',
      'alarmReview',
      'nextAppointment',
      'reportsMade',
      'planMomentsShown',
      'medicines',
      'medicineDoses',
      'appointmentPrep',
      'lastAppointment',
      'visitNotes',
      'trackFocus',
      // The line from onboarding that is not an entry yet (FirstLine).
      'firstLine',
      // Condition packs.
      'packs',
      'acuteMedicineLimit',
      // Progress in the programmes on the Exercise tab.
      'programmes',
      // Own trackers and saved focus reports.
      'trackers',
      'trackerValues',
      'trackerAuto',
      'reportFocuses',
      // Challenges offered from entries (ChallengeOffers).
      'challengeOffers',
      // The user's own words.
      'userWords',
      // What complaints were like and what the user was doing
      // (SymptomDetails).
      'symptomDetails',
      'symptomDetailSkips',
      'symptomDetailPicks',
      // Left by older versions, which gave tips and explained readings.
      'adviceGiven',
      'adviceRepeats',
      'bloodPressureExplained',
      'panicConfirmed',
    ]) {
      await _preferencesBox.delete(key);
    }
    // clear() above empties those files; the deleted settings still sit in
    // this one until it is rewritten.
    await _preferencesBox.compact();
    if (includeSettings) {
      // The plain settings box keeps only the fallback encryption key, which
      // must survive so the encrypted boxes stay readable.
      await _preferencesBox.clear();
      // Nothing is left on the old scales.
      await _preferencesBox.put(_scaleKey, scaleVersion);
    }
  }
}
