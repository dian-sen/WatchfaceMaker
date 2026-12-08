part of 'maker_domain.dart';

enum MakerComponentType {
  background,
  time,
  date,
  battery,
  steps,
  text,
  image,
  seconds;

  bool get isNumeric => switch (this) {
    time || date || battery || steps || seconds => true,
    _ => false,
  };
}

enum MakerCanvasAlignment {
  left,
  horizontalCenter,
  right,
  top,
  verticalCenter,
  bottom,
}

enum MakerTemplate {
  blank,
  minimal,
  activity,
  photo,
  photoBottom,
  secondsClock,
  dashboard,
  leftAligned,
  dateFocus,
  compact;

  String get label => switch (this) {
    blank => '空白模板',
    minimal => '简约模板',
    activity => '运动模板',
    photo => '照片模板',
    photoBottom => '照片下方',
    secondsClock => '含秒时钟',
    dashboard => '信息面板',
    leftAligned => '左对齐排版',
    dateFocus => '大日期',
    compact => '小字留白',
  };

  String get description => switch (this) {
    blank => '从纯色背景开始，自由添加组件。',
    minimal => '居中的时间与日期，适合日常阅读。',
    activity => '时间、日期、步数与电量，集中查看运动信息。',
    photo => '时间放在上方；创建后选择照片并调整取景，取消也可稍后添加。',
    photoBottom => '时间与日期放在下方，为照片上半部留出空间。',
    secondsClock => '24 小时含秒时间，支持在模拟预览中调整秒数。',
    dashboard => '时间和日期在上，步数与电量分列显示。',
    leftAligned => '左对齐时间与短句，所有文字都可继续编辑。',
    dateFocus => '突出完整日期，在下方保留数字时间。',
    compact => '紧凑时间与电量，为后续添加照片和组件留白。',
  };

  bool get startsWithPhoto => this == photo || this == photoBottom;
}

