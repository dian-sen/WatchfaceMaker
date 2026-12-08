import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_export_service.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';

Map<String, Object?> _content(WatchfaceProject project) =>
    project.toJson()..remove('updatedAt');

List<Map<String, dynamic>> _history(Map<String, dynamic> value) => [
  for (final entry in value['localRestorePoints'] as List? ?? const [])
    Map<String, dynamic>.from(entry as Map),
];

Uint8List _photoPng(int seed) {
  final pixels = image.Image(width: 48, height: 64, numChannels: 4);
  for (var y = 0; y < pixels.height; y++) {
    for (var x = 0; x < pixels.width; x++) {
      pixels.setPixelRgba(
        x,
        y,
        (x * 5 + seed * 31) % 256,
        (y * 4 + seed * 47) % 256,
        ((x + y) * 2 + seed * 59) % 256,
        255,
      );
    }
  }
  return image.encodePng(pixels);
}

Future<Map<String, String>> _diskSnapshot(Directory root) async => {
  await for (final entity in root.list(recursive: true, followLinks: false))
    if (entity is File)
      entity.path.substring(root.path.length + 1): base64Encode(
        await entity.readAsBytes(),
      ),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);

  late Directory root;
  late MakerProjectRepository repository;

  WatchfaceProject project({
    String id = 'restore-project',
    String name = '恢复点工程',
    MakerDeviceProfile profile = MakerDeviceProfiles.band9Pro,
  }) => WatchfaceProject.create(
    profile: profile,
    id: id,
    name: name,
    template: MakerTemplate.blank,
    now: DateTime.utc(2020, 2, 3, 4, 5, 6),
  );

  File manifest(WatchfaceProject value, [String name = 'project.json']) =>
      File('${root.path}/${value.id}/$name');

  File assetFile(WatchfaceProject value, MakerAsset asset) =>
      File('${root.path}/${value.id}/${asset.path}');

  Future<Map<String, dynamic>> envelope(
    WatchfaceProject value, [
    String name = 'project.json',
  ]) async =>
      jsonDecode(await manifest(value, name).readAsString())
          as Map<String, dynamic>;

  Future<List<WatchfaceProject>> saveVersions(
    int count, {
    String id = 'restore-project',
    MakerProjectRepository? store,
  }) async {
    final values = <WatchfaceProject>[];
    final base = project(id: id);
    for (var index = 0; index < count; index++) {
      final value = base.copyWith(
        name: 'version-$index',
        components: [
          base.components.single.copyWith(
            style: MakerStyle(color: 0xFF102030 + index * 0x010101),
          ),
        ],
        updatedAt: DateTime.utc(2021, 1, 1, index),
      );
      await (store ?? repository).save(value);
      values.add(value);
    }
    return values;
  }

  Future<WatchfaceProject> withPhoto(
    WatchfaceProject value,
    int seed, {
    MakerImageCrop crop = const MakerImageCrop(zoom: 1.5, x: .2, y: .8),
  }) async {
    final added = await repository.addImage(value, _photoPng(seed));
    final asset = added.assets.last;
    return added.copyWith(
      assets: [asset],
      components: [
        for (final component in added.components)
          component.type == MakerComponentType.background
              ? component.copyWith(assetId: asset.id, crop: crop)
              : component,
      ],
      updatedAt: DateTime.utc(2021, 1, seed),
    );
  }

  Future<MakerBinExportResult> buildPhoto(WatchfaceProject value) async {
    final pictures = <String, ui.Image>{};
    try {
      for (final asset in value.assets) {
        final bytes = await repository.readAsset(value, asset.id);
        expect(bytes, isNotNull);
        final codec = await ui.instantiateImageCodec(bytes!);
        try {
          pictures[asset.id] = (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      }
      return await MakerBinExportService.build(
        value,
        targetId: value.profile.id,
        images: pictures,
      );
    } finally {
      for (final picture in pictures.values) {
        picture.dispose();
      }
    }
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('maker-project-restore-');
    repository = MakerProjectRepository(rootDirectory: root);
  });

  tearDown(() async {
    if (await root.exists()) {
      await root.delete(recursive: true);
    }
  });

  test(
    'five saved versions retain the newest three different contents',
    () async {
      final versions = await saveVersions(5);
      final latest = versions.last;
      final points = await repository.listRestorePoints(latest.id);
      expect(points.map((p) => p.project.toJson()), [
        versions[3].toJson(),
        versions[2].toJson(),
        versions[1].toJson(),
      ]);
      expect(points.map((p) => p.id).toSet(), hasLength(3));
      expect(points.every((p) => p.project.id == latest.id), isTrue);
      expect((await repository.load(latest.id))!.toJson(), latest.toJson());

      final head = await envelope(latest);
      expect(head..remove('localRestorePoints'), latest.toJson());
      final savedHistory = _history(await envelope(latest));
      expect(savedHistory, points.map((p) => p.project.toJson()).toList());
      expect(
        savedHistory.every((p) => !p.containsKey('localRestorePoints')),
        isTrue,
      );
      final backup = await envelope(latest, 'project.backup.json');
      expect(_history(backup), [
        versions[2].toJson(),
        versions[1].toJson(),
        versions[0].toJson(),
      ]);
      expect(backup..remove('localRestorePoints'), versions[3].toJson());
      final reopened = MakerProjectRepository(rootDirectory: root);
      expect(
        (await reopened.listRestorePoints(latest.id)).map((p) => p.id),
        points.map((p) => p.id),
      );
    },
  );

  test(
    'updatedAt-only saves neither consume history nor overwrite backup',
    () async {
      final first = project();
      await repository.save(first);
      await repository.save(first.copyWith(updatedAt: DateTime.utc(2022)));
      expect(await repository.listRestorePoints(first.id), isEmpty);
      expect(await manifest(first, 'project.backup.json').exists(), isFalse);

      final second = first.copyWith(
        name: 'second',
        updatedAt: DateTime.utc(2023),
      );
      final third = first.copyWith(
        name: 'third',
        updatedAt: DateTime.utc(2024),
      );
      await repository.save(second);
      await repository.save(third);
      final before = await repository.listRestorePoints(first.id);
      final backup = await manifest(first, 'project.backup.json').readAsBytes();
      for (var index = 0; index < 5; index++) {
        await repository.save(
          third.copyWith(updatedAt: DateTime.utc(2025, 1, index + 1)),
        );
      }
      expect(
        (await repository.listRestorePoints(first.id)).map((p) => p.id),
        before.map((p) => p.id),
      );
      expect(
        await manifest(first, 'project.backup.json').readAsBytes(),
        orderedEquals(backup),
      );
      expect(
        (await repository.load(first.id))!.updatedAt,
        DateTime.utc(2025, 1, 5),
      );

      await repository.save(second.copyWith(updatedAt: DateTime.utc(2025, 2)));
      final points = await repository.listRestorePoints(first.id);
      expect(points.map((p) => p.project.name), ['third', first.name]);
      expect(
        points.map((p) => jsonEncode(_content(p.project))).toSet(),
        hasLength(2),
      );
    },
  );

  test(
    'restore keeps all project fields and the previous current can be restored',
    () async {
      var original = await withPhoto(
        project(profile: MakerDeviceProfiles.band10),
        1,
      );
      original = original
          .addComponent(
            MakerComponent.create(
              type: MakerComponentType.image,
              profile: original.profile,
              layer: 9,
            ).copyWith(
              id: 'hidden-photo',
              assetId: original.assets.single.id,
              rect: const MakerRect(x: 13, y: 25, width: 77, height: 91),
              style: const MakerStyle(
                color: 0xFF345678,
                backgroundColor: 0x80445566,
                opacity: .75,
                cornerRadius: 6,
              ),
              visible: false,
              locked: true,
              crop: const MakerImageCrop(zoom: 2.25, x: .17, y: .82),
            ),
          )
          .addComponent(
            MakerComponent.create(
              type: MakerComponentType.text,
              profile: original.profile,
              layer: 4,
            ).copyWith(
              id: 'saved-text',
              text: '恢复前的文字',
              style: const MakerStyle(
                fontFamily: 'serif',
                fontSize: 23,
                bold: true,
                alignment: 'right',
              ),
            ),
          )
          .copyWith(updatedAt: DateTime.utc(2021, 2));
      await repository.save(original);
      final current = original.copyWith(
        name: '修改后的工程',
        components: [
          for (final component in original.components)
            component.id == 'saved-text'
                ? component.copyWith(text: '后来修改', locked: true)
                : component,
        ],
        updatedAt: DateTime.utc(2022),
      );
      await repository.save(current);
      final token = (await repository.listRestorePoints(current.id)).single.id;
      final originalPng = await repository.readAsset(
        original,
        original.assets.single.id,
      );
      final before = DateTime.now().toUtc();
      final restored = await repository.restorePoint(current.id, token);
      final after = DateTime.now().toUtc();
      expect(_content(restored), _content(original));
      expect(restored.createdAt, original.createdAt);
      expect(restored.updatedAt.isBefore(before), isFalse);
      expect(restored.updatedAt.isAfter(after), isFalse);
      expect((await repository.load(current.id))!.toJson(), restored.toJson());
      expect(
        await repository.readAsset(restored, restored.assets.single.id),
        orderedEquals(originalPng!),
      );
      final undo = await repository.listRestorePoints(current.id);
      expect(undo.map((p) => p.project.toJson()), [current.toJson()]);
      expect(undo.map((p) => p.id), isNot(contains(token)));
      final returned = await MakerProjectRepository(rootDirectory: root)
          .restorePoint(current.id, undo.single.id);
      expect(_content(returned), _content(current));
      expect(
        (await repository.listRestorePoints(current.id)).single.project
            .toJson(),
        restored.toJson(),
      );
    },
  );

  for (final schema in [1, 2]) {
    test(
      'plain schema $schema projects gain history on the next save',
      () async {
        final original = project(id: 'legacy-$schema');
        final legacy = Map<String, dynamic>.from(original.toJson())
          ..['schemaVersion'] = schema;
        if (schema == 1) {
          for (final component in legacy['components'] as List) {
            (component as Map).remove('crop');
          }
        }
        final file = manifest(original);
        await file.parent.create(recursive: true);
        await file.writeAsString(jsonEncode(legacy));
        final migrated = WatchfaceProject.fromJson(legacy);
        expect(
          (await repository.load(original.id))!.toJson(),
          migrated.toJson(),
        );
        expect(await repository.listRestorePoints(original.id), isEmpty);
        final next = migrated.copyWith(
          name: '编辑旧工程',
          updatedAt: DateTime.utc(2022),
        );
        await repository.save(next);
        expect(
          (await repository.listRestorePoints(original.id)).single.project
              .toJson(),
          migrated.toJson(),
        );
        expect(
          (await envelope(original, 'project.backup.json'))
            ..remove('localRestorePoints'),
          migrated.toJson(),
        );
      },
    );
  }

  for (final missingHead in [false, true]) {
    test(
      'legacy backup repairs a ${missingHead ? 'missing' : 'malformed'} head',
      () async {
        final original = project(id: 'legacy-backup');
        final legacy = Map<String, dynamic>.from(original.toJson())
          ..['schemaVersion'] = 1;
        final backup = manifest(original, 'project.backup.json');
        await backup.parent.create(recursive: true);
        await backup.writeAsString(jsonEncode(legacy));
        if (!missingHead) {
          await manifest(original).writeAsString('{broken');
        }
        final reopened = MakerProjectRepository(rootDirectory: root);
        final recovered = await reopened.load(original.id);
        expect(recovered!.toJson(), WatchfaceProject.fromJson(legacy).toJson());
        expect(await reopened.listRestorePoints(original.id), isEmpty);
        expect(await envelope(original), recovered.toJson());
        await reopened.save(recovered.copyWith(name: 'after recovery'));
        expect(
          (await reopened.listRestorePoints(original.id)).single.project
              .toJson(),
          recovered.toJson(),
        );
      },
    );
  }

  test('a complete backup repairs both current and its history', () async {
    final versions = await saveVersions(5);
    final expected = await envelope(versions.last, 'project.backup.json');
    await manifest(versions.last).writeAsString('{truncated');
    final reopened = MakerProjectRepository(rootDirectory: root);
    expect(
      (await reopened.load(versions.last.id))!.toJson(),
      versions[3].toJson(),
    );
    expect(
      (await reopened.listRestorePoints(versions.last.id))
          .map((p) => p.project.toJson()),
      [versions[2].toJson(), versions[1].toJson(), versions[0].toJson()],
    );
    expect(await envelope(versions.last), expected);
  });

  test(
    'invalid current metadata falls back to the newest valid local point',
    () async {
      final versions = await saveVersions(4);
      final value = await envelope(versions.last);
      value['components'] = 'damaged components';
      await manifest(versions.last).writeAsString(jsonEncode(value));
      await manifest(versions.last, 'project.backup.json').delete();
      final reopened = MakerProjectRepository(rootDirectory: root);
      expect(
        (await reopened.load(versions.last.id))!.toJson(),
        versions[2].toJson(),
      );
      expect(
        (await reopened.listRestorePoints(versions.last.id))
            .map((p) => p.project.toJson()),
        [versions[1].toJson(), versions[0].toJson()],
      );
      expect(
        (await envelope(versions.last))..remove('localRestorePoints'),
        versions[2].toJson(),
      );
    },
  );

  final invalidHistory = <String, Object? Function(WatchfaceProject)>{
    'non-list history': (_) => 'damaged history',
    'invalid entries': (_) => [
      null,
      {'format': 'invalid'},
    ],
    'foreign project': (p) => [
      {...p.toJson(), 'id': 'another-project'},
    ],
    'nested history': (p) => [
      {...p.toJson(), 'localRestorePoints': []},
    ],
  };
  for (final entry in invalidHistory.entries) {
    test(
      '${entry.key} does not hide or block saving valid current content',
      () async {
        final versions = await saveVersions(2);
        final current = versions.last;
        final value = await envelope(current);
        value['localRestorePoints'] = entry.value(versions.first);
        await manifest(current).writeAsString(jsonEncode(value));
        expect((await repository.load(current.id))!.toJson(), current.toJson());
        expect(await repository.listRestorePoints(current.id), isEmpty);
        final next = current.copyWith(name: 'healthy after damaged history');
        await repository.save(next);
        expect((await repository.load(current.id))!.toJson(), next.toJson());
        expect(
          (await repository.listRestorePoints(current.id)).single.project
              .toJson(),
          current.toJson(),
        );
      },
    );
  }

  for (final removeImage in [false, true]) {
    final damage = removeImage ? 'missing' : 'corrupt';
    test(
      '$damage history assets are filtered and their token cannot restore',
      () async {
        final original = await withPhoto(project(), 1);
        await repository.save(original);
        final current = await withPhoto(original, 2);
        await repository.save(current);
        final token = (await repository.listRestorePoints(current.id))
            .single
            .id;
        final obsoleteFile = assetFile(original, original.assets.single);
        if (removeImage) {
          await obsoleteFile.delete();
        } else {
          await obsoleteFile.writeAsBytes([1, 2, 3, 4], flush: true);
        }
        final before = await _diskSnapshot(root);
        expect(await repository.listRestorePoints(current.id), isEmpty);
        await expectLater(
          repository.restorePoint(current.id, token),
          throwsFormatException,
        );
        expect(await _diskSnapshot(root), before);
        expect((await repository.load(current.id))!.toJson(), current.toJson());
        expect(
          await repository.readAsset(current, current.assets.single.id),
          orderedEquals(_photoPng(2)),
        );
        await repository.save(current.copyWith(name: 'still healthy'));
        expect(await repository.listRestorePoints(current.id), hasLength(1));
      },
    );

    test(
      '$damage current photo falls back to retained historical PNG bytes',
      () async {
        final original = await withPhoto(project(), 1);
        await repository.save(original);
        final current = await withPhoto(original, 2);
        await repository.save(current);
        expect(
          await assetFile(original, original.assets.single).exists(),
          isTrue,
        );
        final currentFile = assetFile(current, current.assets.single);
        if (removeImage) {
          await currentFile.delete();
        } else {
          await currentFile.writeAsBytes([1, 2, 3, 4], flush: true);
        }
        await manifest(current, 'project.backup.json').delete();
        final recovered = await MakerProjectRepository(rootDirectory: root)
            .load(current.id);
        expect(recovered!.toJson(), original.toJson());
        expect(
          await repository.readAsset(recovered, recovered.assets.single.id),
          orderedEquals(_photoPng(1)),
        );
        expect(await repository.listRestorePoints(current.id), isEmpty);
      },
    );
  }

  test('new and missing projects have no restore points', () async {
    expect(await repository.listRestorePoints('missing-project'), isEmpty);
    final first = project();
    await repository.save(first);
    expect(await repository.listRestorePoints(first.id), isEmpty);
    final before = await _diskSnapshot(root);
    await expectLater(
      repository.restorePoint('missing-project', '0' * 64),
      throwsFormatException,
    );
    expect(await _diskSnapshot(root), before);
    expect(await Directory('${root.path}/missing-project').exists(), isFalse);
  });

  test(
    'unsafe project IDs and tokens do not write files or escape the root',
    () async {
      final versions = await saveVersions(2);
      final current = versions.last;
      final token = (await repository.listRestorePoints(current.id)).single.id;
      final before = await _diskSnapshot(root);
      for (final id in [
        '',
        '.',
        '..',
        '../escape',
        '/absolute',
        r'x\y',
        'x/y',
        'x' * 81,
      ]) {
        await expectLater(
          repository.listRestorePoints(id),
          throwsFormatException,
          reason: id,
        );
        await expectLater(
          repository.restorePoint(id, token),
          throwsFormatException,
          reason: id,
        );
        expect(await _diskSnapshot(root), before, reason: id);
      }
      for (final point in [
        '',
        '../escape',
        '/absolute',
        'x' * 64,
        'A' * 64,
        '0' * 63,
        '0' * 65,
        '$token\n',
      ]) {
        await expectLater(
          repository.restorePoint(current.id, point),
          throwsFormatException,
          reason: point,
        );
        expect(await _diskSnapshot(root), before, reason: point);
      }
      expect((await repository.load(current.id))!.toJson(), current.toJson());
    },
  );

  test('expired and cross-project tokens are rejected without changing either project', () async {
    final firstTwo = await saveVersions(2);
    final expired = (await repository.listRestorePoints(firstTwo.last.id))
        .single
        .id;
    var current = firstTwo.last;
    for (var index = 2; index < 5; index++) {
      current = current.copyWith(
        name: 'later-$index',
        updatedAt: DateTime.utc(2022, 1, index),
      );
      await repository.save(current);
    }
    final other = await saveVersions(2, id: 'other-project');
    final foreign = (await repository.listRestorePoints(other.last.id))
        .single
        .id;
    final before = await _diskSnapshot(root);
    for (final token in [expired, foreign, '0' * 64]) {
      await expectLater(
        repository.restorePoint(current.id, token),
        throwsFormatException,
      );
      expect(await _diskSnapshot(root), before);
    }
    expect((await repository.load(current.id))!.toJson(), current.toJson());
    expect(
      (await repository.load(other.last.id))!.toJson(),
      other.last.toJson(),
    );
  });

  test(
    'four individually bounded snapshots may exceed one metadata budget',
    () async {
      final base = project();
      final budget = utf8.encode(jsonEncode(base.toJson())).length + 128;
      final limited = MakerProjectRepository(
        rootDirectory: root,
        limits: MakerImportLimits(maxJsonBytes: budget),
      );
      final versions = await saveVersions(4, store: limited);
      final current = versions.last;
      final raw = await manifest(current).readAsBytes();
      expect(raw.length, greaterThan(budget));
      expect(raw.length, lessThanOrEqualTo(4 * budget + 4096));
      final value = await envelope(current);
      final histories = _history(value);
      value.remove('localRestorePoints');
      for (final snapshot in [value, ...histories]) {
        expect(
          utf8.encode(jsonEncode(snapshot)).length,
          lessThanOrEqualTo(budget),
        );
      }
      expect((await limited.load(current.id))!.toJson(), current.toJson());
      expect(await limited.listRestorePoints(current.id), hasLength(3));
    },
  );

  test('an oversized history entry does not consume the valid current metadata budget', () async {
    final base = project();
    final budget = utf8.encode(jsonEncode(base.toJson())).length + 128;
    final limited = MakerProjectRepository(
      rootDirectory: root,
      limits: MakerImportLimits(maxJsonBytes: budget),
    );
    final versions = await saveVersions(2, store: limited);
    final current = versions.last;
    final value = await envelope(current);
    value['localRestorePoints'] = [
      {...versions.first.toJson(), 'padding': 'x' * (budget + 1)},
    ];
    final encoded = utf8.encode(jsonEncode(value));
    expect(encoded.length, lessThanOrEqualTo(4 * budget + 4096));
    await manifest(current).writeAsBytes(encoded);
    expect((await limited.load(current.id))!.toJson(), current.toJson());
    expect(await limited.listRestorePoints(current.id), isEmpty);
    final next = current.copyWith(name: 'after large history');
    await limited.save(next);
    expect((await limited.load(current.id))!.toJson(), next.toJson());
    expect(await limited.listRestorePoints(current.id), hasLength(1));
  });

  test(
    'an envelope over the total read limit falls back to a complete backup',
    () async {
      final base = project();
      final budget = utf8.encode(jsonEncode(base.toJson())).length + 128;
      final limited = MakerProjectRepository(
        rootDirectory: root,
        limits: MakerImportLimits(maxJsonBytes: budget),
      );
      final versions = await saveVersions(4, store: limited);
      final backup = await envelope(versions.last, 'project.backup.json');
      await manifest(versions.last)
          .writeAsBytes(List.filled(4 * budget + 4097, 0x20));
      expect(
        (await limited.load(versions.last.id))!.toJson(),
        versions[2].toJson(),
      );
      expect(await envelope(versions.last), backup);
      expect(
        (await limited.listRestorePoints(versions.last.id))
            .map((p) => p.project.toJson()),
        [versions[1].toJson(), versions[0].toJson()],
      );
    },
  );

  test(
    'concurrent restores across instances revalidate the token inside the lock',
    () async {
      final versions = await saveVersions(3);
      final current = versions.last;
      final points = await repository.listRestorePoints(current.id);
      final target = points.last;
      final another = MakerProjectRepository(rootDirectory: root);
      Future<Object> attempt(MakerProjectRepository store) async {
        try {
          return await store.restorePoint(current.id, target.id);
        } on FormatException catch (error) {
          return error;
        }
      }

      final results = await Future.wait([
        attempt(repository),
        attempt(another),
      ]);
      expect(results.whereType<WatchfaceProject>(), hasLength(1));
      expect(results.whereType<FormatException>(), hasLength(1));
      final restored = results.whereType<WatchfaceProject>().single;
      expect(_content(restored), _content(target.project));
      expect((await another.load(current.id))!.toJson(), restored.toJson());
      expect(
        (await repository.listRestorePoints(current.id))
            .map((p) => p.project.toJson()),
        [current.toJson(), versions[1].toJson()],
      );
      final next = restored.copyWith(name: 'queue remains usable');
      await another.save(next);
      expect((await repository.load(current.id))!.toJson(), next.toJson());
    },
  );

  test('concurrent saves keep a coherent current/history/backup chain across instances', () async {
    final base = project();
    await repository.save(base);
    final another = MakerProjectRepository(rootDirectory: root);
    final writes = [
      for (var index = 0; index < 6; index++)
        base.copyWith(
          name: 'parallel-$index',
          updatedAt: DateTime.utc(2022, 1, index + 1),
        ),
    ];
    await Future.wait([
      for (var index = 0; index < writes.length; index++)
        (index.isEven ? repository : another).save(writes[index]),
    ]);
    final current = (await repository.load(base.id))!;
    final points = await another.listRestorePoints(base.id);
    expect(points, hasLength(3));
    final names = [current.name, ...points.map((p) => p.project.name)];
    expect(names.toSet(), hasLength(4));
    expect(names.every((name) => writes.any((p) => p.name == name)), isTrue);
    expect(
      (await repository.listRestorePoints(base.id)).map((p) => p.id),
      points.map((p) => p.id),
    );
    final backup = await envelope(base, 'project.backup.json');
    final backupHistory = _history(backup);
    expect(backup..remove('localRestorePoints'), points.first.project.toJson());
    expect(
      backupHistory.take(2),
      points.skip(1).map((p) => p.project.toJson()),
    );
    expect(
      (await _diskSnapshot(root)).keys.any((path) => path.endsWith('.part')),
      isFalse,
    );
  });

  test('exports, imports, duplication and deletion keep local history private and independent', () async {
    final original = await withPhoto(project(), 1);
    await repository.save(original);
    final current = await withPhoto(
      original.copyWith(name: 'current photo'),
      2,
    );
    await repository.save(current);
    final sourceBytes = await manifest(current).readAsBytes();
    final sourceHistory = await repository.listRestorePoints(current.id);
    expect(sourceHistory, hasLength(1));
    final zip = await repository.exportProject(current);
    final embedded = await repository.exportProjectJson(current);
    final jsonValue = jsonDecode(utf8.decode(embedded)) as Map<String, dynamic>;
    expect(jsonValue.containsKey('localRestorePoints'), isFalse);
    final archive = ZipDecoder().decodeBytes(zip);
    final zippedJson = jsonDecode(
      utf8.decode(archive.findFile('project.json')!.content),
    ) as Map<String, dynamic>;
    expect(zippedJson.containsKey('localRestorePoints'), isFalse);
    expect(
      archive.files.map((file) => file.name),
      unorderedEquals([
        'project.json',
        ...current.assets.map((asset) => asset.path),
      ]),
    );
    final zipCopy = await repository.importProject(zip);
    final jsonCopy = await repository.importProject(embedded);
    final copy = await repository.duplicate(current.id);
    for (final value in [zipCopy, jsonCopy, copy]) {
      expect(await repository.listRestorePoints(value.id), isEmpty);
      expect(
        (await envelope(value)).containsKey('localRestorePoints'),
        isFalse,
      );
      expect(
        await repository.readAsset(value, value.assets.single.id),
        orderedEquals(_photoPng(2)),
      );
    }
    expect(await manifest(current).readAsBytes(), orderedEquals(sourceBytes));
    final editedCopy = copy.copyWith(name: 'only copy changed');
    await repository.save(editedCopy);
    expect(
      (await repository.listRestorePoints(copy.id)).single.project.id,
      copy.id,
    );
    expect(
      (await repository.listRestorePoints(current.id)).map((p) => p.id),
      sourceHistory.map((p) => p.id),
    );
    await repository.delete(current.id);
    expect(await repository.load(current.id), isNull);
    expect(await repository.listRestorePoints(current.id), isEmpty);
    expect(await Directory('${root.path}/${current.id}').exists(), isFalse);
    for (final survivor in [zipCopy, jsonCopy, editedCopy]) {
      expect((await repository.load(survivor.id))!.toJson(), survivor.toJson());
      expect(
        await repository.readAsset(survivor, survivor.assets.single.id),
        orderedEquals(_photoPng(2)),
      );
    }
    final copyPoint = (await repository.listRestorePoints(copy.id)).single;
    final restoredCopy = await repository.restorePoint(copy.id, copyPoint.id);
    expect(restoredCopy.name, copy.name);
    await repository.delete(copy.id);
    expect((await repository.load(zipCopy.id))!.toJson(), zipCopy.toJson());
    expect((await repository.load(jsonCopy.id))!.toJson(), jsonCopy.toJson());
  });

  for (final profile in [
    MakerDeviceProfiles.band8Pro,
    MakerDeviceProfiles.band9Pro,
    MakerDeviceProfiles.band10,
  ]) {
    test(
      '${profile.id} restores photo and crop pixels read back from actual candidate BIN',
      () async {
        final original = await withPhoto(project(profile: profile), 1);
        await repository.save(original);
        final originalBin = await buildPhoto(original);
        final current = await withPhoto(
          original.copyWith(name: 'changed photo'),
          2,
          crop: const MakerImageCrop(zoom: 2, x: .8, y: .1),
        );
        await repository.save(current);
        final changedBin = await buildPhoto(current);
        expect(
          changedBin.previewPng,
          isNot(orderedEquals(originalBin.previewPng)),
        );
        expect(
          current.assets.single.sha256,
          isNot(original.assets.single.sha256),
        );
        final point = (await repository.listRestorePoints(current.id)).single;
        final restored = await MakerProjectRepository(rootDirectory: root)
            .restorePoint(current.id, point.id);
        final reopened = (await MakerProjectRepository(rootDirectory: root)
            .load(current.id))!;
        expect(reopened.toJson(), restored.toJson());
        expect(_content(reopened), _content(original));
        final result = await buildPhoto(reopened);
        final before = const MakerBinCompiler().inspect(
          originalBin.binary.bytes,
          targetId: profile.id,
        );
        final after = const MakerBinCompiler().inspect(
          result.binary.bytes,
          targetId: profile.id,
        );
        expect(after.name, original.name);
        expect(after.decodedScene.width, profile.width);
        expect(after.decodedScene.height, profile.height);
        expect(
          after.decodedScene.background.rgba,
          orderedEquals(before.decodedScene.background.rgba),
        );
        expect(
          after.decodedScene.preview.rgba,
          orderedEquals(before.decodedScene.preview.rgba),
        );
        expect(result.previewPng, orderedEquals(originalBin.previewPng));
        expect(
          result.embeddedPreviewPng,
          orderedEquals(originalBin.embeddedPreviewPng),
        );
        final report =
            jsonDecode(utf8.decode(result.reportJson)) as Map<String, dynamic>;
        expect(report['candidateOnly'], isTrue);
        expect(report['deviceValidated'], isFalse);
        expect(report['target']['id'], profile.id);
        expect(
          (await repository.listRestorePoints(current.id)).first.project
              .toJson(),
          current.toJson(),
        );
        final sampleRoot = Platform.environment['MAKER_RESTORE_SAMPLE_DIR'];
        if (sampleRoot != null && sampleRoot.isNotEmpty) {
          final directory = await Directory('$sampleRoot/${profile.id}')
              .create(recursive: true);
          for (final entry in [
            ('before', originalBin, original),
            ('current', changedBin, current),
            ('restored', result, restored),
          ]) {
            final prefix = '${directory.path}/${entry.$1}';
            await File('$prefix.candidate.bin')
                .writeAsBytes(entry.$2.binary.bytes);
            await File('$prefix.preview.png').writeAsBytes(entry.$2.previewPng);
            await File('$prefix.embedded.png')
                .writeAsBytes(entry.$2.embeddedPreviewPng);
            await File('$prefix.report.json').writeAsBytes(entry.$2.reportJson);
            await File('$prefix.project.json')
                .writeAsBytes(await repository.exportProjectJson(entry.$3));
          }
        }
      },
    );
  }
}
