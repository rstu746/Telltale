import 'dart:convert';

import 'package:advice_log/models/chat.dart';
import 'package:advice_log/models/check_in.dart';
import 'package:advice_log/models/message.dart';
import 'package:advice_log/repositories/check_in_repository.dart';
import 'package:advice_log/repositories/medicine_repository.dart';
import 'package:advice_log/service_locator.dart';
import 'package:advice_log/services/alarm_review.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/days.dart';
import 'package:advice_log/services/entry_corrections.dart';
import 'package:advice_log/services/levels.dart';
import 'package:advice_log/services/mood_support.dart';
import 'package:advice_log/services/patterns/thing_reader.dart';
import 'package:advice_log/services/period_summary.dart';
import 'package:advice_log/services/safety_service.dart';
import 'package:advice_log/services/symptom_details.dart';

/// Everything that changes with an entry's date or words, as it stood
/// before: put back when the change fails, or when the app was closed
/// halfway. Kept with the entry until the change is done
/// ([EntryCorrections.pending]), so it is encrypted and goes with it.
abstract final class EntryRecord {
  static CheckIn? _checkInFrom(Object? j) => j is! Map
      ? null
      : CheckIn(
          day: '${j['day']}',
          mood: j['mood'] as int?,
          energy: j['energy'] as int?,
          sleep: j['sleep'] as int?,
          timestamp: DateTime.parse('${j['at']}'),
          note: j['note'] as String?,
          byHand: [for (final l in (j['hand'] as List?) ?? const []) '$l'],
        );

  static Map<String, Object?> _message(Message m) => {
    'key': m.key as int,
    'chat': m.chatId,
    'text': m.content,
    'at': m.timestamp.toIso8601String(),
    'own': m.isByUser,
    'to': ?m.inResponseToId,
  };

  /// [chatId], the entries it is linked with, the check-ins of [days] and
  /// the doses marked from it.
  static Map<String, Object?> of(
    String chatId, {
    Iterable<DateTime> days = const [],
  }) {
    final doses = EntryCorrections.doses(chatId).toSet();
    return {
      'entries': [
        for (final c in EntryLinks.around(chatId))
          {
            'chat': c.toJson(),
            'messages': [
              for (final m in Database.getMessagesForChat(c.id)) _message(m),
            ],
          },
      ],
      'checkIns': [
        for (final d in days)
          {
            'day': CheckIn.dayKey(d),
            'was': switch (Database.getCheckInForDay(d)) {
              final c? => {
                'day': c.day,
                'mood': c.mood,
                'energy': c.energy,
                'sleep': c.sleep,
                'at': c.timestamp.toIso8601String(),
                'note': c.note,
                if (c.byHand.isNotEmpty) 'hand': c.byHand,
              },
              null => null,
            },
          },
      ],
      'alarm': AlarmReview.rawOf(chatId),
      'doses': {
        if (_medicines case final meds?)
          for (final d in meds.doses())
            if (doses.contains(d.id)) d.id: d.at.toIso8601String(),
      },
      'details': SymptomDetails.rawOf(chatId),
      'things': EntryThings.rawOf(chatId),
      'corrections': {...?EntryCorrections.rawOf(chatId)}..remove('todo'),
      'moodDay': Database.getSetting<String>(MoodSupport.dayKey),
    };
  }

  static Iterable<(Chat, List<Map>)> _entries(Map r) => [
    for (final e in (r['entries'] as List).cast<Map>())
      (
        Chat.fromJson((e['chat'] as Map).cast<String, dynamic>()),
        (e['messages'] as List).cast<Map>(),
      ),
  ];

  /// The journal without the changes that are not finished: the entries,
  /// check-ins and settings they touch as they were before, for a backup.
  static ({
    Map<String, (Chat, List<Message>)> entries,
    Map<String, CheckIn?> checkIns,
    Object? Function(String key, Object? value) setting,
  })
  beforeChanges() {
    final was = {
      for (final e in EntryCorrections.pending().entries)
        if (e.value['was'] case final Map r) e.key: r,
    };

    /// [value] (id → what is kept for it) with [field] of each record.
    Map<String, Object?> withOld(Map value, String field) {
      final all = {for (final e in value.entries) '${e.key}': e.value};
      for (final e in was.entries) {
        if (!e.value.containsKey(field)) continue;
        final old = e.value[field];
        if (old == null || (old is Map && old.isEmpty)) {
          all.remove(e.key);
        } else {
          all[e.key] = old;
        }
      }
      return all;
    }

    Object? json(Object? value, String field) {
      Object? all;
      try {
        all = jsonDecode('$value');
      } on FormatException {
        return value;
      }
      return all is Map ? jsonEncode(withOld(all, field)) : value;
    }

    return (
      entries: {
        for (final r in was.values)
          for (final (chat, messages) in _entries(r))
            chat.id: (
              chat,
              [
                for (final m in messages)
                  Message(
                    chatId: chat.id,
                    content: '${m['text']}',
                    timestamp: DateTime.parse('${m['at']}'),
                    isByUser: m['own'] == true,
                    inResponseToId: m['to'] as String?,
                  ),
              ],
            ),
      },
      checkIns: {
        for (final r in was.values)
          for (final e in (r['checkIns'] as List).cast<Map>())
            '${e['day']}': _checkInFrom(e['was']),
      },
      setting: (key, value) => was.isEmpty || value == null
          ? value
          : switch (key) {
              EntryCorrections.key => json(value, 'corrections'),
              EntryThings.key => json(value, 'things'),
              AlarmReview.key when value is Map => withOld(value, 'alarm'),
              SymptomDetails.answersKey when value is Map => withOld(
                value,
                'details',
              ),
              MedicineRepository.dosesKey when value is List => [
                for (final d in value)
                  if (d is Map)
                    {
                      ...d,
                      for (final r in was.values)
                        'at': ?(r['doses'] as Map?)?[d['id']],
                    }
                  else
                    d,
              ],
              _ => value,
            },
    );
  }

