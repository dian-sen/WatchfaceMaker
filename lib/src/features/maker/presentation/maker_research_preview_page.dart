import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../compiler/native_scene_inspector.dart';
import '../compiler/smart_band_image_codec.dart';

class MakerResearchPreviewPage extends StatefulWidget {
  const MakerResearchPreviewPage({super.key, required this.bytes});
  final Uint8List bytes;
  @override
  State<MakerResearchPreviewPage> createState() =>
      _MakerResearchPreviewPageState();
}

class _MakerResearchPreviewPageState extends State<MakerResearchPreviewPage> {
  ui.Image? _image;
  late final NativeSceneReport _report;
  Object? _error;

  @override
  void initState() {
    super.initState();
    try {
      _report = NativeSceneInspector.inspect(widget.bytes);
      _loadPreview();
    } catch (error) {
      _error = error;
    }
  }

  Future<void> _loadPreview() async {
    try {
      final block = _imageBlock(widget.bytes, _report.previewOffset);
      final decoded = SmartBandImageCodec.decodeImage(block);
      final pixels = Uint8List.fromList(decoded.rgba);
      for (var i = 0; i < pixels.length; i += 4) {
        final alpha = pixels[i + 3];
        pixels[i] = (pixels[i] * alpha + 127) ~/ 255;
        pixels[i + 1] = (pixels[i + 1] * alpha + 127) ~/ 255;
        pixels[i + 2] = (pixels[i + 2] * alpha + 127) ~/ 255;
      }
      final buffer = await ui.ImmutableBuffer.fromUint8List(pixels);
      ui.ImageDescriptor? descriptor;
      ui.Codec? codec;
      try {
        descriptor = ui.ImageDescriptor.raw(
          buffer,
          width: decoded.width,
          height: decoded.height,
          pixelFormat: ui.PixelFormat.rgba8888,
        );
        codec = await descriptor.instantiateCodec();
        final frame = await codec.getNextFrame();
        if (!mounted) {
          frame.image.dispose();
          return;
        }
        setState(() => _image = frame.image);
      } finally {
        codec?.dispose();
        descriptor?.dispose();
        buffer.dispose();
      }
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  Uint8List _imageBlock(Uint8List bytes, int offset) {
    if (offset < 0 || offset + 12 > bytes.length) {
      throw const FormatException('研究包预览资源越界');
    }
    final length =
        bytes[offset + 8] |
        bytes[offset + 9] << 8 |
        bytes[offset + 10] << 16 |
        bytes[offset + 11] << 24;
    if (length < 0 || offset + 12 + length > bytes.length) {
      throw const FormatException('研究包预览图片截断');
    }
    return Uint8List.sublistView(bytes, offset, offset + 12 + length);
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('研究包预览')),
        body: Center(child: Text('无法预览：$_error')),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('研究包预览')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            '只读研究预览',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            '目标画布 ${_report.width} × ${_report.height} · ${_report.numbers.length} 个动态组件',
          ),
          const SizedBox(height: 8),
          const Text('这是实验研究包，不是可安装 BIN，也不能反向编辑。'),
          const SizedBox(height: 20),
          if (_image case final image?)
            Center(
              child: SizedBox(
                width: 180,
                child: AspectRatio(
                  aspectRatio: _report.width / _report.height,
                  child: RawImage(image: image, fit: BoxFit.contain),
                ),
              ),
            )
          else
            const SizedBox(
              height: 160,
              child: Center(child: CircularProgressIndicator()),
            ),
          const SizedBox(height: 20),
          ..._report.numbers.map(
            (item) => ListTile(
              leading: const Icon(Icons.schedule_outlined),
              title: Text('${item.source} · ${item.digits}位'),
              subtitle: Text(
                '位置 ${item.x}, ${item.y} · ${item.alignment} · 前导零 ${item.leadingZero}',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
