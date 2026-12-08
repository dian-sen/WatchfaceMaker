import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:material_ui/material_ui.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_export_service.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_canvas.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';
import 'package:oronbox/src/features/maker/presentation/maker_text_metrics.dart';

const _profiles = [
  MakerDeviceProfiles.band8Pro,
  MakerDeviceProfiles.band9Pro,
  MakerDeviceProfiles.band10,
];
const _background = 0xff203040;
const _samples = [
  MakerPreviewData(
    hour: 0,
    minute: 0,
    second: 0,
    year: 1,
    month: 1,
    day: 1,
    battery: 0,
    steps: 0,
  ),
  MakerPreviewData(
    hour: 9,
    minute: 8,
    second: 7,
    year: 2026,
    month: 6,
    day: 5,
    battery: 7,
    steps: 42,
  ),
  MakerPreviewData(
    hour: 23,
    minute: 59,
    second: 59,
    year: 9999,
    month: 12,
    day: 31,
    battery: 100,
    steps: 999999,
  ),
];
// These budgets/source codes are independent of NativeSources and the adapter.
const _counts = {
  'hour': 2,
  'minute': 2,
  'second': 2,
  'year': 4,
  'month': 2,
  'day': 2,
  'battery': 3,
  'steps': 6,
};
const _codes = {
  'hour': (0x08, 0x11),
  'minute': (0x10, 0x11),
  'second': (0x18, 0x11),
  'year': (0x08, 0x12),
  'month': (0x10, 0x12),
  'day': (0x18, 0x12),
  'battery': (0x08, 0x41),
  'steps': (0x08, 0x21),
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);
  final evidence = <_Evidence>[];
  var registered = 0, passed = 0;
  void regression(String description, FutureOr<void> Function() body) {
    registered++;
    test(description, () async {
      await body();
      passed++;
    }, timeout: const Timeout(Duration(minutes: 5)));
  }

  tearDownAll(() async {
    final output = Platform.environment['MAKER_DIGIT_IMAGES_EVIDENCE_DIR'];
    // Failed, skipped and filtered executions cannot publish success evidence.
    if (output != null &&
        output.isNotEmpty &&
        passed == registered &&
        evidence.length == _profiles.length) {
      await _writeEvidence(output, evidence, passed);
    }
  });

  regression('legacy schema 1 and 2 omit digitImages and remain readable', () {
    for (final schema in [1, 2]) {
      final raw = _json(_project())..['schemaVersion'] = schema;
      final restored = WatchfaceProject.fromJson(raw);
      expect(restored.components.every((c) => c.digitImages == null), isTrue);
      expect(
        (restored.toJson()['components'] as List).every(
          (c) => !(c as Map).containsKey('digitImages'),
        ),
        isTrue,
      );
    }
  });
  regression('table snapshots ordered slots and permits repeated assets', () {
    final ids = List.generate(10, (i) => 'digit$i');
    final table = MakerDigitImages(assetIds: ids, width: 3, height: 5);
    ids[0] = 'changed';
    expect(table.assetIds.first, 'digit0');
    expect(() => table.assetIds.add('extra'), throwsUnsupportedError);
    final repeated = MakerDigitImages(
      assetIds: List.filled(10, 'same'),
      width: 1,
      height: 512,
    );
    repeated.validate();
    expect(
      MakerDigitImages.fromJson(Map<String, dynamic>.from(table.toJson()))
          .assetIds,
      table.assetIds,
    );
  });
  regression('table accepts inclusive source dimension boundaries', () {
    for (final dimensions in [(1, 1), (512, 512), (1, 512), (512, 1)]) {
      MakerDigitImages(
        assetIds: List.filled(10, 'digit'),
        width: dimensions.$1,
        height: dimensions.$2,
      ).validate();
    }
  });
  regression('table rejects missing and extra slots', () {
    for (final count in [0, 1, 9, 11]) {
      expect(
        () => MakerDigitImages(
          assetIds: List.filled(count, 'digit'),
          width: 3,
          height: 5,
        ).validate(),
        throwsFormatException,
      );
    }
  });
  regression(
    'table rejects malformed dimensions and unsafe asset identifiers',
    () {
      for (final pair in [(0, 5), (3, 0), (513, 5), (3, 513), (-1, 5)]) {
        expect(
          () => MakerDigitImages(
            assetIds: List.filled(10, 'digit'),
            width: pair.$1,
            height: pair.$2,
          ).validate(),
          throwsFormatException,
        );
      }
      for (final id in ['', '../digit', '/digit', r'..\digit']) {
        expect(
          () => MakerDigitImages(
            assetIds: List.filled(10, id),
            width: 3,
            height: 5,
          ).validate(),
          throwsFormatException,
        );
      }
      for (final value in [null, '3', 3.5, false]) {
        expect(
          () => MakerDigitImages.fromJson({
            'assetIds': List.filled(10, 'digit'),
            'width': value,
            'height': 5,
          }),
          throwsFormatException,
        );
      }
    },
  );
  regression('component rejects explicit null, malformed table and nonnumeric attachment', () {
    final component = _component(MakerComponentType.battery);
    for (final value in [
      null,
      [],
      'digits',
      3,
      {'assetIds': []},
    ]) {
      final raw = Map<String, dynamic>.from(component.toJson())
        ..['digitImages'] = value;
      expect(() => MakerComponent.fromJson(raw), throwsFormatException);
    }
    for (final type in [
      MakerComponentType.background,
      MakerComponentType.text,
      MakerComponentType.image,
    ]) {
      final c = _component(type).copyWith(digitImages: _table());
      expect(
        () => MakerComponent.fromJson(Map<String, dynamic>.from(c.toJson())),
        throwsFormatException,
      );
    }
  });
  regression(
    'project validates every declared slot and both source dimensions',
    () {
      final p = _metadataProject();
      for (final axis in ['width', 'height']) {
        final raw = _json(p);
        ((raw['assets'] as List).last as Map)[axis] = 6;
        expect(() => WatchfaceProject.fromJson(raw), throwsFormatException);
      }
      final missing = _json(p);
      (missing['assets'] as List).removeLast();
      expect(() => WatchfaceProject.fromJson(missing), throwsFormatException);
    },
  );
  regression('copy preserves and clear removes only the digit table', () {
    final c = _component(MakerComponentType.battery).copyWith(
      assetId: 'ordinary',
      digitImages: _table(),
      leadingZero: true,
      unitText: 'mAh',
    );
    final copied = c.copyWith(id: 'copy');
    expect(copied.digitImages, same(c.digitImages));
    expect(copied.referencedAssetIds.toList(), [
      'ordinary',
      ..._table().assetIds,
    ]);
    final cleared = copied.copyWith(clearDigitImages: true);
    expect(cleared.digitImages, isNull);
    expect(cleared.assetId, 'ordinary');
    expect(
      (cleared.leadingZero, cleared.unitText, cleared.style),
      (true, 'mAh', c.style),
    );
    expect(c.digitImages, isNotNull);
  });
  regression(
    'duplicating a component shares the immutable ordered table and assets',
    () {
      final p = _metadataProject();
      final duplicate = p.duplicateComponent(
        p.components.last.id,
        newId: 'duplicate',
      );
      expect(duplicate.assets, p.assets);
      expect(
        duplicate.components.last.digitImages,
        same(p.components.last.digitImages),
      );
      expect(
        duplicate.components.last.digitImages!.assetIds,
        p.components.last.digitImages!.assetIds,
      );
      expect(p.components, hasLength(2));
      expect(duplicate.components, hasLength(3));
    },
  );
  regression('project rejects one slot above 1 MiB independently of generic image allowance', () {
    final p = _metadataProject(sizes: [1024 * 1024 + 1, ...List.filled(9, 1)]);
    expect(() => WatchfaceProject.fromJson(_json(p)), throwsFormatException);
  });
  regression(
    'project charges repeated slots against the 8 MiB table allowance',
    () {
      final p = _metadataProject(repeated: true, sizes: [838861]);
      expect(() => WatchfaceProject.fromJson(_json(p)), throwsFormatException);
      WatchfaceProject.fromJson(
        _json(_metadataProject(repeated: true, sizes: [838860])),
      );
    },
  );
  regression(
    'project accepts exact per-image and whole-table byte boundaries',
    () {
      final p = _metadataProject(
        sizes: [...List.filled(7, 1024 * 1024), 1024 * 1024 - 2, 1, 1],
      );
      final restored = WatchfaceProject.fromJson(_json(p));
      expect(
        restored.assets.fold<int>(0, (sum, a) => sum + a.bytes),
        8 * 1024 * 1024,
      );
      expect(restored.components.last.digitImages!.assetIds, _table().assetIds);
    },
  );

  // Repository, image and real-BIN regressions are registered below.
  _repositoryRegressions(regression);
  _renderRegressions(regression);
  for (final profile in _profiles) {
    regression(
      '${profile.id}: actual BIN ordered groups, all RGBA cells and dynamic previews',
      () async {
        final fixture = await _fixture(profile);
        try {
          evidence.add(await _verifyCandidate(fixture));
        } finally {
          fixture.dispose();
        }
      },
    );
  }
}

