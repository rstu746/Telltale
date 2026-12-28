import 'dart:math' as math;

import 'package:advice_log/services/body_map/body_atlas.g.dart';
import 'package:advice_log/services/body_map/body_mesh.dart';
import 'package:advice_log/services/body_map/body_view.dart';
import 'package:advice_log/services/translator.dart';

/// One place the user marked on the 3D anatomy: exactly where
/// ([point], metres; +x the person's left, +z their front), which way the
/// surface faces there ([normal]), the named structure tapped (its
/// BodyParts3D name and FMA concept), on which layer, the region of the
/// body, and which side.
class BodyMark {
  const BodyMark({
    required this.region,
    required this.side,
    required this.point,
    required this.normal,
    this.structure,
    this.concept,
    this.kind,
    this.layer = BodyLayer.muscles,
    this.area = false,
  });

  /// One of [bodyRegions]: "knee", "head", "lower_back".
  final String region;

  /// "left" or "right" (of the person).
  final String side;

  final List<double> point;
  final List<double> normal;

  /// The structure tapped: "Left vastus medialis".
  final String? structure;

  /// Its Foundational Model of Anatomy concept: "FMA22432".
  final String? concept;

  /// What the structure is, one of [bodyKinds]: "muscle", "bone"…
  final String? kind;

  /// The layer it was marked on.
  final BodyLayer layer;

  /// A wider area rather than one spot.
  final bool area;

  BodyZone get zone => BodyZone.ofRegion(region);

  /// "vastus medialis": the structure without its side.
  String? get structureName =>
      structure == null ? null : BodyStructure.plain(structure!);

  /// The mark for [hit] on [layer]. On the organs, which lie deep, the
  /// words go by the direction the person looked from ([facing]) rather
  /// than the way the organ's own surface turns.
  static BodyMark fromHit(
    BodyHit hit, {
    bool area = false,
    BodyLayer layer = BodyLayer.muscles,
    List<double>? facing,
  }) => BodyMark(
    region: hit.region,
    side: hit.point[0] >= 0 ? 'left' : 'right',
    point: [for (final v in hit.point) _round(v)],
    normal: [for (final v in facing ?? hit.normal) _round(v)],
    structure: hit.structure?.name,
    concept: hit.structure?.concept,
    kind: switch (hit.structure?.kind) {
      final k? when k < bodyKinds.length => bodyKinds[k],
      _ => null,
    },
    layer: layer,
    area: area,
  );

  static double _round(double v) => double.parse(v.toStringAsFixed(4));

  Map<String, dynamic> toJson() => {
    'r': region,
    's': side,
    'p': point,
    'n': normal,
    if (structure != null) 'st': structure,
    if (concept != null) 'f': concept,
    if (kind != null) 'k': kind,
    if (layer != BodyLayer.muscles) 'l': layer.name,
    if (area) 'a': true,
  };

  static BodyMark? fromJson(Object? json) {
    if (json is! Map) return null;
    final region = json['r'];
    final side = json['s'];
    final p = json['p'];
    final n = json['n'];
    if (region is! String ||
        !bodyRegions.contains(region) ||
        side is! String ||
        p is! List ||
        n is! List ||
        p.length != 3 ||
        n.length != 3 ||
        p.any((v) => v is! num) ||
        n.any((v) => v is! num)) {
      return null;
    }
    return BodyMark(
      region: region,
      side: side,
      point: [for (final v in p) (v as num).toDouble()],
      normal: [for (final v in n) (v as num).toDouble()],
      structure: json['st'] is String ? json['st'] as String : null,
      concept: json['f'] is String ? json['f'] as String : null,
      kind: json['k'] is String ? json['k'] as String : null,
      layer: BodyLayer.byName(json['l'] as String?) ?? BodyLayer.muscles,
      area: json['a'] == true,
    );
  }

  /// Short, for the CSV export:
  /// "knee/left@0.0712,0.4431,0.0398 Left vastus medialis FMA22432".
  String get code => [
    '$region/$side@${point.map((v) => v.toStringAsFixed(4)).join(',')}'
        '${area ? '/area' : ''}',
    ?structure,
    ?concept,
  ].join(' ');

  @override
  bool operator ==(Object other) =>
      other is BodyMark &&
      other.region == region &&
      other.side == side &&
      other.area == area &&
      other.structure == structure &&
      other.point[0] == point[0] &&
      other.point[1] == point[1] &&
      other.point[2] == point[2];

