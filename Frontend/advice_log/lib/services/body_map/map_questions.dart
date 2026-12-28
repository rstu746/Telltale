import 'dart:math' as math;

import 'package:advice_log/models/health_domain.dart';
import 'package:advice_log/models/topic.dart';
import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/body_map/body_mesh.dart';
import 'package:advice_log/services/body_map/body_view.dart';
import 'package:advice_log/services/complaint_counts.dart';
import 'package:advice_log/services/tag_labels.dart';

/// How a "where is it?" question opens the map.
class MapSetup {
  const MapSetup({
    this.zone,
    this.side,
    this.yaw = 0,
    this.wholeBody = false,
    this.allOver,
    this.layer = BodyLayer.muscles,
  });

  /// What the map shows first: the organs for a belly, else the muscles.
  final BodyLayer layer;

  /// The close-up to start on; null: the whole figure.
  final BodyZone? zone;
  final String? side;

  /// How the figure is turned at the start (0 front, π back).
  final double yaw;

  /// Whether the whole figure can be reached.
  final bool wholeBody;

  /// The "All over" answer kept as a chip under the map.
  final String? allOver;
}

/// The "where" questions answered on the head and body map instead of
/// with chips, what the marks answer, and for a pain or injury without a
/// body part, which complaint the marked place makes it.
class MapQuestions {
  const MapQuestions._();

  static const String painWhere = 'pain_where';

  static const Set<String> _onMap = {
    'headache_where',
    'joint_side',
    'back_where',
    'neck_where',
    'belly_where',
    painWhere,
  };

  /// Whether question [id] is answered on the map.
  static bool uses(String? id) => _onMap.contains(id);

  /// The body parts a pain can be placed on, as answers to [painWhere].
  static const List<String> parts = [
    'head',
    'neck',
    'shoulder',
    'arm',
    'elbow',
    'wrist',
    'hand',
    'finger',
    'chest',
    'belly',
    'back',
    'lower_back',
    'hip',
    'groin',
    'thigh',
    'hamstring',
    'knee',
    'shin',
    'calf',
    'ankle',
    'foot',
    'heel',
    'achilles',
  ];

  /// The answer id of part [part]: "part_knee".
  static String partAnswer(String part) => 'part_$part';

  /// The part of a complaint key ("body:knee" -> knee) to the close-up
  /// that shows it.
  static const Map<String, String> _zoneOfPart = {
    'knee': 'knee',
    'hip': 'pelvis',
    'neck': 'neck',
    'leg': '',
    'joint': '',
    'ankle': 'foot',
    'foot': 'foot',
    'heel': 'foot',
    'achilles': 'foot',
    'wrist': 'hand',
    'hand': 'hand',
    'finger': 'hand',
    'elbow': 'arm',
    'arm': 'arm',
    'shoulder': 'shoulder',
    'thigh': 'thigh',
    'hamstring': 'thigh',
    'shin': 'lower_leg',
    'calf': 'lower_leg',
  };

  /// Parts seen best from behind.
  static const Set<String> _fromBehind = {
    'heel',
    'achilles',
    'hamstring',
    'calf',
  };

  static MapSetup setupFor(String id, Topic topic) {
    switch (id) {
      case 'headache_where':
        return const MapSetup(zone: BodyZone.head, allOver: 'all_over');
      case 'back_where':
        return const MapSetup(zone: BodyZone.back, yaw: math.pi);
      case 'neck_where':
        return const MapSetup(zone: BodyZone.neck);
      case 'belly_where':
        return const MapSetup(
          zone: BodyZone.abdomen,
          allOver: 'belly_all_over',
          layer: BodyLayer.organs,
        );
      case 'joint_side':
        final key = ComplaintCounts.keyOf(topic);
        final part = key.startsWith('body:')
            ? key.substring('body:'.length)
            : '';
        final zone = BodyZone.byId(_zoneOfPart[part] ?? '');
        return MapSetup(
          zone: zone,
          yaw: _fromBehind.contains(part) ? math.pi : 0,
          // A joint or a leg without more: from the whole figure.
          wholeBody: zone == null,
        );
      default:
        return const MapSetup(wholeBody: true);
    }
  }

