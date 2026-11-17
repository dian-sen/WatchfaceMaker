import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/compiler/maker_project_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/maker_native_compiler.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter-3.47.9';
    final candidates = [
      '$sdk/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
      '$sdk/engine/src/flutter/txt/third_party/fonts/Roboto-Regular.ttf',
    ];
    final file = candidates.map(File.new).firstWhere((f) => f.existsSync());
    final loader = FontLoader('sans')
      ..addFont(Future.value(ByteData.sublistView(await file.readAsBytes())));
    await loader.load();
  });
  test(
    'both basic project canvases rasterize to dynamic native candidates',
    () async {
      for (final profile in MakerDeviceProfiles.all) {
        final p = WatchfaceProject.create(profile: profile);
        final basic = p.copyWith(
          components: p.components
              .where((c) => c.type != MakerComponentType.date)
              .toList(),
        );
        final input = await MakerProjectRasterizer.rasterize(
          basic,
          nativeId: '123456789',
        );
        expect(input.digits, hasLength(10));
        expect(input.background.width, profile.width);
        expect(input.digits.first.rgba.any((v) => v > 0), isTrue);
        final candidate = const MakerNativeCompiler().compile(input);
        expect(candidate.inspection.widgets.map((w) => w.source), [
          '0811',
          '1011',
        ]);
        expect(candidate.deviceValidated, isFalse);
      }
    },
  );
  test('basic IR accepts only background plus dynamic 24-hour time', () {
    final p = WatchfaceProject.create(profile: MakerDeviceProfiles.band9);
    expect(() => MakerProjectRasterizer.validate(p), throwsFormatException);
    final basic = p.copyWith(
      components: p.components
          .where((c) => c.type != MakerComponentType.date)
          .toList(),
    );
    expect(
      MakerProjectRasterizer.validate(basic).type,
      MakerComponentType.time,
    );
    final time = basic.components.firstWhere(
      (c) => c.type == MakerComponentType.time,
    );
    expect(
      () => MakerProjectRasterizer.validate(
        basic.updateComponent(time.copyWith(format: 'hh:mm')),
      ),
      throwsFormatException,
    );
  });
  test('unknown devices cannot inherit validated capability', () {
    final p = WatchfaceProject.create(
      profile: MakerDeviceProfile.custom(
        id: 'future',
        name: 'Future',
        width: 192,
        height: 490,
      ),
    );
    expect(() => MakerProjectRasterizer.validate(p), throwsFormatException);
  });
}
