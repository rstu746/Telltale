import 'dart:math' as math;

import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/body_map/body_mesh.dart';
import 'package:advice_log/services/body_map/body_render.dart';
import 'package:advice_log/services/body_map/body_view.dart';
import 'package:advice_log/services/translator.dart';
import 'package:advice_log/theme.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

/// The 3D anatomy to show where it hurts: the muscles (or the skeleton,
/// or the organs; a toggle switches). The whole body first (or a
/// close-up straight away for a complaint that names its place); tapping
/// a part zooms in on it. In the close-up every tap leaves a mark exactly
/// there on the skin (tap it again to take it away). Drag sideways, or
/// use the turn buttons, to turn the body; drag up and down to tip it a
/// little; pinch to come closer.
///
/// Self-contained: give it the marks so far and hear the new list in
/// [onChanged]. [BodyMapThumbnail] shows the marks small, and
/// [BodySpots.describeAll] says them in words.
class BodyMapPicker extends StatefulWidget {
  const BodyMapPicker({
    super.key,
    this.initialMarks = const [],
    this.zone,
    this.side,
    this.yaw = 0,
    this.allowWholeBody = true,
    this.layer = BodyLayer.muscles,
    required this.onChanged,
  });

  /// What is shown at the start: the muscles, the skeleton, the organs.
  final BodyLayer layer;

  final List<BodyMark> initialMarks;

  /// The close-up to start on; null starts on the whole body.
  final BodyZone? zone;

  /// The side of a sided [zone] when known; null shows both, and the first
  /// mark says which.
  final String? side;

  /// How the body is turned at the start (0 front, π back).
  final double yaw;

  /// Whether "Whole body" can leave the close-up.
  final bool allowWholeBody;

  final ValueChanged<List<BodyMark>> onChanged;

  static const double wholeHeight = 470;
  static const double closeHeight = 340;

  /// Radians of turn per dragged pixel.
  static const double turnPerPixel = 0.012;
  static const double maxPitch = 0.45;

  @override
  State<BodyMapPicker> createState() => _BodyMapPickerState();
}

