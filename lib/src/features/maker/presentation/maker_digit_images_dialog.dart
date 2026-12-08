import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../compiler/asset_image_rasterizer.dart';

/// Edits an ordered 0–9 draft. Assets are written only by the caller on apply.
class MakerDigitImagesDialog extends StatefulWidget {
  const MakerDigitImagesDialog({super.key, this.initial});

  final List<Uint8List>? initial;

  static Future<List<Uint8List>?> show(
    BuildContext context, {
    List<Uint8List>? initial,
  }) async {
    final route = DialogRoute<List<Uint8List>>(
      context: context,
      builder: (_) => MakerDigitImagesDialog(initial: initial),
    );
    final result = await Navigator.of(context, rootNavigator: true).push(route);
    // Keep the editor busy until the final repaint and owned images are gone.
    await route.completed;
    return result;
  }

  @override
  State<MakerDigitImagesDialog> createState() => _MakerDigitImagesDialogState();
}

class _MakerDigitImagesDialogState extends State<MakerDigitImagesDialog> {
  static const _maxImageBytes = 1024 * 1024;
  static const _maxTotalBytes = 8 * 1024 * 1024;
  final _bytes = List<Uint8List?>.filled(10, null);
  final _images = List<ui.Image?>.filled(10, null);
  final _names = List<String?>.filled(10, null);
  bool _busy = false;
  bool _closing = false;
  int _revision = 0;
  String? _error;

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
    for (final image in _images) {
      image?.dispose();
    }
    super.dispose();
  }

  bool _isCurrent(int revision) =>
      mounted &&
      !_closing &&
      revision == _revision &&
      ModalRoute.of(context)?.isCurrent == true;

  String _errorText(Object error) =>
      error is FormatException ? error.message : '图片读取或解码失败，请重新选择。';

  Future<ui.Image?> _decode(Uint8List bytes, int revision) async {
    if (bytes.isEmpty || bytes.length > _maxImageBytes) {
      throw const FormatException('每张数字图片须为 1 MiB 以内的 PNG/JPEG。');
    }
    final info = AssetImageRasterizer.inspect(bytes, maxEdge: 512);
    if (info.width < 1 ||
        info.height < 1 ||
        info.width > 512 ||
        info.height > 512) {
      throw const FormatException('数字图片的宽和高须为 1–512 像素。');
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

  void _validateSlot(int index, Uint8List bytes, ui.Image image) {
    var total = bytes.length;
    for (var i = 0; i < 10; i++) {
      if (i == index) continue;
      total += _bytes[i]?.length ?? 0;
      final other = _images[i];
      if (other != null &&
          (other.width != image.width || other.height != image.height)) {
        throw const FormatException('十张数字图片须同尺寸；更换整套尺寸可先清空重选。');
      }
    }
    if (total > _maxTotalBytes) {
      throw const FormatException('十张数字图片合计不能超过 8 MiB。');
    }
  }

  Future<void> _loadInitial(List<Uint8List> initial) async {
    final revision = ++_revision;
    final errors = <String>[];
    try {
      if (initial.length != 10) {
        throw const FormatException('现有数字图片不完整，请重新选择 0–9 十张图片。');
      }
      for (var i = 0; i < 10; i++) {
        if (!_isCurrent(revision)) return;
        ui.Image? image;
        try {
          final bytes = Uint8List.fromList(initial[i]);
          image = await _decode(bytes, revision);
          if (image == null || !_isCurrent(revision)) return;
          _validateSlot(i, bytes, image);
          _bytes[i] = bytes;
          _images[i] = image;
          _names[i] = '已保存的图片';
          image = null;
        } catch (error) {
          errors.add('数字 $i：${_errorText(error)}');
        } finally {
          image?.dispose();
        }
      }
    } catch (error) {
      errors.add(_errorText(error));
    } finally {
      if (_isCurrent(revision)) {
        setState(() {
          _busy = false;
          _error = errors.isEmpty ? null : errors.join('\n');
        });
      }
    }
  }

  Future<void> _pick(int index) async {
    if (_busy || _closing) return;
    final revision = ++_revision;
    setState(() {
      _busy = true;
      _error = null;
    });
    ui.Image? image;
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['png', 'jpg', 'jpeg'],
      );
      if (picked == null || !_isCurrent(revision)) return;
      final length = await picked.length();
      if (!_isCurrent(revision)) return;
      if (length == null || length < 1 || length > _maxImageBytes) {
        throw const FormatException('每张数字图片须为 1 MiB 以内的 PNG/JPEG。');
      }
      final bytes = Uint8List.fromList(await picked.readAsBytes());
      if (!_isCurrent(revision)) return;
      image = await _decode(bytes, revision);
      if (image == null || !_isCurrent(revision)) return;
      _validateSlot(index, bytes, image);
      final decoded = image;
      final previous = _images[index];
      setState(() {
        _bytes[index] = bytes;
        _images[index] = decoded;
        _names[index] = picked.name;
      });
      image = null;
      previous?.dispose();
    } catch (error) {
      if (_isCurrent(revision)) {
        setState(() => _error = '数字 $index：${_errorText(error)}');
      }
    } finally {
      image?.dispose();
      if (_isCurrent(revision)) setState(() => _busy = false);
    }
  }

  void _clear() {
    if (_busy || _closing) return;
    _revision++;
    final previous = _images.toList();
    setState(() {
      _bytes.fillRange(0, 10, null);
      _images.fillRange(0, 10, null);
      _names.fillRange(0, 10, null);
      _error = null;
    });
    for (final image in previous) {
      image?.dispose();
    }
  }

  void _cancel() {
    if (_closing) return;
    _closing = true;
    _revision++;
    Navigator.pop(context);
  }

  bool get _canApply =>
      !_busy &&
      !_closing &&
      _bytes.every((bytes) => bytes != null) &&
      _images.every((image) => image != null);

  void _apply() {
    if (!_canApply) return;
    final result = List<Uint8List>.unmodifiable(_bytes.cast<Uint8List>());
    _closing = true;
    _revision++;
    Navigator.pop(context, result);
  }

  Widget _slot(int digit) {
    final image = _images[digit];
    return SizedBox(
      width: 84,
      height: 118,
      child: OutlinedButton(
        key: ValueKey('maker-digit-image-$digit'),
        onPressed: _busy || _closing ? null : () => _pick(digit),
        style: OutlinedButton.styleFrom(padding: const EdgeInsets.all(6)),
        child: Column(
          children: [
            Text('$digit'),
            Expanded(
              child: Center(
                child: image == null
                    ? const Icon(Icons.add_photo_alternate_outlined)
                    : RawImage(image: image, fit: BoxFit.contain),
              ),
            ),
            Text(
              _names[digit] ?? '选择图片',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => PopScope<List<Uint8List>>(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) {
        _closing = true;
        _revision++;
      }
    },
    child: AlertDialog(
      key: const ValueKey('maker-digit-images-dialog'),
      title: const Text('自定义数字图片'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('依次选择数字 0–9 的十张 PNG/JPEG 图片。'),
              const Text('十张须同尺寸，宽高 1–512 像素；每张最多 1 MiB，合计最多 8 MiB。'),
              const SizedBox(height: 8),
              Text('已选择 ${_images.where((image) => image != null).length}/10'),
              if (_busy) const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (var digit = 0; digit < 10; digit++) _slot(digit),
                ],
              ),
              TextButton(
                key: const ValueKey('maker-digit-images-clear'),
                onPressed:
                    _busy || _closing || _images.every((image) => image == null)
                    ? null
                    : _clear,
                child: const Text('清空重选'),
              ),
              if (_error != null)
                Text(
                  _error!,
                  key: const ValueKey('maker-digit-images-error'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('maker-digit-images-cancel'),
          onPressed: _cancel,
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey('maker-digit-images-apply'),
          onPressed: _canApply ? _apply : null,
          child: const Text('应用'),
        ),
      ],
    ),
  );
}
