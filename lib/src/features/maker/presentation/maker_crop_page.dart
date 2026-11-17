import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../domain/maker_domain.dart';
import 'maker_canvas.dart';

/// Modal draft: only Done changes the project. Caller owns the image lifetime.
class MakerCropPage extends StatefulWidget {
  const MakerCropPage({
    super.key,
    required this.image,
    required this.width,
    required this.height,
    this.initial = const MakerImageCrop(),
  });
  final ui.Image image;
  final double width, height;
  final MakerImageCrop initial;
  @override
  State<MakerCropPage> createState() => _MakerCropPageState();
}

class _MakerCropPageState extends State<MakerCropPage> {
  late MakerImageCrop _crop = widget.initial;
  Offset? _previous;
  double _startZoom = 1;
  void _move(Offset delta, Size preview) {
    final rect = _crop.sourceRect(
      sourceWidth: widget.image.width.toDouble(),
      sourceHeight: widget.image.height.toDouble(),
      targetWidth: preview.width,
      targetHeight: preview.height,
    );
    final extraX = widget.image.width - rect.width,
        extraY = widget.image.height - rect.height;
    setState(
      () => _crop = _crop.copyWith(
        x: extraX <= 0
            ? .5
            : (_crop.x - delta.dx * rect.width / preview.width / extraX)
                  .clamp(0, 1)
                  .toDouble(),
        y: extraY <= 0
            ? .5
            : (_crop.y - delta.dy * rect.height / preview.height / extraY)
                  .clamp(0, 1)
                  .toDouble(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('调整取景'),
      actions: [
        TextButton(
          key: const ValueKey('crop-done'),
          onPressed: () => Navigator.pop(context, _crop),
          child: const Text('完成'),
        ),
      ],
    ),
    body: SafeArea(
      child: Column(
        children: [
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('拖动照片调整位置，双指或滑块缩放。原图会保留。'),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) {
                final scale = math.min(
                  c.maxWidth / widget.width,
                  c.maxHeight / widget.height,
                );
                final size = Size(widget.width * scale, widget.height * scale);
                return Center(
                  child: GestureDetector(
                    key: const ValueKey('crop-preview'),
                    onScaleStart: (d) {
                      _previous = d.localFocalPoint;
                      _startZoom = _crop.zoom;
                    },
                    onScaleUpdate: (d) {
                      final previous = _previous;
                      _previous = d.localFocalPoint;
                      setState(
                        () => _crop = _crop.copyWith(
                          zoom: (_startZoom * d.scale).clamp(1, 4).toDouble(),
                        ),
                      );
                      if (previous != null) {
                        _move(d.localFocalPoint - previous, size);
                      }
                    },
                    child: CustomPaint(
                      size: size,
                      painter: _CropPainter(widget.image, _crop),
                    ),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                const Text('缩放'),
                Expanded(
                  child: Slider(
                    key: const ValueKey('crop-zoom'),
                    value: _crop.zoom,
                    min: 1,
                    max: 4,
                    divisions: 60,
                    label: '${_crop.zoom.toStringAsFixed(1)} 倍',
                    onChanged: (v) =>
                        setState(() => _crop = _crop.copyWith(zoom: v)),
                  ),
                ),
                Text('${_crop.zoom.toStringAsFixed(1)}×'),
              ],
            ),
          ),
          TextButton(
            onPressed: () => setState(() => _crop = const MakerImageCrop()),
            child: const Text('还原居中'),
          ),
        ],
      ),
    ),
  );
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.image, this.crop);
  final ui.Image image;
  final MakerImageCrop crop;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF101827),
    );
    paintMakerImage(
      canvas: canvas,
      rect: Offset.zero & size,
      image: image,
      crop: crop,
    );
    canvas.drawRect(
      (Offset.zero & size).deflate(1),
      Paint()
        ..color = const Color(0xFF8EB5FF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(covariant _CropPainter old) =>
      old.crop != crop || old.image != image;
}