  @override
  int get hashCode =>
      Object.hash(region, side, area, structure, point[0], point[1], point[2]);
}

/// What a mark says in words: the place ("left knee", "behind the right
/// eye"), which face of it and how high, as translation keys (`map.*`).
class SpotWords {
  const SpotWords(this.main, {this.face, this.level, this.part, this.area});

  /// (key, side): side null for a key without one.
  final (String, String?) main;
  final String? face;
  final String? level;

  /// The body part for the complaint's name: "knee", "lower_back",
  /// "head", "belly", "chest".
  final String? part;

  /// The coarse answer this mark gives: a headache's "behind_eyes", a
  /// back's "lower_back", a belly's "navel".
  final String? area;
}

/// The words for marked places, from where they are on the skin and the
/// landmarks of the anatomy (eyes, kneecaps, navel…).
class BodySpots {
  const BodySpots._();

  /// A landmark of the anatomy (metres): "eye_left", "patella_right"…
  static List<double> landmark(String k) => bodyLandmarks[k]!;

  static List<double> _l(String k) => landmark(k);

  /// "left knee, inner side, just below the kneecap": the place in plain
  /// words. With [anatomy], the structure after it in brackets, for the
  /// doctor: "… (vastus medialis)".
  static String describe(BodyMark m, Translate t, {bool anatomy = false}) {
    final text = _wrap(m, t, [_main(m, t), ..._details(m, t)].join(', '));
    return anatomy ? _withName(m, text, t) : text;
  }

  static String _main(BodyMark m, Translate t) {
    final (key, side) = words(m).main;
    return t(key, args: {if (side != null) 'side': t('map.side.$side')});
  }

  static List<String> _details(BodyMark m, Translate t) {
    final w = words(m);
    return [
      if (w.face case final f? when f.isNotEmpty) t('map.face.$f'),
      if (w.level case final l? when l.isNotEmpty) t('map.level.$l'),
    ];
  }

  static String _wrap(BodyMark m, Translate t, String text) =>
      m.area ? t('map.area_of', args: {'what': text}) : text;

  static String _withName(BodyMark m, String text, Translate t) {
    final name = anatomyName(m, t);
    return name == null ? text : '$text ($name)';
  }

  /// The structure for the doctor: a muscle or an organ by its name
  /// ("vastus medialis", "stomach"); a bone as the region it is in
  /// ("temporal bone region"), never as if the bone were the cause; the
  /// parts of an eye as the eye. Null when nothing was tapped.
  static String? anatomyName(BodyMark m, Translate t) {
    final name = m.structureName;
    if (name == null || name.isEmpty) return null;
    return switch (m.kind) {
      'bone' ||
      'cartilage' ||
      'tooth' => t('map.region_of', args: {'what': name}),
      'eye_white' || 'iris' || 'pupil' => t('map.eye'),
      _ => name,
    };
  }

  /// [describe] with a capital, for a label on its own.
  static String label(BodyMark m, Translate t) => _capital(describe(m, t));

