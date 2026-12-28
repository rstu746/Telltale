import 'dart:convert';

import 'package:advice_log/services/timings.dart';
import 'package:advice_log/models/chat.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/entry_corrections.dart';
import 'package:advice_log/services/llm/llm_engine.dart';
import 'package:advice_log/services/patterns/day_table.dart';
import 'package:advice_log/services/patterns/quick_things.dart';
import 'package:advice_log/services/patterns/things.dart';
import 'package:advice_log/services/text_utils.dart';
import 'package:flutter/foundation.dart';

/// What the on-device model read in each entry, kept with the journal
/// (encrypted, in backups, wiped with the data). Each entry keeps a
/// fingerprint of its words, so an entry that was added to is read again.
///
/// Next to it, what the user tapped for the entry's day ("little water",
/// "short night") on the Write sheet or as the answer to a question
/// ([QuickThings] choice ids). A new read by the model never replaces
/// those, and they count for the patterns the same as what was read.
abstract final class EntryThings {
  static const String key = 'entryThings';

  static Map<String, Map<String, Object?>> _raw() {
    final text = Database.getSetting<String>(key);
    if (text == null) return {};
    Object? raw;
    try {
      raw = jsonDecode(text);
    } on FormatException {
      return {};
    }
    if (raw is! Map) return {};
    return {
      for (final e in raw.entries)
        if (e.value is Map)
          '${e.key}': {...(e.value as Map).cast<String, Object?>()},
    };
  }

  static Future<void> _write(Map<String, Map<String, Object?>> all) =>
      Database.setSetting(key, jsonEncode(all));

  static Map<String, ({int hash, List<Thing> things})> all() => {
    for (final e in _raw().entries)
      if (e.value case {'h': final int h, 't': final List t})
        e.key: (
          hash: h,
          things: [
            for (final s in t)
              if (s is String)
                if (Thing.decode(s) case final thing?) thing,
          ],
        ),
  };

  static Future<void> save(String chatId, int hash, List<Thing> things) async {
    final now = _raw();
    now[chatId] = {
      ...?now[chatId],
      'h': hash,
      't': [for (final t in things) t.encode()],
    };
    await _write(now);
  }

  /// What the user tapped for [chatId]'s day: [QuickThings] choice ids.
  static List<String> tapped(String chatId) => [
    for (final s in (_raw()[chatId]?['u'] as List?) ?? const [])
      if (s is String) s,
  ];

  /// Every entry's taps: entry id → choice ids.
  static Map<String, List<String>> allTapped() => {
    for (final e in _raw().entries)
      if (e.value['u'] case final List u when u.isNotEmpty)
        e.key: [
          for (final s in u)
            if (s is String) s,
        ],
  };

  /// Keeps [choices] as what was tapped for [chatId] (one choice per kind
  /// of thing: "plenty of water" replaces "little water").
  static Future<void> setTapped(String chatId, List<String> choices) async {
    final now = _raw();
    final entry = now[chatId] ?? {'h': 0, 't': const <String>[]};
    final kept = <String>[];
    for (final c in choices) {
      final kind = QuickThings.kindOf(c);
      if (kind == null || kept.contains(c)) continue;
      kept.removeWhere((x) => QuickThings.kindOf(x) == kind);
      kept.add(c);
    }
    if (kept.isEmpty) {
      entry.remove('u');
    } else {
      entry['u'] = kept;
    }
    now[chatId] = entry;
    await _write(now);
  }

  /// Adds one tapped [choice] for [chatId], in place of another of its kind.
  static Future<void> tap(String chatId, String choice) =>
      setTapped(chatId, [...tapped(chatId), choice]);

  /// Takes a tapped [choice] off [chatId].
  static Future<void> untap(String chatId, String choice) => setTapped(chatId, [
    for (final c in tapped(chatId))
      if (c != choice) c,
  ]);

  /// What counts for the patterns in each entry: what the model read and
  /// what was tapped.
  /// What the user took off the entry on its receipt ([EntryCorrections])
  /// is left out of what the model read; what they tapped stays.
  static Map<String, List<Thing>> forPatterns() {
    final removed = EntryCorrections.allRemovedThings();
    return {
      for (final e in _raw().entries)
        e.key: {
          if (e.value['t'] case final List t)
            for (final s in t)
              if (s is String)
                if (Thing.decode(s) case final thing?
                    when !(removed[e.key]?.contains(thing.key) ?? false))
                  thing,
          if (e.value['u'] case final List u)
            ...QuickThings.thingsOf([
              for (final c in u)
                if (c is String) c,
            ]),
        }.toList(),
    };
  }

  /// The raw record of [chatId] (what the model read and what was tapped),
  /// for undo on the receipt.
  static Map<String, Object?>? rawOf(String chatId) => _raw()[chatId];

  /// Puts back what [rawOf] gave for [chatId]: only the taps, as the
  /// model may have read the entry since.
  static Future<void> restoreTaps(String chatId, Map<String, Object?>? raw) =>
      setTapped(chatId, [
        for (final c in (raw?['u'] as List?) ?? const [])
          if (c is String) c,
      ]);

