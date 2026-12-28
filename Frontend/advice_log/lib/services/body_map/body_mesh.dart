import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:advice_log/services/body_map/body_atlas.g.dart';
import 'package:flutter/services.dart';

/// What the body map shows: the muscles (the default), the skeleton or the
/// organs. Never the skin, never the genitals.
enum BodyLayer {
  muscles,
  skeleton,
  organs;

  String get asset => 'assets/body/$name.bin';

  static BodyLayer? byName(String? name) =>
      BodyLayer.values.where((l) => l.name == name).firstOrNull;
}

/// A named structure of the anatomy: "Left vastus medialis", FMA22432.
class BodyStructure {
  const BodyStructure(this.name, this.concept, this.kind);

  /// The BodyParts3D name, with its side: "Left vastus medialis".
  final String name;

  /// The Foundational Model of Anatomy concept: "FMA22432".
  final String concept;

  /// Index into [bodyKinds], for its colour.
  final int kind;

  /// The name without its side, for after a place that already says it:
  /// "vastus medialis", "temporal bone".
  String get plainName => plain(name);

  static final RegExp _side = RegExp(
    r'\b(left|right)\b\s*',
    caseSensitive: false,
  );

  static String plain(String name) {
    final s = name.replaceAll(_side, '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.isEmpty) return s;
    return s[0].toLowerCase() + s.substring(1);
  }
}

/// One mesh of a layer: the whole body, the faint outline, or a finer
/// close-up of one part ([box] is what it covers).
class BodyChunk {
  BodyChunk._({
    required this.id,
    required this.box,
    required this.positions,
    required this.normals,
    required this.regions,
    required this.triangles,
    required this.structures,
  }) : vertexStructure = _vertexStructures(
         triangles,
         structures,
         regions.length,
       ),
       triangleRegion = _triangleRegions(triangles, regions);

  /// "" the whole body, "ghost" the outline, "shell" the head's veil,
  /// "knee/left", "head"…
  final String id;

  /// min x, y, z, max x, y, z.
  final List<double> box;

  /// x, y, z per vertex (metres; +x the person's left, +z their front).
  final Float32List positions;

  /// Unit normals per vertex.
  final Float32List normals;

  /// Index into [bodyRegions] per vertex.
  final Uint8List regions;

  /// Three vertex indices per triangle, counter-clockwise from outside.
  final Uint16List triangles;

  /// The structure of each triangle (0xFFFF: the outline).
  final Uint16List structures;

  /// The structure of each vertex.
  final Uint16List vertexStructure;

  /// The region of each triangle (of its first corner).
  final Uint8List triangleRegion;

  int get vertexCount => regions.length;
  int get triangleCount => structures.length;

  bool get isGhost => id == 'ghost';

  /// The see-through head and neck, drawn over the skull.
  bool get isShell => id == 'shell';

  /// The outline or the shell: drawn, never tapped.
  bool get isVeil => isGhost || isShell;

  static Uint16List _vertexStructures(
    Uint16List tris,
    Uint16List parts,
    int n,
  ) {
    final out = Uint16List(n);
    for (var t = 0; t < parts.length; t++) {
      out[tris[t * 3]] = parts[t];
      out[tris[t * 3 + 1]] = parts[t];
      out[tris[t * 3 + 2]] = parts[t];
    }
    return out;
  }

  static Uint8List _triangleRegions(Uint16List tris, Uint8List regions) {
    final out = Uint8List(tris.length ~/ 3);
    for (var t = 0; t < out.length; t++) {
      out[t] = regions[tris[t * 3]];
    }
    return out;
  }

  /// Whether the middle of triangle [t] lies in [box].
  bool triangleIn(int t, List<double> box) {
    for (var k = 0; k < 3; k++) {
      var c = 0.0;
      for (var j = 0; j < 3; j++) {
        c += positions[triangles[t * 3 + j] * 3 + k];
      }
      c /= 3;
      if (c < box[k] || c > box[k + 3]) return false;
    }
    return true;
  }

  /// The region id at vertex [i].
  String regionAt(int i) => bodyRegions[regions[i]];
}

/// One layer of the 3D anatomy (`assets/body/<layer>.bin`, built by
/// tool/body_model/convert.py from BodyParts3D 4.0, CC BY 4.0, reshaped
/// and simplified): metres, Y up, +X the person's left, +Z their front.
class BodyModel {
  BodyModel._(
    this.layer,
    this.structures,
    this.whole,
    this.ghost,
    this.shell,
    this.closeUps,
  );

  final BodyLayer layer;
  final List<BodyStructure> structures;
  final BodyChunk whole;

  /// The faint outline of the body, behind the skeleton and the organs.
  final BodyChunk? ghost;

  /// A soft see-through shell over the head and neck.
  final BodyChunk? shell;

  /// Finer meshes for close-ups, by "zone/side" or "zone".
  final Map<String, BodyChunk> closeUps;

  final Map<String, Uint8List> _skips = {};

  static final Map<BodyLayer, Future<BodyModel>> _loading = {};
  static final Map<BodyLayer, BodyModel> _loaded = {};

