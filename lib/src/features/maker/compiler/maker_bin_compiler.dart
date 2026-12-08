// Experimental static BIN assembly adapted from the existing MIT reference.
// Copyright (c) 2026 Band 10 Toolkit contributors.
// https://github.com/utsabfdahal/band10-toolkit
// Reference commit: 015545f7cacfe8904812da438b950933e3937b9a
// Terms are preserved in LICENSE.band10-toolkit and NOTICE in this directory.
// Model/header facts are independently implemented; no unlicensed parser code
// is included. A structurally valid candidate is NOT device validation.
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import 'maker_bin_target.dart';
import 'native_face_input.dart';
import 'native_scene_compiler.dart';
import 'native_scene_input.dart';
import 'native_scene_inspector.dart';
import 'smart_band_image_codec.dart';

export 'maker_bin_target.dart';

final class MakerBinResult {
  MakerBinResult._(Uint8List data, this.inspection)
    : bytes = data.asUnmodifiableView(),
      sha256Hex = crypto.sha256.convert(data).toString();

  final Uint8List bytes;
  final String sha256Hex;
  final MakerBinInspection inspection;
  MakerBinTarget get target => inspection.target;
  String get fileName => '${inspection.id}.${target.id}.candidate.bin';
  String get validationSummary => inspection.validationSummary;
  bool get deviceValidated => false;
}

final class MakerBinInspection {
  MakerBinInspection._({
    required this.target,
    required this.scene,
    required this.decodedScene,
    required this.encodedBytes,
    required this.decodedBytes,
    required List<int> imageSigns,
  }) : imageSigns = List.unmodifiable(imageSigns);

  final MakerBinTarget target;
  final NativeSceneReport scene;

  /// Rebuilt exclusively from the validated BIN, including lossless pixels
  /// and the actual type0 painter order. Never borrows the compile input.
  final NativeSceneInput decodedScene;
  final int encodedBytes, decodedBytes;
  final List<int> imageSigns;
  String get id => scene.id;
  String get name => scene.name;
  int get width => scene.width;
  int get height => scene.height;
  List<NativeSceneNumberReport> get numbers => scene.numbers;
  bool get deviceValidated => false;
  String get validationSummary =>
      '${target.title}：文件头、固定画布/预览尺寸、定义表、资源偏移与长度、'
      '图片解码、数字数据源及边界校验通过；'
      '$encodedBytes 字节；实验性候选，未真机验证。';
}

final class MakerBinCompiler {
  const MakerBinCompiler();

  MakerBinResult compile(NativeSceneInput scene, {required String targetId}) {
    final target = _serializationTarget(targetId);
    if (scene.width != target.width || scene.height != target.height) {
      throw FormatException(
        'Canvas must be ${target.width}x${target.height} for $targetId',
      );
    }
    if (scene.preview.width != target.previewWidth ||
        scene.preview.height != target.previewHeight) {
      throw FormatException(
        'Preview must be ${target.previewWidth}x${target.previewHeight} for $targetId',
      );
    }
    for (final number in scene.numbers) {
      _source(number.source, target);
    }
    if (scene.encodedLength > MakerBinTarget.maxDecodedBytes) {
      throw const FormatException(
        'Decoded scene exceeds application safety budget',
      );
    }
    // Reuse the stable semantic/property writer, never its format claim. Its
    // output is independently checked again after target-specific repacking.
    final canonical = const NativeSceneCompiler().compile(scene).bytes;
    final layout = _BinLayout.read(canonical);
    final blocks = <Uint8List>[
      Uint8List.fromList(
        canonical.sublist(
          layout.previewOffset,
          layout.previewOffset + 12 + scene.preview.rgba.length,
        ),
      ),
    ];
    for (final image in scene.singles) {
      blocks.add(
        target.compressedImages
            ? SmartBandImageCodec.encodeImage(_smart(image)).bytes
            : _rawBlock([_smart(image)]),
      );
    }
    for (final number in scene.numbers) {
      final frames = number.digits.map(_smart).toList();
      blocks.add(
        target.compressedImages
            ? SmartBandImageCodec.encodeList(
                frames,
                lengthConvention: target.listLengthExcludesTable
                    ? SmartBandListLengthConvention.excludesTable
                    : SmartBandListLengthConvention.includesTable,
              ).bytes
            : _rawBlock(frames),
      );
    }
    final bytes = _assemble(
      canonical,
      layout,
      blocks,
      headerFlag: target.headerFlag,
      styleCount: target.styleCount,
      budget: MakerBinTarget.maxPackageBytes,
    );
    final report = MakerBinInspector.inspect(bytes, targetId: targetId);
    if (report.id != scene.id ||
        report.numbers.length != scene.numbers.length) {
      throw StateError('Maker BIN semantic round-trip mismatch');
    }
    return MakerBinResult._(bytes, report);
  }

