import '../domain/maker_domain.dart';
import 'maker_project_scene_adapter.dart';

final class MakerExperimentalExportStatus {
  const MakerExperimentalExportStatus({
    required this.ready,
    required this.reasons,
  });
  final bool ready;
  final List<String> reasons;

  static MakerExperimentalExportStatus inspect(
    WatchfaceProject project, {
    required Set<String> loadedImageIds,
  }) {
    final reasons = <String>[];
    if (project.components.any((c) => !c.visible)) {
      reasons.add('实验编译暂不支持隐藏组件。');
    }
    final declared = project.assets.map((a) => a.id).toSet();
    final referenced = project.components
        .where((c) => c.assetId != null)
        .map((c) => c.assetId!)
        .toSet();
    if (declared.length != project.assets.length ||
        !declared.containsAll(referenced)) {
      reasons.add('工程包含重复或未声明的图片资源。');
    }
    for (final component in project.sortedComponents) {
      if (component.assetId != null &&
          !loadedImageIds.contains(component.assetId)) {
        reasons.add('照片尚未载入，请等待解码完成。');
      }
    }
    try {
      MakerProjectSceneAdapter.validate(project);
    } catch (error) {
      final message = error is FormatException ? error.message : '$error';
      if (!reasons.contains(message)) reasons.add(message);
    }
    return MakerExperimentalExportStatus(
      ready: reasons.isEmpty,
      reasons: List.unmodifiable(reasons),
    );
  }

  bool get deviceInstallAvailable => false;
}