  static String _capital(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  /// The marks in words, each place once, without saying the same part
  /// twice: "left knee: just below the kneecap; inner side, just above the
  /// joint". Several parts: "left knee: …. Behind the right eye".
  static String describeAll(
    Iterable<BodyMark> marks,
    Translate t, {
    bool anatomy = false,
  }) {
    final groups = <String, List<BodyMark>>{};
    for (final m in marks) {
      groups.putIfAbsent(_main(m, t), () => []).add(m);
    }
    final out = <String>[];
    for (final MapEntry(key: main, value: ms) in groups.entries) {
      if (ms.length == 1) {
        out.add(describe(ms.single, t, anatomy: anatomy));
        continue;
      }
      final details = <String>{
        for (final m in ms)
          (() {
            final d = _details(m, t);
            var text = d.isEmpty ? t('map.level.middle') : d.join(', ');
            if (m.area) text = t('map.area_of', args: {'what': text});
            return anatomy ? _withName(m, text, t) : text;
          })(),
      };
      out.add(
        details.length == 1
            ? '$main, ${details.single}'
            : '$main: ${details.join('; ')}',
      );
    }
    if (out.length < 2) return out.join();
    return [out.first, ...out.skip(1).map(_capital)].join('. ');
  }

  static SpotWords words(BodyMark m) => switch (m.region) {
    'head' => _head(m),
    'neck' => _neck(m),
    'chest' ||
    'abdomen' ||
    'upper_back' ||
    'lower_back' ||
    'hip' ||
    'groin' ||
    'buttock' => _trunk(m),
    _ => _limb(m),
  };

  // The head ------------------------------------------------------------------

  static SpotWords _head(BodyMark m) {
    final [x, y, z] = m.point;
    final [nx, ny, nz] = m.normal;
    final eye = _l('eye_left');
    final top = _l('head_top')[1];
    final chin = _l('chin')[1];
    SpotWords w(String key, String area, {bool sided = true}) => SpotWords(
      ('map.head.$key', sided ? m.side : null),
      part: 'head',
      area: area,
    );
    final ax = x.abs();
    if (ny > 0.72 || y > top - 0.022) return w('top', 'top_head', sided: false);
    if (nz > 0.45) {
      // The face and the forehead.
      if ((y - eye[1]).abs() < 0.02) {
        if (ax < 0.011) return w('between_eyes', 'behind_eyes', sided: false);
        if (ax < eye[0].abs() + 0.024) return w('behind_eye', 'behind_eyes');
        return w('temple', 'temples');
      }
      if (y > eye[1]) {
        if (ax < 0.03) return w('forehead', 'front', sided: false);
        return ax < 0.052
            ? w('forehead_side', 'front')
            : w('temple', 'temples');
      }
      if (y < chin + 0.028) {
        return ax < 0.02 ? w('chin', 'front', sided: false) : w('jaw', 'front');
      }
      return ax < 0.015
          ? w('face', 'front', sided: false)
          : w('cheek', 'front');
    }
    if (nz < -0.45) {
      // The back of the head.
      if (y < eye[1] - 0.045) {
        return ax < 0.015
            ? w('skull_base', 'back_head', sided: false)
            : w('skull_base_side', 'back_head');
      }
      return ax < 0.015
          ? w('back_head_centre', 'back_head', sided: false)
          : w('back_head', 'back_head');
    }
    // The side of the head.
    if (z > eye[2] - 0.035 && (y - eye[1]).abs() < 0.03) {
      return w('behind_eye', 'behind_eyes');
    }
    if (z > -0.005 && y > eye[1] - 0.03) return w('temple', 'temples');
    if (z > -0.065 && y <= eye[1] - 0.005 && y > eye[1] - 0.075) {
      return w('ear', 'temples');
    }
    if (z <= -0.065) {
      return y < eye[1] - 0.045
          ? w('skull_base_side', 'back_head')
          : w('back_head', 'back_head');
    }
    if (y < chin + 0.035) return w('jaw', 'front');
    return w('side_head', 'temples');
  }

  static SpotWords _neck(BodyMark m) {
    final nz = m.normal[2];
    final ax = m.point[0].abs();
    SpotWords w(String key, {bool sided = true}) => SpotWords(
      ('map.head.$key', sided ? m.side : null),
      part: 'neck',
      area: 'head_neck',
    );
    if (nz > 0.5) {
      return ax > 0.025 ? w('neck_front_side') : w('neck_front', sided: false);
    }
    if (nz < -0.5) return ax < 0.015 ? w('neck', sided: false) : w('neck_side');
    return w('neck_side');
  }

  // The trunk -----------------------------------------------------------------

  static SpotWords _trunk(BodyMark m) {
    final [x, y, z] = m.point;
    final [nx, _, nz] = m.normal;
    final ax = x.abs();
    final side = m.side;
    SpotWords w(
      String key,
      String part, {
      bool sided = true,
      String? face,
      String? area,
    }) => SpotWords(
      ('map.torso.$key', sided ? side : null),
      face: face,
      part: part,
      area: area,
    );
    String spine() => ax < 0.012 ? 'spine' : '${side}_of_spine';
    final sideways = nx.abs() > 0.75;
    switch (m.region) {
      case 'chest':
        if (sideways) return w('ribs', 'chest');
        if (y > 1.385) {
          return ax < 0.03
              ? w('breastbone', 'chest', sided: false)
              : w('collarbone', 'chest');
        }
        return ax < 0.025
            ? w('breastbone', 'chest', sided: false)
            : w('chest_side', 'chest');
      case 'abdomen':
        final navel = _l('navel')[1];
        if (sideways) {
          return w(
            'flank',
            'belly',
            area: y > navel ? 'upper_belly' : 'lower_belly',
          );
        }
        if (z < 0) {
          return w(
            'lower_back',
            'lower_back',
            sided: false,
            face: spine(),
            area: 'lower_back',
          );
        }
        if ((y - navel).abs() < 0.035 && ax < 0.04) {
          return w('navel', 'belly', sided: false, area: 'navel');
        }
        final face = ax > 0.05 ? '${side}_side' : null;
        return y > navel
            ? w(
                'upper_belly',
                'belly',
                sided: false,
                face: face,
                area: 'upper_belly',
              )
            : w(
                'lower_belly',
                'belly',
                sided: false,
                face: face,
                area: 'lower_belly',
              );
      case 'upper_back':
        if (z > 0) return w('chest_side', 'chest');
        if (y > 1.44) {
          return w('neck_base', 'neck', sided: false, area: 'up_to_neck');
        }
        if (y > _l('scapula_low')[1]) {
          return ax < 0.045
              ? w('between_blades', 'back', sided: false, area: 'upper_back')
              : w('blade', 'back', area: 'upper_back');
        }
        return w(
          'mid_back',
          'back',
          sided: false,
          face: sideways ? '${side}_side' : spine(),
          area: 'middle_back',
        );
      case 'lower_back':
        return w(
          'lower_back',
          'lower_back',
          sided: false,
          face: sideways ? '${side}_side' : spine(),
          area: 'lower_back',
        );
      case 'buttock':
        if (ax < 0.015 && y > 0.86) {
          return w('tailbone', 'lower_back', sided: false, area: 'lower_back');
        }
        return w('buttock', 'hip', area: 'lower_back');
      case 'hip':
        return w('hip', 'hip');
      case 'groin':
        if (nz < -0.3) return w('buttock', 'hip', area: 'lower_back');
        return ax < 0.02
            ? w('pubic', 'groin', sided: false, area: 'lower_belly')
            : w('groin', 'groin', area: 'lower_belly');
    }
    return w(m.region, m.region);
  }

  // Arms and legs -------------------------------------------------------------

  /// Which face of a limb the normal points to: front, back, inner (to
  /// the body's middle), outer.
  static String _face(BodyMark m) {
    final [nx, _, nz] = m.normal;
    final out = m.side == 'left' ? nx : -nx;
    if (nz.abs() >= out.abs() * 0.9) return nz >= 0 ? 'front' : 'back';
    return out > 0 ? 'outer' : 'inner';
  }

  static double _third(BodyMark m) {
    final b = bodyRegionBoxes['${m.region}/${m.side}'];
    if (b == null) return 0.5;
    return ((m.point[1] - b[1]) / (b[4] - b[1])).clamp(0.0, 1.0);
  }

  static SpotWords _limb(BodyMark m) {
    final y = m.point[1];
    final [_, ny, nz] = m.normal;
    final face = _face(m);
    SpotWords w(String part, {String? key, String? face, String? level}) =>
        SpotWords(
          ('map.part.${key ?? part}', m.side),
          face: face,
          level: level,
          part: part,
          area: m.side,
        );
    String thirds(double f, {String low = 'lower'}) => f > 0.66
        ? 'upper'
        : f > 0.33
        ? 'middle'
        : low;
    switch (m.region) {
      case 'shoulder':
        if (ny > 0.6) return w('shoulder', face: 'top');
        if (face == 'inner' && ny < -0.2) {
          return w('shoulder', key: 'armpit');
        }
        return w('shoulder', face: face);
      case 'upper_arm':
        return w('arm', key: 'upper_arm', face: face);
      case 'elbow':
        return w('elbow', face: face == 'back' ? 'point' : face);
      case 'forearm':
        return w('arm', key: 'forearm', face: face);
      case 'wrist':
        return w('wrist', face: _handFace(face));
      case 'hand':
        if (y < _l('knuckles')[1] - 0.015) {
          return w('finger', key: 'fingers', face: _handFace(face));
        }
        return w('hand', face: _handFace(face));
      case 'thigh':
        final level = thirds(_third(m), low: 'above_knee');
        if (face == 'back') {
          return w('hamstring', key: 'thigh', face: 'back', level: level);
        }
        return w('thigh', face: face, level: level);
      case 'knee':
        final pat = _l('patella_${m.side}')[1];
        final back = face == 'back';
        final joint = _l('knee_joint_${m.side}')[1];
        final sideways = face == 'inner' || face == 'outer';
        final level = sideways
            // From the side: by the joint line, not the kneecap.
            ? (y > joint + 0.012
                  ? 'above_joint'
                  : y > joint - 0.012
                  ? 'joint'
                  : 'below_joint')
            : y > pat + 0.028
            ? (back ? 'above_hollow' : 'above_kneecap')
            : y > pat - 0.022
            ? (back ? 'hollow' : 'kneecap')
            : (back ? 'below_hollow' : 'below_kneecap');
        return w(
          'knee',
          face: face == 'front' || face == 'back' ? null : face,
          level: level,
        );
      case 'lower_leg':
        final level = thirds(_third(m));
        if (face == 'back') return w('calf', level: level);
        if (face == 'front') return w('shin', level: level);
        // From the side: the front half is the shin, the back the calf.
        return nz >= -0.1
            ? w('shin', face: face, level: level)
            : w('calf', face: face, level: level);
      case 'ankle':
        if (face == 'back') return w('achilles');
        final bone = face == 'inner'
            ? _l('malleolus_medial')[1]
            : _l('malleolus_lateral')[1];
        if ((face == 'inner' || face == 'outer') && (y - bone).abs() < 0.02) {
          return w('ankle', face: face, level: 'ankle_bone');
        }
        return w('ankle', face: face);
      case 'foot':
        if (ny < -0.55) return w('foot', face: 'sole');
        if (m.point[2] < _l('heel_back')[2] + 0.045) return w('heel');
        if (m.point[2] > _l('toes')[2] - 0.005) return w('foot', key: 'toes');
        if (ny > 0.45) return w('foot', face: 'top');
        if (face == 'inner') return w('foot', face: 'inner', level: 'arch');
        return w('foot', face: face);
    }
    return w(m.region, face: face);
  }

  /// The hand turned palm forward: front is the palm, outer the thumb.
  static String _handFace(String face) => switch (face) {
    'front' => 'palm',
    'outer' => 'thumb',
    'inner' => 'little',
    _ => 'back',
  };

  /// The part a set of marks names, for a complaint without one: the
  /// first mark's.
  static String? partOf(List<BodyMark> marks) =>
      marks.isEmpty ? null : words(marks.first).part;

  /// "Which side?": left, right, both.
  static String? sideAnswer(List<BodyMark> marks) {
    final sides = {for (final m in marks) m.side};
    if (sides.isEmpty) return null;
    return sides.length > 1 ? 'both_sides' : sides.single;
  }
}

/// How a set of marks is best shown: the close-up of the first mark's
/// part, turned to face the marks.
class BodyMarkView {
  const BodyMarkView._();

