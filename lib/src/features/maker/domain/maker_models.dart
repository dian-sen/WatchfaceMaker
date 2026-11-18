part of 'maker_domain.dart';

enum MakerComponentType { background, time, date, battery, steps, text, image }

enum MakerTemplate { blank, minimal, activity, photo }

enum MakerExportCapability { unavailable }

enum MakerDiagnosticSeverity { info, warning, error }

class MakerDeviceProfile {
  const MakerDeviceProfile._(this.id, this.name, this.width, this.height);

  factory MakerDeviceProfile.custom({
    required String id,
    required String name,
    required int width,
    required int height,
  }) {
    _id(id, 'profile.id');
    _string(name, 'profile.name', max: 100);
    _integer(width, 'profile.width', min: 1, max: 4096);
    _integer(height, 'profile.height', min: 1, max: 4096);
    final known = MakerDeviceProfiles.byId(id);
    if (known != null) {
      if (known.width != width || known.height != height) {
        throw const FormatException('已知机型的屏幕尺寸不匹配');
      }
      return known;
    }
    return MakerDeviceProfile._(id, name, width, height);
  }

  final String id;
  final String name;
  final int width;
  final int height;
  bool get isKnown => MakerDeviceProfiles.byId(id) != null;
  MakerExportCapability get binExportCapability =>
      MakerExportCapability.unavailable;
  String get binExportReason => isKnown
      ? '真实设备 BIN 编译和安装尚未验证；目前支持保存、预览和工程 ZIP 导出。'
      : '此机型尚未适配，仅支持工程编辑与预览，无法导出设备 BIN。';

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'width': width,
    'height': height,
  };
  factory MakerDeviceProfile.fromJson(Map<String, dynamic> json) =>
      MakerDeviceProfile.custom(
        id: _id(json['id'], 'profile.id'),
        name: _string(json['name'], 'profile.name', max: 100),
        width: _integer(json['width'], 'profile.width', min: 1, max: 4096),
        height: _integer(json['height'], 'profile.height', min: 1, max: 4096),
      );
}

abstract final class MakerDeviceProfiles {
  static const band9 = MakerDeviceProfile._('band9', '小米手环 9', 192, 490);
  static const band9Pro = MakerDeviceProfile._(
    'band9pro',
    '小米手环 9 Pro',
    336,
    480,
  );
  static const all = [band9, band9Pro];
  static MakerDeviceProfile? byId(String id) {
    for (final profile in all) {
      if (profile.id == id) return profile;
    }
    return null;
  }
}

class MakerRect {
  const MakerRect({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });
  final double x;
  final double y;
  final double width;
  final double height;
  double get right => x + width;
  double get bottom => y + height;

  MakerRect copyWith({double? x, double? y, double? width, double? height}) =>
      MakerRect(
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
      );
  Map<String, Object?> toJson() => {
    'x': x,
    'y': y,
    'width': width,
    'height': height,
  };
  factory MakerRect.fromJson(Map<String, dynamic> json) => MakerRect(
    x: _number(json['x'], 'rect.x'),
    y: _number(json['y'], 'rect.y'),
    width: _number(json['width'], 'rect.width', min: 0.01),
    height: _number(json['height'], 'rect.height', min: 0.01),
  );
}

class MakerStyle {
  const MakerStyle({
    this.color = 0xFFFFFFFF,
    this.backgroundColor = 0x00000000,
    this.fontSize = 32,
    this.fontFamily = 'sans',
    this.bold = false,
    this.opacity = 1,
    this.alignment = 'center',
    this.cornerRadius = 0,
  });
  final int color;
  final int backgroundColor;
  final double fontSize;
  final String fontFamily;
  final bool bold;
  final double opacity;
  final String alignment;
  final double cornerRadius;

