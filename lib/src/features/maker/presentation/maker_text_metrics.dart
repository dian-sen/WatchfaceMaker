import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../compiler/maker_project_scene_adapter.dart';
import '../compiler/native_scene_input.dart';
import '../domain/maker_domain.dart';
import 'maker_fonts.dart';

/// Text geometry shared by diagnostics and the candidate resource rasterizer.
abstract final class MakerTextMetrics {
  /// The caller owns and disposes this painter.
  static TextPainter text(
    MakerComponent c,
    String value, {
    Color? color,
    double maxWidth = double.infinity,
    TextAlign textAlign = TextAlign.left,
  }) => TextPainter(
    text: TextSpan(
      text: value,
      style: TextStyle(
        color: color,
        fontSize: c.style.fontSize,
        letterSpacing: c.type == MakerComponentType.text
            ? c.style.letterSpacing
            : 0,
        fontFamily: MakerFonts.resolve(c.style.fontFamily),
        fontWeight: c.style.bold ? FontWeight.w700 : FontWeight.w400,
        height: 1,
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: textAlign,
    maxLines: 1,
  )..layout(maxWidth: maxWidth);

  /// Natural occupied size after rotating; the component frame is unchanged.
  static Size textSize(MakerComponent c, TextPainter painter) {
    c.validateTextRotation();
    return c.style.textRotation == 90 || c.style.textRotation == 270
        ? Size(painter.height, painter.width)
        : Size(painter.width, painter.height);
  }

  /// Paint in the unrotated local viewport, then rotate clockwise into the frame.
  /// Horizontal alignment is defined before rotation. The caller owns painter.
  static void paintText(
    Canvas canvas,
    MakerComponent c,
    TextPainter painter, {
    Offset origin = Offset.zero,
  }) {
    c.validateTextRotation();
    final rotation = c.style.textRotation;
    final swapped = rotation == 90 || rotation == 270;
    final width = swapped ? c.rect.height : c.rect.width;
    final height = swapped ? c.rect.width : c.rect.height;
    final x = switch (c.style.alignment) {
      'left' => 0.0,
      'right' => width - painter.width,
      _ => (width - painter.width) / 2,
    };
    final y = (height - painter.height) / 2;
    canvas.save();
    try {
      canvas.clipRect(
        Rect.fromLTWH(origin.dx, origin.dy, c.rect.width, c.rect.height),
      );
      if (rotation == 0) {
        painter.paint(canvas, origin + Offset(x, y));
      } else {
        canvas.translate(
          origin.dx + c.rect.width / 2,
          origin.dy + c.rect.height / 2,
        );
        canvas.rotate(rotation * math.pi / 180);
        canvas.translate(-width / 2, -height / 2);
        painter.paint(canvas, Offset(x, y));
      }
    } finally {
      canvas.restore();
    }
  }

  /// Candidate-supported formats use the same cells in diagnostics and export.
  /// A 12-hour clock can opt in for editing only; export still rejects it.
  /// The caller owns and disposes a non-null result.
  static MakerNumberTextLayout? numberLayout(
    MakerComponent c, {
    Color? color,
    bool editingOnly = false,
  }) {
    final supported = switch (c.type) {
      MakerComponentType.time =>
        const ['', 'HH:mm', 'HH:mm:ss'].contains(c.format) ||
            editingOnly && const ['hh:mm', 'hh:mm:ss'].contains(c.format),
      MakerComponentType.date => const [
        '',
        'MM/dd',
        'dd/MM',
        'yyyy-MM-dd',
      ].contains(c.format),
      MakerComponentType.seconds ||
      MakerComponentType.battery ||
      MakerComponentType.steps => c.format.isEmpty,
      _ => false,
    };
    if (!supported) return null;
    c.validateDigitImages();
    c.validateNumberOptions();
    final sources = MakerProjectSceneAdapter.sources(c);
    final digits = <TextPainter>[];
    TextPainter? marker;
    try {
      if (c.digitImages == null) {
        for (var i = 0; i < 10; i++) {
          digits.add(text(c, '$i', color: color));
        }
      }
      final symbol = switch (c.type) {
        MakerComponentType.time => ':',
        MakerComponentType.date => c.format == 'yyyy-MM-dd' ? '-' : '/',
        MakerComponentType.battery || MakerComponentType.steps =>
          c.effectiveUnitText.isEmpty ? null : c.effectiveUnitText,
        _ => null,
      };
      if (symbol != null) marker = text(c, symbol, color: color);
      final unitImage = c.unitImage;
      final table = c.digitImages;
      final digitHeight = table == null
          ? digits.map((d) => d.height.ceil()).reduce(math.max)
          : c.style.fontSize.ceil();
      final height = unitImage != null
          ? digitHeight
          : math.max(digitHeight, marker?.height.ceil() ?? 0);
      final digitWidth = table == null
          ? digits.map((d) => d.width.ceil()).reduce(math.max)
          : (height * table.width / table.height).ceil();
      final markerWidth = unitImage != null
          ? math.max(1, (height * unitImage.width / unitImage.height).ceil())
          : marker == null
          ? 0
          : math.max(1, marker.width.ceil());
      final digitCount = sources.fold<int>(
        0,
        (sum, source) => sum + NativeSources.values[source]!.digits,
      );
      final markerCount = c.hasNumberOptions ? 1 : sources.length - 1;
      return MakerNumberTextLayout._(
        digits: List.unmodifiable(digits),
        marker: marker,
        digitWidth: digitWidth,
        height: height,
        markerWidth: markerWidth,
        spacing: c.style.digitSpacing,
        centeredSingleSource:
            sources.length == 1 && c.style.alignment == 'center',
        width:
            digitCount * digitWidth +
            (digitCount - sources.length) * c.style.digitSpacing +
            markerCount * markerWidth,
      );
    } catch (_) {
      for (final digit in digits) {
        digit.dispose();
      }
      marker?.dispose();
      rethrow;
    }
  }
}

/// Owns the ten equal-cell digit painters and an optional separator/unit painter.
final class MakerNumberTextLayout {
  const MakerNumberTextLayout._({
    required this.digits,
    required this.marker,
    required this.digitWidth,
    required this.height,
    required this.markerWidth,
    required this.spacing,
    required this.centeredSingleSource,
    required this.width,
  });

  final List<TextPainter> digits;
  final TextPainter? marker;
  final int digitWidth, height, markerWidth, spacing, width;
  final bool centeredSingleSource;
  // Native center anchors are integers. An odd maximum width needs one spare
  // pixel so neither half-pixel edge escapes the component frame.
  int get requiredWidth =>
      centeredSingleSource && width.isOdd ? width + 1 : width;
  Size get size => Size(requiredWidth.toDouble(), height.toDouble());

  /// Synchronous fallback for editing-only effects. Uses the native cell and
  /// anchor rules instead of applying TextStyle.letterSpacing to a whole clock.
  void paint(
    Canvas canvas,
    MakerComponent component, {
    required int canvasWidth,
    required int Function(String source) valueFor,
    Map<String, ui.Image> images = const {},
  }) {
    final sources = MakerProjectSceneAdapter.sources(component);
    final pixels = MakerProjectSceneAdapter.pixelBounds(component.rect);
    final y = pixels.y + ((pixels.height - height) / 2).round();
    var x =
        (pixels.x +
                switch (component.style.alignment) {
                  'left' => 0,
                  'right' => pixels.width - width,
                  _ => ((pixels.width - width) / 2).round(),
                })
            .toDouble();
    String digitsFor(String source, {required bool leadingZero}) {
      var value = valueFor(source);
      if (source == 'hour' && component.format.startsWith('hh')) {
        value = value % 12 == 0 ? 12 : value % 12;
      }
      final text = '$value';
      return leadingZero
          ? text.padLeft(NativeSources.values[source]!.digits, '0')
          : text;
    }

    void drawDigits(String text) {
      for (var i = 0; i < text.length; i++) {
        paintDigit(
          canvas,
          component,
          text.codeUnitAt(i) - 48,
          origin: Offset(x, y.toDouble()),
          images: images,
        );
        x += digitWidth;
        if (i < text.length - 1) x += spacing;
      }
    }

    if (sources.length == 1) {
      final value = digitsFor(
        sources.single,
        leadingZero: component.padsWithZero,
      );
      final actualWidth =
          value.length * digitWidth +
          (value.length - 1) * spacing +
          markerWidth;
      if (component.style.alignment == 'right') {
        x = (pixels.x + pixels.width - actualWidth).toDouble();
      } else if (component.style.alignment == 'center') {
        final halfWidth = (width + 1) ~/ 2;
        var anchor = (pixels.x + pixels.width / 2).round();
        final minimum = math.max(pixels.x + halfWidth, halfWidth);
        final maximum = math.min(
          pixels.x + pixels.width - halfWidth,
          canvasWidth - halfWidth,
        );
        if (minimum <= maximum) {
          anchor = anchor.clamp(minimum, maximum);
        }
        x = anchor - actualWidth / 2;
      } else {
        x = pixels.x.toDouble();
      }
      drawDigits(value);
      paintMarker(
        canvas,
        component,
        origin: Offset(x, y.toDouble()),
        images: images,
      );
      return;
    }
    for (var i = 0; i < sources.length; i++) {
      drawDigits(digitsFor(sources[i], leadingZero: true));
      if (i < sources.length - 1) {
        paintMarker(
          canvas,
          component,
          origin: Offset(x, y.toDouble()),
          images: images,
        );
        x += markerWidth;
      }
    }
  }

  /// Shared text separator/image unit painting for fallback and native resources.
  /// Images are borrowed from the caller and never disposed by this layout.
  void paintMarker(
    Canvas canvas,
    MakerComponent component, {
    Offset origin = Offset.zero,
    Map<String, ui.Image> images = const {},
  }) {
    final unit = component.unitImage;
    if (unit == null) {
      marker?.paint(canvas, origin);
      return;
    }
    final image = images[unit.assetId];
    if (image == null) return;
    if (image.width != unit.width || image.height != unit.height) {
      throw const FormatException('单位图片未按原始尺寸载入');
    }
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      origin & Size(markerWidth.toDouble(), height.toDouble()),
      Paint()
        ..color = Color.fromRGBO(255, 255, 255, component.style.opacity)
        ..filterQuality = FilterQuality.high,
    );
  }

  /// Draw one native-sized cell, retaining image RGB and multiplying only alpha.
  /// Missing images stay empty in the editing fallback; candidate export checks
  /// that every declared image has loaded before it reaches this method.
  void paintDigit(
    Canvas canvas,
    MakerComponent component,
    int digit, {
    Offset origin = Offset.zero,
    Map<String, ui.Image> images = const {},
  }) {
    final table = component.digitImages;
    if (table == null) {
      final painter = digits[digit];
      painter.paint(
        canvas,
        origin + Offset((digitWidth - painter.width) / 2, 0),
      );
      return;
    }
    final image = images[table.assetIds[digit]];
    if (image == null) return;
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      origin & Size(digitWidth.toDouble(), height.toDouble()),
      Paint()
        ..color = Color.fromRGBO(255, 255, 255, component.style.opacity)
        ..filterQuality = FilterQuality.high,
    );
  }

  void dispose() {
    for (final digit in digits) {
      digit.dispose();
    }
    marker?.dispose();
  }
}
