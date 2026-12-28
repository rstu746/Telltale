import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:advice_log/services/body_map/body_atlas.g.dart';
import 'package:advice_log/services/body_map/body_mesh.dart';

/// A part of the body the map zooms in on: the regions it frames, the
/// regions drawn around them, and whether there is a left and a right one.
class BodyZone {
  const BodyZone(
    this.id,
    this.regions, {
    this.context = const [],
    this.sided = false,
    this.fromBehind = false,
  });

  final String id;

  /// The regions of skin.bin this close-up frames.
  final List<String> regions;

  /// Regions drawn around them, so the part is not cut out too tightly.
  final List<String> context;

  final bool sided;

  /// Best seen from behind (the back).
  final bool fromBehind;

  static const head = BodyZone('head', ['head'], context: ['neck']);
  static const neck = BodyZone(
    'neck',
    ['neck'],
    context: ['head', 'shoulder', 'upper_back', 'chest'],
  );
  static const shoulder = BodyZone(
    'shoulder',
    ['shoulder'],
    context: ['upper_arm', 'chest', 'upper_back', 'neck'],
    sided: true,
  );
  static const arm = BodyZone(
    'arm',
    ['upper_arm', 'elbow', 'forearm'],
    context: ['shoulder', 'wrist'],
    sided: true,
  );
  static const hand = BodyZone(
    'hand',
    ['wrist', 'hand'],
    context: ['forearm'],
    sided: true,
  );
  static const chest = BodyZone(
    'chest',
    ['chest'],
    context: ['abdomen', 'shoulder', 'neck', 'upper_back'],
  );
  static const abdomen = BodyZone(
    'abdomen',
    ['abdomen'],
    context: ['chest', 'groin', 'hip', 'lower_back'],
  );
  static const upperBack = BodyZone(
    'upper_back',
    ['upper_back'],
    context: ['lower_back', 'shoulder', 'neck', 'chest'],
    fromBehind: true,
  );
  static const lowerBack = BodyZone(
    'lower_back',
    ['lower_back'],
    context: ['upper_back', 'buttock', 'abdomen', 'hip'],
    fromBehind: true,
  );
  static const back = BodyZone(
    'back',
    ['upper_back', 'lower_back'],
    context: ['neck', 'shoulder', 'buttock', 'chest', 'abdomen', 'hip'],
    fromBehind: true,
  );
  static const pelvis = BodyZone(
    'pelvis',
    ['hip', 'groin', 'buttock'],
    context: ['abdomen', 'thigh', 'lower_back'],
  );
  static const thigh = BodyZone(
    'thigh',
    ['thigh'],
    context: ['knee', 'hip', 'groin', 'buttock'],
    sided: true,
  );
  static const knee = BodyZone(
    'knee',
    ['knee'],
    context: ['thigh', 'lower_leg'],
    sided: true,
  );
  static const lowerLeg = BodyZone(
    'lower_leg',
    ['lower_leg'],
    context: ['knee', 'ankle'],
    sided: true,
  );
  static const foot = BodyZone(
    'foot',
    ['ankle', 'foot'],
    context: ['lower_leg'],
    sided: true,
  );

  /// The parts the whole figure can be tapped on.
  static const List<BodyZone> all = [
    head,
    neck,
    shoulder,
    arm,
    hand,
    chest,
    abdomen,
    upperBack,
    lowerBack,
    pelvis,
    thigh,
    knee,
    lowerLeg,
    foot,
  ];

  static BodyZone? byId(String id) =>
      [...all, back].where((z) => z.id == id).firstOrNull;

  /// The close-up a region of skin belongs to.
  static BodyZone ofRegion(String region) =>
      all.firstWhere((z) => z.regions.contains(region), orElse: () => head);

  /// What this close-up frames, for [side] (null: both sides): min x, y,
  /// z, max x, y, z.
  List<double> box(String? side) {
    final s = sided ? (side ?? 'both') : 'both';
    List<double>? out;
    for (final r in regions) {
      final b = bodyRegionBoxes['$r/$s'];
      if (b == null) continue;
      out = out == null
          ? [...b]
          : [
              for (var i = 0; i < 3; i++) math.min(out[i], b[i]),
              for (var i = 3; i < 6; i++) math.max(out[i], b[i]),
            ];
    }
    return out ?? const [-0.3, 0, -0.15, 0.3, 1.72, 0.15];
  }

  /// The middle of [box].
  List<double> centre(String? side) {
    final b = box(side);
    return [for (var i = 0; i < 3; i++) (b[i] + b[i + 3]) / 2];
  }

