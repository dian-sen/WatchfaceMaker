import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_export_service.dart';
import 'package:oronbox/src/features/maker/compiler/maker_export_capability.dart';
import 'package:oronbox/src/features/maker/compiler/maker_project_scene_adapter.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_renderer.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';
import 'package:oronbox/src/features/maker/presentation/maker_preview_data.dart';

const _sample = MakerPreviewData(
  hour: 13,
  minute: 24,
  second: 42,
  battery: 73,
  steps: 81234,
  year: 2026,
  month: 12,
  day: 2,
);
const _changedSample = MakerPreviewData(
  hour: 23,
  minute: 59,
  second: 47,
  battery: 3,
  steps: 123456,
  year: 2028,
  month: 2,
  day: 29,
);

Map<String, Object?> _content(WatchfaceProject value) => value.toJson()
  ..remove('id')
  ..remove('name')
  ..remove('updatedAt');

Map<String, Object?> _withoutUpdatedAt(WatchfaceProject value) =>
    value.toJson()..remove('updatedAt');

Map<String, dynamic> _jsonCopy(Map<String, Object?> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

MakerComponent _component(WatchfaceProject value, String id) =>
    value.components.firstWhere((component) => component.id == id);

String _repeat(String value, int count) => List.filled(count, value).join();

Uint8List _photoPng(int seed) {
  final photo = image.Image(width: 48, height: 64, numChannels: 4);
  for (var y = 0; y < photo.height; y++) {
    for (var x = 0; x < photo.width; x++) {
      photo.setPixelRgba(
        x,
        y,
        (x * 5 + seed * 31) % 256,
        (y * 4 + seed * 47) % 256,
        ((x + y) * 2 + seed * 59) % 256,
        255,
      );
    }
  }
  return Uint8List.fromList(image.encodePng(photo));
}

MakerAsset _modelAsset(String id, int seed) {
  final bytes = _photoPng(seed);
  final hash = crypto.sha256.convert(bytes).toString();
  return MakerAsset(
    id: id,
    path: 'assets/$hash.png',
    mimeType: 'image/png',
    bytes: bytes.length,
    sha256: hash,
    width: 48,
    height: 64,
  );
}

/// Every type, unsorted layers, hidden/locked layers, two backgrounds and
/// non-default styles/crops are intentional. Compiler fixtures are separate.
WatchfaceProject _richProject(
  MakerDeviceProfile profile, {
  String id = 'source-project',
  String name = '适配回归作品',
  List<MakerAsset>? assets,
}) {
  final declared =
      assets ?? [_modelAsset('asset-one', 1), _modelAsset('asset-two', 2)];
  final width = profile.width.toDouble(), height = profile.height.toDouble();
  MakerRect rect(double x, double y, double w, double h) => MakerRect(
    x: x * width,
    y: y * height,
    width: w * width,
    height: h * height,
  );
  const style = MakerStyle(
    color: 0xFF99AA11,
    backgroundColor: 0x80445566,
    fontSize: 23.75,
    fontFamily: 'monospace',
    bold: true,
    opacity: .73,
    alignment: 'right',
    cornerRadius: 7.25,
  );
  return WatchfaceProject.create(
    profile: profile,
    template: MakerTemplate.blank,
    id: id,
    name: name,
    now: DateTime.utc(2021, 2, 3, 4, 5, 6),
  ).copyWith(
    updatedAt: DateTime.utc(2022, 3, 4),
    assets: declared,
    components: [
      MakerComponent(
        id: 'background',
        type: MakerComponentType.background,
        rect: rect(0, 0, 1, 1),
        style: style.copyWith(fontSize: 29.5, opacity: 1),
        layer: -11,
        locked: true,
        assetId: declared.first.id,
        crop: const MakerImageCrop(zoom: 1.4, x: .13, y: .87),
      ),
      MakerComponent(
        id: 'caption',
        type: MakerComponentType.text,
        rect: rect(.11, .63, .63, .14),
        style: style,
        layer: 7,
        text: '已保存的文字 🚀',
        format: 'literal-format',
      ),
      MakerComponent(
        id: 'photo',
        type: MakerComponentType.image,
        rect: rect(.09, .17, .63, .35),
        style: style.copyWith(fontFamily: 'serif', alignment: 'left'),
        layer: 18,
        visible: false,
        locked: true,
        assetId: declared[1].id,
        crop: const MakerImageCrop(zoom: 2.35, x: .17, y: .82),
      ),
      MakerComponent(
        id: 'time',
        type: MakerComponentType.time,
        rect: rect(.10, .12, .70, .11),
        style: style.copyWith(fontSize: 38.25, fontFamily: 'sans'),
        layer: 3,
        locked: true,
        format: 'hh:mm:ss',
      ),
      MakerComponent(
        id: 'date',
        type: MakerComponentType.date,
        rect: rect(.07, .77, .75, .08),
        style: style.copyWith(alignment: 'center', bold: false),
        layer: 5,
        visible: false,
        format: 'yyyy-MM-dd',
      ),
      MakerComponent(
        id: 'battery',
        type: MakerComponentType.battery,
        rect: rect(.10, .87, .27, .07),
        style: style.copyWith(fontSize: 19.5),
        layer: 12,
      ),
      MakerComponent(
        id: 'steps',
        type: MakerComponentType.steps,
        rect: rect(.43, .87, .46, .07),
        style: style.copyWith(fontSize: 18.25, opacity: .41),
        layer: -2,
        locked: true,
      ),
      MakerComponent(
        id: 'seconds',
        type: MakerComponentType.seconds,
        rect: rect(.82, .02, .13, .08),
        style: style.copyWith(fontSize: 17.25),
        layer: 23,
        visible: false,
        locked: true,
      ),
      MakerComponent(
        id: 'hidden-background',
        type: MakerComponentType.background,
        rect: rect(.21, .29, .53, .37),
        style: style.copyWith(fontSize: 16.25),
        layer: -20,
        visible: false,
        locked: true,
        assetId: declared[1].id,
        crop: const MakerImageCrop(zoom: 3.5, x: .91, y: .08),
      ),
    ],
  );
}

void _expectTransform(
  WatchfaceProject source,
  MakerDeviceProfile target,
  WatchfaceProject adapted,
) {
  expect(adapted.profile.toJson(), target.toJson());
  expect(adapted.createdAt, source.createdAt);
  expect(
    adapted.assets.map((a) => a.toJson()).toList(),
    source.assets.map((a) => a.toJson()).toList(),
  );
  expect(
    adapted.components.map((c) => c.id).toList(),
    source.components.map((c) => c.id).toList(),
  );
  if (source.profile.id == target.id) {
    expect(_content(adapted), _content(source));
    return;
  }
  // Independent mathematical fit, not a copy of production edge corrections.
  final scale = math.min(
    target.width / source.profile.width,
    target.height / source.profile.height,
  );
  final dx = math.max(0.0, (target.width - source.profile.width * scale) / 2);
  final dy = math.max(0.0, (target.height - source.profile.height * scale) / 2);
  for (var index = 0; index < source.components.length; index++) {
    final before = source.components[index], after = adapted.components[index];
    final expectedFields = _jsonCopy(before.toJson())..remove('rect');
    final actualFields = _jsonCopy(after.toJson())..remove('rect');
    (expectedFields['style'] as Map<String, dynamic>)
      ..remove('fontSize')
      ..remove('cornerRadius');
    (actualFields['style'] as Map<String, dynamic>)
      ..remove('fontSize')
      ..remove('cornerRadius');
    expect(actualFields, expectedFields, reason: before.id);
    expect(after.crop.toJson(), before.crop.toJson(), reason: before.id);
    final imageLike =
        before.type == MakerComponentType.background ||
        before.type == MakerComponentType.image;
    expect(
      after.style.fontSize,
      closeTo(before.style.fontSize * (imageLike ? 1 : scale), 1e-9),
    );
    expect(
      after.style.cornerRadius,
      closeTo(before.style.cornerRadius * scale, 1e-9),
    );
    final rect = after.rect;
    if (before.type == MakerComponentType.background) {
      expect(rect.toJson(), {
        'x': 0.0,
        'y': 0.0,
        'width': target.width.toDouble(),
        'height': target.height.toDouble(),
      }, reason: before.id);
    } else {
      expect(rect.x, closeTo(dx + before.rect.x * scale, 1e-9));
      expect(rect.y, closeTo(dy + before.rect.y * scale, 1e-9));
      expect(rect.width, closeTo(before.rect.width * scale, 1e-8));
      expect(rect.height, closeTo(before.rect.height * scale, 1e-8));
      expect(rect.right, closeTo(dx + before.rect.right * scale, 1e-8));
      expect(rect.bottom, closeTo(dy + before.rect.bottom * scale, 1e-8));
    }
    // Exact gates: epsilon is allowed only in mathematical comparisons above.
    expect(rect.x, greaterThanOrEqualTo(0), reason: before.id);
    expect(rect.y, greaterThanOrEqualTo(0), reason: before.id);
    expect(rect.right, lessThanOrEqualTo(target.width), reason: before.id);
    expect(rect.bottom, lessThanOrEqualTo(target.height), reason: before.id);
    expect(rect.width, greaterThanOrEqualTo(.01));
    expect(rect.height, greaterThanOrEqualTo(.01));
  }
  expect(
    WatchfaceProject.fromJson(_jsonCopy(adapted.toJson())).toJson(),
    adapted.toJson(),
  );
}

/// Public factories reject mismatched known dimensions before adaptation.
/// This test-only implementation reaches adaptToProfile's own guard.
class _ReportedProfile implements MakerDeviceProfile {
  const _ReportedProfile(this.id, this.width, this.height);
  @override
  final String id;
  @override
  final int width;
  @override
  final int height;
  @override
  String get name => 'Invalid reported canvas';
  @override
  bool get isKnown => MakerDeviceProfiles.byId(id) != null;
  @override
  MakerExportCapability get binExportCapability =>
      MakerExportCapability.unavailable;
  @override
  String get binExportReason => 'Test-only invalid dimensions';
  @override
  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'width': width,
    'height': height,
  };
}

