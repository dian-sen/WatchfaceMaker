library;

import 'dart:convert';
import 'dart:math';

import '../compiler/maker_bin_target.dart';

part 'maker_models.dart';
part 'maker_image_crop.dart';
part 'watchface_project.dart';
part 'project_history.dart';
part 'maker_diagnostics.dart';

/// All IDs used in private paths are generated or validated before disk access.
String newMakerId() {
  final random = Random.secure();
  return List.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

bool isSafeMakerId(String value) =>
    value.length <= 80 &&
    RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]*$').hasMatch(value);

Map<String, dynamic> _object(Object? value, String field) {
  if (value is! Map<String, dynamic>) throw FormatException('$field 必须为对象');
  return value;
}

String _string(Object? value, String field, {int max = 512}) {
  if (value is! String || value.length > max || value.contains('\u0000')) {
    throw FormatException('$field 不是有效文本');
  }
  return value;
}

String _id(Object? value, String field) {
  final result = _string(value, field, max: 80);
  if (!isSafeMakerId(result)) throw FormatException('$field 不是安全标识符');
  return result;
}

int _integer(Object? value, String field, {int min = 0, int max = 0x7fffffff}) {
  if (value is! int || value < min || value > max) {
    throw FormatException('$field 不是范围内的整数');
  }
  return value;
}

double _number(
  Object? value,
  String field, {
  double min = -65536,
  double max = 65536,
}) {
  if (value is! num || !value.isFinite || value < min || value > max) {
    throw FormatException('$field 不是范围内的有限数字');
  }
  return value.toDouble();
}

bool _boolean(Object? value, String field) {
  if (value is! bool) throw FormatException('$field 必须为布尔值');
  return value;
}

List<dynamic> _array(Object? value, String field, int max) {
  if (value is! List || value.length > max) {
    throw FormatException('$field 数量超限或不是数组');
  }
  return value;
}

DateTime _date(Object? value, String field) {
  final text = _string(value, field, max: 40);
  final parsed = DateTime.tryParse(text);
  if (parsed == null || !RegExp(r'(Z|[+-]\d\d:\d\d)$').hasMatch(text)) {
    throw FormatException('$field 必须为包含时区的日期');
  }
  return parsed.toUtc();
}