  static const List<String> _leg = [
    'thigh',
    'knee',
    'lower_leg',
    'ankle',
    'foot',
  ];
  static const List<String> _arm = [
    'upper_arm',
    'elbow',
    'forearm',
    'wrist',
    'hand',
  ];

  /// The other limb, left out of the close-up of one side so that its
  /// inner side can be seen: regions (indices into [bodyRegions]).
  Set<int> hiddenLimb() {
    if (!sided || id == 'shoulder') return const {};
    final limb = regions.any(_leg.contains) ? _leg : _arm;
    return {for (final r in limb) bodyRegions.indexOf(r)};
  }

  /// Every region of this close-up, as indices.
  Set<int> regionIndices() => {for (final r in regions) bodyRegions.indexOf(r)};
}

/// How the figure is seen: turned [yaw] (0: from the front; π/2: the
/// person's right side towards the viewer), tilted [pitch] (+: from
/// above), and which part of it ([target], [width] by [height] metres)
/// fills the view.
class BodyCamera {
  const BodyCamera({
    required this.yaw,
    this.pitch = 0,
    required this.target,
    required this.width,
    required this.height,
  });

  final double yaw;
  final double pitch;
  final List<double> target;
  final double width;
  final double height;

  /// The whole figure.
  static BodyCamera whole({double yaw = 0}) => BodyCamera(
    yaw: yaw,
    target: const [0, 0.86, 0],
    width: 0.72,
    height: 1.80,
  );

  /// A close-up of [zone] ([side] for a sided one).
  static BodyCamera of(
    BodyZone zone,
    String? side, {
    required double yaw,
    double pitch = 0,
  }) {
    final b = zone.box(side);
    final dx = b[3] - b[0];
    final dy = b[4] - b[1];
    final dz = b[5] - b[2];
    // As wide as it gets when turned, so turning never leaves the frame.
    final w = math.sqrt(dx * dx + dz * dz);
    return BodyCamera(
      yaw: yaw,
      pitch: pitch,
      target: zone.centre(side),
      // Both legs or arms at once: room around them.
      width: math.max(w, 0.12) * (zone.sided && side == null ? 1.35 : 1.15),
      height: math.max(dy, 0.12) * 1.2,
    );
  }

  BodyCamera copyWith({double? yaw, double? pitch, double? zoom}) => BodyCamera(
    yaw: yaw ?? this.yaw,
    pitch: pitch ?? this.pitch,
    target: target,
    width: width / (zoom ?? 1),
    height: height / (zoom ?? 1),
  );

  static BodyCamera lerp(BodyCamera a, BodyCamera b, double t) {
    double l(double x, double y) => x + (y - x) * t;
    // The shorter way round.
    var dy = b.yaw - a.yaw;
    while (dy > math.pi) {
      dy -= 2 * math.pi;
    }
    while (dy < -math.pi) {
      dy += 2 * math.pi;
    }
    return BodyCamera(
      yaw: a.yaw + dy * t,
      pitch: l(a.pitch, b.pitch),
      target: [for (var i = 0; i < 3; i++) l(a.target[i], b.target[i])],
      width: l(a.width, b.width),
      height: l(a.height, b.height),
    );
  }

  /// The direction from the body towards the viewer, in the body's
  /// coordinates (x, z): (0, 1) from the front, (-1, 0) from the right.
  (double, double) get towardViewer => (-math.sin(yaw), math.cos(yaw));

  /// The yaw that looks straight at a place facing (nx, nz).
  static double yawFacing(double nx, double nz) => math.atan2(-nx, nz);

  @override
  bool operator ==(Object other) =>
      other is BodyCamera &&
      other.yaw == yaw &&
      other.pitch == pitch &&
      other.width == width &&
      other.height == height &&
      other.target[0] == target[0] &&
      other.target[1] == target[1] &&
      other.target[2] == target[2];

  @override
  int get hashCode =>
      Object.hash(yaw, pitch, width, height, target[0], target[1], target[2]);
}

/// The map's colours: calm and clinical, never gory. Muted rose for
/// muscle with lighter tendons, ivory bone, soft distinct pastels for the
/// organs, and a warm soft orange for what hurts (never alarm red).
class BodyPalette {
  const BodyPalette({
    required this.kinds,
    required this.warm,
    required this.mark,
    required this.ring,
    this.ambient = 0.5,
    this.ghostAlpha = 0.5,
    this.shellAlpha = 0.35,
    this.faceAlpha = 0.85,
  });

  /// One colour per [bodyKinds].
  final List<Color> kinds;
  final Color warm;
  final Color mark;
  final Color ring;
  final double ambient;
  final double ghostAlpha;

