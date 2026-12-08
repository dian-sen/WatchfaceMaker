import 'dart:math' as math;

import '../domain/maker_domain.dart';

/// One shared decode per visible asset, planned before any image is allocated.
final class MakerImageDecodePlan {
  const MakerImageDecodePlan({
    required this.asset,
    required this.width,
    required this.height,
  });

  final MakerAsset asset;
  final int width, height;
}

abstract final class MakerImagePlans {
  static const maxDecodedPixels = 8000000;
  static const pixelBudgetMessage = '预览照片总像素过多，请减少可见图片或降低取景缩放';

  static Set<String> visibleAssetIds(WatchfaceProject project) => {
    for (final component in project.components.where((c) => c.visible))
      ...component.referencedAssetIds,
  };

  static List<MakerImageDecodePlan> forProject(WatchfaceProject project) {
    final visible = project.components.where((c) => c.visible).toList();
    final referenced = visibleAssetIds(project);
    final assetsById = {for (final asset in project.assets) asset.id: asset};
    for (final id in referenced) {
      if (!assetsById.containsKey(id)) {
        throw const FormatException('工程缺少照片素材');
      }
    }

    // Digit sources are small and must retain every original pixel. An asset
    // shared by a photo and a digit table uses the larger of both requirements.
    final glyphIds = <String>{};
    for (final component in visible) {
      final table = component.digitImages;
      if (table != null) {
        component.validateDigitImages();
        table.validateAssets(assetsById);
        glyphIds.addAll(table.assetIds);
      }
      final unit = component.unitImage;
      if (unit != null) {
        component.validateUnitImage();
        unit.validateAssets(assetsById);
        glyphIds.add(unit.assetId);
      }
    }

    final plans = <MakerImageDecodePlan>[];
    var decodedPixels = 0;
    for (final asset in project.assets.where(
      (a) => referenced.contains(a.id),
    )) {
      var scale = 0.0;
      // Keep the editor's crop-based, shared maximum scale exactly: ceil the
      // target first, then cap the largest source scale before sizing the decode.
      for (final component in visible.where((c) => c.assetId == asset.id)) {
        final width = math.max(1, component.rect.width.ceil()).toDouble();
        final height = math.max(1, component.rect.height.ceil()).toDouble();
        final source = component.crop.sourceRect(
          sourceWidth: asset.width.toDouble(),
          sourceHeight: asset.height.toDouble(),
          targetWidth: width,
          targetHeight: height,
        );
        scale = math.max(
          scale,
          math.max(width / source.width, height / source.height),
        );
      }
      scale = math.min(1.0, scale);
      var width = math.max(1, (asset.width * scale).ceil());
      var height = math.max(1, (asset.height * scale).ceil());
      if (glyphIds.contains(asset.id)) {
        width = math.max(width, asset.width);
        height = math.max(height, asset.height);
      }
      decodedPixels += width * height;
      plans.add(
        MakerImageDecodePlan(asset: asset, width: width, height: height),
      );
    }
    if (decodedPixels > maxDecodedPixels) {
      throw const FormatException(pixelBudgetMessage);
    }
    return List.unmodifiable(plans);
  }
}