  MakerBinInspection inspect(List<int> bytes, {required String targetId}) =>
      MakerBinInspector.inspect(bytes, targetId: targetId);
}

/// Strict reader for this compiler's documented static subset, not arbitrary
/// store faces. Verifies the actual target header and encoded resource ranges
/// BEFORE conversion into the older inspector's canonical raw-only grammar.
abstract final class MakerBinInspector {
  static MakerBinInspection inspect(
    List<int> input, {
    required String targetId,
  }) {
    final target = _recognitionTarget(targetId);
    if (input.length < 256 ||
        input.length > MakerBinTarget.maxPackageBytes ||
        input.any((v) => v < 0 || v > 255)) {
      throw const FormatException('BIN outside application byte budget');
    }
    final bytes = Uint8List.fromList(input);
    final layout = _BinLayout.read(bytes);
    _prefix(bytes, target);
    final previewLength = 12 + target.previewWidth * target.previewHeight * 4;
    _range(bytes, layout.previewOffset, previewLength);
    final preview = Uint8List.fromList(
      bytes.sublist(layout.previewOffset, layout.previewOffset + previewLength),
    );
    _rawFrames(preview, 1);
    _equal(_u16(preview, 4), target.previewWidth, 'target preview width');
    _equal(_u16(preview, 6), target.previewHeight, 'target preview height');
    final blocks = <Uint8List>[preview];
    final signs = <int>[];
    var cursor = layout.previewOffset + previewLength;
    var decodedLength = layout.previewOffset + previewLength;
    for (var i = 0; i < layout.resources.length; i++) {
      final def = layout.resources[i];
      _equal(def.offset, cursor, 'contiguous resource offset');
      _range(bytes, def.offset, def.length);
      if (def.length < 12) throw const FormatException('Truncated image block');
      final block = Uint8List.fromList(
        bytes.sublist(def.offset, def.offset + def.length),
      );
      final count = def.type == 3 ? 10 : 1;
      final width = _u16(block, 4), height = _u16(block, 6);
      NativeFaceLimits.checkDimensions(width, height);
      if (width > target.width || height > target.height) {
        throw const FormatException('Resource exceeds target canvas');
      }
      if (i == 0) {
        _equal(width, target.width, 'target background width');
        _equal(height, target.height, 'target background height');
      }
      decodedLength += 12 + width * height * 4 * count;
      if (decodedLength > MakerBinTarget.maxDecodedBytes) {
        throw const FormatException(
          'Decoded resources exceed application budget',
        );
      }
      signs.add(block[0]);
      List<SmartBandImage> frames;
      if (!target.compressedImages) {
        frames = _rawFrames(block, count);
      } else {
        if (block[0] != 0 && block[0] != 0x10) {
          throw const FormatException('Unsupported target image encoding');
        }
        _equal(block[3], 0, 'image reserved byte');
        if (count == 1) {
          _equal(block[1], 4, 'compressed single-image flag');
          _equal(block[2], 0, 'single-image mode');
          _equal(_u32(block, 8), block.length - 12, 'single-image length');
          _compressedFrame(block, 12, block.length - 12, width, height);
          frames = [SmartBandImageCodec.decodeImage(block)];
        } else {
          _equal(block[1], count, 'digit frame count');
          _equal(block[2], 4, 'compressed list mode');
          _equal(
            _u32(block, 8),
            block.length -
                12 -
                (target.listLengthExcludesTable ? count * 4 : 0),
            'target list-length convention',
          );
          // Validate every frame span before the codec reads its table.
          _range(block, 12, count * 4);
          var frameAt = 12 + count * 4;
          for (var frame = 0; frame < count; frame++) {
            final length = _u32(block, 12 + frame * 4);
            if (length < 8) throw const FormatException('Truncated RLE frame');
            _range(block, frameAt, length);
            _compressedFrame(block, frameAt, length, width, height);
            frameAt += length;
          }
          _equal(frameAt, block.length, 'list frame payload sum');
          frames = SmartBandImageCodec.decodeList(block);
        }
      }
      blocks.add(_rawBlock(frames));
      cursor += def.length;
    }
    _equal(cursor, bytes.length, 'trailing resource bytes');
    final canonical = _assemble(
      bytes,
      layout,
      blocks,
      headerFlag: 0x800,
      styleCount: 1,
      budget: MakerBinTarget.maxDecodedBytes,
    );
    // This independent reader checks metadata, widget flags, all source IDs,
    // painter order, units, exact references, alignment and widget bounds.
    final scene = NativeSceneInspector.inspect(canonical);
    _equal(scene.width, target.width, 'reported canvas width');
    _equal(scene.height, target.height, 'reported canvas height');
    for (final number in scene.numbers) {
      _source(number.source, target);
    }
    return MakerBinInspection._(
      target: target,
      scene: scene,
      decodedScene: _decodeValidatedScene(canonical, scene),
      encodedBytes: bytes.length,
      decodedBytes: canonical.length,
      imageSigns: signs,
    );
  }
}

