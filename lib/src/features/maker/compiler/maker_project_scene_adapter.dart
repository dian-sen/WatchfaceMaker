import '../domain/maker_domain.dart';
import 'native_face_input.dart';
import 'native_scene_input.dart';

/// Pure geometry adapter. Pixel inputs are keyed by COMPONENT id, so reusing
/// one photo with different crops/sizes cannot alias another layer's pixels.
/// Separators are real ordered elements, never baked behind other layers.
abstract final class MakerProjectSceneAdapter {
  static List<MakerComponent> validate(WatchfaceProject project) {
    final known = MakerDeviceProfiles.byId(project.profile.id);
    if (known == null ||
        known.width != project.profile.width ||
        known.height != project.profile.height) {
      throw const FormatException('该机型尚无实验编译配置');
    }
    if (project.components.any((c) => !c.visible)) {
      throw const FormatException('实验编译暂不支持隐藏组件');
    }
    final layers = project.sortedComponents.where((c) => c.visible).toList();
    final declaredAssets = project.assets.map((a) => a.id).toSet();
    final referencedAssets = project.components
        .expand((c) => c.referencedAssetIds)
        .toSet();
    // Unreferenced assets are retained for undo/history and are not rendered.
    // Only missing declarations or duplicate identities are invalid here.
    if (declaredAssets.length != project.assets.length ||
        !declaredAssets.containsAll(referencedAssets)) {
      throw const FormatException('工程包含重复或未声明的图片资源');
    }
    if (layers.isEmpty ||
        layers.first.type != MakerComponentType.background ||
        layers.where((c) => c.type == MakerComponentType.background).length !=
            1) {
      throw const FormatException('需要一个位于最底层的背景');
    }
    for (final c in layers) {
      c.validateNumberOptions();
      c.validateTextRotation();
      c.validateDigitImages();
      c.unitImage?.validateAssets({
        for (final asset in project.assets) asset.id: asset,
      });
      final table = c.digitImages;
      if (table != null) {
        table.validateAssets({
          for (final asset in project.assets) asset.id: asset,
        });
      }
      final r = c.rect;
      if (![r.x, r.y, r.width, r.height].every((v) => v.isFinite) ||
          r.width < 1 ||
          r.height < 1 ||
          r.x < 0 ||
          r.y < 0 ||
          r.right > known.width ||
          r.bottom > known.height) {
        throw FormatException('${c.type.name}组件超出画布或尺寸过小');
      }
      if (!c.style.letterSpacing.isFinite ||
          c.style.letterSpacing < 0 ||
          c.style.letterSpacing > 64) {
        throw const FormatException('字距须为 0..64 像素');
      }
      if (c.type != MakerComponentType.text && c.style.letterSpacing != 0) {
        throw const FormatException('仅静态文字组件支持字距');
      }
      if (c.style.digitSpacing < 0 || c.style.digitSpacing > 64) {
        throw const FormatException('数字间距须为 0..64 整数像素');
      }
      if (!c.type.isNumeric && c.style.digitSpacing != 0) {
        throw const FormatException('仅动态数字组件支持数字间距');
      }
      if (c.style.cornerRadius != 0 ||
          !c.style.opacity.isFinite ||
          c.style.opacity < 0 ||
          c.style.opacity > 1 ||
          !const ['left', 'center', 'right'].contains(c.style.alignment)) {
        throw const FormatException('暂不支持圆角效果或无效样式');
      }
      if (c.type == MakerComponentType.background) {
        if (r.x != 0 ||
            r.y != 0 ||
            r.width != known.width ||
            r.height != known.height ||
            c.style.opacity != 1) {
          throw const FormatException('背景必须完整覆盖画布且不透明');
        }
      }
      if (c.type == MakerComponentType.image && c.assetId == null) {
        throw const FormatException('图片组件尚未选择图片');
      }
      if (c.type == MakerComponentType.background ||
          c.type == MakerComponentType.image) {
        if (c.format.isNotEmpty || c.text.isNotEmpty) {
          throw const FormatException('图片层包含未支持的文字或格式');
        }
        continue;
      }
      if (c.assetId != null ||
          !c.crop.isDefault ||
          c.style.backgroundColor != 0 ||
          !c.style.fontSize.isFinite ||
          c.style.fontSize < 8 ||
          c.style.fontSize > 120 ||
          !const ['sans', 'serif', 'monospace'].contains(c.style.fontFamily)) {
        throw const FormatException('文字或数字组件包含暂不支持的样式');
      }
      final formats = switch (c.type) {
        MakerComponentType.time => const ['', 'HH:mm', 'HH:mm:ss'],
        MakerComponentType.date => const ['', 'MM/dd', 'dd/MM', 'yyyy-MM-dd'],
        _ => const [''],
      };
      if (!formats.contains(c.format) ||
          (c.type != MakerComponentType.text && c.text.isNotEmpty)) {
        throw FormatException('${c.type.name}格式尚不支持实验编译');
      }
    }
    return layers;
  }

  /// Quantize the edges together so a valid rectangle stays inside the canvas.
  /// Call after validate; rounding the origin and size separately can add a pixel.
  static ({int x, int y, int width, int height}) pixelBounds(MakerRect rect) {
    final x = rect.x.round(), y = rect.y.round();
    return (
      x: x,
      y: y,
      width: rect.right.round() - x,
      height: rect.bottom.round() - y,
    );
  }