  /// The layer once loaded (null before [load] finished).
  static BodyModel? loaded(BodyLayer layer) => _loaded[layer];

  static Future<BodyModel> load(BodyLayer layer, [AssetBundle? bundle]) =>
      _loading[layer] ??= (bundle ?? rootBundle)
          .load(layer.asset)
          .then((data) => _loaded[layer] = parse(layer, data));

  /// Keeps [model] as the loaded one (tests read the files themselves).
  static void keep(BodyModel model) {
    _loaded[model.layer] = model;
    _loading[model.layer] = Future.value(model);
  }

  /// The finer mesh for the close-up of [zone] on [side], if there is one.
  BodyChunk? closeUpFor(String zone, String? side) =>
      closeUps['$zone/${side ?? ''}'] ?? closeUps[zone];

  /// For [closeUp], which triangles of [whole] it replaces (1: skip): of
  /// the structures it carries, a muscle or tendon is there whole, so all
  /// of it; a bone is cut at the close-up's box, so what is inside.
  Uint8List skipFor(BodyChunk closeUp) => _skips[closeUp.id] ??= () {
    final carried = closeUp.structures.toSet();
    final muscle = bodyKinds.indexOf('muscle');
    final tendon = bodyKinds.indexOf('tendon');
    final out = Uint8List(whole.triangleCount);
    for (var t = 0; t < out.length; t++) {
      final s = whole.structures[t];
      if (!carried.contains(s)) continue;
      final k = s < structures.length ? structures[s].kind : -1;
      if (k == muscle || k == tendon || whole.triangleIn(t, closeUp.box)) {
        out[t] = 1;
      }
    }
    return out;
  }();

  static BodyModel parse(BodyLayer layer, ByteData packed) {
    final bytes = Uint8List.fromList(
      gzip.decode(
        packed.buffer.asUint8List(packed.offsetInBytes, packed.lengthInBytes),
      ),
    );
    final data = ByteData.sublistView(bytes);
    var at = 0;
    if (String.fromCharCodes(bytes.sublist(0, 4)) != 'TTA1') {
      throw const FormatException('Not a body layer');
    }
    at = 4;
    int u8() => data.getUint8(at++);
    int u16() {
      final v = data.getUint16(at, Endian.little);
      at += 2;
      return v;
    }

    int u32() {
      final v = data.getUint32(at, Endian.little);
      at += 4;
      return v;
    }

    double f32() {
      final v = data.getFloat32(at, Endian.little);
      at += 4;
      return v;
    }

    String str() {
      final n = u16();
      final s = utf8.decode(bytes.sublist(at, at + n));
      at += n;
      return s;
    }

    final structures = <BodyStructure>[];
    for (var i = u16(); i > 0; i--) {
      final kind = u8();
      final name = str();
      structures.add(BodyStructure(name, str(), kind));
    }
    BodyChunk chunk() {
      final id = str();
      final box = [for (var i = 0; i < 6; i++) f32()];
      final v = u32();
      final t = u32();
      final lo = [f32(), f32(), f32()];
      final hi = [f32(), f32(), f32()];
      final positions = Float32List(v * 3);
      for (var i = 0; i < v * 3; i++) {
        final q = data.getUint16(at + i * 2, Endian.little);
        final c = i % 3;
        positions[i] = lo[c] + (hi[c] - lo[c]) * q / 65535;
      }
      at += v * 6;
      final normals = Float32List(v * 3);
      for (var i = 0; i < v; i++) {
        final x = data.getInt8(at + i * 3) / 127;
        final y = data.getInt8(at + i * 3 + 1) / 127;
        final z = data.getInt8(at + i * 3 + 2) / 127;
        final n = 1 / math.sqrt(x * x + y * y + z * z + 1e-9);
        normals[i * 3] = x * n;
        normals[i * 3 + 1] = y * n;
        normals[i * 3 + 2] = z * n;
      }
      at += v * 3;
      final regions = Uint8List.fromList(bytes.sublist(at, at + v));
      at += v;
      final triangles = Uint16List(t * 3);
      for (var i = 0; i < t * 3; i++) {
        triangles[i] = data.getUint16(at + i * 2, Endian.little);
      }
      at += t * 6;
      final parts = Uint16List(t);
      for (var i = 0; i < t; i++) {
        parts[i] = data.getUint16(at + i * 2, Endian.little);
      }
      at += t * 2;
      return BodyChunk._(
        id: id,
        box: box,
        positions: positions,
        normals: normals,
        regions: regions,
        triangles: triangles,
        structures: parts,
      );
    }

    final count = u16();
    BodyChunk? whole;
    BodyChunk? ghost;
    BodyChunk? shell;
    final closeUps = <String, BodyChunk>{};
    for (var i = 0; i < count; i++) {
      final c = chunk();
      if (c.id.isEmpty) {
        whole = c;
      } else if (c.isGhost) {
        ghost = c;
      } else if (c.isShell) {
        shell = c;
      } else {
        closeUps[c.id] = c;
      }
    }
    if (whole == null) throw const FormatException('No whole-body mesh');
    return BodyModel._(layer, structures, whole, ghost, shell, closeUps);
  }
}
