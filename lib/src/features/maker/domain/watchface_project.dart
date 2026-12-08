part of 'maker_domain.dart';

/// Versioned intermediate representation. This is an editable project, not BIN.
class WatchfaceProject {
  WatchfaceProject._({
    required this.id,
    required this.name,
    required this.profile,
    required this.createdAt,
    required this.updatedAt,
    required List<MakerComponent> components,
    required List<MakerAsset> assets,
  }) : components = List.unmodifiable(components),
       assets = List.unmodifiable(assets);

  static const currentSchemaVersion = 2;
  int get schemaVersion => currentSchemaVersion;
  final String id;
  final String name;
  final MakerDeviceProfile profile;
  final DateTime createdAt;
  final DateTime updatedAt;
  final List<MakerComponent> components;
  final List<MakerAsset> assets;

  factory WatchfaceProject.create({
    required MakerDeviceProfile profile,
    String name = '我的表盘',
    MakerTemplate template = MakerTemplate.minimal,
    String? id,
    DateTime? now,
  }) {
    final timestamp = (now ?? DateTime.now()).toUtc();
    final projectId = id ?? newMakerId();
    _id(projectId, 'project.id');
    _string(name, 'project.name', max: 100);
    final components = <MakerComponent>[];
    void add(
      MakerComponentType type,
      double y,
      double height, {
      MakerStyle? style,
      double? x,
      double? width,
      String? format,
      String? text,
    }) {
      var component = MakerComponent.create(
        type: type,
        profile: profile,
        layer: components.length,
      );
      if (type != MakerComponentType.background) {
        component = component.copyWith(
          rect: component.rect.copyWith(
            x: x,
            y: y,
            width: width,
            height: height,
          ),
          format: format,
          text: text,
        );
      }
      if (style != null) component = component.copyWith(style: style);
      components.add(component);
    }

    add(MakerComponentType.background, 0, profile.height.toDouble());
    if (const [
      MakerTemplate.minimal,
      MakerTemplate.photo,
      MakerTemplate.activity,
    ].contains(template)) {
      final timeY =
          profile.height * (template == MakerTemplate.photo ? 0.12 : 0.30);
      add(MakerComponentType.time, timeY, 82);
      add(
        MakerComponentType.date,
        timeY + 84,
        36,
        style: const MakerStyle(color: 0xFFA1B8CA, fontSize: 22),
      );
      if (template == MakerTemplate.activity) {
        add(
          MakerComponentType.steps,
          profile.height * 0.67,
          44,
          style: const MakerStyle(color: 0xFF9DEF84, fontSize: 28, bold: true),
        );
        add(
          MakerComponentType.battery,
          profile.height * 0.80,
          32,
          style: const MakerStyle(color: 0xFF9DEF84, fontSize: 20),
        );
      }
    }
    final small = profile.width < 250;
    final timeStyle = MakerStyle(fontSize: small ? 36 : 54, bold: true);
    final detailStyle = MakerStyle(
      color: 0xFFA1B8CA,
      fontSize: small ? 18 : 22,
    );
    switch (template) {
      case MakerTemplate.photoBottom:
        add(
          MakerComponentType.time,
          profile.height * 0.64,
          70,
          style: timeStyle,
        );
        add(
          MakerComponentType.date,
          profile.height * 0.64 + 72,
          32,
          style: detailStyle,
        );
      case MakerTemplate.secondsClock:
        add(
          MakerComponentType.time,
          profile.height * 0.30,
          64,
          style: timeStyle.copyWith(fontSize: small ? 26 : 40),
          format: 'HH:mm:ss',
        );
        add(
          MakerComponentType.date,
          profile.height * 0.30 + 68,
          32,
          style: detailStyle,
        );
      case MakerTemplate.dashboard:
        add(
          MakerComponentType.time,
          profile.height * 0.14,
          70,
          style: timeStyle,
        );
        add(
          MakerComponentType.date,
          profile.height * 0.14 + 74,
          32,
          style: detailStyle,
        );
        final columnWidth = (profile.width - 36) / 2;
        final metricStyle = MakerStyle(
          color: 0xFF9DEF84,
          fontSize: small ? 16 : 22,
          bold: true,
        );
        add(
          MakerComponentType.steps,
          profile.height * 0.70,
          40,
          x: 12,
          width: columnWidth,
          style: metricStyle,
        );
        add(
          MakerComponentType.battery,
          profile.height * 0.70,
          40,
          x: 24 + columnWidth,
          width: columnWidth,
          style: metricStyle,
        );
      case MakerTemplate.leftAligned:
        add(
          MakerComponentType.text,
          profile.height * 0.20,
          30,
          style: detailStyle.copyWith(alignment: 'left'),
          text: 'TODAY',
        );
        add(
          MakerComponentType.time,
          profile.height * 0.20 + 36,
          70,
          style: timeStyle.copyWith(alignment: 'left'),
        );
        add(
          MakerComponentType.date,
          profile.height * 0.20 + 112,
          32,
          style: detailStyle.copyWith(alignment: 'left'),
        );
      case MakerTemplate.dateFocus:
        add(
          MakerComponentType.date,
          profile.height * 0.29,
          52,
          style: MakerStyle(fontSize: small ? 22 : 34, bold: true),
          format: 'yyyy-MM-dd',
        );
        add(
          MakerComponentType.time,
          profile.height * 0.29 + 66,
          64,
          style: timeStyle.copyWith(
            fontSize: small ? 30 : 44,
            color: 0xFFA1B8CA,
          ),
        );
      case MakerTemplate.compact:
        add(
          MakerComponentType.time,
          profile.height * 0.12,
          52,
          style: timeStyle.copyWith(fontSize: small ? 28 : 40),
        );
        add(
          MakerComponentType.battery,
          profile.height * 0.12 + 58,
          32,
          style: detailStyle,
        );
      case MakerTemplate.blank:
      case MakerTemplate.minimal:
      case MakerTemplate.activity:
      case MakerTemplate.photo:
        break;
    }
    return WatchfaceProject._(
      id: projectId,
      name: name,
      profile: profile,
      createdAt: timestamp,
      updatedAt: timestamp,
      components: components,
      assets: [],
    );
  }

