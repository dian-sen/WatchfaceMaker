import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';

Map<String, dynamic> jsonOf(WatchfaceProject project) =>
    jsonDecode(jsonEncode(project.toJson())) as Map<String, dynamic>;
Uint8List jsonBytes(WatchfaceProject project) =>
    Uint8List.fromList(utf8.encode(jsonEncode(project.toJson())));
Uint8List zipFiles(Map<String, List<int>> files, {bool compress = false}) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.add(
      compress
          ? ArchiveFile.bytes(entry.key, entry.value)
          : ArchiveFile.noCompress(entry.key, entry.value.length, entry.value),
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

int signature(Uint8List bytes, int expected) {
  final data = ByteData.sublistView(bytes);
  for (var i = 0; i + 4 <= bytes.length; i++) {
    if (data.getUint32(i, Endian.little) == expected) return i;
  }
  throw StateError('signature not found');
}

void main() {
  late Directory directory;
  late MakerProjectRepository repository;
  WatchfaceProject project({String name = '测试'}) => WatchfaceProject.create(
    profile: MakerDeviceProfiles.band9,
    name: name,
    id: 'test-project',
    now: DateTime.utc(2026, 1, 2),
  );

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('maker-domain-');
    repository = MakerProjectRepository(rootDirectory: directory);
  });
  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test(
    'known profiles are canonical and BIN capabilities stay conservative',
    () {
      expect(
        [MakerDeviceProfiles.band9.width, MakerDeviceProfiles.band9.height],
        [192, 490],
      );
      expect(
        [
          MakerDeviceProfiles.band9Pro.width,
          MakerDeviceProfiles.band9Pro.height,
        ],
        [336, 480],
      );
      expect(
        MakerDeviceProfile.custom(
          id: 'band9',
          name: 'spoof',
          width: 192,
          height: 490,
        ),
        same(MakerDeviceProfiles.band9),
      );
      expect(
        () => MakerDeviceProfile.custom(
          id: 'band9',
          name: 'spoof',
          width: 336,
          height: 480,
        ),
        throwsFormatException,
      );
      final future = MakerDeviceProfile.custom(
        id: 'future-model',
        name: '未来机型',
        width: 300,
        height: 400,
      );
      expect(future.isKnown, isFalse);
      for (final profile in MakerDeviceProfiles.all) {
        expect(
          profile.binExportCapability,
          const {'band8pro', 'band9pro', 'band10'}.contains(profile.id)
              ? MakerExportCapability.candidate
              : MakerExportCapability.unavailable,
        );
        expect(profile.binExportReason, isNotEmpty);
      }
      expect(future.binExportCapability, MakerExportCapability.unavailable);
    },
  );

  test('all templates roundtrip, have immutable collections and fit known canvases', () {
    for (final profile in MakerDeviceProfiles.all) {
      for (final template in MakerTemplate.values) {
        final value = WatchfaceProject.create(
          profile: profile,
          template: template,
        );
        expect(
          WatchfaceProject.fromJson(jsonOf(value)).toJson(),
          value.toJson(),
        );
        expect(
          MakerDiagnostics.inspect(
            value,
          ).where((issue) => issue.severity == MakerDiagnosticSeverity.error),
          isEmpty,
        );
        expect(() => value.components.clear(), throwsUnsupportedError);
      }
    }
  });

  test(
    'photo template leaves the subject area free and persists on both profiles',
    () async {
      for (final profile in MakerDeviceProfiles.all) {
        final photo = WatchfaceProject.create(
          profile: profile,
          template: MakerTemplate.photo,
        );
        final minimal = WatchfaceProject.create(profile: profile);
        MakerComponent time(WatchfaceProject p) =>
            p.components.firstWhere((c) => c.type == MakerComponentType.time);
        expect(time(photo).rect.y, closeTo(profile.height * .12, .001));
        expect(time(photo).rect.y, lessThan(time(minimal).rect.y));
        await repository.save(photo);
        final reopened = await MakerProjectRepository(rootDirectory: directory)
            .load(photo.id);
        expect(reopened!.toJson(), photo.toJson());
        final archive = await repository.exportProject(photo);
        final imported = await repository.importProject(archive);
        expect(time(imported).rect.toJson(), time(photo).rect.toJson());
        expect(imported.profile.id, profile.id);
        expect(imported.id, isNot(photo.id));
      }
    },
  );

  test(
    'image crop roundtrips, clamps source geometry and rejects invalid values',
    () {
      const crop = MakerImageCrop(zoom: 2, x: .2, y: .8);
      final json = crop.toJson();
      expect(
        MakerImageCrop.fromJson(Map<String, dynamic>.from(json)).toJson(),
        json,
      );
      final rect = crop.sourceRect(
        sourceWidth: 400,
        sourceHeight: 200,
        targetWidth: 200,
        targetHeight: 200,
      );
      expect(rect.width, 100);
      expect(rect.height, 100);
      expect(rect.x, 60);
      expect(rect.y, 80);
      expect(() => MakerImageCrop.fromJson({'zoom': 5}), throwsFormatException);
      expect(
        () => crop.sourceRect(
          sourceWidth: 0,
          sourceHeight: 1,
          targetWidth: 1,
          targetHeight: 1,
        ),
        throwsFormatException,
      );
    },
  );

  test('strict parser rejects future versions, unsafe IDs, bad numbers and duplicate IDs', () {
    for (final version in [0, 3, '1', 1.0, null]) {
      final json = jsonOf(project())..['schemaVersion'] = version;
      expect(() => WatchfaceProject.fromJson(json), throwsFormatException);
    }
    final traversal = jsonOf(project())..['id'] = '../escape';
    expect(() => WatchfaceProject.fromJson(traversal), throwsFormatException);
    final badBounds = jsonOf(project());
    (badBounds['components'] as List).first['rect']['width'] = double.infinity;
    expect(() => WatchfaceProject.fromJson(badBounds), throwsFormatException);
    final duplicate = jsonOf(project());
    (duplicate['components'] as List).add(
      (duplicate['components'] as List).first,
    );
    expect(() => WatchfaceProject.fromJson(duplicate), throwsFormatException);
  });

  test(
    'history ignores timestamps, tracks saved state and discards redo branches',
    () {
      final first = project();
      final history = ProjectHistory(first, maxEntries: 3);
      history.apply(first.copyWith(updatedAt: DateTime.utc(2030)));
      expect(history.canUndo, isFalse);
      history.apply(first.copyWith(name: 'one'));
      history.markSaved();
      history.apply(history.current.copyWith(name: 'two'));
      expect(history.isDirty, isTrue);
      expect(history.undo().name, 'one');
      expect(history.isDirty, isFalse);
      expect(history.redo().name, 'two');
      history.undo();
      history.apply(history.current.copyWith(name: 'branch'));
      expect(history.canRedo, isFalse);
      history.reset(first);
      expect(history.canUndo, isFalse);
      expect(history.isDirty, isFalse);
    },
  );

  test('diagnostics explain canvas bounds, missing images, package size and unknown models', () {
    final custom = MakerDeviceProfile.custom(
      id: 'future',
      name: 'Future',
      width: 192,
      height: 490,
    );
    final component = MakerComponent.create(
      type: MakerComponentType.image,
      profile: custom,
    ).copyWith(rect: const MakerRect(x: -1, y: 0, width: 200, height: 20));
    final value = project().copyWith(profile: custom, components: [component]);
    final codes = MakerDiagnostics.inspect(
      value,
      packageBytes: 9 * 1024 * 1024,
    ).map((issue) => issue.code);
    expect(
      codes,
      containsAll([
        'bin_export_unavailable',
        'unknown_profile',
        'out_of_bounds',
        'missing_asset',
        'package_large',
      ]),
    );
  });

  test('preview values and stable layer ordering remain predictable', () {
    final value = project();
    final time = value.components.firstWhere(
      (item) => item.type == MakerComponentType.time,
    );
    expect(time.displayText(now: DateTime(2026, 4, 3, 7, 5)), '07:05');
    final changed = value.moveLayer(time.id, -1);
    expect(changed.sortedComponents.first.id, time.id);
    final tied = changed.copyWith(
      components: changed.components
          .map((item) => item.copyWith(layer: 0))
          .toList(),
    );
    expect(
      tied.sortedComponents.map((item) => item.id),
      tied.components.map((item) => item.id),
    );
  });

  test(
    'save atomically replaces JSON and recovers the previous valid version',
    () async {
      final first = project(name: 'first');
      await repository.save(first);
      await repository.save(first.copyWith(name: 'second'));
      expect((await repository.load(first.id))!.name, 'second');
      await File('${directory.path}/${first.id}/project.json')
          .writeAsString('{broken');
      expect((await repository.load(first.id))!.name, 'first');
      expect((await repository.load(first.id))!.name, 'first');
      expect((await repository.listProjects()).single.name, 'first');
      expect(
        (await directory
            .list(recursive: true)
            .where((entry) => entry.path.endsWith('.part'))
            .toList()),
        isEmpty,
      );
      await repository.delete(first.id);
      expect(await repository.load(first.id), isNull);
    },
  );

  test(
    'unrecoverable files fail closed and invalid IDs never leave the root',
    () async {
      await repository.save(project());
      await File('${directory.path}/test-project/project.json')
          .writeAsString('[]');
      await expectLater(repository.load('test-project'), throwsFormatException);
      expect(await repository.listProjects(), isEmpty);
      await expectLater(repository.load('../escape'), throwsFormatException);
      await expectLater(
        repository.save(project().copyWith(id: '../escape')),
        throwsFormatException,
      );
    },
  );

  test('PNG/JPEG assets are copied, hashed, deduplicated and preserved in ZIP roundtrip', () async {
    final png = image.encodePng(image.Image(width: 12, height: 18));
    var value = await repository.addImage(
      project(),
      png,
      fileName: '../../not-a-path.png',
    );
    final asset = value.assets.single;
    final original = Uint8List.fromList(png);
    png.fillRange(0, png.length, 0);
    expect(await repository.readAsset(value, asset.id), original);
    value = await repository.addImage(value, original);
    expect(value.assets.length, 1);
    value = value.addComponent(
      MakerComponent.create(
        type: MakerComponentType.image,
        profile: value.profile,
      ).copyWith(assetId: asset.id),
    );
    final jpeg = image.encodeJpg(image.Image(width: 8, height: 9));
    value = await repository.addImage(value, jpeg);
    expect(value.assets.last.mimeType, 'image/jpeg');
    await repository.save(value);
    final exported = await repository.exportProject(value);
    final imported = await repository.importProject(exported);
    expect(imported.id, isNot(value.id));
    expect(
      imported.components.map((item) => item.toJson()),
      value.components.map((item) => item.toJson()),
    );
    expect(
      imported.assets.map((item) => item.toJson()),
      value.assets.map((item) => item.toJson()),
    );
    expect(await repository.readAsset(imported, asset.id), original);
    expect((await repository.listProjects()).length, 2);
    await File('${directory.path}/${value.id}/${asset.path}')
        .writeAsBytes([1, 2, 3]);
    await expectLater(repository.exportProject(value), throwsFormatException);
  });

  test('embedded JSON roundtrips photo bytes; legacy manifest-only JSON fails with repair guidance', () async {
    final original = project();
    final photo = image.encodePng(
      image.Image(width: 3, height: 4, numChannels: 4),
    );
    final withImage = await repository.addImage(
      original,
      photo,
      fileName: 'selfie.png',
    );
    await repository.save(withImage);
    final json = await repository.exportProjectJson(withImage);
    final decoded = jsonDecode(utf8.decode(json)) as Map<String, dynamic>;
    expect(decoded['embeddedAssets'], isA<Map<String, dynamic>>());
    final restored = await repository.importProject(json);
    expect(restored.id, isNot(withImage.id));
    expect(restored.assets.single.sha256, withImage.assets.single.sha256);
    expect(
      await repository.readAsset(restored, restored.assets.single.id),
      photo,
    );
    final reopened = await MakerProjectRepository(rootDirectory: directory)
        .load(restored.id);
    expect(
      await repository.readAsset(reopened!, reopened.assets.single.id),
      photo,
    );
    await expectLater(
      repository.importProject(
        Uint8List.fromList(utf8.encode(jsonEncode(withImage.toJson()))),
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          contains('JSON'),
        ),
      ),
    );
    expect((await repository.listProjects()).length, 2);
  });

  test('embedded JSON rejects tampered hashes, extra assets, wrong types and oversized manifest without partial writes', () async {
    final withImage = await repository.addImage(
      project(),
      image.encodePng(image.Image(width: 2, height: 3)),
    );
    final original = await repository.exportProjectJson(withImage);
    final base = jsonDecode(utf8.decode(original)) as Map<String, dynamic>;
    Uint8List encoded(Map<String, dynamic> value) =>
        Uint8List.fromList(utf8.encode(jsonEncode(value)));
    final variants = <Map<String, dynamic>>[];
    Map<String, dynamic> clone() =>
        jsonDecode(jsonEncode(base)) as Map<String, dynamic>;
    final hash = clone();
    (hash['assets'] as List).first['sha256'] = 'b' * 64;
    variants.add(hash);
    final extra = clone();
    (extra['embeddedAssets'] as Map)['undeclared'] = base64Encode([1]);
    variants.add(extra);
    final wrong = clone()..['embeddedAssets'] = [];
    variants.add(wrong);
    final malformed = clone();
    (malformed['embeddedAssets'] as Map)[withImage.assets.single.id] = '@@@@';
    variants.add(malformed);
    for (final invalid in variants) {
      await expectLater(
        repository.importProject(encoded(invalid)),
        throwsFormatException,
      );
    }
    expect(await repository.listProjects(), isEmpty);
    final small = MakerProjectRepository(
      rootDirectory: Directory('${directory.path}/limited'),
      limits: const MakerImportLimits(maxJsonBytes: 16),
    );
    await expectLater(small.importProject(original), throwsFormatException);
    expect(await small.listProjects(), isEmpty);
  });

  test(
    'plain JSON import gets a fresh ID and rejects missing embedded assets',
    () async {
      final original = project();
      final imported = await repository.importProject(jsonBytes(original));
      expect(imported.id, isNot(original.id));
      final withAsset = await repository.addImage(
        original,
        image.encodePng(image.Image(width: 2, height: 2)),
      );
      await expectLater(
        repository.importProject(jsonBytes(withAsset)),
        throwsFormatException,
      );
    },
  );

  test(
    'deflate project ZIP imports without depending on unbounded ZIP extraction',
    () async {
      final bytes = zipFiles({
        'project.json': jsonBytes(project()),
      }, compress: true);
      expect((await repository.importProject(bytes)).name, project().name);
    },
  );

  test(
    'ZIP rejects traversal, absolute paths, scripts and unlisted image entries',
    () async {
      final hash = 'a' * 64;
      for (final path in [
        '../escape',
        '/project.json',
        'assets/../../escape',
        'assets\\escape.png',
        'build.sh',
        'main.js',
        'assets/$hash.png',
      ]) {
        final bytes = zipFiles({
          'project.json': jsonBytes(project()),
          path: [1, 2, 3],
        });
        await expectLater(
          repository.importProject(bytes),
          throwsFormatException,
          reason: path,
        );
      }
      expect(await repository.listProjects(), isEmpty);
    },
  );

  test('ZIP rejects duplicate paths, symlinks, encrypted flags and header mismatches', () async {
    final valid = zipFiles({'project.json': jsonBytes(project())});
    final central = signature(valid, 0x02014b50);
    final link = Uint8List.fromList(valid);
    ByteData.sublistView(link)
        .setUint32(central + 38, 0xa1ff0000, Endian.little);
    await expectLater(repository.importProject(link), throwsFormatException);
    final encrypted = Uint8List.fromList(valid);
    final encryptedData = ByteData.sublistView(encrypted);
    encryptedData.setUint16(
      central + 8,
      encryptedData.getUint16(central + 8, Endian.little) | 1,
      Endian.little,
    );
    await expectLater(
      repository.importProject(encrypted),
      throwsFormatException,
    );
    final mismatch = Uint8List.fromList(valid);
    mismatch[30] = 0x78;
    await expectLater(
      repository.importProject(mismatch),
      throwsFormatException,
    );
    final duplicate = zipFiles({
      'project.json': jsonBytes(project()),
      'project.jsox': jsonBytes(project()),
    });
    final filename = ascii.encode('project.jsox');
    for (var i = 0; i + filename.length <= duplicate.length; i++) {
      if (List.generate(
        filename.length,
        (j) => duplicate[i + j] == filename[j],
      ).every((value) => value)) {
        duplicate[i + filename.length - 1] = 0x6e;
      }
    }
    await expectLater(
      repository.importProject(duplicate),
      throwsFormatException,
    );
    final corrupt = Uint8List.fromList(valid);
    final local = ByteData.sublistView(corrupt);
    final payload =
        30 +
        local.getUint16(26, Endian.little) +
        local.getUint16(28, Endian.little);
    corrupt[payload] ^= 1;
    await expectLater(repository.importProject(corrupt), throwsFormatException);
  });

  test('limits reject input, JSON depth, expanded size, image pixels and excess files', () async {
    final tiny = MakerProjectRepository(
      rootDirectory: directory,
      limits: const MakerImportLimits(maxInputBytes: 10),
    );
    await expectLater(tiny.importProject(Uint8List(11)), throwsFormatException);
    final deep = Uint8List.fromList(utf8.encode('${'[' * 33}0${']' * 33}'));
    await expectLater(repository.importProject(deep), throwsFormatException);
    final expanded = MakerProjectRepository(
      rootDirectory: directory,
      limits: const MakerImportLimits(maxExpandedBytes: 100),
    );
    await expectLater(
      expanded.importProject(zipFiles({'project.json': jsonBytes(project())})),
      throwsFormatException,
    );
    final pixels = MakerProjectRepository(
      rootDirectory: directory,
      limits: const MakerImportLimits(maxImagePixels: 10),
    );
    await expectLater(
      pixels.addImage(
        project(),
        image.encodePng(image.Image(width: 4, height: 4)),
      ),
      throwsFormatException,
    );
    final files = MakerProjectRepository(
      rootDirectory: directory,
      limits: const MakerImportLimits(maxFiles: 1),
    );
    await expectLater(
      files.importProject(
        zipFiles({
          'project.json': jsonBytes(project()),
          'build.sh': [0],
        }),
      ),
      throwsFormatException,
    );
    final ratio = MakerProjectRepository(
      rootDirectory: directory,
      limits: const MakerImportLimits(maxExpansionRatio: 1),
    );
    await expectLater(
      ratio.importProject(
        zipFiles({'project.json': jsonBytes(project())}, compress: true),
      ),
      throwsFormatException,
    );
    await expectLater(
      repository.addImage(
        project(),
        Uint8List.fromList(utf8.encode('<svg><script/></svg>')),
      ),
      throwsFormatException,
    );
  });

  test(
    'private storage rejects symbolic links without changing their destination',
    () async {
      if (Platform.isWindows) return;
      final outside = await Directory.systemTemp.createTemp('maker-outside-');
      try {
        await Link('${directory.path}/linked-project').create(outside.path);
        await expectLater(
          repository.save(project().copyWith(id: 'linked-project')),
          throwsA(isA<FileSystemException>()),
        );
        expect(await outside.list().toList(), isEmpty);
      } finally {
        await outside.delete(recursive: true);
      }
    },
  );
}
