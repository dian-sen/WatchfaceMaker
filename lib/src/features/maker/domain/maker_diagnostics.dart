part of 'maker_domain.dart';

class MakerDiagnostic {
  const MakerDiagnostic({
    required this.code,
    required this.severity,
    required this.message,
    this.componentId,
  });
  final String code;
  final MakerDiagnosticSeverity severity;
  final String message;
  final String? componentId;
}

abstract final class MakerDiagnostics {
  /// These are project/editor checks. No firmware package size limit is claimed.
  static List<MakerDiagnostic> inspect(
    WatchfaceProject project, {
    int? packageBytes,
  }) {
    final result = <MakerDiagnostic>[
      MakerDiagnostic(
        code: 'bin_export_unavailable',
        severity: MakerDiagnosticSeverity.info,
        message: project.profile.binExportReason,
      ),
    ];
    void issue(
      String code,
      String message, {
      String? componentId,
      MakerDiagnosticSeverity severity = MakerDiagnosticSeverity.error,
    }) {
      result.add(
        MakerDiagnostic(
          code: code,
          severity: severity,
          message: message,
          componentId: componentId,
        ),
      );
    }

    if (!project.profile.isKnown) {
      issue(
        'unknown_profile',
        '机型尚未适配，尺寸仅用于预览；无法验证设备兼容性。',
        severity: MakerDiagnosticSeverity.warning,
      );
    }
    try {
      WatchfaceProject.fromJson(project.toJson());
    } on FormatException catch (error) {
      issue('invalid_project', error.message);
    }
    if (project.components.isEmpty ||
        project.components.every((component) => !component.visible)) {
      issue(
        'empty_canvas',
        '画布没有可见组件，请添加时间或文字。',
        severity: MakerDiagnosticSeverity.warning,
      );
    }
    final assets = {for (final asset in project.assets) asset.id: asset};
    for (final component in project.components) {
      final rect = component.rect;
      if (![
            rect.x,
            rect.y,
            rect.width,
            rect.height,
          ].every((value) => value.isFinite) ||
          rect.width <= 0 ||
          rect.height <= 0) {
        issue(
          'invalid_bounds',
          '组件位置和尺寸必须为有限数字，宽高必须大于零。',
          componentId: component.id,
        );
      } else if (rect.x < 0 ||
          rect.y < 0 ||
          rect.right > project.profile.width ||
          rect.bottom > project.profile.height) {
        issue(
          'out_of_bounds',
          '组件超出 ${project.profile.width} × ${project.profile.height} 的画布范围。',
          componentId: component.id,
        );
      }
      final asset = assets[component.assetId];
      if ((component.type == MakerComponentType.image &&
              component.assetId == null) ||
          (component.assetId != null && asset == null)) {
        issue(
          'missing_asset',
          '请为组件选择图片，或重新导入缺失的图片。',
          componentId: component.id,
        );
      }
      if (asset != null &&
          (asset.width > project.profile.width * 2 ||
              asset.height > project.profile.height * 2)) {
        issue(
          'image_oversized',
          '图片分辨率较大，缩小到画布尺寸有助于减小工程包。',
          componentId: component.id,
          severity: MakerDiagnosticSeverity.warning,
        );
      }
    }
    final bytes =
        packageBytes ??
        project.assets.fold<int>(
          utf8.encode(jsonEncode(project.toJson())).length,
          (sum, asset) => sum + asset.bytes,
        );
    if (bytes > 8 * 1024 * 1024) {
      issue(
        'package_large',
        '工程资源超过 8 MiB，建议压缩图片；此建议不代表设备 BIN 容量限制。',
        severity: MakerDiagnosticSeverity.warning,
      );
    }
    return List.unmodifiable(result);
  }
}