// Called only after both the original-format checks and the independent raw
// semantic reader succeed. This canonical buffer was decoded from actual BIN
// resources above, and retains the original properties and painter order.
NativeSceneInput _decodeValidatedScene(
  Uint8List canonical,
  NativeSceneReport report,
) {
  final layout = _BinLayout.read(canonical);
  NativeRgbaImage nativeImage(SmartBandImage image) => NativeRgbaImage(
    width: image.width,
    height: image.height,
    rgba: image.rgba,
  );
  final previewAt = layout.previewOffset;
  final previewLength = 12 + _u32(canonical, previewAt + 8);
  final preview = nativeImage(
    _rawFrames(
      Uint8List.fromList(
        canonical.sublist(previewAt, previewAt + previewLength),
      ),
      1,
    ).single,
  );
  final singles = <NativeRgbaImage>[];
  final lists = <List<NativeRgbaImage>>[];
  for (final definition in layout.resources) {
    final frames = _rawFrames(
      Uint8List.fromList(
        canonical.sublist(
          definition.offset,
          definition.offset + definition.length,
        ),
      ),
      definition.type == 3 ? 10 : 1,
    ).map(nativeImage).toList(growable: false);
    if (definition.type == 2) {
      singles.add(frames.single);
    } else {
      lists.add(frames);
    }
  }
  final elements = <NativeSceneElement>[];
  final count = _u32(canonical, 0xb0);
  final elementTable = _u32(canonical, 0xb4);
  final widgetTable = _u32(canonical, 0xec);
  for (var index = 1; index < count; index++) {
    final at = _u32(canonical, elementTable + index * 16 + 8);
    final reference = _u24(canonical, at);
    final x = _u16(canonical, at + 4), y = _u16(canonical, at + 6);
    if (canonical[at + 3] == 2) {
      elements.add(NativeSceneImage(x: x, y: y, image: singles[reference]));
    } else {
      final number = report.numbers[reference];
      final widgetAt = _u32(canonical, widgetTable + reference * 16 + 8);
      final unit = canonical[widgetAt + 19] == 2
          ? singles[_u24(canonical, widgetAt + 16)]
          : null;
      elements.add(
        NativeSceneNumber(
          x: x,
          y: y,
          source: number.source,
          digits: lists[number.listIndex],
          align: number.alignment,
          leadingZero: number.leadingZero,
          spacing: number.spacing,
          unit: unit,
        ),
      );
    }
  }
  return NativeSceneInput(
    width: report.width,
    height: report.height,
    id: report.id,
    name: report.name,
    preview: preview,
    background: singles.first,
    elements: elements,
  );
}