  List<MakerComponent> get sortedComponents {
    final positions = <String, int>{
      for (var i = 0; i < components.length; i++) components[i].id: i,
    };
    return List.unmodifiable(
      [...components]..sort((a, b) {
        final order = a.layer.compareTo(b.layer);
        return order != 0
            ? order
            : positions[a.id]!.compareTo(positions[b.id]!);
      }),
    );
  }

  WatchfaceProject copyWith({
    String? id,
    String? name,
    MakerDeviceProfile? profile,
    List<MakerComponent>? components,
    List<MakerAsset>? assets,
    DateTime? updatedAt,
  }) => WatchfaceProject._(
    id: id ?? this.id,
    name: name ?? this.name,
    profile: profile ?? this.profile,
    createdAt: createdAt,
    updatedAt: (updatedAt ?? DateTime.now()).toUtc(),
    components: components ?? this.components,
    assets: assets ?? this.assets,
  );

  /// Fit the source canvas into a known target, without mutating the source.
  /// Backgrounds fill the target; their normalized photo crop is preserved.
  WatchfaceProject adaptToProfile(MakerDeviceProfile target) {
    final known = MakerDeviceProfiles.byId(target.id);
    if (known == null ||
        known.width != target.width ||
        known.height != target.height) {
      throw const FormatException('请选择受支持的目标画布');
    }
    // Validate even hidden/locked components before transforming any values.
    final source = WatchfaceProject.fromJson(toJson());
    for (final component in source.components) {
      final rect = component.rect;
      if (rect.x < 0 ||
          rect.y < 0 ||
          rect.right > source.profile.width ||
          rect.bottom > source.profile.height) {
        throw const FormatException('原作品组件框超出画布，请先调整位置与尺寸');
      }
    }
    if (known.id == profile.id) return this;
    final scale = min(
      known.width / source.profile.width,
      known.height / source.profile.height,
    );
    final dx = max(0.0, (known.width - source.profile.width * scale) / 2);
    final dy = max(0.0, (known.height - source.profile.height * scale) / 2);
    MakerRect transformRect(MakerRect rect) {
      // Transform paired edges so a valid source boundary stays a boundary.
      // Source bounds were checked above; only arithmetic roundoff is corrected.
      double edge(
        double value,
        double sourceSize,
        double targetSize,
        double offset,
      ) {
        if (value == 0) return offset;
        if (value == sourceSize) return targetSize - offset;
        return offset + value * scale;
      }

      final left = edge(
        rect.x,
        source.profile.width.toDouble(),
        known.width.toDouble(),
        dx,
      );
      final top = edge(
        rect.y,
        source.profile.height.toDouble(),
        known.height.toDouble(),
        dy,
      );
      final right = edge(
        rect.right,
        source.profile.width.toDouble(),
        known.width.toDouble(),
        dx,
      );
      final bottom = edge(
        rect.bottom,
        source.profile.height.toDouble(),
        known.height.toDouble(),
        dy,
      );
      var width = right - left;
      var height = bottom - top;
      if (left + width > known.width) {
        width -= 2 * (left + width - known.width);
      }
      if (top + height > known.height) {
        height -= 2 * (top + height - known.height);
      }
      return MakerRect(x: left, y: top, width: width, height: height);
    }

    final result = source.copyWith(
      profile: known,
      components: [
        for (final component in source.components)
          component.copyWith(
            rect: component.type == MakerComponentType.background
                ? MakerRect(
                    x: 0,
                    y: 0,
                    width: known.width.toDouble(),
                    height: known.height.toDouble(),
                  )
                : transformRect(component.rect),
            style: component.style.copyWith(
              // Photos/backgrounds never render a font. Preserve that unused
              // field so their otherwise valid layout cannot fail font bounds.
              fontSize:
                  component.type == MakerComponentType.background ||
                      component.type == MakerComponentType.image
                  ? component.style.fontSize
                  : component.style.fontSize * scale,
              letterSpacing: component.type == MakerComponentType.text
                  ? component.style.letterSpacing * scale
                  : component.style.letterSpacing,
              // The native numeric gap is one integer pixel value. Quantize
              // once here so a saved adaptation, preview and BIN agree.
              digitSpacing: component.type.isNumeric
                  ? (component.style.digitSpacing * scale).round()
                  : component.style.digitSpacing,
              cornerRadius: component.style.cornerRadius * scale,
            ),
          ),
      ],
    );
    // Reject unrepresentable sizes/fonts rather than silently changing layout.
    return WatchfaceProject.fromJson(result.toJson());
  }

