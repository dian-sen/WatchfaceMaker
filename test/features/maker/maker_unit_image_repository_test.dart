import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';

// Unit-image transactions and their real private files only. Rendering and
// firmware qualification belong to the other unit-image regression suites.
const _componentId = 'metric';
const _mib = 1024 * 1024;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('unit image repository persistence', () {
    for (final jpeg in [false, true]) {
      test('${jpeg ? 'JPEG' : 'PNG'} is decoded, saved and reopened', () async {
        await _withRepository((repository, root) async {
          final initial = _project();
          await repository.save(initial);
          final saved = await _snapshot(root);
          final input = _encodedUnit(jpeg: jpeg);
          final next = await repository.setUnitImage(
            initial,
            _componentId,
            input,
          );
          final component = _metric(next);
          final unit = component.unitImage!;
          final asset = _unitAsset(next);
          expect((unit.width, unit.height), (7, 9));
          expect(component.unitText, isNull);
          expect(component.effectiveUnitText, isEmpty);
          expect(component.leadingZero, isTrue);
          expect(component.digitImages, isNull);
          expect(component.style.toJson(), _metric(initial).style.toJson());
          expect(asset.mimeType, jpeg ? 'image/jpeg' : 'image/png');
          expect(asset.bytes, input.length);
          expect(asset.sha256, _hash(input));
          expect((asset.width, asset.height), (7, 9));
          expect(initial.assets, isEmpty);
          expect(_metric(initial).unitText, '%');
          expect(_metric(initial).unitImage, isNull);
          await _expectUnitBytes(repository, root, next, input);
          await _expectExistingFiles(root, saved);
          expect(await repository.listRestorePoints(initial.id), isEmpty);
          expect(
            _metric((await repository.load(initial.id))!).unitImage,
            isNull,
            reason: 'setUnitImage does not save the editor document',
          );

          await repository.save(next);
          final reopened = await MakerProjectRepository(rootDirectory: root)
              .load(next.id);
          expect(reopened!.toJson(), next.toJson());
          await _expectUnitBytes(repository, root, reopened, input);
          final points = await repository.listRestorePoints(next.id);
          expect(points, hasLength(1));
          expect(_metric(points.single.project).unitImage, isNull);
          expect(_metric(points.single.project).unitText, '%');
        });
      });
    }

    test(
      'caller-owned bytes are copied before awaiting repository IO',
      () async {
        await _withRepository((repository, root) async {
          final initial = _project();
          final input = _encodedUnit();
          final expected = Uint8List.fromList(input);
          final pending = repository.setUnitImage(initial, _componentId, input);
          input.fillRange(0, input.length, 0);
          final next = await pending;
          await _expectUnitBytes(repository, root, next, expected);
          expect(_unitAsset(next).sha256, _hash(expected));
        });
      },
    );

    test(
      'identical unit image reuses its asset without new files or history',
      () async {
        await _withRepository((repository, root) async {
          final bytes = _encodedUnit();
          final first = await repository.setUnitImage(
            _project(),
            _componentId,
            bytes,
          );
          await repository.save(first);
          final before = await _snapshot(root);
          final second = await repository.setUnitImage(
            first,
            _componentId,
            Uint8List.fromList(bytes),
          );
          expect(second.assets, hasLength(1));
          expect(
            _metric(second).unitImage!.toJson(),
            _metric(first).unitImage!.toJson(),
          );
          expect(await _snapshot(root), before);
          expect(await repository.listRestorePoints(first.id), isEmpty);
        });
      },
    );

    test(
      'one SHA shared by photo, digits and unit retains the original asset',
      () async {
        await _withRepository((repository, root) async {
          final bytes = _encodedUnit();
          final shared = await _sharedProject(repository, bytes);
          await repository.save(shared);
          final before = await _snapshot(root);
          final originalAsset = shared.assets.single;
          final next = await repository.setUnitImage(
            shared,
            _componentId,
            bytes,
          );
          expect(next.assets, hasLength(1));
          expect(_metric(next).unitImage!.assetId, originalAsset.id);
          expect(
            _metric(next).digitImages!.assetIds,
            List.filled(10, originalAsset.id),
          );
          expect(
            next.components.singleWhere((c) => c.id == 'photo').assetId,
            originalAsset.id,
          );
          expect(await _snapshot(root), before);
          await _expectUnitBytes(repository, root, next, bytes);

          final replacement = _encodedUnit(seed: 2);
          final changed = await repository.setUnitImage(
            next,
            _componentId,
            replacement,
          );
          expect(changed.assets, hasLength(2));
          expect(await repository.readAsset(changed, originalAsset.id), bytes);
          final cleared = changed.updateComponent(
            _metric(changed).copyWith(clearUnitImage: true, unitText: 'steps'),
          );
          await repository.save(cleared);
          expect(_metric(cleared).unitImage, isNull);
          expect(await repository.readAsset(cleared, originalAsset.id), bytes);
          expect(
            await repository.readAsset(cleared, _unitAsset(changed).id),
            replacement,
          );
          await _expectExistingFiles(root, {
            for (final entry in before.entries)
              if (entry.key.contains('/assets/')) entry.key: entry.value,
          });
        });
      },
    );

    for (final zip in [false, true]) {
      test(
        '${zip ? 'ZIP' : 'portable JSON'} imports into independent unit files',
        () async {
          await _withRepository((repository, root) async {
            final input = _encodedUnit(jpeg: !zip);
            final source = await repository.setUnitImage(
              _project(),
              _componentId,
              input,
            );
            await repository.save(source);
            final sourceFiles = await _snapshotProject(root, source.id);
            final payload = zip
                ? await repository.exportProject(source)
                : await repository.exportProjectJson(source);
            if (zip) {
              final archive = ZipDecoder().decodeBytes(payload);
              expect(
                archive.files.map((f) => f.name),
                unorderedEquals(['project.json', _unitAsset(source).path]),
              );
            } else {
              final json =
                  jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
              expect(json['embeddedAssets'], {
                _unitAsset(source).id: base64Encode(input),
              });
              expect(json.containsKey('localRestorePoints'), isFalse);
            }
            final restored = await repository.importProject(payload);
            expect(restored.id, isNot(source.id));
            expect(
              _metric(restored).unitImage!.toJson(),
              _metric(source).unitImage!.toJson(),
            );
            expect(await _snapshotProject(root, source.id), sourceFiles);
            expect(
              _unitFile(root, restored).absolute.path,
              isNot(_unitFile(root, source).absolute.path),
            );
            await _expectUnitBytes(repository, root, restored, input);
            expect(await repository.listRestorePoints(restored.id), isEmpty);
            await _unitFile(root, restored).writeAsBytes([1, 2, 3]);
            await _expectUnitBytes(repository, root, source, input);
            expect(await _snapshotProject(root, source.id), sourceFiles);
          });
        },
      );
    }

    for (final adapted in [false, true]) {
      test(
        '${adapted ? 'adapted copy' : 'duplicate'} owns its unit file and preserves source metadata',
        () async {
          await _withRepository((repository, root) async {
            final input = _encodedUnit();
            final source = await repository.setUnitImage(
              _project(),
              _componentId,
              input,
            );
            await repository.save(source);
            final sourceFiles = await _snapshotProject(root, source.id);
            final copy = adapted
                ? await repository.duplicateForProfile(
                    source.id,
                    profile: MakerDeviceProfiles.band8Pro,
                    expectedSource: source,
                  )
                : await repository.duplicate(source.id);
            expect(copy.id, isNot(source.id));
            expect(
              copy.profile.id,
              adapted ? MakerDeviceProfiles.band8Pro.id : source.profile.id,
            );
            expect(
              _metric(copy).unitImage!.toJson(),
              _metric(source).unitImage!.toJson(),
            );
            expect(
              (_unitAsset(copy).width, _unitAsset(copy).height),
              (7, 9),
              reason:
                  'canvas adaptation does not resize the original unit bitmap',
            );
            expect(
              _unitFile(root, copy).absolute.path,
              isNot(_unitFile(root, source).absolute.path),
            );
            await _expectUnitBytes(repository, root, copy, input);
            expect(await repository.listRestorePoints(copy.id), isEmpty);
            await _unitFile(root, copy).writeAsBytes([4, 5, 6]);
            await _expectUnitBytes(repository, root, source, input);
            expect(await _snapshotProject(root, source.id), sourceFiles);
          });
        },
      );
    }

    test(
      'replacement and clear-to-text can restore every saved unit source',
      () async {
        await _withRepository((repository, root) async {
          final firstBytes = _encodedUnit();
          final first = await repository.setUnitImage(
            _project(),
            _componentId,
            firstBytes,
          );
          await repository.save(first);
          final oldFiles = await _snapshotProject(root, first.id);
          final secondBytes = _encodedUnit(seed: 3, jpeg: true);
          final second = await repository.setUnitImage(
            first,
            _componentId,
            secondBytes,
          );
          await _expectExistingFiles(root, {
            for (final e in oldFiles.entries)
              if (e.key.startsWith('assets/')) '/${first.id}/${e.key}': e.value,
          });
          await repository.save(second);
          final cleared = second.updateComponent(
            _metric(second).copyWith(clearUnitImage: true, unitText: '步'),
          );
          await repository.save(cleared);
          final reopened = MakerProjectRepository(rootDirectory: root);
          expect(_metric((await reopened.load(first.id))!).unitImage, isNull);
          final points = await reopened.listRestorePoints(first.id);
          expect(points, hasLength(2));
          final old = points.singleWhere(
            (point) =>
                _metric(point.project).unitImage?.assetId ==
                _unitAsset(first).id,
          );
          final restored = await reopened.restorePoint(first.id, old.id);
          expect(_metric(restored).unitText, isNull);
          await _expectUnitBytes(reopened, root, restored, firstBytes);
          final later = (await reopened.listRestorePoints(first.id))
              .singleWhere(
                (point) =>
                    _metric(point.project).unitImage?.assetId ==
                    _unitAsset(second).id,
              );
          final restoredAgain = await reopened.restorePoint(first.id, later.id);
          await _expectUnitBytes(reopened, root, restoredAgain, secondBytes);
          expect(
            await reopened.readAsset(second, _unitAsset(first).id),
            firstBytes,
          );
          expect(
            await reopened.readAsset(second, _unitAsset(second).id),
            secondBytes,
          );
          final files = await _snapshotProject(root, first.id);
          expect(
            files.keys.where((path) => path.startsWith('assets/')),
            hasLength(2),
          );
          expect(files.keys.any((path) => path.endsWith('.part')), isFalse);
        });
      },
    );
  });

  _validationTests();
  _transactionTests();
}