  /// How much the head's shell veils the skull under it: [faceAlpha] over
  /// the face, so no eye socket, nose cavity or jaw edge shows through
  /// (the eyes only as a soft hint), fading to [shellAlpha] over the
  /// crown, the sides and the back, where the temple, forehead and back of
  /// the head still show faintly.
  final double shellAlpha;
  final double faceAlpha;

  Color kind(String k) => kinds[bodyKinds.indexOf(k)];

  static const List<Color> _light = [
    Color(0xFFC98E82), // muscle
    Color(0xFFEBDCCD), // tendon
    Color(0xFFEFE8D8), // bone
    Color(0xFFF6F2E8), // tooth
    Color(0xFFD5E0DE), // cartilage
    Color(0xFFF4F2EE), // eye_white
    Color(0xFF6E8B8D), // iris
    Color(0xFF2E3436), // pupil
    Color(0xFFBE8C80), // liver
    Color(0xFFEBBCA6), // stomach
    Color(0xFFEDCFA2), // small_intestine
    Color(0xFFD8B994), // large_intestine
    Color(0xFFEAC8CC), // lung
    Color(0xFFD29696), // heart
    Color(0xFFC6A1AA), // kidney
    Color(0xFFE8D99F), // bladder
    Color(0xFFB79BAE), // spleen
    Color(0xFFEDD6A4), // pancreas
    Color(0xFFACC49E), // gallbladder
    Color(0xFFD7E3E6), // airway
    Color(0xFFDDC9DE), // gland
    Color(0xFFD9C4B6), // organ
    Color(0xFFC9D0CE), // ghost
    Color(0xFFDDB9A9), // ear
  ];

  static final BodyPalette light = BodyPalette(
    kinds: _light,
    warm: const Color(0xFFF2A273),
    mark: const Color(0xFFE0703F),
    ring: const Color(0xFFFFFFFF),
  );

  static final BodyPalette dark = BodyPalette(
    kinds: [
      for (final c in _light)
        Color.from(alpha: 1, red: c.r * 0.8, green: c.g * 0.8, blue: c.b * 0.8),
    ]..[bodyKinds.indexOf('ghost')] = const Color(0xFF4A5250),
    warm: const Color(0xFFE59A68),
    mark: const Color(0xFFF7A36A),
    ring: const Color(0xFF1C1816),
    ambient: 0.42,
    ghostAlpha: 0.45,
  );

  static BodyPalette of(Brightness b) => b == Brightness.dark ? dark : light;
}

/// Where a tap landed: the structure, the exact point on it.
class BodyHit {
  const BodyHit({
    required this.triangle,
    required this.point,
    required this.normal,
    required this.region,
    required this.structure,
    required this.depth,
  });

  /// Index of the triangle in its chunk.
  final int triangle;
  final List<double> point;
  final List<double> normal;
  final String region;

  /// The named structure tapped (null on the outline).
  final BodyStructure? structure;

  /// Toward the viewer.
  final double depth;
}

/// One chunk as seen: where its corners are on screen, its triangles that
/// face the viewer from back to front, their colours.
class _Seen {
  _Seen(
    this.chunk,
    this.screen,
    this.depth,
    this.visible,
    this.indices,
    this.colors,
    this.tex,
    this.matcap,
  );

  final BodyChunk chunk;
  final Float32List screen;
  final Float32List depth;
  final Int32List visible;
  final Uint16List indices;
  final Int32List colors;

  /// Where each vertex reads its light in [matcap]: its normal as seen.
  final Float32List tex;
  final Image matcap;
}

/// The picture of a layer seen by a camera: the outline (if any), the
/// whole body, and the finer close-up mesh over it.
class BodyFrame {
  BodyFrame._(
    this.model,
    this.camera,
    this.size,
    this.scale,
    this._seen,
    this._rot,
  );

  final BodyModel model;
  final BodyCamera camera;
  final Size size;

  /// Pixels per metre.
  final double scale;

  final List<_Seen> _seen;

  /// cos yaw, sin yaw, cos pitch, sin pitch.
  final List<double> _rot;

  /// How many triangles are drawn.
  int get triangleCount => _seen.fold(0, (n, s) => n + s.visible.length);

