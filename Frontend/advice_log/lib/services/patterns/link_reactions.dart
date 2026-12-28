import 'dart:convert';

import 'package:advice_log/services/database.dart';
import 'package:advice_log/services/patterns/pattern_reader.dart';
import 'package:clock/clock.dart';

/// What the user said about a noticed link.
enum LinkReaction {
  /// "Sounds right": the report says the patient recognises it.
  right,

  /// "Not sure": nothing changes.
  unsure,

  /// "Doesn't fit me": the complaint and the thing are never shown
  /// together again (until "Show again").
  hidden;

  static LinkReaction? fromId(Object? id) =>
      values.where((r) => r.name == id).firstOrNull;
}

/// The user's reactions to noticed links, by complaint and thing
/// ([SpottedLink.id]), kept with the journal (encrypted, backed up, wiped
/// with the data). A hidden pair keeps the sentence it had, for the
/// "Hidden links" list.
abstract final class LinkReactions {
  static const String key = 'patternReactions';

  static Map<String, ({LinkReaction reaction, String observation, int at})>
  all() {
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
          if (LinkReaction.fromId((e.value as Map)['r']) case final r?)
            '${e.key}': (
              reaction: r,
              observation: '${(e.value as Map)['o'] ?? ''}',
              at: (e.value as Map)['at'] is int
                  ? (e.value as Map)['at'] as int
                  : 0,
            ),
    };
  }

  static LinkReaction? of(String linkId) => all()[linkId]?.reaction;

  static bool isHidden(String linkId) => of(linkId) == LinkReaction.hidden;

  /// The ids of the pairs the user said don't fit.
  static Set<String> hiddenIds() => {
    for (final e in all().entries)
      if (e.value.reaction == LinkReaction.hidden) e.key,
  };

  /// The hidden links, newest first, with the sentence they had.
  static List<({String id, String observation})> hidden() {
    final list = [
      for (final e in all().entries)
        if (e.value.reaction == LinkReaction.hidden)
          (id: e.key, observation: e.value.observation, at: e.value.at),
    ]..sort((a, b) => b.at.compareTo(a.at));
    return [for (final h in list) (id: h.id, observation: h.observation)];
  }

  /// Keeps [reaction] to [link]; null forgets it ("Show again").
  static Future<void> set(SpottedLink link, LinkReaction? reaction) =>
      setById(link.id, reaction, observation: link.observation);

  static Future<void> setById(
    String linkId,
    LinkReaction? reaction, {
    String observation = '',
  }) async {
    final now = {
      for (final e in all().entries)
        e.key: {
          'r': e.value.reaction.name,
          'o': e.value.observation,
          'at': e.value.at,
        },
    };
    if (reaction == null) {
      now.remove(linkId);
    } else {
      now[linkId] = {
        'r': reaction.name,
        'o': observation,
        'at': clock.now().millisecondsSinceEpoch,
      };
    }
    await Database.setSetting(key, jsonEncode(now));
  }

  /// [links] without the pairs the user said don't fit.
  static List<SpottedLink> visible(List<SpottedLink> links) {
    final hidden = hiddenIds();
    if (hidden.isEmpty) return links;
    return [
      for (final l in links)
        if (!hidden.contains(l.id)) l,
    ];
  }
}