MakerComponent _metric(WatchfaceProject project) =>
    project.components.singleWhere((component) => component.id == _componentId);

WatchfaceProject _project({
  MakerComponentType type = MakerComponentType.battery,
  bool locked = false,
  bool visible = true,
}) {
  final project = WatchfaceProject.create(
    profile: MakerDeviceProfiles.band10,
    template: MakerTemplate.blank,
    id: 'unit-image-project',
    name: 'Unit image IO regression',
    now: DateTime.utc(2026, 12, 5),
  );
  final numeric =
      type == MakerComponentType.battery || type == MakerComponentType.steps;
  return project.copyWith(
    components: [
      project.components.first,
      MakerComponent(
        id: _componentId,
        type: type,
        rect: const MakerRect(x: 20, y: 60, width: 160, height: 40),
        style: const MakerStyle(fontSize: 20, alignment: 'left'),
        layer: 1,
        leadingZero: numeric,
        unitText: numeric ? '%' : null,
        locked: locked,
        visible: visible,
      ),
    ],
  );
}

Uint8List _encodedUnit({
  int seed = 1,
  int width = 7,
  int height = 9,
  bool jpeg = false,
}) {
  final source = image.Image(width: width, height: height, numChannels: 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      source.setPixelRgba(
        x,
        y,
        (seed * 41 + x * 11) % 256,
        (seed * 59 + y * 17) % 256,
        (x * 13 + y * 23) % 256,
        (x + y) % 3 == 0 ? 96 : 255,
      );
    }
  }
  return Uint8List.fromList(
    jpeg ? image.encodeJpg(source, quality: 93) : image.encodePng(source),
  );
}

