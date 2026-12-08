import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../compiler/maker_bin_export_service.dart';
import 'maker_canvas.dart';

/// Preview is decoded from the exact immutable candidate that Save BIN writes.
class MakerBinExportPage extends StatefulWidget {
  const MakerBinExportPage({
    super.key,
    required this.result,
    required this.projectName,
  });
  final MakerBinExportResult result;
  final String projectName;

  @override
  State<MakerBinExportPage> createState() => _MakerBinExportPageState();
}

class _MakerBinExportPageState extends State<MakerBinExportPage> {
  late MakerPreviewData _data = widget.result.previewData;
  late Uint8List _preview = widget.result.previewPng;
  bool _saving = false;
  bool _rendering = false;
  int _revision = 0;
  String? _error;

  void _change(String source, double value) {
    final v = value.round();
    final year = source == 'year' ? v : _data.year;
    final month = source == 'month' ? v : _data.month;
    final days = DateTime(year, month + 1, 0).day;
    final day = (source == 'day' ? v : _data.day).clamp(1, days).toInt();
    setState(() {
      _data = MakerPreviewData(
        hour: source == 'hour' ? v : _data.hour,
        minute: source == 'minute' ? v : _data.minute,
        second: source == 'second' ? v : _data.second,
        year: year,
        month: month,
        day: day,
        battery: source == 'battery' ? v : _data.battery,
        steps: source == 'steps' ? v : _data.steps,
      );
      _revision++;
      _error = null;
    });
    if (!_rendering) unawaited(_renderLatest());
  }

  Future<void> _renderLatest() async {
    setState(() => _rendering = true);
    try {
      while (mounted) {
        final revision = _revision;
        final data = _data;
        final png = await widget.result.renderPreview(data);
        if (!mounted) return;
        if (revision != _revision) continue;
        setState(() => _preview = png);
        break;
      }
    } catch (error) {
      if (mounted) setState(() => _error = '模拟预览失败：$error');
    } finally {
      if (mounted) setState(() => _rendering = false);
    }
  }

  void _message(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save(String kind) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final base = widget.result.binary.fileName;
      final (String name, String mime, Uint8List bytes) = switch (kind) {
        'bin' => (base, 'application/octet-stream', widget.result.binary.bytes),
        'report' => (
          '$base.report.json',
          'application/json',
          widget.result.reportJson,
        ),
        'embedded' => (
          '$base.embedded.png',
          'image/png',
          widget.result.embeddedPreviewPng,
        ),
        _ => ('$base.preview.png', 'image/png', _preview),
      };
      final saved = await FilePicker.saveFile(
        fileName: name,
        mimeType: mime,
        bytes: bytes,
      );
      _message(saved == null ? '已取消保存' : '已保存：$name');
    } catch (error) {
      _message('保存失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final binary = widget.result.binary;
    final target = binary.target;
    final ready = !_saving && !_rendering && _error == null;
    return PopScope(
      canPop: !_saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('BIN 候选预览')),
        body: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                widget.projectName,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text('${target.title} · ${target.width} × ${target.height}'),
              const SizedBox(height: 8),
              const Text('候选文件已通过结构校验，尚未真机验证。'),
              const SizedBox(height: 12),
              Semantics(
                label: '从生成的 BIN 解码的表盘预览',
                image: true,
                child: SizedBox(
                  height: 360,
                  child: Image.memory(
                    _preview,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                  ),
                ),
              ),
              if (_rendering || _saving) const LinearProgressIndicator(),
              if (_error != null) Text(_error!),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _saving ? null : () => _save('bin'),
                    icon: const Icon(Icons.save_alt),
                    label: const Text('保存候选 BIN'),
                  ),
                  OutlinedButton(
                    onPressed: ready ? () => _save('preview') : null,
                    child: const Text('保存当前预览 PNG'),
                  ),
                  OutlinedButton(
                    onPressed: _saving ? null : () => _save('report'),
                    child: const Text('保存校验报告'),
                  ),
                  TextButton(
                    onPressed: _saving ? null : () => _save('embedded'),
                    child: const Text('保存文件内缩略图'),
                  ),
                ],
              ),
              const Divider(height: 32),
              Text('模拟数据', style: Theme.of(context).textTheme.titleMedium),
              const Text('调整以下数据可预览动态数字。候选 BIN 与文件内缩略图保持导出时的数据。'),
              _slider('hour', '小时', _data.hour, 0, 23),
              _slider('minute', '分钟', _data.minute, 0, 59),
              _slider('second', '秒数', _data.second, 0, 59),
              _slider('year', '年份', _data.year, 2000, 2099),
              _slider('month', '月份', _data.month, 1, 12),
              _slider(
                'day',
                '日期',
                _data.day,
                1,
                DateTime(_data.year, _data.month + 1, 0).day,
              ),
              _slider('battery', '电量', _data.battery, 0, 100),
              _slider('steps', '步数', _data.steps, 0, 999999),
              const Divider(height: 32),
              SelectableText('SHA-256: ${binary.sha256Hex}'),
              const SizedBox(height: 8),
              Text(binary.validationSummary),
              const SizedBox(height: 8),
              Text(target.limitation),
            ],
          ),
        ),
      ),
    );
  }

  Widget _slider(String source, String label, int value, int min, int max) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label $value'),
          Slider(
            key: ValueKey('bin-preview-$source'),
            value: value.toDouble(),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: source == 'steps' ? 1000 : max - min,
            label: '$value',
            onChanged: _saving ? null : (v) => _change(source, v),
          ),
        ],
      );
}