typedef _Register = void Function(String, FutureOr<void> Function());

Map<String, dynamic> _json(WatchfaceProject p) =>
    jsonDecode(jsonEncode(p.toJson())) as Map<String, dynamic>;
MakerDigitImages _table({bool repeated = false}) => MakerDigitImages(
  assetIds: List.generate(10, (i) => 'digit${repeated ? 0 : i}'),
  width: 3,
  height: 5,
);
MakerComponent _component(
  MakerComponentType type, {
  String id = 'number',
  String? format,
}) => MakerComponent(
  id: id,
  type: type,
  rect: const MakerRect(x: 4, y: 20, width: 204, height: 48),
  layer: 1,
  format:
      format ??
      (type == MakerComponentType.time
          ? 'HH:mm'
          : type == MakerComponentType.date
          ? 'MM/dd'
          : ''),
  unitText:
      type == MakerComponentType.battery || type == MakerComponentType.steps
      ? ''
      : null,
  style: const MakerStyle(fontSize: 16, alignment: 'left'),
);
WatchfaceProject _project({
  MakerComponent? component,
  MakerDeviceProfile profile = MakerDeviceProfiles.band10,
}) {
  final p = WatchfaceProject.create(
    profile: profile,
    id: 'digits-project',
    name: 'Digit image regression',
    now: DateTime.utc(2026, 12, 4),
  );
  return p.copyWith(
    components: [
      p.components.first.copyWith(style: const MakerStyle(color: _background)),
      component ?? _component(MakerComponentType.battery),
    ],
  );
}

WatchfaceProject _metadataProject({bool repeated = false, List<int>? sizes}) {
  final assets = List.generate(repeated ? 1 : 10, (i) {
    final hash = crypto.sha256.convert([i]).toString();
    return MakerAsset(
      id: 'digit$i',
      path: 'assets/$hash.png',
      mimeType: 'image/png',
      bytes: sizes?[i] ?? 100,
      sha256: hash,
      width: 3,
      height: 5,
    );
  });
  final p = _project().copyWith(assets: assets);
  return p.updateComponent(
    p.components.last.copyWith(digitImages: _table(repeated: repeated)),
  );
}

// Asymmetric colors, mixed alpha and transparent holes make ordering, tinting,
// scaling and premultiplication mistakes visible. There is no font glyph oracle.
Uint8List _encodedDigit(
  int digit, {
  int width = 3,
  int height = 5,
  bool jpeg = false,
}) {
  final source = image.Image(width: width, height: height, numChannels: 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final alpha = x == 0 && y == 0
          ? 0
          : (x + y + digit) % 3 == 0
          ? 128
          : 255;
      source.setPixelRgba(
        x,
        y,
        31 + digit * 19,
        210 - digit * 13 + x * 2,
        41 + y * 29,
        alpha,
      );
    }
  }
  return Uint8List.fromList(
    jpeg ? image.encodeJpg(source, quality: 93) : image.encodePng(source),
  );
}

List<Uint8List> _encodedDigits({bool mixed = false}) =>
    List.generate(10, (i) => _encodedDigit(i, jpeg: mixed && i.isOdd));
Future<void> _withRepository(
  Future<void> Function(MakerProjectRepository, Directory) body, {
  MakerImportLimits limits = const MakerImportLimits(),
}) async {
  final root = await Directory.systemTemp.createTemp('maker-digit-images-');
  try {
    await body(
      MakerProjectRepository(rootDirectory: root, limits: limits),
      root,
    );
  } finally {
    await root.delete(recursive: true);
  }
}

Future<Map<String, String>> _snapshot(Directory root) async {
  final files = <String, String>{};
  await for (final entry in root.list(recursive: true, followLinks: false)) {
    if (entry is File) {
      files[entry.path.substring(root.path.length)] = crypto.sha256
          .convert(await entry.readAsBytes())
          .toString();
    }
  }
  return files;
}

Future<void> _rejectedWithoutWrites(
  MakerProjectRepository repository,
  Directory root,
  WatchfaceProject p,
  List<Uint8List> bytes, {
  String? componentId,
}) async {
  await repository.save(p);
  final before = await _snapshot(root);
  final original = jsonEncode(p.toJson());
  await expectLater(
    repository.setDigitImages(p, componentId ?? p.components.last.id, bytes),
    throwsFormatException,
  );
  expect(jsonEncode(p.toJson()), original);
  expect(
    await _snapshot(root),
    before,
    reason: 'Rejected input must leave manifest, history, and every asset byte unchanged',
  );
}