Future<void> _withRepository(
  Future<void> Function(MakerProjectRepository repository, Directory root)
  body, {
  MakerImportLimits limits = const MakerImportLimits(),
}) async {
  final root = await Directory.systemTemp.createTemp('maker-unit-image-');
  try {
    await body(
      MakerProjectRepository(rootDirectory: root, limits: limits),
      root,
    );
  } finally {
    await root.delete(recursive: true);
  }
}

String _hash(List<int> bytes) => crypto.sha256.convert(bytes).toString();

Future<Map<String, String>> _snapshot(Directory root) async {
  final files = <String, String>{};
  await for (final entry in root.list(recursive: true, followLinks: false)) {
    if (entry is File) {
      files[entry.path.substring(root.path.length).replaceAll('\\', '/')] =
          _hash(await entry.readAsBytes());
    }
  }
  return files;
}

Future<Map<String, String>> _snapshotProject(Directory root, String id) async {
  final prefix = '/$id/';
  return {
    for (final entry in (await _snapshot(root)).entries)
      if (entry.key.startsWith(prefix))
        entry.key.substring(prefix.length): entry.value,
  };
}

Future<void> _expectExistingFiles(
  Directory root,
  Map<String, String> expected,
) async {
  final actual = await _snapshot(root);
  for (final entry in expected.entries) {
    expect(actual[entry.key], entry.value, reason: 'retained ${entry.key}');
  }
}

MakerAsset _unitAsset(WatchfaceProject project) => project.assets.singleWhere(
  (asset) => asset.id == _metric(project).unitImage!.assetId,
);

File _unitFile(Directory root, WatchfaceProject project) =>
    File('${root.path}/${project.id}/${_unitAsset(project).path}');

Future<void> _expectUnitBytes(
  MakerProjectRepository repository,
  Directory root,
  WatchfaceProject project,
  Uint8List bytes,
) async {
  final asset = _unitAsset(project);
  expect(await repository.readAsset(project, asset.id), bytes);
  expect(await _unitFile(root, project).readAsBytes(), bytes);
  expect(_hash(bytes), asset.sha256);
  final files = await _snapshotProject(root, project.id);
  expect(files.keys.any((path) => path.endsWith('.part')), isFalse);
}

Future<WatchfaceProject> _sharedProject(
  MakerProjectRepository repository,
  Uint8List bytes,
) async {
  final withPhoto = await repository.addImage(_project(), bytes);
  final shared = withPhoto.copyWith(
    components: [
      ...withPhoto.components,
      MakerComponent(
        id: 'photo',
        type: MakerComponentType.image,
        rect: const MakerRect(x: 20, y: 150, width: 50, height: 60),
        assetId: withPhoto.assets.single.id,
        layer: 2,
      ),
    ],
  );
  return repository.setDigitImages(
    shared,
    _componentId,
    List.generate(10, (_) => Uint8List.fromList(bytes)),
  );
}

