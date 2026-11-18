import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../domain/maker_domain.dart';
import '../presentation/maker_canvas.dart';
import '../presentation/maker_fonts.dart';
import 'maker_project_scene_adapter.dart';
import 'native_face_input.dart';
import 'native_scene_input.dart';

/// Real project -> per-component glyphs and static layers. No installer access.
/// Caller owns input ui.Images; all temporary pictures/images are disposed.
abstract final class MakerSceneRasterizer {
  static Future<NativeSceneInput> rasterize(
    WatchfaceProject project, {
    required String nativeId,
    Map<String, ui.Image> images = const {},
  }) async {
    final layers = MakerProjectSceneAdapter.validate(project);
    for (final c in layers) {
      if (c.assetId != null &&
          (!images.containsKey(c.assetId) ||
              !project.assets.any((a) => a.id == c.assetId))) {
        throw FormatException('组件 ${c.id} 的图片未加载');
      }
    }
    var allocated = 0;
    Future<NativeRgbaImage> raster(
      int w,
      int h,
      void Function(Canvas) draw,
    ) async {
      NativeFaceLimits.checkDimensions(w, h);
      allocated += w * h * 4;
      if (allocated > NativeFaceLimits.maxPackageBytes) {
        throw const FormatException('光栅资源超过8MiB预算');
      }
      final recorder = ui.PictureRecorder();
      try {
        draw(Canvas(recorder));
      } catch (_) {
        recorder.endRecording().dispose();
        rethrow;
      }
      final picture = recorder.endRecording();
      ui.Image? image;
      try {
        image = await picture.toImage(w, h);
        final bytes = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        if (bytes == null) {
          throw const FormatException('无法读取光栅像素');
        }
        return NativeRgbaImage(
          width: w,
          height: h,
          rgba: bytes.buffer.asUint8List(
            bytes.offsetInBytes,
            bytes.lengthInBytes,
          ),
        );
      } finally {
        image?.dispose();
        picture.dispose();
      }
    }

    TextPainter text(MakerComponent c, String value) => TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          color: Color(c.style.color).withValues(alpha: c.style.opacity),
          fontSize: c.style.fontSize,
          fontFamily: MakerFonts.resolve(c.style.fontFamily),
          fontWeight: c.style.bold ? FontWeight.w700 : FontWeight.w400,
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    Future<NativeRgbaImage> staticLayer(MakerComponent c) async {
      final w = c.rect.width.round(), h = c.rect.height.round();
      TextPainter? painter;
      try {
        if (c.type == MakerComponentType.text) {
          painter = text(c, c.text);
          if (painter.width > c.rect.width || painter.height > c.rect.height) {
            throw const FormatException('文字放不下，请缩小字号或放大组件');
          }
        }
        return await raster(w, h, (canvas) {
          final rect = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
          canvas.clipRect(rect);
          if (painter != null) {
            final x = switch (c.style.alignment) {
              'left' => 0.0,
              'right' => w - painter.width,
              _ => (w - painter.width) / 2,
            };
            painter.paint(canvas, Offset(x, (h - painter.height) / 2));
          } else {
            if (c.type == MakerComponentType.background) {
              canvas.drawRect(
                rect,
                Paint()
                  ..color = Color(c.style.color)
                      .withValues(alpha: c.style.opacity),
              );
            }
            if (c.assetId != null) {
              paintMakerImage(
                canvas: canvas,
                rect: rect,
                image: images[c.assetId]!,
                crop: c.crop,
                opacity: c.style.opacity,
              );
            }
          }
        });
      } finally {
        painter?.dispose();
      }
    }

    final background = await staticLayer(layers.first);
    final statics = <String, NativeRgbaImage>{},
        glyphs = <String, List<NativeRgbaImage>>{},
        separators = <String, List<NativeRgbaImage>>{},
        units = <String, NativeRgbaImage>{};
    for (final c in layers.skip(1)) {
      final sources = MakerProjectSceneAdapter.sources(c);
      if (sources.isEmpty) {
        statics[c.id] = await staticLayer(c);
        continue;
      }
      final digits = List.generate(10, (i) => text(c, '$i'));
      final symbol = c.type == MakerComponentType.time
          ? ':'
          : c.type == MakerComponentType.date
          ? (c.format == 'yyyy-MM-dd' ? '-' : '/')
          : c.type == MakerComponentType.battery
          ? '%'
          : null;
      final marker = symbol == null ? null : text(c, symbol);
      try {
        final dw = digits.map((d) => d.width.ceil()).reduce(math.max);
        final h = math.max(
          digits.map((d) => d.height.ceil()).reduce(math.max),
          marker?.height.ceil() ?? 0,
        );
        final frames = <NativeRgbaImage>[];
        for (final digit in digits) {
          frames.add(
            await raster(
              dw,
              h,
              (canvas) =>
                  digit.paint(canvas, Offset((dw - digit.width) / 2, 0)),
            ),
          );
        }
        glyphs[c.id] = frames;
        if (marker != null) {
          final image = await raster(
            math.max(1, marker.width.ceil()),
            h,
            (canvas) => marker.paint(canvas, Offset.zero),
          );
          if (c.type == MakerComponentType.battery) {
            units[c.id] = image;
          } else {
            separators[c.id] = List.filled(sources.length - 1, image);
          }
        }
      } finally {
        for (final p in digits) {
          p.dispose();
        }
        marker?.dispose();
      }
    }
    final scene = MakerProjectSceneAdapter.adapt(
      project,
      nativeId: nativeId,
      background: background,
      preview: background,
      staticLayers: statics,
      numberGlyphs: glyphs,
      separators: separators,
      units: units,
    );
    // Preview the SAME fixed-width sprites and anchors, not system text layout.
    final owned = <NativeRgbaImage, ui.Image>{};
    Future<ui.Image> load(NativeRgbaImage image) async {
      if (owned.containsKey(image)) return owned[image]!;
      // Device resources are straight RGBA; Flutter's rgba8888 decoder expects
      // premultiplied alpha. Convert a temporary copy, never the exported bytes.
      final pixels = Uint8List.fromList(image.rgba);
      for (var p = 0; p < pixels.length; p += 4) {
        final a = pixels[p + 3];
        for (var channel = 0; channel < 3; channel++) {
          pixels[p + channel] = (pixels[p + channel] * a + 127) ~/ 255;
        }
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
      final descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: image.width,
        height: image.height,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      ui.Codec? codec;
      try {
        codec = await descriptor.instantiateCodec();
        final frame = await codec.getNextFrame();
        owned[image] = frame.image;
        return frame.image;
      } finally {
        codec?.dispose();
        descriptor.dispose();
        buffer.dispose();
      }
    }

    try {
      await load(background);
      for (final e in scene.elements) {
        if (e is NativeSceneImage) {
          await load(e.image);
        }
        if (e is NativeSceneNumber) {
          for (final g in e.digits) {
            await load(g);
          }
          if (e.unit != null) await load(e.unit!);
        }
      }
      final preview = await raster(scene.width, scene.height, (canvas) {
        canvas.drawImage(owned[background]!, Offset.zero, Paint());
        const sample = {
          'hour': 10,
          'minute': 8,
          'year': 2026,
          'month': 11,
          'day': 18,
          'battery': 86,
          'steps': 6280,
        };
        for (final e in scene.elements) {
          if (e is NativeSceneImage) {
            canvas.drawImage(
              owned[e.image]!,
              Offset(e.x.toDouble(), e.y.toDouble()),
              Paint(),
            );
          }
          if (e is NativeSceneNumber) {
            var value = '${sample[e.source]!}';
            if (e.leadingZero) value = value.padLeft(e.count, '0');
            final w =
                value.length * e.digitWidth +
                (value.length - 1) * e.spacing +
                (e.unit?.width ?? 0);
            var x = switch (e.align) {
              'right' => e.x - w.toDouble(),
              'center' => e.x - w / 2,
              _ => e.x.toDouble(),
            };
            for (final d in value.codeUnits) {
              canvas.drawImage(
                owned[e.digits[d - 48]]!,
                Offset(x, e.y.toDouble()),
                Paint(),
              );
              x += e.digitWidth + e.spacing;
            }
            if (e.unit != null) {
              canvas.drawImage(
                owned[e.unit]!,
                Offset(x - e.spacing, e.y.toDouble()),
                Paint(),
              );
            }
          }
        }
      });
      return NativeSceneInput(
        width: scene.width,
        height: scene.height,
        id: scene.id,
        name: scene.name,
        preview: preview,
        background: background,
        elements: scene.elements,
      );
    } finally {
      for (final image in owned.values) {
        image.dispose();
      }
    }
  }
}