Uint8List _zip(Map<String, Uint8List> files) {
  final archive = Archive();
  for (final e in files.entries) {
    archive.add(ArchiveFile.noCompress(e.key, e.value.length, e.value));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void _repositoryRegressions(_Register regression) {
  regression('PNG table import preserves slot order and commits no manifest/history step', () async {
    await _withRepository((repository, root) async {
      final p = _project();
      await repository.save(p);
      final saved = await File('${root.path}/${p.id}/project.json')
          .readAsBytes();
      final bytes = _encodedDigits();
      final next = await repository.setDigitImages(
        p,
        p.components.last.id,
        bytes,
      );
      expect(p.assets, isEmpty);
      expect(p.components.last.digitImages, isNull);
      final table = next.components.last.digitImages!;
      expect((table.width, table.height), (3, 5));
      expect(next.assets, hasLength(10));
      for (var i = 0; i < 10; i++) {
        final asset = next.assets.singleWhere((a) => a.id == table.assetIds[i]);
        expect(asset.sha256, crypto.sha256.convert(bytes[i]).toString());
        expect(await repository.readAsset(next, asset.id), bytes[i]);
      }
      expect(
        await File('${root.path}/${p.id}/project.json').readAsBytes(),
        saved,
      );
      expect(await repository.listRestorePoints(p.id), isEmpty);
    });
  });
  regression(
    'mixed PNG and JPEG slots are decoded from bytes and keep correct MIME',
    () async {
      await _withRepository((repository, root) async {
        final p = _project(), bytes = _encodedDigits(mixed: true);
        final next = await repository.setDigitImages(
          p,
          p.components.last.id,
          bytes,
        );
        for (var i = 0; i < 10; i++) {
          final asset = next.assets.singleWhere(
            (a) => a.id == next.components.last.digitImages!.assetIds[i],
          );
          expect(asset.mimeType, i.isOdd ? 'image/jpeg' : 'image/png');
          expect((asset.width, asset.height), (3, 5));
        }
        await repository.save(next);
        expect(
          (await repository.load(next.id))!
              .components
              .last
              .digitImages!
              .assetIds,
          next.components.last.digitImages!.assetIds,
        );
      });
    },
  );
  regression('repeated slots deduplicate assets and reapplying identical table is a no-op', () async {
    await _withRepository((repository, root) async {
      final p = _project(), bytes = List.generate(10, (_) => _encodedDigit(4));
      final first = await repository.setDigitImages(
        p,
        p.components.last.id,
        bytes,
      );
      await repository.save(first);
      final before = await _snapshot(root);
      final again = await repository.setDigitImages(
        first,
        first.components.last.id,
        bytes,
      );
      expect(first.assets, hasLength(1));
      expect(first.components.last.digitImages!.assetIds.toSet(), hasLength(1));
      expect(again, same(first));
      expect(await _snapshot(root), before);
      expect(await repository.listRestorePoints(first.id), isEmpty);
    });
  });
  regression(
    'repository snapshots mutable bytes before awaiting the queue',
    () async {
      await _withRepository((repository, root) async {
        final p = _project(), bytes = _encodedDigits();
        final expected = bytes.map((b) => Uint8List.fromList(b)).toList();
        final pending = repository.setDigitImages(
          p,
          p.components.last.id,
          bytes,
        );
        for (final b in bytes) {
          b.fillRange(0, b.length, 0);
        }
        bytes.clear();
        final next = await pending;
        for (var i = 0; i < 10; i++) {
          expect(
            await repository.readAsset(
              next,
              next.components.last.digitImages!.assetIds[i],
            ),
            expected[i],
          );
        }
      });
    },
  );
  regression('replacement retains old assets for restore points and clear-to-font history', () async {
    await _withRepository((repository, root) async {
      final p = _project();
      final first = await repository.setDigitImages(
        p,
        p.components.last.id,
        _encodedDigits(),
      );
      await repository.save(first);
      final second = await repository.setDigitImages(
        first,
        first.components.last.id,
        _encodedDigits().reversed.toList(),
      );
      await repository.save(second);
      expect(second.assets, hasLength(10));
      final point = (await repository.listRestorePoints(p.id)).first;
      final restored = await repository.restorePoint(p.id, point.id);
      expect(
        restored.components.last.digitImages!.assetIds,
        first.components.last.digitImages!.assetIds,
      );
      final cleared = restored.updateComponent(
        restored.components.last.copyWith(clearDigitImages: true),
      );
      await repository.save(cleared);
      expect(
        (await repository.load(p.id))!.components.last.digitImages,
        isNull,
      );
      for (final asset in first.assets) {
        expect(await repository.readAsset(cleared, asset.id), isNotNull);
      }
    });
  });
  regression(
    'wrong file count leaves persisted bytes and project untouched',
    () async {
      await _withRepository((r, root) async {
        for (final count in [0, 9, 11]) {
          await _rejectedWithoutWrites(
            r,
            root,
            _project(),
            List.generate(count, (i) => _encodedDigit(i % 10)),
          );
        }
      });
    },
  );
  regression(
    'empty, truncated, spoofed and GIF slots fail before any write',
    () async {
      await _withRepository((r, root) async {
        final png = _encodedDigit(0);
        final gif = Uint8List.fromList(
          image.encodeGif(image.Image(width: 3, height: 5)),
        );
        for (final bad in [
          Uint8List(0),
          Uint8List.fromList(png.take(30).toList()),
          Uint8List.fromList(utf8.encode('not a PNG')),
          gif,
        ]) {
          final bytes = _encodedDigits()..[9] = bad;
          await _rejectedWithoutWrites(r, root, _project(), bytes);
        }
      });
    },
  );
  regression(
    'mixed dimensions and sources above 512 are rejected without leftovers',
    () async {
      await _withRepository((r, root) async {
        for (final bad in [
          _encodedDigit(9, width: 4),
          _encodedDigit(9, width: 513, height: 1),
          _encodedDigit(9, width: 1, height: 513),
        ]) {
          await _rejectedWithoutWrites(
            r,
            root,
            _project(),
            _encodedDigits()..[9] = bad,
          );
        }
      });
    },
  );
  regression(
    'input single-file and aggregate byte guards precede decoding/writes',
    () async {
      await _withRepository((r, root) async {
        await _rejectedWithoutWrites(
          r,
          root,
          _project(),
          _encodedDigits()..[9] = Uint8List(1024 * 1024 + 1),
        );
        await _rejectedWithoutWrites(
          r,
          root,
          _project(),
          List.generate(10, (_) => Uint8List(838861)),
        );
      });
    },
  );
  regression(
    'project asset budget validates the entire result before writing',
    () async {
      await _withRepository((r, root) async {
        await _rejectedWithoutWrites(r, root, _project(), _encodedDigits());
      }, limits: const MakerImportLimits(maxAssets: 9));
    },
  );
  regression(
    'locked, nonnumeric and missing targets have no repository side effects',
    () async {
      await _withRepository((r, root) async {
        for (final c in [
          _component(MakerComponentType.battery).copyWith(locked: true),
          _component(MakerComponentType.text),
        ]) {
          await _rejectedWithoutWrites(
            r,
            root,
            _project(component: c),
            _encodedDigits(),
          );
        }
        await _rejectedWithoutWrites(
          r,
          root,
          _project(),
          _encodedDigits(),
          componentId: 'missing',
        );
      });
    },
  );
  regression('cancelling while queued returns the original project and creates no assets', () async {
    await _withRepository((r, root) async {
      final p = _project();
      await r.save(p);
      final before = await _snapshot(root);
      var current = true;
      final queued = r.setDigitImages(
        p,
        p.components.last.id,
        _encodedDigits(),
        isCurrent: () => current,
      );
      current = false;
      expect(await queued, same(p));
      expect(await _snapshot(root), before);
    });
  });
  regression('cancelling after asset IO rolls back only new files and preserves old manifest', () async {
    await _withRepository((r, root) async {
      final initial = _project();
      final p = await r.setDigitImages(
        initial,
        initial.components.last.id,
        List.generate(10, (_) => _encodedDigit(4)),
      );
      await r.save(p);
      final before = await _snapshot(root);
      var observedWrite = false;
      final next = await r.setDigitImages(
        p,
        p.components.last.id,
        _encodedDigits(),
        isCurrent: () {
          final assetRoot = Directory('${root.path}/${p.id}/assets');
          if (assetRoot.existsSync() &&
              assetRoot
                      .listSync()
                      .whereType<File>()
                      .where((f) => !f.path.endsWith('.part'))
                      .length >
                  p.assets.length) {
            observedWrite = true;
            return false;
          }
          return true;
        },
      );
      expect(observedWrite, isTrue);
      expect(next, same(p));
      expect(await _snapshot(root), before);
    });
  });
  regression('rejecting synchronous acceptance rolls back ten written assets and keeps saved bytes', () async {
    await _withRepository((r, root) async {
      final p = _project();
      await r.save(p);
      final before = await _snapshot(root);
      final bytes = _encodedDigits();
      var acceptCalls = 0;
      final result = await r.setDigitImages(
        p,
        p.components.last.id,
        bytes,
        accept: (next) {
          acceptCalls++;
          expect(next, isNot(same(p)));
          expect(next.assets, hasLength(10));
          final slots = next.components.last.digitImages!.assetIds;
          for (var index = 0; index < 10; index++) {
            final asset = next.assets.singleWhere((a) => a.id == slots[index]);
            expect(
              File('${root.path}/${p.id}/${asset.path}').readAsBytesSync(),
              bytes[index],
              reason: 'accept observes all completed asset writes',
            );
          }
          expect(
            File('${root.path}/${p.id}/project.json').existsSync(),
            isTrue,
          );
          return false;
        },
      );
      expect(acceptCalls, 1);
      expect(result, same(p));
      expect(await _snapshot(root), before);
      expect(p.components.last.digitImages, isNull);
      expect(p.assets, isEmpty);
    });
  });
  regression('accepted synchronous handoff remains committed after current state changes', () async {
    await _withRepository((r, root) async {
      final p = _project();
      await r.save(p);
      final manifest = await File('${root.path}/${p.id}/project.json')
          .readAsBytes();
      final bytes = _encodedDigits();
      var current = true, acceptCalls = 0;
      WatchfaceProject? accepted;
      final result = await r.setDigitImages(
        p,
        p.components.last.id,
        bytes,
        isCurrent: () => current,
        accept: (next) {
          acceptCalls++;
          accepted = next;
          current = false;
          return true;
        },
      );
      expect(acceptCalls, 1);
      expect(current, isFalse);
      expect(accepted, isNotNull);
      expect(result, same(accepted));
      expect(result, isNot(same(p)));
      expect(result.assets, hasLength(10));
      for (var index = 0; index < 10; index++) {
        expect(
          await r.readAsset(
            result,
            result.components.last.digitImages!.assetIds[index],
          ),
          bytes[index],
        );
      }
      expect(
        await File('${root.path}/${p.id}/project.json').readAsBytes(),
        manifest,
        reason: 'acceptance publishes the in-memory edit; saving history remains separate',
      );
      expect(await r.listRestorePoints(p.id), isEmpty);
    });
  });
  for (final zip in [false, true]) {
    regression(
      '${zip ? 'ZIP' : 'embedded JSON'} round trip preserves all ten source files and order',
      () async {
        await _withRepository((r, root) async {
          final p = _project(), bytes = _encodedDigits(mixed: true);
          final attached = await r.setDigitImages(
            p,
            p.components.last.id,
            bytes,
          );
          await r.save(attached);
          final archive = zip
              ? await r.exportProject(attached)
              : await r.exportProjectJson(attached);
          final restored = await r.importProject(archive);
          expect(restored.id, isNot(attached.id));
          expect(
            restored.components.last.digitImages!.toJson(),
            attached.components.last.digitImages!.toJson(),
          );
          for (var i = 0; i < 10; i++) {
            expect(
              await r.readAsset(
                restored,
                restored.components.last.digitImages!.assetIds[i],
              ),
              bytes[i],
            );
          }
        });
      },
    );
    regression(
      '${zip ? 'ZIP' : 'JSON'} rejects digit byte budgets before creating an imported project',
      () async {
        await _withRepository((r, root) async {
          await r.save(_project());
          final before = await _snapshot(root);
          for (final p in [
            _metadataProject(sizes: [1048577, ...List.filled(9, 1)]),
            _metadataProject(repeated: true, sizes: [838861]),
          ]) {
            final raw = _json(p),
                payload = Uint8List.fromList(utf8.encode(jsonEncode(raw)));
            final input = zip ? _zip({'project.json': payload}) : payload;
            final budget = p.assets.first.bytes > 1048576 ? '1 MiB' : '8 MiB';
            await expectLater(
              r.importProject(input),
              throwsA(
                isA<FormatException>().having(
                  (e) => e.message,
                  'digit budget reason',
                  contains(budget),
                ),
              ),
            );
            expect(await _snapshot(root), before);
          }
        });
      },
    );
  }
}

Future<ui.Image> _loadImage(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    return (await codec.getNextFrame()).image;
  } finally {
    codec.dispose();
  }
}

Future<NativeRgbaImage> _pixels(ui.Image image) async {
  final data = (await image.toByteData(
    format: ui.ImageByteFormat.rawStraightRgba,
  ))!;
  return NativeRgbaImage(
    width: image.width,
    height: image.height,
    rgba: data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
}

Future<NativeRgbaImage> _decode(Uint8List bytes) async {
  final image = await _loadImage(bytes);
  try {
    return await _pixels(image);
  } finally {
    image.dispose();
  }
}

Future<ui.Image> _image(NativeRgbaImage source) async {
  final bytes = Uint8List.fromList(source.rgba);
  for (var at = 0; at < bytes.length; at += 4) {
    for (var channel = 0; channel < 3; channel++) {
      bytes[at + channel] = (bytes[at + channel] * bytes[at + 3] + 127) ~/ 255;
    }
  }
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: source.width,
      height: source.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    codec = await descriptor.instantiateCodec();
    return (await codec.getNextFrame()).image;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

Future<NativeRgbaImage> _raster(
  int width,
  int height,
  void Function(Canvas) draw,
) async {
  final recorder = ui.PictureRecorder();
  try {
    draw(Canvas(recorder));
  } catch (_) {
    recorder.endRecording().dispose();
    rethrow;
  }
  final picture = recorder.endRecording();
  ui.Image? image;
  try {
    image = await picture.toImage(width, height);
    return await _pixels(image);
  } finally {
    image?.dispose();
    picture.dispose();
  }
}

Future<NativeRgbaImage> _resize(
  NativeRgbaImage source,
  int width,
  int height,
) async {
  if (source.width == width && source.height == height) return source;
  final image = await _image(source);
  try {
    return await _raster(
      width,
      height,
      (canvas) => canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, source.width.toDouble(), source.height.toDouble()),
        Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
        Paint()..filterQuality = FilterQuality.high,
      ),
    );
  } finally {
    image.dispose();
  }
}

Future<Uint8List> _png(NativeRgbaImage source) async {
  final image = await _image(source);
  try {
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return Uint8List.fromList(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
  } finally {
    image.dispose();
  }
}

void _expectPixels(
  NativeRgbaImage actual,
  NativeRgbaImage expected,
  String label, {
  int tolerance = 2,
}) {
  expect(
    (actual.width, actual.height),
    (expected.width, expected.height),
    reason: label,
  );
  var mismatches = 0, maximum = 0;
  int? first;
  for (var at = 0; at < actual.rgba.length; at++) {
    final delta = (actual.rgba[at] - expected.rgba[at]).abs();
    if (delta > tolerance) {
      mismatches++;
      first ??= at;
      maximum = math.max(maximum, delta);
    }
  }
  expect(
    mismatches,
    0,
    reason:
        '$label: max channel error $maximum, first byte $first, tolerance $tolerance',
  );
}

final class _Fixture {
  const _Fixture(this.project, this.images, this.bytes);
  final WatchfaceProject project;
  final Map<String, ui.Image> images;
  final Map<String, Uint8List> bytes;
  void dispose() {
    for (final image in images.values) {
      image.dispose();
    }
  }
}

Future<_Fixture> _fixture(
  MakerDeviceProfile profile, {
  MakerComponent? only,
}) async {
  final bytes = <String, Uint8List>{
    for (var i = 0; i < 10; i++) 'digit$i': _encodedDigit(i),
  };
  final assets = [
    for (var i = 0; i < 10; i++)
      MakerAsset(
        id: 'digit$i',
        path: 'assets/${crypto.sha256.convert(bytes['digit$i']!)}.png',
        mimeType: 'image/png',
        bytes: bytes['digit$i']!.length,
        sha256: crypto.sha256.convert(bytes['digit$i']!).toString(),
        width: 3,
        height: 5,
      ),
  ];
  var p = _project(profile: profile).copyWith(assets: assets);
  if (only != null) {
    p = p.copyWith(
      components: [
        p.components.first,
        only.copyWith(digitImages: _table()),
      ],
    );
  } else {
    const rows = <(MakerComponentType, String, String, bool, String?)>[
      (MakerComponentType.time, 'HH:mm', 'left', false, null),
      (MakerComponentType.time, 'HH:mm:ss', 'center', false, null),
      (MakerComponentType.seconds, '', 'right', false, null),
      (MakerComponentType.date, 'yyyy-MM-dd', 'right', false, null),
      (MakerComponentType.date, 'dd/MM', 'left', false, null),
      (MakerComponentType.battery, '', 'center', true, 'mAh'),
      (MakerComponentType.steps, '', 'right', false, 'km'),
      (MakerComponentType.battery, '', 'left', false, ''),
      (MakerComponentType.steps, '', 'center', true, ''),
    ];
    p = p.copyWith(components: [p.components.first]);
    for (var i = 0; i < rows.length; i++) {
      final (type, format, alignment, padded, unit) = rows[i];
      p = p.addComponent(
        _component(type, id: 'row$i', format: format).copyWith(
          digitImages: _table(),
          layer: i + 1,
          leadingZero: padded,
          unitText: unit,
          rect: MakerRect(
            x: 4.25,
            y: 12.25 + i * 48,
            width: profile.width - 8.5,
            height: 36.5,
          ),
          style: MakerStyle(
            fontSize: 12.3,
            color: i.isEven ? 0x2011ee44 : 0xffe33189,
            opacity: i == 2
                ? 0
                : i == 3
                ? .01
                : i == 5
                ? .5
                : 1,
            alignment: alignment,
            digitSpacing: i % 3,
            bold: i == 4,
          ),
        ),
      );
    }
  }
  final images = <String, ui.Image>{};
  try {
    for (final e in bytes.entries) {
      images[e.key] = await _loadImage(e.value);
    }
  } catch (_) {
    for (final image in images.values) {
      image.dispose();
    }
    rethrow;
  }
  return _Fixture(p, images, bytes);
}

List<String> _sources(MakerComponent c) => switch (c.type) {
  MakerComponentType.time =>
    c.format.endsWith(':ss')
        ? ['hour', 'minute', 'second']
        : ['hour', 'minute'],
  MakerComponentType.seconds => ['second'],
  MakerComponentType.date =>
    c.format == 'yyyy-MM-dd'
        ? ['year', 'month', 'day']
        : c.format == 'dd/MM'
        ? ['day', 'month']
        : ['month', 'day'],
  MakerComponentType.battery => ['battery'],
  MakerComponentType.steps => ['steps'],
  _ => [],
};
String? _symbol(MakerComponent c) => switch (c.type) {
  MakerComponentType.time => ':',
  MakerComponentType.date => c.format == 'yyyy-MM-dd' ? '-' : '/',
  MakerComponentType.battery =>
    (c.unitText ?? '%').isEmpty ? null : c.unitText ?? '%',
  MakerComponentType.steps => (c.unitText ?? '').isEmpty ? null : c.unitText,
  _ => null,
};
TextPainter _markerPainter(MakerComponent c, String symbol) => TextPainter(
  text: TextSpan(
    text: symbol,
    style: TextStyle(
      fontFamily: c.style.fontFamily == 'sans'
          ? 'MakerSans'
          : c.style.fontFamily,
      fontSize: c.style.fontSize,
      height: 1,
      letterSpacing: 0,
      fontWeight: c.style.bold ? FontWeight.w700 : FontWeight.w400,
      color: Color(c.style.color).withValues(
        alpha: ((c.style.color >> 24) & 255) / 255 * c.style.opacity,
      ),
    ),
  ),
  textDirection: TextDirection.ltr,
  maxLines: 1,
)..layout();

final class _Metrics {
  _Metrics(this.component) {
    final symbol = _symbol(component);
    marker = symbol == null ? null : _markerPainter(component, symbol);
    height = math.max(
      component.style.fontSize.ceil(),
      marker?.height.ceil() ?? 0,
    );
    width =
        (height * component.digitImages!.width / component.digitImages!.height)
            .ceil();
    markerWidth = marker == null ? 0 : math.max(1, marker!.width.ceil());
    final sources = _sources(component);
    maximumWidth =
        sources.fold<int>(
          0,
          (sum, s) =>
              sum +
              _counts[s]! * width +
              (_counts[s]! - 1) * component.style.digitSpacing,
        ) +
        (sources.length == 1 ? (marker == null ? 0 : 1) : sources.length - 1) *
            markerWidth;
  }
  final MakerComponent component;
  late final TextPainter? marker;
  late final int width, height, markerWidth, maximumWidth;
  Size get required => Size(
    (maximumWidth +
            (_sources(component).length == 1 &&
                    component.style.alignment == 'center' &&
                    maximumWidth.isOdd
                ? 1
                : 0))
        .toDouble(),
    height.toDouble(),
  );
  void dispose() => marker?.dispose();
}

typedef _Sprite = ({double x, double y, NativeRgbaImage image});

final class _ExpectedNumber {
  const _ExpectedNumber(
    this.component,
    this.source,
    this.x,
    this.y,
    this.align,
    this.padded,
    this.digits,
    this.unit,
  );
  final MakerComponent component;
  final String source, align;
  final int x, y;
  final bool padded;
  final List<NativeRgbaImage> digits;
  final NativeRgbaImage? unit;
  int get count => _counts[source]!;
  int get spacing => component.style.digitSpacing;
}

final class _Oracle {
  const _Oracle(this.project, this.elements);
  final WatchfaceProject project;
  final List<Object> elements;
  List<_ExpectedNumber> get numbers =>
      elements.whereType<_ExpectedNumber>().toList();
  List<_Sprite> get statics => elements.whereType<_Sprite>().toList();
}

// This oracle uses original PNG pixels, independently measured marker painters,
// scalar source budgets and direct Canvas composition. It never calls the
// production text layout, rasterizer, adapter, or NativeSceneRenderer.
Future<_Oracle> _oracle(_Fixture fixture) async {
  final elements = <Object>[];
  for (final c in fixture.project.sortedComponents.where(
    (c) => c.visible && c.type != MakerComponentType.background,
  )) {
    final metrics = _Metrics(c);
    try {
      final glyphs = <NativeRgbaImage>[];
      for (final id in c.digitImages!.assetIds) {
        final source = await _decode(fixture.bytes[id]!);
        final image = await _image(source);
        try {
          glyphs.add(
            await _raster(
              metrics.width,
              metrics.height,
              (canvas) => canvas.drawImageRect(
                image,
                Rect.fromLTWH(
                  0,
                  0,
                  source.width.toDouble(),
                  source.height.toDouble(),
                ),
                Rect.fromLTWH(
                  0,
                  0,
                  metrics.width.toDouble(),
                  metrics.height.toDouble(),
                ),
                Paint()
                  ..filterQuality = FilterQuality.high
                  ..color = Color.fromRGBO(255, 255, 255, c.style.opacity),
              ),
            ),
          );
        } finally {
          image.dispose();
        }
      }
      final painter = metrics.marker;
      final marker = painter == null
          ? null
          : await _raster(
              metrics.markerWidth,
              metrics.height,
              (canvas) => painter.paint(canvas, Offset.zero),
            );
      final left = c.rect.x.round(), top = c.rect.y.round();
      final frameWidth = c.rect.right.round() - left,
          frameHeight = c.rect.bottom.round() - top;
      final y = top + ((frameHeight - metrics.height) / 2).round();
      final sources = _sources(c);
      if (sources.length == 1) {
        final half = (metrics.maximumWidth / 2).ceil();
        final x = switch (c.style.alignment) {
          'right' => left + frameWidth,
          'center' =>
            (left + frameWidth / 2)
                .round()
                .clamp(left + half, left + frameWidth - half)
                .toInt(),
          _ => left,
        };
        elements.add(
          _ExpectedNumber(
            c,
            sources.single,
            x,
            y,
            c.style.alignment,
            c.type == MakerComponentType.seconds || c.leadingZero,
            glyphs,
            marker,
          ),
        );
      } else {
        var x = switch (c.style.alignment) {
          'right' => left + frameWidth - metrics.maximumWidth,
          'center' => left + ((frameWidth - metrics.maximumWidth) / 2).round(),
          _ => left,
        };
        for (var index = 0; index < sources.length; index++) {
          final source = sources[index];
          elements.add(
            _ExpectedNumber(c, source, x, y, 'left', true, glyphs, null),
          );
          x +=
              _counts[source]! * metrics.width +
              (_counts[source]! - 1) * c.style.digitSpacing;
          if (index < sources.length - 1) {
            elements.add((x: x.toDouble(), y: y.toDouble(), image: marker!));
            x += marker.width;
          }
        }
      }
    } finally {
      metrics.dispose();
    }
  }
  return _Oracle(fixture.project, elements);
}

Future<NativeRgbaImage> _compose(_Oracle oracle, MakerPreviewData data) async {
  final sprites = <_Sprite>[];
  for (final element in oracle.elements) {
    if (element is _Sprite) {
      sprites.add(element);
      continue;
    }
    final n = element as _ExpectedNumber;
    var digits = '${_sourceValue(data, n.source)}';
    if (n.source == 'hour' && n.component.format.startsWith('hh')) {
      final hour = data.hour % 12;
      digits = '${hour == 0 ? 12 : hour}';
    }
    if (n.padded) digits = digits.padLeft(n.count, '0');
    final width =
        digits.length * n.digits.first.width +
        (digits.length - 1) * n.spacing +
        (n.unit?.width ?? 0);
    var x = switch (n.align) {
      'right' => n.x - width.toDouble(),
      'center' => n.x - width / 2,
      _ => n.x.toDouble(),
    };
    for (final digit in digits.codeUnits) {
      sprites.add((x: x, y: n.y.toDouble(), image: n.digits[digit - 48]));
      x += n.digits.first.width + n.spacing;
    }
    if (n.unit != null) {
      sprites.add((x: x - n.spacing, y: n.y.toDouble(), image: n.unit!));
    }
  }
  final images = <ui.Image>[];
  try {
    for (final s in sprites) {
      images.add(await _image(s.image));
    }
    return await _raster(
      oracle.project.profile.width,
      oracle.project.profile.height,
      (canvas) {
        canvas.drawColor(const Color(_background), BlendMode.src);
        for (var i = 0; i < sprites.length; i++) {
          canvas.drawImage(
            images[i],
            Offset(sprites[i].x, sprites[i].y),
            Paint(),
          );
        }
      },
    );
  } finally {
    for (final image in images) {
      image.dispose();
    }
  }
}

int _sourceValue(MakerPreviewData data, String source) => switch (source) {
  'hour' => data.hour,
  'minute' => data.minute,
  'second' => data.second,
  'year' => data.year,
  'month' => data.month,
  'day' => data.day,
  'battery' => data.battery,
  'steps' => data.steps,
  _ => throw ArgumentError.value(source, 'source'),
};

String _directDigits(
  MakerPreviewData data,
  MakerComponent component,
  String source,
  int count,
  bool padded,
) {
  var value = _sourceValue(data, source);
  if (source == 'hour' && component.format.startsWith('hh')) {
    value = value % 12 == 0 ? 12 : value % 12;
  }
  final text = '$value';
  return padded ? text.padLeft(count, '0') : text;
}

// Independent editing oracle: it starts from the encoded source files and draws
// each original sprite directly into its destination cell. It intentionally does
// not call MakerTextMetrics.paint, the scene adapter, or the production rasterizer.
Future<NativeRgbaImage> _directOriginalFallback(
  _Fixture fixture,
  MakerPreviewData data,
) async {
  final sourceImages = <String, ui.Image>{};
  try {
    for (final entry in fixture.bytes.entries) {
      sourceImages[entry.key] = await _loadImage(entry.value);
    }
    return await _raster(
      fixture.project.profile.width,
      fixture.project.profile.height,
      (canvas) {
        canvas.drawColor(const Color(_background), BlendMode.src);
        for (final c in fixture.project.sortedComponents.where(
          (c) => c.visible && c.type != MakerComponentType.background,
        )) {
          final table = c.digitImages;
          if (table == null) continue;
          final metrics = _Metrics(c);
          canvas.save();
          canvas.clipRect(
            Rect.fromLTWH(c.rect.x, c.rect.y, c.rect.width, c.rect.height),
          );
          try {
            final left = c.rect.x.round();
            final top = c.rect.y.round();
            final frameWidth = c.rect.right.round() - left;
            final frameHeight = c.rect.bottom.round() - top;
            final y = top + ((frameHeight - metrics.height) / 2).round();
            final sources = _sources(c);
            final paint = Paint()
              ..color = Color.fromRGBO(255, 255, 255, c.style.opacity)
              ..filterQuality = FilterQuality.high;
            void drawDigits(
              String text,
              double startX, {
              bool drawMarker = false,
            }) {
              var x = startX;
              for (var i = 0; i < text.length; i++) {
                final id = table.assetIds[text.codeUnitAt(i) - 48];
                final image = sourceImages[id]!;
                canvas.drawImageRect(
                  image,
                  Rect.fromLTWH(
                    0,
                    0,
                    image.width.toDouble(),
                    image.height.toDouble(),
                  ),
                  Rect.fromLTWH(
                    x,
                    y.toDouble(),
                    metrics.width.toDouble(),
                    metrics.height.toDouble(),
                  ),
                  paint,
                );
                x += metrics.width;
                if (i < text.length - 1) x += c.style.digitSpacing;
              }
              if (drawMarker && metrics.marker != null) {
                metrics.marker!.paint(canvas, Offset(x, y.toDouble()));
              }
            }

            if (sources.length == 1) {
              final source = sources.single;
              final text = _directDigits(
                data,
                c,
                source,
                _counts[source]!,
                c.type == MakerComponentType.seconds || c.leadingZero,
              );
              final actualWidth =
                  text.length * metrics.width +
                  (text.length - 1) * c.style.digitSpacing +
                  metrics.markerWidth;
              final halfWidth = (metrics.maximumWidth + 1) ~/ 2;
              var anchor = (left + frameWidth / 2).round();
              var x = left.toDouble();
              if (c.style.alignment == 'right') {
                x = (left + frameWidth - actualWidth).toDouble();
              } else if (c.style.alignment == 'center') {
                anchor = anchor
                    .clamp(left + halfWidth, left + frameWidth - halfWidth)
                    .toInt();
                x = anchor - actualWidth / 2;
              }
              drawDigits(text, x, drawMarker: true);
            } else {
              var x = (switch (c.style.alignment) {
                'right' => left + frameWidth - metrics.maximumWidth,
                'center' =>
                  left + ((frameWidth - metrics.maximumWidth) / 2).round(),
                _ => left,
              }).toDouble();
              for (var index = 0; index < sources.length; index++) {
                final source = sources[index];
                final text = _directDigits(
                  data,
                  c,
                  source,
                  _counts[source]!,
                  true,
                );
                drawDigits(text, x);
                x +=
                    _counts[source]! * metrics.width +
                    (_counts[source]! - 1) * c.style.digitSpacing;
                if (index < sources.length - 1) {
                  metrics.marker?.paint(canvas, Offset(x, y.toDouble()));
                  x += metrics.markerWidth;
                }
              }
            }
          } finally {
            metrics.dispose();
            canvas.restore();
          }
        }
      },
    );
  } finally {
    for (final image in sourceImages.values) {
      image.dispose();
    }
  }
}

Future<NativeRgbaImage> _fallback(_Fixture f, MakerPreviewData data) => _raster(
  f.project.profile.width,
  f.project.profile.height,
  (canvas) {
    MakerCanvasPainter(document: f.project, data: data, images: f.images).paint(
      canvas,
      Size(
        f.project.profile.width.toDouble(),
        f.project.profile.height.toDouble(),
      ),
    );
  },
);

void _renderRegressions(_Register regression) {
  regression(
    'custom metrics use source aspect, ceil font size and marker height',
    () async {
      for (final size in [1.1, 12.3, 23.7]) {
        for (final unit in ['', 'mAh', '步🦶']) {
          final c = _component(MakerComponentType.battery).copyWith(
            digitImages: _table(),
            unitText: unit,
            style: MakerStyle(
              fontSize: size,
              digitSpacing: 3,
              alignment: 'center',
            ),
          );
          final expected = _Metrics(c),
              actual = MakerTextMetrics.numberLayout(c)!;
          try {
            expect(
              (
                actual.digitWidth,
                actual.height,
                actual.markerWidth,
                actual.requiredWidth,
                actual.size,
              ),
              (
                expected.width,
                expected.height,
                expected.markerWidth,
                expected.required.width.toInt(),
                expected.required,
              ),
            );
          } finally {
            actual.dispose();
            expected.dispose();
          }
        }
      }
    },
  );
  regression('source RGB and alpha survive style color; only opacity scales digit alpha', () async {
    final base = _component(MakerComponentType.battery).copyWith(
      unitText: '',
      style: const MakerStyle(fontSize: 8, color: 0x0000ff00),
    );
    final fixture = await _fixture(MakerDeviceProfiles.band10, only: base);
    try {
      for (final opacity in [0.0, .5, 1.0]) {
        NativeSceneInput? previous;
        for (final color in [0x0000ff00, 0xffff0000]) {
          final c = fixture.project.components.last.copyWith(
            style: MakerStyle(fontSize: 8, color: color, opacity: opacity),
          );
          final p = fixture.project.updateComponent(c),
              f = _Fixture(p, fixture.images, fixture.bytes);
          final scene = await MakerSceneRasterizer.rasterize(
            p,
            nativeId: '123456789',
            images: fixture.images,
          );
          final oracle = await _oracle(f);
          for (var i = 0; i < 10; i++) {
            _expectPixels(
              scene.numbers.single.digits[i],
              oracle.numbers.single.digits[i],
              'intrinsic RGBA at opacity $opacity, digit $i',
            );
            if (previous != null) {
              _expectPixels(
                scene.numbers.single.digits[i],
                previous.numbers.single.digits[i],
                'style color must never tint digit $i',
                tolerance: 0,
              );
            }
          }
          if (opacity == 0) {
            expect(
              scene.numbers.single.digits.every((d) => _peakAlpha(d) == 0),
              isTrue,
            );
          }
          if (opacity == 1) {
            final source = await _decode(fixture.bytes['digit1']!);
            _expectPixels(
              scene.numbers.single.digits[1],
              await _resize(source, 5, 8),
              'original 3x5 source independently scaled to the legal 5x8 cell',
            );
          }
          previous = scene;
        }
      }
    } finally {
      fixture.dispose();
    }
  });
  regression('direct canvas fallback matches independent fractional-frame image layout', () async {
    final fixture = await _fixture(MakerDeviceProfiles.band10);
    try {
      for (final sample in _samples) {
        _expectPixels(
          await _fallback(fixture, sample),
          await _directOriginalFallback(fixture, sample),
          'direct original-sprite fallback sample ${sample.hour}/${sample.battery}/${sample.steps}',
        );
      }
    } finally {
      fixture.dispose();
    }
  });
  regression(
    'candidate refuses a missing source slot and resized loaded source',
    () async {
      final fixture = await _fixture(MakerDeviceProfiles.band10);
      try {
        final missing = Map<String, ui.Image>.from(fixture.images)
          ..remove('digit9');
        await expectLater(
          _build(fixture.project, missing),
          throwsFormatException,
        );
        final wrong = await _loadImage(_encodedDigit(9, width: 4));
        try {
          final images = Map<String, ui.Image>.from(fixture.images)
            ..['digit9'] = wrong;
          await expectLater(
            _build(fixture.project, images),
            throwsFormatException,
          );
        } finally {
          wrong.dispose();
        }
      } finally {
        fixture.dispose();
      }
    },
  );
  regression(
    '12 hour custom clock previews midnight/noon but remains editing only',
    () async {
      final fixture = await _fixture(
        MakerDeviceProfiles.band10,
        only: _component(MakerComponentType.time, format: 'hh:mm:ss'),
      );
      try {
        expect(
          MakerTextMetrics.numberLayout(fixture.project.components.last),
          isNull,
        );
        for (final hour in [0, 12, 23]) {
          final sample = MakerPreviewData(hour: hour, minute: 8, second: 7);
          _expectPixels(
            await _fallback(fixture, sample),
            await _directOriginalFallback(fixture, sample),
            '12h original-sprite editing sample hour $hour',
          );
        }
        await expectLater(
          _build(fixture.project, fixture.images),
          throwsFormatException,
        );
      } finally {
        fixture.dispose();
      }
    },
  );
  regression(
    'clearing custom digits restores existing font resources byte for byte',
    () async {
      final original = _project(
        component: _component(MakerComponentType.battery).copyWith(
          unitText: 'mAh',
          leadingZero: true,
          style: const MakerStyle(
            fontSize: 16,
            alignment: 'right',
            digitSpacing: 2,
          ),
        ),
      );
      final fixture = await _fixture(
        MakerDeviceProfiles.band10,
        only: original.components.last,
      );
      try {
        final cleared = fixture.project.updateComponent(
          fixture.project.components.last.copyWith(clearDigitImages: true),
        );
        final fontScene = await MakerSceneRasterizer.rasterize(
          original,
          nativeId: '123456789',
        );
        final restoredScene = await MakerSceneRasterizer.rasterize(
          cleared,
          nativeId: '123456789',
          images: fixture.images,
        );
        for (var i = 0; i < 10; i++) {
          _expectPixels(
            restoredScene.numbers.single.digits[i],
            fontScene.numbers.single.digits[i],
            'restored font digit $i',
            tolerance: 0,
          );
        }
        _expectPixels(
          restoredScene.numbers.single.unit!,
          fontScene.numbers.single.unit!,
          'font unit unchanged',
          tolerance: 0,
        );
      } finally {
        fixture.dispose();
      }
    },
  );
  regression(
    'missing source in editing fallback stays blank instead of switching fonts',
    () async {
      final fixture = await _fixture(
        MakerDeviceProfiles.band10,
        only: _component(MakerComponentType.battery).copyWith(unitText: ''),
      );
      try {
        final missing = _Fixture(fixture.project, const {}, fixture.bytes);
        final actual = await _fallback(
          missing,
          const MakerPreviewData(battery: 7),
        );
        final expected = await _raster(
          212,
          520,
          (canvas) => canvas.drawColor(const Color(_background), BlendMode.src),
        );
        _expectPixels(
          actual,
          expected,
          'no implicit font fallback',
          tolerance: 0,
        );
      } finally {
        fixture.dispose();
      }
    },
  );
  regression(
    'oversized image digit layout refuses candidate rather than clipping',
    () async {
      final c = _component(MakerComponentType.steps).copyWith(
        style: const MakerStyle(fontSize: 512),
        rect: const MakerRect(x: 0, y: 0, width: 212, height: 520),
      );
      final fixture = await _fixture(MakerDeviceProfiles.band10, only: c);
      try {
        await expectLater(
          _build(fixture.project, fixture.images),
          throwsFormatException,
        );
      } finally {
        fixture.dispose();
      }
    },
  );
}

int _peakAlpha(NativeRgbaImage image) {
  var peak = 0;
  for (var at = 3; at < image.rgba.length; at += 4) {
    peak = math.max(peak, image.rgba[at]);
  }
  return peak;
}

Future<MakerBinExportResult> _build(
  WatchfaceProject p,
  Map<String, ui.Image> images,
) => MakerBinExportService.build(
  p,
  targetId: p.profile.id,
  images: images,
  previewData: _samples[1],
);

void _expectScene(NativeSceneInput scene, _Oracle oracle) {
  expect(
    (scene.width, scene.height),
    (oracle.project.profile.width, oracle.project.profile.height),
  );
  expect(scene.elements, hasLength(oracle.elements.length));
  for (var i = 0; i < scene.elements.length; i++) {
    final actual = scene.elements[i], expected = oracle.elements[i];
    if (expected is _Sprite) {
      expect(actual, isA<NativeSceneImage>());
      final image = actual as NativeSceneImage;
      expect(
        (image.x, image.y),
        (expected.x.toInt(), expected.y.toInt()),
        reason: 'separator placement $i',
      );
      _expectPixels(image.image, expected.image, 'separator resource $i');
    } else {
      expect(actual, isA<NativeSceneNumber>());
      final n = actual as NativeSceneNumber, e = expected as _ExpectedNumber;
      expect(
        (n.source, n.count, n.x, n.y, n.align, n.leadingZero, n.spacing),
        (e.source, e.count, e.x, e.y, e.align, e.padded, e.spacing),
        reason: 'numeric source, geometry and options $i',
      );
      expect(n.digits, hasLength(10));
      for (var digit = 0; digit < 10; digit++) {
        _expectPixels(
          n.digits[digit],
          e.digits[digit],
          'actual BIN group $i source ${e.source} digit $digit',
        );
      }
      expect(n.unit == null, e.unit == null);
      if (e.unit != null) _expectPixels(n.unit!, e.unit!, 'actual BIN unit $i');
    }
  }
}

void _expectRawProperties(Uint8List bytes, _Oracle oracle) {
  final data = ByteData.sublistView(bytes), numbers = oracle.numbers;
  final count = data.getUint32(0xe8, Endian.little),
      table = data.getUint32(0xec, Endian.little);
  expect(count, numbers.length);
  final singles = data.getUint32(0xc0, Endian.little),
      singleTable = data.getUint32(0xc4, Endian.little);
  expect(
    singles,
    1 + oracle.statics.length + numbers.where((n) => n.unit != null).length,
  );
  var unitIndex = 1 + oracle.statics.length;
  for (var i = 0; i < numbers.length; i++) {
    final n = numbers[i],
        at = data.getUint32(table + i * 16 + 8, Endian.little),
        code = _codes[n.source]!;
    expect(
      (bytes[at], bytes[at + 1], bytes[at + 2]),
      (code.$1, code.$2, n.count),
    );
    final alignment = n.align == 'right'
        ? 0
        : n.align == 'left'
        ? 1
        : 2;
    expect(bytes[at + 3], 0x10 | (n.padded ? 4 : 0) | alignment);
    expect(bytes[at + 13], n.spacing);
    final reference =
        bytes[at + 16] | bytes[at + 17] << 8 | bytes[at + 18] << 16;
    if (n.unit == null) {
      expect((reference, bytes[at + 19]), (0, 0));
    } else {
      expect((reference, bytes[at + 19]), (unitIndex, 2));
      final offset = data.getUint32(
        singleTable + reference * 16 + 8,
        Endian.little,
      );
      expect(
        (
          data.getUint16(offset + 4, Endian.little),
          data.getUint16(offset + 6, Endian.little),
        ),
        (n.unit!.width, n.unit!.height),
      );
      unitIndex++;
    }
  }
}

Future<({Uint8List json, Uint8List zip})> _portableBundles(
  _Fixture fixture,
) async {
  late Uint8List jsonBytes;
  late Uint8List zipBytes;
  final project = fixture.project;
  await _withRepository((repository, root) async {
    for (final asset in project.assets) {
      final file = File('${root.path}/${project.id}/${asset.path}');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(fixture.bytes[asset.id]!, flush: true);
    }
    await repository.save(project);
    expect((await repository.load(project.id))!.toJson(), project.toJson());
    jsonBytes = await repository.exportProjectJson(project);
    zipBytes = await repository.exportProject(project);
  });
  for (final entry in {'embedded JSON': jsonBytes, 'ZIP': zipBytes}.entries) {
    await _withRepository((repository, root) async {
      final restored = await repository.importProject(entry.value);
      expect(restored.id, isNot(project.id), reason: entry.key);
      expect(
        restored
            .copyWith(id: project.id, updatedAt: project.updatedAt)
            .toJson(),
        project.toJson(),
        reason: '${entry.key} restores the complete project',
      );
      expect(
        (await repository.load(restored.id))!.toJson(),
        restored.toJson(),
        reason: '${entry.key} persists the imported project',
      );
      for (final asset in restored.assets) {
        final actual = await repository.readAsset(restored, asset.id);
        expect(
          actual,
          fixture.bytes[asset.id],
          reason: '${entry.key} keeps original encoded bytes for ${asset.id}',
        );
        expect(crypto.sha256.convert(actual!).toString(), asset.sha256);
      }
      for (final component in project.components.where(
        (c) => c.digitImages != null,
      )) {
        final imported = restored.components.singleWhere(
          (c) => c.id == component.id,
        );
        expect(
          imported.digitImages!.toJson(),
          component.digitImages!.toJson(),
          reason: '${entry.key} preserves ordered 0–9 table',
        );
      }
    });
  }
  return (json: jsonBytes, zip: zipBytes);
}

final class _Evidence {
  const _Evidence(
    this.project,
    this.result,
    this.full,
    this.embedded,
    this.samples,
    this.oracles,
    this.oracle,
    this.sourceBytes,
    this.portableJson,
    this.portableZip,
  );
  final WatchfaceProject project;
  final MakerBinExportResult result;
  final NativeRgbaImage full, embedded;
  final List<NativeRgbaImage> samples, oracles;
  final _Oracle oracle;
  final Map<String, Uint8List> sourceBytes;
  final Uint8List portableJson, portableZip;
}

Future<_Evidence> _verifyCandidate(_Fixture fixture) async {
  final p = fixture.project,
      oracle = await _oracle(fixture),
      result = await _build(fixture.project, fixture.images);
  final bytes = Uint8List.fromList(result.binary.bytes);
  // Re-inspect actual emitted bytes; no expected value is derived from decodedScene.
  final readback = const MakerBinCompiler().inspect(
    bytes,
    targetId: p.profile.id,
  );
  final scene = readback.decodedScene;
  _expectScene(scene, oracle);
  _expectRawProperties(bytes, oracle);
  expect(result.binary.deviceValidated, isFalse);
  expect(readback.deviceValidated, isFalse);
  expect(crypto.sha256.convert(bytes).toString(), result.binary.sha256Hex);
  final report =
      jsonDecode(utf8.decode(result.reportJson)) as Map<String, dynamic>;
  expect(report['candidateOnly'], isTrue);
  expect(report['deviceValidated'], isFalse);
  expect((report['target'] as Map)['id'], p.profile.id);
  final actualSamples = <NativeRgbaImage>[],
      expectedSamples = <NativeRgbaImage>[];
  for (var i = 0; i < _samples.length; i++) {
    final expected = await _compose(oracle, _samples[i]);
    final actual = await _decode(await result.renderPreview(_samples[i]));
    _expectPixels(
      actual,
      expected,
      '${p.profile.id} dynamic readback sample $i',
    );
    actualSamples.add(actual);
    expectedSamples.add(expected);
  }
  final full = await _decode(result.previewPng);
  _expectPixels(full, expectedSamples[1], '${p.profile.id} full PNG');
  final previewWidth = p.profile.width == 212 ? 212 : 230,
      previewHeight = p.profile.width == 212 ? 520 : 328;
  final expectedPreview = await _resize(
    expectedSamples[1],
    previewWidth,
    previewHeight,
  );
  _expectPixels(
    scene.preview,
    expectedPreview,
    '${p.profile.id} embedded actual-BIN preview',
  );
  final embedded = await _decode(result.embeddedPreviewPng);
  _expectPixels(embedded, expectedPreview, '${p.profile.id} embedded PNG');
  // Reordering ten slots must change actual glyph resources, not source bindings.
  final c = p.components[1];
  expect(scene.numbers.first.digits.map(_rgbaHash).toSet().length, 10);
  expect(c.digitImages!.assetIds, _table().assetIds);
  final portable = await _portableBundles(fixture);
  return _Evidence(
    p,
    result,
    full,
    embedded,
    actualSamples,
    expectedSamples,
    oracle,
    Map<String, Uint8List>.from(fixture.bytes),
    portable.json,
    portable.zip,
  );
}

String _rgbaHash(NativeRgbaImage image) =>
    crypto.sha256.convert(image.rgba).toString();

Future<void> _writeEvidence(
  String output,
  List<_Evidence> evidence,
  int passed,
) async {
  final pubspec = await File('pubspec.yaml').readAsString();
  final match = RegExp(
    r'^version:[ ]*([^ \r\n]+)',
    multiLine: true,
  ).firstMatch(pubspec);
  final version = match?.group(1);
  expect(
    version,
    '0.9.15+30',
    reason: 'Evidence must name the actual current pubspec version',
  );
  final utc = DateTime.now().toUtc();
  final stamp = utc.toIso8601String().replaceAll(RegExp('[^0-9TZ]'), '');
  final root = Directory(output);
  await root.create(recursive: true);
  // createTemp guarantees a fresh directory even for repeated runs in one second.
  final destination = await root.createTemp('digit-images-$stamp-');
  final outputs = <Map<String, Object?>>[];
  for (final item in evidence) {
    final profile = item.project.profile,
        folder = Directory('${destination.path}/${item.project.profile.id}');
    await folder.create();
    final files = <String, Uint8List>{
      'candidate.bin': Uint8List.fromList(item.result.binary.bytes),
      'preview-full.png': item.result.previewPng,
      'preview-embedded.png': item.result.embeddedPreviewPng,
      'candidate-report.json': item.result.reportJson,
      'project.json': Uint8List.fromList(
        utf8.encode(jsonEncode(item.project.toJson())),
      ),
      'portable-project.json': item.portableJson,
      'portable-project.zip': item.portableZip,
      for (final asset in item.project.assets)
        asset.path: item.sourceBytes[asset.id]!,
    };
    for (var i = 0; i < item.samples.length; i++) {
      files['sample-$i-readback.png'] = await _png(item.samples[i]);
      files['sample-$i-independent.png'] = await _png(item.oracles[i]);
    }
    final decoded = const MakerBinCompiler()
        .inspect(
          Uint8List.fromList(item.result.binary.bytes),
          targetId: profile.id,
        )
        .decodedScene;
    final groups = <Map<String, Object?>>[];
    final csv = StringBuffer(
      'group,component,source,code,count,x,y,alignment,leadingZero,digitSpacing,digit,width,height,rgbaSha256,peakAlpha\n',
    );
    for (var group = 0; group < decoded.numbers.length; group++) {
      final n = decoded.numbers[group], expected = item.oracle.numbers[group];
      final cells = <Map<String, Object?>>[];
      for (var digit = 0; digit < 10; digit++) {
        final glyph = n.digits[digit], name = 'group-$group-digit-$digit.png';
        files[name] = await _png(glyph);
        cells.add({
          'digit': digit,
          'png': name,
          'width': glyph.width,
          'height': glyph.height,
          'rgbaSha256': _rgbaHash(glyph),
          'expectedRgbaSha256': _rgbaHash(expected.digits[digit]),
          'rgbaMatchesIndependentOracle': true,
        });
        csv.writeln(
          '$group,${expected.component.id},${n.source},${_codes[n.source]!.$1.toRadixString(16).padLeft(2, '0')}${_codes[n.source]!.$2.toRadixString(16).padLeft(2, '0')},${n.count},${n.x},${n.y},${n.align},${n.leadingZero},${n.spacing},$digit,${glyph.width},${glyph.height},${_rgbaHash(glyph)},${_peakAlpha(glyph)}',
        );
      }
      groups.add({
        'componentId': expected.component.id,
        'source': n.source,
        'count': n.count,
        'anchor': {'x': n.x, 'y': n.y, 'alignment': n.align},
        'leadingZero': n.leadingZero,
        'digitSpacing': n.spacing,
        'digits': cells,
        'unit': n.unit == null
            ? null
            : {
                'width': n.unit!.width,
                'height': n.unit!.height,
                'rgbaSha256': _rgbaHash(n.unit!),
              },
      });
    }
    files['numeric-resources.csv'] = Uint8List.fromList(
      utf8.encode(csv.toString()),
    );
    final hashes = <String, String>{};
    for (final file in files.entries) {
      final destinationFile = File('${folder.path}/${file.key}');
      await destinationFile.parent.create(recursive: true);
      await destinationFile.writeAsBytes(file.value, flush: true);
      hashes[file.key] = crypto.sha256.convert(file.value).toString();
    }
    outputs.add({
      'targetId': profile.id,
      'canvas': {'width': profile.width, 'height': profile.height},
      'embeddedPreview': {
        'width': item.embedded.width,
        'height': item.embedded.height,
      },
      'candidateOnly': true,
      'deviceValidated': false,
      'actualBytesReinspected': true,
      'binSha256': item.result.binary.sha256Hex,
      'groups': groups,
      'portableProjects': {
        'json': 'portable-project.json',
        'zip': 'portable-project.zip',
        'completeProjectRoundTripVerifiedInFreshRepositories': true,
      },
      'sourceAssets': [
        for (final asset in item.project.assets)
          {
            'id': asset.id,
            'file': asset.path,
            'bytes': asset.bytes,
            'sha256': asset.sha256,
            'width': asset.width,
            'height': asset.height,
          },
      ],
      'orderedSourceTables': [
        for (final component in item.project.components.where(
          (c) => c.digitImages != null,
        ))
          {
            'componentId': component.id,
            'assetIds0Through9': component.digitImages!.assetIds,
          },
      ],
      'samples': [
        for (var i = 0; i < _samples.length; i++)
          {
            'values': {
              'hour': _samples[i].hour,
              'minute': _samples[i].minute,
              'second': _samples[i].second,
              'year': _samples[i].year,
              'month': _samples[i].month,
              'day': _samples[i].day,
              'battery': _samples[i].battery,
              'steps': _samples[i].steps,
            },
            'readbackPng': 'sample-$i-readback.png',
            'independentPng': 'sample-$i-independent.png',
            'matchesIndependentOracle': true,
          },
      ],
      'filesSha256': hashes,
    });
  }
  // Publish the success manifest last, only after all binary/PNG resources exist.
  final manifest = <String, Object?>{
    'schema': 'watchfacemaker.digit-images-regression.v1',
    'version': version,
    'createdAtUtc': utc.toIso8601String(),
    'testsPassed': passed,
    'candidateOnly': true,
    'deviceValidated': false,
    'oracle': 'Original 0–9 PNG pixels and direct Canvas scaling/composition; independent marker TextPainters, source budgets, group order, integer anchors and raw property-byte assertions. Every decoded digit RGBA compared with tolerance 2.',
    'targets': outputs,
  };
  await File('${destination.path}/manifest.json').writeAsString(
    const JsonEncoder.withIndent('  ').convert(manifest),
    flush: true,
  );
  // ignore: avoid_print
  print('Digit-image evidence: ${destination.path}');
}
