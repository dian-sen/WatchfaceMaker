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
    }) {
      var component = MakerComponent.create(
        type: type,
        profile: profile,
        layer: components.length,
      );
      if (type != MakerComponentType.background) {
        component = component.copyWith(
          rect: component.rect.copyWith(y: y, height: height),
        );
      }
      if (style != null) component = component.copyWith(style: style);
      components.add(component);
    }

    add(MakerComponentType.background, 0, profile.height.toDouble());
    if (template != MakerTemplate.blank) {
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