// Validate the ORIGINAL prefix before normalisation can rewrite any fields.
// _BinLayout already requires every section table and property range to be
// contiguous and every definition's type/index/reserved word to be exact.
void _prefix(Uint8List bytes, MakerBinTarget target) {
  _equal(_u32(bytes, 0x10), target.headerFlag, 'target header flag');
  _equal(_u16(bytes, 0x1c), 1, 'single active face');
  _equal(_u16(bytes, 0x1e), target.styleCount, 'target style count');
  for (final span in const [
    (4, 12),
    (0x14, 8),
    (0x24, 4),
    (0x31, 0x37),
    (0xa4, 4),
    (0xa8, 4),
  ]) {
    _zeros(bytes, span.$1, span.$2);
  }
  final id = ascii.decode(bytes.sublist(0x28, 0x31));
  if (!RegExp(r'^[0-9]{9}$').hasMatch(id)) {
    throw const FormatException('Invalid original face ID');
  }
  final nameBytes = bytes.sublist(0x68, 0xa4);
  final nul = nameBytes.indexOf(0);
  if (nul >= 0) _zeros(bytes, 0x68 + nul, 60 - nul);
  final name = utf8.decode(nul < 0 ? nameBytes : nameBytes.sublist(0, nul));
  if (name.trim().isEmpty || name.runes.any((r) => r < 32 || r == 127)) {
    throw const FormatException('Invalid original face name');
  }
  final elementCount = _u32(bytes, 0xb0), singleCount = _u32(bytes, 0xc0);
  final widgetCount = _u32(bytes, 0xe8);
  final elements = _u32(bytes, 0xb4), widgets = _u32(bytes, 0xec);
  var nextSingle = 1, nextWidget = 0;
  for (var i = 0; i < elementCount; i++) {
    final at = _u32(bytes, elements + i * 16 + 8);
    final reference = _u24(bytes, at), type = bytes[at + 3];
    _zeros(bytes, at + 8, 8);
    if (i == 0) {
      _equal(type, 2, 'original background element type');
      _equal(reference, 0, 'original background reference');
      _equal(_u32(bytes, at + 4), 0, 'original background position');
    } else if (type == 2) {
      _equal(reference, nextSingle++, 'original static image order');
      if (reference >= singleCount) {
        throw const FormatException('Original static reference outside table');
      }
    } else if (type == 7) {
      _equal(reference, nextWidget++, 'original widget painter order');
      if (reference >= widgetCount) {
        throw const FormatException('Original widget reference outside table');
      }
    } else {
      throw const FormatException('Unsupported original element type');
    }
  }
  _equal(nextWidget, widgetCount, 'original referenced widget count');
  for (var i = 0; i < widgetCount; i++) {
    final at = _u32(bytes, widgets + i * 16 + 8);
    final code =
        bytes[at].toRadixString(16).padLeft(2, '0') +
        bytes[at + 1].toRadixString(16).padLeft(2, '0');
    final sources = NativeSources.values.entries.where(
      (e) => e.value.code == code,
    );
    if (sources.isEmpty) {
      throw const FormatException('Unknown original widget source');
    }
    final source = sources.single;
    _source(source.key, target);
    _equal(bytes[at + 2], source.value.digits, 'original source digit count');
    final flags = bytes[at + 3];
    if ((flags & 0xf8) != 0x10 || (flags & 3) == 3) {
      throw const FormatException('Unsupported original widget flags');
    }
    _zeros(bytes, at + 4, 4);
    _equal(_u24(bytes, at + 8), i, 'original widget list order');
    _equal(bytes[at + 11], 3, 'original widget list type');
    _zeros(bytes, at + 12, 1);
    _zeros(bytes, at + 14, 2);
    final unitType = bytes[at + 19];
    if (unitType == 0) {
      _zeros(bytes, at + 16, 3);
    } else if (unitType == 2 &&
        const ['battery', 'steps'].contains(source.key)) {
      final reference = _u24(bytes, at + 16);
      _equal(reference, nextSingle++, 'original unit resource order');
      if (reference >= singleCount) {
        throw const FormatException('Original unit reference outside table');
      }
    } else {
      throw const FormatException('Unsupported original unit');
    }
  }
  _equal(nextSingle, singleCount, 'original referenced single count');
}