File _assetFile(Directory root, WatchfaceProject project, MakerAsset asset) =>
    File('${root.path}/${project.id}/${asset.path}');

Future<Map<String, String>> _diskSnapshot(Directory directory) async {
  final result = <String, String>{};
  await for (final entity in directory.list(
    recursive: true,
    followLinks: false,
  )) {
    if (entity is File) {
      result[entity.path.substring(directory.path.length + 1)] = base64Encode(
        await entity.readAsBytes(),
      );
    }
  }
  return result;
}

Future<Set<String>> _directoryNames(Directory root) async => {
  await for (final entity in root.list(followLinks: false))
    if (entity is Directory)
      entity.uri.pathSegments.where((part) => part.isNotEmpty).last,
};

Future<Map<String, Uint8List>> _assetBytes(
  MakerProjectRepository repository,
  WatchfaceProject project,
) async => {
  for (final asset in project.assets)
    asset.id: (await repository.readAsset(project, asset.id))!,
};

Future<void> _expectAssets(
  Directory root,
  MakerProjectRepository repository,
  WatchfaceProject project,
  Map<String, Uint8List> expected,
) async {
  expect(
    await FileSystemEntity.type(
      '${root.path}/${project.id}',
      followLinks: false,
    ),
    FileSystemEntityType.directory,
  );
  for (final asset in project.assets) {
    final file = _assetFile(root, project, asset);
    expect(asset.path, 'assets/${asset.sha256}.png');
    expect(
      await FileSystemEntity.type(file.path, followLinks: false),
      FileSystemEntityType.file,
    );
    expect(await file.readAsBytes(), orderedEquals(expected[asset.id]!));
    expect(
      await repository.readAsset(project, asset.id),
      orderedEquals(expected[asset.id]!),
    );
    expect(crypto.sha256.convert(expected[asset.id]!).toString(), asset.sha256);
    final decoded = image.decodePng(expected[asset.id]!);
    expect(decoded, isNotNull);
    expect((decoded!.width, decoded.height), (asset.width, asset.height));
  }
}

Future<WatchfaceProject> _savedRichProject(
  MakerProjectRepository repository, {
  MakerDeviceProfile profile = MakerDeviceProfiles.band9Pro,
  String id = 'source-project',
  String name = '适配回归作品',
}) async {
  var value = WatchfaceProject.create(
    profile: profile,
    template: MakerTemplate.blank,
    id: id,
    name: name,
    now: DateTime.utc(2021, 2, 3, 4, 5, 6),
  );
  // The third real PNG is unreferenced but must also be copied and verified.
  for (var seed = 1; seed <= 3; seed++) {
    value = await repository.addImage(value, _photoPng(seed));
  }
  value = _richProject(profile, id: id, name: name, assets: value.assets);
  await repository.save(value);
  return value;
}