void _validationTests() {
  group('unit image validation before writing', () {
    test(
      'const descriptor, component copy and clear preserve unrelated fields',
      () {
        const unit = MakerUnitImage(
          assetId: 'unit-source',
          width: 1,
          height: 512,
        );
        expect(
          MakerUnitImage.fromJson(_jsonCopy(unit.toJson())).toJson(),
          unit.toJson(),
        );
        final original = _metric(_project())
            .copyWith(unitImage: unit, clearUnitText: true);
        final copied = original.copyWith(id: 'copy');
        expect(copied.unitImage, same(unit));
        expect(copied.unitText, isNull);
        expect(copied.effectiveUnitText, isEmpty);
        expect(copied.referencedAssetIds, contains('unit-source'));
        final cleared = copied.copyWith(clearUnitImage: true, unitText: '歩');
        expect(cleared.unitImage, isNull);
        expect(cleared.unitText, '歩');
        expect(cleared.style.toJson(), original.style.toJson());
        expect(cleared.leadingZero, original.leadingZero);
      },
    );

    test(
      'legacy omitted field remains compatible and explicit null is illegal',
      () async {
        await _withRepository((repository, root) async {
          await repository.save(_project());
          for (final schema in [1, 2]) {
            final json = _jsonCopy(_project().toJson());
            json['schemaVersion'] = schema;
            for (final component in json['components'] as List) {
              (component as Map).remove('unitImage');
            }
            final restored = await repository.importProject(_jsonBytes(json));
            expect(_metric(restored).unitImage, isNull);
            expect(_metric(restored).effectiveUnitText, '%');
          }
          final before = await _snapshot(root);
          final invalid = _jsonCopy(_project().toJson());
          (invalid['components'] as List).last['unitImage'] = null;
          expect(
            () => WatchfaceProject.fromJson(invalid),
            throwsFormatException,
          );
          for (final zip in [false, true]) {
            await expectLater(
              repository.importProject(
                zip
                    ? _zip({'project.json': _jsonBytes(invalid)})
                    : _jsonBytes(invalid),
              ),
              throwsFormatException,
            );
            expect(
              await _snapshot(root),
              before,
              reason:
                  'invalid unit JSON must not allocate a new project directory',
            );
          }
        });
      },
    );

    test('each unit source edge accepts 1 and 512 independently', () async {
      await _withRepository((repository, root) async {
        var project = _project();
        for (final size in [(1, 1), (512, 1), (1, 512), (512, 512)]) {
          final bytes = _encodedUnit(width: size.$1, height: size.$2);
          project = await repository.setUnitImage(project, _componentId, bytes);
          expect((
            _metric(project).unitImage!.width,
            _metric(project).unitImage!.height,
          ), size);
          await _expectUnitBytes(repository, root, project, bytes);
        }
        expect(project.assets, hasLength(4));
      });
    });

    test(
      '1 MiB inclusive accepts a valid PNG; one byte above adds no files',
      () async {
        await _withRepository((repository, root) async {
          final exact = _paddedPng(_encodedUnit(), _mib);
          expect(exact.length, _mib);
          final next = await repository.setUnitImage(
            _project(),
            _componentId,
            exact,
          );
          await repository.save(next);
          await _expectUnitBytes(repository, root, next, exact);
          await _rejectedWithoutWrites(
            repository,
            root,
            next,
            _paddedPng(_encodedUnit(seed: 2), _mib + 1),
            savedProject: next,
          );
        });
      },
    );

    test('empty, invalid, truncated, GIF, APNG and bad source dimensions leave no files', () async {
      await _withRepository((repository, root) async {
        final png = _encodedUnit();
        final animated = _insertPngChunk(
          png,
          'acTL',
          Uint8List(8)..buffer.asByteData().setUint32(0, 2),
        );
        for (final input in [
          Uint8List(0),
          Uint8List.fromList(utf8.encode('not an image')),
          Uint8List.fromList(png.sublist(0, png.length - 8)),
          Uint8List.fromList(image.encodeGif(image.Image(width: 7, height: 9))),
          animated,
          _encodedUnit(width: 513, height: 1),
          _encodedUnit(width: 1, height: 513, jpeg: true),
          _pngWithDimensions(png, 0, 9),
          _pngWithDimensions(png, 7, 0),
        ]) {
          await _rejectedWithoutWrites(repository, root, _project(), input);
        }
      });
    });

    for (final orientation in [6, 8]) {
      test(
        'EXIF $orientation changed decode dimensions reject in attach JSON and ZIP',
        () async {
          await _withRepository((repository, root) async {
            final jpeg = _encodedUnit(jpeg: true);
            // Exact APP1/TIFF tag; encoding an Image with EXIF can bake the tag.
            final app1 = <int>[
              0xff,
              0xe1,
              0,
              34,
              69,
              120,
              105,
              102,
              0,
              0,
              73,
              73,
              42,
              0,
              8,
              0,
              0,
              0,
              1,
              0,
              18,
              1,
              3,
              0,
              1,
              0,
              0,
              0,
              orientation,
              0,
              0,
              0,
              0,
              0,
              0,
              0,
            ];
            final input = Uint8List.fromList([
              jpeg[0],
              jpeg[1],
              ...app1,
              ...jpeg.sublist(2),
            ]);
            final decoded = image.decodeJpg(input)!;
            expect((decoded.width, decoded.height), (9, 7));
            await _rejectedWithoutWrites(repository, root, _project(), input);
            final asset = MakerAsset(
              id: 'rotated-unit',
              path: 'assets/${_hash(input)}.jpg',
              mimeType: 'image/jpeg',
              bytes: input.length,
              sha256: _hash(input),
              width: 7,
              height: 9,
            );
            final base = _project();
            final document = base
                .copyWith(assets: [asset])
                .updateComponent(
                  _metric(base).copyWith(
                    unitImage: const MakerUnitImage(
                      assetId: 'rotated-unit',
                      width: 7,
                      height: 9,
                    ),
                  ),
                );
            final before = await _snapshot(root);
            final portable = _jsonCopy(document.toJson())
              ..['embeddedAssets'] = {asset.id: base64Encode(input)};
            await expectLater(
              repository.importProject(_jsonBytes(portable)),
              throwsFormatException,
            );
            await expectLater(
              repository.importProject(
                _zip({
                  'project.json': _jsonBytes(_jsonCopy(document.toJson())),
                  asset.path: input,
                }),
              ),
              throwsFormatException,
            );
            expect(
              await _snapshot(root),
              before,
              reason:
                  'all entrances reject before publishing any asset or project',
            );
          });
        },
      );
    }

    test('locked, missing and all other source types reject, including hidden ones', () async {
      await _withRepository((repository, root) async {
        final bytes = _encodedUnit();
        await _rejectedWithoutWrites(
          repository,
          root,
          _project(locked: true),
          bytes,
        );
        await _rejectedWithoutWrites(
          repository,
          root,
          _project(),
          bytes,
          componentId: 'absent',
        );
        for (final type in MakerComponentType.values.where(
          (type) =>
              type != MakerComponentType.battery &&
              type != MakerComponentType.steps,
        )) {
          for (final visible in [false, true]) {
            await _rejectedWithoutWrites(
              repository,
              root,
              _project(type: type, visible: visible),
              bytes,
            );
          }
        }
        final steps = await repository.setUnitImage(
          _project(type: MakerComponentType.steps, visible: false),
          _componentId,
          bytes,
        );
        expect(_metric(steps).unitImage, isNotNull);
        expect(
          _metric(steps).visible,
          isFalse,
          reason: 'hidden eligible sources retain their authored unit',
        );
      });
    });

    test(
      'full project and hidden attachment metadata are checked before writing',
      () async {
        await _withRepository((repository, root) async {
          final bytes = _encodedUnit();
          final asset = _asset(bytes);
          final base = _project().copyWith(assets: [asset]);
          const unit = MakerUnitImage(
            assetId: 'declared-unit',
            width: 7,
            height: 9,
          );
          final wrongDimensions = base.updateComponent(
            _metric(base).copyWith(
              unitImage: const MakerUnitImage(
                assetId: 'declared-unit',
                width: 8,
                height: 9,
              ),
              clearUnitText: true,
            ),
          );
          final missingAsset = _project().updateComponent(
            _metric(_project()).copyWith(unitImage: unit, clearUnitText: true),
          );
          final conflictingText = base.updateComponent(
            const MakerComponent(
              id: _componentId,
              type: MakerComponentType.battery,
              rect: MakerRect(x: 20, y: 60, width: 160, height: 40),
              unitText: '%',
              unitImage: unit,
            ),
          );
          final hiddenInvalid = base.copyWith(
            components: [
              ...base.components,
              const MakerComponent(
                id: 'hidden-invalid-unit',
                type: MakerComponentType.text,
                rect: MakerRect(x: 10, y: 220, width: 50, height: 30),
                visible: false,
                unitImage: unit,
              ),
            ],
          );
          final oversized = base
              .copyWith(
                assets: [
                  MakerAsset(
                    id: asset.id,
                    path: asset.path,
                    mimeType: asset.mimeType,
                    bytes: _mib + 1,
                    sha256: asset.sha256,
                    width: asset.width,
                    height: asset.height,
                  ),
                ],
              )
              .updateComponent(
                _metric(base).copyWith(unitImage: unit, clearUnitText: true),
              );
          for (final invalid in [
            wrongDimensions,
            missingAsset,
            conflictingText,
            hiddenInvalid,
            oversized,
          ]) {
            await _rejectedWithoutWrites(
              repository,
              root,
              invalid,
              _encodedUnit(seed: 3),
            );
          }
        });
      },
    );

    test(
      'generic asset budget validates the complete result before any write',
      () async {
        await _withRepository((repository, root) async {
          final source = await repository.addImage(_project(), _encodedUnit());
          await repository.save(source);
          await _rejectedWithoutWrites(
            repository,
            root,
            source,
            _encodedUnit(seed: 2),
            savedProject: source,
          );
        }, limits: const MakerImportLimits(maxAssets: 1));
      },
    );

    test('same SHA cannot conceal metadata mismatch or overwrite corrupt old bytes', () async {
      await _withRepository((repository, root) async {
        final bytes = _encodedUnit();
        final source = await _sharedProject(repository, bytes);
        await repository.save(source);
        final asset = source.assets.single;
        final wrong = source.copyWith(
          assets: [
            MakerAsset(
              id: asset.id,
              path: asset.path,
              mimeType: asset.mimeType,
              bytes: asset.bytes,
              sha256: asset.sha256,
              width: asset.width + 1,
              height: asset.height,
            ),
          ],
        );
        await _rejectedWithoutWrites(
          repository,
          root,
          wrong,
          bytes,
          savedProject: source,
        );
        final file = File('${root.path}/${source.id}/${asset.path}');
        await file.writeAsBytes([9, 8, 7]);
        final before = await _snapshot(root);
        await expectLater(
          repository.setUnitImage(source, _componentId, bytes),
          throwsFormatException,
        );
        expect(
          await _snapshot(root),
          before,
          reason:
              'failed unit attachment may not heal or delete an existing file',
        );
      });
    });
  });
}