  /// The marks shown with the first: the same part and side.
  static List<BodyMark> group(List<BodyMark> marks) {
    if (marks.isEmpty) return const [];
    final z = marks.first.zone;
    final side = marks.first.side;
    return [
      for (final m in marks)
        if (m.zone.id == z.id && (!z.sided || m.side == side)) m,
    ];
  }

  /// [marks] by part: each list is drawn as one picture.
  static List<List<BodyMark>> groups(List<BodyMark> marks) {
    final out = <List<BodyMark>>[];
    var rest = marks;
    while (rest.isNotEmpty) {
      final g = group(rest);
      out.add(g);
      rest = [
        for (final m in rest)
          if (!g.contains(m)) m,
      ];
    }
    return out;
  }

  static BodyCamera cameraFor(List<BodyMark> marks) {
    final shown = group(marks);
    if (shown.isEmpty) return BodyCamera.whole();
    final z = shown.first.zone;
    var nx = 0.0, ny = 0.0, nz = 0.0;
    for (final m in shown) {
      nx += m.normal[0];
      ny += m.normal[1];
      nz += m.normal[2];
    }
    final len = math.sqrt(nx * nx + ny * ny + nz * nz);
    final yaw = len < 1e-6 ? 0.0 : BodyCamera.yawFacing(nx, nz);
    final pitch = len < 1e-6
        ? 0.0
        : (math.asin(ny / len) * 0.6).clamp(-0.5, 0.5);
    return BodyCamera.of(
      z,
      z.sided ? shown.first.side : null,
      yaw: yaw,
      pitch: pitch,
    );
  }

  /// The other limb, left out of the picture of [marks].
  static (Set<int>, String?) hiddenFor(List<BodyMark> marks) {
    final shown = group(marks);
    if (shown.isEmpty) return (const {}, null);
    final z = shown.first.zone;
    if (!z.sided) return (const {}, null);
    return (z.hiddenLimb(), shown.first.side == 'left' ? 'right' : 'left');
  }
}
