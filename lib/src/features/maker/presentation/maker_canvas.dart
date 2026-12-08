import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../domain/maker_domain.dart';
import '../compiler/maker_scene_rasterizer.dart';
import '../compiler/native_scene_renderer.dart';
import 'maker_preview_data.dart';
import 'maker_image_painter.dart';
export 'maker_preview_data.dart';
export 'maker_image_painter.dart';
import 'maker_text_metrics.dart';

/// Shared renderer for the editor, thumbnails, preview and exported native PNG.
class MakerCanvas extends StatefulWidget {
  const MakerCanvas({
    super.key,
    required this.document,
    this.data = const MakerPreviewData(),
    this.selectedId,
    this.images = const {},
    this.onSelect,
    this.onDragStart,
    this.onMove,
    this.onDragEnd,
    this.dragRevision = 0,
  });
  final WatchfaceProject document;
  final MakerPreviewData data;
  final String? selectedId;
  final Map<String, ui.Image> images;
  final ValueChanged<String?>? onSelect;
  final VoidCallback? onDragStart, onDragEnd;
  final void Function(String id, Offset delta)? onMove;

  /// Changes when the editor completes a gesture through another control.
  final int dragRevision;
  @override
  State<MakerCanvas> createState() => _MakerCanvasState();
}

class _MakerCanvasState extends State<MakerCanvas> {
  // Keep the free position separately: repeated tiny moves must escape a snap.
  static const _centerSnapDistance = 5.0; // logical screen pixels
  String? _dragId;
  Offset? _dragRawPosition, _dragPosition;
  bool _snapX = false, _snapY = false;
  ui.Image? _nativePreview;
  bool _rendering = false;
  String? _renderIssue;
  int _revision = 0;
  Map<String, ui.Image> _observedImages = {};

  @override
  void initState() {
    super.initState();
    _observedImages = Map.of(widget.images);
    _queueRender();
  }