Map<String, dynamic> _jsonCopy(Map<String, Object?> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

Uint8List _jsonBytes(Map<String, dynamic> value) =>
    Uint8List.fromList(utf8.encode(jsonEncode(value)));

Uint8List _zip(Map<String, Uint8List> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    archive.add(
      ArchiveFile.noCompress(entry.key, entry.value.length, entry.value),
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

MakerAsset _asset(Uint8List bytes) => MakerAsset(
  id: 'declared-unit',
  path: 'assets/${_hash(bytes)}.png',
  mimeType: 'image/png',
  bytes: bytes.length,
  sha256: _hash(bytes),
  width: 7,
  height: 9,
);

Future<void> _rejectedWithoutWrites(
  MakerProjectRepository repository,
  Directory root,
  WatchfaceProject project,
  Uint8List input, {
  String componentId = _componentId,
  WatchfaceProject? savedProject,
}) async {
  await repository.save(savedProject ?? _project());
  final before = await _snapshot(root);
  final original = jsonEncode(project.toJson());
  var accepted = false;
  await expectLater(
    repository.setUnitImage(
      project,
      componentId,
      input,
      accept: (_) {
        accepted = true;
        return true;
      },
    ),
    throwsFormatException,
  );
  expect(accepted, isFalse);
  expect(jsonEncode(project.toJson()), original);
  expect(
    await _snapshot(root),
    before,
    reason: 'rejection retains every manifest, restore point and source file',
  );
}

// Valid ancillary chunks preserve decoding while exercising exact byte limits.
Uint8List _pngChunk(String type, Uint8List payload) {
  final bytes = Uint8List(payload.length + 12);
  final data = ByteData.sublistView(bytes);
  data.setUint32(0, payload.length);
  bytes.setRange(4, 8, ascii.encode(type));
  bytes.setRange(8, 8 + payload.length, payload);
  data.setUint32(
    8 + payload.length,
    getCrc32(bytes.sublist(4, 8 + payload.length)),
  );
  return bytes;
}

Uint8List _insertPngChunk(Uint8List png, String type, Uint8List payload) =>
    Uint8List.fromList([
      ...png.sublist(0, 33),
      ..._pngChunk(type, payload),
      ...png.sublist(33),
    ]);

Uint8List _paddedPng(Uint8List png, int byteCount) =>
    _insertPngChunk(png, 'npAD', Uint8List(byteCount - png.length - 12));

Uint8List _pngWithDimensions(Uint8List png, int width, int height) {
  final bytes = Uint8List.fromList(png);
  final data = ByteData.sublistView(bytes);
  data.setUint32(16, width);
  data.setUint32(20, height);
  data.setUint32(29, getCrc32(bytes.sublist(12, 29)));
  return bytes;
}

void _transactionTests() {
  group('unit image transaction cancellation', () {
    test(
      'already stale input returns before opening the repository or accepting',
      () async {
        await _withRepository((repository, root) async {
          final initial = _project();
          final before = await _snapshot(root);
          var accepts = 0;
          final result = await repository.setUnitImage(
            initial,
            _componentId,
            _encodedUnit(),
            isCurrent: () => false,
            accept: (_) {
              accepts++;
              return true;
            },
          );
          expect(result, same(initial));
          expect(accepts, 0);
          expect(await _snapshot(root), before);
        });
      },
    );

    test('stale while queued behind a real lock leaves files and history unchanged', () async {
      await _withRepository((repository, root) async {
        final initial = _project();
        await repository.save(initial);
        final before = await _snapshot(root);
        final gate = _IoGate();
        final ops = _FileOps(beforeClose: gate);
        var current = true, accepts = 0;
        Future<WatchfaceProject>? queued;
        final holding = IOOverrides.runWithIOOverrides(
          () => repository.load(initial.id),
          ops,
        );
        await _whileAtGate(holding, gate, () async {
          expect(ops.lockHeld, isTrue);
          queued = MakerProjectRepository(rootDirectory: root).setUnitImage(
            initial,
            _componentId,
            _encodedUnit(),
            isCurrent: () => current,
            accept: (_) {
              accepts++;
              return true;
            },
          );
          current = false;
        });
        expect(await queued!, same(initial));
        expect(accepts, 0);
        expect(await _snapshot(root), before);
      });
    });

    test(
      'stale after an existing asset read preserves shared photo and digits',
      () async {
        await _withRepository((repository, root) async {
          final bytes = _encodedUnit();
          final initial = await _sharedProject(repository, bytes);
          await repository.save(initial);
          final before = await _snapshot(root);
          final gate = _IoGate();
          final ops = _FileOps(afterRead: gate);
          var current = true, accepts = 0;
          final pending = IOOverrides.runWithIOOverrides(
            () => repository.setUnitImage(
              initial,
              _componentId,
              bytes,
              isCurrent: () => current,
              accept: (_) {
                accepts++;
                return true;
              },
            ),
            ops,
          );
          final result = await _whileAtGate(pending, gate, () async {
            expect(ops.assetReads, greaterThan(0));
            expect(ops.lockHeld, isTrue);
            current = false;
          });
          expect(result, same(initial));
          expect(accepts, 0);
          expect(ops.assetWrites, 0);
          expect(await _snapshot(root), before);
          expect(
            await repository.readAsset(initial, initial.assets.single.id),
            bytes,
          );
        });
      },
    );

    test(
      'stale after a completed unit write rolls back only the new file',
      () async {
        await _withRepository((repository, root) async {
          final oldBytes = _encodedUnit();
          final initial = await _sharedProject(repository, oldBytes);
          await repository.save(initial);
          final before = await _snapshot(root);
          final bytes = _encodedUnit(seed: 4);
          final gate = _IoGate();
          final ops = _FileOps(afterRename: gate);
          var current = true, accepts = 0;
          final pending = IOOverrides.runWithIOOverrides(
            () => repository.setUnitImage(
              initial,
              _componentId,
              bytes,
              isCurrent: () => current,
              accept: (_) {
                accepts++;
                return true;
              },
            ),
            ops,
          );
          final result = await _whileAtGate(pending, gate, () async {
            expect(ops.assetWrites, 1);
            expect(
              File('${root.path}/${initial.id}/assets/${_hash(bytes)}.png')
                  .readAsBytesSync(),
              bytes,
            );
            expect(
              File('${root.path}/${initial.id}/${initial.assets.single.path}')
                  .readAsBytesSync(),
              oldBytes,
            );
            current = false;
          });
          expect(result, same(initial));
          expect(accepts, 0);
          expect(await _snapshot(root), before);
          expect(
            await repository.readAsset(initial, initial.assets.single.id),
            oldBytes,
          );
        });
      },
    );

    for (final reuse in [false, true]) {
      test(
        'accept false ${reuse ? 'retains a reused' : 'removes only a new'} unit file',
        () async {
          await _withRepository((repository, root) async {
            final oldBytes = _encodedUnit();
            final initial = await _sharedProject(repository, oldBytes);
            await repository.save(initial);
            final before = await _snapshot(root);
            final input = reuse ? oldBytes : _encodedUnit(seed: 2);
            final ops = _FileOps();
            var accepts = 0;
            final result = await IOOverrides.runWithIOOverrides(
              () => repository.setUnitImage(
                initial,
                _componentId,
                input,
                accept: (next) {
                  accepts++;
                  expect(
                    ops.lockHeld,
                    isTrue,
                    reason:
                        'synchronous adoption belongs to the lock transaction',
                  );
                  expect(_unitFile(root, next).readAsBytesSync(), input);
                  expect(next.assets, hasLength(reuse ? 1 : 2));
                  return false;
                },
              ),
              ops,
            );
            expect(accepts, 1);
            expect(result, same(initial));
            expect(await _snapshot(root), before);
            expect(
              await repository.readAsset(initial, initial.assets.single.id),
              oldBytes,
            );
          });
        },
      );
    }

    test(
      'an acceptance exception rolls back the new unit but not prior assets',
      () async {
        await _withRepository((repository, root) async {
          final oldBytes = _encodedUnit();
          final initial = await _sharedProject(repository, oldBytes);
          await repository.save(initial);
          final before = await _snapshot(root);
          final failure = StateError('editor rejected unit adoption');
          await expectLater(
            repository.setUnitImage(
              initial,
              _componentId,
              _encodedUnit(seed: 2),
              accept: (_) => throw failure,
            ),
            throwsA(same(failure)),
          );
          expect(await _snapshot(root), before);
          expect(
            await repository.readAsset(initial, initial.assets.single.id),
            oldBytes,
          );
        });
      },
    );

    for (final failAt in ['staging', 'rename']) {
      test(
        '$failAt write failure cleans up new bytes and releases the lock',
        () async {
          await _withRepository((repository, root) async {
            final oldBytes = _encodedUnit();
            final initial = await _sharedProject(repository, oldBytes);
            await repository.save(initial);
            final before = await _snapshot(root);
            final input = _encodedUnit(seed: 5);
            final ops = _FileOps(failAt: failAt);
            var accepts = 0;
            await expectLater(
              IOOverrides.runWithIOOverrides(
                () => repository.setUnitImage(
                  initial,
                  _componentId,
                  input,
                  accept: (_) {
                    accepts++;
                    return true;
                  },
                ),
                ops,
              ),
              throwsA(isA<FileSystemException>()),
            );
            expect(ops.injectedFailure, isTrue);
            expect(accepts, 0);
            expect(ops.lockHeld, isFalse);
            expect(
              await _snapshot(root),
              before,
              reason: 'partial staging or renamed writes cannot orphan new unit files',
            );
            expect(
              await repository.readAsset(initial, initial.assets.single.id),
              oldBytes,
            );
            final retry = await repository.setUnitImage(
              initial,
              _componentId,
              input,
            );
            await _expectUnitBytes(repository, root, retry, input);
          });
        },
      );
    }

    test('accepted next survives isCurrent becoming false during awaited lock close', () async {
      await _withRepository((repository, root) async {
        final initial = _project();
        await repository.save(initial);
        final before = await _snapshot(root);
        final bytes = _encodedUnit();
        final gate = _IoGate();
        final ops = _FileOps(beforeClose: gate);
        var current = true, accepts = 0;
        WatchfaceProject? accepted;
        final pending = IOOverrides.runWithIOOverrides(
          () => repository.setUnitImage(
            initial,
            _componentId,
            bytes,
            isCurrent: () => current,
            accept: (next) {
              accepts++;
              expect(ops.lockHeld, isTrue);
              expect(_unitFile(root, next).readAsBytesSync(), bytes);
              accepted = next;
              return true;
            },
          ),
          ops,
        );
        final result = await _whileAtGate(pending, gate, () async {
          expect(accepts, 1);
          expect(accepted, isNotNull);
          expect(ops.lockHeld, isTrue);
          current = false;
        });
        expect(current, isFalse);
        expect(result, same(accepted));
        expect(result, isNot(same(initial)));
        expect(ops.lockHeld, isFalse);
        await _expectUnitBytes(repository, root, result, bytes);
        await _expectExistingFiles(root, before);
        expect(await repository.listRestorePoints(initial.id), isEmpty);
        expect(_metric((await repository.load(initial.id))!).unitImage, isNull);
        await repository.save(result);
        expect(
          _metric((await repository.load(initial.id))!).unitImage!.toJson(),
          _metric(result).unitImage!.toJson(),
        );
      });
    });
  });
}

// These hooks delegate to actual temporary-directory IO. Gates suspend after
// the observable operation, without timing sleeps or production test hooks.
final class _FileOps extends IOOverrides {
  _FileOps({this.afterRead, this.afterRename, this.beforeClose, this.failAt});
  final _IoGate? afterRead, afterRename, beforeClose;
  final String? failAt;
  int assetReads = 0, assetWrites = 0;
  bool lockHeld = false, injectedFailure = false;

  bool isAsset(String path) => path.replaceAll('\\', '/').contains('/assets/');

  @override
  File createFile(String path) => _ObservedFile(super.createFile(path), this);
}

class _ObservedFile implements File {
  _ObservedFile(this.delegate, this.ops);
  final File delegate;
  final _FileOps ops;

  @override
  String get path => delegate.path;
  @override
  Directory get parent => delegate.parent;
  @override
  Future<bool> exists() => delegate.exists();
  @override
  bool existsSync() => delegate.existsSync();
  @override
  Future<int> length() => delegate.length();
  @override
  Uint8List readAsBytesSync() => delegate.readAsBytesSync();
  @override
  Future<Uint8List> readAsBytes() => delegate.readAsBytes();
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      delegate.delete(recursive: recursive);

  @override
  Stream<List<int>> openRead([int? start, int? end]) async* {
    yield* delegate.openRead(start, end);
    if (ops.isAsset(path) && !path.endsWith('.part')) {
      ops.assetReads++;
      await ops.afterRead?.pause();
    }
  }

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async {
    final opened = await delegate.open(mode: mode);
    return path.replaceAll('\\', '/').endsWith('/.lock')
        ? _ObservedLock(opened, ops)
        : opened;
  }

  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) async {
    if (ops.isAsset(path)) {
      ops.assetWrites++;
      if (ops.failAt == 'staging') {
        await delegate.writeAsBytes(
          bytes.take(bytes.length ~/ 2).toList(),
          mode: mode,
          flush: flush,
        );
        ops.injectedFailure = true;
        throw FileSystemException('injected unit staging write failure', path);
      }
    }
    return delegate.writeAsBytes(bytes, mode: mode, flush: flush);
  }

  @override
  Future<File> rename(String newPath) async {
    final moved = await delegate.rename(newPath);
    if (ops.isAsset(newPath)) {
      if (ops.failAt == 'rename') {
        ops.injectedFailure = true;
        throw FileSystemException(
          'injected unit rename completion failure',
          newPath,
        );
      }
      await ops.afterRename?.pause();
    }
    return moved;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ObservedLock implements RandomAccessFile {
  _ObservedLock(this.delegate, this.ops);
  final RandomAccessFile delegate;
  final _FileOps ops;

  @override
  Future<RandomAccessFile> lock([
    FileLock mode = FileLock.exclusive,
    int start = 0,
    int end = -1,
  ]) async {
    await delegate.lock(mode, start, end);
    ops.lockHeld = true;
    return this;
  }

  @override
  Future<void> close() async {
    try {
      await ops.beforeClose?.pause();
    } finally {
      try {
        await delegate.close();
      } finally {
        ops.lockHeld = false;
      }
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _IoGate {
  final entered = Completer<void>();
  final _released = Completer<void>();
  bool _used = false;
  Future<void> pause() async {
    if (_used) return;
    _used = true;
    entered.complete();
    await _released.future;
  }

  void release() {
    if (!_released.isCompleted) _released.complete();
  }
}

Future<T> _whileAtGate<T>(
  Future<T> operation,
  _IoGate gate,
  Future<void> Function() whileBlocked,
) async {
  late T result;
  try {
    await Future.any<void>([
      gate.entered.future,
      operation.then<void>((_) => throw StateError('IO gate was not reached')),
    ]).timeout(const Duration(seconds: 10));
    await whileBlocked();
  } finally {
    gate.release();
    // Drain the operation even if a gate assertion fails before deleting files.
    result = await operation;
  }
  return result;
}
