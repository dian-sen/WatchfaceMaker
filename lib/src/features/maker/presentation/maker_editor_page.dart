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
import '../compiler/maker_bin_export_service.dart';
import '../compiler/maker_scene_rasterizer.dart';
import '../compiler/native_scene_compiler.dart';
import 'maker_canvas.dart';
import 'maker_preview_controls.dart';
import 'maker_crop_page.dart';
import 'maker_bin_export_page.dart';
import 'maker_editor_diagnostics.dart';
import 'maker_digit_images_dialog.dart';
import 'maker_unit_image_dialog.dart';
import 'maker_image_plan.dart';
import 'maker_layout_dialog.dart';

enum _MakerSlider { spacing, opacity, fontSize, width, height }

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
  bool _disposing = false;
  late String? _savedContent = widget.isNew ? null : _content(widget.project);
  Timer? _saveDebounce;
  Future<bool>? _saving;
  Future<void>? _imageRefresh;
  String _content(WatchfaceProject project) =>
      jsonEncode(project.toJson()..remove('updatedAt'));
  WatchfaceProject? _dragDocument;
  int _dragRevision = 0;
  int _spacingRevision = 0;
  String? _spacingDragId;
  _MakerSlider? _sliderKind;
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
    if (_dirty && _spacingDragId == null) {
      _saveDebounce = Timer(const Duration(milliseconds: 800), () {
        if (mounted && _spacingDragId == null) unawaited(_save(quiet: true));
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
    _disposing = true;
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
    Future<void>? pending;
    try {
      // Serialize the whole cache, including budget checks and replacements.
      // A waiting editor refresh takes the latest document after the prior load.
      while (_imageRefresh != null) {
        try {
          await _imageRefresh;
        } catch (_) {
          // The owning request reports its failure; this request can retry.
        }
        if (!mounted) return;
      }
      if (!mounted) return;
      pending = _refreshImages(document ?? _project);
      _imageRefresh = pending;
      await pending;
    } catch (error) {
      if (strict) rethrow;
      _message('照片读取失败：$error');
    } finally {
      if (identical(_imageRefresh, pending)) {
        _imageRefresh = null;
      }
    }
  }

  Future<void> _refreshImages(WatchfaceProject snapshot) async {
    final referenced = MakerImagePlans.visibleAssetIds(snapshot);
    // Preflight every photo and digit before allocating or replacing the cache.
    // The shared planner retains the 8M budget and original glyph dimensions.
    final plans = MakerImagePlans.forProject(snapshot).toList();
    for (final id in _images.keys.toList()) {
      if (!referenced.contains(id)) _images.remove(id)?.dispose();
    }
    int addedPixels(MakerImageDecodePlan plan) {
      final cached = _images[plan.asset.id];
      return plan.width * plan.height -
          (cached == null ? 0 : cached.width * cached.height);
    }

    // Free oversized caches before growing others, irrespective of asset order.
    plans.sort((a, b) => addedPixels(a).compareTo(addedPixels(b)));
    for (final plan in plans) {
      final asset = plan.asset;
      final cached = _images[asset.id];
      if (cached?.width == plan.width && cached?.height == plan.height) {
        continue;
      }
      final bytes = await widget.repository.readAsset(snapshot, asset.id);
      if (!mounted) return;
      if (bytes == null) throw StateError('找不到照片 ${asset.id}');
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
      if (!mounted ||
          !MakerImagePlans.visibleAssetIds(_project).contains(asset.id)) {
        image.dispose();
        if (!mounted) return;
        continue;
      }
      final previous = _images[asset.id];
      setState(() => _images[asset.id] = image);
      previous?.dispose();
    }
    if (referenced.any((id) => !_images.containsKey(id))) {
      throw StateError('图片尚未就绪，无法导出完整预览');
    }
  }

  bool _commitDrag() {
    final pending = _dragDocument;
    if (pending == null) return false;
    _dragDocument = null;
    _history.apply(pending);
    return true;
  }

  bool _commitActiveSlider() {
    if (_spacingDragId == null) return false;
    var committed = false;
    void finish() {
      committed = _commitDrag();
      _spacingDragId = null;
      _sliderKind = null;
      _dragRevision++;
      _spacingRevision++;
    }

    if (mounted && !_disposing) {
      setState(finish);
    } else {
      finish();
    }
    if (committed && mounted && !_disposing) unawaited(_loadImages());
    return committed;
  }

  bool _beginBusy() {
    if (!mounted || _busy) return false;
    var committed = false;
    setState(() {
      committed = _commitDrag();
      _spacingDragId = null;
      _sliderKind = null;
      _dragRevision++;
      _spacingRevision++;
      _busy = true;
    });
    if (committed) unawaited(_loadImages());
    // Starting a gesture pauses autosave, even if it made no actual change.
    _scheduleSave();
    return true;
  }

  void _apply(WatchfaceProject next) {
    setState(() {
      _commitDrag();
      _spacingDragId = null;
      _sliderKind = null;
      _dragRevision++;
      _spacingRevision++;
      _history.apply(next);
    });
    unawaited(_loadImages());
    _scheduleSave();
  }

  void _select(String? id, {bool fromCanvas = false}) {
    if (_selectedId == id) return;
    var committed = false;
    setState(() {
      committed = _commitDrag();
      _spacingDragId = null;
      _sliderKind = null;
      // The Canvas selects at the start of its own pan. Preserve that new
      // gesture while still invalidating every old spacing callback.
      if (!fromCanvas) {
        _dragRevision++;
      }
      _spacingRevision++;
      _selectedId = id;
    });
    if (committed) unawaited(_loadImages());
    // The selection change cancels any stationary Canvas gesture too; restore
    // a debounce that its onDragStart may have paused.
    _scheduleSave();
  }

  void _changeHistory({required bool redo}) {
    if (_busy) return;
    setState(() {
      _commitDrag();
      _spacingDragId = null;
      _sliderKind = null;
      _dragRevision++;
      _spacingRevision++;
      if (redo) {
        _history.redo();
      } else {
        _history.undo();
      }
    });
    unawaited(_loadImages());
    _scheduleSave();
  }

  void _update(MakerComponent component) =>
      _apply(_project.updateComponent(component));

  Future<void> _editLayout(MakerComponent component) async {
    if (_busy ||
        component.locked ||
        component.type == MakerComponentType.background) {
      return;
    }
    final rect = await MakerLayoutDialog.show(
      context,
      initial: component.rect,
      canvasWidth: _project.profile.width.toDouble(),
      canvasHeight: _project.profile.height.toDouble(),
    );
    if (!mounted || _busy || rect == null) return;
    final current = _project.components
        .where((c) => c.id == component.id)
        .firstOrNull;
    if (current == null ||
        current.locked ||
        current.type == MakerComponentType.background) {
      return;
    }
    _update(current.copyWith(rect: rect));
  }

  void _align(MakerComponent component, MakerCanvasAlignment alignment) {
    if (_busy) return;
    // Explicit layout actions end the current edit before applying a new one.
    if (_spacingDragId != null) {
      _commitActiveSlider();
      _scheduleSave();
    } else if (_dragDocument != null) {
      _endDrag();
    }
    try {
      final next = _project.alignComponent(component.id, alignment: alignment);
      if (!identical(next, _project)) _apply(next);
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  void _duplicate(MakerComponent component) {
    if (_busy ||
        component.locked ||
        component.type == MakerComponentType.background) {
      return;
    }
    try {
      final next = _project.duplicateComponent(component.id);
      final clone = next.components.last;
      _apply(next);
      setState(() {
        _selectedId = clone.id;
        _tab = 2;
      });
    } on FormatException catch (error) {
      _message(error.message);
    }
  }

  Future<bool> _save({bool quiet = false}) async {
    // Explicit/lifecycle saves finish a slider before waiting for earlier IO.
    // Its old pointer callbacks must not start a second history transaction.
    _commitActiveSlider();
    _saveDebounce?.cancel();
    final pending = _saving;
    if (pending != null) {
      if (!await pending) return false;
      // An older request must not finish a slider started while it awaited IO.
      if (_spacingDragId != null) return !_dirty;
      if (!_dirty) return true;
      return _save(quiet: quiet);
    }
    // Commit an in-progress drag before taking the immutable save snapshot.
    final drag = _dragDocument;
    if (drag != null) {
      _history.apply(drag);
      _dragDocument = null;
      unawaited(_loadImages());
    }
    if (!_dirty) return true;
    final saved = _history.current.copyWith(updatedAt: DateTime.now());
    final operation = _persist(saved);
    _saving = operation;
    final success = await operation;
    if (identical(_saving, operation)) _saving = null;
    if (success && _spacingDragId != null) return !_dirty;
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
    final effectiveTarget = target ?? (addImage ? null : _background);
    if (_busy || effectiveTarget?.locked == true) return;
    if (addImage && _project.components.length >= 128) {
      _message('最多支持 128 个组件');
      return;
    }
    if (!_beginBusy()) return;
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
    if (!_beginBusy()) return;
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
    if (_busy || _background?.locked == true) return;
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
    if (_busy ||
        _spacingDragId != null ||
        component == null ||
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
    final committed = _dragDocument != null;
    if (committed) {
      setState(_commitDrag);
      unawaited(_loadImages());
    }
    // Even a stationary drag pauses the existing save debounce at start.
    _scheduleSave();
  }

  MakerComponent? _sliderTarget(String id, int revision, _MakerSlider kind) {
    final c = _selected;
    if (!mounted ||
        _busy ||
        revision != _spacingRevision ||
        c == null ||
        c.id != id ||
        c.locked ||
        c.type == MakerComponentType.background ||
        (kind == _MakerSlider.spacing &&
            c.type != MakerComponentType.text &&
            !c.type.isNumeric) ||
        (kind == _MakerSlider.fontSize && c.type == MakerComponentType.image)) {
      return null;
    }
    return c;
  }

  void _rotateText(String id, int revision, int angle) {
    final current = _sliderTarget(id, revision, _MakerSlider.opacity);
    if (current == null ||
        current.type != MakerComponentType.text ||
        !const [0, 90, 180, 270].contains(angle) ||
        current.style.textRotation == angle) {
      return;
    }
    _update(
      current.copyWith(style: current.style.copyWith(textRotation: angle)),
    );
  }

  Widget _textRotationControls(MakerComponent component) {
    final id = component.id, revision = _spacingRevision;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('文字旋转（顺时针）'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final angle in const [0, 90, 180, 270])
              ChoiceChip(
                key: ValueKey('maker-text-rotation-$angle'),
                label: Text('$angle°'),
                selected: component.style.textRotation == angle,
                onSelected: _busy
                    ? null
                    : (_) => _rotateText(id, revision, angle),
              ),
          ],
        ),
        const Text('组件框保持不变；90°/270° 交换文字排版宽高，对齐方向随文字旋转。'),
      ],
    );
  }

  MakerComponent? _spacingTarget(String id, int revision) =>
      _sliderTarget(id, revision, _MakerSlider.spacing);

  void _startSlider(String id, int revision, _MakerSlider kind) {
    if (_sliderTarget(id, revision, kind) == null || _spacingDragId != null) {
      return;
    }
    if (_dragDocument != null) _endDrag();
    setState(() {
      _dragRevision++;
      _spacingDragId = id;
      _sliderKind = kind;
    });
    _saveDebounce?.cancel();
  }

  void _changeSlider(String id, int revision, _MakerSlider kind, double value) {
    final c = _sliderTarget(id, revision, kind);
    if (_spacingDragId != id ||
        _sliderKind != kind ||
        c == null ||
        !value.isFinite) {
      return;
    }
    final maximum = switch (kind) {
      _MakerSlider.spacing => 64.0,
      _MakerSlider.opacity => 1.0,
      _MakerSlider.fontSize => 120.0,
      _MakerSlider.width => _project.profile.width.toDouble(),
      _MakerSlider.height => _project.profile.height.toDouble(),
    };
    final minimum = switch (kind) {
      _MakerSlider.fontSize => 8.0,
      _MakerSlider.width || _MakerSlider.height => math.min(24.0, maximum),
      _ => 0.0,
    };
    if (value < minimum ||
        value > maximum ||
        (kind == _MakerSlider.spacing &&
            c.type.isNumeric &&
            value != value.roundToDouble())) {
      return;
    }
    final next = switch (kind) {
      _MakerSlider.spacing => c.copyWith(
        style: c.type.isNumeric
            ? c.style.copyWith(digitSpacing: value.toInt())
            : c.style.copyWith(letterSpacing: value),
      ),
      _MakerSlider.opacity => c.copyWith(
        style: c.style.copyWith(opacity: value),
      ),
      _MakerSlider.fontSize => c.copyWith(
        style: c.style.copyWith(fontSize: value),
      ),
      _MakerSlider.width => c.copyWith(
        rect: c.rect.copyWith(
          width: value,
          x: math.min(c.rect.x, _project.profile.width - value),
        ),
      ),
      _MakerSlider.height => c.copyWith(
        rect: c.rect.copyWith(
          height: value,
          y: math.min(c.rect.y, _project.profile.height - value),
        ),
      ),
    };
    if (jsonEncode(next.toJson()) == jsonEncode(c.toJson())) return;
    setState(() => _dragDocument = _project.updateComponent(next));
  }

  void _finishSlider(String id, int revision, _MakerSlider kind) {
    if (_spacingDragId != id ||
        _sliderKind != kind ||
        _sliderTarget(id, revision, kind) == null) {
      return;
    }
    _commitActiveSlider();
    _scheduleSave();
  }

  void _startSpacing(String id, int revision) =>
      _startSlider(id, revision, _MakerSlider.spacing);
  void _changeSpacing(String id, int revision, double value) =>
      _changeSlider(id, revision, _MakerSlider.spacing, value);
  void _finishSpacing(String id, int revision) =>
      _finishSlider(id, revision, _MakerSlider.spacing);

  Widget _spacingControls(MakerComponent component) {
    final id = component.id, revision = _spacingRevision;
    final numeric = component.type.isNumeric;
    final value = numeric
        ? component.style.digitSpacing.toDouble()
        : component.style.letterSpacing;
    final caption = numeric ? '数字间距' : '字距';
    final label = numeric ? value.toInt().toString() : value.toStringAsFixed(1);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$caption $label 像素'),
        if (numeric) const Text('分别调整时、分等每组数字内的间距；分隔符和单位保持紧邻。'),
        Slider(
          key: ValueKey(
            numeric ? 'maker-digit-spacing' : 'maker-letter-spacing',
          ),
          value: value.clamp(0, 64).toDouble(),
          min: 0,
          max: 64,
          divisions: numeric ? 64 : 128,
          label: label,
          onChangeStart: (_) => _startSpacing(id, revision),
          onChanged: (v) => _changeSpacing(id, revision, v),
          onChangeEnd: (_) => _finishSpacing(id, revision),
        ),
        TextButton(
          key: ValueKey(
            numeric
                ? 'maker-digit-spacing-reset'
                : 'maker-letter-spacing-reset',
          ),
          onPressed: value == 0 || _busy
              ? null
              : () {
                  final current = _spacingTarget(id, revision);
                  if (current == null) return;
                  _update(
                    current.copyWith(
                      style: numeric
                          ? current.style.copyWith(digitSpacing: 0)
                          : current.style.copyWith(letterSpacing: 0),
                    ),
                  );
                },
          child: Text(numeric ? '重置数字间距' : '重置字距'),
        ),
      ],
    );
  }

  Widget _opacityControls(MakerComponent c) {
    final id = c.id, revision = _spacingRevision;
    final label = '${(c.style.opacity * 100).round()}%';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${c.type == MakerComponentType.image ? '图片不透明度' : '不透明度'} $label',
        ),
        Slider(
          key: ValueKey(
            c.type == MakerComponentType.image
                ? 'maker-image-opacity'
                : 'maker-component-opacity',
          ),
          value: c.style.opacity.clamp(0, 1).toDouble(),
          min: 0,
          max: 1,
          divisions: 100,
          label: label,
          onChangeStart: (_) =>
              _startSlider(id, revision, _MakerSlider.opacity),
          onChanged: (v) =>
              _changeSlider(id, revision, _MakerSlider.opacity, v),
          onChangeEnd: (_) => _finishSlider(id, revision, _MakerSlider.opacity),
        ),
      ],
    );
  }

  MakerComponent? _numberTarget(String id, int revision) {
    final c = _sliderTarget(id, revision, _MakerSlider.opacity);
    return c != null && c.hasNumberOptions ? c : null;
  }

  Widget _numberControls(MakerComponent c) {
    final id = c.id, revision = _spacingRevision;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          key: const ValueKey('maker-leading-zero'),
          title: const Text('补前导零'),
          contentPadding: EdgeInsets.zero,
          value: c.leadingZero,
          subtitle: Text(
            '固定 ${c.type == MakerComponentType.battery ? 3 : 6} 位；关闭后，零值仍显示 0。',
          ),
          onChanged: _busy
              ? null
              : (v) {
                  final current = _numberTarget(id, revision);
                  if (current != null && current.leadingZero != v) {
                    _update(current.copyWith(leadingZero: v));
                  }
                },
        ),
        OutlinedButton(
          key: const ValueKey('maker-number-unit'),
          onPressed: _busy ? null : () => _editUnit(id, revision),
          child: Text(
            '单位：${c.unitImage != null
                ? '图片'
                : c.effectiveUnitText.isEmpty
                ? '不显示'
                : c.effectiveUnitText}',
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('maker-edit-unit-image'),
              onPressed: _busy ? null : () => _editUnitImage(id, revision),
              icon: const Icon(Icons.photo_library_outlined),
              label: Text(c.unitImage == null ? '选择图片单位' : '替换图片单位'),
            ),
            if (c.unitImage != null)
              TextButton(
                key: const ValueKey('maker-clear-unit-image'),
                onPressed: _busy
                    ? null
                    : () {
                        final current = _numberTarget(id, revision);
                        if (current == null || current.unitImage == null) {
                          return;
                        }
                        _update(
                          current.copyWith(
                            clearUnitImage: true,
                            clearUnitText: true,
                          ),
                        );
                      },
                child: const Text('删除图片单位'),
              ),
          ],
        ),
        const Text('单位紧跟数字；文字留空可隐藏，最多 12 个字符。'),
        if (c.unitImage != null)
          const Text('图片单位保留原色和透明度，随数字高度等比缩放，不受颜色和粗体影响。'),
      ],
    );
  }

  MakerComponent? _digitImagesTarget(String id, int revision) {
    final c = _sliderTarget(id, revision, _MakerSlider.opacity);
    return c != null && c.type.isNumeric ? c : null;
  }

  Widget _digitImagesControls(MakerComponent c) {
    final id = c.id, revision = _spacingRevision;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('数字图片：${c.digitImages == null ? '内置' : '自定义 0–9'}'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('maker-digit-images-edit'),
              onPressed: _busy ? null : () => _editDigitImages(id, revision),
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('编辑 0–9 图片'),
            ),
            TextButton(
              key: const ValueKey('maker-digit-images-reset'),
              onPressed: _busy || c.digitImages == null
                  ? null
                  : () {
                      final current = _digitImagesTarget(id, revision);
                      if (current == null || current.digitImages == null) {
                        return;
                      }
                      _update(current.copyWith(clearDigitImages: true));
                    },
              child: const Text('恢复内置数字'),
            ),
          ],
        ),
        if (c.digitImages != null)
          const Text('数字图片保留原色，字号控制图片高度；颜色和粗体用于分隔符或单位。'),
      ],
    );
  }

  Future<void> _editDigitImages(String id, int revision) async {
    if (_digitImagesTarget(id, revision) == null || !_beginBusy()) return;
    final dialogRevision = _spacingRevision;
    final snapshot = _project;
    bool isCurrent() {
      if (!mounted ||
          _disposing ||
          !_busy ||
          dialogRevision != _spacingRevision ||
          _selectedId != id) {
        return false;
      }
      final current = _selected;
      return current != null &&
          !current.locked &&
          current.type.isNumeric &&
          _content(_project) == _content(snapshot);
    }

    try {
      final table = _selected!.digitImages;
      List<Uint8List>? initial;
      if (table != null) {
        initial = <Uint8List>[];
        for (var digit = 0; digit < table.assetIds.length; digit++) {
          final bytes = await widget.repository.readAsset(
            snapshot,
            table.assetIds[digit],
          );
          if (!isCurrent()) return;
          if (bytes == null) {
            throw FormatException('找不到数字 $digit 的图片，请恢复内置后重新选择。');
          }
          initial.add(bytes);
        }
      }
      if (!mounted || !isCurrent()) return;
      final result = await MakerDigitImagesDialog.show(
        context,
        initial: initial,
      );
      if (result == null || !isCurrent()) return;
      await widget.repository.setDigitImages(
        snapshot,
        id,
        result,
        isCurrent: isCurrent,
        accept: (next) {
          if (!isCurrent()) return false;
          if (_content(next) != _content(snapshot)) _apply(next);
          return true;
        },
      );
    } catch (error) {
      if (isCurrent()) _message('数字图片设置失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editUnitImage(String id, int revision) async {
    if (_numberTarget(id, revision) == null || !_beginBusy()) return;
    final dialogRevision = _spacingRevision;
    final snapshot = _project;
    bool isCurrent() {
      if (!mounted ||
          _disposing ||
          !_busy ||
          dialogRevision != _spacingRevision ||
          _selectedId != id) {
        return false;
      }
      final current = _selected;
      return current != null &&
          !current.locked &&
          current.hasNumberOptions &&
          _content(_project) == _content(snapshot);
    }

    try {
      final unitImage = _selected!.unitImage;
      Uint8List? initial;
      if (unitImage != null) {
        initial = await widget.repository.readAsset(
          snapshot,
          unitImage.assetId,
        );
        if (!isCurrent()) return;
        if (initial == null) {
          throw const FormatException('找不到单位图片，请删除图片单位后重新选择。');
        }
      }
      if (!mounted || !isCurrent()) return;
      final result = await MakerUnitImageDialog.show(context, initial: initial);
      if (result == null || !isCurrent()) return;
      await widget.repository.setUnitImage(
        snapshot,
        id,
        result,
        isCurrent: isCurrent,
        accept: (next) {
          if (!isCurrent()) return false;
          if (_content(next) != _content(snapshot)) _apply(next);
          return true;
        },
      );
      // Acceptance runs synchronously under the repository lock. An accepted
      // result is already in history, even if the editor closes before return.
    } catch (error) {
      if (isCurrent()) _message('图片单位设置失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editUnit(String id, int revision) async {
    final c = _numberTarget(id, revision);
    if (c == null || !_beginBusy()) return;
    final dialogRevision = _spacingRevision;
    final controller = TextEditingController(text: c.effectiveUnitText);
    String? error;
    try {
      final result = await showDialog<({String? text})>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('编辑单位'),
            content: TextField(
              key: const ValueKey('maker-number-unit-input'),
              controller: controller,
              autofocus: true,
              maxLines: 1,
              decoration: InputDecoration(
                hintText: '留空不显示单位',
                helperText: '最多 12 个字符',
                errorText: error,
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, (text: null)),
                child: const Text('恢复默认'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () {
                  try {
                    MakerComponent.validateUnitText(controller.text);
                    Navigator.pop(context, (text: controller.text));
                  } on FormatException catch (e) {
                    setDialogState(() => error = e.message);
                  }
                },
                child: const Text('确定'),
              ),
            ],
          ),
        ),
      );
      if (!mounted ||
          result == null ||
          dialogRevision != _spacingRevision ||
          _selectedId != id) {
        return;
      }
      final current = _selected;
      if (current == null ||
          current.locked ||
          !current.hasNumberOptions ||
          (current.unitText == result.text && current.unitImage == null)) {
        return;
      }
      _update(
        current.copyWith(
          unitText: result.text,
          clearUnitText: result.text == null,
          clearUnitImage: true,
        ),
      );
    } finally {
      // Route animations can still retain the text field for this frame.
      Future<void>.delayed(
        const Duration(milliseconds: 400),
        controller.dispose,
      );
      if (mounted) setState(() => _busy = false);
    }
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
    if (!_beginBusy()) return;
    final snapshot = _project;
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
        bytes = await widget.repository.exportProjectJson(snapshot);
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
    if (!_beginBusy()) return;
    final snapshot = _project;
    final owned = <String, ui.Image>{};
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

  Future<void> _exportBin() async {
    if (!_beginBusy()) return;
    final snapshot = _project;
    final owned = <String, ui.Image>{};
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
      for (final entry in _images.entries) {
        owned[entry.key] = entry.value.clone();
      }
      final result = await MakerBinExportService.build(
        snapshot,
        targetId: snapshot.profile.id,
        images: owned,
      );
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) =>
              MakerBinExportPage(result: result, projectName: snapshot.name),
        ),
      );
    } catch (error) {
      _message(
        error is FormatException
            ? 'BIN 候选生成被阻止：${error.message}'
            : 'BIN 候选生成失败：$error',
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
              const Text(
                '工程 ZIP 和含图 JSON 都包含照片，之后可完整恢复继续编辑。ZIP 更小；大照片建议优先用 ZIP。',
              ),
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
                subtitle: const Text('包含照片字节的可恢复工程；大文件请选 ZIP'),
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
              ListTile(
                enabled:
                    _project.profile.binExportCapability ==
                        MakerExportCapability.candidate &&
                    capability.ready &&
                    !_busy,
                leading: Icon(
                  _project.profile.binExportCapability ==
                          MakerExportCapability.candidate
                      ? Icons.developer_board
                      : Icons.block,
                ),
                title: Text(
                  _project.profile.binExportCapability ==
                          MakerExportCapability.candidate
                      ? '候选 BIN · 生成并预览'
                      : '设备 BIN · 尚未验证',
                ),
                subtitle: Text(
                  _project.profile.binExportCapability ==
                              MakerExportCapability.candidate &&
                          !capability.ready
                      ? capability.reasons.join('；')
                      : _project.profile.binExportReason,
                ),
                onTap:
                    _project.profile.binExportCapability ==
                            MakerExportCapability.candidate &&
                        capability.ready &&
                        !_busy
                    ? () => Navigator.pop(context, 'candidate')
                    : null,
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
      } else if (result == 'candidate') {
        await _exportBin();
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
    if (!_beginBusy()) return;
    final snapshot = _project;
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
    final canvasRevision = _dragRevision;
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
                      onPressed:
                          !_busy && (_history.canUndo || _dragDocument != null)
                          ? () => _changeHistory(redo: false)
                          : null,
                      icon: const Icon(Icons.undo),
                    ),
                    IconButton(
                      tooltip: '重做',
                      onPressed: !_busy && _history.canRedo
                          ? () => _changeHistory(redo: true)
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
                      onSelect: (id) => _select(id, fromCanvas: true),
                      dragRevision: _dragRevision,
                      onDragStart: () {
                        if (!mounted ||
                            _busy ||
                            canvasRevision != _dragRevision) {
                          return;
                        }
                        if (_spacingDragId != null) {
                          setState(() {
                            _commitDrag();
                            _spacingDragId = null;
                            _sliderKind = null;
                            _spacingRevision++;
                          });
                        }
                        _saveDebounce?.cancel();
                      },
                      onMove: (id, delta) {
                        if (canvasRevision == _dragRevision) _move(id, delta);
                      },
                      onDragEnd: () {
                        if (!mounted ||
                            _busy ||
                            _spacingDragId != null ||
                            canvasRevision != _dragRevision) {
                          return;
                        }
                        _endDrag();
                      },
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
            if (_busy) return;
            if (_spacingDragId != null) {
              final id = _spacingDragId!;
              _finishSlider(id, _spacingRevision, _sliderKind!);
            } else if (_dragDocument != null) {
              _endDrag();
            }
            setState(() {
              if (value != _tab) _spacingRevision++;
              _tab = value;
            });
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
    0 =>
      _background?.locked == true
          ? const Text('背景已锁定，请先在「图层」解锁。')
          : Column(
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
                    MakerComponentType.seconds,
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
    final sliderRevision = _spacingRevision;
    if (selected == null) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Text('先在画布或「图层」中选择一个组件。'),
      );
    }
    if (selected.locked) return const Text('组件已锁定，请先在「图层」解锁。');
    if (selected.type == MakerComponentType.background) {
      return const Text('背景请在「背景」中调整照片或底色。');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('maker-layout'),
              onPressed: _busy ? null : () => _editLayout(selected),
              icon: const Icon(Icons.straighten),
              label: const Text('精确位置与尺寸'),
            ),
            OutlinedButton.icon(
              key: const ValueKey('maker-duplicate'),
              onPressed: _busy || _project.components.length >= 128
                  ? null
                  : () => _duplicate(selected),
              icon: const Icon(Icons.copy_outlined),
              label: const Text('复制组件'),
            ),
          ],
        ),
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
        _opacityControls(selected),
        if (selected.type.isNumeric) _digitImagesControls(selected),
        if (selected.hasNumberOptions) _numberControls(selected),
        if (selected.type == MakerComponentType.time ||
            selected.type == MakerComponentType.date) ...[
          const Text('显示格式'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final format
                  in selected.type == MakerComponentType.time
                      ? const ['HH:mm', 'HH:mm:ss', 'hh:mm']
                      : const ['MM/dd', 'dd/MM', 'yyyy-MM-dd'])
                ChoiceChip(
                  key: ValueKey('maker-format-$format'),
                  label: Text(switch (format) {
                    'HH:mm' => '24小时',
                    'HH:mm:ss' => '24小时含秒',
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
          if (selected.type == MakerComponentType.time)
            const Text('12 小时格式可编辑和预览；候选 BIN 目前仅支持 24 小时。'),
          const SizedBox(height: 8),
        ],
        if (selected.type == MakerComponentType.text) ...[
          OutlinedButton.icon(
            onPressed: _editText,
            icon: const Icon(Icons.edit_outlined),
            label: const Text('编辑文字'),
          ),
          _textRotationControls(selected),
        ],
        if (selected.type == MakerComponentType.text || selected.type.isNumeric)
          _spacingControls(selected),
        if (selected.type != MakerComponentType.image) ...[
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
            key: const ValueKey('maker-font-size'),
            value: selected.style.fontSize.clamp(8, 120).toDouble(),
            min: 8,
            max: 120,
            divisions: 112,
            label: '${selected.style.fontSize.round()}',
            onChangeStart: (_) => _startSlider(
              selected.id,
              sliderRevision,
              _MakerSlider.fontSize,
            ),
            onChanged: (value) => _changeSlider(
              selected.id,
              sliderRevision,
              _MakerSlider.fontSize,
              value,
            ),
            onChangeEnd: (_) => _finishSlider(
              selected.id,
              sliderRevision,
              _MakerSlider.fontSize,
            ),
          ),
          _palette(
            (color) => _update(
              _selected!.copyWith(
                style: _selected!.style.copyWith(color: color),
              ),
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
        ],
        const SizedBox(height: 8),
        Text('位置 X ${selected.rect.x.round()} · Y ${selected.rect.y.round()}'),
        const Text('对齐到画布（组件框）'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final alignment in MakerCanvasAlignment.values)
              OutlinedButton.icon(
                key: ValueKey('maker-align-${alignment.name}'),
                onPressed: _busy ? null : () => _align(selected, alignment),
                icon: Icon(switch (alignment) {
                  MakerCanvasAlignment.left => Icons.align_horizontal_left,
                  MakerCanvasAlignment.horizontalCenter =>
                    Icons.align_horizontal_center,
                  MakerCanvasAlignment.right => Icons.align_horizontal_right,
                  MakerCanvasAlignment.top => Icons.align_vertical_top,
                  MakerCanvasAlignment.verticalCenter =>
                    Icons.align_vertical_center,
                  MakerCanvasAlignment.bottom => Icons.align_vertical_bottom,
                }),
                label: Text(switch (alignment) {
                  MakerCanvasAlignment.left => '贴左边',
                  MakerCanvasAlignment.horizontalCenter => '水平居中',
                  MakerCanvasAlignment.right => '贴右边',
                  MakerCanvasAlignment.top => '贴上边',
                  MakerCanvasAlignment.verticalCenter => '垂直居中',
                  MakerCanvasAlignment.bottom => '贴下边',
                }),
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
          selected.type == MakerComponentType.image
              ? '图片框 ${selected.rect.width.round()} × ${selected.rect.height.round()}，可用「调整取景」重新构图。'
              : '组件框 ${selected.rect.width.round()} × ${selected.rect.height.round()}，过大文字会裁切。',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        for (final kind in [_MakerSlider.width, _MakerSlider.height])
          Slider(
            key: ValueKey(
              kind == _MakerSlider.width ? 'maker-width' : 'maker-height',
            ),
            value:
                (kind == _MakerSlider.width
                        ? selected.rect.width
                        : selected.rect.height)
                    .clamp(
                      math.min(
                        24,
                        kind == _MakerSlider.width
                            ? _project.profile.width
                            : _project.profile.height,
                      ),
                      kind == _MakerSlider.width
                          ? _project.profile.width
                          : _project.profile.height,
                    )
                    .toDouble(),
            min: math
                .min(
                  24,
                  kind == _MakerSlider.width
                      ? _project.profile.width
                      : _project.profile.height,
                )
                .toDouble(),
            max:
                (kind == _MakerSlider.width
                        ? _project.profile.width
                        : _project.profile.height)
                    .toDouble(),
            label: kind == _MakerSlider.width ? '宽度' : '高度',
            onChangeStart: (_) =>
                _startSlider(selected.id, sliderRevision, kind),
            onChanged: (value) =>
                _changeSlider(selected.id, sliderRevision, kind, value),
            onChangeEnd: (_) =>
                _finishSlider(selected.id, sliderRevision, kind),
          ),
      ],
    );
  }

  void _nudge(Offset delta) {
    if (_busy || _spacingDragId != null || _selectedId == null) return;
    _move(_selectedId!, delta);
    _endDrag();
  }

  Widget _layerActions(MakerComponent component) {
    final foreground = _project.sortedComponents
        .where((e) => e.type != MakerComponentType.background)
        .toList();
    final index = foreground.indexWhere((e) => e.id == component.id);
    final editable = !_busy && !component.locked && index >= 0;
    final canRaise = editable && index < foreground.length - 1;
    final canLower = editable && index > 0;
    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        TextButton.icon(
          key: const ValueKey('maker-duplicate'),
          onPressed: editable && _project.components.length < 128
              ? () => _duplicate(component)
              : null,
          icon: const Icon(Icons.copy_outlined, size: 18),
          label: const Text('复制组件'),
        ),
        TextButton.icon(
          key: const ValueKey('maker-raise'),
          onPressed: canRaise ? () => _reorder(component, true) : null,
          icon: const Icon(Icons.arrow_upward, size: 18),
          label: const Text('上移一层'),
        ),
        TextButton.icon(
          key: const ValueKey('maker-lower'),
          onPressed: canLower ? () => _reorder(component, false) : null,
          icon: const Icon(Icons.arrow_downward, size: 18),
          label: const Text('下移一层'),
        ),
        TextButton.icon(
          key: const ValueKey('maker-top'),
          onPressed: canRaise
              ? () => _reorderToEdge(component, top: true)
              : null,
          icon: const Icon(Icons.vertical_align_top, size: 18),
          label: const Text('置顶'),
        ),
        TextButton.icon(
          key: const ValueKey('maker-bottom'),
          onPressed: canLower
              ? () => _reorderToEdge(component, top: false)
              : null,
          icon: const Icon(Icons.vertical_align_bottom, size: 18),
          label: const Text('置底'),
        ),
        TextButton.icon(
          onPressed: editable
              ? () {
                  if (_busy) return;
                  _apply(_project.removeComponent(component.id));
                  setState(() => _selectedId = null);
                }
              : null,
          icon: const Icon(Icons.delete_outline, size: 18),
          label: const Text('删除'),
        ),
      ],
    );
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
                    key: ValueKey('maker-layer-${component.id}'),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(_icon(component.type)),
                    title: Text(_label(component.type)),
                    subtitle: Text(component.locked ? '已锁定' : '点击选择并编辑'),
                    onTap: () => _select(component.id),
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
                    _layerActions(component),
                ],
              ),
            ),
          ),
        )
        .toList(),
  );
  void _reorder(MakerComponent component, bool up) {
    final foreground = _project.sortedComponents
        .where((e) => e.type != MakerComponentType.background)
        .toList();
    final index = foreground.indexWhere((e) => e.id == component.id);
    final target = index + (up ? 1 : -1);
    if (_busy ||
        component.locked ||
        index < 0 ||
        target < 0 ||
        target >= foreground.length) {
      return;
    }
    _apply(_project.reorderComponent(component.id, index: target));
  }

  void _reorderToEdge(MakerComponent component, {required bool top}) {
    final foreground = _project.sortedComponents
        .where((e) => e.type != MakerComponentType.background)
        .toList();
    final index = foreground.indexWhere((e) => e.id == component.id);
    final target = top ? foreground.length - 1 : 0;
    if (_busy || component.locked || index < 0 || index == target) return;
    _apply(_project.reorderComponent(component.id, index: target));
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
  MakerComponentType.seconds => '秒数',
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
  MakerComponentType.seconds => Icons.timer_outlined,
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
  MakerPreviewData _data = const MakerPreviewData();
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
                data: _data,
              ),
            ),
          ),
          SizedBox(
            height: 216,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: MakerPreviewControls(
                data: _data,
                onChanged: (value) => setState(() => _data = value),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
