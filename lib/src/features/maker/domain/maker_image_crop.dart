part of 'maker_domain.dart';

/// Fractional position in the remaining source range after cover and zoom.
/// Independent of pixel dimensions: survives native-resolution export and
/// editor downsampling. Original asset bytes are never rewritten.
class MakerImageCrop {
  const MakerImageCrop({this.zoom = 1, this.x = .5, this.y = .5});
  final double zoom, x, y;
  bool get isDefault => zoom == 1 && x == .5 && y == .5;
  MakerImageCrop copyWith({double? zoom, double? x, double? y}) =>
      MakerImageCrop(zoom: zoom ?? this.zoom, x: x ?? this.x, y: y ?? this.y);
  Map<String, Object?> toJson() => {'zoom': zoom, 'x': x, 'y': y};
  factory MakerImageCrop.fromJson(Map<String, dynamic> json) => MakerImageCrop(
    zoom: _number(json['zoom'] ?? 1, 'crop.zoom', min: 1, max: 4),
    x: _number(json['x'] ?? .5, 'crop.x', min: 0, max: 1),
    y: _number(json['y'] ?? .5, 'crop.y', min: 0, max: 1),
  );

  MakerRect sourceRect({
    required double sourceWidth,
    required double sourceHeight,
    required double targetWidth,
    required double targetHeight,
  }) {
    for (final dimension in [
      sourceWidth,
      sourceHeight,
      targetWidth,
      targetHeight,
    ]) {
      if (!dimension.isFinite || dimension <= 0) {
        throw const FormatException('图片取景尺寸无效');
      }
    }
    MakerImageCrop.fromJson(Map<String, dynamic>.from(toJson()));
    final scale =
        max(targetWidth / sourceWidth, targetHeight / sourceHeight) * zoom;
    final width = min(sourceWidth, targetWidth / scale);
    final height = min(sourceHeight, targetHeight / scale);
    return MakerRect(
      x: (sourceWidth - width) * x,
      y: (sourceHeight - height) * y,
      width: width,
      height: height,
    );
  }
}
