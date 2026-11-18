import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:material_ui/material_ui.dart';

import '../data/maker_project_repository.dart';
import '../domain/maker_domain.dart';
import '../compiler/asset_image_rasterizer.dart';
import '../compiler/maker_export_capability.dart';
import '../compiler/maker_scene_rasterizer.dart';
import '../compiler/native_scene_compiler.dart';
import 'maker_canvas.dart';
import 'maker_crop_page.dart';
import 'maker_editor_diagnostics.dart';

class MakerEditorPage extends StatefulWidget {
  const MakerEditorPage({
    super.key,
    required this.project,
    required this.repository,
    this.isNew = false,
    this.startWithPhoto = false,
  });
  final WatchfaceProject project;
  final MakerProjectRepository repository;
  final bool isNew;
  final bool startWithPhoto;
  @override
  State<MakerEditorPage> createState() => _MakerEditorPageState();
}

class _MakerEditorPageState extends State<MakerEditorPage>
    with WidgetsBindingObserver {
  late final ProjectHistory _history = ProjectHistory(widget.project);
  final Map<String, ui.Image> _images = {};
  String? _selectedId;
  int _tab = 0;
  bool _busy = false;
  bool _allowPop = false;
  bool _discardOnDispose = false;
  late String? _savedContent = widget.isNew ? null : _content(widget.project);
  Timer? _saveDebounce;
  Future<bool>? _saving;
  final Map<String, Future<void>> _imageLoads = {};
  String _content(WatchfaceProject project) =>
      jsonEncode(project.toJson()..remove('updatedAt'));
  WatchfaceProject? _dragDocument;
  WatchfaceProject get _project => _dragDocument ?? _history.current;
  MakerComponent? get _selected {
    for (final component in _project.components) {
      if (component.id == _selectedId) return component;
    }
    return null;
  }

  bool get _dirty => _content(_project) != _savedContent;

  void _scheduleSave() {
    _saveDebounce?.cancel();
    if (_dirty) {
      _saveDebounce = Timer(const Duration(milliseconds: 800), () {
        if (mounted) unawaited(_save(quiet: true));
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_save(quiet: true));
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_loadImages());
    _scheduleSave();
    if (widget.startWithPhoto) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_photo());
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saveDebounce?.cancel();
    // Best effort only: a force-killed process cannot finish asynchronous IO.
    if (_dirty && !_discardOnDispose) unawaited(_save(quiet: true));
    for (final image in _images.values) {
      image.dispose();
    }
    super.dispose();
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _loadImages({
    WatchfaceProject? document,
    bool strict = false,
  }) async {
    final snapshot = document ?? _project;
    try {
      final referenced = snapshot.components
          .where((c) => c.visible && c.assetId != null)
          .map((c) => c.assetId!)
          .toSet();
      // Preview is bounded to native canvas resolution; unused/history assets
      // stay on disk and are decoded only when referenced again.
      for (final id in _images.keys.toList()) {
        if (!referenced.contains(id)) _images.remove(id)?.dispose();
      }
      var decodedPixels = 0;
      for (final asset in snapshot.assets.where(
        (a) => referenced.contains(a.id),
      )) {
        final scale = math.min(
          1.0,
          math.max(
            snapshot.profile.width / asset.width,
            snapshot.profile.height / asset.height,
          ),
        );
        final targetWidth = math.max(1, (asset.width * scale).ceil());
        final targetHeight = math.max(1, (asset.height * scale).ceil());
        decodedPixels += targetWidth * targetHeight;
        if (decodedPixels > 8000000) {
          throw StateError('预览照片总像素过多，请减少可见图片');
        }
        if (_images.containsKey(asset.id)) continue;
        final pending = _imageLoads.putIfAbsent(asset.id, () async {
          final bytes = await widget.repository.readAsset(snapshot, asset.id);
          if (bytes == null) throw StateError('找不到照片 ${asset.id}');
          final codec = await ui.instantiateImageCodec(
            bytes,
            targetWidth: targetWidth,
            targetHeight: targetHeight,
            allowUpscaling: false,
          );
          ui.Image image;
          try {
            image = (await codec.getNextFrame()).image;
          } finally {
            codec.dispose();
          }
          if (!mounted) {
            image.dispose();
            return;
          }
          setState(() => _images[asset.id] = image);
        });
        try {
          await pending;
        } finally {
          _imageLoads.remove(asset.id);
        }
      }
      if (strict &&
          snapshot.components.any(
            (c) =>
                c.visible &&
                c.assetId != null &&
                !_images.containsKey(c.assetId),
          )) {
        throw StateError('照片尚未就绪，无法导出完整预览');
      }
    } catch (error) {
      if (strict) rethrow;
      _message('照片读取失败：$error');
    }
  }

  void _apply(WatchfaceProject next) {
    setState(() => _history.apply(next));
    unawaited(_loadImages());
    _scheduleSave();
  }

  void _update(MakerComponent component) =>
      _apply(_project.updateComponent(component));

  Future<bool> _save({bool quiet = false}) async {
    _saveDebounce?.cancel();
    final pending = _saving;
    if (pending != null) {
      if (!await pending) return false;
      if (!_dirty) return true;
      return _save(quiet: quiet);
    }
    // Commit an in-progress drag before taking the immutable save snapshot.
    final drag = _dragDocument;
    if (drag != null) {
      _history.apply(drag);
      _dragDocument = null;
    }
    if (!_dirty) return true;
    final saved = _history.current.copyWith(updatedAt: DateTime.now());
    final operation = _persist(saved);
    _saving = operation;
    final success = await operation;
    if (identical(_saving, operation)) _saving = null;
    if (success && !quiet && _dirty) return _save(quiet: quiet);
    if (success && !quiet) _message('作品已保存到本机');
    if (success && mounted && _dirty) _scheduleSave();
    return success;
  }

  Future<bool> _persist(WatchfaceProject snapshot) async {
    try {
      await widget.repository.save(snapshot);
      // Never apply an older snapshot over edits made while IO was pending.
      _savedContent = _content(snapshot);
      if (mounted) setState(() {});
      return true;
    } catch (error) {
      _message('保存失败：$error');
      return false;
    }
  }

  Future<void> _leave() async {
    if (_busy) return;
    if (_dirty) {
      final choice = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('保存这次修改？'),
          content: const Text('离开后，未保存的修改会丢失。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, 'cancel'),
              child: const Text('继续编辑'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, 'discard'),
              child: const Text('不保存'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, 'save'),
              child: const Text('保存并离开'),
            ),
          ],
        ),
      );
      if (choice == null || choice == 'cancel') return;
      if (choice == 'save' && !await _save()) return;
      if (choice == 'discard') {
        _discardOnDispose = true;
        final pending = _saving;
        if (pending != null) await pending;
      }
      _saveDebounce?.cancel();
    }
    if (!mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.pop(context);
    });
  }

  MakerComponent? get _background => _project.components
      .where((c) => c.type == MakerComponentType.background)
      .firstOrNull;

  Future<void> _photo({MakerComponent? target, bool addImage = false}) async {
    if (_busy || target?.locked == true) return;
    if (addImage && _project.components.length >= 128) {
      _message('最多支持 128 个组件');
      return;
    }
    setState(() => _busy = true);
    ui.Image? previewImage;
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['png', 'jpg', 'jpeg'],
      );
      if (picked == null) return;
      final length = await picked.length();
      if (length == null || length > 8 * 1024 * 1024) {
        throw const FormatException('照片为空或超过 8 MB');
      }
      final bytes = await picked.readAsBytes();
      final inspected = AssetImageRasterizer.inspect(bytes);
      final hash = crypto.sha256.convert(bytes).toString();
      final component =
          target ??
          (addImage
              ? MakerComponent.create(
                  type: MakerComponentType.image,
                  profile: _project.profile,
                  layer:
                      _project.components.fold<int>(
                        0,
                        (v, c) => math.max(v, c.layer),
                      ) +
                      1,
                )
              : _background ??
                    MakerComponent.create(
                      type: MakerComponentType.background,
                      profile: _project.profile,
                      layer: -1,
                    ));
      // Decode a bounded preview only; full source remains unchanged on disk.
      final scale = math.min(
        1.0,
        1024 / math.max(inspected.width, inspected.height),
      );
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: math.max(1, (inspected.width * scale).round()),
        targetHeight: math.max(1, (inspected.height * scale).round()),
        allowUpscaling: false,
      );
      try {
        previewImage = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
      if (!mounted) return;
      final crop = await _showCrop(
        previewImage,
        component,
        const MakerImageCrop(),
      );
      if (crop == null || !mounted) return;
      final withAsset = await widget.repository.addImage(
        _project,
        bytes,
        fileName: picked.name,
      );
      final asset = withAsset.assets.firstWhere((a) => a.sha256 == hash);
      final attached = component.copyWith(assetId: asset.id, crop: crop);
      _apply(
        withAsset.components.any((c) => c.id == attached.id)
            ? withAsset.updateComponent(attached)
            : withAsset.addComponent(attached),
      );
      setState(() {
        _selectedId = attached.id;
        _tab = addImage || target?.type == MakerComponentType.image ? 2 : 0;
      });
      await _loadImages();
      _message('图片已添加，原图和取景均已保存');
    } catch (error) {
      _message('选择图片失败：$error');
    } finally {
      previewImage?.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cropImage(MakerComponent component) async {
    if (_busy || component.locked || component.assetId == null) return;
    setState(() => _busy = true);
    ui.Image? owned;
    try {
      await _loadImages(strict: true);
      final image = _images[component.assetId];
      if (image == null) throw const FormatException('图片未加载');
      owned = image.clone();
      if (!mounted) return;
      final crop = await _showCrop(owned, component, component.crop);
      if (crop != null && mounted) _update(component.copyWith(crop: crop));
    } catch (error) {
      _message('调整取景失败：$error');
    } finally {
      owned?.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<MakerImageCrop?> _showCrop(
    ui.Image image,
    MakerComponent component,
    MakerImageCrop initial,
  ) async {
    final route = MaterialPageRoute<MakerImageCrop>(
      builder: (_) => MakerCropPage(
        image: image,
        width: component.rect.width,
        height: component.rect.height,
        initial: initial,
      ),
    );
    final result = await Navigator.of(context).push(route);
    // pop resolves before the reverse animation and final repaint complete.
    await route.completed;
    return result;
  }

  void _backgroundColor(int color) {
    MakerComponent? background;
    for (final component in _project.components) {
      if (component.type == MakerComponentType.background) {
        background = component;
        break;
      }
    }
    background ??= MakerComponent.create(
      type: MakerComponentType.background,
      profile: _project.profile,
      layer: -1,
    );
    final changed = background.copyWith(
      clearAsset: true,
      crop: const MakerImageCrop(),
      style: background.style.copyWith(color: color),
    );
    _apply(
      _project.components.any((e) => e.id == changed.id)
          ? _project.updateComponent(changed)
          : _project.addComponent(changed),
    );
  }

  void _add(MakerComponentType type) {
    if (type == MakerComponentType.image) {
      unawaited(_photo(addImage: true));
      return;
    }
    if (_project.components.length >= 128) {
      _message('最多支持 128 个组件');
      return;
    }
    final maxLayer = _project.components.fold<int>(
      0,
      (v, e) => math.max(v, e.layer),
    );
    final component = MakerComponent.create(
      type: type,
      profile: _project.profile,
      layer: maxLayer + 1,
    );
    _apply(_project.addComponent(component));
    setState(() {
      _selectedId = component.id;
      _tab = 2;
    });
  }

  void _move(String id, Offset delta) {
    final component = _selected;
    if (component == null ||
        component.id != id ||
        component.locked ||
        component.type == MakerComponentType.background) {
      return;
    }
    final rect = component.rect;
    final next = component.copyWith(
      rect: rect.copyWith(
        x: (rect.x + delta.dx)
            .clamp(0, math.max(0, _project.profile.width - rect.width))
            .toDouble(),
        y: (rect.y + delta.dy)
            .clamp(0, math.max(0, _project.profile.height - rect.height))
            .toDouble(),
      ),
    );
    setState(() => _dragDocument = _project.updateComponent(next));
  }

  void _endDrag() {
    final result = _dragDocument;
    setState(() {
      _dragDocument = null;
      if (result != null) _history.apply(result);
    });
    _scheduleSave();
  }

  Future<void> _editText() async {
    final component = _selected;
    if (component == null || component.type != MakerComponentType.text) return;
    final controller = TextEditingController(text: component.text);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('编辑文字'),
        content: TextField(
          controller: controller,
          maxLength: 100,
          autofocus: true,
          decoration: const InputDecoration(hintText: '写一句喜欢的话'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 400), controller.dispose);
    if (value != null && mounted) _update(component.copyWith(text: value));
  }

  Future<void> _rename() async {
    final controller = TextEditingController(text: _project.name);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('作品名称'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 80,
          decoration: const InputDecoration(hintText: '给表盘起个名字'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text.trim().isNotEmpty) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
    // The dialog route may still be animating, so dispose after it is removed.
    Future<void>.delayed(const Duration(milliseconds: 400), controller.dispose);
    if (name != null && mounted) _apply(_project.copyWith(name: name));
  }

  Future<void> _export(String format) async {
    final snapshot = _project;
    setState(() => _busy = true);
    try {
      final Uint8List bytes;
      final String extension, mime;
      if (format == 'png') {
        await _loadImages(document: snapshot, strict: true);
        if (!mounted) return;
        bytes = await renderMakerPng(snapshot, images: _images);
        extension = 'png';
        mime = 'image/png';
      } else if (format == 'json') {
        bytes = Uint8List.fromList(
          utf8.encode(
            const JsonEncoder.withIndent('  ').convert(snapshot.toJson()),
          ),
        );
        extension = 'json';
        mime = 'application/json';
      } else {
        bytes = await widget.repository.exportProject(snapshot);
        extension = 'wfproject';
        mime = 'application/zip';
      }
      final safeName = snapshot.name.replaceAll(
        RegExp(r'[\\/:*?"<>|\x00-\x1f]'),
        '_',
      );
      final result = await FilePicker.saveFile(
        fileName: '$safeName.$extension',
        mimeType: mime,
        bytes: bytes,
      );
      _message(result == null ? '已取消导出' : '导出成功');
    } catch (error) {
      _message('导出失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _exportExperimental() async {
    final snapshot = _project;
    final owned = <String, ui.Image>{};
    setState(() => _busy = true);
    try {
      await _loadImages(document: snapshot, strict: true);
      if (!mounted) return;
      final capability = MakerExperimentalExportStatus.inspect(
        snapshot,
        loadedImageIds: _images.keys.toSet(),
      );
      if (!capability.ready) {
        throw FormatException(capability.reasons.join('；'));
      }
      final id = (100000000 + math.Random.secure().nextInt(900000000))
          .toString();
      for (final entry in _images.entries) {
        owned[entry.key] = entry.value.clone();
      }
      final scene = await MakerSceneRasterizer.rasterize(
        snapshot,
        nativeId: id,
        images: owned,
      );
      if (!mounted) return;
      final result = const NativeSceneCompiler().compile(scene);
      final safeName = snapshot.name.replaceAll(
        RegExp(r'[\\/:*?"<>|\x00-\x1f]'),
        '_',
      );
      final saved = await FilePicker.saveFile(
        fileName: '$safeName.experimental.face',
        mimeType: 'application/octet-stream',
        bytes: result.bytes,
      );
      _message(saved == null ? '已取消导出' : '实验研究包已导出，不能直接安装到手环。');
    } catch (error) {
      _message(
        error is FormatException ? '实验导出被阻止：${error.message}' : '实验导出失败，请重试。',
      );
    } finally {
      for (final image in owned.values) {
        image.dispose();
      }
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showExport() async {
    final capability = MakerExperimentalExportStatus.inspect(
      _project,
      loadedImageIds: _images.keys.toSet(),
    );
    final result = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .88,
      ),
      builder: (context) => SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('导出作品', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 12),
              const Text('推荐导出工程 ZIP，照片和组件会一起打包，之后可继续编辑。'),
              ListTile(
                leading: const Icon(Icons.folder_zip_outlined),
                title: const Text('工程 ZIP（.wfproject）'),
                subtitle: const Text('完整工程，包含照片；可重新导入'),
                onTap: () => Navigator.pop(context, 'zip'),
              ),
              ListTile(
                leading: const Icon(Icons.image_outlined),
                title: const Text('预览 PNG'),
                subtitle: Text(
                  '${_project.profile.width} × ${_project.profile.height} 像素，使用示例数据',
                ),
                onTap: () => Navigator.pop(context, 'png'),
              ),
              ListTile(
                leading: const Icon(Icons.code),
                title: const Text('工程 JSON'),
                subtitle: const Text('仅布局与资源清单，不包含照片；有照片请选 ZIP'),
                onTap: () => Navigator.pop(context, 'json'),
              ),
              const Divider(),
              ListTile(
                leading: Icon(
                  capability.ready
                      ? Icons.science_outlined
                      : Icons.info_outline,
                ),
                title: Text(capability.ready ? '实验研究包（不可安装）' : '实验编译暂不可用'),
                subtitle: Text(
                  capability.ready
                      ? '仅供研究；生成时继续检查字形。目标机型未验证，请勿安装。'
                      : capability.reasons.join('；'),
                ),
                enabled: capability.ready && !_busy,
                onTap: capability.ready
                    ? () => Navigator.pop(context, 'experimental')
                    : null,
              ),
              const ListTile(
                enabled: false,
                leading: Icon(Icons.block),
                title: Text('设备 BIN · 尚未验证'),
                subtitle: Text('手环 9 / 9 Pro 尚未通过真机验证，暂不可导出安装。'),
              ),
              ...MakerDiagnostics.inspect(_project)
                  .where((e) => e.code != 'bin_export_unavailable')
                  .map(
                    (e) => Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(e.message),
                    ),
                  ),
            ],
          ),
        ),
      ),
    );
    if (result != null && mounted) {
      if (result == 'experimental') {
        await _exportExperimental();
      } else {
        await _export(result);
      }
    }
  }

  Future<void> _showDiagnostics() async {
    final issues = MakerEditorDiagnostics.inspect(_project);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(sheetContext).height * .72,
          child: Column(
            children: [
              ListTile(
                leading: Icon(
                  issues.any((i) => i.severity == MakerDiagnosticSeverity.error)
                      ? Icons.error_outline
                      : issues.length > 1
                      ? Icons.warning_amber
                      : Icons.check_circle_outline,
                ),
                title: Text(
                  issues.length == 1 &&
                          issues.first.code == 'bin_export_unavailable'
                      ? '编辑检查通过'
                      : '发现 ${issues.length - 1} 个编辑提示',
                ),
                subtitle: const Text('这些提示用于编辑和预览，不代表手环固件兼容性。'),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  itemCount: issues.length,
                  itemBuilder: (_, index) {
                    final issue = issues[index];
                    if (issue.code == 'bin_export_unavailable') {
                      return const SizedBox.shrink();
                    }
                    final repaired = MakerEditorDiagnostics.repair(
                      _project,
                      issue,
                    );
                    return ListTile(
                      leading: Icon(
                        issue.severity == MakerDiagnosticSeverity.error
                            ? Icons.error_outline
                            : Icons.warning_amber_outlined,
                      ),
                      title: Text(issue.message),
                      trailing: repaired == null
                          ? null
                          : TextButton(
                              onPressed: () {
                                Navigator.pop(sheetContext);
                                _apply(_project.updateComponent(repaired));
                                setState(() => _selectedId = repaired.id);
                              },
                              child: const Text('修正'),
                            ),
                      onTap: issue.componentId == null
                          ? null
                          : () {
                              Navigator.pop(sheetContext);
                              setState(() {
                                _selectedId = issue.componentId;
                                _tab = 2;
                              });
                            },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _preview() async {
    final snapshot = _project;
    setState(() => _busy = true);
    try {
      await _loadImages(document: snapshot, strict: true);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _MakerPreviewPage(project: snapshot, images: _images),
        ),
      );
    } catch (error) {
      _message('预览失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: '返回作品',
            onPressed: _busy ? null : _leave,
            icon: const Icon(Icons.arrow_back),
          ),
          title: InkWell(
            onTap: _busy ? null : _rename,
            child: Text(
              '${_project.name}${_dirty ? ' · 未保存' : ''}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          actions: [
            TextButton(
              onPressed: _busy ? null : _save,
              child: const Text('保存'),
            ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (_busy) const LinearProgressIndicator(minHeight: 2),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: '撤销',
                      onPressed: !_busy && _history.canUndo
                          ? () {
                              setState(() => _history.undo());
                              unawaited(_loadImages());
                              _scheduleSave();
                            }
                          : null,
                      icon: const Icon(Icons.undo),
                    ),
                    IconButton(
                      tooltip: '重做',
                      onPressed: !_busy && _history.canRedo
                          ? () {
                              setState(() => _history.redo());
                              unawaited(_loadImages());
                              _scheduleSave();
                            }
                          : null,
                      icon: const Icon(Icons.redo),
                    ),
                    const Spacer(),
                    IconButton(
                      tooltip: '检查问题',
                      onPressed: _busy ? null : _showDiagnostics,
                      icon: const Icon(Icons.fact_check_outlined),
                    ),
                    TextButton.icon(
                      onPressed: _busy ? null : _preview,
                      icon: const Icon(Icons.visibility_outlined),
                      label: const Text('预览'),
                    ),
                    TextButton.icon(
                      onPressed: _busy ? null : _showExport,
                      icon: const Icon(Icons.ios_share),
                      label: const Text('导出'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Container(
                  width: double.infinity,
                  color: colors.surfaceContainerLow,
                  padding: const EdgeInsets.all(16),
                  child: AbsorbPointer(
                    absorbing: _busy,
                    child: MakerCanvas(
                      document: _project,
                      images: _images,
                      selectedId: _selectedId,
                      onSelect: (id) => setState(() => _selectedId = id),
                      onDragStart: () {
                        _saveDebounce?.cancel();
                      },
                      onMove: _move,
                      onDragEnd: _endDrag,
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Text(
                  '${_project.profile.name} · ${_project.profile.width} × ${_project.profile.height} · '
                  '${_selected == null ? '点击组件选中，拖动调整位置' : '${_label(_selected!.type)}${_selected!.locked ? '已锁定' : '已选中'}'}',
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 2,
                ),
              ),
              SizedBox(
                height: MediaQuery.sizeOf(context).height < 650 ? 150 : 198,
                child: AbsorbPointer(
                  absorbing: _busy,
                  child: SingleChildScrollView(
                    key: ValueKey('maker-panel-$_tab'),
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                    child: _panel(),
                  ),
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: (value) {
            if (!_busy) setState(() => _tab = value);
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.photo_outlined),
              label: '背景',
            ),
            NavigationDestination(
              icon: Icon(Icons.add_circle_outline),
              label: '添加',
            ),
            NavigationDestination(icon: Icon(Icons.tune), label: '样式'),
            NavigationDestination(
              icon: Icon(Icons.layers_outlined),
              label: '图层',
            ),
          ],
        ),
      ),
    );
  }

  Widget _panel() => switch (_tab) {
    0 => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: () => _photo(),
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('选择照片'),
            ),
            if (_background?.assetId != null)
              OutlinedButton.icon(
                onPressed: () => _cropImage(_background!),
                icon: const Icon(Icons.crop),
                label: const Text('调整取景'),
              ),
          ],
        ),
        const SizedBox(height: 12),
        const Text('或使用纯色背景（会移除照片）'),
        const SizedBox(height: 8),
        _palette((color) => _backgroundColor(color)),
      ],
    ),
    1 => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('选择要添加的信息'),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children:
              [
                    MakerComponentType.time,
                    MakerComponentType.date,
                    MakerComponentType.battery,
                    MakerComponentType.steps,
                    MakerComponentType.text,
                    MakerComponentType.image,
                  ]
                  .map(
                    (type) => ActionChip(
                      avatar: Icon(_icon(type), size: 20),
                      label: Text(_label(type)),
                      onPressed: () => _add(type),
                    ),
                  )
                  .toList(),
        ),
        const SizedBox(height: 12),
        const Text('添加后可拖动位置，在「样式」调整大小和颜色。'),
      ],
    ),
    2 => _stylePanel(),
    _ => _layerPanel(),
  };
  Widget _stylePanel() {
    final selected = _selected;
    if (selected == null) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('先在画布或「图层」中选择一个组件。'),
      );
    }
    if (selected.type == MakerComponentType.background) {
      return const Text('背景请在「背景」中调整照片或底色。');
    }
    if (selected.locked) return const Text('组件已锁定，请先在「图层」解锁。');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (selected.type == MakerComponentType.image)
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => _photo(target: selected),
                icon: const Icon(Icons.photo),
                label: Text(selected.assetId == null ? '选择图片' : '更换图片'),
              ),
              if (selected.assetId != null)
                OutlinedButton.icon(
                  onPressed: () => _cropImage(selected),
                  icon: const Icon(Icons.crop),
                  label: const Text('调整取景'),
                ),
            ],
          ),
        if (selected.type == MakerComponentType.time ||
            selected.type == MakerComponentType.date) ...[
          const Text('显示格式'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final format
                  in selected.type == MakerComponentType.time
                      ? const ['HH:mm', 'hh:mm']
                      : const ['MM/dd', 'dd/MM', 'yyyy-MM-dd'])
                ChoiceChip(
                  label: Text(switch (format) {
                    'HH:mm' => '24小时',
                    'hh:mm' => '12小时',
                    'MM/dd' => '月/日',
                    'dd/MM' => '日/月',
                    _ => '年-月-日',
                  }),
                  selected:
                      selected.format == format ||
                      selected.format.isEmpty &&
                          format ==
                              (selected.type == MakerComponentType.time
                                  ? 'HH:mm'
                                  : 'MM/dd'),
                  onSelected: (_) => _update(selected.copyWith(format: format)),
                ),
            ],
          ),
          const SizedBox(height: 8),
        ],
        if (selected.type == MakerComponentType.text)
          OutlinedButton.icon(
            onPressed: _editText,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('编辑文字'),
          ),
        Row(
          children: [
            Text(
              '${_label(selected.type)} · 字号 ${selected.style.fontSize.round()}',
            ),
            const Spacer(),
            IconButton(
              tooltip: '粗体',
              isSelected: selected.style.bold,
              icon: const Icon(Icons.format_bold),
              onPressed: () => _update(
                selected.copyWith(
                  style: selected.style.copyWith(bold: !selected.style.bold),
                ),
              ),
            ),
          ],
        ),
        Slider(
          value: selected.style.fontSize.clamp(8, 120).toDouble(),
          min: 8,
          max: 120,
          divisions: 112,
          label: '${selected.style.fontSize.round()}',
          onChangeStart: (_) {
            _saveDebounce?.cancel();
          },
          onChanged: (value) => setState(
            () => _dragDocument = _project.updateComponent(
              _selected!.copyWith(
                style: _selected!.style.copyWith(fontSize: value),
              ),
            ),
          ),
          onChangeEnd: (_) => _endDrag(),
        ),
        _palette(
          (color) => _update(
            _selected!.copyWith(style: _selected!.style.copyWith(color: color)),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final alignment in ['left', 'center', 'right'])
              ChoiceChip(
                label: Text(switch (alignment) {
                  'left' => '左对齐',
                  'right' => '右对齐',
                  _ => '居中',
                }),
                selected: selected.style.alignment == alignment,
                onSelected: (_) => _update(
                  selected.copyWith(
                    style: selected.style.copyWith(alignment: alignment),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Text('位置 X ${selected.rect.x.round()} · Y ${selected.rect.y.round()}'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => _update(
                selected.copyWith(
                  rect: selected.rect.copyWith(
                    x: math.max(
                      0,
                      (_project.profile.width - selected.rect.width) / 2,
                    ),
                  ),
                ),
              ),
              icon: const Icon(Icons.align_horizontal_center),
              label: const Text('水平居中'),
            ),
            OutlinedButton.icon(
              onPressed: () => _update(
                selected.copyWith(
                  rect: selected.rect.copyWith(
                    y: math.max(
                      0,
                      (_project.profile.height - selected.rect.height) / 2,
                    ),
                  ),
                ),
              ),
              icon: const Icon(Icons.align_vertical_center),
              label: const Text('垂直居中'),
            ),
          ],
        ),
        Wrap(
          spacing: 4,
          children: [
            IconButton(
              tooltip: '向左微调',
              onPressed: () => _nudge(const Offset(-1, 0)),
              icon: const Icon(Icons.arrow_back),
            ),
            IconButton(
              tooltip: '向右微调',
              onPressed: () => _nudge(const Offset(1, 0)),
              icon: const Icon(Icons.arrow_forward),
            ),
            IconButton(
              tooltip: '向上微调',
              onPressed: () => _nudge(const Offset(0, -1)),
              icon: const Icon(Icons.arrow_upward),
            ),
            IconButton(
              tooltip: '向下微调',
              onPressed: () => _nudge(const Offset(0, 1)),
              icon: const Icon(Icons.arrow_downward),
            ),
          ],
        ),
        Text(
          '组件框 ${selected.rect.width.round()} × ${selected.rect.height.round()}，过大文字会裁切。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Slider(
          value: selected.rect.width
              .clamp(
                math.min(24, _project.profile.width),
                _project.profile.width,
              )
              .toDouble(),
          min: math.min(24, _project.profile.width).toDouble(),
          max: _project.profile.width.toDouble(),
          label: '宽度',
          onChangeStart: (_) {
            _saveDebounce?.cancel();
          },
          onChanged: (value) {
            final c = _selected!;
            setState(
              () => _dragDocument = _project.updateComponent(
                c.copyWith(
                  rect: c.rect.copyWith(
                    width: value,
                    x: math.min(c.rect.x, _project.profile.width - value),
                  ),
                ),
              ),
            );
          },
          onChangeEnd: (_) => _endDrag(),
        ),
        Slider(
          value: selected.rect.height
              .clamp(
                math.min(24, _project.profile.height),
                _project.profile.height,
              )
              .toDouble(),
          min: math.min(24, _project.profile.height).toDouble(),
          max: _project.profile.height.toDouble(),
          label: '高度',
          onChangeStart: (_) {
            _saveDebounce?.cancel();
          },
          onChanged: (value) {
            final c = _selected!;
            setState(
              () => _dragDocument = _project.updateComponent(
                c.copyWith(
                  rect: c.rect.copyWith(
                    height: value,
                    y: math.min(c.rect.y, _project.profile.height - value),
                  ),
                ),
              ),
            );
          },
          onChangeEnd: (_) => _endDrag(),
        ),
      ],
    );
  }

  void _nudge(Offset delta) {
    _move(_selectedId!, delta);
    _endDrag();
  }

  Widget _layerPanel() => Column(
    children: _project.sortedComponents.reversed
        .map(
          (component) => Card(
            color: _selectedId == component.id
                ? Theme.of(context).colorScheme.secondaryContainer
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Column(
                children: [
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(_icon(component.type)),
                    title: Text(_label(component.type)),
                    subtitle: Text(component.locked ? '已锁定' : '点击选择并编辑'),
                    onTap: () => setState(() => _selectedId = component.id),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: component.visible ? '隐藏组件' : '显示组件',
                          onPressed: () => _update(
                            component.copyWith(visible: !component.visible),
                          ),
                          icon: Icon(
                            component.visible
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                        IconButton(
                          tooltip: component.locked ? '解锁组件' : '锁定组件',
                          onPressed: () => _update(
                            component.copyWith(locked: !component.locked),
                          ),
                          icon: Icon(
                            component.locked
                                ? Icons.lock_outline
                                : Icons.lock_open,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_selectedId == component.id &&
                      component.type != MakerComponentType.background)
                    Wrap(
                      spacing: 8,
                      children: [
                        TextButton.icon(
                          onPressed: component.locked
                              ? null
                              : () => _reorder(component, true),
                          icon: const Icon(Icons.vertical_align_top, size: 18),
                          label: const Text('上移一层'),
                        ),
                        TextButton.icon(
                          onPressed: component.locked
                              ? null
                              : () => _reorder(component, false),
                          icon: const Icon(
                            Icons.vertical_align_bottom,
                            size: 18,
                          ),
                          label: const Text('下移一层'),
                        ),
                        TextButton.icon(
                          onPressed: component.locked
                              ? null
                              : () {
                                  _apply(
                                    _project.removeComponent(component.id),
                                  );
                                  setState(() => _selectedId = null);
                                },
                          icon: const Icon(Icons.delete_outline, size: 18),
                          label: const Text('删除'),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        )
        .toList(),
  );
  void _reorder(MakerComponent component, bool up) {
    final components = _project.sortedComponents
        .where((e) => e.type != MakerComponentType.background)
        .toList();
    final index = components.indexWhere((e) => e.id == component.id);
    final target = index + (up ? 1 : -1);
    if (target < 0 || target >= components.length) return;
    components.removeAt(index);
    components.insert(target, component);
    final backgrounds = _project.components
        .where((e) => e.type == MakerComponentType.background)
        .map((e) => e.copyWith(layer: -1));
    _apply(
      _project.copyWith(
        components: [
          ...backgrounds,
          for (var i = 0; i < components.length; i++)
            components[i].copyWith(layer: i),
        ],
      ),
    );
  }

  Widget _palette(ValueChanged<int> onColor) => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final color in const [
        0xFFFFFFFF,
        0xFF101827,
        0xFF3157D5,
        0xFF53D8C2,
        0xFFFFCE73,
        0xFFFF8EAB,
      ])
        Semantics(
          button: true,
          label: '颜色 ${color.toRadixString(16)}',
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => onColor(color),
            child: Container(
              width: 48,
              height: 48,
              padding: const EdgeInsets.all(6),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: Color(color),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Theme.of(context).colorScheme.outline,
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

String _label(MakerComponentType type) => switch (type) {
  MakerComponentType.background => '背景',
  MakerComponentType.time => '数字时间',
  MakerComponentType.date => '日期',
  MakerComponentType.battery => '电量',
  MakerComponentType.steps => '步数',
  MakerComponentType.text => '文字',
  MakerComponentType.image => '图片',
};
IconData _icon(MakerComponentType type) => switch (type) {
  MakerComponentType.background ||
  MakerComponentType.image => Icons.photo_outlined,
  MakerComponentType.time => Icons.schedule,
  MakerComponentType.date => Icons.calendar_today_outlined,
  MakerComponentType.battery => Icons.battery_std,
  MakerComponentType.steps => Icons.directions_walk,
  MakerComponentType.text => Icons.text_fields,
};

class _MakerPreviewPage extends StatefulWidget {
  const _MakerPreviewPage({required this.project, required this.images});
  final WatchfaceProject project;
  final Map<String, ui.Image> images;
  @override
  State<_MakerPreviewPage> createState() => _MakerPreviewPageState();
}

class _MakerPreviewPageState extends State<_MakerPreviewPage> {
  double _hour = 10, _battery = 86, _steps = 6280;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('模拟预览')),
    body: SafeArea(
      child: Column(
        children: [
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('以下是模拟数据，不读取设备健康信息。'),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: MakerCanvas(
                document: widget.project,
                images: widget.images,
                data: MakerPreviewData(
                  hour: _hour.round(),
                  battery: _battery.round(),
                  steps: _steps.round(),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 216,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  _slider(
                    '时间 ${_hour.round().toString().padLeft(2, '0')}:08',
                    _hour,
                    23,
                    (v) => setState(() => _hour = v),
                  ),
                  _slider(
                    '电量 ${_battery.round()}%',
                    _battery,
                    100,
                    (v) => setState(() => _battery = v),
                  ),
                  _slider(
                    '步数 ${_steps.round()}',
                    _steps,
                    20000,
                    (v) => setState(() => _steps = v),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
  Widget _slider(
    String label,
    double value,
    double max,
    ValueChanged<double> onChanged,
  ) => Row(
    children: [
      SizedBox(width: 116, child: Text(label)),
      Expanded(
        child: Slider(
          value: value,
          max: max,
          divisions: max == 20000 ? 200 : max.toInt(),
          onChanged: onChanged,
        ),
      ),
    ],
  );
}
