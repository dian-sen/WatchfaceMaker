import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../domain/maker_domain.dart';
import 'maker_fonts.dart';

class MakerPreviewData {
  const MakerPreviewData({
    this.hour = 10,
    this.minute = 8,
    this.battery = 86,
    this.steps = 6280,
    this.month = 6,
    this.day = 18,
  });
  final int hour, minute, battery, steps, month, day;
  String text(MakerComponentType type) => switch (type) {
    MakerComponentType.time =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}',
    MakerComponentType.date => '$month月$day日',
    MakerComponentType.battery => '$battery%',
    MakerComponentType.steps => '$steps 步',
    _ => '',
  };
}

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
  });
  final WatchfaceProject document;
  final MakerPreviewData data;
  final String? selectedId;
  final Map<String, ui.Image> images;
  final ValueChanged<String?>? onSelect;
  final VoidCallback? onDragStart, onDragEnd;
  final void Function(String id, Offset delta)? onMove;
  @override
  State<MakerCanvas> createState() => _MakerCanvasState();
}

class _MakerCanvasState extends State<MakerCanvas> {
  String? _dragId;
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
          image: true,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(width * .15),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: widget.onSelect == null
                  ? null
                  : (details) =>
                        widget.onSelect!(_hit(details.localPosition, scale)),
              onPanStart: widget.onMove == null
                  ? null
                  : (details) {
                      _dragId = _hit(details.localPosition, scale);
                      widget.onSelect?.call(_dragId);
                      if (_dragId != null) widget.onDragStart?.call();
                    },
              onPanUpdate: widget.onMove == null
                  ? null
                  : (details) {
                      if (_dragId != null) {
                        widget.onMove!(_dragId!, details.delta / scale);
                      }
                    },
              onPanEnd: (_) {
                _dragId = null;
                widget.onDragEnd?.call();
              },
              onPanCancel: () {
                _dragId = null;
                widget.onDragEnd?.call();
              },
              child: CustomPaint(
                size: Size(width, height),
                painter: MakerCanvasPainter(
                  document: widget.document,
                  images: widget.images,
                  data: widget.data,
                  selectedId: widget.selectedId,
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
  });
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
            ..color = Color(
              layer.type == MakerComponentType.background
                  ? layer.style.color
                  : layer.style.backgroundColor,
            ).withValues(alpha: layer.style.opacity),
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
      final text = TextPainter(
        text: TextSpan(
          text: layer.displayText(
            now: DateTime(2026, data.month, data.day, data.hour, data.minute),
            battery: data.battery,
            steps: data.steps,
          ),
          style: TextStyle(
            color: Color(layer.style.color)
                .withValues(alpha: layer.style.opacity),
            fontSize: layer.style.fontSize,
            height: 1,
            fontWeight: layer.style.bold ? FontWeight.w700 : FontWeight.w400,
            fontFamily: MakerFonts.resolve(layer.style.fontFamily),
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: layer.style.alignment == 'left'
            ? TextAlign.left
            : layer.style.alignment == 'right'
            ? TextAlign.right
            : TextAlign.center,
        maxLines: 1,
      )..layout(maxWidth: layer.rect.width);
      final textX = switch (layer.style.alignment) {
        'left' => layer.rect.x,
        'right' => layer.rect.x + layer.rect.width - text.width,
        _ => layer.rect.x + (layer.rect.width - text.width) / 2,
      };
      text.paint(
        canvas,
        Offset(textX, layer.rect.y + (layer.rect.height - text.height) / 2),
      );
      text.dispose();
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

void paintMakerImage({
  required Canvas canvas,
  required Rect rect,
  required ui.Image image,
  MakerImageCrop crop = const MakerImageCrop(),
  double opacity = 1,
}) {
  final source = crop.sourceRect(
    sourceWidth: image.width.toDouble(),
    sourceHeight: image.height.toDouble(),
    targetWidth: rect.width,
    targetHeight: rect.height,
  );
  canvas.drawImageRect(
    image,
    Rect.fromLTWH(source.x, source.y, source.width, source.height),
    rect,
    Paint()
      ..filterQuality = FilterQuality.high
      ..color = Color.fromRGBO(255, 255, 255, opacity),
  );
}

Future<Uint8List> renderMakerPng(
  WatchfaceProject document, {
  MakerPreviewData data = const MakerPreviewData(),
  Map<String, ui.Image> images = const {},
}) async {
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
