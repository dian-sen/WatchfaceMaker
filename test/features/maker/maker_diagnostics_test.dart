import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_editor_diagnostics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);
  WatchfaceProject base() => WatchfaceProject.create(
    profile: MakerDeviceProfiles.band9,
    template: MakerTemplate.blank,
  );
  test(
    'overflow has component identity and repair makes actual text fit',
    () async {
      var p = base();
      final c =
          MakerComponent.create(
            type: MakerComponentType.text,
            profile: p.profile,
          ).copyWith(
            text: 'Hello World',
            rect: const MakerRect(x: 0, y: 0, width: 90, height: 20),
            style: const MakerStyle(fontSize: 32),
          );
      p = p.addComponent(c);
      final problem = MakerEditorDiagnostics.inspect(p)
          .singleWhere((i) => i.code == 'text_overflow');
      expect(problem.componentId, c.id);
      final fix = MakerEditorDiagnostics.repair(p, problem)!;
      expect(fix.style.fontSize, lessThan(c.style.fontSize));
      expect(
        MakerEditorDiagnostics.inspect(p.updateComponent(fix))
            .where((i) => i.code == 'text_overflow'),
        isEmpty,
      );
      await MakerSceneRasterizer.rasterize(
        p.updateComponent(fix),
        nativeId: '123456789',
      );
    },
  );

  for (final (type, format) in const [
    (MakerComponentType.time, 'HH:mm'),
    (MakerComponentType.time, 'HH:mm:ss'),
    (MakerComponentType.seconds, ''),
    (MakerComponentType.date, 'MM/dd'),
    (MakerComponentType.date, 'dd/MM'),
    (MakerComponentType.date, 'yyyy-MM-dd'),
    (MakerComponentType.battery, ''),
    (MakerComponentType.steps, ''),
  ]) {
    test('${type.name} $format diagnostics match raster cells at their bounds', () async {
      final p = base();
      final component = MakerComponent.create(type: type, profile: p.profile)
          .copyWith(
            format: format,
            style: const MakerStyle(fontSize: 8.25, alignment: 'left'),
            rect: const MakerRect(x: 8, y: 8, width: 160, height: 32),
          );
      final scene = await MakerSceneRasterizer.rasterize(
        p.addComponent(component),
        nativeId: '123456789',
      );
      // Use actual generated sprites as the oracle, including date separators
      // and the battery unit. Whole-string measurement is narrower than these.
      final width =
          scene.numbers.fold<int>(0, (sum, n) => sum + n.maxWidth) +
          scene.elements.whereType<NativeSceneImage>().fold<int>(
            0,
            (sum, image) => sum + image.image.width,
          );
      final height = scene.numbers.map((n) => n.height).reduce(math.max);
      expect(
        MakerEditorDiagnostics.measure(component),
        Size(width.toDouble(), height.toDouble()),
      );
      final exact = component.copyWith(
        rect: component.rect.copyWith(
          width: width.toDouble(),
          height: height.toDouble(),
        ),
      );
      final exactProject = p.addComponent(exact);
      expect(
        MakerEditorDiagnostics.inspect(exactProject)
            .where((i) => i.code == 'text_overflow'),
        isEmpty,
      );
      await MakerSceneRasterizer.rasterize(exactProject, nativeId: '123456789');
      for (final shortage in [const Size(.25, 0), const Size(0, .25)]) {
        final clipped = exact.copyWith(
          rect: exact.rect.copyWith(
            width: exact.rect.width - shortage.width,
            height: exact.rect.height - shortage.height,
          ),
        );
        final clippedProject = p.addComponent(clipped);
        expect(
          MakerEditorDiagnostics.inspect(clippedProject)
              .where((i) => i.code == 'text_overflow')
              .map((i) => i.componentId),
          [component.id],
        );
        await expectLater(
          MakerSceneRasterizer.rasterize(clippedProject, nativeId: '123456789'),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains('组件框不足'),
            ),
          ),
        );
      }
      final oversized = exact.copyWith(
        style: exact.style.copyWith(fontSize: 32),
      );
      final oversizedProject = p.addComponent(oversized);
      final issue = MakerEditorDiagnostics.inspect(oversizedProject)
          .singleWhere((i) => i.code == 'text_overflow');
      final fix = MakerEditorDiagnostics.repair(oversizedProject, issue)!;
      expect(fix.style.fontSize, inInclusiveRange(8, 31));
      final repairedProject = oversizedProject.updateComponent(fix);
      expect(
        MakerEditorDiagnostics.inspect(repairedProject)
            .where((i) => i.code == 'text_overflow'),
        isEmpty,
      );
      await MakerSceneRasterizer.rasterize(
        repairedProject,
        nativeId: '123456789',
      );
    });
  }

  test('numeric repair reaches the readable minimum without a false fit', () async {
    final p = base();
    final component =
        MakerComponent.create(
          type: MakerComponentType.steps,
          profile: p.profile,
        ).copyWith(
          style: const MakerStyle(fontSize: 32),
          rect: const MakerRect(x: 8, y: 8, width: 31, height: 10),
        );
    final project = p.addComponent(component);
    final issue = MakerEditorDiagnostics.inspect(project)
        .singleWhere((i) => i.code == 'text_overflow');
    final fix = MakerEditorDiagnostics.repair(project, issue)!;
    // Roboto's 9px digit advances ceil to 6px cells; six cells only fit at 8px.
    expect(fix.style.fontSize, 8);
    final repaired = project.updateComponent(fix);
    await MakerSceneRasterizer.rasterize(repaired, nativeId: '123456789');
    final history = ProjectHistory(project)..apply(repaired);
    history.undo();
    expect(history.current.components.last.style.fontSize, 32);
    history.redo();
    expect(history.current.components.last.style.fontSize, 8);

    final impossible = component.copyWith(
      rect: component.rect.copyWith(width: 29.75),
    );
    final impossibleProject = p.addComponent(impossible);
    final impossibleIssue = MakerEditorDiagnostics.inspect(impossibleProject)
        .singleWhere((i) => i.code == 'text_overflow');
    expect(
      MakerEditorDiagnostics.repair(impossibleProject, impossibleIssue),
      isNull,
    );
    expect(
      MakerEditorDiagnostics.inspect(
        impossibleProject.updateComponent(
          impossible.copyWith(style: impossible.style.copyWith(fontSize: 8)),
        ),
      ).where((i) => i.code == 'text_overflow'),
      hasLength(1),
    );
  });

  test(
    'static text reports subpixel width and height overflow before rasterizing',
    () async {
      final p = base();
      final component = MakerComponent.create(
        type: MakerComponentType.text,
        profile: p.profile,
      ).copyWith(text: 'Maker', style: const MakerStyle(fontSize: 24));
      final size = MakerEditorDiagnostics.measure(component);
      for (final shortage in [const Size(.25, 0), const Size(0, .25)]) {
        final clipped = component.copyWith(
          rect: MakerRect(
            x: 8,
            y: 8,
            width: size.width - shortage.width,
            height: size.height - shortage.height,
          ),
        );
        final project = p.addComponent(clipped);
        final issue = MakerEditorDiagnostics.inspect(project)
            .singleWhere((i) => i.code == 'text_overflow');
        await expectLater(
          MakerSceneRasterizer.rasterize(project, nativeId: '123456789'),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains('文字放不下'),
            ),
          ),
        );
        final fix = MakerEditorDiagnostics.repair(project, issue)!;
        await MakerSceneRasterizer.rasterize(
          project.updateComponent(fix),
          nativeId: '123456789',
        );
      }
    },
  );

  test(
    '12-hour layouts remain editable and candidate export stays rejected',
    () async {
      final p = base();
      for (final format in ['hh:mm', 'hh:mm:ss']) {
        final component =
            MakerComponent.create(
              type: MakerComponentType.time,
              profile: p.profile,
            ).copyWith(
              format: format,
              style: const MakerStyle(fontSize: 16),
              rect: const MakerRect(x: 8, y: 8, width: 170, height: 32),
            );
        var digitWidth = 0, markerWidth = 0, height = 0;
        for (final glyph in [...List.generate(10, (i) => '$i'), ':']) {
          final painter = TextPainter(
            text: TextSpan(
              text: glyph,
              style: TextStyle(
                fontSize: 16,
                fontFamily: MakerFonts.resolve('sans'),
                height: 1,
              ),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 1,
          )..layout();
          try {
            if (glyph == ':') {
              markerWidth = math.max(1, painter.width.ceil());
            } else {
              digitWidth = math.max(digitWidth, painter.width.ceil());
            }
            height = math.max(height, painter.height.ceil());
          } finally {
            painter.dispose();
          }
        }
        final groups = format.endsWith(':ss') ? 3 : 2;
        final width = groups * 2 * digitWidth + (groups - 1) * markerWidth;
        expect(
          MakerEditorDiagnostics.measure(component),
          Size(width.toDouble(), height.toDouble()),
        );
        await expectLater(
          MakerSceneRasterizer.rasterize(
            p.addComponent(component),
            nativeId: '123456789',
          ),
          throwsA(
            isA<FormatException>().having(
              (error) => error.message,
              'message',
              contains('time格式尚不支持实验编译'),
            ),
          ),
        );
      }
    },
  );

  test('repair respects locked layers and minimum readable type', () {
    var p = base();
    final c =
        MakerComponent.create(
          type: MakerComponentType.text,
          profile: p.profile,
        ).copyWith(
          text: 'A long message',
          rect: const MakerRect(x: 0, y: 0, width: 1, height: 1),
        );
    p = p.addComponent(c);
    final issue = MakerEditorDiagnostics.inspect(p)
        .singleWhere((i) => i.code == 'text_overflow');
    expect(MakerEditorDiagnostics.repair(p, issue), isNull);
    expect(
      MakerEditorDiagnostics.repair(
        p.updateComponent(c.copyWith(locked: true)),
        issue,
      ),
      isNull,
    );
  });
  test(
    'out of bounds can be corrected and undo preserves original geometry',
    () {
      var p = base();
      final c = MakerComponent.create(
        type: MakerComponentType.text,
        profile: p.profile,
      ).copyWith(rect: const MakerRect(x: -20, y: 480, width: 220, height: 50));
      p = p.addComponent(c);
      final issue = MakerEditorDiagnostics.inspect(p)
          .firstWhere((i) => i.code == 'out_of_bounds');
      final fix = MakerEditorDiagnostics.repair(p, issue)!;
      expect(fix.rect.x, 0);
      expect(fix.rect.right, 192);
      expect(fix.rect.bottom, 490);
      final history = ProjectHistory(p)..apply(p.updateComponent(fix));
      history.undo();
      expect(history.current.components.last.rect.x, -20);
    },
  );
  test(
    'missing photo empty text hidden text and zoom quality are distinct',
    () {
      var p = base();
      final photo = MakerComponent.create(
        type: MakerComponentType.image,
        profile: p.profile,
      );
      final text = MakerComponent.create(
        type: MakerComponentType.text,
        profile: p.profile,
      ).copyWith(text: '');
      p = p.addComponent(photo).addComponent(text);
      expect(
        MakerEditorDiagnostics.inspect(p).map((i) => i.code),
        containsAll(['missing_asset', 'empty_text']),
      );
      final asset = MakerAsset(
        id: 'photo',
        path: 'assets/${'a' * 64}.png',
        mimeType: 'image/png',
        bytes: 20,
        sha256: 'a' * 64,
        width: 200,
        height: 200,
      );
      p = p
          .copyWith(assets: [asset])
          .updateComponent(
            photo.copyWith(
              assetId: 'photo',
              crop: const MakerImageCrop(zoom: 4),
            ),
          );
      expect(
        MakerEditorDiagnostics.inspect(p).map((i) => i.code),
        contains('image_upscaled'),
      );
      p = p.updateComponent(text.copyWith(visible: false));
      expect(
        MakerEditorDiagnostics.inspect(p).map((i) => i.code),
        isNot(contains('empty_text')),
      );
    },
  );
}
