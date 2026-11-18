import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/maker_project_scene_adapter.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';

WatchfaceProject sample(MakerDeviceProfile profile, {String date = 'MM/dd'}) {
  var p = WatchfaceProject.create(
    profile: profile,
    template: MakerTemplate.blank,
  );
  var y = 20.0;
  for (final type in [
    MakerComponentType.time,
    MakerComponentType.date,
    MakerComponentType.battery,
    MakerComponentType.steps,
    MakerComponentType.text,
  ]) {
    final c =
        MakerComponent.create(
          type: type,
          profile: profile,
          layer: p.components.length,
        ).copyWith(
          rect: MakerRect(x: 8, y: y, width: profile.width - 16, height: 88),
          text: type == MakerComponentType.text ? 'Maker' : '',
          format: type == MakerComponentType.date
              ? date
              : type == MakerComponentType.time
              ? 'HH:mm'
              : '',
        );
    p = p.addComponent(c);
    y += 75;
  }
  return p;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter-3.47.9';
    final paths = [
      '$sdk/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
      '$sdk/engine/src/flutter/txt/third_party/fonts/Roboto-Regular.ttf',
    ];
    final loader = FontLoader('sans')
      ..addFont(
        File(paths.firstWhere((f) => File(f).existsSync()))
            .readAsBytes()
            .then(ByteData.sublistView),
      );
    await loader.load();
  });
  test('real projects compile dynamic time dates percent steps and static text on both profiles', () async {
    for (final profile in MakerDeviceProfiles.all) {
      for (final format in ['MM/dd', 'dd/MM', 'yyyy-MM-dd']) {
        final p = sample(profile, date: format);
        final s = await MakerSceneRasterizer.rasterize(
          p,
          nativeId: '123456789',
        );
        expect(s.numbers.map((n) => n.source), [
          'hour',
          'minute',
          ...switch (format) {
            'dd/MM' => ['day', 'month'],
            'yyyy-MM-dd' => ['year', 'month', 'day'],
            _ => ['month', 'day'],
          },
          'battery',
          'steps',
        ]);
        final battery = s.numbers.firstWhere((n) => n.source == 'battery');
        expect(battery.unit, isNotNull);
        expect(battery.leadingZero, isFalse);
        expect(s.numbers.last.leadingZero, isFalse);
        expect(
          s.numbers.first.digits.first.width,
          greaterThan(battery.digits.first.width),
        );
        for (final n in s.numbers) {
          final hashes = n.digits
              .map((g) => crypto.sha256.convert(g.rgba).toString())
              .toSet();
          expect(
            hashes.length,
            10,
            reason: 'each digit must remain visually distinct',
          );
        }
        expect(s.preview.rgba, isNot(orderedEquals(s.background.rgba)));
        final result = const NativeSceneCompiler().compile(s);
        expect(result.inspection.numbers.length, s.numbers.length);
        expect(result.deviceValidated, isFalse);
        final directory = Platform.environment['MAKER_SCENE_DIR'];
        if (directory != null && format == 'yyyy-MM-dd') {
          final out = Directory(directory)..createSync(recursive: true);
          File('${out.path}/${profile.id}.experimental.face')
              .writeAsBytesSync(result.bytes);
          File('${out.path}/${profile.id}.json').writeAsStringSync(
            jsonEncode({
              'width': s.width,
              'height': s.height,
              'preview': crypto.sha256.convert(s.preview.rgba).toString(),
              'singles': s.singles
                  .map((g) => crypto.sha256.convert(g.rgba).toString())
                  .toList(),
              'numbers': s.numbers
                  .map(
                    (n) => {
                      'source': NativeSources.values[n.source]!.code,
                      'x': n.x,
                      'y': n.y,
                      'align': n.align,
                      'digits': n.digits
                          .map((g) => crypto.sha256.convert(g.rgba).toString())
                          .toList(),
                    },
                  )
                  .toList(),
            }),
          );
        }
      }
    }
  });
  test('same photograph used twice keeps independent crop and z order without taking ownership', () async {
    final recorder = ui.PictureRecorder();
    final actual = ui.Canvas(recorder);
    actual.drawRect(
      const ui.Rect.fromLTWH(0, 0, 2, 2),
      ui.Paint()..color = const ui.Color(0xffff0000),
    );
    actual.drawRect(
      const ui.Rect.fromLTWH(2, 0, 2, 2),
      ui.Paint()..color = const ui.Color(0xff0000ff),
    );
    final picture = recorder.endRecording(),
        image = await recorderImage(picture);
    addTearDown(image.dispose);
    var p = WatchfaceProject.create(
      profile: MakerDeviceProfiles.band9,
      template: MakerTemplate.blank,
    );
    final asset = MakerAsset(
      id: 'photo',
      path: 'assets/photo.png',
      mimeType: 'image/png',
      bytes: 4,
      sha256: 'a' * 64,
      width: 4,
      height: 2,
    );
    p = p.copyWith(assets: [asset]);
    for (final pos in [0.0, 1.0]) {
      p = p.addComponent(
        MakerComponent.create(
          type: MakerComponentType.image,
          profile: p.profile,
          layer: p.components.length,
        ).copyWith(
          assetId: 'photo',
          crop: MakerImageCrop(x: pos),
          rect: MakerRect(x: pos * 60, y: 20, width: 40, height: 40),
        ),
      );
    }
    final s = await MakerSceneRasterizer.rasterize(
      p,
      nativeId: '123456789',
      images: {'photo': image},
    );
    final images = s.elements.whereType<NativeSceneImage>().toList();
    expect(images, hasLength(2));
    expect(images[0].image.rgba[0], greaterThan(100));
    expect(images[0].image.rgba[0], greaterThan(images[0].image.rgba[2]));
    expect(images[1].image.rgba[2], greaterThan(100));
    expect(images[1].image.rgba[2], greaterThan(images[1].image.rgba[0]));
    expect(image.width, 4);
    expect(const NativeSceneCompiler().compile(s).inspection.numbers, isEmpty);
  });
  test('translucent photo preview blends like editor and straight resources retain alpha', () async {
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(const ui.Color(0x80ff0000), ui.BlendMode.src);
    final image = await recorderImage(recorder.endRecording());
    addTearDown(image.dispose);
    var p = WatchfaceProject.create(
      profile: MakerDeviceProfiles.band9,
      template: MakerTemplate.blank,
    );
    p = p.updateComponent(
      p.components.first.copyWith(
        style: p.components.first.style.copyWith(color: 0xffffffff),
      ),
    );
    p = p.copyWith(
      assets: [
        MakerAsset(
          id: 'half-red',
          path: 'assets/r.png',
          mimeType: 'image/png',
          bytes: 32,
          sha256: 'a' * 64,
          width: 4,
          height: 2,
        ),
      ],
    );
    p = p.addComponent(
      MakerComponent.create(
        type: MakerComponentType.image,
        profile: p.profile,
        layer: 1,
      ).copyWith(
        assetId: 'half-red',
        rect: const MakerRect(x: 10, y: 10, width: 40, height: 20),
      ),
    );
    final s = await MakerSceneRasterizer.rasterize(
      p,
      nativeId: '123456789',
      images: {'half-red': image},
    );
    final raw = s.elements.whereType<NativeSceneImage>().single.image;
    final offset = (10 * raw.width + 20) * 4;
    expect(raw.rgba[offset], closeTo(255, 2));
    expect(raw.rgba[offset + 3], closeTo(128, 2));
    final preview = (20 * s.width + 30) * 4;
    expect(s.preview.rgba[preview], closeTo(255, 2));
    expect(s.preview.rgba[preview + 1], closeTo(127, 2));
    expect(s.preview.rgba[preview + 2], closeTo(127, 2));
    expect(s.preview.rgba[preview + 3], 255);
  });
  test('unsupported formats missing images and clipped numeric fields are rejected', () async {
    final p = sample(MakerDeviceProfiles.band9),
        time = p.components.firstWhere(
          (c) => c.type == MakerComponentType.time,
        );
    expect(
      () => MakerProjectSceneAdapter.validate(
        p.updateComponent(time.copyWith(format: 'hh:mm:ss')),
      ),
      throwsFormatException,
    );
    await expectLater(
      MakerSceneRasterizer.rasterize(
        p.updateComponent(
          time.copyWith(
            rect: const MakerRect(x: 1, y: 1, width: 10, height: 10),
          ),
        ),
        nativeId: '123456789',
      ),
      throwsFormatException,
    );
    final photo = MakerComponent.create(
      type: MakerComponentType.image,
      profile: p.profile,
    ).copyWith(assetId: 'missing');
    await expectLater(
      MakerSceneRasterizer.rasterize(
        p.addComponent(photo),
        nativeId: '123456789',
      ),
      throwsFormatException,
    );
    final hidden = p.updateComponent(time.copyWith(visible: false));
    expect(
      () => MakerProjectSceneAdapter.validate(hidden),
      throwsFormatException,
    );
  });
}

Future<ui.Image> recorderImage(ui.Picture p) async {
  try {
    return await p.toImage(4, 2);
  } finally {
    p.dispose();
  }
}