  WatchfaceProject addComponent(MakerComponent component) {
    if (components.length >= 128) throw const FormatException('组件数量已达上限');
    if (components.any((value) => value.id == component.id)) {
      throw const FormatException('组件标识符重复');
    }
    return copyWith(components: [...components, component]);
  }

  WatchfaceProject updateComponent(MakerComponent component) {
    if (!components.any((value) => value.id == component.id)) {
      throw ArgumentError.value(component.id, 'component.id', '组件不存在');
    }
    return copyWith(
      components: [
        for (final value in components)
          value.id == component.id ? component : value,
      ],
    );
  }

  WatchfaceProject removeComponent(String id) => copyWith(
    components: components.where((value) => value.id != id).toList(),
  );
  WatchfaceProject moveLayer(String componentId, int newLayer) {
    final component = components
        .where((value) => value.id == componentId)
        .firstOrNull;
    if (component == null) {
      throw ArgumentError.value(componentId, 'componentId', '组件不存在');
    }
    return updateComponent(component.copyWith(layer: newLayer));
  }

  /// Move one axis relative to the canvas, preserving size and all other data.
  WatchfaceProject alignComponent(
    String componentId, {
    required MakerCanvasAlignment alignment,
  }) {
    final component = _editableForeground(componentId);
    final rect = component.rect;
    if (![rect.x, rect.y, rect.width, rect.height].every((v) => v.isFinite) ||
        rect.width < 0.01 ||
        rect.height < 0.01 ||
        rect.width > profile.width ||
        rect.height > profile.height) {
      throw const FormatException('组件位置或尺寸无效，请先修正位置与尺寸。');
    }
    final maxX = profile.width - rect.width;
    final maxY = profile.height - rect.height;
    final x = switch (alignment) {
      MakerCanvasAlignment.left => 0.0,
      MakerCanvasAlignment.horizontalCenter => maxX / 2,
      MakerCanvasAlignment.right => maxX,
      _ => rect.x,
    };
    final y = switch (alignment) {
      MakerCanvasAlignment.top => 0.0,
      MakerCanvasAlignment.verticalCenter => maxY / 2,
      MakerCanvasAlignment.bottom => maxY,
      _ => rect.y,
    };
    if (x < 0 || x > maxX || y < 0 || y > maxY) {
      throw const FormatException('另一方向超出画布，请先修正位置与尺寸。');
    }
    if (x == rect.x && y == rect.y) return this;
    return updateComponent(
      component.copyWith(
        rect: rect.copyWith(x: x, y: y),
      ),
    );
  }

