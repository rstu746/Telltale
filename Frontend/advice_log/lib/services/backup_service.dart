import 'package:advice_log/services/translator.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/daily_metrics.dart';
import 'package:advice_log/models/tracker.dart';
import 'package:advice_log/repositories/tracker_repository.dart';
import 'package:advice_log/services/complaint_severity.dart';
import 'package:advice_log/services/complaint_timeline.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/entry_change.dart';
import 'package:advice_log/services/entry_corrections.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/services/symptom_details.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

class BackupException implements Exception {
  const BackupException(this.reason);

  /// 'password' (wrong password), 'format' (not a Telltale or Health Log backup) or
  /// 'version' (made by a newer app).
  final String reason;

  @override
  String toString() => 'BackupException($reason)';
}

class BackupSummary {
  final int entries;
  final int checkIns;
  final int healthDays;

  const BackupSummary({
    required this.entries,
    required this.checkIns,
    required this.healthDays,
  });
}

/// Password-encrypted backups of the whole journal, and a readable CSV
/// export.
///
/// File layout: "HLBK", version (1 byte), PBKDF2 iterations (4 bytes),
/// salt (16), nonce (12), MAC (16), then the AES-256-GCM encrypted,
/// gzip-compressed JSON. Without the password the file is unreadable.
class BackupService {
  BackupService({this.iterations = defaultIterations});

  /// PBKDF2-HMAC-SHA256 rounds for new backups; slows down password
  /// guessing (OWASP's 2023 advice for PBKDF2-HMAC-SHA256). The count is
  /// stored in each file, so backups made with 200,000 still open.
  static const defaultIterations = 600000;

  /// Counts a file may ask for: fewer would be a weak or tampered file,
  /// more would freeze the phone before the password is even checked.
  /// (A service set to write fewer, as tests are, also reads its own.)
  static const minIterations = 100000;
  static const maxIterations = 5000000;

  /// Largest backup file read, and largest journal it may unpack to.
  static const maxFileBytes = 200 * 1024 * 1024;
  static const maxJournalBytes = 500 * 1024 * 1024;

  final int iterations;

  static const _magic = [0x48, 0x4C, 0x42, 0x4B]; // "HLBK"
  static const _version = 1;
  static const fileExtension = 'hlbackup';

  /// Settings that travel with a backup. Device-specific ones (the AI
  /// model, health connection, reminders, app lock) are set up again on the
  /// new phone.
  static const _preferenceKeys = [
    'profile',
    'healthPromptDismissed',
    // Exercise logged by hand and the training plan.
    'exerciseSessions',
    'trainingPlan',
    'showCalories',
    'exerciseAlarmChecked',
    'conditions',
    'complaintPrefs',
    // Links the user asked the pattern finder to count, what the model read
    // in each entry, patterns left out of the doctor report and the links
    // last noticed, what the user said about them, and the links one day
    // short.
    'patternHunches',
    'entryThings',
    // What the user changed on an entry's receipt.
    'entryCorrections',
    'patternsLeftOut',
    'spottedLinks',
    'patternReactions',
    'patternSuspicions',
    // Alarms the user marked as not an emergency, and their country.
    'alarmReview',
    'careCountry',
    // The next appointment, what the trial made, which plan notes were seen.
    'nextAppointment',
    'reportsMade',
    'planMomentsShown',
    'medicines',
    'medicineDoses',
    'appointmentPrep',
    'lastAppointment',
    // The next appointment, notes from visits and what the user tracks.
    'visitNotes',
    'trackFocus',
    // Condition packs.
    'packs',
    // Progress in the programmes on the Exercise tab.
    'programmes',
    // Own trackers and saved focus reports.
    'trackers',
    'trackerValues',
    'trackerAuto',
    'reportFocuses',
    // The user's own words.
    'userWords',
    // What complaints were like and what the user was doing
    // (SymptomDetails); the model's choices are made again.
    'symptomDetails',
    'symptomDetailSkips',
  ];

  // ------------------------------------------------------------ backup

  Future<Uint8List> createBackup(String password, {DateTime? now}) async {
    final json = utf8.encode(jsonEncode(_snapshot(now ?? DateTime.now())));
    final salt = SecretKeyData.random(length: 16).bytes;
    final key = await _key(password, salt, iterations);
    final box = await AesGcm.with256bits().encrypt(
      gzip.encode(json),
      secretKey: key,
    );
    return Uint8List.fromList([
      ..._magic,
      _version,
      ..._uint32(iterations),
      ...salt,
      ...box.nonce,
      ...box.mac.bytes,
      ...box.cipherText,
    ]);
  }

