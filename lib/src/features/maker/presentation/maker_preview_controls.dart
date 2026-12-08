import 'package:material_ui/material_ui.dart';

import 'maker_preview_data.dart';

/// The editor simulator exposes every supported numeric data source.
class MakerPreviewControls extends StatelessWidget {
  const MakerPreviewControls({
    super.key,
    required this.data,
    required this.onChanged,
  });
  final MakerPreviewData data;
  final ValueChanged<MakerPreviewData> onChanged;

  void _change(String source, double raw) {
    final value = raw.round();
    final year = source == 'year' ? value : data.year;
    final month = source == 'month' ? value : data.month;
    final day = (source == 'day' ? value : data.day)
        .clamp(1, DateTime(year, month + 1, 0).day)
        .toInt();
    onChanged(
      MakerPreviewData(
        year: year,
        month: month,
        day: day,
        hour: source == 'hour' ? value : data.hour,
        minute: source == 'minute' ? value : data.minute,
        second: source == 'second' ? value : data.second,
        battery: source == 'battery' ? value : data.battery,
        steps: source == 'steps' ? value : data.steps,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _slider('hour', '小时', data.hour, 0, 23),
      _slider('minute', '分钟', data.minute, 0, 59),
      _slider('second', '秒数', data.second, 0, 59),
      _slider('year', '年份', data.year, 2000, 2099),
      _slider('month', '月份', data.month, 1, 12),
      _slider(
        'day',
        '日期',
        data.day,
        1,
        DateTime(data.year, data.month + 1, 0).day,
      ),
      _slider('battery', '电量', data.battery, 0, 100),
      _slider('steps', '步数', data.steps, 0, 999999),
    ],
  );

  Widget _slider(String source, String label, int value, int min, int max) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label $value'),
          Slider(
            key: ValueKey('preview-$source'),
            value: value.toDouble(),
            min: min.toDouble(),
            max: max.toDouble(),
            divisions: source == 'steps' ? 1000 : max - min,
            onChanged: (v) => _change(source, v),
          ),
        ],
      );
}
