import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';

WatchfaceProject _project() => WatchfaceProject.create(
  profile: MakerDeviceProfiles.band9Pro,
  template: MakerTemplate.blank,
  id: 'layer-project',
);

MakerComponent _text(String id, {int layer = 0}) => const MakerComponent(
  id: 'placeholder',
  type: MakerComponentType.text,
  rect: MakerRect(x: 10.25, y: 20.75, width: 80, height: 40),
  text: 'Original',
  style: MakerStyle(fontSize: 18, color: 0xFFFF8EAB, bold: true),
).copyWith(id: id, layer: layer);

List<String> _order(WatchfaceProject project) =>
    project.sortedComponents.map((component) => component.id).toList();

void main() {
  test(
    'duplicate is adjacent above its source even with tied maximum layers',
    () {
      final base = _project();
      final original = base.copyWith(
        components: [
          base.components.single.copyWith(layer: 9999),
          _text('below', layer: 10000),
          _text('source', layer: 10000).copyWith(visible: false),
          _text('above', layer: 10000),
        ],
      );
      final before = jsonEncode(original.toJson());
      final result = original.duplicateComponent('source', newId: 'copy');
      final duplicate = result.components.last;
      expect(_order(result), [
        base.components.single.id,
        'below',
        'source',
        'copy',
        'above',
      ]);
      expect(result.sortedComponents.map((component) => component.layer), [
        -1,
        0,
        1,
        2,
        3,
      ]);
      expect(duplicate.id, 'copy');
      expect(duplicate.text, 'Original');
      expect(duplicate.style.toJson(), _text('source').style.toJson());
      expect(duplicate.visible, isFalse);
      expect(duplicate.rect.toJson(), {
        'x': 18.25,
        'y': 28.75,
        'width': 80.0,
        'height': 40.0,
      });
      expect(jsonEncode(original.toJson()), before);
      expect(
        WatchfaceProject.fromJson(jsonDecode(jsonEncode(result.toJson())))
            .toJson(),
        result.toJson(),
      );
    },
  );

  test(
    'duplicate near the lower right edge stays within every known canvas',
    () {
      for (final profile in MakerDeviceProfiles.all) {
        final source = _text('edge').copyWith(
          rect: MakerRect(
            x: profile.width - 50,
            y: profile.height - 30,
            width: 50,
            height: 30,
          ),
        );
        final original = WatchfaceProject.create(
          profile: profile,
          template: MakerTemplate.blank,
        ).addComponent(source);
        final duplicate = original.duplicateComponent('edge').components.last;
        expect(duplicate.id, isNot(source.id));
        expect(isSafeMakerId(duplicate.id), isTrue);
        expect(duplicate.rect.toJson(), source.rect.toJson());
        expect(duplicate.rect.right, profile.width);
        expect(duplicate.rect.bottom, profile.height);
      }
    },
  );

  test(
    'reorder keeps hidden and locked neighbors stable and background below',
    () {
      final base = _project();
      final original = base.copyWith(
        components: [
          base.components.single.copyWith(layer: 9999),
          _text('a', layer: -10000),
          _text('b', layer: -10000).copyWith(visible: false),
          _text('c', layer: 10000).copyWith(locked: true),
        ],
      );
      final front = original.reorderComponent('a', index: 2);
      expect(_order(front), [base.components.single.id, 'b', 'c', 'a']);
      expect(front.components.firstWhere((c) => c.id == 'c').locked, isTrue);
      expect(front.components.firstWhere((c) => c.id == 'b').visible, isFalse);
      final back = front.reorderComponent('a', index: 0);
      expect(_order(back), [base.components.single.id, 'a', 'b', 'c']);
      expect(back.reorderComponent('a', index: 0), same(back));
      final middle = back.reorderComponent('a', index: 1);
      expect(_order(middle), [base.components.single.id, 'b', 'a', 'c']);
      expect(middle.sortedComponents.map((c) => c.layer), [-1, 0, 1, 2]);
    },
  );

  test('protected components, invalid IDs and invalid positions cannot mutate a project', () {
    final original = _project()
        .addComponent(_text('free'))
        .addComponent(_text('locked').copyWith(locked: true));
    final backgroundId = original.components.first.id;
    final before = jsonEncode(original.toJson());
    for (final id in [backgroundId, 'locked']) {
      expect(() => original.duplicateComponent(id), throwsFormatException);
      expect(
        () => original.reorderComponent(id, index: 0),
        throwsFormatException,
      );
    }
    expect(() => original.duplicateComponent('missing'), throwsArgumentError);
    expect(
      () => original.reorderComponent('missing', index: 0),
      throwsArgumentError,
    );
    expect(
      () => original.duplicateComponent('free', newId: '../unsafe'),
      throwsFormatException,
    );
    expect(
      () => original.duplicateComponent('free', newId: 'locked'),
      throwsFormatException,
    );
    expect(
      () => original.reorderComponent('free', index: -1),
      throwsRangeError,
    );
    expect(() => original.reorderComponent('free', index: 2), throwsRangeError);
    expect(jsonEncode(original.toJson()), before);
    final full = original.copyWith(
      components: [for (var i = 0; i < 128; i++) _text('full-$i')],
    );
    expect(() => full.duplicateComponent('full-0'), throwsFormatException);
    expect(full.components.length, 128);
  });

  test('duplicate and reorder each occupy one undo step and preserve redo branches', () {
    final original = _project()
        .addComponent(_text('a'))
        .addComponent(_text('b', layer: 1));
    final history = ProjectHistory(original);
    final duplicate = history.apply(
      original.duplicateComponent('a', newId: 'copy'),
    );
    expect(history.undo(), same(original));
    expect(history.isDirty, isFalse);
    expect(history.redo(), same(duplicate));
    final front = history.apply(
      history.current.reorderComponent('copy', index: 2),
    );
    expect(_order(front).last, 'copy');
    expect(history.undo(), same(duplicate));
    expect(history.redo(), same(front));
    history.markSaved();
    history.apply(front.reorderComponent('copy', index: 2));
    expect(history.isDirty, isFalse);
    expect(history.undo(), same(duplicate));
  });

  test('copied photos survive save and portable import with one shared original asset', () async {
    final directory = await Directory.systemTemp.createTemp(
      'maker-layer-copy-',
    );
    try {
      final repository = MakerProjectRepository(rootDirectory: directory);
      final png = Uint8List.fromList(
        image.encodePng(image.Image(width: 4, height: 3)),
      );
      var original = await repository.addImage(
        _project(),
        png,
        fileName: 'source.png',
      );
      final photo = _text('photo').copyWith(
        type: MakerComponentType.image,
        assetId: original.assets.single.id,
        crop: const MakerImageCrop(zoom: 2, x: .2, y: .8),
        style: const MakerStyle(opacity: .65),
      );
      original = original.addComponent(photo);
      final copied = original.duplicateComponent('photo', newId: 'photo-copy');
      final changed = copied
          .updateComponent(
            copied.components.last.copyWith(
              rect: const MakerRect(
                x: 41.25,
                y: 90.5,
                width: 64.5,
                height: 42.25,
              ),
              crop: const MakerImageCrop(zoom: 3, x: .7, y: .1),
            ),
          )
          .reorderComponent('photo-copy', index: 0);
      expect(changed.assets.length, 1);
      expect(
        changed.components.firstWhere((c) => c.id == 'photo').crop.toJson(),
        photo.crop.toJson(),
      );
      await repository.save(changed);
      final reopened = (await MakerProjectRepository(rootDirectory: directory)
          .load(changed.id))!;
      expect(reopened.toJson(), changed.toJson());
      expect(await repository.readAsset(reopened, 'photo-copy'), isNull);
      expect(await repository.readAsset(reopened, photo.assetId!), png);
      final archiveBytes = await repository.exportProject(changed);
      final archive = ZipDecoder().decodeBytes(archiveBytes);
      expect(
        archive.files.where((file) => file.name.startsWith('assets/')).length,
        1,
      );
      for (final portable in [
        archiveBytes,
        await repository.exportProjectJson(changed),
      ]) {
        final imported = await repository.importProject(portable);
        expect(imported.assets.length, 1);
        expect(_order(imported), _order(changed));
        for (final id in ['photo', 'photo-copy']) {
          final expected = changed.components.firstWhere((c) => c.id == id);
          final actual = imported.components.firstWhere((c) => c.id == id);
          expect(actual.toJson(), expected.toJson());
          expect(await repository.readAsset(imported, actual.assetId!), png);
        }
      }
      final retained = changed.removeComponent('photo');
      await repository.save(retained);
      expect(
        await repository.readAsset(
          (await repository.load(retained.id))!,
          photo.assetId!,
        ),
        png,
      );
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