Future<void> _expectNoCopyOnFailure(
  Directory root,
  Future<WatchfaceProject> Function() action,
) async {
  final before = await _diskSnapshot(root);
  final names = await _directoryNames(root);
  await expectLater(action(), throwsA(isA<FormatException>()));
  expect(await _directoryNames(root), names);
  expect(await _diskSnapshot(root), before);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);
  late Directory root;
  late MakerProjectRepository repository;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('maker-project-adaptation-');
    repository = MakerProjectRepository(rootDirectory: root);
  });
  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  group('adaptToProfile model', () {
    for (final sourceProfile in MakerDeviceProfiles.all) {
      for (final target in MakerDeviceProfiles.all) {
        test(
          '${sourceProfile.id} -> ${target.id} preserves complete fit data',
          () {
            final source = _richProject(sourceProfile);
            final before = _jsonCopy(source.toJson());
            final adapted = source.adaptToProfile(target);
            if (sourceProfile.id == target.id) {
              expect(identical(adapted, source), isTrue);
              expect(adapted.toJson(), before);
            } else {
              expect(identical(adapted, source), isFalse);
              expect(adapted.id, source.id);
              expect(adapted.name, source.name);
              _expectTransform(source, target, adapted);
            }
            expect(source.toJson(), before);
          },
        );
      }
    }

    for (final target in MakerDeviceProfiles.all) {
      test(
        'fractional four-edge rectangles stay strictly inside ${target.id}',
        () {
          var source = WatchfaceProject.create(
            profile: MakerDeviceProfiles.band8Pro,
            template: MakerTemplate.blank,
            id: 'fractional-source',
            now: DateTime.utc(2021),
          );
          const cases = <String, MakerRect>{
            'left': MakerRect(x: 0, y: 19.91, width: 67.37, height: 119.91),
            // Original right-edge roundoff reproducer: .09 + 335.91 == 336.
            'right': MakerRect(
              x: .09,
              y: 23.75,
              width: 335.91,
              height: 102.125,
            ),
            'top': MakerRect(x: 21.09, y: 0, width: 113.71, height: 51.19),
            'bottom': MakerRect(
              x: 37.53,
              y: .09,
              width: 125.19,
              height: 479.91,
            ),
            'corner': MakerRect(x: .09, y: .09, width: 335.91, height: 479.91),
          };
          source = source.copyWith(
            components: [
              source.components.single,
              for (final entry in cases.entries)
                MakerComponent(
                  id: entry.key,
                  type: MakerComponentType.text,
                  rect: entry.value,
                  style: const MakerStyle(fontSize: 24),
                  text: 'I',
                ),
            ],
          );
          final before = _jsonCopy(source.toJson());
          final adapted = source.adaptToProfile(target);
          _expectTransform(source, target, adapted);
          for (final component in adapted.components) {
            final rect = component.rect;
            expect(rect.x, greaterThanOrEqualTo(0));
            expect(rect.y, greaterThanOrEqualTo(0));
            expect(rect.right, lessThanOrEqualTo(target.width));
            expect(rect.bottom, lessThanOrEqualTo(target.height));
            final pixels = MakerProjectSceneAdapter.pixelBounds(rect);
            expect(pixels.x, greaterThanOrEqualTo(0));
            expect(pixels.y, greaterThanOrEqualTo(0));
            expect(pixels.x + pixels.width, lessThanOrEqualTo(target.width));
            expect(pixels.y + pixels.height, lessThanOrEqualTo(target.height));
          }
          expect(source.toJson(), before);
        },
      );
    }

    test('custom 100x116 to 336x480 has nonnegative roundoff offsets', () {
      final profile = MakerDeviceProfile.custom(
        id: 'custom-100x116',
        name: 'Custom',
        width: 100,
        height: 116,
      );
      final source = _richProject(profile).addComponent(
        const MakerComponent(
          id: 'full-custom',
          type: MakerComponentType.image,
          rect: MakerRect(x: 0, y: 0, width: 100, height: 116),
          style: MakerStyle(fontSize: 24, cornerRadius: 7),
          crop: MakerImageCrop(zoom: 2, x: .3, y: .9),
        ),
      );
      final before = _jsonCopy(source.toJson());
      final adapted = source.adaptToProfile(MakerDeviceProfiles.band8Pro);
      _expectTransform(source, MakerDeviceProfiles.band8Pro, adapted);
      final rect = _component(adapted, 'full-custom').rect;
      expect(rect.x, 0);
      expect(rect.y, greaterThanOrEqualTo(0));
      expect(rect.y, closeTo(45.12, 1e-9));
      expect(rect.right, lessThanOrEqualTo(336));
      expect(rect.bottom, lessThanOrEqualTo(480));
      expect(source.toJson(), before);
    });

    for (final type in [
      MakerComponentType.background,
      MakerComponentType.image,
    ]) {
      for (final low in [true, false]) {
        test('unused ${type.name} font ${low ? 1 : 512} is preserved', () {
          final profile = low
              ? MakerDeviceProfiles.band8Pro
              : MakerDeviceProfiles.band8;
          var source = WatchfaceProject.create(
            profile: profile,
            template: MakerTemplate.blank,
          );
          final layer = MakerComponent(
            id: 'unused-font',
            type: type,
            rect: MakerRect(
              x: 0,
              y: 0,
              width: profile.width.toDouble(),
              height: profile.height.toDouble(),
            ),
            style: MakerStyle(fontSize: low ? 1 : 512),
            locked: true,
          );
          source = type == MakerComponentType.background
              ? source.copyWith(components: [layer])
              : source.addComponent(layer);
          final before = _jsonCopy(source.toJson());
          final adapted = source.adaptToProfile(MakerDeviceProfiles.band10);
          _expectTransform(source, MakerDeviceProfiles.band10, adapted);
          expect(
            _component(adapted, 'unused-font').style.fontSize,
            low ? 1 : 512,
          );
          expect(source.toJson(), before);
        });
      }
    }

    test('custom 10x10 photo canvas preserves unused fonts instead of false overflow', () {
      final profile = MakerDeviceProfile.custom(
        id: 'custom-10x10',
        name: 'Small photo',
        width: 10,
        height: 10,
      );
      final source =
          WatchfaceProject.create(
            profile: profile,
            template: MakerTemplate.blank,
          ).addComponent(
            const MakerComponent(
              id: 'photo',
              type: MakerComponentType.image,
              rect: MakerRect(x: 0, y: 0, width: 10, height: 10),
              style: MakerStyle(fontSize: 512),
              crop: MakerImageCrop(zoom: 2.25, x: .1, y: .9),
            ),
          );
      final before = _jsonCopy(source.toJson());
      final adapted = source.adaptToProfile(MakerDeviceProfiles.band9Pro);
      _expectTransform(source, MakerDeviceProfiles.band9Pro, adapted);
      expect(_component(adapted, 'photo').style.fontSize, 512);
      expect(_component(adapted, 'photo').rect.toJson(), {
        'x': 0.0,
        'y': 72.0,
        'width': 336.0,
        'height': 336.0,
      });
      expect(source.toJson(), before);
    });

    test('unknown target canvas is rejected without mutating source', () {
      final source = _richProject(MakerDeviceProfiles.band9Pro);
      final before = _jsonCopy(source.toJson());
      final target = MakerDeviceProfile.custom(
        id: 'unsupported-target',
        name: 'Unknown',
        width: 336,
        height: 480,
      );
      expect(
        () => source.adaptToProfile(target),
        throwsA(isA<FormatException>()),
      );
      expect(source.toJson(), before);
    });

    test('known ID dimension mismatch is rejected at both boundaries', () {
      final source = _richProject(MakerDeviceProfiles.band9Pro);
      final before = _jsonCopy(source.toJson());
      expect(
        () => source.adaptToProfile(const _ReportedProfile('band10', 213, 520)),
        throwsA(isA<FormatException>()),
      );
      final serialized = _jsonCopy(MakerDeviceProfiles.band10.toJson())
        ..['height'] = 519;
      expect(
        () => MakerDeviceProfile.fromJson(serialized),
        throwsA(isA<FormatException>()),
      );
      expect(source.toJson(), before);
    });

    final unrepresentable =
        <
          ({
            String label,
            MakerDeviceProfile source,
            MakerDeviceProfile target,
            MakerRect rect,
            MakerStyle style,
          })
        >[
          (
            label: 'text font below minimum',
            source: MakerDeviceProfiles.band8Pro,
            target: MakerDeviceProfiles.band8,
            rect: const MakerRect(x: 10, y: 20, width: 40, height: 40),
            style: const MakerStyle(fontSize: 1),
          ),
          (
            label: 'text font above maximum',
            source: MakerDeviceProfiles.band8,
            target: MakerDeviceProfiles.band10,
            rect: const MakerRect(x: 10, y: 20, width: 40, height: 40),
            style: const MakerStyle(fontSize: 512),
          ),
          (
            label: 'width below minimum',
            source: MakerDeviceProfiles.band8Pro,
            target: MakerDeviceProfiles.band8,
            rect: const MakerRect(x: 10, y: 20, width: .01, height: 40),
            style: const MakerStyle(fontSize: 24),
          ),
          (
            label: 'height below minimum',
            source: MakerDeviceProfiles.band8Pro,
            target: MakerDeviceProfiles.band8,
            rect: const MakerRect(x: 10, y: 20, width: 40, height: .01),
            style: const MakerStyle(fontSize: 24),
          ),
          (
            label: 'radius above maximum',
            source: MakerDeviceProfiles.band8,
            target: MakerDeviceProfiles.band10,
            rect: const MakerRect(x: 10, y: 20, width: 40, height: 40),
            style: const MakerStyle(fontSize: 24, cornerRadius: 4096),
          ),
        ];
    for (final value in unrepresentable) {
      test('rejects scaled ${value.label} instead of clamping', () {
        final source =
            WatchfaceProject.create(
              profile: value.source,
              template: MakerTemplate.blank,
            ).addComponent(
              MakerComponent(
                id: 'unrepresentable',
                type: MakerComponentType.text,
                rect: value.rect,
                style: value.style,
                text: 'I',
              ),
            );
        final before = _jsonCopy(source.toJson());
        expect(WatchfaceProject.fromJson(before).toJson(), source.toJson());
        expect(
          () => source.adaptToProfile(value.target),
          throwsA(isA<FormatException>()),
        );
        expect(source.toJson(), before);
      });
    }

    for (final type in [
      MakerComponentType.text,
      MakerComponentType.background,
    ]) {
      for (final hidden in [false, true]) {
        for (final edge in ['left', 'right', 'top', 'bottom']) {
          test('rejects original $edge OOB ${type.name}, hidden=$hidden', () {
            // Use the letterboxed axis, where a target could hide a source error.
            final horizontal = edge == 'left' || edge == 'right';
            final profile = horizontal
                ? MakerDeviceProfiles.band10
                : MakerDeviceProfiles.band8Pro;
            final target = horizontal
                ? MakerDeviceProfiles.band9Pro
                : MakerDeviceProfiles.band10;
            var source = WatchfaceProject.create(
              profile: profile,
              template: MakerTemplate.blank,
            );
            final rect = switch (edge) {
              'left' => const MakerRect(x: -.125, y: 20, width: 40, height: 40),
              'right' => MakerRect(
                x: profile.width - 39.875,
                y: 20,
                width: 40,
                height: 40,
              ),
              'top' => const MakerRect(x: 20, y: -.125, width: 40, height: 40),
              _ => MakerRect(
                x: 20,
                y: profile.height - 39.875,
                width: 40,
                height: 40,
              ),
            };
            final bad = MakerComponent(
              id: 'bad-source',
              type: type,
              rect: rect,
              style: const MakerStyle(fontSize: 24),
              text: type == MakerComponentType.text ? 'I' : '',
              visible: !hidden,
              locked: hidden,
            );
            source = type == MakerComponentType.background
                ? source.copyWith(components: [bad])
                : source.addComponent(bad);
            final before = _jsonCopy(source.toJson());
            final rejection = throwsA(
              isA<FormatException>().having(
                (error) => error.message,
                'message',
                contains('原作品组件框超出画布'),
              ),
            );
            expect(() => source.adaptToProfile(target), rejection);
            // Same-profile optimization must not bypass source validation.
            expect(() => source.adaptToProfile(profile), rejection);
            expect(source.toJson(), before);
          });
        }
      }
    }

    for (final target in [
      MakerDeviceProfiles.band8,
      MakerDeviceProfiles.band9,
      MakerDeviceProfiles.band11,
    ]) {
      test('${target.id} remains preview-only after adaptation', () async {
        final source = WatchfaceProject.create(
          profile: MakerDeviceProfiles.band9Pro,
          template: MakerTemplate.minimal,
        );
        final adapted = source.adaptToProfile(target);
        expect(
          adapted.profile.binExportCapability,
          MakerExportCapability.unavailable,
        );
        expect(MakerBinTarget.byId(target.id).canExport, isFalse);
        final status = MakerExperimentalExportStatus.inspect(
          adapted,
          loadedImageIds: const {},
        );
        expect(status.deviceInstallAvailable, isFalse);
        await expectLater(
          MakerBinExportService.build(
            adapted,
            targetId: target.id,
            images: const {},
          ),
          throwsA(isA<FormatException>()),
        );
        expect(MakerBinTarget.byId(target.id).canExport, isFalse);
      });
    }
  });

  group('duplicateForProfile repository', () {
    test(
      'reloads latest saved content and leaves the complete source untouched',
      () async {
        final stale = await _savedRichProject(repository);
        final latest = stale
            .updateComponent(
              _component(
                stale,
                'caption',
              ).copyWith(text: '磁盘上的最新文字', locked: true),
            )
            .copyWith(name: '磁盘最新作品', updatedAt: DateTime.utc(2023, 4, 5));
        final other = MakerProjectRepository(rootDirectory: root);
        await other.save(latest);
        final originalFiles = await _diskSnapshot(
          Directory('${root.path}/${latest.id}'),
        );
        final assets = await _assetBytes(repository, latest);
        final copy = await repository.duplicateForProfile(
          stale.id,
          profile: MakerDeviceProfiles.band10,
        );
        expect(copy.id, isNot(latest.id));
        expect(isSafeMakerId(copy.id), isTrue);
        expect(RegExp(r'^[a-f0-9]{32}$').hasMatch(copy.id), isTrue);
        expect(copy.name, '${latest.name} 适配版');
        expect(copy.createdAt, latest.createdAt);
        expect(copy.updatedAt.isAfter(latest.updatedAt), isTrue);
        _expectTransform(latest, MakerDeviceProfiles.band10, copy);
        await _expectAssets(root, repository, copy, assets);
        expect((await other.load(copy.id))!.toJson(), copy.toJson());
        expect((await repository.load(latest.id))!.toJson(), latest.toJson());
        expect(
          await _diskSnapshot(Directory('${root.path}/${latest.id}')),
          originalFiles,
        );
        expect(await _directoryNames(root), {latest.id, copy.id});
      },
    );

    test(
      'queued cross-instance copy reloads after a preceding saved change',
      () async {
        final source = await _savedRichProject(repository);
        final other = MakerProjectRepository(rootDirectory: root);
        await other.load(source.id); // Warm both roots before FIFO scheduling.
        final latest = source
            .updateComponent(
              _component(source, 'caption').copyWith(text: '排队保存先完成'),
            )
            .copyWith(name: '排队保存版本');
        final save = other.save(latest);
        final adaptation = repository.duplicateForProfile(
          source.id,
          profile: MakerDeviceProfiles.band8Pro,
        );
        await save;
        final copy = await adaptation;
        _expectTransform(latest, MakerDeviceProfiles.band8Pro, copy);
        expect(copy.name, '${latest.name} 适配版');
        expect((await repository.load(source.id))!.toJson(), latest.toJson());
      },
    );

    test(
      'expectedSource ignores updatedAt only without rewriting source',
      () async {
        final source = await _savedRichProject(repository);
        final timestampOnly = source.copyWith(
          updatedAt: DateTime.utc(2024, 5, 6),
        );
        await MakerProjectRepository(rootDirectory: root).save(timestampOnly);
        final before = await _diskSnapshot(
          Directory('${root.path}/${source.id}'),
        );
        final copy = await repository.duplicateForProfile(
          source.id,
          profile: MakerDeviceProfiles.band10,
          expectedSource: source,
        );
        _expectTransform(timestampOnly, MakerDeviceProfiles.band10, copy);
        expect(
          await _diskSnapshot(Directory('${root.path}/${source.id}')),
          before,
        );
        expect(
          (await repository.load(source.id))!.updatedAt,
          timestampOnly.updatedAt,
        );
      },
    );

    test(
      'expectedSource rejects a real content change saved after preview',
      () async {
        final source = await _savedRichProject(repository);
        final changed = source.updateComponent(
          _component(
            source,
            'photo',
          ).copyWith(crop: const MakerImageCrop(zoom: 3.25, x: .8, y: .1)),
        );
        await MakerProjectRepository(rootDirectory: root).save(changed);
        await _expectNoCopyOnFailure(
          root,
          () => repository.duplicateForProfile(
            source.id,
            profile: MakerDeviceProfiles.band10,
            expectedSource: source,
          ),
        );
        final accepted = await repository.duplicateForProfile(
          source.id,
          profile: MakerDeviceProfiles.band10,
          expectedSource: changed,
        );
        _expectTransform(changed, MakerDeviceProfiles.band10, accepted);
      },
    );

    final expectedChanges =
        <({String label, WatchfaceProject Function(WatchfaceProject) change})>[
          (label: 'id', change: (p) => p.copyWith(id: 'different-id')),
          (label: 'name', change: (p) => p.copyWith(name: 'different-name')),
          (
            label: 'profile',
            change: (p) => p.copyWith(profile: MakerDeviceProfiles.band8Pro),
          ),
          (
            label: 'components',
            change: (p) => p.updateComponent(
              _component(p, 'caption').copyWith(text: 'different text'),
            ),
          ),
          (
            label: 'assets',
            change: (p) {
              final asset = _jsonCopy(p.assets.first.toJson())..['width'] = 49;
              return p.copyWith(
                assets: [MakerAsset.fromJson(asset), ...p.assets.skip(1)],
              );
            },
          ),
          (
            label: 'createdAt',
            change: (p) {
              final json = _jsonCopy(p.toJson())
                ..['createdAt'] = DateTime.utc(2020).toIso8601String();
              return WatchfaceProject.fromJson(json);
            },
          ),
        ];
    for (final value in expectedChanges) {
      test('expectedSource rejects differing ${value.label}', () async {
        final source = await _savedRichProject(repository);
        await _expectNoCopyOnFailure(
          root,
          () => repository.duplicateForProfile(
            source.id,
            profile: MakerDeviceProfiles.band10,
            expectedSource: value.change(source),
          ),
        );
      });
    }

    test(
      'same-profile copy is rejected without any project or asset directory',
      () async {
        final source = await _savedRichProject(repository);
        await _expectNoCopyOnFailure(
          root,
          () => repository.duplicateForProfile(
            source.id,
            profile: source.profile,
            expectedSource: source,
          ),
        );
      },
    );

    test(
      'missing saved source is rejected without creating anything',
      () async {
        await repository
            .listProjects(); // Include normal root/lock setup in snapshot.
        await _expectNoCopyOnFailure(
          root,
          () => repository.duplicateForProfile(
            'missing-source',
            profile: MakerDeviceProfiles.band10,
          ),
        );
      },
    );

    test('unsafe source identifiers never escape private storage', () async {
      await repository.listProjects();
      for (final id in ['../escape', 'nested/source', r'C:\outside']) {
        await _expectNoCopyOnFailure(
          root,
          () => repository.duplicateForProfile(
            id,
            profile: MakerDeviceProfiles.band10,
          ),
        );
      }
    });

    test(
      'PNG bytes are physically independent and deletion is isolated both ways',
      () async {
        final source = await _savedRichProject(repository);
        final assets = await _assetBytes(repository, source);
        final sourceFiles = await _diskSnapshot(
          Directory('${root.path}/${source.id}'),
        );
        final copy = await repository.duplicateForProfile(
          source.id,
          profile: MakerDeviceProfiles.band10,
        );
        _expectTransform(source, MakerDeviceProfiles.band10, copy);
        await _expectAssets(root, repository, source, assets);
        await _expectAssets(root, repository, copy, assets);
        for (final asset in source.assets) {
          expect(
            _assetFile(root, source, asset).absolute.path,
            isNot(_assetFile(root, copy, asset).absolute.path),
          );
        }
        // A copy cannot share a source inode/hard link: direct writes are isolated.
        await _assetFile(
          root,
          copy,
          copy.assets.first,
        ).writeAsBytes(_photoPng(7));
        expect(
          await repository.readAsset(source, source.assets.first.id),
          orderedEquals(assets[source.assets.first.id]!),
        );
        await _assetFile(
          root,
          copy,
          copy.assets.first,
        ).writeAsBytes(assets[copy.assets.first.id]!);
        final edited = copy.updateComponent(
          _component(copy, 'caption').copyWith(text: '只修改适配副本'),
        );
        await repository.save(edited);
        expect(
          await _diskSnapshot(Directory('${root.path}/${source.id}')),
          sourceFiles,
        );
        await repository.delete(copy.id);
        expect(await Directory('${root.path}/${copy.id}').exists(), isFalse);
        await _expectAssets(root, repository, source, assets);
        final surviving = await repository.duplicateForProfile(
          source.id,
          profile: MakerDeviceProfiles.band8Pro,
        );
        await repository.delete(source.id);
        expect(
          (await repository.load(surviving.id))!.toJson(),
          surviving.toJson(),
        );
        await _expectAssets(root, repository, surviving, assets);
      },
    );

    test(
      'two repositories concurrently create unique complete independent copies',
      () async {
        final source = await _savedRichProject(repository);
        final assets = await _assetBytes(repository, source);
        final originalFiles = await _diskSnapshot(
          Directory('${root.path}/${source.id}'),
        );
        final other = MakerProjectRepository(rootDirectory: root);
        await other.load(source.id);
        const targets = [
          MakerDeviceProfiles.band8Pro,
          MakerDeviceProfiles.band10,
        ];
        final copies = await Future.wait([
          for (var index = 0; index < 8; index++)
            (index.isEven ? repository : other).duplicateForProfile(
              source.id,
              profile: targets[index % targets.length],
              expectedSource: source,
            ),
        ]);
        expect(copies.map((p) => p.id).toSet().length, 8);
        expect(await _directoryNames(root), {
          source.id,
          ...copies.map((p) => p.id),
        });
        for (var index = 0; index < copies.length; index++) {
          final copy = copies[index];
          expect(isSafeMakerId(copy.id), isTrue);
          _expectTransform(source, targets[index % targets.length], copy);
          expect((await other.load(copy.id))!.toJson(), copy.toJson());
          await _expectAssets(root, other, copy, assets);
          expect(await repository.listRestorePoints(copy.id), isEmpty);
        }
        expect(
          await _diskSnapshot(Directory('${root.path}/${source.id}')),
          originalFiles,
        );
        await repository.delete(copies.first.id);
        for (final copy in copies.skip(1)) {
          await _expectAssets(root, other, copy, assets);
        }
      },
    );

    test(
      'local backups and restore history are not inherited by an adapted copy',
      () async {
        var source = await _savedRichProject(repository);
        for (var index = 0; index < 4; index++) {
          source = source.updateComponent(
            _component(source, 'caption').copyWith(text: '历史版本 $index'),
          );
          await repository.save(source);
        }
        expect(await repository.listRestorePoints(source.id), hasLength(3));
        expect(
          await File('${root.path}/${source.id}/project.backup.json').exists(),
          isTrue,
        );
        final before = await _diskSnapshot(
          Directory('${root.path}/${source.id}'),
        );
        final copy = await repository.duplicateForProfile(
          source.id,
          profile: MakerDeviceProfiles.band10,
          expectedSource: source,
        );
        _expectTransform(source, MakerDeviceProfiles.band10, copy);
        expect(await repository.listRestorePoints(copy.id), isEmpty);
        expect(
          await File('${root.path}/${copy.id}/project.backup.json').exists(),
          isFalse,
        );
        final manifest = jsonDecode(
          await File('${root.path}/${copy.id}/project.json').readAsString(),
        ) as Map<String, dynamic>;
        expect(manifest.containsKey('localRestorePoints'), isFalse);
        expect(
          await _diskSnapshot(Directory('${root.path}/${source.id}')),
          before,
        );
      },
    );

    for (final format in ['json', 'zip']) {
      test(
        '$format adapted engineering export imports and reopens without source files',
        () async {
          var source = await _savedRichProject(repository);
          source = source.updateComponent(
            _component(source, 'caption').copyWith(text: 'latest'),
          );
          await repository.save(source);
          final copy = await repository.duplicateForProfile(
            source.id,
            profile: MakerDeviceProfiles.band10,
          );
          final assets = await _assetBytes(repository, copy);
          final original = await _diskSnapshot(root);
          final portable = format == 'json'
              ? await repository.exportProjectJson(copy)
              : await repository.exportProject(copy);
          if (format == 'json') {
            final manifest =
                jsonDecode(utf8.decode(portable)) as Map<String, dynamic>;
            expect(manifest.containsKey('localRestorePoints'), isFalse);
            expect(
              (manifest['embeddedAssets'] as Map<String, dynamic>).keys.toSet(),
              assets.keys.toSet(),
            );
          } else {
            final archive = ZipDecoder().decodeBytes(portable);
            expect(archive.files.map((file) => file.name).toSet(), {
              'project.json',
              ...copy.assets.map((asset) => asset.path),
            });
            final manifest = jsonDecode(
              utf8.decode(
                archive.files
                    .singleWhere((file) => file.name == 'project.json')
                    .content,
              ),
            ) as Map<String, dynamic>;
            expect(manifest.containsKey('localRestorePoints'), isFalse);
            expect(manifest.containsKey('embeddedAssets'), isFalse);
          }
          final isolated = await Directory.systemTemp.createTemp(
            'maker-adaptation-reopen-',
          );
          addTearDown(() async {
            if (await isolated.exists()) await isolated.delete(recursive: true);
          });
          final importedRepository = MakerProjectRepository(
            rootDirectory: isolated,
          );
          final imported = await importedRepository.importProject(portable);
          expect(isSafeMakerId(imported.id), isTrue);
          expect(imported.id, isNot(copy.id));
          expect(imported.id, isNot(source.id));
          expect(
            _withoutUpdatedAt(imported)..remove('id'),
            _withoutUpdatedAt(copy)..remove('id'),
          );
          expect(
            await importedRepository.listRestorePoints(imported.id),
            isEmpty,
          );
          final reopened = await MakerProjectRepository(rootDirectory: isolated)
              .load(imported.id);
          expect(reopened!.toJson(), imported.toJson());
          await _expectAssets(isolated, importedRepository, reopened, assets);
          expect(await _diskSnapshot(root), original);
          await repository.delete(source.id);
          await repository.delete(copy.id);
          expect(
            (await importedRepository.load(imported.id))!.toJson(),
            imported.toJson(),
          );
          await _expectAssets(isolated, importedRepository, imported, assets);
        },
      );
    }

    for (final mode in [
      'missing-first',
      'corrupt-first',
      'missing-unreferenced',
      'corrupt-unreferenced',
    ]) {
      test(
        '$mode PNG fails cleanly without partial copies and releases queue',
        () async {
          final source = await _savedRichProject(repository);
          final asset = mode.endsWith('unreferenced')
              ? source.assets.last
              : source.assets.first;
          final file = _assetFile(root, source, asset);
          if (mode.startsWith('missing')) {
            await file.delete();
          } else {
            await file.writeAsBytes(_photoPng(9));
          }
          await _expectNoCopyOnFailure(
            root,
            () => repository.duplicateForProfile(
              source.id,
              profile: MakerDeviceProfiles.band10,
            ),
          );
          final healthy = WatchfaceProject.create(
            id: 'healthy-after-failure',
            profile: MakerDeviceProfiles.band9Pro,
            template: MakerTemplate.blank,
          );
          await repository.save(healthy);
          final copy = await repository.duplicateForProfile(
            healthy.id,
            profile: MakerDeviceProfiles.band10,
          );
          expect((await repository.load(copy.id))!.toJson(), copy.toJson());
        },
      );
    }

    test('unsafe asset paths cannot follow or delete their target', () async {
      final source = await _savedRichProject(repository);
      final sentinel = File('${root.path}/outside-sentinel.png');
      await sentinel.writeAsBytes(_photoPng(5));
      final manifest = _jsonCopy(source.toJson());
      final assets = manifest['assets'] as List<dynamic>;
      (assets.first as Map<String, dynamic>)['path'] =
          '../outside-sentinel.png';
      await File('${root.path}/${source.id}/project.json')
          .writeAsString(jsonEncode(manifest));
      await _expectNoCopyOnFailure(
        root,
        () => repository.duplicateForProfile(
          source.id,
          profile: MakerDeviceProfiles.band10,
        ),
      );
      expect(await sentinel.readAsBytes(), orderedEquals(_photoPng(5)));
    });

    test(
      'failure after asset copies removes new directory and all staging files',
      () async {
        final source = await _savedRichProject(repository, name: 'cleanup');
        final original = await _diskSnapshot(root);
        // Original manifest fits exactly; longer fresh ID/name fail _save only
        // after _copySavedProject has written all already-verified real PNGs.
        final tight = MakerProjectRepository(
          rootDirectory: root,
          limits: MakerImportLimits(
            maxJsonBytes: utf8.encode(jsonEncode(source.toJson())).length,
          ),
        );
        expect((await tight.load(source.id))!.toJson(), source.toJson());
        await _expectNoCopyOnFailure(
          root,
          () => tight.duplicateForProfile(
            source.id,
            profile: MakerDeviceProfiles.band8Pro,
          ),
        );
        expect(await _diskSnapshot(root), original);
        final copied = await repository.duplicateForProfile(
          source.id,
          profile: MakerDeviceProfiles.band8Pro,
        );
        expect((await repository.load(copied.id))!.toJson(), copied.toJson());
      },
    );

    test(
      'unknown and mismatched target profiles leave no copy behind',
      () async {
        final source = await _savedRichProject(repository);
        final targets = <MakerDeviceProfile>[
          MakerDeviceProfile.custom(
            id: 'unknown-copy-target',
            name: 'Unknown',
            width: 336,
            height: 480,
          ),
          const _ReportedProfile('band10', 212, 521),
        ];
        for (final target in targets) {
          await _expectNoCopyOnFailure(
            root,
            () => repository.duplicateForProfile(source.id, profile: target),
          );
        }
      },
    );

    test(
      'saved hidden OOB source is rejected despite letterboxed target room',
      () async {
        var source = await _savedRichProject(repository);
        source = source.updateComponent(
          _component(source, 'photo').copyWith(
            rect: const MakerRect(x: 20, y: -.125, width: 40, height: 40),
          ),
        );
        await repository.save(source);
        await _expectNoCopyOnFailure(
          root,
          () => repository.duplicateForProfile(
            source.id,
            profile: MakerDeviceProfiles.band10,
          ),
        );
      },
    );

    test(
      'custom 10x10 real PNG source copies without unused font overflow',
      () async {
        final profile = MakerDeviceProfile.custom(
          id: 'small-photo-source',
          name: 'Small photo',
          width: 10,
          height: 10,
        );
        var source = WatchfaceProject.create(
          profile: profile,
          template: MakerTemplate.blank,
          id: 'custom-photo',
          name: 'Small Photo',
        );
        source = await repository.addImage(source, _photoPng(6));
        source = source.copyWith(
          components: [
            source.components.single.copyWith(assetId: source.assets.single.id),
            MakerComponent(
              id: 'photo',
              type: MakerComponentType.image,
              rect: const MakerRect(x: 0, y: 0, width: 10, height: 10),
              assetId: source.assets.single.id,
              style: const MakerStyle(fontSize: 512),
              crop: const MakerImageCrop(zoom: 2.5, x: .8, y: .2),
            ),
          ],
        );
        await repository.save(source);
        final assets = await _assetBytes(repository, source);
        final original = await _diskSnapshot(
          Directory('${root.path}/${source.id}'),
        );
        final copy = await repository.duplicateForProfile(
          source.id,
          profile: MakerDeviceProfiles.band9Pro,
          expectedSource: source,
        );
        _expectTransform(source, MakerDeviceProfiles.band9Pro, copy);
        expect(_component(copy, 'photo').style.fontSize, 512);
        await _expectAssets(root, repository, copy, assets);
        expect(
          await _diskSnapshot(Directory('${root.path}/${source.id}')),
          original,
        );
      },
    );

    test(
      'ordinary duplicate retains profile and geometry with original suffix',
      () async {
        final source = await _savedRichProject(
          repository,
          name: _repeat('a', 60),
        );
        final assets = await _assetBytes(repository, source);
        final before = await _diskSnapshot(
          Directory('${root.path}/${source.id}'),
        );
        final copy = await repository.duplicate(source.id);
        expect(isSafeMakerId(copy.id), isTrue);
        expect(copy.id, isNot(source.id));
        expect(copy.name, '${_repeat('a', 53)} 副本');
        expect(copy.profile.toJson(), source.profile.toJson());
        expect(_content(copy), _content(source));
        expect(await repository.listRestorePoints(copy.id), isEmpty);
        await _expectAssets(root, repository, copy, assets);
        expect(
          await _diskSnapshot(Directory('${root.path}/${source.id}')),
          before,
        );
        await repository.delete(copy.id);
        await _expectAssets(root, repository, source, assets);
      },
    );

    final names = <({String label, String source, String prefix})>[
      (label: 'short Unicode', source: '中文作品', prefix: '中文作品'),
      (
        label: 'ASCII sixty',
        source: _repeat('a', 60),
        prefix: _repeat('a', 50),
      ),
      (
        label: 'Han boundary',
        source: _repeat('表', 20),
        prefix: _repeat('表', 16),
      ),
      (
        label: 'emoji boundary',
        source: _repeat('🚀', 15),
        prefix: _repeat('🚀', 12),
      ),
      (
        label: 'exact fifty',
        source: '${_repeat('🚀', 12)}ab表',
        prefix: '${_repeat('🚀', 12)}ab',
      ),
      (
        label: 'non-fitting rune stops prefix',
        source: '${_repeat('a', 49)}🚀Z',
        prefix: _repeat('a', 49),
      ),
      (
        label: 'mixed runes',
        source: '${_repeat('表', 15)}🚀尾',
        prefix: '${_repeat('表', 15)}🚀',
      ),
    ];
    for (final value in names) {
      test('60-byte adaptation suffix is rune-safe: ${value.label}', () async {
        final source = WatchfaceProject.create(
          profile: MakerDeviceProfiles.band9Pro,
          template: MakerTemplate.blank,
          name: value.source,
          id: 'name-source',
          now: DateTime.utc(2021),
        );
        await repository.save(source);
        final original = await _diskSnapshot(
          Directory('${root.path}/${source.id}'),
        );
        final copy = await repository.duplicateForProfile(
          source.id,
          profile: MakerDeviceProfiles.band8Pro,
        );
        expect(copy.name, '${value.prefix} 适配版');
        expect(utf8.encode(copy.name).length, lessThanOrEqualTo(60));
        expect(
          utf8.decode(utf8.encode(copy.name), allowMalformed: false),
          copy.name,
        );
        expect(copy.name.contains('\uFFFD'), isFalse);
        expect(source.name, value.source);
        expect(
          await _diskSnapshot(Directory('${root.path}/${source.id}')),
          original,
        );
        expect((await repository.load(copy.id))!.name, copy.name);
      });
    }
  });
  group('adapted actual BIN candidates', () {
    for (final target in [
      MakerDeviceProfiles.band8Pro,
      MakerDeviceProfiles.band9Pro,
      MakerDeviceProfiles.band10,
    ]) {
      test(
        '${target.id} photo text numbers round-trip through actual BIN pixels',
        () async {
          final sourceProfile = target.id == MakerDeviceProfiles.band9Pro.id
              ? MakerDeviceProfiles.band8Pro
              : MakerDeviceProfiles.band9Pro;
          final source = await _savedCandidateProject(
            repository,
            sourceProfile,
            id: 'candidate-source-${target.id}',
          );
          final sourceFiles = await _diskSnapshot(
            Directory('${root.path}/${source.id}'),
          );
          final assets = await _assetBytes(repository, source);
          final adapted = await repository.duplicateForProfile(
            source.id,
            profile: target,
            expectedSource: source,
          );
          _expectTransform(source, target, adapted);
          expect(adapted.id, isNot(source.id));
          await _expectAssets(root, repository, adapted, assets);
          final sourceResult = await _buildAndCheck(repository, source);
          final adaptedResult = await _buildAndCheck(repository, adapted);
          expect(sourceResult.binary.deviceValidated, isFalse);
          expect(adaptedResult.binary.deviceValidated, isFalse);
          if (source.profile.width == target.width &&
              source.profile.height == target.height) {
            _expectPixels(
              await _decodePng(adaptedResult.previewPng),
              await _decodePng(sourceResult.previewPng),
              'equal-size Pro canvas pixels',
            );
          }
          expect(
            await _diskSnapshot(Directory('${root.path}/${source.id}')),
            sourceFiles,
          );
          await _writeSamples(
            repository,
            target,
            source,
            sourceResult,
            adapted,
            adaptedResult,
          );
        },
      );
    }
  });
}

