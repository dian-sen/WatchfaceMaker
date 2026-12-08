part of 'maker_project_repository.dart';

class _ImageInfo {
  const _ImageInfo(this.mime, this.width, this.height);
  final String mime;
  final int width;
  final int height;
}

class _ZipEntry {
  const _ZipEntry(
    this.name,
    this.method,
    this.flags,
    this.crc,
    this.compressed,
    this.expanded,
    this.offset,
  );
  final String name;
  final int method;
  final int flags;
  final int crc;
  final int compressed;
  final int expanded;
  final int offset;
}

/// A small whitelist codec: ZIP is never extracted using filesystem entry names.
class _MakerCodec {
  const _MakerCodec(this.limits);
  final MakerImportLimits limits;

  WatchfaceProject parseJson(Uint8List bytes) =>
      _parseJson(_decodeJson(bytes, limits.maxJsonBytes), bytes.length);

  ({WatchfaceProject project, Map<String, Uint8List> assets})
  parseJsonWithEmbeddedAssets(Uint8List bytes) {
    if (bytes.length > limits.maxInputBytes) {
      throw const FormatException('工程 JSON 过大');
    }
    final value = _decodeJson(bytes, limits.maxInputBytes);
    final manifest = Map<String, dynamic>.from(value)..remove('embeddedAssets');
    final manifestBytes = utf8.encode(jsonEncode(manifest));
    if (manifestBytes.length > limits.maxJsonBytes) {
      throw const FormatException('工程 JSON 清单过大');
    }
    final project = _parseJson(manifest, bytes.length);
    final encodedAssets = value['embeddedAssets'];
    if (value.containsKey('embeddedAssets') &&
        encodedAssets is! Map<String, dynamic>) {
      throw const FormatException('JSON embeddedAssets 必须为对象');
    }
    if (encodedAssets is! Map<String, dynamic>) {
      if (project.assets.isNotEmpty) {
        throw const FormatException(
          '此JSON只含照片清单，不含照片本身；请用原照片重新制作，或改用含图JSON/工程ZIP导出',
        );
      }
      return (project: project, assets: <String, Uint8List>{});
    }
    final restored = <String, Uint8List>{};
    for (final asset in project.assets) {
      final encoded = encodedAssets[asset.id];
      if (encoded is! String) {
        throw const FormatException('JSON 缺少图片内容');
      }
      final maxEncodedLength = ((asset.bytes + 2) ~/ 3) * 4;
      if (encoded.length != maxEncodedLength ||
          encoded.length > ((limits.maxImageBytes + 2) ~/ 3) * 4) {
        throw const FormatException('JSON 图片字节长度无效');
      }
      try {
        final image = base64Decode(encoded);
        if (image.length > limits.maxImageBytes) {
          throw const FormatException('图片超过大小限制');
        }
        verifyAsset(asset, image);
        restored[asset.id] = Uint8List.fromList(image);
      } on FormatException {
        rethrow;
      } catch (_) {
        throw const FormatException('JSON 图片内容无效');
      }
    }
    if (encodedAssets.keys.any((id) => !restored.containsKey(id))) {
      throw const FormatException('JSON 含未声明图片');
    }
    return (project: project, assets: restored);
  }

  Map<String, dynamic> _decodeJson(Uint8List bytes, int maxBytes) {
    if (bytes.isEmpty || bytes.length > maxBytes) {
      throw const FormatException('工程 JSON 为空或过大');
    }
    final text = utf8.decode(bytes, allowMalformed: false);
    var depth = 0;
    var quoted = false;
    var escaped = false;
    for (final unit in text.codeUnits) {
      if (quoted) {
        if (escaped) {
          escaped = false;
        } else if (unit == 92) {
          escaped = true;
        } else if (unit == 34) {
          quoted = false;
        }
      } else if (unit == 34) {
        quoted = true;
      } else if (unit == 123 || unit == 91) {
        depth++;
        if (depth > limits.maxJsonDepth) {
          throw const FormatException('JSON 嵌套过深');
        }
      } else if (unit == 125 || unit == 93) {
        depth--;
        if (depth < 0) throw const FormatException('JSON 结构无效');
      }
    }
    final value = jsonDecode(text);
    if (value is! Map<String, dynamic>) {
      throw const FormatException('工程 JSON 顶层必须为对象');
    }
    return value;
  }

