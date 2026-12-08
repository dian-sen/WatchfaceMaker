import 'dart:ui' as ui;

import 'native_scene_renderer.dart';

import 'package:material_ui/material_ui.dart';

import '../domain/maker_domain.dart';
import '../presentation/maker_preview_data.dart';
import '../presentation/maker_image_painter.dart';
import '../presentation/maker_text_metrics.dart';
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
    MakerPreviewData previewData = const MakerPreviewData(),
    int? previewWidth,
    int? previewHeight,
  }) async {
    previewData.validate();
    final layers = MakerProjectSceneAdapter.validate(project);
    for (final c in layers) {
      for (final id in c.referencedAssetIds) {
        final image = images[id];
        if (image == null || !project.assets.any((a) => a.id == id)) {
          throw FormatException('组件 ${c.id} 的图片未加载');
        }
        final table = c.digitImages;
        if (table != null &&
            table.assetIds.contains(id) &&
            (image.width != table.width || image.height != table.height)) {
          throw const FormatException('数字图片未按原始尺寸载入');
        }
        final unit = c.unitImage;
        if (unit != null &&
            unit.assetId == id &&
            (image.width != unit.width || image.height != unit.height)) {
          throw const FormatException('单位图片未按原始尺寸载入');
        }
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

    TextPainter text(MakerComponent c, String value) => MakerTextMetrics.text(
      c,
      value,
      color: makerColor(c.style.color, c.style.opacity),
    );
    Future<NativeRgbaImage> staticLayer(MakerComponent c) async {
      final pixels = MakerProjectSceneAdapter.pixelBounds(c.rect);
      final w = pixels.width, h = pixels.height;
      TextPainter? painter;
      try {
        if (c.type == MakerComponentType.text) {
          painter = text(c, c.text);
          final size = MakerTextMetrics.textSize(c, painter);
          if (size.width > c.rect.width || size.height > c.rect.height) {
            throw const FormatException('文字放不下，请缩小字号或放大组件');
          }
        }
        return await raster(w, h, (canvas) {
          // Preserve logical text fit and crop geometry when edge quantization
          // changes the resource size by a fraction of a pixel.
          canvas.scale(w / c.rect.width, h / c.rect.height);
          final rect = Rect.fromLTWH(0, 0, c.rect.width, c.rect.height);
          canvas.clipRect(rect);
          if (painter != null) {
            MakerTextMetrics.paintText(canvas, c, painter);
          } else {
            if (c.type == MakerComponentType.background ||
                c.type == MakerComponentType.image) {
              canvas.drawRect(
                rect,
                Paint()
                  ..color = makerColor(
                    c.type == MakerComponentType.background
                        ? c.style.color
                        : c.style.backgroundColor,
                    c.style.opacity,
                  ),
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
      final layout = MakerTextMetrics.numberLayout(
        c,
        color: makerColor(c.style.color, c.style.opacity),
      )!;
      try {
        final dw = layout.digitWidth, h = layout.height;
        final frames = <NativeRgbaImage>[];
        for (var digit = 0; digit < 10; digit++) {
          frames.add(
            await raster(
              dw,
              h,
              (canvas) => layout.paintDigit(canvas, c, digit, images: images),
            ),
          );
        }
        glyphs[c.id] = frames;
        if (layout.markerWidth > 0) {
          final image = await raster(
            layout.markerWidth,
            h,
            (canvas) => layout.paintMarker(canvas, c, images: images),
          );
          if (c.hasNumberOptions) {
            units[c.id] = image;
          } else {
            separators[c.id] = List.filled(sources.length - 1, image);
          }
        }
      } finally {
        layout.dispose();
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
    // The preview and resource sprites share the same native digit renderer.
    final fullPreview = await NativeSceneRenderer.render(
      scene,
      valueFor: previewData.sourceValue,
    );
    final embeddedPreview = previewWidth == null && previewHeight == null
        ? fullPreview
        : await NativeSceneRenderer.resize(
            fullPreview,
            width: previewWidth ?? fullPreview.width,
            height: previewHeight ?? fullPreview.height,
          );
    return NativeSceneInput(
      width: scene.width,
      height: scene.height,
      id: scene.id,
      name: scene.name,
      preview: embeddedPreview,
      background: background,
      elements: scene.elements,
    );
  }
}