Future<WatchfaceProject> _savedCandidateProject(
  MakerProjectRepository repository,
  MakerDeviceProfile profile, {
  required String id,
}) async {
  var value = WatchfaceProject.create(
    profile: profile,
    template: MakerTemplate.blank,
    id: id,
    name: 'Adapt Photo',
    now: DateTime.utc(2021, 2, 3, 4, 5, 6),
  );
  value = await repository.addImage(value, _photoPng(4));
  final asset = value.assets.single.id;
  MakerComponent number(
    String id,
    MakerComponentType type,
    MakerRect rect, {
    String format = '',
    String alignment = 'center',
    int layer = 3,
    double fontSize = 22.5,
  }) => MakerComponent(
    id: id,
    type: type,
    rect: rect,
    layer: layer,
    format: format,
    style: MakerStyle(
      fontSize: fontSize,
      alignment: alignment,
      color: 0xFFFFE2A1,
    ),
  );
  value = value.copyWith(
    components: [
      value.components.single.copyWith(
        id: 'background',
        layer: -10,
        assetId: asset,
        style: const MakerStyle(color: 0xFF14202D, fontSize: 24),
        crop: const MakerImageCrop(zoom: 1.4, x: .14, y: .83),
      ),
      MakerComponent(
        id: 'photo',
        type: MakerComponentType.image,
        layer: 0,
        locked: true,
        assetId: asset,
        rect: const MakerRect(x: .09, y: 20.75, width: 335.91, height: 160.5),
        crop: const MakerImageCrop(zoom: 2.3, x: .77, y: .24),
        style: const MakerStyle(
          fontSize: 24,
          opacity: .91,
          backgroundColor: 0xFF16374A,
        ),
      ),
      const MakerComponent(
        id: 'caption',
        type: MakerComponentType.text,
        layer: 2,
        text: 'ADAPT 09',
        rect: MakerRect(x: 17.25, y: 204.5, width: 301.5, height: 52.75),
        style: MakerStyle(
          fontSize: 22.25,
          alignment: 'left',
          bold: true,
          color: 0xFFF8DA9E,
          opacity: .83,
        ),
      ),
      number(
        'time',
        MakerComponentType.time,
        const MakerRect(x: 12.5, y: 264.75, width: 310, height: 60),
        format: 'HH:mm:ss',
        fontSize: 30,
        layer: 3,
      ),
      number(
        'date',
        MakerComponentType.date,
        const MakerRect(x: 12.5, y: 324.75, width: 310, height: 38),
        format: 'yyyy-MM-dd',
        fontSize: 22.25,
        layer: 4,
      ),
      number(
        'battery',
        MakerComponentType.battery,
        const MakerRect(x: 18.25, y: 367.5, width: 140, height: 46),
        alignment: 'right',
        layer: 5,
      ),
      number(
        'steps',
        MakerComponentType.steps,
        const MakerRect(x: 174.25, y: 367.5, width: 143, height: 46),
        layer: 6,
      ),
      number(
        'seconds',
        MakerComponentType.seconds,
        const MakerRect(x: 124.75, y: 423.75, width: 86.5, height: 42.25),
        layer: 7,
      ),
    ],
    updatedAt: DateTime.utc(2022, 3, 4),
  );
  await repository.save(value);
  return value;
}