  @override
  void didUpdateWidget(covariant MakerCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_dragId != null) {
      final component = _dragComponent;
      if (oldWidget.dragRevision != widget.dragRevision ||
          widget.selectedId != _dragId ||
          oldWidget.document.id != widget.document.id ||
          oldWidget.document.profile.width != widget.document.profile.width ||
          oldWidget.document.profile.height != widget.document.profile.height ||
          widget.onMove == null ||
          component == null ||
          !_canDrag(component) ||
          oldWidget.document.components.any(
            (c) =>
                c.id == component.id &&
                (c.rect.width != component.rect.width ||
                    c.rect.height != component.rect.height),
          ) ||
          (Offset(component.rect.x, component.rect.y) - _dragPosition!)
                  .distance >
              1e-8) {
        _clearDrag();
      }
    }
    final imagesChanged =
        _observedImages.length != widget.images.length ||
        widget.images.entries.any(
          (e) => !identical(_observedImages[e.key], e.value),
        );
    _observedImages = Map.of(widget.images);
    if (!identical(oldWidget.document, widget.document) ||
        !_sameData(oldWidget.data, widget.data) ||
        imagesChanged) {
      _queueRender();
    }
  }

  static bool _sameData(MakerPreviewData a, MakerPreviewData b) =>
      a.hour == b.hour &&
      a.minute == b.minute &&
      a.second == b.second &&
      a.year == b.year &&
      a.month == b.month &&
      a.day == b.day &&
      a.battery == b.battery &&
      a.steps == b.steps;

  void _queueRender() {
    _revision++;
    _nativePreview?.dispose();
    _nativePreview = null;
    _renderIssue = null;
    if (!_rendering) unawaited(_renderLatest());
  }

  Future<void> _renderLatest() async {
    _rendering = true;
    try {
      while (mounted) {
        final revision = _revision;
        final document = widget.document;
        final data = widget.data;
        final owned = <String, ui.Image>{};
        ui.Image? rendered;
        String? issue;
        try {
          for (final entry in widget.images.entries) {
            owned[entry.key] = entry.value.clone();
          }
          final scene = await MakerSceneRasterizer.rasterize(
            document,
            nativeId: '123456789',
            images: owned,
            previewData: data,
          );
          rendered = await NativeSceneRenderer.toImage(scene.preview);
        } catch (error) {
          issue = error is FormatException ? error.message : '预览生成失败';
        } finally {
          for (final image in owned.values) {
            image.dispose();
          }
        }
        if (!mounted) {
          rendered?.dispose();
          break;
        }
        if (revision != _revision) {
          rendered?.dispose();
          continue;
        }
        setState(() {
          _nativePreview = rendered;
          _renderIssue = issue;
        });
        break;
      }
    } finally {
      _rendering = false;
    }
  }

  @override
  void dispose() {
    _revision++;
    _nativePreview?.dispose();
    super.dispose();
  }

  String? _hit(Offset position, double scale) {
    final point = position / scale;
    for (final layer in widget.document.sortedComponents.reversed) {
      if (layer.visible &&
          Rect.fromLTWH(
            layer.rect.x,
            layer.rect.y,
            layer.rect.width,
            layer.rect.height,
          ).contains(point)) {
        return layer.id;
      }
    }
    return null;
  }

  MakerComponent? get _dragComponent {
    for (final component in widget.document.components) {
      if (component.id == _dragId) return component;
    }
    return null;
  }

  static bool _canDrag(MakerComponent component) =>
      component.visible &&
      !component.locked &&
      component.type != MakerComponentType.background &&
      component.rect.x.isFinite &&
      component.rect.y.isFinite &&
      component.rect.width.isFinite &&
      component.rect.height.isFinite &&
      component.rect.width > 0 &&
      component.rect.height > 0;

  void _clearDrag() {
    _dragId = null;
    _dragRawPosition = _dragPosition = null;
    _snapX = _snapY = false;
  }

  void _startDrag(Offset position, double scale) {
    if (!mounted || widget.onMove == null || !scale.isFinite || scale <= 0) {
      return;
    }
    final id = _hit(position, scale);
    _clearDrag();
    widget.onSelect?.call(id);
    _dragId = id;
    final component = _dragComponent;
    if (component == null || !_canDrag(component)) {
      _clearDrag();
      return;
    }
    _dragRawPosition = _dragPosition = Offset(
      component.rect.x,
      component.rect.y,
    );
    widget.onDragStart?.call();
  }

  void _moveDrag(Offset delta, double scale) {
    if (!mounted ||
        widget.onMove == null ||
        !scale.isFinite ||
        scale <= 0 ||
        !delta.dx.isFinite ||
        !delta.dy.isFinite) {
      return;
    }
    final component = _dragComponent;
    if (component == null || !_canDrag(component) || _dragRawPosition == null) {
      return;
    }
    final width = widget.document.profile.width.toDouble();
    final height = widget.document.profile.height.toDouble();
    final rect = component.rect;
    // Clamp the free position, rather than the snapped one or total pointer
    // travel. Reversing at an edge therefore responds immediately too.
    final free = _dragRawPosition! + delta / scale;
    final raw = Offset(
      free.dx.clamp(0, math.max(0, width - rect.width)).toDouble(),
      free.dy.clamp(0, math.max(0, height - rect.height)).toDouble(),
    );
    final centerX = (width - rect.width) / 2;
    final centerY = (height - rect.height) / 2;
    final snapX =
        rect.width <= width &&
        (raw.dx - centerX).abs() * scale <= _centerSnapDistance;
    final snapY =
        rect.height <= height &&
        (raw.dy - centerY).abs() * scale <= _centerSnapDistance;
    final position = Offset(snapX ? centerX : raw.dx, snapY ? centerY : raw.dy);
    final move = position - _dragPosition!;
    setState(() {
      _dragRawPosition = raw;
      _dragPosition = position;
      _snapX = snapX;
      _snapY = snapY;
    });
    if (move != Offset.zero) widget.onMove!(component.id, move);
  }

  void _endDrag() {
    if (!mounted || _dragId == null) return;
    setState(_clearDrag);
    widget.onDragEnd?.call();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = math.min(
        constraints.maxWidth / widget.document.profile.width,
        constraints.maxHeight / widget.document.profile.height,
      );
      final width = widget.document.profile.width * scale;
      final height = widget.document.profile.height * scale;
      return Center(
        child: Semantics(
          label: '表盘画布，${widget.document.profile.name}，点击组件选中，拖动调整位置',
          hint: widget.onMove == null ? null : '拖近画布中心时自动对齐，继续拖动可离开',
          image: true,
          value: _renderIssue == null
              ? (_nativePreview == null ? '正在更新资源预览' : '与导出共用资源的预览')
              : '仅编辑预览：$_renderIssue',
          child: ClipRRect(
            borderRadius: BorderRadius.circular(width * .15),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onTapUp: widget.onSelect == null
                  ? null
                  : (details) =>
                        widget.onSelect!(_hit(details.localPosition, scale)),
              onPanStart: widget.onMove == null
                  ? null
                  : (details) => _startDrag(details.localPosition, scale),
              onPanUpdate: widget.onMove == null
                  ? null
                  : (details) => _moveDrag(details.delta, scale),
              onPanEnd: widget.onMove == null ? null : (_) => _endDrag(),
              onPanCancel: widget.onMove == null ? null : _endDrag,
              child: SizedBox(
                width: width,
                height: height,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CustomPaint(
                      size: Size(width, height),
                      painter: MakerCanvasPainter(
                        document: widget.document,
                        images: widget.images,
                        data: widget.data,
                        selectedId: widget.selectedId,
                        previewImage: _nativePreview,
                      ),
                    ),
                    // Editor-only feedback: never part of the shared painter,
                    // project JSON, PNG renderer, or BIN compiler.
                    if (_snapX)
                      Positioned(
                        left: width / 2 - .5,
                        top: 0,
                        bottom: 0,
                        width: 1,
                        child: const IgnorePointer(
                          child: ColoredBox(
                            key: ValueKey('maker-center-guide-x'),
                            color: Color(0xFF8EB5FF),
                          ),
                        ),
                      ),
                    if (_snapY)
                      Positioned(
                        top: height / 2 - .5,
                        left: 0,
                        right: 0,
                        height: 1,
                        child: const IgnorePointer(
                          child: ColoredBox(
                            key: ValueKey('maker-center-guide-y'),
                            color: Color(0xFF8EB5FF),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class MakerCanvasPainter extends CustomPainter {
  MakerCanvasPainter({
    required this.document,
    required this.data,
    this.images = const {},
    this.selectedId,
    this.previewImage,
  });
  final ui.Image? previewImage;
  final WatchfaceProject document;
  final MakerPreviewData data;
  final Map<String, ui.Image> images;
  final String? selectedId;
  @override
  void paint(Canvas canvas, Size size) {
    final native = Size(
      document.profile.width.toDouble(),
      document.profile.height.toDouble(),
    );
    canvas.save();
    canvas.scale(size.width / native.width, size.height / native.height);
    canvas.clipRect(Offset.zero & native);
    if (previewImage != null) {
      canvas.drawImage(
        previewImage!,
        Offset.zero,
        Paint()..filterQuality = FilterQuality.none,
      );
      for (final layer in document.components) {
        if (layer.id == selectedId && layer.visible) {
          canvas.drawRect(
            Rect.fromLTWH(
              layer.rect.x,
              layer.rect.y,
              layer.rect.width,
              layer.rect.height,
            ).deflate(1),
            Paint()
              ..color = const Color(0xFF8EB5FF)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2,
          );
        }
      }
      canvas.restore();
      return;
    }
    canvas.drawRect(
      Offset.zero & native,
      Paint()..color = const Color(0xFF101827),
    );
    for (final layer in document.sortedComponents) {
      if (!layer.visible) continue;
      final bounds = Rect.fromLTWH(
        layer.rect.x,
        layer.rect.y,
        layer.rect.width,
        layer.rect.height,
      );
      canvas.save();
      canvas.clipRect(bounds);
      final image = images[layer.assetId];
      if (layer.type == MakerComponentType.background ||
          layer.type == MakerComponentType.image) {
        canvas.drawRect(
          bounds,
          Paint()
            ..color = makerColor(
              layer.type == MakerComponentType.background
                  ? layer.style.color
                  : layer.style.backgroundColor,
              layer.style.opacity,
            ),
        );
        if (image != null) {
          paintMakerImage(
            canvas: canvas,
            rect: bounds,
            image: image,
            crop: layer.crop,
            opacity: layer.style.opacity,
          );
        }
      }
      final number = MakerTextMetrics.numberLayout(
        layer,
        color: makerColor(layer.style.color, layer.style.opacity),
        editingOnly: true,
      );
      if (number != null) {
        try {
          number.paint(
            canvas,
            layer,
            canvasWidth: document.profile.width,
            valueFor: data.sourceValue,
            images: images,
          );
        } finally {
          number.dispose();
        }
      } else {
        final text = MakerTextMetrics.text(
          layer,
          layer.displayText(
            now: data.dateTime,
            battery: data.battery,
            steps: data.steps,
          ),
          color: makerColor(layer.style.color, layer.style.opacity),
          // Static text keeps its natural width even when it must be clipped,
          // so diagnostics and fallback alignment use the same text geometry.
          maxWidth: layer.type == MakerComponentType.text
              ? double.infinity
              : layer.rect.width,
          textAlign: layer.style.alignment == 'left'
              ? TextAlign.left
              : layer.style.alignment == 'right'
              ? TextAlign.right
              : TextAlign.center,
        );
        final textX = switch (layer.style.alignment) {
          'left' => layer.rect.x,
          'right' => layer.rect.x + layer.rect.width - text.width,
          _ => layer.rect.x + (layer.rect.width - text.width) / 2,
        };
        if (layer.type == MakerComponentType.text) {
          MakerTextMetrics.paintText(
            canvas,
            layer,
            text,
            origin: bounds.topLeft,
          );
        } else {
          text.paint(
            canvas,
            Offset(textX, layer.rect.y + (layer.rect.height - text.height) / 2),
          );
        }
        text.dispose();
      }
      canvas.restore();
      if (selectedId == layer.id) {
        canvas.drawRect(
          bounds.deflate(1),
          Paint()
            ..color = const Color(0xFF8EB5FF)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant MakerCanvasPainter oldDelegate) => true;
}

Future<Uint8List> renderMakerPng(
  WatchfaceProject document, {
  MakerPreviewData data = const MakerPreviewData(),
  Map<String, ui.Image> images = const {},
}) async {
  data.validate();
  try {
    final scene = await MakerSceneRasterizer.rasterize(
      document,
      nativeId: '123456789',
      images: images,
      previewData: data,
    );
    return await NativeSceneRenderer.png(scene.preview);
  } on FormatException {
    // Unsupported editing-only effects still have a PNG preview. BIN export
    // remains a separate strict path and cannot silently take this fallback.
  }
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  MakerCanvasPainter(document: document, data: data, images: images).paint(
    canvas,
    Size(document.profile.width.toDouble(), document.profile.height.toDouble()),
  );
  final picture = recorder.endRecording();
  ui.Image? rendered;
  try {
    rendered = await picture.toImage(
      document.profile.width,
      document.profile.height,
    );
    final result = await rendered.toByteData(format: ui.ImageByteFormat.png);
    if (result == null) throw StateError('无法生成预览图片');
    return result.buffer.asUint8List(
      result.offsetInBytes,
      result.lengthInBytes,
    );
  } finally {
    rendered?.dispose();
    picture.dispose();
  }
}
