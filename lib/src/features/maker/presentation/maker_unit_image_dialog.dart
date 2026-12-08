import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../compiler/asset_image_rasterizer.dart';

typedef MakerImagePicker = Future<PlatformFile?> Function();

/// Edits one draft image. The editor writes an asset only after apply.
class MakerUnitImageDialog extends StatefulWidget {
  const MakerUnitImageDialog({super.key, this.initial, this.pickImage});

  final Uint8List? initial;
  final MakerImagePicker? pickImage;

  static Future<Uint8List?> show(
    BuildContext context, {
    Uint8List? initial,
    MakerImagePicker? pickImage,
  }) async {
    final route = DialogRoute<Uint8List>(
      context: context,
      builder: (_) =>
          MakerUnitImageDialog(initial: initial, pickImage: pickImage),
    );
    final result = await Navigator.of(context, rootNavigator: true).push(route);
    // Retain the editor's busy guard until preview images have been disposed.
    await route.completed;
    return result;
  }

  @override
  State<MakerUnitImageDialog> createState() => _MakerUnitImageDialogState();
}

class _MakerUnitImageDialogState extends State<MakerUnitImageDialog> {
  static const _maxImageBytes = 1024 * 1024;
  static const _sizeError = '单位图片须为 1 MiB 以内的 PNG/JPEG。';
  static const _dimensionsError = '单位图片的宽和高须为 1–512 像素。';
  Uint8List? _bytes;
  ui.Image? _image;
  String? _name;
  String? _error;
  bool _busy = false;
  bool _closing = false;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _busy = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closing) unawaited(_loadInitial(initial));
      });
    }
  }

  @override
  void dispose() {
    _closing = true;
    _revision++;
    _image?.dispose();
    super.dispose();
  }

  bool _owns(int revision) => mounted && !_closing && revision == _revision;

  bool _isCurrent(int revision) =>
      _owns(revision) && ModalRoute.of(context)?.isCurrent == true;

  String _errorText(Object error) =>
      error is FormatException ? error.message : '图片读取或解码失败，请重新选择。';

  void _validateSize(Uint8List bytes) {
    if (bytes.isEmpty || bytes.length > _maxImageBytes) {
      throw const FormatException(_sizeError);
    }
  }

  Future<ui.Image?> _decode(Uint8List bytes, int revision) async {
    _validateSize(bytes);
    late final ({String mime, int width, int height}) info;
    try {
      // Reject oversized headers before PNG inflation or native decoding.
      info = AssetImageRasterizer.inspect(bytes, maxEdge: 512);
    } on FormatException catch (error) {
      if (error.message == '数字图片的宽和高须为 1–512 像素。') {
        throw const FormatException(_dimensionsError);
      }
      rethrow;
    }
    if (info.width < 1 ||
        info.height < 1 ||
        info.width > 512 ||
        info.height > 512) {
      throw const FormatException(_dimensionsError);
    }
    final codec = await ui.instantiateImageCodec(bytes, allowUpscaling: false);
    try {
      if (!_isCurrent(revision)) return null;
      if (codec.frameCount != 1) {
        throw const FormatException('仅支持单帧 PNG/JPEG。');
      }
      final image = (await codec.getNextFrame()).image;
      if (!_isCurrent(revision)) {
        image.dispose();
        return null;
      }
      if (image.width != info.width || image.height != info.height) {
        image.dispose();
        throw const FormatException('图片解码尺寸不一致，请重新导出图片。');
      }
      return image;
    } finally {
      codec.dispose();
    }
  }

  Future<void> _loadInitial(Uint8List initial) async {
    final revision = _revision;
    ui.Image? image;
    try {
      _validateSize(initial);
      final bytes = Uint8List.fromList(initial);
      image = await _decode(bytes, revision);
      if (image == null || !_isCurrent(revision)) return;
      final decoded = image;
      setState(() {
        _bytes = bytes;
        _image = decoded;
        _name = '已保存的图片';
      });
      image = null;
    } catch (error) {
      if (_isCurrent(revision)) setState(() => _error = _errorText(error));
    } finally {
      image?.dispose();
      if (_owns(revision)) setState(() => _busy = false);
    }
  }

  Future<void> _pick(int expectedRevision) async {
    if (_busy || !_isCurrent(expectedRevision)) return;
    final revision = ++_revision;
    setState(() {
      _busy = true;
      _error = null;
    });
    ui.Image? image;
    try {
      final pickImage = widget.pickImage;
      final picked = await (pickImage != null
          ? pickImage()
          : FilePicker.pickFile(
              type: FileType.custom,
              allowedExtensions: const ['png', 'jpg', 'jpeg'],
            ));
      if (picked == null || !_isCurrent(revision)) return;
      final length = await picked.length();
      if (!_isCurrent(revision)) return;
      if (length == null || length < 1 || length > _maxImageBytes) {
        throw const FormatException(_sizeError);
      }
      final selected = await picked.readAsBytes();
      if (!_isCurrent(revision)) return;
      // Read once, and check the actual size before copying selected bytes.
      _validateSize(selected);
      final bytes = Uint8List.fromList(selected);
      image = await _decode(bytes, revision);
      if (image == null || !_isCurrent(revision)) return;
      final decoded = image;
      final previous = _image;
      setState(() {
        _bytes = bytes;
        _image = decoded;
        _name = picked.name;
      });
      image = null;
      previous?.dispose();
    } catch (error) {
      if (_isCurrent(revision)) setState(() => _error = _errorText(error));
    } finally {
      image?.dispose();
      if (_owns(revision)) setState(() => _busy = false);
    }
  }

  void _cancel(int revision) {
    if (!_isCurrent(revision)) return;
    _closing = true;
    _revision++;
    Navigator.pop(context);
  }

  bool get _canApply => !_busy && !_closing && _bytes != null && _image != null;

  void _apply(int revision) {
    if (!_canApply || !_isCurrent(revision)) return;
    final result = _bytes!;
    _closing = true;
    _revision++;
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) {
    final revision = _revision;
    final image = _image;
    return PopScope<Uint8List>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _closing = true;
          _revision++;
        }
      },
      child: AlertDialog(
        key: const ValueKey('maker-unit-image-dialog'),
        title: const Text('图片单位'),
        content: SizedBox(
          width: 360,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('选择一张静态 PNG/JPEG，宽高 1–512 像素，最多 1 MiB。'),
                const Text('单位紧跟数字并按数字高度等比缩放，保留原色和透明度。'),
                if (_busy) const LinearProgressIndicator(),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  height: 160,
                  child: Center(
                    child: image == null
                        ? const Icon(
                            Icons.add_photo_alternate_outlined,
                            size: 48,
                          )
                        : RawImage(
                            key: const ValueKey('maker-unit-image-preview'),
                            image: image,
                            fit: BoxFit.contain,
                          ),
                  ),
                ),
                if (image != null)
                  Text(
                    '${_name ?? '已选择图片'} · ${image.width} × ${image.height} 像素',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                OutlinedButton(
                  key: const ValueKey('maker-unit-image-pick'),
                  onPressed: _busy || _closing ? null : () => _pick(revision),
                  child: Text(image == null ? '选择图片' : '替换图片'),
                ),
                if (_error != null)
                  Text(
                    _error!,
                    key: const ValueKey('maker-unit-image-error'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('maker-unit-image-cancel'),
            onPressed: () => _cancel(revision),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey('maker-unit-image-apply'),
            onPressed: _canApply ? () => _apply(revision) : null,
            child: const Text('应用'),
          ),
        ],
      ),
    );
  }
}