Future<NativeRgbaImage> _decodePng(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  ui.Image? decoded;
  try {
    decoded = (await codec.getNextFrame()).image;
    final data = await decoded.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    if (data == null) throw StateError('Cannot read adaptation test pixels');
    return NativeRgbaImage(
      width: decoded.width,
      height: decoded.height,
      rgba: Uint8List.fromList(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      ),
    );
  } finally {
    decoded?.dispose();
    codec.dispose();
  }
}

void _expectPixels(
  NativeRgbaImage actual,
  NativeRgbaImage expected,
  String reason,
) {
  expect(
    (actual.width, actual.height),
    (expected.width, expected.height),
    reason: reason,
  );
  expect(actual.rgba.length, expected.rgba.length, reason: reason);
  for (var at = 0; at < expected.rgba.length; at++) {
    if (actual.rgba[at] != expected.rgba[at]) {
      fail(
        '$reason: pixel (${(at ~/ 4) % expected.width}, ${(at ~/ 4) ~/ expected.width}), '
        'channel ${at % 4}: ${actual.rgba[at]} != ${expected.rgba[at]}',
      );
    }
  }
}

void _expectResources(NativeSceneInput actual, NativeSceneInput expected) {
  expect((actual.width, actual.height), (expected.width, expected.height));
  _expectPixels(
    actual.background,
    expected.background,
    'BIN background resource',
  );
  expect(actual.elements.length, expected.elements.length);
  for (var index = 0; index < expected.elements.length; index++) {
    final got = actual.elements[index], wanted = expected.elements[index];
    expect((got.x, got.y), (wanted.x, wanted.y), reason: 'element $index');
    if (got is NativeSceneImage && wanted is NativeSceneImage) {
      _expectPixels(got.image, wanted.image, 'BIN image/separator $index');
    } else if (got is NativeSceneNumber && wanted is NativeSceneNumber) {
      expect(
        (got.source, got.align, got.leadingZero, got.spacing, got.count),
        (
          wanted.source,
          wanted.align,
          wanted.leadingZero,
          wanted.spacing,
          wanted.count,
        ),
      );
      for (var digit = 0; digit < 10; digit++) {
        _expectPixels(
          got.digits[digit],
          wanted.digits[digit],
          'BIN ${got.source} digit $digit',
        );
      }
      expect(got.unit == null, wanted.unit == null);
      if (got.unit != null && wanted.unit != null) {
        _expectPixels(got.unit!, wanted.unit!, 'BIN ${got.source} unit');
      }
    } else {
      fail('Element $index changed kind during actual BIN inspection');
    }
  }
}

