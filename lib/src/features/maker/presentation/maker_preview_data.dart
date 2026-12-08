import '../domain/maker_domain.dart';

class MakerPreviewData {
  const MakerPreviewData({
    this.hour = 10,
    this.minute = 8,
    this.second = 0,
    this.battery = 86,
    this.steps = 6280,
    this.year = 2026,
    this.month = 6,
    this.day = 18,
  });
  final int hour, minute, second, battery, steps, year, month, day;

  /// The single deterministic sample used by both the canvas and BIN preview.
  int sourceValue(String source) => switch (source) {
    'hour' => hour,
    'minute' => minute,
    'second' => second,
    'year' => year,
    'month' => month,
    'day' => day,
    'battery' => battery,
    'steps' => steps,
    _ => throw ArgumentError.value(source, 'source', 'Unknown preview source'),
  };

  void validate() {
    if (year < 1 ||
        year > 9999 ||
        month < 1 ||
        month > 12 ||
        day < 1 ||
        day > 31 ||
        hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59 ||
        second < 0 ||
        second > 59 ||
        battery < 0 ||
        battery > 100 ||
        steps < 0 ||
        steps > 999999) {
      throw const FormatException('模拟时间、日期、电量或步数超出有效范围');
    }
    final date = dateTime;
    if (date.year != year || date.month != month || date.day != day) {
      throw const FormatException('模拟日期不存在');
    }
  }

  DateTime get dateTime => DateTime(year, month, day, hour, minute, second);

  String text(MakerComponentType type) => switch (type) {
    MakerComponentType.time =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}',
    MakerComponentType.seconds => second.toString().padLeft(2, '0'),
    MakerComponentType.date => '$month月$day日',
    MakerComponentType.battery => '$battery%',
    MakerComponentType.steps => '$steps 步',
    _ => '',
  };
}