  /// Builds the picture of [model] seen by [camera] in a [size] box, with
  /// the finer [closeUp] mesh in place of the whole body's where it
  /// reaches. [hidden] regions (indices into [bodyRegions]) on
  /// [hiddenSide] are left out: the other leg, so the inner side of a
  /// knee can be seen. [highlight] regions glow warm.
  static BodyFrame build(
    BodyModel model,
    BodyCamera camera,
    Size size, {
    BodyChunk? closeUp,
    Set<int> hidden = const {},
    String? hiddenSide,
    Set<int> highlight = const {},
    String? highlightSide,
    BodyPalette? palette,
  }) {
    final pal = palette ?? BodyPalette.light;
    final cy = math.cos(camera.yaw);
    final sy = math.sin(camera.yaw);
    final cp = math.cos(camera.pitch);
    final sp = math.sin(camera.pitch);
    final scale = math.min(
      size.width / camera.width,
      size.height / camera.height,
    );
    final rot = [cy, sy, cp, sp];
    final seen = <_Seen>[
      if (model.ghost case final g?)
        _see(
          g,
          camera,
          size,
          scale,
          rot,
          pal,
          null,
          const {},
          null,
          const {},
          null,
        ),
      _see(
        model.whole,
        camera,
        size,
        scale,
        rot,
        pal,
        closeUp == null ? null : model.skipFor(closeUp),
        hidden,
        hiddenSide,
        highlight,
        highlightSide,
        structures: model.structures,
      ),
      if (closeUp != null)
        _see(
          closeUp,
          camera,
          size,
          scale,
          rot,
          pal,
          null,
          hidden,
          hiddenSide,
          highlight,
          highlightSide,
          structures: model.structures,
        ),
      if (model.shell case final shell?)
        _see(
          shell,
          camera,
          size,
          scale,
          rot,
          pal,
          null,
          const {},
          null,
          const {},
          null,
        ),
    ];
    return BodyFrame._(model, camera, size, scale, seen, rot);
  }