  /// Puts back all of what [rawOf] gave for [chatId].
  static Future<void> restore(String chatId, Map<String, Object?>? raw) async {
    final now = _raw();
    if (raw == null) {
      if (now.remove(chatId) == null) return;
    } else {
      now[chatId] = raw;
    }
    await _write(now);
  }

  /// Leaves out entries that no longer exist.
  static Future<void> prune(Set<String> ids) async {
    final now = _raw();
    final before = now.length;
    now.removeWhere((id, _) => !ids.contains(id));
    if (now.length == before) return;
    await _write(now);
  }

  /// A fingerprint of [text] that stays the same between runs (FNV-1a).
  static int fingerprint(String text) {
    var h = 0x811c9dc5;
    for (final c in text.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h;
  }
}

/// Reads an entry for everything in it that may matter for a pattern,
/// with the on-device model when it is installed: foods, places, a busy
/// week, people, the weather. Nothing leaves the phone. What the model
/// writes is checked strictly: a thing must be in the entry's own words,
/// must not be a symptom, and said-not-done things are left out.
class ThingReader {
  ThingReader(this._engine);

  final LlmEngine? Function() _engine;

  /// At most this many things from one entry.
  static const int maxPerEntry = 8;

  bool get hasModel => _engine() != null;

  static const Map<String, dynamic> schema = {
    'type': 'object',
    'properties': {
      'things': {
        'type': 'array',
        'maxItems': 12,
        'items': {
          'type': 'object',
          'properties': {
            'name': {'type': 'string'},
            'category': {
              'type': 'string',
              'enum': [
                'food',
                'place',
                'activity',
                'weather',
                'stress',
                'social',
                'screen',
                'sleep',
                'body',
                'other',
              ],
            },
            'negated': {'type': 'boolean'},
          },
          'required': ['name', 'category', 'negated'],
        },
      },
    },
    'required': ['things'],
  };

  static String system(String languageCode) {
    final language = languageCode == 'nl' ? 'Dutch' : 'English';
    return 'You read one entry of a personal journal and list the things in '
        'it that someone might want to compare with how they feel later: '
        'food and drink, places, activities, weather, stress or work, '
        'people and social events, screens, sleep habits, and things done '
        'to the body (a sauna, a massage). '
        'Do NOT list symptoms, complaints, feelings of being unwell, '
        'illnesses, body parts or medicines. '
        'Each "name" is 1 to 3 lowercase words in $language, as short as '
        'possible, using the entry\'s own words ("coffee", "office", '
        '"late night", "argument"). '
        'Set "negated" to true when the entry says it did not happen ("no '
        'coffee", "skipped the gym", "geen alcohol"). '
        'List at most 8. If there is nothing, return an empty list.';
  }

  /// The things in [text] by the model, checked; null when there is no
  /// model or it failed (the built-in words are used then).
  Future<List<Thing>?> read(String text, {String languageCode = 'en'}) async {
    final engine = _engine();
    if (engine == null || text.trim().isEmpty) return null;
    try {
      final json = await Timings.measure(
        TimingKind.things,
        () => engine.json(
          system: system(languageCode),
          prompt: 'Entry: """$text"""',
          schema: schema,
        ),
      );
      return checked(json, text);
    } on LlmException catch (e) {
      debugPrint('Thing reading fell back to the word list: $e');
      return null;
    } catch (e) {
      debugPrint('Thing reading failed: $e');
      return null;
    }
  }

  static final RegExp _name = RegExp(
    r"^[\p{L}][\p{L} '\-]{1,29}$",
    unicode: true,
  );

  /// What the model wrote, kept only where it holds: a short name, a known
  /// category, not negated, found in the entry's words, not a symptom and
  /// not a short night (counted on its own). Known names are merged into
  /// the app's own keys ("koffie" → "coffee").
  static List<Thing> checked(Map<String, dynamic> json, String text) {
    final list = json['things'];
    if (list is! List) return const [];
    final words = TextUtils.normalize(text);
    final wordSet = words.split(' ').toSet();
    final builtIn = {for (final t in BuiltInThings.inText(text)) t.key};
    final out = <Thing>[];
    for (final item in list) {
      if (item is! Map) continue;
      final name = item['name'], cat = item['category'];
      final negated = item['negated'];
      if (name is! String || cat is! String) continue;
      if (negated == true) continue;
      final n = TextUtils.normalize(name);
      if (!_name.hasMatch(n) || n.split(' ').length > 3) continue;
      final category = ThingCategory.fromId(cat);
      if (category == null) continue;
      // Symptoms are complaints, counted on their own.
      if (TextUtils.isSymptomWords(n)) continue;
      if (DayTable.shortSleepWords.hasMatch(n)) continue;
      final known = BuiltInThings.keyOf(n);
      Thing? thing;
      if (known != null) {
        // A known thing counts only when the words say it (and not "no").
        if (builtIn.contains(known)) {
          thing = Thing(known, BuiltInThings.categoryOf(known) ?? category);
        }
      } else if (_inWords(n, wordSet)) {
        thing = Thing(n, category);
      }
      if (thing == null || out.contains(thing)) continue;
      out.add(thing);
      if (out.length >= maxPerEntry) break;
    }
    return out;
  }