  /// What [marks] answer to question [id]: the side, the area, the part.
  static String? answerFor(String id, List<BodyMark> marks) {
    if (marks.isEmpty) return null;
    switch (id) {
      case 'joint_side':
        return BodySpots.sideAnswer(marks);
      case 'neck_where':
        return _neckAnswer(marks);
      case painWhere:
        final part = BodySpots.partOf(marks);
        return part == null ? null : partAnswer(part);
      default:
        final areas = [
          for (final m in marks)
            if (BodySpots.words(m).area case final a?) a,
        ];
        // Several places in the belly: all over.
        if (id == 'belly_where' &&
            {for (final a in areas) a}.where(_bellyAreas.contains).length > 1) {
          return 'belly_all_over';
        }
        final first = areas.firstOrNull;
        if (first == null) return null;
        return switch (id) {
          'back_where' when !_backAreas.contains(first) => 'middle_back',
          'belly_where' when !_bellyAreas.contains(first) => 'belly_all_over',
          'headache_where' when !_headAreas.contains(first) => 'all_over',
          _ => first,
        };
    }
  }

  /// The front, a side or the back of the neck; left and right: both.
  static String? _neckAnswer(List<BodyMark> marks) {
    final answers = <String>[];
    for (final m in marks) {
      final w = BodySpots.words(m);
      if (w.part != 'neck') continue;
      answers.add(switch (w.main.$1) {
        'map.head.neck_front' => 'neck_front',
        'map.head.neck_front_side' || 'map.head.neck_side'
            when m.side == 'left' || m.side == 'right' =>
          m.side,
        _ => 'neck_back',
      });
    }
    if (answers.contains('left') && answers.contains('right')) {
      return 'both_sides';
    }
    return answers.firstOrNull;
  }

  static const _backAreas = {
    'lower_back',
    'middle_back',
    'upper_back',
    'up_to_neck',
  };
  static const _bellyAreas = {'upper_belly', 'lower_belly', 'navel'};
  static const _headAreas = {
    'front',
    'temples',
    'back_head',
    'behind_eyes',
    'top_head',
    'head_neck',
  };

  static const Map<String, String> _english = {
    'neck': 'Neck',
    'shoulder': 'Shoulder',
    'arm': 'Arm',
    'elbow': 'Elbow',
    'wrist': 'Wrist',
    'hand': 'Hand',
    'finger': 'Finger',
    'back': 'Back',
    'lower_back': 'Lower back',
    'hip': 'Hip',
    'groin': 'Groin',
    'thigh': 'Thigh',
    'hamstring': 'Hamstring',
    'knee': 'Knee',
    'shin': 'Shin',
    'calf': 'Calf',
    'ankle': 'Ankle',
    'foot': 'Foot',
    'heel': 'Heel',
    'achilles': 'Achilles',
  };

  /// Whether [t] is a pain or an injury that names no body part: "Pain",
  /// "Injury".
  static bool isUnplaced(Topic t) {
    final key = ComplaintCounts.keyOf(t);
    return key == 'body:${HealthDomain.pain.id}' ||
        key == 'body:${HealthDomain.injury.id}';
  }

  /// The complaint a pain or injury without a body part becomes once
  /// [marks] say where: "Pain" on the knee is "Knee pain", on the head a
  /// headache, on the belly a stomach ache. Null when it stays as it is:
  /// the chest (the alarm flow is not touched), and an injury to the head
  /// or the belly (never turned into a headache or a stomach ache).
  static Topic? refined(Topic t, List<BodyMark> marks, String languageCode) {
    if (!isUnplaced(t)) return null;
    final part = BodySpots.partOf(marks);
    if (part == null || part == 'chest') return null;
    final injury = t.domain == HealthDomain.injury;
    switch (part) {
      case 'head':
        return injury
            ? null
            : Topic(
                HealthDomain.headache,
                TagLabels.localize('Headache', languageCode),
              );
      case 'belly':
        return injury
            ? null
            : Topic(
                HealthDomain.digestive,
                TagLabels.localize('Stomach ache', languageCode),
              );
    }
    final english = _english[part];
    if (english == null) return null;
    return Topic(
      t.domain,
      TagLabels.localize(
        '$english ${injury ? 'injury' : 'pain'}',
        languageCode,
      ),
    );
  }

  /// The questions about the refined complaint [t] the marks already
  /// answer: (question, answer). "Which side?" for a knee, "where in your
  /// back?" for the back, "where is it?" for a headache.
  static List<(String, String)> implied(Topic t, List<BodyMark> marks) {
    final key = ComplaintCounts.keyOf(t);
    String? a(String id) => answerFor(id, marks);
    final out = <(String, String)>[];
    void add(String id) {
      if (a(id) case final v?) out.add((id, v));
    }

    if (key == 'headache') add('headache_where');
    if (key == 'digestive') add('belly_where');
    if (key == 'body:back') add('back_where');
    if (key == 'body:neck') add('neck_where');
    if (key.startsWith('body:') && key != 'body:back' && key != 'body:neck') {
      add('joint_side');
    }
    return out;
  }
}
