import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_canvas.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'v1 projects migrate centered crop and v2 keeps crop in history and ZIP',
    () async {
      final root = await Directory.systemTemp.createTemp('maker-crop-');
      addTearDown(() => root.delete(recursive: true));
      final repo = MakerProjectRepository(rootDirectory: root);
      final original = WatchfaceProject.create(
        profile: MakerDeviceProfiles.band9,
      );
      final json =
          jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>;
      json['schemaVersion'] = 1;
      for (final c in json['components'] as List) {
        (c as Map).remove('crop');
      }
      final migrated = WatchfaceProject.fromJson(json);
      expect(migrated.schemaVersion, 2);
      expect(migrated.components.every((c) => c.crop.isDefault), isTrue);
      final photo = img.Image(width: 4, height: 2, numChannels: 4)
        ..clear(img.ColorRgba8(10, 20, 30, 255));
      final withAsset = await repo.addImage(migrated, img.encodePng(photo));
      final bg = withAsset.components.first;
      final changed = withAsset.updateComponent(
        bg.copyWith(
          assetId: withAsset.assets.single.id,
          crop: const MakerImageCrop(zoom: 2, x: .1, y: .9),
        ),
      );
      final imported = await repo.importProject(
        await repo.exportProject(changed),
      );
      expect(
        imported.components.first.crop.toJson(),
        changed.components.first.crop.toJson(),
      );
      expect(imported.id, isNot(changed.id));
      final history = ProjectHistory(withAsset)..apply(changed);
      history.undo();
      expect(history.current.components.first.crop.isDefault, isTrue);
      history.redo();
      expect(history.current.components.first.crop.zoom, 2);
    },
  );
  test(
    'PNG export uses saved off-center crop without changing source pixels',
    () async {
      final source = img.Image(width: 4, height: 2, numChannels: 4);
      for (var y = 0; y < 2; y++) {
        for (var x = 0; x < 4; x++) {
          source.setPixelRgba(x, y, x < 2 ? 255 : 0, 0, x < 2 ? 0 : 255, 255);
        }
      }
      final codec = await ui.instantiateImageCodec(img.encodePng(source));
      final image = (await codec.getNextFrame()).image;
      addTearDown(image.dispose);
      addTearDown(codec.dispose);
      final profile = MakerDeviceProfile.custom(
        id: 'pixel-test',
        name: 'Pixels',
        width: 2,
        height: 2,
      );
      var p = WatchfaceProject.create(
        profile: profile,
        template: MakerTemplate.blank,
      );
      p = p.updateComponent(
        p.components.single.copyWith(
          assetId: 'source',
          crop: const MakerImageCrop(x: 1),
        ),
      );
      final output = img.decodePng(
        await renderMakerPng(p, images: {'source': image}),
      )!;
      expect([output.width, output.height], [2, 2]);
      for (final pixel in output) {
        // High-quality cubic filtering can blend the adjacent source edge.
        expect(pixel.r, lessThan(20));
        expect(pixel.g, 0);
        expect(pixel.b, greaterThan(235));
        expect(pixel.a, 255);
      }
      expect([image.width, image.height], [4, 2]);
    },
  );
}
