import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:advice_log/services/body_map/body_marks.dart';
import 'package:advice_log/services/body_map/body_mesh.dart';
import 'package:advice_log/services/body_map/body_view.dart';
import 'package:flutter/painting.dart';

/// Draws the body with its marks: the same picture in the map, on the
/// entry, in History and in the doctor's report.
class BodyScene {
  const BodyScene._();

  /// The skin of [frame], then each mark in sight: a warm dot with a
  /// light ring ([radius] on screen), or a soft patch for an area.
  static void paint(
    Canvas canvas,
    BodyFrame frame,
    Iterable<BodyMark> marks, {
    BodyPalette? palette,
    double radius = 7,
  }) {
    final pal = palette ?? BodyPalette.light;
    frame.paint(canvas);
    for (final m in marks) {
      if (!frame.sees(m.point, m.normal)) continue;
      final (c, _) = frame.project(m.point);
      if (m.area) {
        // About 3 cm across on the skin, never smaller than the dot.
        final r = math.max(radius * 1.6, 0.03 * frame.scale);
        canvas.drawCircle(
          c,
          r,
          Paint()..color = pal.mark.withValues(alpha: 0.38),
        );
        canvas.drawCircle(
          c,
          r,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = math.max(1.2, radius * 0.22)
            ..color = pal.mark.withValues(alpha: 0.85),
        );
        continue;
      }
      canvas.drawCircle(
        c,
        radius + math.max(1.5, radius * 0.3),
        Paint()..color = pal.ring,
      );
      canvas.drawCircle(c, radius, Paint()..color = pal.mark);
    }
  }

  /// The frame that best shows [marks] in a [size] box (see
  /// [BodyMarkView.cameraFor]), on [model] (the layer of the first mark).
  static BodyFrame frameFor(
    BodyModel model,
    List<BodyMark> marks,
    Size size, {
    BodyPalette? palette,
  }) {
    final (hidden, hiddenSide) = BodyMarkView.hiddenFor(marks);
    final shown = BodyMarkView.group(marks);
    final closeUp = shown.isEmpty
        ? null
        : model.closeUpFor(
            shown.first.zone.id,
            shown.first.zone.sided ? shown.first.side : null,
          );
    return BodyFrame.build(
      model,
      BodyMarkView.cameraFor(marks),
      size,
      closeUp: closeUp,
      hidden: hidden,
      hiddenSide: hiddenSide,
      palette: palette,
    );
  }

  /// The layer [marks] were made on.
  static BodyLayer layerOf(List<BodyMark> marks) =>
      marks.isEmpty ? BodyLayer.muscles : marks.first.layer;

  /// [marks] drawn offscreen as a PNG of [size] logical pixels at
  /// [pixelRatio], on a [background] (transparent when null): for the
  /// PDF. Only the first part's marks (see [BodyMarkView.group]).
  static Future<Uint8List> png(
    List<BodyMark> marks, {
    Size size = const Size(180, 180),
    double pixelRatio = 3,
    Color? background,
    BodyPalette? palette,
  }) async {
    final model = await BodyModel.load(layerOf(marks));
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(pixelRatio);
    if (background != null) {
      canvas.drawRect(Offset.zero & size, Paint()..color = background);
    }
    final frame = frameFor(model, marks, size, palette: palette);
    paint(
      canvas,
      frame,
      BodyMarkView.group(marks),
      palette: palette ?? BodyPalette.light,
      radius: math.max(4, size.shortestSide / 28),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(
      (size.width * pixelRatio).round(),
      (size.height * pixelRatio).round(),
    );
    picture.dispose();
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }
}