  MakerStyle copyWith({
    int? color,
    int? backgroundColor,
    double? fontSize,
    String? fontFamily,
    bool? bold,
    double? opacity,
    String? alignment,
    double? cornerRadius,
  }) => MakerStyle(
    color: color ?? this.color,
    backgroundColor: backgroundColor ?? this.backgroundColor,
    fontSize: fontSize ?? this.fontSize,
    fontFamily: fontFamily ?? this.fontFamily,
    bold: bold ?? this.bold,
    opacity: opacity ?? this.opacity,
    alignment: alignment ?? this.alignment,
    cornerRadius: cornerRadius ?? this.cornerRadius,
  );
  Map<String, Object?> toJson() => {
    'color': color,
    'backgroundColor': backgroundColor,
    'fontSize': fontSize,
    'fontFamily': fontFamily,
    'bold': bold,
    'opacity': opacity,
    'alignment': alignment,
    'cornerRadius': cornerRadius,
  };
  factory MakerStyle.fromJson(Map<String, dynamic> json) {
    final alignment = _string(
      json['alignment'] ?? 'center',
      'style.alignment',
      max: 10,
    );
    if (!const ['left', 'center', 'right'].contains(alignment)) {
      throw const FormatException('不支持的文字对齐方式');
    }
    final fontFamily = _string(
      json['fontFamily'] ?? 'sans',
      'style.fontFamily',
      max: 64,
    );
    if (!const ['sans', 'serif', 'monospace'].contains(fontFamily)) {
      throw const FormatException('不支持的内置字体');
    }
    return MakerStyle(
      color: _integer(
        json['color'] ?? 0xFFFFFFFF,
        'style.color',
        max: 0xFFFFFFFF,
      ),
      backgroundColor: _integer(
        json['backgroundColor'] ?? 0,
        'style.backgroundColor',
        max: 0xFFFFFFFF,
      ),
      fontSize: _number(
        json['fontSize'] ?? 32,
        'style.fontSize',
        min: 1,
        max: 512,
      ),
      fontFamily: fontFamily,
      bold: _boolean(json['bold'] ?? false, 'style.bold'),
      opacity: _number(json['opacity'] ?? 1, 'style.opacity', min: 0, max: 1),
      alignment: alignment,
      cornerRadius: _number(
        json['cornerRadius'] ?? 0,
        'style.cornerRadius',
        min: 0,
        max: 4096,
      ),
    );
  }
}

class MakerComponent {
  const MakerComponent({
    required this.id,
    required this.type,
    required this.rect,
    this.style = const MakerStyle(),
    this.layer = 0,
    this.visible = true,
    this.locked = false,
    this.text = '',
    this.assetId,
    this.format = '',
    this.crop = const MakerImageCrop(),
  });

  factory MakerComponent.create({
    required MakerComponentType type,
    required MakerDeviceProfile profile,
    int layer = 0,
  }) {
    final width = profile.width.toDouble();
    final height = profile.height.toDouble();
    return MakerComponent(
      id: newMakerId(),
      type: type,
      layer: layer,
      rect: type == MakerComponentType.background
          ? MakerRect(x: 0, y: 0, width: width, height: height)
          : MakerRect(
              x: 12,
              y: height * 0.35,
              width: width - 24,
              height: type == MakerComponentType.image ? width - 24 : 64,
            ),
      style: MakerStyle(
        color: type == MakerComponentType.background ? 0xFF101820 : 0xFFFFFFFF,
        fontSize: type == MakerComponentType.time
            ? (width < 250 ? 42 : 64)
            : 24,
        bold: type == MakerComponentType.time,
      ),
      text: type == MakerComponentType.text ? '我的表盘' : '',
      format: type == MakerComponentType.time
          ? 'HH:mm'
          : type == MakerComponentType.date
          ? 'MM/dd'
          : '',
    );
  }

  final String id;
  final MakerComponentType type;
  final MakerRect rect;
  final MakerStyle style;
  final int layer;
  final bool visible;
  final bool locked;
  final String text;
  final String? assetId;
  final String format;
  final MakerImageCrop crop;

  MakerComponent copyWith({
    String? id,
    MakerComponentType? type,
    MakerRect? rect,
    MakerStyle? style,
    int? layer,
    bool? visible,
    bool? locked,
    String? text,
    String? assetId,
    String? format,
    MakerImageCrop? crop,
    bool clearAsset = false,
  }) => MakerComponent(
    id: id ?? this.id,
    type: type ?? this.type,
    rect: rect ?? this.rect,
    style: style ?? this.style,
    layer: layer ?? this.layer,
    visible: visible ?? this.visible,
    locked: locked ?? this.locked,
    text: text ?? this.text,
    assetId: clearAsset ? null : assetId ?? this.assetId,
    format: format ?? this.format,
    crop: crop ?? this.crop,
  );

