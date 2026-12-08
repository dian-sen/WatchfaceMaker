import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../data/maker_project_repository.dart';
import '../domain/maker_domain.dart';
import 'maker_canvas.dart';
import 'maker_editor_diagnostics.dart';
import 'maker_image_plan.dart';

/// A read-only preview of the saved source, with independently owned photos.
class MakerAdaptProjectSheet extends StatefulWidget {
  const MakerAdaptProjectSheet({
    super.key,
    required this.source,
    required this.repository,
  });

  final WatchfaceProject source;
  final MakerProjectRepository repository;

  @override
  State<MakerAdaptProjectSheet> createState() => _MakerAdaptProjectSheetState();
}

class _MakerAdaptProjectSheetState extends State<MakerAdaptProjectSheet> {
  final _layouts = <String, WatchfaceProject>{};
  final _layoutErrors = <String, String>{};
  Map<String, ui.Image> _images = {};
  late final List<MakerDeviceProfile> _targets;
  late MakerDeviceProfile _target;
  bool _loading = true;
  bool _closed = false;
  bool _decoding = false;
  int _revision = 0;
  String? _imageError;

  @override
  void initState() {
    super.initState();
    _targets = MakerDeviceProfiles.all
        .where((profile) => profile.id != widget.source.profile.id)
        .toList();
    _target = _targets.firstWhere(
      (profile) =>
          profile.binExportCapability == MakerExportCapability.candidate,
      orElse: () => _targets.first,
    );
    for (final target in _targets) {
      try {
        _layouts[target.id] = widget.source.adaptToProfile(target);
      } on FormatException catch (error) {
        _layoutErrors[target.id] = error.message;
      }
    }
    _loadImages();
  }

  bool _current(int revision) => mounted && !_closed && revision == _revision;

  void _selectTarget(MakerDeviceProfile target) {
    if (!mounted || _closed || target.id == _target.id) return;
    setState(() {
      _target = target;
      _revision++;
      _loading = true;
      _imageError = null;
    });
    if (!_decoding) unawaited(_loadImages());
  }

  Future<void> _loadImages() async {
    if (_decoding) return;
    _decoding = true;
    try {
      while (mounted && !_closed) {
        final revision = _revision;
        final previous = _images;
        if (previous.isNotEmpty) {
          // Remove the old canvas before releasing photos it may still paint.
          setState(() => _images = {});
          await WidgetsBinding.instance.endOfFrame;
          for (final image in previous.values) {
            image.dispose();
          }
        }
        if (!mounted || _closed) break;
        if (!_current(revision)) continue;
        final project = _layouts[_target.id];
        final loaded = <String, ui.Image>{};
        try {
          final plans = project == null
              ? const <MakerImageDecodePlan>[]
              : MakerImagePlans.forProject(project);
          for (final plan in plans) {
            final bytes = await widget.repository.readAsset(
              widget.source,
              plan.asset.id,
            );
            if (!_current(revision)) break;
            if (bytes == null) throw const FormatException('找不到预览照片');
            final codec = await ui.instantiateImageCodec(
              bytes,
              targetWidth: plan.width,
              targetHeight: plan.height,
              allowUpscaling: false,
            );
            ui.Image image;
            try {
              image = (await codec.getNextFrame()).image;
            } finally {
              codec.dispose();
            }
            if (!_current(revision)) {
              image.dispose();
              break;
            }
            loaded[plan.asset.id] = image;
          }
          if (!_current(revision)) continue;
          setState(() {
            _images = Map.unmodifiable(loaded);
            _loading = false;
          });
          loaded.clear();
        } catch (error) {
          if (_current(revision)) {
            final previewError =
                error is FormatException &&
                    error.message == MakerImagePlans.pixelBudgetMessage
                ? const FormatException('适配预览照片总像素过多，请先减少可见照片或取景缩放')
                : error;
            setState(() {
              _imageError = '照片预览失败：$previewError';
              _loading = false;
            });
          }
        } finally {
          for (final image in loaded.values) {
            image.dispose();
          }
        }
        if (_current(revision)) break;
      }
    } finally {
      _decoding = false;
    }
  }

  void _complete(MakerDeviceProfile? target, {int? revision}) {
    if (!mounted || _closed) return;
    if (target != null &&
        (revision != _revision ||
            target.id != _target.id ||
            _loading ||
            _imageError != null ||
            !_layouts.containsKey(target.id))) {
      return;
    }
    _closed = true;
    Navigator.pop(context, target);
  }

  @override
  void dispose() {
    for (final image in _images.values) {
      image.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final target = _target;
    final revision = _revision;
    final preview = _layouts[target.id];
    final layoutError = _layoutErrors[_target.id];
    final issues = preview == null
        ? <MakerDiagnostic>[]
        : MakerEditorDiagnostics.inspect(preview);
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .85,
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('适配到其他机型', style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 8),
            Text('原作品：${widget.source.name}'),
            const SizedBox(height: 12),
            const Text('选择目标画布'),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final target in _targets)
                  ChoiceChip(
                    key: ValueKey('maker-adapt-target-${target.id}'),
                    label: Text(target.name),
                    selected: _target.id == target.id,
                    onSelected: (_) => _selectTarget(target),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text('${_target.width} × ${_target.height} 像素'),
            Text(
              _target.binExportCapability == MakerExportCapability.candidate
                  ? '可导出候选 BIN；尚未真机验证。'
                  : '仅编辑与预览，不能导出候选 BIN。',
            ),
            const SizedBox(height: 12),
            if (_loading)
              const SizedBox(
                height: 180,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_imageError != null)
              Text(_imageError!)
            else if (layoutError != null)
              Text('无法适配：$layoutError')
            else if (preview != null)
              Center(
                child: SizedBox(
                  height: 180,
                  child: AspectRatio(
                    aspectRatio: _target.width / _target.height,
                    child: IgnorePointer(
                      child: MakerCanvas(
                        key: const ValueKey('maker-adapt-preview'),
                        document: preview,
                        images: _images,
                      ),
                    ),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            const Text('前景组件等比缩放并居中，背景铺满目标画布。照片可能重新裁切，请检查取景与文字。'),
            if (issues.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('预览检查发现 ${issues.length} 项提示，创建后可在编辑器中调整。'),
              for (final issue in issues.take(3)) Text(issue.message),
            ],
            const SizedBox(height: 16),
            FilledButton(
              key: const ValueKey('maker-adapt-create'),
              onPressed: _loading || _imageError != null || preview == null
                  ? null
                  : () => _complete(target, revision: revision),
              child: const Text('创建适配副本'),
            ),
            TextButton(
              key: const ValueKey('maker-adapt-cancel'),
              onPressed: () => _complete(null),
              child: const Text('取消'),
            ),
          ],
        ),
      ),
    );
  }
}