  static _Seen _see(
    BodyChunk chunk,
    BodyCamera camera,
    Size size,
    double scale,
    List<double> rot,
    BodyPalette palette,
    Uint8List? skip,
    Set<int> hidden,
    String? hiddenSide,
    Set<int> highlight,
    String? highlightSide, {
    List<BodyStructure> structures = const [],
  }) {
    final [cy, sy, cp, sp] = rot;
    final t = camera.target;
    final tx = t[0] * cy + t[2] * sy;
    final tz1 = -t[0] * sy + t[2] * cy;
    final ty = t[1] * cp - tz1 * sp;
    final pos = chunk.positions;
    final nrm = chunk.normals;
    final n = chunk.vertexCount;
    final screen = Float32List(n * 2);
    final depth = Float32List(n);
    final colors = Int32List(n);
    // The shell veils the face and the scalp: from behind, its inside over
    // the face would show through the back of the head as a hollow face.
    // Its half beyond the middle of the head is left out.
    final away = chunk.isShell ? Uint8List(n) : null;
    final eyeY = bodyLandmarks['eye_left']![1];
    final middle = eyeY * sp;
    final w2 = size.width / 2;
    final h2 = size.height / 2;
    // The light is read per pixel from the matcap, by the normal as seen;
    // the vertex colour is the structure's colour, darker in the creases.
    final matcap = _matcap(palette.ambient);
    final tex = Float32List(n * 2);
    const half = _matcapSize / 2, reach = _matcapSize / 2 - 1.5;
    final shade = chunk.isVeil ? null : _lightReaching(chunk);
    final face = chunk.isGhost ? null : _faceOf(chunk, structures);
    final ghost = palette.kind('ghost');
    final gr = ghost.r * 255, gg = ghost.g * 255, gb = ghost.b * 255;
    final alpha = chunk.isShell
        ? (palette.shellAlpha * 255).round()
        : chunk.isGhost
        ? (palette.ghostAlpha * 255).round()
        : 255;
    final rgb = _baseColours(chunk, palette, structures);
    final warm = palette.warm;
    final wr = warm.r * 255 * 0.55;
    final wg = warm.g * 255 * 0.55;
    final wb = warm.b * 255 * 0.55;
    final hl = highlight.isEmpty ? null : highlight;
    final regions = chunk.regions;
    for (var i = 0; i < n; i++) {
      final x = pos[i * 3];
      final y = pos[i * 3 + 1];
      final z = pos[i * 3 + 2];
      final x1 = x * cy + z * sy;
      final z1 = -x * sy + z * cy;
      final y2 = y * cp - z1 * sp;
      final z2 = y * sp + z1 * cp;
      screen[i * 2] = w2 + (x1 - tx) * scale;
      screen[i * 2 + 1] = h2 - (y2 - ty) * scale;
      depth[i] = z2;
      final nx = nrm[i * 3];
      final ny = nrm[i * 3 + 1];
      final nz = nrm[i * 3 + 2];
      final nx1 = nx * cy + nz * sy;
      final nz1 = -nx * sy + nz * cy;
      final ny2 = ny * cp - nz1 * sp;
      if (away != null && z2 < middle) away[i] = 1;
      tex[i * 2] = half + nx1 * reach;
      tex[i * 2 + 1] = half - ny2 * reach;
      final occ = shade == null ? 1.0 : shade[i];
      // The matcap's full light is 0.8 of white: the colour is lifted to
      // match, and the creases darken it.
      final k = (0.7 + 0.3 * occ) / _matcapPeak;
      var br = rgb[i * 3], bg = rgb[i * 3 + 1], bb = rgb[i * 3 + 2];
      if (hl != null &&
          hl.contains(regions[i]) &&
          (highlightSide == null || (x >= 0) == (highlightSide == 'left'))) {
        br = br * 0.45 + wr;
        bg = bg * 0.45 + wg;
        bb = bb * 0.45 + wb;
      }
      // Under the face the anatomy fades toward the shell's calm tone,
      // flat lit, so no socket, cavity or jaw edge stands out.
      var kk = k;
      if (face != null && !chunk.isShell) {
        final f = face[i];
        if (f > 0) {
          br += (gr - br) * f;
          bg += (gg - bg) * f;
          bb += (gb - bb) * f;
          kk += (0.95 / _matcapPeak - k) * f;
        }
      }
      // Lifted no further than the brightest channel allows, so a light
      // colour (bone) keeps its hue.
      final top = math.max(br, math.max(bg, bb)) * kk;
      if (top > 255) kk *= 255 / top;
      final r = (br * kk).toInt();
      final g = (bg * kk).toInt();
      final b = (bb * kk).toInt();
      final a = face == null || !chunk.isShell
          ? alpha
          : ((palette.shellAlpha +
                        (palette.faceAlpha - palette.shellAlpha) * face[i]) *
                    255)
                .round();
      colors[i] = (a << 24) | (r << 16) | (g << 8) | b;
    }
    final tris = chunk.triangles;
    final triRegion = chunk.triangleRegion;
    final count = chunk.triangleCount;
    final keep = Int32List(count);
    final key = Float32List(count);
    var kept = 0;
    var lo = double.infinity;
    var hi = double.negativeInfinity;
    final hideLeft = hiddenSide == null ? null : hiddenSide == 'left';
    final w = size.width;
    final h = size.height;
    for (var tri = 0; tri < count; tri++) {
      if (skip != null && skip[tri] == 1) continue;
      final a = tris[tri * 3];
      final b = tris[tri * 3 + 1];
      final c = tris[tri * 3 + 2];
      if (hideLeft != null &&
          hidden.contains(triRegion[tri]) &&
          (pos[a * 3] > 0) == hideLeft) {
        continue;
      }
      if (away != null && away[a] + away[b] + away[c] == 3) continue;
      final ax = screen[a * 2], ay = screen[a * 2 + 1];
      final bx = screen[b * 2], by = screen[b * 2 + 1];
      final cx = screen[c * 2], cyy = screen[c * 2 + 1];
      // Counter-clockwise from outside is clockwise on a y-down screen.
      final cross = (bx - ax) * (cyy - ay) - (by - ay) * (cx - ax);
      if (cross >= 0) continue;
      // Off the screen.
      if ((ax < 0 && bx < 0 && cx < 0) ||
          (ax > w && bx > w && cx > w) ||
          (ay < 0 && by < 0 && cyy < 0) ||
          (ay > h && by > h && cyy > h)) {
        continue;
      }
      final dz = depth[a] + depth[b] + depth[c];
      keep[kept] = tri;
      key[kept] = dz;
      kept++;
      if (dz < lo) lo = dz;
      if (dz > hi) hi = dz;
    }
    // Back to front: a counting sort on depth.
    const buckets = 4096;
    final counts = Int32List(buckets + 1);
    final span = hi > lo ? (buckets - 1) / (hi - lo) : 0.0;
    final bucketOf = Int32List(kept);
    for (var i = 0; i < kept; i++) {
      final k = ((key[i] - lo) * span).toInt();
      bucketOf[i] = k;
      counts[k + 1]++;
    }
    for (var i = 1; i <= buckets; i++) {
      counts[i] += counts[i - 1];
    }
    final visible = Int32List(kept);
    for (var i = 0; i < kept; i++) {
      visible[counts[bucketOf[i]]++] = keep[i];
    }
    final indices = Uint16List(kept * 3);
    for (var i = 0; i < kept; i++) {
      final tri = visible[i];
      indices[i * 3] = tris[tri * 3];
      indices[i * 3 + 1] = tris[tri * 3 + 1];
      indices[i * 3 + 2] = tris[tri * 3 + 2];
    }
    return _Seen(chunk, screen, depth, visible, indices, colors, tex, matcap);
  }

  static final Expando<Map<BodyPalette, Float32List>> _colours = Expando();
  static final Expando<Float32List> _faces = Expando();
  static final Float32List _noFace = Float32List(0);