  /// Shares immutable photo resources and places the copy just above its source.
  WatchfaceProject duplicateComponent(String componentId, {String? newId}) {
    final source = _editableForeground(componentId);
    if (components.length >= 128) {
      throw const FormatException('组件数量已达上限');
    }
    final id = _id(newId ?? newMakerId(), 'component.id');
    if (components.any((component) => component.id == id)) {
      throw const FormatException('组件标识符重复');
    }
    final rect = source.rect;
    final duplicate = source.copyWith(
      id: id,
      rect: rect.copyWith(
        x: (rect.x + 8).clamp(0, max(0, profile.width - rect.width)).toDouble(),
        y: (rect.y + 8)
            .clamp(0, max(0, profile.height - rect.height))
            .toDouble(),
      ),
    );
    final foreground = sortedComponents
        .where((component) => component.type != MakerComponentType.background)
        .toList();
    final index = foreground.indexWhere(
      (component) => component.id == source.id,
    );
    foreground.insert(index + 1, duplicate);
    // Keep the appended copy discoverable without depending on its z position.
    return copyWith(components: [...components, duplicate])
        ._withForegroundOrder(foreground);
  }

  /// [index] counts foreground components from bottom to top, excluding backgrounds.
  WatchfaceProject reorderComponent(String componentId, {required int index}) {
    final component = _editableForeground(componentId);
    final foreground = sortedComponents
        .where((value) => value.type != MakerComponentType.background)
        .toList();
    if (index < 0 || index >= foreground.length) {
      throw RangeError.index(index, foreground, 'index');
    }
    final current = foreground.indexWhere((value) => value.id == componentId);
    if (current == index) return this;
    foreground.removeAt(current);
    foreground.insert(index, component);
    return _withForegroundOrder(foreground);
  }

  MakerComponent _editableForeground(String componentId) {
    final component = components
        .where((value) => value.id == componentId)
        .firstOrNull;
    if (component == null) {
      throw ArgumentError.value(componentId, 'componentId', '组件不存在');
    }
    if (component.type == MakerComponentType.background) {
      throw const FormatException('背景不能复制、对齐或调整层级');
    }
    if (component.locked) {
      throw const FormatException('组件已锁定，请先解锁');
    }
    return component;
  }

  WatchfaceProject _withForegroundOrder(List<MakerComponent> foreground) {
    final layers = <String, int>{
      for (var i = 0; i < foreground.length; i++) foreground[i].id: i,
    };
    return copyWith(
      components: [
        for (final component in components)
          component.copyWith(
            layer: component.type == MakerComponentType.background
                ? -1
                : layers[component.id]!,
          ),
      ],
    );
  }

  Map<String, Object?> toJson() => {
    'format': 'watchface-maker',
    'schemaVersion': schemaVersion,
    'id': id,
    'name': name,
    'profile': profile.toJson(),
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'components': components.map((component) => component.toJson()).toList(),
    'assets': assets.map((asset) => asset.toJson()).toList(),
  };

  factory WatchfaceProject.fromJson(Map<String, dynamic> json) {
    if (json['format'] != 'watchface-maker') {
      throw const FormatException('不是 Watchface Maker 工程');
    }
    if (json['schemaVersion'] is! int ||
        !const [1, currentSchemaVersion].contains(json['schemaVersion'])) {
      throw const FormatException('不支持的工程版本，请更新应用');
    }
    final components = _array(json['components'], 'components', 128)
        .map((value) => MakerComponent.fromJson(_object(value, 'component')))
        .toList();
    final assets = _array(
      json['assets'],
      'assets',
      64,
    ).map((value) => MakerAsset.fromJson(_object(value, 'asset'))).toList();
    if (components.map((value) => value.id).toSet().length !=
            components.length ||
        assets.map((value) => value.id).toSet().length != assets.length ||
        assets.map((value) => value.path).toSet().length != assets.length) {
      throw const FormatException('组件或图片标识符/路径重复');
    }
    final assetsById = {for (final asset in assets) asset.id: asset};
    for (final component in components) {
      component.digitImages?.validateAssets(assetsById);
      component.unitImage?.validateAssets(assetsById);
    }
    return WatchfaceProject._(
      id: _id(json['id'], 'project.id'),
      name: _string(json['name'], 'project.name', max: 100),
      profile: MakerDeviceProfile.fromJson(_object(json['profile'], 'profile')),
      createdAt: _date(json['createdAt'], 'createdAt'),
      updatedAt: _date(json['updatedAt'], 'updatedAt'),
      components: components,
      assets: assets,
    );
  }
}
