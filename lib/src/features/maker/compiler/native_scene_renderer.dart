import 'dart:typed_data';
import 'dart:ui' as ui;

import 'native_face_input.dart';
import 'native_scene_input.dart';

/// Renders exported sprites and anchors without laying text out a second time.
abstract final class NativeSceneRenderer {
  static Future<NativeRgbaImage> render(
    NativeSceneInput scene, {
    required int Function(String source) valueFor,
  }) async {
    final values = <String, int>{};
    for (final number in scene.numbers) {
      final value = valueFor(number.source);
      if (value < 0 || value > NativeSources.values[number.source]!.maximum) {
        throw FormatException('Preview value outside ${number.source} range');
      }
      values[number.source] = value;
    }
    final owned = <NativeRgbaImage, ui.Image>{};
    Future<void> load(NativeRgbaImage image) async {
      if (!owned.containsKey(image)) owned[image] = await toImage(image);
    }

    try {
      await load(scene.background);
      for (final element in scene.elements) {
        if (element is NativeSceneImage) await load(element.image);
        if (element is NativeSceneNumber) {
          for (final digit in element.digits) {
            await load(digit);
          }
          if (element.unit != null) await load(element.unit!);
        }
      }
      return await _raster(scene.width, scene.height, (canvas) {
        canvas.drawImage(owned[scene.background]!, ui.Offset.zero, ui.Paint());
        for (final element in scene.elements) {
          if (element is NativeSceneImage) {
            canvas.drawImage(
              owned[element.image]!,
              ui.Offset(element.x.toDouble(), element.y.toDouble()),
              ui.Paint(),
            );
          }
          if (element is NativeSceneNumber) {
            var value = '${values[element.source]}';
            if (element.leadingZero) value = value.padLeft(element.count, '0');
            final width =
                value.length * element.digitWidth +
                (value.length - 1) * element.spacing +
                (element.unit?.width ?? 0);
            var x = switch (element.align) {
              'right' => element.x - width.toDouble(),
              'center' => element.x - width / 2,
              _ => element.x.toDouble(),
            };
            for (final digit in value.codeUnits) {
              canvas.drawImage(
                owned[element.digits[digit - 48]]!,
                ui.Offset(x, element.y.toDouble()),
                ui.Paint(),
              );
              x += element.digitWidth + element.spacing;
            }
            if (element.unit != null) {
              canvas.drawImage(
                owned[element.unit]!,
                ui.Offset(x - element.spacing, element.y.toDouble()),
                ui.Paint(),
              );
            }
          }
        }
      });
    } finally {
      for (final image in owned.values) {
        image.dispose();
      }
    }
  }

  static Future<NativeRgbaImage> resize(
    NativeRgbaImage source, {
    required int width,
    required int height,
  }) async {
    NativeFaceLimits.checkDimensions(width, height);
    if (source.width == width && source.height == height) return source;
    final image = await toImage(source);
    try {
      return await _raster(width, height, (canvas) {
        canvas.drawImageRect(
          image,
          ui.Rect.fromLTWH(
            0,
            0,
            source.width.toDouble(),
            source.height.toDouble(),
          ),
          ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
          ui.Paint()..filterQuality = ui.FilterQuality.high,
        );
      });
    } finally {
      image.dispose();
    }
  }

  static Future<Uint8List> png(NativeRgbaImage source) async {
    final image = await toImage(source);
    try {
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) {
        throw const FormatException('Cannot encode preview PNG');
      }
      return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
    } finally {
      image.dispose();
    }
  }

  /// Flutter raw image descriptors expect premultiplied RGBA. Device resources
  /// remain straight RGBA; converting a copy avoids altering exported pixels.
  static Future<ui.Image> toImage(NativeRgbaImage source) async {
    final pixels = Uint8List.fromList(source.rgba);
    for (var at = 0; at < pixels.length; at += 4) {
      for (var channel = 0; channel < 3; channel++) {
        pixels[at + channel] =
            (pixels[at + channel] * pixels[at + 3] + 127) ~/ 255;
      }
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = ui.ImageDescriptor.raw(
        buffer,
        width: source.width,
        height: source.height,
        pixelFormat: ui.PixelFormat.rgba8888,
      );
      codec = await descriptor.instantiateCodec();
      return (await codec.getNextFrame()).image;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  static Future<NativeRgbaImage> _raster(
    int width,
    int height,
    void Function(ui.Canvas) draw,
  ) async {
    NativeFaceLimits.checkDimensions(width, height);
    final recorder = ui.PictureRecorder();
    try {
      draw(ui.Canvas(recorder));
    } catch (_) {
      recorder.endRecording().dispose();
      rethrow;
    }
    final picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = await picture.toImage(width, height);
      final data = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      if (data == null) {
        throw const FormatException('Cannot read preview pixels');
      }
      return NativeRgbaImage(
        width: width,
        height: height,
        rgba: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } finally {
      image?.dispose();
      picture.dispose();
    }
  }
}