  /// How much each vertex is face (0..1): from the brow to under the chin,
  /// cheek to cheek, on the front of the head, with soft edges. For the
  /// anatomy under the shell it is how far a vertex fades into the shell's
  /// tone: 0.9 at most, the eyes 0.35 (a soft hint). Null for a chunk with
  /// nothing in the face.
  static Float32List? _faceOf(BodyChunk chunk, List<BodyStructure> structures) {
    final face = _faces[chunk] ??= () {
      double step(double a, double b, double v) {
        final t = ((v - a) / (b - a)).clamp(0.0, 1.0);
        return t * t * (3 - 2 * t);
      }

      final eye = bodyLandmarks['eye_left']!;
      final chin = bodyLandmarks['chin']![1];
      final brow = eye[1] + 0.022;
      final cheek = eye[0].abs() + 0.04;
      final front = eye[2] - 0.045;
      final pos = chunk.positions;
      final vs = chunk.vertexStructure;
      final out = Float32List(chunk.vertexCount);
      var any = false;
      for (var i = 0; i < out.length; i++) {
        final x = pos[i * 3].abs(), y = pos[i * 3 + 1], z = pos[i * 3 + 2];
        var f =
            step(chin - 0.04, chin - 0.01, y) *
            (1 - step(brow, brow + 0.025, y)) *
            (1 - step(cheek, cheek + 0.025, x)) *
            (chunk.isShell
                ? step(front, front + 0.035, z)
                : step(front - 0.06, front - 0.01, z));
        if (f == 0) continue;
        any = true;
        if (!chunk.isShell) {
          final kind = vs[i] < structures.length ? structures[vs[i]].kind : 0;
          f *= _eyeKinds.contains(bodyKinds[kind]) ? 0.35 : 0.9;
        }
        out[i] = f;
      }
      return any ? out : _noFace;
    }();
    return face.isEmpty ? null : face;
  }

  static const _eyeKinds = {'eye_white', 'iris', 'pupil'};

  static final Float64List _identity = Float64List.fromList([
    1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, //
  ]);

  static const int _matcapSize = 128;

  /// The matcap's light where it is fullest, before the sheen: the
  /// vertex colours are lifted by 1 / this (as far as they go without
  /// changing hue), so the sheen has room.
  static const double _matcapPeak = 0.84;

  static final Map<double, Image> _matcaps = {};

  /// A lit sphere, grey: each pixel the light on a surface facing that way
  /// (the centre faces the viewer). A soft key light from the upper left,
  /// wrapped so the shading rolls off gently, a fill from the right, a
  /// little light from behind the rim, and a satin sheen. Read per pixel,
  /// so the light is smooth across each triangle.
  static Image _matcap(double ambient) => _matcaps[ambient] ??= () {
    const size = _matcapSize;
    const lx = -0.38, ly = 0.55, lz = 0.74;
    const fx = 0.6, fy = 0.05, fz = 0.8;
    final hl0 = math.sqrt(lx * lx + ly * ly + (lz + 1) * (lz + 1));
    final hx = lx / hl0, hy = ly / hl0, hz = (lz + 1) / hl0;
    final diffuse = 1 - ambient;
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    final paint = Paint();
    for (var py = 0; py < size; py++) {
      for (var px = 0; px < size; px++) {
        var nx = (px + 0.5 - size / 2) / (size / 2 - 1.5);
        var ny = -(py + 0.5 - size / 2) / (size / 2 - 1.5);
        final l2 = nx * nx + ny * ny;
        if (l2 > 1) {
          final l = math.sqrt(l2);
          nx /= l;
          ny /= l;
        }
        final nz = math.sqrt(math.max(0, 1 - nx * nx - ny * ny));
        final d = nx * lx + ny * ly + nz * lz;
        final wrap = math.max(0.0, (d + 0.3) / 1.3);
        final fill = math.max(0.0, nx * fx + ny * fy + nz * fz);
        final rim = math.pow(1 - nz, 2) * 0.12;
        final h = nx * hx + ny * hy + nz * hz;
        final sheen = h > 0 ? math.pow(h, 36) * 0.14 : 0.0;
        final v =
            (_matcapPeak *
                        (ambient +
                            diffuse * 0.8 * math.pow(wrap, 1.2) +
                            diffuse * 0.22 * fill +
                            rim) +
                    sheen)
                .clamp(0.0, 1.0);
        final g = (v * 255).round();
        paint.color = Color.fromARGB(255, g, g, g);
        canvas.drawRect(
          Rect.fromLTWH(px.toDouble(), py.toDouble(), 1, 1),
          paint,
        );
      }
    }
    return recorder.endRecording().toImageSync(size, size);
  }();

