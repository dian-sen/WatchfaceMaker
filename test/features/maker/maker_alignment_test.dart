import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';

const _rect = MakerRect(x: 12.25, y: 23.5, width: 80.75, height: 40.25);
const _source = MakerComponent(
  id: 'source',
  type: MakerComponentType.image,
  rect: _rect,
  assetId: 'photo',
  layer: 7,
  visible: false,
  crop: MakerImageCrop(zoom: 2, x: .2, y: .8),
  style: MakerStyle(opacity: .65, alignment: 'right'),
);

WatchfaceProject _project([MakerDeviceProfile? profile]) =>
    WatchfaceProject.create(
      profile: profile ?? MakerDeviceProfiles.band9Pro,
      template: MakerTemplate.blank,
      id: 'alignment-project',
    ).addComponent(_source);

MakerComponent _component(WatchfaceProject project) =>
    project.components.firstWhere((c) => c.id == 'source');

void main() {
  test('six alignments preserve fractional size, other axis and all component data', () {
    for (final profile in [
      ...MakerDeviceProfiles.all,
      MakerDeviceProfile.custom(
        id: 'odd-canvas',
        name: 'Odd canvas',
        width: 317,
        height: 319,
      ),
    ]) {
      final original = _project(profile);
      final before = jsonEncode(original.toJson());
      final expected = <MakerCanvasAlignment, (double, double)>{
        MakerCanvasAlignment.left: (0, _rect.y),
        MakerCanvasAlignment.horizontalCenter: (
          (profile.width - _rect.width) / 2,
          _rect.y,
        ),
        MakerCanvasAlignment.right: (profile.width - _rect.width, _rect.y),
        MakerCanvasAlignment.top: (_rect.x, 0),
        MakerCanvasAlignment.verticalCenter: (
          _rect.x,
          (profile.height - _rect.height) / 2,
        ),
        MakerCanvasAlignment.bottom: (_rect.x, profile.height - _rect.height),
      };
      for (final entry in expected.entries) {
        final result = original.alignComponent('source', alignment: entry.key);
        final component = _component(result);
        expect(component.rect.x, entry.value.$1);
        expect(component.rect.y, entry.value.$2);
        expect(component.toJson(), {
          ..._source.toJson(),
          'rect': {..._rect.toJson(), 'x': entry.value.$1, 'y': entry.value.$2},
        });
        expect(component.rect.right, lessThanOrEqualTo(profile.width));
        expect(component.rect.bottom, lessThanOrEqualTo(profile.height));
        expect(result.components.first, same(original.components.first));
        expect(result.assets, original.assets);
        expect(
          WatchfaceProject.fromJson(jsonDecode(jsonEncode(result.toJson())))
              .toJson(),
          result.toJson(),
        );
        expect(jsonEncode(original.toJson()), before);
      }
    }
  });

  test(
    'all foreground types align without changing text format, styling or order',
    () {
      for (final type in MakerComponentType.values.where(
        (t) => t != MakerComponentType.background,
      )) {
        final source = _source.copyWith(
          type: type,
          text: 'retain',
          format: 'retain',
        );
        final original = _project()
            .updateComponent(source)
            .addComponent(
              _source.copyWith(id: 'locked-neighbor', layer: 8, locked: true),
            );
        final result = original.alignComponent(
          source.id,
          alignment: MakerCanvasAlignment.bottom,
        );
        expect(_component(result).rect.bottom, original.profile.height);
        expect(_component(result).toJson(), {
          ...source.toJson(),
          'rect': {
            ..._rect.toJson(),
            'y': original.profile.height - _rect.height,
          },
        });
        expect(
          result.sortedComponents.map((c) => c.id),
          original.sortedComponents.map((c) => c.id),
        );
        expect(result.components.last, same(original.components.last));
      }
    },
  );

  test(
    'already aligned, canvas-size and minimum-size rectangles stay exact',
    () {
      final base = _project();
      for (final rect in [
        MakerRect(
          x: 0,
          y: 0,
          width: base.profile.width.toDouble(),
          height: base.profile.height.toDouble(),
        ),
        const MakerRect(x: 0, y: 0, width: .01, height: .01),
      ]) {
        final project = base.updateComponent(_source.copyWith(rect: rect));
        for (final alignment in MakerCanvasAlignment.values) {
          final aligned = project.alignComponent(
            'source',
            alignment: alignment,
          );
          expect(
            aligned.alignComponent('source', alignment: alignment),
            same(aligned),
          );
          expect(_component(aligned).rect.width, rect.width);
          expect(_component(aligned).rect.height, rect.height);
        }
      }
    },
  );

  test(
    'locked, background, missing and invalid rectangles cannot create edits',
    () {
      final project = _project();
      final before = jsonEncode(project.toJson());
      for (final alignment in MakerCanvasAlignment.values) {
        expect(
          () => project.alignComponent('missing', alignment: alignment),
          throwsArgumentError,
        );
        expect(
          () => project.alignComponent(
            project.components.first.id,
            alignment: alignment,
          ),
          throwsFormatException,
        );
        final locked = project.updateComponent(_source.copyWith(locked: true));
        expect(
          () => locked.alignComponent('source', alignment: alignment),
          throwsFormatException,
        );
        for (final rect in [
          _rect.copyWith(x: double.nan),
          _rect.copyWith(y: double.infinity),
          _rect.copyWith(width: double.nan),
          _rect.copyWith(height: double.negativeInfinity),
          _rect.copyWith(width: 0),
          _rect.copyWith(height: -.1),
          _rect.copyWith(width: .009),
          _rect.copyWith(width: project.profile.width + .01),
          _rect.copyWith(height: project.profile.height + .01),
        ]) {
          final invalid = project.updateComponent(_source.copyWith(rect: rect));
          expect(
            () => invalid.alignComponent('source', alignment: alignment),
            throwsFormatException,
          );
          expect(_component(invalid).rect, same(rect));
        }
      }
      expect(jsonEncode(project.toJson()), before);
      final outsideX = project.updateComponent(
        _source.copyWith(rect: _rect.copyWith(x: -5)),
      );
      expect(
        _component(
          outsideX.alignComponent(
            'source',
            alignment: MakerCanvasAlignment.right,
          ),
        ).rect.right,
        project.profile.width,
      );
      expect(
        () => outsideX.alignComponent(
          'source',
          alignment: MakerCanvasAlignment.top,
        ),
        throwsFormatException,
      );
      final outsideY = project.updateComponent(
        _source.copyWith(rect: _rect.copyWith(y: 500)),
      );
      expect(
        _component(
          outsideY.alignComponent(
            'source',
            alignment: MakerCanvasAlignment.top,
          ),
        ).rect.y,
        0,
      );
      expect(
        () => outsideY.alignComponent(
          'source',
          alignment: MakerCanvasAlignment.left,
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'each alignment is one undo step and no-op preserves dirty and redo state',
    () {
      final original = _project();
      final history = ProjectHistory(original);
      final right = history.apply(
        original.alignComponent(
          'source',
          alignment: MakerCanvasAlignment.right,
        ),
      );
      final bottom = history.apply(
        right.alignComponent('source', alignment: MakerCanvasAlignment.bottom),
      );
      expect(history.undo(), same(right));
      history.markSaved();
      expect(history.canRedo, isTrue);
      expect(
        history.apply(
          right.alignComponent('source', alignment: MakerCanvasAlignment.right),
        ),
        same(right),
      );
      expect(history.isDirty, isFalse);
      expect(history.canRedo, isTrue);
      expect(history.redo(), same(bottom));
      expect(history.undo(), same(right));
      expect(history.undo(), same(original));
      expect(history.canUndo, isFalse);
    },
  );

  test('aligned cropped photo survives real save and ZIP/JSON imports with its asset', () async {
    final directory = await Directory.systemTemp.createTemp('maker-alignment-');
    try {
      final repository = MakerProjectRepository(rootDirectory: directory);
      final png = Uint8List.fromList(
        image.encodePng(image.Image(width: 4, height: 3)),
      );
      var project = await repository.addImage(
        _project(),
        png,
        fileName: 'photo.png',
      );
      project = project.updateComponent(
        _source.copyWith(assetId: project.assets.single.id, visible: true),
      );
      final aligned = project
          .alignComponent('source', alignment: MakerCanvasAlignment.right)
          .alignComponent('source', alignment: MakerCanvasAlignment.bottom);
      await repository.save(aligned);
      final reopened = (await MakerProjectRepository(rootDirectory: directory)
          .load(aligned.id))!;
      expect(reopened.toJson(), aligned.toJson());
      final zip = await repository.exportProject(aligned);
      expect(
        ZipDecoder()
            .decodeBytes(zip)
            .files
            .where((file) => file.name.startsWith('assets/')),
        hasLength(1),
      );
      for (final bytes in [zip, await repository.exportProjectJson(aligned)]) {
        final imported = await repository.importProject(bytes);
        expect(_component(imported).toJson(), _component(aligned).toJson());
        expect(imported.assets, hasLength(1));
        expect(
          await repository.readAsset(imported, imported.assets.single.id),
          png,
        );
      }
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