  /// Replaces everything on this phone with the backup's content.
  ///
  /// Everything is read and checked first; the journal on this phone is
  /// only cleared once the whole backup could be read, so a damaged file
  /// leaves it as it was.
  Future<BackupSummary> restore(Uint8List bytes, String password) async {
    final read = _checked(await _open(bytes, password));
    return Database.oneAtATime(() => _replace(read));
  }

  Future<BackupSummary> _replace(_Restored read) async {
    await Database.clearAllData();
    for (final (chat, messages) in read.chats) {
      await Database.updateChat(chat);
      for (final m in messages) {
        await Database.createMessage(
          chatId: chat.id,
          content: m.content,
          isByUser: m.isByUser,
          timestamp: m.timestamp,
          inResponseToId: m.inResponseToId,
        );
      }
    }
    for (final c in read.checkIns) {
      await Database.saveCheckIn(c);
    }
    await Database.saveDailyMetrics(read.metrics);
    for (final MapEntry(:key, :value) in read.preferences.entries) {
      await Database.setSetting(key, value);
    }
    return BackupSummary(
      entries: read.chats.length,
      checkIns: read.checkIns.length,
      healthDays: read.metrics.length,
    );
  }

  _Restored _checked(Map<String, dynamic> data) {
    try {
      return _read(data);
    } on BackupException {
      rethrow;
    } catch (_) {
      // Wrong types, missing fields or bad dates in a file that decrypted.
      throw const BackupException('format');
    }
  }

  /// The backup's content as the app's own objects, or an exception.
  _Restored _read(Map<String, dynamic> data) {
    final chats = (data['chats'] as List).cast<Map<String, dynamic>>();
    final checkIns = (data['checkIns'] as List).cast<Map<String, dynamic>>();
    final metrics = (data['dailyMetrics'] as List).cast<Map<String, dynamic>>();
    // A backup from before 0–10 has severities and check-ins on 1–5.
    final old = data['scale'] != Database.scaleVersion;
    int? scaled(Object? v) =>
        v is int ? (old ? Levels.fromFiveStep(v) : v.clamp(0, 10)) : null;
    final prefs = (data['preferences'] as Map?)?.cast<String, dynamic>() ?? {};
    return _Restored(
      chats: [
        for (final c in chats)
          (
            switch (_chatFromJson(c)) {
              final read when old && read.severity != null => read.copyWith(
                severity: scaled(read.severity),
              ),
              final read => read,
            },
            [
              for (final m
                  in (c['messages'] as List).cast<Map<String, dynamic>>())
                (
                  content: m['content'] as String,
                  isByUser: m['isByUser'] as bool,
                  timestamp: DateTime.parse(m['timestamp'] as String),
                  inResponseToId: m['inResponseToId'] as String?,
                ),
            ],
          ),
      ],
      checkIns: [
        for (final c in checkIns)
          CheckIn(
            day: c['day'] as String,
            mood: scaled(c['mood']),
            energy: scaled(c['energy']),
            sleep: c['sleep'] as int?,
            timestamp: DateTime.parse(c['timestamp'] as String),
            note: c['note'] as String?,
            byHand: [for (final l in c['byHand'] as List? ?? const []) '$l'],
          ),
      ],
      metrics: [for (final m in metrics) _metricsFromJson(m)],
      preferences: {
        for (final key in _preferenceKeys)
          if (prefs.containsKey(key))
            key: key == EntryCorrections.key
                ? EntryCorrections.withoutPending(prefs[key])
                : prefs[key],
      },
    );
  }

  /// Checks the password and the whole content, and returns what a backup
  /// contains, without changing anything.
  Future<BackupSummary> inspect(Uint8List bytes, String password) async {
    final read = _checked(await _open(bytes, password));
    return BackupSummary(
      entries: read.chats.length,
      checkIns: read.checkIns.length,
      healthDays: read.metrics.length,
    );
  }