enum MakerExportCapability { unavailable, candidate }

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
      isKnown && MakerBinTarget.byId(id).canExport
      ? MakerExportCapability.candidate
      : MakerExportCapability.unavailable;
  String get binExportReason => isKnown
      ? MakerBinTarget.byId(id).limitation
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
  static const band8 = MakerDeviceProfile._('band8', '小米手环 8', 192, 490);
  static const band8Pro = MakerDeviceProfile._(
    'band8pro',
    '小米手环 8 Pro',
    336,
    480,
  );
  static const band9 = MakerDeviceProfile._('band9', '小米手环 9', 192, 490);
  static const band9Pro = MakerDeviceProfile._(
    'band9pro',
    '小米手环 9 Pro',
    336,
    480,
  );
  static const band10 = MakerDeviceProfile._('band10', '小米手环 10', 212, 520);
  static const band11 = MakerDeviceProfile._('band11', '小米手环 11', 212, 520);
  static const all = [band8, band8Pro, band9, band9Pro, band10, band11];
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
    this.letterSpacing = 0,
    this.digitSpacing = 0,
    this.textRotation = 0,
    this.fontFamily = 'sans',
    this.bold = false,
    this.opacity = 1,
    this.alignment = 'center',
    this.cornerRadius = 0,
  });
  final int color;
  final int backgroundColor;
  final double fontSize;

  /// Extra spacing in project pixels; only static text supports a nonzero value.
  final double letterSpacing;

  /// Whole project pixels between adjacent digits in each numeric source.
  /// Separators and units do not receive additional spacing.
  final int digitSpacing;

  /// Clockwise quarter turns baked into a static text resource.
  final int textRotation;
  final String fontFamily;
  final bool bold;
  final double opacity;
  final String alignment;
  final double cornerRadius;

  MakerStyle copyWith({
    int? color,
    int? backgroundColor,
    double? fontSize,
    double? letterSpacing,
    int? digitSpacing,
    int? textRotation,
    String? fontFamily,
    bool? bold,
    double? opacity,
    String? alignment,
    double? cornerRadius,
  }) => MakerStyle(
    color: color ?? this.color,
    backgroundColor: backgroundColor ?? this.backgroundColor,
    fontSize: fontSize ?? this.fontSize,
    letterSpacing: letterSpacing ?? this.letterSpacing,
    digitSpacing: digitSpacing ?? this.digitSpacing,
    textRotation: textRotation ?? this.textRotation,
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
    'letterSpacing': letterSpacing,
    'digitSpacing': digitSpacing,
    'textRotation': textRotation,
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
    final textRotation = json.containsKey('textRotation')
        ? _integer(json['textRotation'], 'style.textRotation', max: 270)
        : 0;
    if (!const [0, 90, 180, 270].contains(textRotation)) {
      throw const FormatException('文字旋转须为 0、90、180 或 270 度');
    }
    return MakerStyle(
      textRotation: textRotation,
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
      letterSpacing: _number(
        json['letterSpacing'] ?? 0,
        'style.letterSpacing',
        min: 0,
        max: 64,
      ),
      digitSpacing: _integer(
        json['digitSpacing'] ?? 0,
        'style.digitSpacing',
        max: 64,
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

/// Ordered source images for 0 through 9. Source metadata is checked by the project.
class MakerDigitImages {
  MakerDigitImages({
    required List<String> assetIds,
    required this.width,
    required this.height,
  }) : assetIds = List.unmodifiable(assetIds);
  final List<String> assetIds;
  final int width, height;
  static const maxImageBytes = 1024 * 1024;
  static const maxTotalBytes = 8 * 1024 * 1024;

  void validateAssets(Map<String, MakerAsset> assets) {
    validate();
    var total = 0;
    for (final id in assetIds) {
      final asset = assets[id];
      if (asset == null || asset.width != width || asset.height != height) {
        throw const FormatException('数字图片表缺少素材，或十张图片尺寸与清单不一致');
      }
      if (asset.bytes > maxImageBytes) {
        throw const FormatException('每张数字图片不能超过 1 MiB');
      }
      // Each ordered slot counts, including repeated asset IDs, as in the dialog.
      total += asset.bytes;
    }
    if (total > maxTotalBytes) {
      throw const FormatException('十张数字图片合计不能超过 8 MiB');
    }
  }

  void validate() {
    if (assetIds.length != 10 ||
        width < 1 ||
        width > 512 ||
        height < 1 ||
        height > 512) {
      throw const FormatException('数字图片表须有 0–9 十张同尺寸图片，边长为 1–512 像素');
    }
    for (final id in assetIds) {
      _id(id, 'digitImages.assetId');
    }
  }

  Map<String, Object?> toJson() => {
    'assetIds': assetIds,
    'width': width,
    'height': height,
  };
  factory MakerDigitImages.fromJson(Map<String, dynamic> json) {
    final result = MakerDigitImages(
      assetIds: _array(
        json['assetIds'],
        'digitImages.assetIds',
        10,
      ).map((id) => _id(id, 'digitImages.assetId')).toList(),
      width: _integer(json['width'], 'digitImages.width', min: 1, max: 512),
      height: _integer(json['height'], 'digitImages.height', min: 1, max: 512),
    );
    result.validate();
    return result;
  }
}

/// Original source geometry for a battery/steps image unit.
class MakerUnitImage {
  const MakerUnitImage({
    required this.assetId,
    required this.width,
    required this.height,
  });
  final String assetId;
  final int width, height;
  static const maxImageBytes = 1024 * 1024;

  void validate() {
    _id(assetId, 'unitImage.assetId');
    if (width < 1 || width > 512 || height < 1 || height > 512) {
      throw const FormatException('单位图片边长须为 1–512 像素');
    }
  }

  void validateAssets(Map<String, MakerAsset> assets) {
    validate();
    final asset = assets[assetId];
    if (asset == null || asset.width != width || asset.height != height) {
      throw const FormatException('单位图片缺少素材，或原始尺寸与清单不一致');
    }
    if (asset.bytes < 1 ||
        asset.bytes > maxImageBytes ||
        !const ['image/png', 'image/jpeg'].contains(asset.mimeType)) {
      throw const FormatException('单位图片须为不超过 1 MiB 的静态 PNG/JPEG');
    }
  }

  Map<String, Object?> toJson() => {
    'assetId': assetId,
    'width': width,
    'height': height,
  };
  factory MakerUnitImage.fromJson(Map<String, dynamic> json) => MakerUnitImage(
    assetId: _id(json['assetId'], 'unitImage.assetId'),
    width: _integer(json['width'], 'unitImage.width', min: 1, max: 512),
    height: _integer(json['height'], 'unitImage.height', min: 1, max: 512),
  );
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
    this.leadingZero = false,
    this.unitText,
    this.unitImage,
    this.digitImages,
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

  /// Optional display choices for battery and steps; counts remain fixed.
  final bool leadingZero;
  final String? unitText;
  final MakerUnitImage? unitImage;
  final MakerDigitImages? digitImages;
  Iterable<String> get referencedAssetIds sync* {
    if (assetId != null) yield assetId!;
    if (digitImages != null) yield* digitImages!.assetIds;
    if (unitImage != null) yield unitImage!.assetId;
  }

  void validateDigitImages() {
    if (digitImages == null) return;
    if (!type.isNumeric) throw const FormatException('仅动态数字组件支持数字图片表');
    digitImages!.validate();
  }

  bool get hasNumberOptions =>
      type == MakerComponentType.battery || type == MakerComponentType.steps;
  bool get padsWithZero =>
      hasNumberOptions ? leadingZero : type == MakerComponentType.seconds;
  String get effectiveUnitText => hasNumberOptions && unitImage == null
      ? unitText ?? (type == MakerComponentType.battery ? '%' : '')
      : '';

  static String validateUnitText(Object? value) {
    if (value is! String ||
        value.runes.length > 12 ||
        value.runes.any(
          (r) =>
              r < 0x20 ||
              (r >= 0x7f && r <= 0x9f) ||
              (r >= 0xd800 && r <= 0xdfff) ||
              r == 0x2028 ||
              r == 0x2029,
        )) {
      throw const FormatException('单位须为不超过 12 个字符的单行文字，不能含控制字符');
    }
    return value;
  }

  void validateTextRotation() {
    if (!const [0, 90, 180, 270].contains(style.textRotation) ||
        (type != MakerComponentType.text && style.textRotation != 0)) {
      throw const FormatException('仅静态文字支持 0、90、180、270 度旋转');
    }
  }

  void validateUnitImage() {
    if (unitImage == null) return;
    if (!hasNumberOptions || unitText != null) {
      throw const FormatException('仅电量和步数支持图片单位，且文字与图片单位不能同时设置');
    }
    unitImage!.validate();
  }

  void validateNumberOptions() {
    validateUnitImage();
    if (!hasNumberOptions && (leadingZero || unitText != null)) {
      throw const FormatException('仅电量和步数支持补零与自定义单位');
    }
    if (unitText != null) validateUnitText(unitText);
  }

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
    bool? leadingZero,
    String? unitText,
    bool clearUnitText = false,
    MakerUnitImage? unitImage,
    bool clearUnitImage = false,
    MakerDigitImages? digitImages,
    bool clearDigitImages = false,
  }) {
    if (unitImage != null && unitText != null) {
      throw const FormatException('文字与图片单位不能同时设置');
    }
    return MakerComponent(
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
      leadingZero: leadingZero ?? this.leadingZero,
      unitText: clearUnitText || unitImage != null
          ? null
          : unitText ?? this.unitText,
      unitImage:
          clearUnitImage ||
              unitText != null ||
              (clearUnitText && unitImage == null)
          ? null
          : unitImage ?? this.unitImage,
      digitImages: clearDigitImages ? null : digitImages ?? this.digitImages,
    );
  }

  String displayText({DateTime? now, int battery = 86, int steps = 6280}) {
    final date = now ?? DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    switch (type) {
      case MakerComponentType.time:
        final hour = format.startsWith('hh')
            ? (date.hour % 12 == 0 ? 12 : date.hour % 12)
            : date.hour;
        return '${two(hour)}:${two(date.minute)}${format.endsWith(':ss') ? ':${two(date.second)}' : ''}';
      case MakerComponentType.seconds:
        return two(date.second);
      case MakerComponentType.date:
        if (format == 'yyyy-MM-dd') {
          return '${date.year}-${two(date.month)}-${two(date.day)}';
        }
        if (format == 'dd/MM') return '${two(date.day)}/${two(date.month)}';
        return '${two(date.month)}/${two(date.day)}';
      case MakerComponentType.battery:
        final digits = '${battery.clamp(0, 100)}';
        return '${leadingZero ? digits.padLeft(3, '0') : digits}$effectiveUnitText';
      case MakerComponentType.steps:
        final digits = '${steps.clamp(0, 999999)}';
        return '${leadingZero ? digits.padLeft(6, '0') : digits}$effectiveUnitText';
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
    if (leadingZero) 'leadingZero': true,
    if (unitText != null) 'unitText': unitText,
    if (digitImages != null) 'digitImages': digitImages!.toJson(),
    if (unitImage != null) 'unitImage': unitImage!.toJson(),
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
            !const ['', 'MM/dd', 'dd/MM', 'yyyy-MM-dd'].contains(format)) ||
        (type == MakerComponentType.seconds && format.isNotEmpty)) {
      throw const FormatException('不支持的时间或日期格式');
    }
    final style = MakerStyle.fromJson(
      _object(json['style'] ?? <String, dynamic>{}, 'component.style'),
    );
    if (type != MakerComponentType.text && style.textRotation != 0) {
      throw const FormatException('文字旋转仅适用于静态文字组件');
    }
    if (type != MakerComponentType.text && style.letterSpacing != 0) {
      throw const FormatException('字距仅适用于静态文字组件');
    }
    if (!type.isNumeric && style.digitSpacing != 0) {
      throw const FormatException('数字间距仅适用于动态数字组件');
    }
    final leadingZero = _boolean(
      json['leadingZero'] ?? false,
      'component.leadingZero',
    );
    final unitText = json.containsKey('unitText')
        ? validateUnitText(json['unitText'])
        : null;
    if (type != MakerComponentType.battery &&
        type != MakerComponentType.steps &&
        (leadingZero || unitText != null)) {
      throw const FormatException('仅电量和步数支持补零与自定义单位');
    }
    final digitImages = json.containsKey('digitImages')
        ? MakerDigitImages.fromJson(
            _object(json['digitImages'], 'component.digitImages'),
          )
        : null;
    if (digitImages != null && !type.isNumeric) {
      throw const FormatException('仅动态数字组件支持数字图片表');
    }
    final unitImage = json.containsKey('unitImage')
        ? MakerUnitImage.fromJson(
            _object(json['unitImage'], 'component.unitImage'),
          )
        : null;
    if (unitImage != null &&
        (unitText != null ||
            (type != MakerComponentType.battery &&
                type != MakerComponentType.steps))) {
      throw const FormatException('仅电量和步数支持图片单位，且文字与图片单位不能同时设置');
    }
    return MakerComponent(
      unitImage: unitImage,
      digitImages: digitImages,
      id: _id(json['id'], 'component.id'),
      type: type,
      rect: MakerRect.fromJson(_object(json['rect'], 'component.rect')),
      style: style,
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
      leadingZero: leadingZero,
      unitText: unitText,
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