  WatchfaceProject _parseJson(Map<String, dynamic> value, int inputBytes) {
    final project = WatchfaceProject.fromJson(value);
    if (project.components.length > limits.maxComponents ||
        project.assets.length > limits.maxAssets ||
        project.assets.length + 1 > limits.maxFiles) {
      throw const FormatException('工程组件或资源数量超限');
    }
    var total = inputBytes;
    for (final asset in project.assets) {
      _dimensions(asset.width, asset.height);
      if (asset.bytes > limits.maxImageBytes) {
        throw const FormatException('图片超过大小限制');
      }
      total += asset.bytes;
    }
    if (total > limits.maxExpandedBytes) {
      throw const FormatException('工程资源总量超限');
    }
    return project;
  }

  void _dimensions(int width, int height) {
    if (width <= 0 ||
        height <= 0 ||
        width > limits.maxImageEdge ||
        height > limits.maxImageEdge ||
        width * height > limits.maxImagePixels) {
      throw const FormatException('图片像素尺寸超过限制');
    }
  }

  void verifyAsset(MakerAsset asset, Uint8List bytes) {
    if (bytes.length != asset.bytes ||
        crypto.sha256.convert(bytes).toString() != asset.sha256) {
      throw const FormatException('图片大小或 SHA-256 校验失败');
    }
    final info = imageInfo(bytes);
    if (info.mime != asset.mimeType ||
        info.width != asset.width ||
        info.height != asset.height) {
      throw const FormatException('图片格式或尺寸与工程清单不符');
    }
  }

  _ImageInfo imageInfo(Uint8List bytes, {int? maxEdge}) {
    if (bytes.isEmpty || bytes.length > limits.maxImageBytes) {
      throw const FormatException('图片为空或文件过大');
    }
    try {
      final data = ByteData.sublistView(bytes);
      _ImageInfo? info;
      if (bytes.length >= 33 &&
          data.getUint32(0) == 0x89504e47 &&
          data.getUint32(4) == 0x0d0a1a0a) {
        final width = data.getUint32(16);
        final height = data.getUint32(20);
        _dimensions(width, height);
        if (maxEdge != null && (width > maxEdge || height > maxEdge)) {
          throw const FormatException('数字图片边长须为 1–512 像素');
        }
        final idat = BytesBuilder(copy: false);
        var position = 8;
        var first = true;
        var ended = false;
        while (position + 12 <= bytes.length) {
          final length = data.getUint32(position);
          if (position + 12 + length > bytes.length) {
            throw const FormatException('PNG 数据截断');
          }
          final type = ascii.decode(bytes.sublist(position + 4, position + 8));
          if (first && (type != 'IHDR' || length != 13)) {
            throw const FormatException('PNG 头部无效');
          }
          if (!first && type == 'IHDR') {
            throw const FormatException('PNG 包含重复尺寸头');
          }
          first = false;
          final crc = getCrc32(
            bytes.sublist(position + 4, position + 8 + length),
          );
          if (crc != data.getUint32(position + 8 + length)) {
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
            throw const FormatException('暂不支持动画或带压缩元数据的 PNG，请另存为静态 PNG/JPEG');
          }
          if (type == 'IDAT') {
            idat.add(
              Uint8List.sublistView(bytes, position + 8, position + 8 + length),
            );
          }
          position += 12 + length;
          if (type == 'IEND') {
            ended = true;
            break;
          }
        }
        if (!ended || position != bytes.length || idat.length == 0) {
          throw const FormatException('PNG 内容不完整');
        }
        // The worst-case RGBA16 + Adam7 row overhead, bounded before image decode.
        ZLibDecoder().decodeBytes(
          idat.takeBytes(),
          verify: true,
          maxOutputSize: width * height * 8 + height * 8 + 1024,
        );
        info = _ImageInfo('image/png', width, height);
      } else if (bytes.length >= 4 && bytes[0] == 0xff && bytes[1] == 0xd8) {
        var position = 2;
        var sawFrame = false;
        while (position + 4 <= bytes.length) {
          if (bytes[position++] != 0xff) {
            throw const FormatException('JPEG 标记无效');
          }
          while (position < bytes.length && bytes[position] == 0xff) {
            position++;
          }
          if (position >= bytes.length) break;
          final marker = bytes[position++];
          if (marker == 0xd9) {
            break;
          }
          if (marker == 0xda) break;
          if (marker == 0x01 || (marker >= 0xd0 && marker <= 0xd7)) continue;
          if (position + 2 > bytes.length) {
            throw const FormatException('JPEG 标记截断');
          }
          final length = data.getUint16(position);
          if (length < 2 || position + length > bytes.length) {
            throw const FormatException('JPEG 数据截断');
          }
          if (const [0xc0, 0xc1, 0xc2].contains(marker)) {
            if (length < 8) {
              throw const FormatException('JPEG 帧头无效');
            }
            final height = data.getUint16(position + 3);
            final width = data.getUint16(position + 5);
            _dimensions(width, height);
            if (maxEdge != null && (width > maxEdge || height > maxEdge)) {
              throw const FormatException('数字图片边长须为 1–512 像素');
            }
            if (sawFrame) throw const FormatException('JPEG 包含多个帧');
            sawFrame = true;
            info = _ImageInfo('image/jpeg', width, height);
          }
          position += length;
        }
        if (!sawFrame ||
            bytes.length < 4 ||
            bytes[bytes.length - 2] != 0xff ||
            bytes.last != 0xd9) {
          throw const FormatException('JPEG 缺少完整图像帧或结束标记');
        }
      }
      if (info == null) throw const FormatException('仅支持有效的 PNG 和 JPEG 图片');
      final decoded = info.mime == 'image/png'
          ? image.decodePng(bytes)
          : image.decodeJpg(bytes);
      if (decoded == null ||
          decoded.width != info.width ||
          decoded.height != info.height) {
        throw const FormatException('图片解码失败');
      }
      return info;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('图片无效或超过资源限制');
    }
  }