  String displayText({DateTime? now, int battery = 86, int steps = 6280}) {
    final date = now ?? DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    switch (type) {
      case MakerComponentType.time:
        final hour = format.startsWith('hh')
            ? (date.hour % 12 == 0 ? 12 : date.hour % 12)
            : date.hour;
        return '${two(hour)}:${two(date.minute)}${format.endsWith(':ss') ? ':${two(date.second)}' : ''}';
      case MakerComponentType.date:
        if (format == 'yyyy-MM-dd') {
          return '${date.year}-${two(date.month)}-${two(date.day)}';
        }
        if (format == 'dd/MM') return '${two(date.day)}/${two(date.month)}';
        return '${two(date.month)}/${two(date.day)}';
      case MakerComponentType.battery:
        return '${battery.clamp(0, 100)}%';
      case MakerComponentType.steps:
        return '${steps.clamp(0, 999999)}';
      case MakerComponentType.text:
        return text;
      case MakerComponentType.background:
      case MakerComponentType.image:
        return '';
    }
  }

  Map<String, Object?> toJson() => {
    'id': id,
    'type': type.name,
    'rect': rect.toJson(),
    'style': style.toJson(),
    'layer': layer,
    'visible': visible,
    'locked': locked,
    'text': text,
    'assetId': assetId,
    'format': format,
    'crop': crop.toJson(),
  };
  factory MakerComponent.fromJson(Map<String, dynamic> json) {
    final typeName = _string(json['type'], 'component.type', max: 24);
    final matching = MakerComponentType.values.where(
      (type) => type.name == typeName,
    );
    if (matching.isEmpty) throw const FormatException('不支持的组件类型');
    final type = matching.first;
    final format = _string(json['format'] ?? '', 'component.format', max: 32);
    if ((type == MakerComponentType.time &&
            !const [
              '',
              'HH:mm',
              'HH:mm:ss',
              'hh:mm',
              'hh:mm:ss',
            ].contains(format)) ||
        (type == MakerComponentType.date &&
            !const ['', 'MM/dd', 'dd/MM', 'yyyy-MM-dd'].contains(format))) {
      throw const FormatException('不支持的时间或日期格式');
    }
    return MakerComponent(
      id: _id(json['id'], 'component.id'),
      type: type,
      rect: MakerRect.fromJson(_object(json['rect'], 'component.rect')),
      style: MakerStyle.fromJson(
        _object(json['style'] ?? <String, dynamic>{}, 'component.style'),
      ),
      layer: _integer(
        json['layer'] ?? 0,
        'component.layer',
        min: -10000,
        max: 10000,
      ),
      visible: _boolean(json['visible'] ?? true, 'component.visible'),
      locked: _boolean(json['locked'] ?? false, 'component.locked'),
      text: _string(json['text'] ?? '', 'component.text', max: 2048),
      assetId: json['assetId'] == null
          ? null
          : _id(json['assetId'], 'component.assetId'),
      format: format,
      crop: MakerImageCrop.fromJson(
        _object(json['crop'] ?? <String, dynamic>{}, 'component.crop'),
      ),
    );
  }
}

class MakerAsset {
  const MakerAsset({
    required this.id,
    required this.path,
    required this.mimeType,
    required this.bytes,
    required this.sha256,
    required this.width,
    required this.height,
  });
  final String id;
  final String path;
  final String mimeType;
  final int bytes;
  final String sha256;
  final int width;
  final int height;
  Map<String, Object?> toJson() => {
    'id': id,
    'path': path,
    'mimeType': mimeType,
    'bytes': bytes,
    'sha256': sha256,
    'width': width,
    'height': height,
  };
  factory MakerAsset.fromJson(Map<String, dynamic> json) {
    final hash = _string(json['sha256'], 'asset.sha256', max: 64);
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
      throw const FormatException('图片哈希无效');
    }
    final mime = _string(json['mimeType'], 'asset.mimeType', max: 24);
    if (mime != 'image/png' && mime != 'image/jpeg') {
      throw const FormatException('仅支持 PNG 和 JPEG 图片');
    }
    final path = _string(json['path'], 'asset.path', max: 80);
    if (path != 'assets/$hash.${mime == 'image/png' ? 'png' : 'jpg'}') {
      throw const FormatException('图片路径无效');
    }
    return MakerAsset(
      id: _id(json['id'], 'asset.id'),
      path: path,
      mimeType: mime,
      bytes: _integer(
        json['bytes'],
        'asset.bytes',
        min: 1,
        max: 32 * 1024 * 1024,
      ),
      sha256: hash,
      width: _integer(json['width'], 'asset.width', min: 1, max: 4096),
      height: _integer(json['height'], 'asset.height', min: 1, max: 4096),
    );
  }
}