  /// Puts back what [of] gave. Can be done twice. Nothing of an entry
  /// that was deleted since.
  static Future<void> restore(String chatId, Map<String, Object?> r) async {
    if (Database.getChatById(chatId) == null) return;
    for (final (chat, messages) in _entries(r)) {
      if (Database.getChatById(chat.id) == null) continue;
      final now = {
        for (final m in Database.getMessagesForChat(chat.id)) m.key: m,
      };
      final kept = <Object?>{};
      for (final j in messages) {
        final at = DateTime.parse('${j['at']}');
        final m = now[j['key']];
        if (m == null) {
          final again = await Database.createMessage(
            chatId: chat.id,
            content: '${j['text']}',
            isByUser: j['own'] == true,
            timestamp: at,
            inResponseToId: j['to'] as String?,
          );
          kept.add(again.key);
          continue;
        }
        kept.add(m.key);
        if (m.content == j['text'] && m.timestamp == at) continue;
        m
          ..content = '${j['text']}'
          ..timestamp = at;
        await m.save();
      }
      // Written by the change that didn't finish.
      for (final m in now.values) {
        if (!kept.contains(m.key)) await m.delete();
      }
      await Database.updateChat(chat);
    }
    if (r.containsKey('details')) {
      await SymptomDetails.restore(chatId, r['details']);
    }
    if (r.containsKey('things')) {
      await EntryThings.restore(
        chatId,
        (r['things'] as Map?)?.cast<String, Object?>(),
      );
    }
    if (r['corrections'] case final Map c) {
      await EntryCorrections.restore(chatId, {
        ...c.cast<String, Object?>(),
        'todo': ?EntryCorrections.pending()[chatId],
      });
    }
    if (r.containsKey('moodDay')) {
      await Database.setSetting(MoodSupport.dayKey, r['moodDay']);
    }
    for (final e in (r['checkIns'] as List).cast<Map>()) {
      final was = _checkInFrom(e['was']);
      if (was != null) {
        await Database.saveCheckIn(was);
      } else {
        await Database.getCheckInForDay(
          DateTime.parse('${e['day']}'),
        )?.delete();
      }
    }
    await AlarmReview.restore(
      chatId,
      (r['alarm'] as Map?)?.cast<String, Object?>(),
    );
    await _medicines?.moveDoses({
      for (final e in (r['doses'] as Map).entries)
        '${e.key}': DateTime.parse('${e.value}'),
    });
  }

  static MedicineRepository? get _medicines =>
      getIt.isRegistered<MedicineRepository>()
      ? getIt<MedicineRepository>()
      : null;
}

/// An entry that goes on with an earlier one ("ankle is better") left a
/// copy of its words there ("Update: ankle is better").
abstract final class EntryLinks {
  /// [chatId], the entry it continues and the ones that continue it.
  static List<Chat> around(String chatId) {
    final chat = Database.getChatById(chatId);
    return [
      ?chat,
      if (chat?.continuesId case final id?) ?Database.getChatById(id),
      for (final c in Database.getAllChats())
        if (c.continuesId == chatId) c,
    ];
  }

  /// The copy of [later]'s first words in [earlier].
  static Message? noteIn(Chat earlier, Chat later) {
    final words = Database.getMessagesForChat(
      later.id,
    ).where((m) => m.isByUser).firstOrNull?.content;
    if (words == null) return null;
    return Database.getMessagesForChat(
      earlier.id,
    ).where((m) => m.content == noteOf(words)).firstOrNull;
  }

  static String noteOf(String words) =>
      '${PeriodFacts.noteMarker}Update: $words';

  /// [later] no longer goes on with [earlier]: the copy goes too.
  static Future<void> cut(Chat earlier, Chat later) async {
    await noteIn(earlier, later)?.delete();
    await Database.updateChat(
      Chat.fromJson({...later.toJson(), 'continuesId': null}),
    );
  }
}