Future<MakerBinExportResult> _buildAndCheck(
  MakerProjectRepository repository,
  WatchfaceProject project,
) async {
  final images = <String, ui.Image>{};
  try {
    for (final asset in project.assets) {
      final bytes = (await repository.readAsset(project, asset.id))!;
      final codec = await ui.instantiateImageCodec(bytes);
      try {
        images[asset.id] = (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    }
    final target = MakerBinTarget.byId(project.profile.id);
    expect(target.canExport, isTrue);
    final status = MakerExperimentalExportStatus.inspect(
      project,
      loadedImageIds: images.keys.toSet(),
    );
    expect(status.ready, isTrue, reason: status.reasons.join('; '));
    expect(status.deviceInstallAvailable, isFalse);
    final result = await MakerBinExportService.build(
      project,
      targetId: target.id,
      images: images,
      previewData: _sample,
    );
    // Re-inspect actual bytes independently of the export result's cached scene.
    final inspection = const MakerBinCompiler().inspect(
      result.binary.bytes,
      targetId: target.id,
    );
    final decoded = inspection.decodedScene;
    expect(
      (inspection.width, inspection.height),
      (target.width, target.height),
    );
    expect(inspection.name, project.name);
    expect(result.binary.deviceValidated, isFalse);
    expect(
      decoded.numbers.map((n) => n.source),
      containsAll(MakerBinTarget.supportedSources),
    );
    expect(decoded.numbers.where((n) => n.source == 'second'), hasLength(2));
    expect(
      decoded.numbers.singleWhere((n) => n.source == 'battery').align,
      'right',
    );
    final scene = await MakerSceneRasterizer.rasterize(
      project,
      nativeId: inspection.id,
      images: images,
      previewData: _sample,
    );
    _expectResources(decoded, scene);
    final photo = decoded.elements.whereType<NativeSceneImage>().first;
    final bounds = MakerProjectSceneAdapter.pixelBounds(
      _component(project, 'photo').rect,
    );
    expect(
      (photo.x, photo.y, photo.image.width, photo.image.height),
      (bounds.x, bounds.y, bounds.width, bounds.height),
    );
    expect(photo.x + photo.image.width, lessThanOrEqualTo(target.width));
    final expected = await NativeSceneRenderer.render(
      scene,
      valueFor: _sample.sourceValue,
    );
    final actual = await _decodePng(result.previewPng);
    _expectPixels(actual, expected, 'source raster vs actual BIN PNG');
    _expectPixels(
      await NativeSceneRenderer.render(decoded, valueFor: _sample.sourceValue),
      expected,
      'freshly inspected BIN resources vs source pixels',
    );
    final thumbnail = await NativeSceneRenderer.resize(
      expected,
      width: target.previewWidth,
      height: target.previewHeight,
    );
    _expectPixels(
      await _decodePng(result.embeddedPreviewPng),
      thumbnail,
      'embedded candidate preview pixels',
    );
    final hash = crypto.sha256.convert(result.binary.bytes).toString();
    final changed = await _decodePng(
      await result.renderPreview(_changedSample),
    );
    final changedExpected = await NativeSceneRenderer.render(
      scene,
      valueFor: _changedSample.sourceValue,
    );
    _expectPixels(
      changed,
      changedExpected,
      'changed dynamic values from same BIN',
    );
    expect(changed.rgba, isNot(orderedEquals(actual.rgba)));
    expect(crypto.sha256.convert(result.binary.bytes).toString(), hash);
    final report =
        jsonDecode(utf8.decode(result.reportJson)) as Map<String, dynamic>;
    expect(report['candidateOnly'], isTrue);
    expect(report['deviceValidated'], isFalse);
    expect(report['target']['id'], target.id);
    expect(report['target']['canvas'], {
      'width': target.width,
      'height': target.height,
    });
    expect(report['candidate']['sha256'], hash);
    expect(report['candidate']['bytes'], result.binary.bytes.length);
    expect(report['candidate']['faceName'], project.name);
    expect(report['previewSample'], {
      for (final source in MakerBinTarget.supportedSources)
        source: _sample.sourceValue(source),
    });
    expect(report['safetyBudgets']['areFirmwareLimits'], isFalse);
    return result;
  } finally {
    for (final image in images.values) {
      image.dispose();
    }
  }
}

/// Opt-in only: ordinary runs write nothing outside their temporary roots.
/// Raw project folders intentionally exclude embedded assets/restore history.
Future<void> _writeSamples(
  MakerProjectRepository repository,
  MakerDeviceProfile target,
  WatchfaceProject source,
  MakerBinExportResult sourceResult,
  WatchfaceProject adapted,
  MakerBinExportResult adaptedResult,
) async {
  final output = Platform.environment['MAKER_ADAPTATION_SAMPLE_DIR'];
  if (output == null || output.trim().isEmpty) return;
  final directory = Directory('$output/${target.id}');
  await directory.create(recursive: true);
  for (final entry in [
    (label: 'source', project: source, result: sourceResult),
    (label: 'adapted', project: adapted, result: adaptedResult),
  ]) {
    final prefix = '${directory.path}/${entry.label}';
    await File('$prefix.candidate.bin').writeAsBytes(entry.result.binary.bytes);
    await File('$prefix.preview.png').writeAsBytes(entry.result.previewPng);
    await File('$prefix.embedded.png')
        .writeAsBytes(entry.result.embeddedPreviewPng);
    await File('$prefix.report.json').writeAsBytes(entry.result.reportJson);
    final portable = await repository.exportProjectJson(entry.project);
    final portableJson =
        jsonDecode(utf8.decode(portable)) as Map<String, dynamic>;
    expect(portableJson.containsKey('localRestorePoints'), isFalse);
    expect(portableJson.containsKey('embeddedAssets'), isTrue);
    await File('$prefix.project.json').writeAsBytes(portable);
    await File('$prefix.wfproject')
        .writeAsBytes(await repository.exportProject(entry.project));
    final raw = Directory('$prefix-project');
    await raw.create(recursive: true);
    final manifest = entry.project.toJson();
    expect(manifest.containsKey('localRestorePoints'), isFalse);
    expect(manifest.containsKey('embeddedAssets'), isFalse);
    await File('${raw.path}/project.json')
        .writeAsString(const JsonEncoder.withIndent('  ').convert(manifest));
    for (final asset in entry.project.assets) {
      final file = File('${raw.path}/${asset.path}');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(
        (await repository.readAsset(entry.project, asset.id))!,
      );
    }
  }
}
