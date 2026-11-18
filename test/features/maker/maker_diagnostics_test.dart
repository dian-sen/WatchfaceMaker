import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_editor_diagnostics.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final sdk = Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter-3.47.9';
    final file = File(
      '$sdk/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
    );
    final font = FontLoader('sans')
      ..addFont(Future.value(ByteData.sublistView(await file.readAsBytes())));
    await font.load();
  });
  WatchfaceProject base() => WatchfaceProject.create(
    profile: MakerDeviceProfiles.band9,
    template: MakerTemplate.blank,
  );
  test('overflow has component identity and repair makes actual text fit', () {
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
  });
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