/// Another date or time for a saved entry. Most screens read the day from
/// the entry itself; this moves what was stored per day because of it.
abstract final class EntryMove {
  /// How far back an entry can be written, on the Write sheet and here.
  static const int daysBack = 90;

  /// The first day [chat] can be given: an older entry can stay where it
  /// is.
  static DateTime firstDay(Chat chat, DateTime now) {
    final limit = Days.add(Days.start(now), -daysBack);
    final own = Days.start(chat.createdAt);
    return own.isBefore(limit) ? own : limit;
  }

  static bool allowed(Chat chat, DateTime at, DateTime now) =>
      !at.isAfter(now) && !at.isBefore(firstDay(chat, now));

  /// Moves [chat] to [at]. The messages go along: those of the entry's own
  /// day as much later or earlier, a note of a later day keeps its day.
  /// Their order never changes.
  static Future<void> run(
    Chat chat,
    DateTime at, {
    required DateTime now,
    required SafetyService safety,
  }) async {
    final from = chat.createdAt;
    final by = at.difference(from);
    final messages = Database.getMessagesForChat(chat.id);
    final own = {
      for (final m in PeriodFacts.ownMessages(messages))
        if (Days.start(m.timestamp) == Days.start(from)) m.key,
    };
    DateTime? last;
    for (final (i, m) in messages.indexed) {
      final was = m.timestamp;
      var t = i == 0
          ? at
          : Days.start(was) == Days.start(from)
          ? was.add(by)
          : was;
      if (t.isAfter(now)) t = now;
      if (last != null && !t.isAfter(last)) {
        t = last.add(const Duration(milliseconds: 1));
      }
      last = t;
      if (t == was) continue;
      m.timestamp = t;
      await m.save();
      if (own.contains(m.key) && !safety.aboutChild(m.content)) {
        await moveLevels(m.content, from: was, to: t, safety: safety);
      }
    }
    await _doses(chat, at);
    await SymptomDetails.moveTo(chat.id, at);
    await Database.updateChat(chat.copyWith(createdAt: at, updatedAt: now));
    await _links(chat.id, at);
  }

  /// The levels written in [words] ("energy 3/10") go to the check-in of
  /// their new day. What that day already has stays, and so does a level
  /// the old day was given since.
  static Future<void> moveLevels(
    String words, {
    required DateTime from,
    required DateTime to,
    required SafetyService safety,
  }) async {
    if (Days.start(from) == Days.start(to)) return;
    final l = Levels.read(words);
    final checkIns = CheckInRepository();
    await checkIns.takeBackLevels(
      from,
      mood: l.mood,
      energy: l.energy,
      sleep: l.sleep,
      said: levelsOn(from, safety),
    );
    await checkIns.addMissingLevels(
      to,
      mood: l.mood,
      energy: l.energy,
      sleep: l.sleep,
    );
  }

  /// The levels the entries of [day] say, the latest of each.
  static ({int? mood, int? energy, int? sleep}) levelsOn(
    DateTime day,
    SafetyService safety,
  ) {
    final on = Days.start(day);
    final said = [
      for (final c in Database.getAllChats())
        for (final m in PeriodFacts.ownMessages(
          Database.getMessagesForChat(c.id),
        ))
          if (Days.start(m.timestamp) == on && !safety.aboutChild(m.content)) m,
    ]..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    int? mood, energy, sleep;
    for (final m in said) {
      final l = Levels.read(m.content);
      mood = l.mood ?? mood;
      energy = l.energy ?? energy;
      sleep = l.sleep ?? sleep;
    }
    return (mood: mood, energy: energy, sleep: sleep);
  }

  static Future<void> _doses(Chat chat, DateTime at) async {
    if (!getIt.isRegistered<MedicineRepository>()) return;
    final ids = EntryCorrections.doses(chat.id);
    if (ids.isEmpty) return;
    await getIt<MedicineRepository>().moveDoses({for (final id in ids) id: at});
  }

  static Future<void> _links(String chatId, DateTime at) async {
    final around = EntryLinks.around(chatId);
    for (final later in around) {
      final earlier = around
          .where((c) => c.id == later.continuesId)
          .firstOrNull;
      if (earlier == null) continue;
      if (later.createdAt.isBefore(earlier.createdAt)) {
        // It can't go on with an entry that comes after it.
        await EntryLinks.cut(earlier, later);
      } else if (later.id == chatId) {
        final note = EntryLinks.noteIn(earlier, later);
        if (note == null) continue;
        // Never before the words it is about.
        final first = Database.getMessagesForChat(earlier.id).first;
        note.timestamp = at.isAfter(first.timestamp)
            ? at
            : first.timestamp.add(const Duration(milliseconds: 1));
        await note.save();
      }
    }
  }
}
