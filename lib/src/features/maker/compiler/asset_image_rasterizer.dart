import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:image/image.dart' as image;

import 'native_face_input.dart';

/// Bounded, synchronous photo input for the maker compiler. Call with bytes from
/// the trusted UI/repository, never a user-supplied filesystem path. Run off the
/// UI isolate when decoding large photos. No repository or filesystem access.
abstract final class AssetImageRasterizer {
  static const maxInputBytes = 8 * 1024 * 1024;
  static const maxSourceEdge = 4096;
  static const maxSourcePixels = 8000000;
  static const maxOutputPixels = 1000000;

  /// Validate one static PNG/JPEG without decoding all pixels. This is used
  /// before showing an interactive crop dialog, so canceling never writes an
  /// unreferenced asset to the project directory.
  static ({String mime, int width, int height}) inspect(
    Uint8List bytes, {
    int? maxEdge,
  }) {
    if (bytes.isEmpty || bytes.length > maxInputBytes) {
      throw const FormatException('图片为空或超过 8MB');
    }
    try {
      final data = ByteData.sublistView(bytes);
      final png =
          bytes.length >= 8 &&
          data.getUint32(0) == 0x89504e47 &&
          data.getUint32(4) == 0x0d0a1a0a;
      final dimensions = png
          ? _png(bytes, maxEdge: maxEdge)
          : _jpeg(bytes, maxEdge: maxEdge);
      return (
        mime: png ? 'image/png' : 'image/jpeg',
        width: dimensions.$1,
        height: dimensions.$2,
      );
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('图片无效或超过资源限制');
    }
  }

  /// Decode one static PNG/JPEG and center-cover it into straight RGBA pixels.
  /// The result can be stored under the asset ID in the compiler's photo map.
  /// Invalid data and exceeded hard limits throw [FormatException].
  static NativeRgbaImage rasterize(
    Uint8List bytes, {
    required int width,
    required int height,
  }) {
    NativeFaceLimits.checkDimensions(width, height);
    if (width * height > maxOutputPixels) {
      throw const FormatException('照片输出超过 1MP');
    }
    if (bytes.isEmpty || bytes.length > maxInputBytes) {
      throw const FormatException('图片为空或超过 8MB');
    }
    try {
      // The repository codec is library-private. Keep its whitelist, CRC and
      // bounded inflate policy here without widening the repository API.
      final png =
          bytes.length >= 8 &&
          ByteData.sublistView(bytes).getUint32(0) == 0x89504e47 &&
          ByteData.sublistView(bytes).getUint32(4) == 0x0d0a1a0a;
      final dimensions = png ? _png(bytes) : _jpeg(bytes);
      final decoded = png ? image.decodePng(bytes) : image.decodeJpg(bytes);
      if (decoded == null ||
          decoded.numFrames != 1 ||
          decoded.width != dimensions.$1 ||
          decoded.height != dimensions.$2) {
        throw const FormatException('图片解码失败或包含多帧');
      }
      // Apply JPEG EXIF orientation before calculating the centered cover box.
      final source = image
          .bakeOrientation(decoded)
          .convert(format: image.Format.uint8, numChannels: 4);
      return _cover(source, width, height);
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('图片无效或超过资源限制');
    }
  }

  static void _dimensions(int width, int height, {int? maxEdge}) {
    if (maxEdge != null && (width > maxEdge || height > maxEdge)) {
      throw FormatException('数字图片的宽和高须为 1–$maxEdge 像素。');
    }
    if (width < 1 ||
        height < 1 ||
        width > maxSourceEdge ||
        height > maxSourceEdge ||
        width * height > maxSourcePixels) {
      throw const FormatException('源图片超过边长或 8MP 限制');
    }
  }

  static (int, int) _png(Uint8List bytes, {int? maxEdge}) {
    if (bytes.length < 33) throw const FormatException('PNG 头部截断');
    final data = ByteData.sublistView(bytes);
    final width = data.getUint32(16), height = data.getUint32(20);
    _dimensions(width, height, maxEdge: maxEdge);
    final idat = BytesBuilder(copy: false);
    var position = 8;
    var first = true;
    var ended = false;
    var dataEnded = false;
    while (position + 12 <= bytes.length) {
      final length = data.getUint32(position);
      final end = position + length + 12;
      if (end > bytes.length) throw const FormatException('PNG 数据截断');
      final type = ascii.decode(bytes.sublist(position + 4, position + 8));
      if (first && (type != 'IHDR' || length != 13) ||
          !first && type == 'IHDR') {
        throw const FormatException('PNG 尺寸头无效');
      }
      first = false;
      if (getCrc32(Uint8List.sublistView(bytes, position + 4, end - 4)) !=
          data.getUint32(end - 4)) {
        throw const FormatException('PNG CRC 校验失败');
      }
      if (const [
        'zTXt',
        'iTXt',
        'iCCP',
        'acTL',
        'fcTL',
        'fdAT',
      ].contains(type)) {
        throw const FormatException('不支持动画或压缩元数据 PNG');
      }
      if ((bytes[position + 4] & 32) == 0 &&
          !const ['IHDR', 'PLTE', 'IDAT', 'IEND'].contains(type)) {
        throw const FormatException('不支持的 PNG 必需区块');
      }
      if (type == 'IDAT') {
        if (dataEnded) throw const FormatException('PNG 数据区块不连续');
        idat.add(Uint8List.sublistView(bytes, position + 8, end - 4));
      } else if (idat.length > 0) {
        dataEnded = true;
      }
      position = end;
      if (type == 'IEND') {
        if (length != 0) throw const FormatException('PNG 结束区块无效');
        ended = true;
        break;
      }
    }
    if (!ended || position != bytes.length || idat.length == 0) {
      throw const FormatException('PNG 内容不完整或包含额外图片');
    }
    ZLibDecoder().decodeBytes(
      idat.takeBytes(),
      verify: true,
      maxOutputSize: width * height * 8 + height * 8 + 1024,
    );
    return (width, height);
  }