  Future<Map<String, dynamic>> _open(Uint8List bytes, String password) async {
    const header = 4 + 1 + 4 + 16 + 12 + 16;
    if (bytes.length < header ||
        !List.generate(4, (i) => bytes[i] == _magic[i]).every((ok) => ok)) {
      throw const BackupException('format');
    }
    if (bytes[4] > _version) throw const BackupException('version');
    if (bytes.length > maxFileBytes) throw const BackupException('format');
    final rounds = ByteData.sublistView(bytes, 5, 9).getUint32(0);
    // Checked before deriving anything: a huge count would hang the phone.
    final lowest = iterations < minIterations ? iterations : minIterations;
    if (rounds < lowest || rounds > maxIterations) {
      throw const BackupException('format');
    }
    final salt = bytes.sublist(9, 25);
    final nonce = bytes.sublist(25, 37);
    final mac = bytes.sublist(37, 53);
    final cipherText = bytes.sublist(53);
    final key = await _key(password, salt, rounds);
    try {
      final clear = await AesGcm.with256bits().decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
        secretKey: key,
      );
      final json = jsonDecode(utf8.decode(unzipCapped(clear)));
      if (json is! Map<String, dynamic>) throw const BackupException('format');
      return json;
    } on SecretBoxAuthenticationError {
      throw const BackupException('password');
    } on FormatException {
      throw const BackupException('format');
    }
  }

  /// Unpacks gzip data, stopping with a 'format' error past [limit] bytes
  /// (a small file can unpack to gigabytes).
  @visibleForTesting
  static List<int> unzipCapped(
    List<int> zipped, {
    int limit = maxJournalBytes,
  }) {
    final out = BytesBuilder(copy: false);
    var total = 0;
    final decoder = gzip.decoder.startChunkedConversion(
      _ChunkSink((chunk) {
        total += chunk.length;
        if (total > limit) throw const BackupException('format');
        out.add(chunk);
      }),
    );
    try {
      const step = 64 * 1024;
      for (var i = 0; i < zipped.length; i += step) {
        final end = i + step < zipped.length ? i + step : zipped.length;
        decoder.addSlice(zipped, i, end, false);
      }
      decoder.close();
    } on BackupException {
      rethrow;
    } catch (_) {
      throw const BackupException('format');
    }
    return out.takeBytes();
  }

  /// Runs in a background isolate so the UI keeps moving: 600,000 rounds
  /// take about 3 s on a laptop and several seconds on a phone.
  static Future<SecretKey> _key(
    String password,
    List<int> salt,
    int rounds,
  ) async {
    final bytes = await Isolate.run(() async {
      final key = await Pbkdf2.hmacSha256(
        iterations: rounds,
        bits: 256,
      ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);
      return key.extractBytes();
    });
    return SecretKey(bytes);
  }

  static List<int> _uint32(int v) =>
      (ByteData(4)..setUint32(0, v)).buffer.asUint8List();

  /// The whole journal. A correction of an entry that is not finished is
  /// left out: the backup has that entry as it was.
  Map<String, dynamic> _snapshot(DateTime now) {
    final before = EntryRecord.beforeChanges();
    final days = {for (final c in Database.getAllCheckIns()) c.day: c};
    for (final MapEntry(key: day, value: was) in before.checkIns.entries) {
      was == null ? days.remove(day) : days[day] = was;
    }
    return {
      'app': 'Health Log',
      'version': _version,
      // Severities and levels 0–10; a backup without it is from the 1–5 days.
      'scale': Database.scaleVersion,
      'created': now.toIso8601String(),
      'chats': [
        for (final c in Database.getAllChats(includeHidden: true))
          {
            ..._chatToJson(before.entries[c.id]?.$1 ?? c),
            'messages': [
              for (final m
                  in before.entries[c.id]?.$2 ??
                      Database.getMessagesForChat(c.id))
                {
                  'content': m.content,
                  'isByUser': m.isByUser,
                  'timestamp': m.timestamp.toIso8601String(),
                  'inResponseToId': m.inResponseToId,
                },
            ],
          },
      ],
      'checkIns': [
        for (final c in days.values)
          {
            'day': c.day,
            'mood': c.mood,
            'energy': c.energy,
            'sleep': c.sleep,
            'timestamp': c.timestamp.toIso8601String(),
            'note': c.note,
            if (c.byHand.isNotEmpty) 'byHand': c.byHand,
          },
      ],
      'dailyMetrics': [
        for (final m in Database.getDailyMetrics()) _metricsToJson(m),
      ],
      'preferences': {
        for (final key in _preferenceKeys)
          if (before.setting(key, Database.getSetting<Object>(key))
              case final value?)
            key: value,
      },
    };
  }

  static Map<String, dynamic> _chatToJson(Chat c) => {
    'id': c.id,
    'title': c.title,
    'createdAt': c.createdAt.toIso8601String(),
    'updatedAt': c.updatedAt?.toIso8601String(),
    'visible': c.visible,
    'domainId': c.domainId,
    'tag': c.tag,
    'classificationConfirmed': c.classificationConfirmed,
    'severity': c.severity,
    'summary': c.summary,
    'symptoms': c.symptoms,
    'otherDomainIds': c.otherDomainIds,
    'otherTags': c.otherTags,
    'continuesId': c.continuesId,
    // Guesses not yet confirmed, and severities set on the receipt.
    if (c.guesses.isNotEmpty) 'guesses': c.guesses,
    if (c.ratings.isNotEmpty) 'ratings': c.ratings,
  };

  static Chat _chatFromJson(Map<String, dynamic> j) => Chat(
    id: j['id'] as String,
    title: j['title'] as String,
    createdAt: DateTime.parse(j['createdAt'] as String),
    updatedAt: j['updatedAt'] == null
        ? null
        : DateTime.parse(j['updatedAt'] as String),
    visible: j['visible'] as bool? ?? true,
    domainId: j['domainId'] as String?,
    tag: j['tag'] as String?,
    classificationConfirmed: j['classificationConfirmed'] as bool? ?? false,
    severity: j['severity'] as int?,
    otherDomainIds: List<String>.from(j['otherDomainIds'] as List? ?? const []),
    otherTags: List<String>.from(j['otherTags'] as List? ?? const []),
    continuesId: j['continuesId'] as String?,
    guesses: List<String>.from(j['guesses'] as List? ?? const []),
    ratings: {
      for (final e in (j['ratings'] as Map? ?? const {}).entries)
        '${e.key}': (e.value as num).toInt(),
    },
    summary: j['summary'] as String?,
    symptoms: ((j['symptoms'] as List?) ?? const []).cast<String>(),
  );

  static Map<String, dynamic> _metricsToJson(DailyMetrics m) => {
    'day': m.day,
    'steps': m.steps,
    'activeEnergyKcal': m.activeEnergyKcal,
    'activeMinutes': m.activeMinutes,
    'sleepMinutes': m.sleepMinutes,
    'restingHeartRate': m.restingHeartRate,
    'hrvMs': m.hrvMs,
    'weightKg': m.weightKg,
    'systolic': m.systolic,
    'diastolic': m.diastolic,
    'bloodOxygen': m.bloodOxygen,
    'respiratoryRate': m.respiratoryRate,
    'workouts': m.workouts,
    'sources': m.sources,
  };

  static DailyMetrics _metricsFromJson(Map<String, dynamic> j) {
    double? d(String k) => (j[k] as num?)?.toDouble();
    int? i(String k) => (j[k] as num?)?.toInt();
    return DailyMetrics(
      day: j['day'] as String,
      steps: i('steps'),
      activeEnergyKcal: d('activeEnergyKcal'),
      activeMinutes: i('activeMinutes'),
      sleepMinutes: i('sleepMinutes'),
      restingHeartRate: d('restingHeartRate'),
      hrvMs: d('hrvMs'),
      weightKg: d('weightKg'),
      systolic: d('systolic'),
      diastolic: d('diastolic'),
      bloodOxygen: d('bloodOxygen'),
      respiratoryRate: d('respiratoryRate'),
      workouts: ((j['workouts'] as List?) ?? const []).cast<String>(),
      sources: ((j['sources'] as List?) ?? const []).cast<String>(),
    );
  }

  // --------------------------------------------------------------- CSV

  /// Readable spreadsheets: entries, check-ins, device data and own
  /// trackers. Not encrypted; meant for you or your doctor.
  Map<String, String> exportCsv() {
    final entries = [
      [
        'date',
        'time',
        'title',
        'category',
        'label',
        'other topics',
        'severity (0-10)',
        'symptoms',
        'summary',
        'what you wrote',
      ],
      for (final c in Database.getAllChats().reversed)
        [
          CheckIn.dayKey(c.createdAt),
          '${c.createdAt.hour.toString().padLeft(2, '0')}:'
              '${c.createdAt.minute.toString().padLeft(2, '0')}',
          c.title,
          c.isClassified ? c.domain.id : '',
          c.tag ?? '',
          [
            for (final t in c.otherTopics)
              t.tag.isEmpty ? t.domain.id : '${t.domain.id}: ${t.tag}',
          ].join('; '),
          // What the user typed or tapped, never the app's own estimate.
          ComplaintSeverity.givenFor(
                c,
                PeriodFacts.ownMessages(
                  Database.getMessagesForChat(c.id),
                ).map((m) => m.content).join(ComplaintTimeline.messageBreak),
              )?.toString() ??
              '',
          c.symptoms.join(', '),
          c.summary ?? '',
          // Without the invisible marker on the app's follow-up copies.
          Database.getMessagesForChat(c.id)
              .where((m) => m.isByUser)
              .map((m) => m.content.replaceAll(PeriodFacts.noteMarker, ''))
              .join(' / '),
        ],
    ];
    final checkIns = [
      ['date', 'mood (0-10)', 'energy (0-10)', 'sleep (0-10)', 'note'],
      for (final c in Database.getAllCheckIns())
        [
          c.day,
          '${c.mood ?? ''}',
          '${c.energy ?? ''}',
          '${c.sleep ?? ''}',
          c.note ?? '',
        ],
    ];
    String n(num? v) => v == null ? '' : '$v';
    final device = [
      [
        'date',
        'steps',
        'active minutes',
        'active energy (kcal)',
        'sleep (minutes)',
        'resting heart rate',
        'HRV (ms)',
        'weight (kg)',
        'systolic',
        'diastolic',
        'blood oxygen (%)',
        'respiratory rate',
        'workouts',
        'sources',
      ],
      for (final m in Database.getDailyMetrics())
        [
          m.day,
          n(m.steps),
          n(m.activeMinutes),
          n(m.activeEnergyKcal),
          n(m.sleepMinutes),
          n(m.restingHeartRate),
          n(m.hrvMs),
          n(m.weightKg),
          n(m.systolic),
          n(m.diastolic),
          n(m.bloodOxygen),
          n(m.respiratoryRate),
          m.workouts.join(' '),
          m.sources.join(', '),
        ],
    ];
    final trackers = _trackerRows();
    // What complaints were like and what the user was doing when they
    // started, as answered under the entries.
    final details = [
      [
        'date',
        'time',
        'complaint',
        'question',
        'answer',
        'own words',
        'place on the body map',
        'body map marks',
      ],
      for (final d in SymptomDetails.allAnswers())
        [
          CheckIn.dayKey(d.at),
          '${d.at.hour.toString().padLeft(2, '0')}:'
              '${d.at.minute.toString().padLeft(2, '0')}',
          d.key,
          d.question,
          d.answer,
          d.text ?? '',
          // In words, then exactly: region/side@x,y,z, structure, FMA id.
          BodySpots.describeAll(d.marks, defaultTranslate, anatomy: true),
          d.marks.map((m) => m.code).join(' | '),
        ],
    ];
    return {
      'entries.csv': _csv(entries),
      'check-ins.csv': _csv(checkIns),
      if (device.length > 1) 'device-data.csv': _csv(device),
      if (trackers.length > 1) 'trackers.csv': _csv(trackers),
      if (details.length > 1) 'symptom-details.csv': _csv(details),
    };
  }

  /// One row per tracker per day noted: the tracker, its kind and unit,
  /// and the value (a count, yes, a score out of 10 or a number).
  static List<List<String>> _trackerRows() {
    final repo = TrackerRepository();
    final byId = {for (final t in repo.all()) t.id: t};
    String value(Tracker t, double v) => switch (t.kind) {
      TrackerKind.yesNo => v > 0 ? 'yes' : 'no',
      _ => v == v.roundToDouble() ? '${v.round()}' : '$v',
    };
    return [
      ['date', 'tracker', 'kind', 'value', 'unit'],
      for (final v in repo.values())
        if (byId[v.trackerId] case final t?)
          [
            v.day,
            t.name,
            switch (t.kind) {
              TrackerKind.count => 'count',
              TrackerKind.yesNo => 'yes/no',
              TrackerKind.score => 'score (0-10)',
              TrackerKind.number => 'number',
            },
            value(t, v.value),
            t.unit,
          ],
    ];
  }

  static String _csv(List<List<String>> rows) =>
      '${rows.map((r) => r.map(_cell).join(',')).join('\r\n')}\r\n';

  static String _cell(String v) {
    // Spreadsheets treat cells starting with =, +, - or @ as formulas.
    final safe = RegExp(r'^[=+\-@\t\r]').hasMatch(v) ? "'$v" : v;
    return RegExp(r'[",\r\n]').hasMatch(safe)
        ? '"${safe.replaceAll('"', '""')}"'
        : safe;
  }
}

/// What a backup holds, read and checked before anything is replaced.
class _Restored {
  const _Restored({
    required this.chats,
    required this.checkIns,
    required this.metrics,
    required this.preferences,
  });

  final List<
    (
      Chat,
      List<
        ({
          String content,
          bool isByUser,
          DateTime timestamp,
          String? inResponseToId,
        })
      >,
    )
  >
  chats;
  final List<CheckIn> checkIns;
  final List<DailyMetrics> metrics;
  final Map<String, dynamic> preferences;
}

/// Passes each unpacked chunk to [onChunk].
class _ChunkSink implements Sink<List<int>> {
  _ChunkSink(this.onChunk);

  final void Function(List<int> chunk) onChunk;

  @override
  void add(List<int> chunk) => onChunk(chunk);

  @override
  void close() {}
}