void _compressedFrame(
  Uint8List block,
  int at,
  int length,
  int width,
  int height,
) {
  _range(block, at, length);
  if (length < 8) throw const FormatException('Truncated compressed frame');
  _equal(_u32(block, at), 0x5aa521e0, 'RLE magic');
  final bpp = block[0] == 0x10 ? 1 : 4;
  final rawLength = block[0] == 0x10
      ? 1024 + width * height
      : width * height * 4;
  _equal(
    _u32(block, at + 4),
    (rawLength << 4) | bpp,
    'target sign/BPP/output size',
  );
}

void _zeros(Uint8List bytes, int at, int length) {
  _range(bytes, at, length);
  for (var i = at; i < at + length; i++) {
    if (bytes[i] != 0) {
      throw FormatException('Original reserved byte not zero at $i');
    }
  }
}

int _u24(Uint8List bytes, int at) =>
    bytes[at] | (bytes[at + 1] << 8) | (bytes[at + 2] << 16);

final class _ResourceDefinition {
  const _ResourceDefinition(this.tableAt, this.type, this.offset, this.length);
  final int tableAt, type, offset, length;
}

final class _BinLayout {
  const _BinLayout(this.previewOffset, this.resources);
  final int previewOffset;
  final List<_ResourceDefinition> resources;

  static _BinLayout read(Uint8List bytes) {
    _range(bytes, 0, 256);
    _equal(_u32(bytes, 0), 0x1234a55a, 'BIN magic');
    final counts = <int>[], tables = <int>[];
    var end = 256;
    for (var type = 0; type < 10; type++) {
      final count = _u32(bytes, 0xb0 + type * 8);
      final at = _u32(bytes, 0xb4 + type * 8);
      final cap = switch (type) {
        0 => 64,
        2 => 96,
        3 || 7 => 32,
        _ => 0,
      };
      if (count > cap) {
        throw FormatException('Unsupported section/count: $type/$count');
      }
      _equal(at, end, 'section table offset');
      _range(bytes, at, count * 16);
      counts.add(count);
      tables.add(at);
      end += count * 16;
    }
    if (counts[0] < 1 || counts[2] < 1 || counts[3] != counts[7]) {
      throw const FormatException(
        'Missing background or inconsistent widget sections',
      );
    }
    final resources = <_ResourceDefinition>[];
    var property = end;
    for (final type in [0, 7]) {
      for (var index = 0; index < counts[type]; index++) {
        final at = tables[type] + index * 16;
        _definition(bytes, at, type, index);
        _equal(_u32(bytes, at + 8), property, 'property offset');
        final size = type == 0 ? 16 : 20;
        _equal(_u32(bytes, at + 12), size, 'property length');
        _range(bytes, property, size);
        property += size;
      }
    }
    final preview = _u32(bytes, 0x20);
    _equal(preview, property, 'preview offset');
    _equal(_u32(bytes, 0xac), preview, 'face preview offset');
    for (final type in [2, 3]) {
      for (var index = 0; index < counts[type]; index++) {
        final at = tables[type] + index * 16;
        _definition(bytes, at, type, index);
        final offset = _u32(bytes, at + 8), length = _u32(bytes, at + 12);
        _range(bytes, offset, length);
        resources.add(_ResourceDefinition(at, type, offset, length));
      }
    }
    return _BinLayout(preview, resources);
  }
}

void _definition(Uint8List bytes, int at, int type, int index) {
  _equal(_u16(bytes, at), index, 'definition index');
  _equal(bytes[at + 2], 0, 'definition reserved');
  _equal(bytes[at + 3], type, 'definition type');
  _equal(_u32(bytes, at + 4), 0, 'definition reserved word');
}

MakerBinTarget _serializationTarget(String id) {
  final target = MakerBinTarget.byId(id);
  if (!target.canSerialize) throw FormatException(target.limitation);
  return target;
}

MakerBinTarget _recognitionTarget(String id) {
  final target = MakerBinTarget.byId(id);
  if (!target.canRecognize) throw FormatException(target.limitation);
  return target;
}