  Map<String, Uint8List> readZip(Uint8List bytes) {
    if (bytes.length > limits.maxInputBytes || bytes.length < 22) {
      throw const FormatException('ZIP 文件过大或截断');
    }
    final data = ByteData.sublistView(bytes);
    int u16(int offset) => data.getUint16(offset, Endian.little);
    int u32(int offset) => data.getUint32(offset, Endian.little);
    try {
      var end = -1;
      final minimum = bytes.length > 65557 ? bytes.length - 65557 : 0;
      for (var i = bytes.length - 22; i >= minimum; i--) {
        if (u32(i) == 0x06054b50 && i + 22 + u16(i + 20) == bytes.length) {
          end = i;
          break;
        }
      }
      if (end < 0 ||
          u16(end + 4) != 0 ||
          u16(end + 6) != 0 ||
          u16(end + 8) != u16(end + 10)) {
        throw const FormatException('不支持分卷或无效 ZIP');
      }
      final count = u16(end + 10);
      final centralSize = u32(end + 12);
      final centralOffset = u32(end + 16);
      if (count == 0 ||
          count > limits.maxFiles ||
          centralOffset + centralSize != end) {
        throw const FormatException('ZIP 文件数量或中央目录无效');
      }
      final entries = <_ZipEntry>[];
      final names = <String>{};
      var position = centralOffset;
      var total = 0;
      for (var i = 0; i < count; i++) {
        if (position + 46 > end || u32(position) != 0x02014b50) {
          throw const FormatException('ZIP 中央目录无效');
        }
        final flags = u16(position + 8);
        final method = u16(position + 10);
        final compressed = u32(position + 20);
        final expanded = u32(position + 24);
        final nameLength = u16(position + 28);
        final extraLength = u16(position + 30);
        final commentLength = u16(position + 32);
        final external = u32(position + 38);
        final fileType = (external >> 16) & 0xf000;
        if (u16(position + 34) != 0 ||
            (flags & ~0x080e) != 0 ||
            (method != 0 && method != 8) ||
            (external & 0x10) != 0 ||
            (fileType != 0 && fileType != 0x8000) ||
            compressed == 0xffffffff ||
            expanded == 0xffffffff ||
            u32(position + 42) == 0xffffffff) {
          throw const FormatException('ZIP 包含加密、链接、ZIP64 或不支持的项目');
        }
        if (nameLength == 0 ||
            nameLength > 80 ||
            position + 46 + nameLength + extraLength + commentLength > end) {
          throw const FormatException('ZIP 文件名或长度无效');
        }
        final name = ascii.decode(
          bytes.sublist(position + 46, position + 46 + nameLength),
          allowInvalid: false,
        );
        if (name != 'project.json' &&
            !RegExp(r'^assets/[a-f0-9]{64}\.(png|jpg)$').hasMatch(name)) {
          throw const FormatException('ZIP 包含不安全路径或不支持的文件');
        }
        if (!names.add(name)) throw const FormatException('ZIP 中有重复路径');
        _checkExtra(data, position + 46 + nameLength, extraLength);
        final maximum = name == 'project.json'
            ? limits.maxJsonBytes
            : limits.maxImageBytes;
        total += expanded;
        if (expanded == 0 ||
            expanded > maximum ||
            total > limits.maxExpandedBytes ||
            expanded >
                (compressed == 0 ? 1 : compressed) * limits.maxExpansionRatio ||
            (method == 0 && compressed != expanded)) {
          throw const FormatException('ZIP 解压资源或压缩比超过限额');
        }
        entries.add(
          _ZipEntry(
            name,
            method,
            flags,
            u32(position + 16),
            compressed,
            expanded,
            u32(position + 42),
          ),
        );
        position += 46 + nameLength + extraLength + commentLength;
      }
      if (position != end) throw const FormatException('ZIP 中央目录长度不一致');
      entries.sort((a, b) => a.offset.compareTo(b.offset));
      final ranges = <(int, int)>[];
      var nextOffset = 0;
      // Validate every local header BEFORE decompressing even a single entry.
      for (final entry in entries) {
        final offset = entry.offset;
        if (offset != nextOffset ||
            offset + 30 > centralOffset ||
            u32(offset) != 0x04034b50 ||
            u16(offset + 6) != entry.flags ||
            u16(offset + 8) != entry.method) {
          throw const FormatException('ZIP 本地头部不一致');
        }
        final nameLength = u16(offset + 26);
        final extraLength = u16(offset + 28);
        final start = offset + 30 + nameLength + extraLength;
        final stop = start + entry.compressed;
        if (nameLength != entry.name.length ||
            stop > centralOffset ||
            ascii.decode(
                  bytes.sublist(offset + 30, offset + 30 + nameLength),
                  allowInvalid: false,
                ) !=
                entry.name) {
          throw const FormatException('ZIP 路径或内容范围不一致');
        }
        _checkExtra(data, offset + 30 + nameLength, extraLength);
        final descriptor = (entry.flags & 8) != 0;
        for (final field in [
          (u32(offset + 14), entry.crc),
          (u32(offset + 18), entry.compressed),
          (u32(offset + 22), entry.expanded),
        ]) {
          if (field.$1 != field.$2 && (!descriptor || field.$1 != 0)) {
            throw const FormatException('ZIP 大小或 CRC 声明不一致');
          }
        }
        nextOffset = stop;
        if (descriptor) {
          if (nextOffset + 12 > centralOffset) {
            throw const FormatException('ZIP 描述符截断');
          }
          if (u32(nextOffset) == 0x08074b50) nextOffset += 4;
          if (nextOffset + 12 > centralOffset ||
              u32(nextOffset) != entry.crc ||
              u32(nextOffset + 4) != entry.compressed ||
              u32(nextOffset + 8) != entry.expanded) {
            throw const FormatException('ZIP 数据描述符不一致');
          }
          nextOffset += 12;
        }
        ranges.add((start, stop));
      }
      if (nextOffset != centralOffset) {
        throw const FormatException('ZIP 包含未声明的额外内容');
      }
      final result = <String, Uint8List>{};
      for (var i = 0; i < entries.length; i++) {
        final entry = entries[i];
        final range = ranges[i];
        final packed = Uint8List.sublistView(bytes, range.$1, range.$2);
        final unpacked = entry.method == 0
            ? Uint8List.fromList(packed)
            : ZLibDecoder().decodeBytes(
                packed,
                raw: true,
                maxOutputSize: entry.expanded,
              );
        if (unpacked.length != entry.expanded ||
            getCrc32(unpacked) != entry.crc) {
          throw const FormatException('ZIP 实际大小或 CRC 校验失败');
        }
        result[entry.name] = unpacked;
      }
      return result;
    } on FormatException {
      rethrow;
    } catch (_) {
      throw const FormatException('ZIP 无效或解压资源超过限额');
    }
  }

  void _checkExtra(ByteData data, int position, int length) {
    final end = position + length;
    while (position < end) {
      if (position + 4 > end) throw const FormatException('ZIP 扩展字段截断');
      final type = data.getUint16(position, Endian.little);
      final size = data.getUint16(position + 2, Endian.little);
      if (type == 1 || type == 0x9901 || position + 4 + size > end) {
        throw const FormatException('不支持 ZIP64、加密或无效扩展字段');
      }
      position += 4 + size;
    }
  }
}