  /// Every word of [name] (or its first 4 letters, for "argued" →
  /// "argument") is in the entry.
  static bool _inWords(String name, Set<String> words) {
    for (final w in name.split(' ')) {
      if (w.length < 3) continue;
      final stem = w.length > 4 ? w.substring(0, 4) : w;
      if (!words.any((x) => x == w || x.startsWith(stem))) return false;
    }
    return true;
  }

  /// Everyday words that say nothing about what someone did or had.
  static const _everyday = {
    'today',
    'yesterday',
    'tonight',
    'morning',
    'afternoon',
    'evening',
    'night',
    'week',
    'weekend',
    'again',
    'still',
    'really',
    'quite',
    'pretty',
    'very',
    'little',
    'feel',
    'feels',
    'felt',
    'feeling',
    'better',
    'worse',
    'good',
    'okay',
    'fine',
    'bad',
    'woke',
    'started',
    'start',
    'came',
    'went',
    'since',
    'after',
    'before',
    'during',
    'about',
    'around',
    'later',
    'earlier',
    'almost',
    'whole',
    'some',
    'something',
    'thing',
    'things',
    'bit',
    'much',
    'more',
    'less',
    'normal',
    'usual',
    'same',
    'back',
    'gone',
    'over',
    'worst',
    'best',
    'mild',
    'severe',
    'slight',
    'hurt',
    'hurts',
    'hurting',
    'sore',
    'pain',
    'painful',
    'hours',
    'hour',
    'minutes',
    'once',
    'twice',
    'times',
    'vandaag',
    'gisteren',
    'vanavond',
    'ochtend',
    'middag',
    'avond',
    'nacht',
    'weer',
    'nog',
    'echt',
    'heel',
    'erg',
    'beetje',
    'voel',
    'voelde',
    'voelt',
    'beter',
    'slechter',
    'goed',
    'slecht',
    'wakker',
    'begon',
    'sinds',
    'daarna',
    'ervoor',
    'tijdens',
    'eerder',
    'bijna',
    'hele',
    'iets',
    'veel',
    'minder',
    'meer',
    'normaal',
    'zelfde',
    'terug',
    'licht',
    'hevig',
    'pijn',
    'uren',
    'minuten',
    'keer',
    'keren',
    'gehad',
    'hebben',
    'heb',
    'had',
  };

  /// The words of [text] the built-in list doesn't place and that are not
  /// symptoms or everyday words: what only a model can read.
  static Set<String> unplaced(String text) {
    var rest = TextUtils.normalize(text.toLowerCase().replaceAll('’', "'"));
    for (final (_, _, words) in BuiltInThings.all) {
      rest = rest.replaceAll(words, ' ');
    }
    return {
      for (final w in TextUtils.keywords(rest))
        if (w.length >= 4 &&
            !w.contains(RegExp(r'\d')) &&
            !_everyday.contains(w) &&
            !TextUtils.isSymptomWords(w))
          w,
    };
  }

  /// Whether the model has anything to add to the built-in list for an
  /// entry: words the list can't place (two, or one when it found
  /// nothing). "Headache 6/10 after two coffees" has none, so the model
  /// isn't asked; "pad thai, then a long walk by the harbour" has.
  static bool needsModel(String text) {
    final left = unplaced(text).length;
    return left >= 2 || (left == 1 && BuiltInThings.inText(text).isEmpty);
  }

  /// Reads [chat] (its words [text]) and keeps what the model found.
  Future<void> readEntry(
    Chat chat,
    String text, {
    String languageCode = 'en',
  }) async {
    if (!ComplaintCounts.isJournalEntry(chat)) return;
    final found = await read(text, languageCode: languageCode);
    if (found == null) return;
    await EntryThings.save(chat.id, EntryThings.fingerprint(text), found);
  }

  bool _busy = false;

  /// Reads older entries the model has not read yet (or that changed),
  /// newest first, [max] at a time with a pause between, so the phone
  /// stays quick. Stopped and started again, it carries on where it was.
  /// The number read.
  Future<int> backfill(
    List<Chat> chats,
    String Function(Chat) textOf, {
    int max = 20,
    Duration pause = const Duration(milliseconds: 300),
    String languageCode = 'en',
  }) async {
    if (_busy || !hasModel) return 0;
    _busy = true;
    var done = 0;
    try {
      await EntryThings.prune({for (final c in chats) c.id});
      final stored = EntryThings.all();
      final todo = [
        for (final c in chats)
          if (ComplaintCounts.isJournalEntry(c))
            if (textOf(c) case final text when text.trim().isNotEmpty)
              if (stored[c.id]?.hash != EntryThings.fingerprint(text))
                if (needsModel(text)) c,
      ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      for (final c in todo.take(max)) {
        if (!hasModel) break;
        final text = textOf(c);
        final found = await read(text, languageCode: languageCode);
        if (found == null) break;
        await EntryThings.save(c.id, EntryThings.fingerprint(text), found);
        done++;
        if (pause > Duration.zero) await Future<void>.delayed(pause);
      }
    } finally {
      _busy = false;
    }
    return done;
  }
}