void _source(String source, MakerBinTarget target) {
  if (!MakerBinTarget.supportedSources.contains(source)) {
    throw FormatException('Unsupported source $source for ${target.id}');
  }
}

SmartBandImage _smart(NativeRgbaImage image) =>
    SmartBandImage(width: image.width, height: image.height, rgba: image.rgba);

Uint8List _assemble(
  Uint8List source,
  _BinLayout layout,
  List<Uint8List> blocks, {
  required int headerFlag,
  required int styleCount,
  required int budget,
}) {
  if (blocks.length != 1 + layout.resources.length) {
    throw StateError('Resource block count mismatch');
  }
  final length =
      layout.previewOffset + blocks.fold<int>(0, (s, b) => s + b.length);
  if (length > budget) {
    throw const FormatException('BIN exceeds application safety budget');
  }
  final out = Uint8List(length);
  out.setRange(0, layout.previewOffset, source);
  _put32(out, 0x10, headerFlag);
  _put16(out, 0x1e, styleCount);
  var at = layout.previewOffset;
  for (var i = 0; i < blocks.length; i++) {
    final block = blocks[i];
    if (i > 0) {
      final definition = layout.resources[i - 1];
      _put32(out, definition.tableAt + 8, at);
      _put32(out, definition.tableAt + 12, block.length);
    }
    out.setRange(at, at + block.length, block);
    at += block.length;
  }
  return out;
}

List<SmartBandImage> _rawFrames(Uint8List block, int count) {
  _range(block, 0, 12);
  _equal(block[0], 0, 'raw BGRA sign');
  _equal(block[1], count == 1 ? 0 : count, 'raw frame count');
  _equal(block[2], 0, 'raw compression');
  _equal(block[3], 0, 'raw reserved');
  final width = _u16(block, 4), height = _u16(block, 6);
  NativeFaceLimits.checkDimensions(width, height);
  final frameBytes = width * height * 4;
  _equal(_u32(block, 8), frameBytes * count, 'raw pixel length');
  _equal(block.length, 12 + frameBytes * count, 'raw block length');
  final images = <SmartBandImage>[];
  for (var frame = 0; frame < count; frame++) {
    final rgba = Uint8List(frameBytes);
    final start = 12 + frame * frameBytes;
    for (var i = 0; i < frameBytes; i += 4) {
      rgba[i] = block[start + i + 2];
      rgba[i + 1] = block[start + i + 1];
      rgba[i + 2] = block[start + i];
      rgba[i + 3] = block[start + i + 3];
    }
    images.add(SmartBandImage(width: width, height: height, rgba: rgba));
  }
  return images;
}

Uint8List _rawBlock(List<SmartBandImage> frames) {
  final first = frames.first;
  final out = Uint8List(12 + first.rgba.length * frames.length);
  out[1] = frames.length == 1 ? 0 : frames.length;
  _put16(out, 4, first.width);
  _put16(out, 6, first.height);
  _put32(out, 8, out.length - 12);
  var at = 12;
  for (final frame in frames) {
    for (var i = 0; i < frame.rgba.length; i += 4) {
      out[at++] = frame.rgba[i + 2];
      out[at++] = frame.rgba[i + 1];
      out[at++] = frame.rgba[i];
      out[at++] = frame.rgba[i + 3];
    }
  }
  return out;
}

void _range(List<int> bytes, int at, int length) {
  if (at < 0 || length < 0 || at > bytes.length || length > bytes.length - at) {
    throw const FormatException('BIN range outside file');
  }
}

void _equal(int actual, int expected, String field) {
  if (actual != expected) {
    throw FormatException('Invalid $field: $actual != $expected');
  }
}

int _u16(Uint8List b, int at) =>
    ByteData.sublistView(b).getUint16(at, Endian.little);
int _u32(Uint8List b, int at) =>
    ByteData.sublistView(b).getUint32(at, Endian.little);
void _put16(Uint8List b, int at, int value) =>
    ByteData.sublistView(b).setUint16(at, value, Endian.little);
void _put32(Uint8List b, int at, int value) =>
    ByteData.sublistView(b).setUint32(at, value, Endian.little);
