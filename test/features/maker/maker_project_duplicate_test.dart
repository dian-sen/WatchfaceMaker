import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_export_service.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';

Map<String, Object?> _content(WatchfaceProject project) => project.toJson()
  ..remove('id')
  ..remove('name')
  ..remove('updatedAt');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);

  late Directory root;
  late MakerProjectRepository repository;

  WatchfaceProject project({
    String id = 'source-project',
    String name = '我的作品',
    MakerTemplate template = MakerTemplate.photo,
  }) => WatchfaceProject.create(
    profile: MakerDeviceProfiles.band9Pro,
    id: id,
    name: name,
    template: template,
    now: DateTime.utc(2021, 2, 3, 4, 5, 6),
  );

  File assetFile(WatchfaceProject value, MakerAsset asset) =>
      File('${root.path}/${value.id}/${asset.path}');

  Future<WatchfaceProject> withImages({String id = 'source-project'}) async {
    var value = project(id: id);
    value = await repository.addImage(
      value,
      image.encodePng(image.Image(width: 17, height: 11, numChannels: 4)),
    );
    value = await repository.addImage(
      value,
      image.encodePng(image.Image(width: 9, height: 13, numChannels: 4)),
    );
    final background = value.components.first.copyWith(
      assetId: value.assets.first.id,
      crop: const MakerImageCrop(zoom: 1.4, x: .15, y: .9),
    );
    final photo =
        MakerComponent.create(
          type: MakerComponentType.image,
          profile: value.profile,
          layer: 18,
        ).copyWith(
          id: 'photo-layer',
          assetId: value.assets.last.id,
          rect: const MakerRect(x: 13, y: 25, width: 77, height: 91),
          style: const MakerStyle(
            color: 0xFF345678,
            backgroundColor: 0x80445566,
            fontSize: 29,
            fontFamily: 'serif',
            bold: true,
            opacity: .75,
            alignment: 'left',
            cornerRadius: 6,
          ),
          visible: false,
          locked: true,
          crop: const MakerImageCrop(zoom: 2.25, x: .17, y: .82),
        );
    final text =
        MakerComponent.create(
          type: MakerComponentType.text,
          profile: value.profile,
          layer: 7,
        ).copyWith(
          id: 'text-layer',
          text: '已保存的文字',
          style: const MakerStyle(
            color: 0xFF99AA11,
            fontSize: 23,
            fontFamily: 'monospace',
            alignment: 'right',
          ),
        );
    value = value.copyWith(
      components: [background, ...value.components.skip(1), photo, text],
      updatedAt: DateTime.utc(2022, 3, 4),
    );
    await repository.save(value);
    return value;
  }

  Future<Set<String>> directoryNames() async => {
    await for (final entity in root.list(followLinks: false))
      if (entity is Directory) entity.path.split(Platform.pathSeparator).last,
  };

  Future<void> expectImages(
    WatchfaceProject value,
    Map<String, Uint8List> expected,
  ) async {
    for (final asset in value.assets) {
      final file = assetFile(value, asset);
      expect(
        await FileSystemEntity.type(file.path, followLinks: false),
        FileSystemEntityType.file,
      );
      expect(await file.readAsBytes(), orderedEquals(expected[asset.id]!));
      expect(
        await repository.readAsset(value, asset.id),
        orderedEquals(expected[asset.id]!),
      );
    }
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('maker-project-duplicate-');
    repository = MakerProjectRepository(rootDirectory: root);
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test(
    'duplicate reloads latest disk state and preserves every content field',
    () async {
      final stale = await withImages();
      final oldManifest = File('${root.path}/${stale.id}/project.json');
      final latest = stale.copyWith(
        name: '磁盘上的最新工程',
        profile: MakerDeviceProfile.custom(
          id: 'custom-copy-profile',
          name: '自定义尺寸',
          width: 360,
          height: 520,
        ),
        components: [
          for (final component in stale.components)
            if (component.id == 'text-layer')
              component.copyWith(text: '磁盘上的最新文字', locked: true)
            else
              component,
        ],
        updatedAt: DateTime.utc(2023, 4, 5),
      );
      await MakerProjectRepository(rootDirectory: root).save(latest);
      final sourceManifest = await oldManifest.readAsBytes();
      final images = <String, Uint8List>{
        for (final asset in latest.assets)
          asset.id: await assetFile(latest, asset).readAsBytes(),
      };

      final before = DateTime.now().toUtc();
      final copy = await repository.duplicate(stale.id);
      final after = DateTime.now().toUtc();

      expect(copy.id, isNot(stale.id));
      expect(isSafeMakerId(copy.id), isTrue);
      expect(copy.name, '磁盘上的最新工程 副本');
      expect(_content(copy), _content(latest));
      expect(copy.createdAt, stale.createdAt);
      expect(copy.updatedAt.isBefore(before), isFalse);
      expect(copy.updatedAt.isAfter(after), isFalse);
      expect(copy.updatedAt.isAfter(latest.updatedAt), isTrue);
      expect(await oldManifest.readAsBytes(), orderedEquals(sourceManifest));
      await expectImages(copy, images);
      await expectImages(latest, images);
      for (final asset in latest.assets) {
        expect(
          assetFile(copy, asset).path,
          isNot(assetFile(latest, asset).path),
        );
      }

      final reopened = await MakerProjectRepository(rootDirectory: root)
          .load(copy.id);
      expect(reopened, isNotNull);
      expect(reopened!.toJson(), copy.toJson());
      expect(
        (await repository.listProjects()).map((value) => value.id),
        unorderedEquals([latest.id, copy.id]),
      );
    },
  );

  final nameCases = <String, (String, String)>{
    'short name': ('作品', '作品 副本'),
    '18 Han characters': ('界' * 18, '界' * 17 + ' 副本'),
    '60 ASCII bytes': ('a' * 60, 'a' * 53 + ' 副本'),
    '13 emoji and two ASCII bytes': ('😀' * 13 + 'ab', '😀' * 13 + 'a 副本'),
    'emoji across the byte boundary': ('a' * 52 + '😀zz', 'a' * 52 + ' 副本'),
    '100 UTF-16 code units': ('a' * 96 + '😀zz', 'a' * 53 + ' 副本'),
    'exact 53-byte prefix': ('😀' * 13 + 'a', '😀' * 13 + 'a 副本'),
  };
  for (final entry in nameCases.entries) {
    test('duplicate name fits native metadata: ${entry.key}', () async {
      final (originalName, expectedName) = entry.value;
      final source = project(name: originalName, template: MakerTemplate.blank);
      await repository.save(source);
      final sourceManifest = File('${root.path}/${source.id}/project.json');
      final originalBytes = await sourceManifest.readAsBytes();

      final copy = await repository.duplicate(source.id);
      expect(copy.name, expectedName);
      expect(copy.name.length, lessThanOrEqualTo(100));
      expect(utf8.encode(copy.name).length, lessThanOrEqualTo(60));
      expect(utf8.decode(utf8.encode(copy.name)), copy.name);
      expect(
        copy.name.runes.any((rune) => rune >= 0xD800 && rune <= 0xDFFF),
        isFalse,
      );
      final reopened = await MakerProjectRepository(rootDirectory: root)
          .load(copy.id);
      expect(reopened, isNotNull);
      expect(reopened!.name, expectedName);
      expect((await repository.load(source.id))!.name, originalName);
      expect(await sourceManifest.readAsBytes(), orderedEquals(originalBytes));

      final result = await MakerBinExportService.build(
        reopened,
        targetId: reopened.profile.id,
        images: const {},
      );
      final inspected = const MakerBinCompiler().inspect(
        result.binary.bytes,
        targetId: reopened.profile.id,
      );
      expect(inspected.name, expectedName);
      expect(inspected.decodedScene.name, expectedName);
      final report =
          jsonDecode(utf8.decode(result.reportJson)) as Map<String, dynamic>;
      expect(report['candidate']['faceName'], expectedName);
      expect(report['candidateOnly'], isTrue);
      expect(report['deviceValidated'], isFalse);
    });
  }

  test(
    'edits and deletions in either project leave the other independent',
    () async {
      final source = await withImages();
      final copy = await repository.duplicate(source.id);
      final spareCopy = await repository.duplicate(source.id);
      final images = <String, Uint8List>{
        for (final asset in source.assets)
          asset.id: await assetFile(source, asset).readAsBytes(),
      };
      final copyText = copy.components.singleWhere(
        (value) => value.id == 'text-layer',
      );
      final editedCopy = copy
          .updateComponent(copyText.copyWith(text: '副本修改'))
          .copyWith(name: '副本的新名称');
      await repository.save(editedCopy);
      expect((await repository.load(source.id))!.toJson(), source.toJson());

      final sourceText = source.components.singleWhere(
        (value) => value.id == 'text-layer',
      );
      final editedSource = source
          .updateComponent(sourceText.copyWith(text: '原件修改'))
          .copyWith(name: '原件的新名称');
      await repository.save(editedSource);
      expect((await repository.load(copy.id))!.toJson(), editedCopy.toJson());
      expect(
        (await repository.load(spareCopy.id))!.toJson(),
        spareCopy.toJson(),
      );

      await repository.delete(copy.id);
      expect(await repository.load(copy.id), isNull);
      expect(await Directory('${root.path}/${copy.id}').exists(), isFalse);
      expect(
        (await repository.load(source.id))!.toJson(),
        editedSource.toJson(),
      );
      await expectImages(editedSource, images);

      await repository.delete(source.id);
      expect(await repository.load(source.id), isNull);
      expect(await Directory('${root.path}/${source.id}').exists(), isFalse);
      final survivor = await MakerProjectRepository(rootDirectory: root)
          .load(spareCopy.id);
      expect(survivor, isNotNull);
      expect(survivor!.toJson(), spareCopy.toJson());
      await expectImages(survivor, images);
      expect(await repository.exportProject(survivor), isNotEmpty);
      expect(await repository.exportProjectJson(survivor), isNotEmpty);
    },
  );

  test(
    'photo copy exports the same candidate pixels after source deletion',
    () async {
      var source = project();
      final pixels = image.Image(width: 48, height: 64);
      for (var y = 0; y < pixels.height; y++) {
        for (var x = 0; x < pixels.width; x++) {
          pixels.setPixelRgba(x, y, x * 5, y * 4, (x + y) * 2, 255);
        }
      }
      source = await repository.addImage(source, image.encodePng(pixels));
      source = source.updateComponent(
        source.components.first.copyWith(
          assetId: source.assets.single.id,
          crop: const MakerImageCrop(zoom: 1.5, x: .2, y: .8),
        ),
      );
      await repository.save(source);
      Future<ui.Image> loadPhoto(WatchfaceProject value) async {
        final bytes = await repository.readAsset(value, value.assets.single.id);
        expect(bytes, isNotNull);
        final codec = await ui.instantiateImageCodec(bytes!);
        try {
          return (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      }

      final originalPhoto = await loadPhoto(source);
      ui.Image? copiedPhoto;
      try {
        final original = await MakerBinExportService.build(
          source,
          targetId: source.profile.id,
          images: {source.assets.single.id: originalPhoto},
        );
        final copy = await repository.duplicate(source.id);
        await repository.delete(source.id);
        expect(await repository.load(source.id), isNull);
        final reopened = (await MakerProjectRepository(rootDirectory: root)
            .load(copy.id))!;
        copiedPhoto = await loadPhoto(reopened);
        final result = await MakerBinExportService.build(
          reopened,
          targetId: reopened.profile.id,
          images: {reopened.assets.single.id: copiedPhoto},
        );
        expect(result.binary.inspection.name, copy.name);
        expect(result.previewPng, orderedEquals(original.previewPng));
        expect(
          result.embeddedPreviewPng,
          orderedEquals(original.embeddedPreviewPng),
        );
        expect(
          result.decodedScene.numbers.map((n) => n.source),
          original.decodedScene.numbers.map((n) => n.source),
        );
        expect((await repository.load(copy.id))!.toJson(), copy.toJson());
      } finally {
        copiedPhoto?.dispose();
        originalPhoto.dispose();
      }
    },
  );

  for (final embeddedJson in [false, true]) {
    final format = embeddedJson ? 'embedded JSON' : 'ZIP';
    test(
      'duplicate survives $format roundtrip after source deletion',
      () async {
        final source = await withImages();
        final copy = await repository.duplicate(source.id);
        final images = <String, Uint8List>{
          for (final asset in copy.assets)
            asset.id: await assetFile(copy, asset).readAsBytes(),
        };
        await repository.delete(source.id);
        final encoded = embeddedJson
            ? await repository.exportProjectJson(copy)
            : await repository.exportProject(copy);
        final imported = await repository.importProject(encoded);
        expect(imported.id, isNot(copy.id));
        expect(imported.id, isNot(source.id));
        expect(imported.name, copy.name);
        expect(_content(imported), _content(copy));
        final reopened = await MakerProjectRepository(rootDirectory: root)
            .load(imported.id);
        expect(reopened, isNotNull);
        expect(reopened!.toJson(), imported.toJson());
        await expectImages(reopened, images);
      },
    );
  }

  test(
    'missing or invalid source IDs leave no partial project directories',
    () async {
      final source = project();
      await repository.save(source);
      final before = await directoryNames();
      for (final id in [
        'missing-source',
        '',
        '../escape',
        '/absolute',
        'x/y',
        'x' * 81,
      ]) {
        await expectLater(
          repository.duplicate(id),
          throwsFormatException,
          reason: id,
        );
        expect(await directoryNames(), before, reason: id);
      }
      expect((await repository.load(source.id))!.toJson(), source.toJson());
      expect(await repository.listProjects(), hasLength(1));
    },
  );

  for (final removeImage in [false, true]) {
    final damage = removeImage ? 'missing image' : 'corrupt image';
    test(
      '$damage fails without a copy and the queue still copies healthy sources',
      () async {
        final broken = await withImages(id: 'broken-source');
        final healthy = await withImages(id: 'healthy-source');
        final damagedFile = assetFile(broken, broken.assets.last);
        if (removeImage) {
          await damagedFile.delete();
        } else {
          final bytes = await damagedFile.readAsBytes();
          bytes[bytes.length ~/ 2] ^= 0xFF;
          await damagedFile.writeAsBytes(bytes, flush: true);
        }
        final before = await directoryNames();

        await expectLater(
          repository.duplicate(broken.id),
          throwsFormatException,
        );
        expect(await directoryNames(), before);
        final copy = await repository.duplicate(healthy.id);
        expect(copy.id, isNot(healthy.id));
        expect(_content(copy), _content(healthy));
        for (final asset in healthy.assets) {
          expect(
            await repository.readAsset(copy, asset.id),
            orderedEquals(await assetFile(healthy, asset).readAsBytes()),
          );
        }
        expect(await directoryNames(), {...before, copy.id});
      },
    );
  }

  test(
    'concurrent duplicate calls across repository instances get distinct IDs',
    () async {
      final source = await withImages();
      final another = MakerProjectRepository(rootDirectory: root);
      final copies = await Future.wait([
        for (var index = 0; index < 8; index++)
          (index.isEven ? repository : another).duplicate(source.id),
      ]);
      final ids = copies.map((value) => value.id).toSet();
      expect(ids, hasLength(8));
      expect(ids, isNot(contains(source.id)));
      for (final copy in copies) {
        expect(copy.name, '${source.name} 副本');
        expect(_content(copy), _content(source));
        final reopened = await MakerProjectRepository(rootDirectory: root)
            .load(copy.id);
        expect(reopened, isNotNull);
        expect(reopened!.toJson(), copy.toJson());
        for (final asset in source.assets) {
          expect(
            await repository.readAsset(reopened, asset.id),
            orderedEquals(await assetFile(source, asset).readAsBytes()),
          );
        }
      }
      expect(await directoryNames(), {source.id, ...ids});
      expect(await repository.listProjects(), hasLength(9));
    },
  );

  test(
    'all ten template component structures duplicate and reopen unchanged',
    () async {
      expect(MakerTemplate.values, hasLength(10));
      for (final template in MakerTemplate.values) {
        final source = project(
          id: 'template-${template.name}',
          template: template,
        );
        await repository.save(source);
        final copy = await repository.duplicate(source.id);
        expect(copy.name, '${source.name} 副本');
        expect(_content(copy), _content(source), reason: template.name);
        final reopened = await MakerProjectRepository(rootDirectory: root)
            .load(copy.id);
        expect(reopened, isNotNull, reason: template.name);
        expect(reopened!.toJson(), copy.toJson(), reason: template.name);
      }
      expect(await repository.listProjects(), hasLength(20));
    },
  );
}