  static final Map<String, double> _tones = {};

  /// How much lighter or darker than its kind's colour a structure is:
  /// within 7% either way, the same on the left and the right.
  static double _tone(BodyStructure s) => _tones.putIfAbsent(s.name, () {
    final name = s.name.replaceFirst(RegExp(r'^(Left|Right) '), '');
    var h = 0x811c9dc5;
    for (final u in name.codeUnits) {
      h = ((h ^ u) * 0x01000193) & 0xffffffff;
    }
    return 0.93 + (h % 1000) / 1000 * 0.14;
  });

  static final Map<BodyChunk, Float32List> _shadows = {};

  /// How much light reaches each vertex of [chunk] (0.55..1): less where
  /// other structures lie close in front of it, as in the creases
  /// between muscles and where a muscle meets a bone. Worked out once.
  static Float32List _lightReaching(BodyChunk chunk) => _shadows[chunk] ??= () {
    final n = chunk.vertexCount;
    final out = Float32List(n)..fillRange(0, n, 1);
    if (chunk.isVeil) return out;
    final pos = chunk.positions;
    final nrm = chunk.normals;
    final vs = chunk.vertexStructure;
    const r = 0.012;
    int cell(double v) => (v / r).floor();
    final grid = <int, List<int>>{};
    int key(int x, int y, int z) =>
        ((x & 0x3ff) << 20) | ((y & 0x3ff) << 10) | (z & 0x3ff);
    for (var i = 0; i < n; i++) {
      (grid[key(
                cell(pos[i * 3]),
                cell(pos[i * 3 + 1]),
                cell(pos[i * 3 + 2]),
              )] ??=
              [])
          .add(i);
    }
    for (var i = 0; i < n; i++) {
      final x = pos[i * 3], y = pos[i * 3 + 1], z = pos[i * 3 + 2];
      final nx = nrm[i * 3], ny = nrm[i * 3 + 1], nz = nrm[i * 3 + 2];
      final cx = cell(x), cy = cell(y), cz = cell(z);
      var block = 0.0;
      for (var dx = -1; dx <= 1; dx++) {
        for (var dy = -1; dy <= 1; dy++) {
          for (var dz = -1; dz <= 1; dz++) {
            final list = grid[key(cx + dx, cy + dy, cz + dz)];
            if (list == null) continue;
            for (final j in list) {
              if (vs[j] == vs[i]) continue;
              final ex = pos[j * 3] - x;
              final ey = pos[j * 3 + 1] - y;
              final ez = pos[j * 3 + 2] - z;
              final d2 = ex * ex + ey * ey + ez * ez;
              if (d2 > r * r || d2 < 1e-10) continue;
              final d = math.sqrt(d2);
              // In front of the surface, and the nearer the more.
              final front = (ex * nx + ey * ny + ez * nz) / d;
              if (front <= 0.1) continue;
              block += front * (1 - d / r);
            }
          }
        }
      }
      out[i] = 1 - 0.45 * (block / 6).clamp(0.0, 1.0);
    }
    return out;
  }();

  /// Each vertex's colour before the light: r, g, b (0..255).
  static Float32List _baseColours(
    BodyChunk chunk,
    BodyPalette palette,
    List<BodyStructure> structures,
  ) {
    final byPalette = _colours[chunk] ??= {};
    return byPalette[palette] ??= () {
      final n = chunk.vertexCount;
      final out = Float32List(n * 3);
      final ghost = palette.kind('ghost');
      final vs = chunk.vertexStructure;
      for (var i = 0; i < n; i++) {
        final c = chunk.isVeil
            ? ghost
            : palette.kinds[vs[i] < structures.length
                  ? structures[vs[i]].kind
                  : 0];
        // Each structure a shade of its own (the same both sides), so
        // the muscles read as muscles and not as one pink surface.
        final t = chunk.isVeil || vs[i] >= structures.length
            ? 1.0
            : _tone(structures[vs[i]]);
        out[i * 3] = c.r * 255 * t;
        out[i * 3 + 1] = c.g * 255 * (0.5 + t / 2);
        out[i * 3 + 2] = c.b * 255 * (0.5 + t / 2);
      }
      return out;
    }();
  }

  /// Draws the layer.
  void paint(Canvas canvas) {
    for (final s in _seen) {
      if (s.indices.isEmpty) continue;
      canvas.drawVertices(
        Vertices.raw(
          VertexMode.triangles,
          s.screen,
          colors: s.colors,
          textureCoordinates: s.tex,
          indices: s.indices,
        ),
        BlendMode.modulate,
        Paint()
          ..isAntiAlias = true
          ..shader = ImageShader(
            s.matcap,
            TileMode.clamp,
            TileMode.clamp,
            _identity,
            filterQuality: FilterQuality.medium,
          ),
      );
    }
  }

