import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../domain/maker_domain.dart';
import '../presentation/maker_canvas.dart';
import 'maker_bin_compiler.dart';
import 'maker_export_capability.dart';
import 'maker_scene_rasterizer.dart';
import 'native_scene_input.dart';
import 'native_scene_renderer.dart';

/// Builds a conservative candidate and retains only data read back from its BIN.
/// This does not install a face or certify firmware compatibility.
final class MakerBinExportResult {
  MakerBinExportResult._({
    required this.binary,
    required this.previewData,
    required this.previewPng,
    required this.embeddedPreviewPng,
    required this.reportJson,
  });

  final MakerBinResult binary;
  final MakerPreviewData previewData;
  final Uint8List previewPng;
  final Uint8List embeddedPreviewPng;
  final Uint8List reportJson;

  NativeSceneInput get decodedScene => binary.inspection.decodedScene;

  Future<Uint8List> renderPreview(MakerPreviewData data) async {
    data.validate();
    final rendered = await NativeSceneRenderer.render(
      decodedScene,
      valueFor: data.sourceValue,
    );
    return NativeSceneRenderer.png(rendered);
  }
}

abstract final class MakerBinExportService {
  static Future<MakerBinExportResult> build(
    WatchfaceProject project, {
    required String targetId,
    required Map<String, ui.Image> images,
    MakerPreviewData previewData = const MakerPreviewData(),
  }) async {
    previewData.validate();
    final target = MakerBinTarget.byId(targetId);
    if (!target.canExport) throw FormatException(target.limitation);
    if (project.profile.id != target.id ||
        project.profile.width != target.width ||
        project.profile.height != target.height) {
      throw const FormatException('工程机型必须与 BIN 目标机型完全一致');
    }
    final capability = MakerExperimentalExportStatus.inspect(
      project,
      loadedImageIds: images.keys.toSet(),
    );
    if (!capability.ready) {
      throw FormatException(capability.reasons.join('；'));
    }
    final id = (100000000 + Random.secure().nextInt(900000000)).toString();
    final scene = await MakerSceneRasterizer.rasterize(
      project,
      nativeId: id,
      images: images,
      previewData: previewData,
      previewWidth: target.previewWidth,
      previewHeight: target.previewHeight,
    );
    final binary = const MakerBinCompiler().compile(scene, targetId: targetId);
    // compile() inspects the resulting bytes and builds decodedScene solely
    // from those bytes, so preview output follows the candidate's actual assets.
    final decoded = binary.inspection.decodedScene;
    final full = await NativeSceneRenderer.render(
      decoded,
      valueFor: previewData.sourceValue,
    );
    final previewPng = await NativeSceneRenderer.png(full);
    final embeddedPreviewPng = await NativeSceneRenderer.png(decoded.preview);
    final report = <String, Object?>{
      'schema': 'watchfacemaker.bin-candidate.v1',
      'candidateOnly': true,
      'deviceValidated': false,
      'target': {
        'id': target.id,
        'name': target.title,
        'canvas': {'width': target.width, 'height': target.height},
        'embeddedPreview': {
          'width': target.previewWidth,
          'height': target.previewHeight,
        },
        'formatParameters': {
          'deviceType': target.deviceType,
          'headerFlag': target.headerFlag,
          'styleCount': target.styleCount,
          'compressedImages': target.compressedImages,
          'listLengthExcludesTable': target.listLengthExcludesTable,
        },
      },
      'candidate': {
        'fileName': binary.fileName,
        'sha256': binary.sha256Hex,
        'bytes': binary.bytes.length,
        'decodedResourceBytes': binary.inspection.decodedBytes,
        'resourceSigns': binary.inspection.imageSigns,
        'faceId': binary.inspection.id,
        'faceName': binary.inspection.name,
        'validation': binary.validationSummary,
      },
      'numericWidgets': [
        for (final element in decoded.elements)
          if (element is NativeSceneNumber)
            {
              'source': element.source,
              'x': element.x,
              'y': element.y,
              'align': element.align,
              'leadingZero': element.leadingZero,
              'spacing': element.spacing,
              'digitWidth': element.digitWidth,
              'digits': element.count,
              'unitWidth': element.unit?.width ?? 0,
            },
      ],
      'previewSample': {
        for (final source in MakerBinTarget.supportedSources)
          source: previewData.sourceValue(source),
      },
      'limitations': target.limitation,
      'safetyBudgets': {
        'encodedBytes': MakerBinTarget.maxPackageBytes,
        'decodedResourceBytes': MakerBinTarget.maxDecodedBytes,
        'areFirmwareLimits': false,
      },
      'installation':
          'Do not install. Validate on the named physical device first.',
    };
    return MakerBinExportResult._(
      binary: binary,
      previewData: previewData,
      previewPng: previewPng,
      embeddedPreviewPng: embeddedPreviewPng,
      reportJson: Uint8List.fromList(
        utf8.encode(const JsonEncoder.withIndent('  ').convert(report)),
      ),
    );
  }
}