  static (int, int) _jpeg(Uint8List bytes, {int? maxEdge}) {
    if (bytes.length < 4 || bytes[0] != 0xff || bytes[1] != 0xd8) {
      throw const FormatException('仅支持静态 PNG/JPEG');
    }
    final data = ByteData.sublistView(bytes);
    (int, int)? dimensions;
    var position = 2;
    var entropy = false;
    var sawScan = false;
    while (position < bytes.length) {
      if (entropy) {
        // Entropy data can contain escaped FF and restart markers, but a real
        // marker must be parsed (including progressive JPEG's later scans).
        while (position < bytes.length && bytes[position] != 0xff) {
          position++;
        }
      }
      if (position >= bytes.length || bytes[position++] != 0xff) {
        throw const FormatException('JPEG 标记无效');
      }
      while (position < bytes.length && bytes[position] == 0xff) {
        position++;
      }
      if (position >= bytes.length) break;
      final marker = bytes[position++];
      if (entropy && (marker == 0 || marker >= 0xd0 && marker <= 0xd7)) {
        continue;
      }
      entropy = false;
      if (marker == 0xd9) {
        if (dimensions == null || !sawScan || position != bytes.length) {
          throw const FormatException('JPEG 不完整或包含多个图片');
        }
        return dimensions;
      }
      if (marker == 0xd8 || marker == 0 || marker >= 0xd0 && marker <= 0xd7) {
        throw const FormatException('JPEG 包含多帧或无效标记');
      }
      if (marker == 0x01) continue;
      if (position + 2 > bytes.length) break;
      final length = data.getUint16(position);
      if (length < 2 || position + length > bytes.length) {
        throw const FormatException('JPEG 数据截断');
      }
      if (marker == 0xe2 &&
          length >= 6 &&
          data.getUint32(position + 2) == 0x4d504600) {
        throw const FormatException('不支持多图片 JPEG/MPO');
      }
      if (marker >= 0xc0 &&
          marker <= 0xcf &&
          !const [0xc4, 0xc8, 0xcc].contains(marker)) {
        if (!const [0xc0, 0xc1, 0xc2].contains(marker) ||
            dimensions != null ||
            length < 8 ||
            sawScan) {
          throw const FormatException('JPEG 包含多个或不支持的帧');
        }
        final height = data.getUint16(position + 3);
        final width = data.getUint16(position + 5);
        _dimensions(width, height, maxEdge: maxEdge);
        dimensions = (width, height);
      }
      if (marker == 0xda) {
        if (dimensions == null) throw const FormatException('JPEG 缺少帧头');
        sawScan = true;
        entropy = true;
      }
      position += length;
    }
    throw const FormatException('JPEG 缺少完整结束标记');
  }

  static NativeRgbaImage _cover(image.Image source, int width, int height) {
    final scale = math.max(width / source.width, height / source.height);
    final cropWidth = width / scale, cropHeight = height / scale;
    final left = (source.width - cropWidth) / 2;
    final top = (source.height - cropHeight) / 2;
    final rgba = Uint8List(width * height * 4);
    for (var y = 0; y < height; y++) {
      final sy = (top + (y + 0.5) / scale - 0.5).clamp(
        0.0,
        source.height - 1.0,
      );
      final y0 = sy.floor(), y1 = math.min(sy.floor() + 1, source.height - 1);
      final fy = sy - y0;
      for (var x = 0; x < width; x++) {
        final sx = (left + (x + 0.5) / scale - 0.5).clamp(
          0.0,
          source.width - 1.0,
        );
        final x0 = sx.floor(), x1 = math.min(sx.floor() + 1, source.width - 1);
        final fx = sx - x0;
        final samples = [
          source.getPixel(x0, y0),
          source.getPixel(x1, y0),
          source.getPixel(x0, y1),
          source.getPixel(x1, y1),
        ];
        final weights = [
          (1 - fx) * (1 - fy),
          fx * (1 - fy),
          (1 - fx) * fy,
          fx * fy,
        ];
        double a = 0, r = 0, g = 0, b = 0;
        for (var i = 0; i < 4; i++) {
          final p = samples[i];
          final w = weights[i] * p.a;
          a += w;
          r += p.r * w;
          g += p.g * w;
          b += p.b * w;
        }
        final offset = (y * width + x) * 4;
        if (a > 0) {
          rgba[offset] = (r / a).round().clamp(0, 255);
          rgba[offset + 1] = (g / a).round().clamp(0, 255);
          rgba[offset + 2] = (b / a).round().clamp(0, 255);
        }
        rgba[offset + 3] = a.round().clamp(0, 255);
      }
    }
    return NativeRgbaImage(width: width, height: height, rgba: rgba);
  }
}