  static List<String> sources(MakerComponent c) => switch (c.type) {
    MakerComponentType.time =>
      c.format.endsWith(':ss')
          ? const ['hour', 'minute', 'second']
          : const ['hour', 'minute'],
    MakerComponentType.seconds => const ['second'],
    MakerComponentType.date => switch (c.format) {
      'yyyy-MM-dd' => const ['year', 'month', 'day'],
      'dd/MM' => const ['day', 'month'],
      _ => const ['month', 'day'],
    },
    MakerComponentType.battery => const ['battery'],
    MakerComponentType.steps => const ['steps'],
    _ => const [],
  };

  static NativeSceneInput adapt(
    WatchfaceProject project, {
    required String nativeId,
    required NativeRgbaImage background,
    required NativeRgbaImage preview,
    Map<String, NativeRgbaImage> staticLayers = const {},
    Map<String, List<NativeRgbaImage>> numberGlyphs = const {},
    Map<String, List<NativeRgbaImage>> separators = const {},
    Map<String, NativeRgbaImage> units = const {},
  }) {
    final layers = validate(project), elements = <NativeSceneElement>[];
    final staticIds = layers
        .where(
          (c) =>
              c.type == MakerComponentType.image ||
              c.type == MakerComponentType.text,
        )
        .map((c) => c.id)
        .toSet();
    final numeric = layers.where((c) => sources(c).isNotEmpty).toList();
    final numberIds = numeric.map((c) => c.id).toSet();
    final separated = numeric
        .where((c) => sources(c).length > 1)
        .map((c) => c.id)
        .toSet();
    final unitIds = numeric
        .where((c) => c.effectiveUnitText.isNotEmpty || c.unitImage != null)
        .map((c) => c.id)
        .toSet();
    void keys(Set<String> expected, Iterable<String> actual) {
      final got = actual.toSet();
      if (got.length != expected.length || !got.containsAll(expected)) {
        throw const FormatException('光栅资源缺失或多余');
      }
    }

    keys(staticIds, staticLayers.keys);
    keys(numberIds, numberGlyphs.keys);
    keys(separated, separators.keys);
    keys(unitIds, units.keys);
    for (final c in layers.skip(1)) {
      final src = sources(c), r = c.rect;
      final pixels = pixelBounds(r);
      if (src.isEmpty) {
        final image = staticLayers[c.id]!;
        if (image.width != pixels.width || image.height != pixels.height) {
          throw const FormatException('静态图层尺寸不符');
        }
        elements.add(NativeSceneImage(x: pixels.x, y: pixels.y, image: image));
        continue;
      }
      final glyphs = numberGlyphs[c.id]!;
      if (glyphs.length != 10 ||
          glyphs.any(
            (g) =>
                g.width != glyphs.first.width ||
                g.height != glyphs.first.height,
          )) {
        throw const FormatException('每个动态组件需要十张等大数字图片');
      }
      final dividers = separators[c.id] ?? const <NativeRgbaImage>[];
      final unit = units[c.id], height = glyphs.first.height;
      if (dividers.length != src.length - 1 ||
          dividers.any((g) => g.height != height) ||
          (unit != null && unit.height != height)) {
        throw const FormatException('分隔符或单位尺寸不符');
      }
      final width =
          src.fold<int>(0, (v, s) {
            final count = NativeSources.values[s]!.digits;
            return v +
                count * glyphs.first.width +
                (count - 1) * c.style.digitSpacing;
          }) +
          dividers.fold<int>(0, (v, g) => v + g.width) +
          (unit?.width ?? 0);
      final centeredSingle = src.length == 1 && c.style.alignment == 'center';
      final requiredWidth = centeredSingle && width.isOdd ? width + 1 : width;
      if (requiredWidth > r.width ||
          requiredWidth > pixels.width ||
          height > r.height ||
          height > pixels.height) {
        throw FormatException('${c.type.name}组件框不足，请放大组件或缩小字号');
      }
      final left =
          pixels.x +
          switch (c.style.alignment) {
            'left' => 0,
            'right' => pixels.width - width,
            _ => ((pixels.width - width) / 2).round(),
          };
      final y = pixels.y + ((pixels.height - height) / 2).round();
      if (src.length == 1) {
        // Keep both half-pixel edges of an odd-width centered value within
        // this component, as well as the canvas. The fit gate reserves 1px.
        final halfWidth = (width + 1) ~/ 2;
        final x = switch (c.style.alignment) {
          'right' => pixels.x + pixels.width,
          'center' =>
            (pixels.x + pixels.width / 2)
                .round()
                .clamp(
                  pixels.x + halfWidth,
                  pixels.x + pixels.width - halfWidth,
                )
                .toInt(),
          _ => pixels.x,
        };
        elements.add(
          NativeSceneNumber(
            x: x,
            y: y,
            source: src.single,
            digits: glyphs,
            align: c.style.alignment,
            leadingZero: c.padsWithZero,
            spacing: c.style.digitSpacing,
            unit: unit,
          ),
        );
      } else {
        var x = left;
        for (var i = 0; i < src.length; i++) {
          elements.add(
            NativeSceneNumber(
              x: x,
              y: y,
              source: src[i],
              digits: glyphs,
              spacing: c.style.digitSpacing,
            ),
          );
          final count = NativeSources.values[src[i]]!.digits;
          x += count * glyphs.first.width + (count - 1) * c.style.digitSpacing;
          if (i < dividers.length) {
            elements.add(NativeSceneImage(x: x, y: y, image: dividers[i]));
            x += dividers[i].width;
          }
        }
      }
    }
    return NativeSceneInput(
      width: project.profile.width,
      height: project.profile.height,
      id: nativeId,
      name: project.name,
      preview: preview,
      background: background,
      elements: elements,
    );
  }
}
