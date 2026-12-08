import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../domain/maker_domain.dart';

/// Preserve the intrinsic ARGB alpha when applying component opacity.
Color makerColor(int argb, double opacity) {
  final color = Color(argb);
  return color.withValues(alpha: color.a * opacity);
}

void paintMakerImage({
  required Canvas canvas,
  required Rect rect,
  required ui.Image image,
  MakerImageCrop crop = const MakerImageCrop(),
  double opacity = 1,
}) {
  final source = crop.sourceRect(
    sourceWidth: image.width.toDouble(),
    sourceHeight: image.height.toDouble(),
    targetWidth: rect.width,
    targetHeight: rect.height,
  );
  canvas.drawImageRect(
    image,
    Rect.fromLTWH(source.x, source.y, source.width, source.height),
    rect,
    Paint()
      ..filterQuality = FilterQuality.high
      ..color = Color.fromRGBO(255, 255, 255, opacity),
  );
}