class _BodyMapPickerState extends State<BodyMapPicker>
    with SingleTickerProviderStateMixin {
  late BodyLayer _layer = widget.layer;
  BodyModel? _model;
  BodyZone? _zone;
  String? _side;
  late BodyCamera _cam;
  late BodyCamera _from;
  late BodyCamera _to;
  double _zoom = 1;
  double _zoomAtStart = 1;
  late final AnimationController _anim;
  late final List<BodyMark> _marks = [...widget.initialMarks];
  bool _area = false;
  bool _dragged = false;
  Size _size = Size.zero;

  // The last frame drawn, kept for taps and for screen readers.
  BodyFrame? _frame;
  Object? _frameKey;

  @override
  void initState() {
    super.initState();
    _zone = widget.zone;
    _side = widget.zone?.sided == true ? widget.side : null;
    _cam = _from = _to = _cameraFor(_zone, _side, widget.yaw, 0);
    _anim =
        AnimationController(
            vsync: this,
            duration: const Duration(milliseconds: 420),
          )
          ..addListener(() {
            final t = Curves.easeInOut.transform(_anim.value);
            setState(() => _cam = BodyCamera.lerp(_from, _to, t));
          })
          ..addStatusListener((s) {
            if (s == AnimationStatus.completed && mounted) {
              setState(() => _cam = _to);
            }
          });
    _load(_layer);
  }

  void _load(BodyLayer layer) {
    _model = BodyModel.loaded(layer);
    if (_model != null) return;
    BodyModel.load(layer).then((m) {
      if (mounted && _layer == layer) setState(() => _model = m);
    });
  }

  void _setLayer(BodyLayer layer) {
    if (layer == _layer) return;
    setState(() {
      _layer = layer;
      _frame = null;
      _load(layer);
    });
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  static BodyCamera _cameraFor(
    BodyZone? zone,
    String? side,
    double yaw,
    double pitch,
  ) => zone == null
      ? BodyCamera.whole(yaw: yaw)
      : BodyCamera.of(zone, zone.sided ? side : null, yaw: yaw, pitch: pitch);

  bool get _busy => _anim.isAnimating;

  /// Both legs or arms at once: the first mark says which.
  bool get _bothSides => _zone != null && _zone!.sided && _side == null;

  void _go(BodyCamera to) {
    _from = _cam;
    _to = to;
    _anim.forward(from: 0);
  }

  void _notify() => widget.onChanged(List.unmodifiable(_marks));

  // ---- What is drawn -------------------------------------------------

  (Set<int>, String?) get _hidden {
    final z = _zone;
    if (z == null || !z.sided || _side == null) return (const {}, null);
    return (z.hiddenLimb(), _side == 'left' ? 'right' : 'left');
  }

  /// On the whole body, the parts with a mark glow softly; with a part to
  /// start from and nothing marked yet, that part.
  (Set<int>, String?) get _highlight {
    if (_zone != null) return (const {}, null);
    final regions = <int>{};
    final sides = <String>{};
    for (final m in _marks) {
      regions.addAll(m.zone.regionIndices());
      sides.add(m.zone.sided ? m.side : 'both');
    }
    if (_marks.isEmpty && widget.zone != null) {
      regions.addAll(widget.zone!.regionIndices());
      sides.add(widget.side ?? 'both');
    }
    final side = sides.length == 1 && sides.first != 'both'
        ? sides.first
        : null;
    return (regions, side);
  }

  BodyFrame? _frameFor(Size size, BodyPalette palette) {
    final model = _model;
    if (model == null || size.isEmpty) return null;
    final cam = _cam.copyWith(zoom: _zoom);
    final (hidden, hiddenSide) = _hidden;
    final (hl, hlSide) = _highlight;
    final z = _zone;
    final closeUp = z == null
        ? null
        : model.closeUpFor(z.id, z.sided ? _side : null);
    final key = Object.hash(
      model.layer,
      closeUp?.id,
      cam,
      size,
      Object.hashAllUnordered(hidden),
      hiddenSide,
      Object.hashAllUnordered(hl),
      hlSide,
      palette,
    );
    if (key != _frameKey || _frame == null) {
      _frame = BodyFrame.build(
        model,
        cam,
        size,
        closeUp: closeUp,
        hidden: hidden,
        hiddenSide: hiddenSide,
        highlight: hl,
        highlightSide: hlSide,
        palette: palette,
      );
      _frameKey = key;
    }
    return _frame;
  }

  // ---- Taps ----------------------------------------------------------

  void _onTap(Offset at) {
    if (_busy) return;
    final frame = _frame;
    if (frame == null) return;
    if (_zone == null) {
      final pick = _zoneAt(frame, at);
      if (pick != null) _zoomTo(pick.$1, pick.$2);
      return;
    }
    // Tapped on a mark: it goes.
    for (final m in _marks.reversed) {
      if (!frame.sees(m.point, m.normal)) continue;
      final (c, _) = frame.project(m.point);
      if ((c - at).distance < 22) {
        setState(() => _marks.remove(m));
        _notify();
        return;
      }
    }
    final hit = frame.hitTest(at);
    if (hit != null) _mark(hit);
  }

  BodyMark _markOf(BodyHit hit, {bool area = false}) => BodyMark.fromHit(
    hit,
    area: area,
    layer: _layer,
    // Organs lie deep: the words go by where the person looked from.
    facing: _layer == BodyLayer.organs ? _frame?.towardViewer : null,
  );

  void _mark(BodyHit hit) {
    final mark = _markOf(hit, area: _area);
    setState(() => _marks.add(mark));
    _notify();
    // Both knees shown: the first mark says which one, and the map goes
    // close on it.
    final z = _zone;
    if (z != null && _bothSides && mark.side != 'both') {
      final side = mark.side;
      if (z.regions.contains(mark.region) || z.context.contains(mark.region)) {
        setState(() => _side = side);
        _go(_cameraFor(z, side, _cam.yaw, _cam.pitch));
      }
    }
  }

  /// The part under [at] on the whole body; off the skin, the part whose
  /// middle is nearest (within reach of a finger).
  (BodyZone, String?)? _zoneAt(BodyFrame frame, Offset at) {
    final hit = frame.hitTest(at);
    if (hit != null) {
      final zone = BodyZone.ofRegion(hit.region);
      return (zone, zone.sided ? _sideOf(hit.point) : null);
    }
    (BodyZone, String?)? best;
    var bestD = 30.0;
    for (final (zone, side, c) in _targets(frame)) {
      final d = (c - at).distance;
      if (d < bestD) {
        bestD = d;
        best = (zone, side);
      }
    }
    return best;
  }

  static String _sideOf(List<double> p) => p[0] > 0 ? 'left' : 'right';

  /// The parts on the whole body that can be seen now, each with where
  /// its middle is on screen.
  List<(BodyZone, String?, Offset)> _targets(BodyFrame frame) {
    final out = <(BodyZone, String?, Offset)>[];
    for (final zone in BodyZone.all) {
      for (final side in zone.sided ? const ['left', 'right'] : const [null]) {
        final (c, _) = frame.project(zone.centre(side));
        // In sight: the skin under its middle belongs to it.
        final hit = frame.hitTest(c);
        if (hit == null) continue;
        if (BodyZone.ofRegion(hit.region).id != zone.id) continue;
        if (side != null && _sideOf(hit.point) != side) continue;
        out.add((zone, side, c));
      }
    }
    return out;
  }

  void _zoomTo(BodyZone zone, String? side) {
    setState(() {
      _zone = zone;
      _side = zone.sided ? side : null;
      _zoom = 1;
    });
    _go(_cameraFor(zone, _side, _cam.yaw, 0));
  }

  void _toWhole() {
    if (_busy) return;
    setState(() {
      _zone = null;
      _side = null;
      _zoom = 1;
    });
    _go(BodyCamera.whole(yaw: _cam.yaw));
  }

  // ---- Turning -------------------------------------------------------

  void _turn(int by) {
    if (_busy) return;
    // To the next quarter turn.
    final q = (_cam.yaw / (math.pi / 2)).round() + by;
    _go(_cam.copyWith(yaw: q * math.pi / 2, pitch: 0));
  }

  void _scaleStart(ScaleStartDetails d) {
    _zoomAtStart = _zoom;
    _dragged = false;
  }

  void _scaleUpdate(ScaleUpdateDetails d) {
    if (_busy) return;
    if (d.pointerCount > 1) {
      setState(() => _zoom = (_zoomAtStart * d.scale).clamp(1.0, 4.0));
      return;
    }
    final delta = d.focalPointDelta;
    if (delta == Offset.zero) return;
    _dragged = true;
    setState(() {
      _cam = _cam.copyWith(
        yaw: _cam.yaw + delta.dx * BodyMapPicker.turnPerPixel,
        pitch: (_cam.pitch + delta.dy * BodyMapPicker.turnPerPixel * 0.6).clamp(
          -BodyMapPicker.maxPitch,
          BodyMapPicker.maxPitch,
        ),
      );
      _from = _to = _cam;
    });
  }

  void _scaleEnd(ScaleEndDetails d) {
    // A flick turns on to the next quarter.
    final v = d.velocity.pixelsPerSecond.dx;
    if (_dragged && v.abs() > 900) _turn(v > 0 ? 1 : -1);
    _dragged = false;
  }

  // ---- Words ---------------------------------------------------------

  /// "Front", "Left side", "Inner side"… for the way the body is turned.
  String _viewLabel() {
    final q = ((_cam.yaw / (math.pi / 2)).round() % 4 + 4) % 4;
    final z = _zone;
    if (z != null && z.sided && _side != null && (q == 1 || q == 3)) {
      // Turned a quarter: the person's left (q 3) or right (q 1) side in
      // view; on the left limb that is its outer side.
      final leftInView = q == 3;
      final outer = leftInView == (_side == 'left');
      return 'map.view.${outer ? 'outer' : 'inner'}'.tr();
    }
    return 'map.view.${const ['front', 'right', 'back', 'left'][q]}'.tr();
  }

  static String _zoneLabel(BodyZone zone, String? side) {
    final key = zone.sided && side != null
        ? 'map.zone_sided.${zone.id}'
        : 'map.zone.${zone.id}';
    final s = key.tr(
      namedArgs: {if (side != null) 'side': 'map.side.$side'.tr()},
    );
    return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
  }

  /// Screen readers: on the whole body a button per part in sight; in a
  /// close-up a 3×3 grid of places to mark, each named in words.
  List<Widget> _semantics(BodyFrame? frame, Size size) {
    if (frame == null || _busy || size.isEmpty) return const [];
    final out = <Widget>[];
    Widget target(Rect r, String label, VoidCallback onTap, {bool? on}) =>
        Positioned.fromRect(
          rect: r,
          child: Semantics(
            button: true,
            selected: on,
            label: label,
            onTap: onTap,
            child: const SizedBox.expand(),
          ),
        );
    if (_zone == null) {
      for (final (zone, side, c) in _targets(frame)) {
        out.add(
          target(
            Rect.fromCenter(center: c, width: 44, height: 44),
            _zoneLabel(zone, side),
            () => _zoomTo(zone, side),
          ),
        );
      }
      return out;
    }
    final w = size.width / 3;
    final h = size.height / 3;
    for (var row = 0; row < 3; row++) {
      for (var col = 0; col < 3; col++) {
        final cell = Rect.fromLTWH(col * w, row * h, w, h);
        // The skin nearest the middle of the cell.
        BodyHit? hit;
        for (final f in const [
          Offset(0.5, 0.5),
          Offset(0.3, 0.5),
          Offset(0.7, 0.5),
          Offset(0.5, 0.3),
          Offset(0.5, 0.7),
        ]) {
          hit = frame.hitTest(
            Offset(cell.left + w * f.dx, cell.top + h * f.dy),
          );
          if (hit != null) break;
        }
        if (hit == null) continue;
        final probe = _markOf(hit);
        final inCell = _marks.where((m) {
          if (!frame.sees(m.point, m.normal)) return false;
          return cell.contains(frame.project(m.point).$1);
        }).toList();
        final found = hit;
        out.add(
          target(cell, BodySpots.label(probe, defaultTranslate), () {
            if (inCell.isNotEmpty) {
              setState(() => _marks.removeWhere(inCell.contains));
              _notify();
            } else {
              _mark(found);
            }
          }, on: inCell.isNotEmpty),
        );
      }
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final palette = BodyPalette.of(theme.brightness);
    final zone = _zone;
    final said = BodySpots.describeAll(_marks, defaultTranslate);
    final height = zone == null
        ? BodyMapPicker.wholeHeight
        : BodyMapPicker.closeHeight;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (zone != null)
          Row(
            children: [
              if (widget.allowWholeBody)
                TextButton.icon(
                  key: const Key('map_whole_body'),
                  onPressed: _toWhole,
                  icon: const Icon(Icons.arrow_back, size: 18),
                  label: Text('map.whole_body'.tr()),
                ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  _zoneLabel(zone, _side),
                  key: const Key('map_zone_label'),
                  textAlign: widget.allowWholeBody
                      ? TextAlign.end
                      : TextAlign.start,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        AnimatedContainer(
          duration: const Duration(milliseconds: 380),
          curve: Curves.easeInOut,
          height: height,
          decoration: BoxDecoration(
            color: scheme.surface.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, c) {
              _size = Size(c.maxWidth, c.maxHeight);
              final frame = _frameFor(_size, palette);
              return Stack(
                children: [
                  Positioned.fill(
                    child: ExcludeSemantics(
                      child: GestureDetector(
                        key: const Key('body_map_canvas'),
                        behavior: HitTestBehavior.opaque,
                        onTapUp: (d) => _onTap(d.localPosition),
                        onScaleStart: _scaleStart,
                        onScaleUpdate: _scaleUpdate,
                        onScaleEnd: _scaleEnd,
                        child: frame == null
                            ? const Center(
                                child: SizedBox.square(
                                  dimension: 28,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                  ),
                                ),
                              )
                            : CustomPaint(
                                size: Size.infinite,
                                painter: _BodyPainter(
                                  frame,
                                  List.of(_marks),
                                  palette,
                                ),
                              ),
                      ),
                    ),
                  ),
                  ..._semantics(frame, _size),
                ],
              );
            },
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              key: const Key('map_turn_left'),
              tooltip: 'map.turn_left'.tr(),
              onPressed: () => _turn(-1),
              icon: const Icon(Icons.rotate_left),
            ),
            Flexible(
              child: Text(
                _viewLabel(),
                key: const Key('map_view_label'),
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            IconButton(
              key: const Key('map_turn_right'),
              tooltip: 'map.turn_right'.tr(),
              onPressed: () => _turn(1),
              icon: const Icon(Icons.rotate_right),
            ),
          ],
        ),
        Semantics(
          container: true,
          label: 'map.layer.label'.tr(),
          // Large text: three chips that wrap whole, never a word
          // broken over two lines ("Muscle/s").
          child: MediaQuery.textScalerOf(context).scale(1) > 1.3
              ? Wrap(
                  key: const Key('map_layer'),
                  alignment: WrapAlignment.center,
                  spacing: AppSpacing.sm,
                  runSpacing: AppSpacing.xs,
                  children: [
                    for (final l in BodyLayer.values)
                      ChoiceChip(
                        key: Key('map_layer_${l.name}'),
                        label: Text('map.layer.${l.name}'.tr()),
                        selected: l == _layer,
                        onSelected: (_) => _setLayer(l),
                      ),
                  ],
                )
              : Center(
                  child: SegmentedButton<BodyLayer>(
                    key: const Key('map_layer'),
                    showSelectedIcon: false,
                    style: const ButtonStyle(
                      visualDensity: VisualDensity.compact,
                      tapTargetSize: MaterialTapTargetSize.padded,
                    ),
                    segments: [
                      for (final l in BodyLayer.values)
                        ButtonSegment(
                          value: l,
                          label: Text(
                            'map.layer.${l.name}'.tr(),
                            key: Key('map_layer_${l.name}'),
                          ),
                        ),
                    ],
                    selected: {_layer},
                    onSelectionChanged: (s) => _setLayer(s.first),
                  ),
                ),
        ),
        const SizedBox(height: AppSpacing.xs),
        if (zone != null)
          Wrap(
            alignment: WrapAlignment.center,
            spacing: AppSpacing.sm,
            children: [
              ChoiceChip(
                key: const Key('map_spot'),
                label: Text('map.spot'.tr()),
                selected: !_area,
                onSelected: (_) => setState(() => _area = false),
              ),
              ChoiceChip(
                key: const Key('map_area'),
                label: Text('map.area'.tr()),
                selected: _area,
                onSelected: (_) => setState(() => _area = true),
              ),
            ],
          ),
        const SizedBox(height: AppSpacing.xs),
        Semantics(
          liveRegion: true,
          child: Text(
            said.isEmpty
                ? (zone == null
                      ? 'map.hint_whole'.tr()
                      : _bothSides
                      ? 'map.hint_side'.tr()
                      : 'map.hint_close'.tr())
                : said[0].toUpperCase() + said.substring(1),
            key: const Key('map_said'),
            textAlign: TextAlign.center,
            style: TextStyle(
              color: said.isEmpty ? scheme.onSurfaceVariant : scheme.onSurface,
              fontWeight: said.isEmpty ? FontWeight.w400 : FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _BodyPainter extends CustomPainter {
  _BodyPainter(this.frame, this.marks, this.palette);

  final BodyFrame frame;
  final List<BodyMark> marks;
  final BodyPalette palette;

  @override
  void paint(Canvas canvas, Size size) =>
      BodyScene.paint(canvas, frame, marks, palette: palette);

  @override
  bool shouldRepaint(_BodyPainter old) =>
      old.frame != frame ||
      old.palette != palette ||
      old.marks.length != marks.length ||
      !Iterable.generate(marks.length).every((i) => old.marks[i] == marks[i]);
}

/// The marks drawn small: the part with the first mark, turned to face
/// them. Next to an entry's details, in History and in the report.
class BodyMapThumbnail extends StatefulWidget {
  const BodyMapThumbnail({
    super.key,
    required this.marks,
    this.size = 56,
    this.semanticLabel,
  });

  final List<BodyMark> marks;
  final double size;

  /// What a screen reader says; the marks in words when null.
  final String? semanticLabel;

  @override
  State<BodyMapThumbnail> createState() => _BodyMapThumbnailState();
}

class _BodyMapThumbnailState extends State<BodyMapThumbnail> {
  BodyModel? _model;
  BodyFrame? _frame;
  Object? _key;

  BodyFrame _frameFor(BodyModel model, Size size, BodyPalette palette) {
    final key = Object.hash(
      model.layer,
      Object.hashAll(widget.marks.map((m) => m.code)),
      size,
      palette,
    );
    if (key != _key || _frame == null) {
      _frame = BodyScene.frameFor(model, widget.marks, size, palette: palette);
      _key = key;
    }
    return _frame!;
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(BodyMapThumbnail old) {
    super.didUpdateWidget(old);
    if (BodyScene.layerOf(old.marks) != BodyScene.layerOf(widget.marks)) {
      _load();
    }
  }

  void _load() {
    final layer = BodyScene.layerOf(widget.marks);
    _model = BodyModel.loaded(layer);
    if (_model == null) {
      BodyModel.load(layer).then((m) {
        if (mounted && BodyScene.layerOf(widget.marks) == layer) {
          setState(() => _model = m);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = BodyPalette.of(theme.brightness);
    final model = _model;
    final size = Size.square(widget.size);
    return Semantics(
      image: true,
      label:
          widget.semanticLabel ??
          BodySpots.describeAll(widget.marks, defaultTranslate),
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.6,
          ),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        clipBehavior: Clip.antiAlias,
        child: model == null || widget.marks.isEmpty
            ? null
            : CustomPaint(
                size: size,
                painter: _BodyPainter(
                  _frameFor(model, size, palette),
                  BodyMarkView.group(widget.marks),
                  palette,
                ),
              ),
      ),
    );
  }
}
