import 'package:material_ui/material_ui.dart';

import '../domain/maker_domain.dart';

/// Collects an exact component rectangle without silently clamping user input.
class MakerLayoutDialog extends StatefulWidget {
  const MakerLayoutDialog({
    super.key,
    required this.initial,
    required this.canvasWidth,
    required this.canvasHeight,
  });

  final MakerRect initial;
  final double canvasWidth;
  final double canvasHeight;

  static Future<MakerRect?> show(
    BuildContext context, {
    required MakerRect initial,
    required double canvasWidth,
    required double canvasHeight,
  }) => showDialog<MakerRect>(
    context: context,
    builder: (_) => MakerLayoutDialog(
      initial: initial,
      canvasWidth: canvasWidth,
      canvasHeight: canvasHeight,
    ),
  );

  @override
  State<MakerLayoutDialog> createState() => _MakerLayoutDialogState();
}

class _MakerLayoutDialogState extends State<MakerLayoutDialog> {
  late final TextEditingController _x;
  late final TextEditingController _y;
  late final TextEditingController _width;
  late final TextEditingController _height;
  String? _error;

  @override
  void initState() {
    super.initState();
    _x = TextEditingController(text: _number(widget.initial.x));
    _y = TextEditingController(text: _number(widget.initial.y));
    _width = TextEditingController(text: _number(widget.initial.width));
    _height = TextEditingController(text: _number(widget.initial.height));
  }

  String _number(double value) => value == value.roundToDouble()
      ? value.toStringAsFixed(0)
      : value.toString();

  @override
  void dispose() {
    _x.dispose();
    _y.dispose();
    _width.dispose();
    _height.dispose();
    super.dispose();
  }

  double? _value(TextEditingController controller) {
    final value = double.tryParse(controller.text.trim());
    return value != null && value.isFinite ? value : null;
  }

  void _submit() {
    final x = _value(_x);
    final y = _value(_y);
    final width = _value(_width);
    final height = _value(_height);
    String? error;
    if (x == null || y == null || width == null || height == null) {
      error = '请输入有效数字。';
    } else if (x < 0 || y < 0) {
      error = '位置不能小于 0。';
    } else if (width < 0.01 || height < 0.01) {
      error = '宽度和高度必须至少为 0.01。';
    } else if (x + width > widget.canvasWidth ||
        y + height > widget.canvasHeight) {
      error = '组件框不能超出画布边界。';
    }
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context)
        .pop(MakerRect(x: x!, y: y!, width: width!, height: height!));
  }

  Widget _field({
    required String label,
    required String key,
    required TextEditingController controller,
  }) => TextField(
    key: ValueKey(key),
    controller: controller,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    textInputAction: TextInputAction.next,
    decoration: InputDecoration(labelText: label, suffixText: 'px'),
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('精确位置与尺寸'),
    content: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('支持小数，组件框需完整位于画布内。'),
            const SizedBox(height: 12),
            _field(label: '位置 X', key: 'layout-x', controller: _x),
            _field(label: '位置 Y', key: 'layout-y', controller: _y),
            _field(label: '宽度', key: 'layout-width', controller: _width),
            _field(label: '高度', key: 'layout-height', controller: _height),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        key: const ValueKey('layout-cancel'),
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        key: const ValueKey('layout-submit'),
        onPressed: _submit,
        child: const Text('确定'),
      ),
    ],
  );
}