  /// A point of the body on screen, and how far toward the viewer.
  (Offset, double) project(List<double> p) {
    final [cy, sy, cp, sp] = _rot;
    final t = camera.target;
    final tx = t[0] * cy + t[2] * sy;
    final tz1 = -t[0] * sy + t[2] * cy;
    final ty = t[1] * cp - tz1 * sp;
    final x1 = p[0] * cy + p[2] * sy;
    final z1 = -p[0] * sy + p[2] * cy;
    final y2 = p[1] * cp - z1 * sp;
    final z2 = p[1] * sp + z1 * cp;
    return (
      Offset(
        size.width / 2 + (x1 - tx) * scale,
        size.height / 2 - (y2 - ty) * scale,
      ),
      z2,
    );
  }

  /// How much a direction of the body points at the viewer (1: straight).
  double facing(List<double> n) {
    final [cy, sy, cp, sp] = _rot;
    final nz1 = -n[0] * sy + n[2] * cy;
    return n[1] * sp + nz1 * cp;
  }

  /// The direction toward the viewer, in the body's coordinates.
  List<double> get towardViewer {
    final [cy, sy, cp, sp] = _rot;
    // The inverse of the turn and the tilt applied to (0, 0, 1).
    final z1 = cp;
    final y = sp;
    return [-sy * z1, y, cy * z1];
  }

  /// The structure under [q], front-most first; null off the body (the
  /// outline cannot be tapped).
  BodyHit? hitTest(Offset q) {
    BodyHit? best;
    for (final s in _seen) {
      if (s.chunk.isVeil) continue;
      final hit = _hitIn(s, q);
      if (hit != null && (best == null || hit.depth > best.depth)) best = hit;
    }
    return best;
  }

  BodyHit? _hitIn(_Seen s, Offset q) {
    final chunk = s.chunk;
    final screen = s.screen;
    final triangles = chunk.triangles;
    for (var i = s.visible.length - 1; i >= 0; i--) {
      final tri = s.visible[i];
      final a = triangles[tri * 3];
      final b = triangles[tri * 3 + 1];
      final c = triangles[tri * 3 + 2];
      final ax = screen[a * 2], ay = screen[a * 2 + 1];
      final bx = screen[b * 2], by = screen[b * 2 + 1];
      final cx = screen[c * 2], cy = screen[c * 2 + 1];
      final minX = math.min(ax, math.min(bx, cx));
      final maxX = math.max(ax, math.max(bx, cx));
      if (q.dx < minX - 0.5 || q.dx > maxX + 0.5) continue;
      final minY = math.min(ay, math.min(by, cy));
      final maxY = math.max(ay, math.max(by, cy));
      if (q.dy < minY - 0.5 || q.dy > maxY + 0.5) continue;
      final det = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy);
      if (det.abs() < 1e-9) continue;
      final l1 = ((by - cy) * (q.dx - cx) + (cx - bx) * (q.dy - cy)) / det;
      final l2 = ((cy - ay) * (q.dx - cx) + (ax - cx) * (q.dy - cy)) / det;
      final l3 = 1 - l1 - l2;
      if (l1 < -1e-4 || l2 < -1e-4 || l3 < -1e-4) continue;
      final pos = chunk.positions;
      final nrm = chunk.normals;
      List<double> mix(Float32List v) => [
        for (var k = 0; k < 3; k++)
          v[a * 3 + k] * l1 + v[b * 3 + k] * l2 + v[c * 3 + k] * l3,
      ];
      final p = mix(pos);
      final nn = mix(nrm);
      final len = math.sqrt(nn[0] * nn[0] + nn[1] * nn[1] + nn[2] * nn[2]);
      final nearest = l1 >= l2 && l1 >= l3
          ? a
          : l2 >= l3
          ? b
          : c;
      final si = chunk.structures[tri];
      return BodyHit(
        triangle: tri,
        point: p,
        normal: [for (final v in nn) v / (len == 0 ? 1 : len)],
        region: chunk.regionAt(nearest),
        structure: si < model.structures.length ? model.structures[si] : null,
        depth: s.depth[a] * l1 + s.depth[b] * l2 + s.depth[c] * l3,
      );
    }
    return null;
  }

  /// Whether the point [p] with normal [n] is in sight (facing the viewer
  /// and not behind other parts).
  bool sees(List<double> p, List<double> n) {
    if (facing(n) < 0.05) return false;
    final (q, d) = project(p);
    final hit = hitTest(q);
    return hit != null && (hit.depth - d).abs() < 0.03;
  }
}
