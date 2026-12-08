import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../domain/maker_domain.dart';
import 'native_face_input.dart';
import '../presentation/maker_canvas.dart';
import '../presentation/maker_fonts.dart';

/// Explicit basic IR subset. Unsupported visible data is never silently baked.
abstract final class MakerProjectRasterizer {
  static MakerComponent validate(WatchfaceProject project) {
    if (!project.profile.isKnown) {
      throw const FormatException('暂不支持该机型的实验编译');
    }
    final visible = project.sortedComponents.where((c) => c.visible).toList();
    final times = visible
        .where((c) => c.type == MakerComponentType.time)
        .toList();
    if (times.length != 1 ||
        visible.any(
          (c) =>
              c.type != MakerComponentType.time &&
              c.type != MakerComponentType.background,
        )) {
      throw const FormatException('基础编译只支持一个时间组件和背景；请移除其他可见组件');
    }
    final time = times.single;
    if (visible.any((c) => c.unitImage != null)) {
      throw const FormatException('基础 IR 不支持图片单位，请使用候选 BIN 编译');
    }
    if (visible.any((c) => c.digitImages != null)) {
      throw const FormatException('基础 IR 不支持自定义数字图片，请使用候选 BIN 编译');
    }
    if (!const ['', 'HH:mm'].contains(time.format) ||
        time.style.opacity != 1 ||
        time.style.backgroundColor != 0 ||
        time.assetId != null) {
      throw const FormatException('仅支持不透明24小时HH:mm时间，暂不支持附加效果');
    }
    if (time.rect.x < 0 ||
        time.rect.y < 0 ||
        time.rect.right > project.profile.width ||
        time.rect.bottom > project.profile.height ||
        time.style.fontSize < 8 ||
        time.style.fontSize > 120) {
      throw const FormatException('时间组件超出画布或字号范围');
    }
    if (visible.where((c) => c.type == MakerComponentType.background).length !=
            1 ||
        visible.first.type != MakerComponentType.background) {
      throw const FormatException('需要一个位于时间下方的背景');
    }
    final bg = visible.first;
    if (bg.rect.x != 0 ||
        bg.rect.y != 0 ||
        bg.rect.width != project.profile.width ||
        bg.rect.height != project.profile.height ||
        bg.style.opacity != 1) {
      throw const FormatException('背景必须完整覆盖画布且不透明');
    }
    return time;
  }

  static Future<NativeFaceInput> rasterize(
    WatchfaceProject project, {
    required String nativeId,
    Map<String, ui.Image> images = const {},
  }) async {
    final time = validate(project);
    final bg = project.sortedComponents.firstWhere((c) => c.visible);
    if (bg.assetId != null && !images.containsKey(bg.assetId)) {
      throw const FormatException('背景照片未加载，无法编译');
    }
    final painters = <TextPainter>[];
    TextPainter text(String value) {
      final p = TextPainter(
        text: TextSpan(
          text: value,
          style: TextStyle(
            color: Color(time.style.color),
            fontSize: time.style.fontSize,
            fontFamily: MakerFonts.resolve(time.style.fontFamily),
            fontWeight: time.style.bold ? FontWeight.w700 : FontWeight.w400,
            height: 1,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      painters.add(p);
      return p;
    }

    try {
      final digits = List.generate(10, (i) => text('$i'));
      final colon = text(':');
      final width = digits.map((p) => p.width.ceil()).reduce(math.max);
      final height = math.max(
        colon.height.ceil(),
        digits.map((p) => p.height.ceil()).reduce(math.max),
      );
      final colonWidth = colon.width.ceil();
      final total = 4 * width + colonWidth;
      if (total > time.rect.width || height > time.rect.height) {
        throw FormatException(
          '时间组件框不足以容纳数字：需要 $total×$height，现有 ${time.rect.width}×${time.rect.height}',
        );
      }
      final left =
          time.rect.x +
          switch (time.style.alignment) {
            'left' => 0.0,
            'right' => time.rect.width - total,
            _ => (time.rect.width - total) / 2,
          };
      final x = left.round(),
          y = (time.rect.y + (time.rect.height - height) / 2).round();
      final glyphs = <NativeRgbaImage>[];
      for (final p in digits) {
        glyphs.add(
          await _raster(width, height, (canvas) {
            p.paint(
              canvas,
              Offset((width - p.width) / 2, (height - p.height) / 2),
            );
          }),
        );
      }
      final background = await _raster(
        project.profile.width,
        project.profile.height,
        (canvas) {
          final bounds = Rect.fromLTWH(
            0,
            0,
            project.profile.width.toDouble(),
            project.profile.height.toDouble(),
          );
          canvas.drawRect(bounds, Paint()..color = Color(bg.style.color));
          if (bg.assetId != null) {
            paintMakerImage(
              canvas: canvas,
              rect: bounds,
              image: images[bg.assetId]!,
              crop: bg.crop,
            );
          }
          colon.paint(
            canvas,
            Offset((x + 2 * width).toDouble(), y + (height - colon.height) / 2),
          );
        },
      );
      final preview = await _raster(
        project.profile.width,
        project.profile.height,
        (canvas) {
          MakerCanvasPainter(
            document: project,
            data: const MakerPreviewData(),
            images: images,
          ).paint(
            canvas,
            Size(
              project.profile.width.toDouble(),
              project.profile.height.toDouble(),
            ),
          );
        },
      );
      return NativeFaceInput(
        nativeWidth: project.profile.width,
        nativeHeight: project.profile.height,
        id: nativeId,
        name: project.name,
        background: background,
        preview: preview,
        digits: glyphs,
        hourX: x,
        hourY: y,
        minuteX: x + 2 * width + colonWidth,
        minuteY: y,
      );
    } finally {
      for (final p in painters) {
        p.dispose();
      }
    }
  }

  static Future<NativeRgbaImage> _raster(
    int width,
    int height,
    void Function(Canvas) paint,
  ) async {
    final recorder = ui.PictureRecorder();
    paint(Canvas(recorder));
    final picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = await picture.toImage(width, height);
      final pixels = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (pixels == null) throw StateError('无法光栅化资源');
      return NativeRgbaImage(
        width: width,
        height: height,
        rgba: pixels.buffer.asUint8List(
          pixels.offsetInBytes,
          pixels.lengthInBytes,
        ),
      );
    } finally {
      image?.dispose();
      picture.dispose();
    }
  }
}
