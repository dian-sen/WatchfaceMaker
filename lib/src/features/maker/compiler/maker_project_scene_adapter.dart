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
        .where((c) => c.assetId != null)
        .map((c) => c.assetId!)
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
      if (c.style.cornerRadius != 0 ||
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
        MakerComponentType.time => const ['', 'HH:mm'],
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

  static List<String> sources(MakerComponent c) => switch (c.type) {
    MakerComponentType.time => const ['hour', 'minute'],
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
        .where((c) => c.type == MakerComponentType.battery)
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
      if (src.isEmpty) {
        final image = staticLayers[c.id]!;
        if (image.width != r.width.round() ||
            image.height != r.height.round()) {
          throw const FormatException('静态图层尺寸不符');
        }
        elements.add(
          NativeSceneImage(x: r.x.round(), y: r.y.round(), image: image),
        );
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
          src.fold<int>(
            0,
            (v, s) => v + NativeSources.values[s]!.digits * glyphs.first.width,
          ) +
          dividers.fold<int>(0, (v, g) => v + g.width) +
          (unit?.width ?? 0);
      if (width > r.width || height > r.height) {
        throw FormatException('${c.type.name}组件框不足，请放大组件或缩小字号');
      }
      final left =
          (r.x +
                  switch (c.style.alignment) {
                    'left' => 0.0,
                    'right' => r.width - width,
                    _ => (r.width - width) / 2,
                  })
              .round();
      final y = (r.y + (r.height - height) / 2).round();
      if (src.length == 1) {
        final x = switch (c.style.alignment) {
          'right' => r.right.round(),
          'center' => (r.x + r.width / 2).round(),
          _ => r.x.round(),
        };
        elements.add(
          NativeSceneNumber(
            x: x,
            y: y,
            source: src.single,
            digits: glyphs,
            align: c.style.alignment,
            leadingZero: false,
            unit: unit,
          ),
        );
      } else {
        var x = left;
        for (var i = 0; i < src.length; i++) {
          elements.add(
            NativeSceneNumber(x: x, y: y, source: src[i], digits: glyphs),
          );
          x += NativeSources.values[src[i]]!.digits * glyphs.first.width;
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
