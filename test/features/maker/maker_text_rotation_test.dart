import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_export_service.dart';
import 'package:oronbox/src/features/maker/compiler/maker_project_scene_adapter.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_renderer.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_canvas.dart';
import 'package:oronbox/src/features/maker/presentation/maker_editor_diagnostics.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';
import 'package:oronbox/src/features/maker/presentation/maker_text_metrics.dart';

const _angles = [0, 90, 180, 270];
const _profiles = [
  MakerDeviceProfiles.band8Pro,
  MakerDeviceProfiles.band9Pro,
  MakerDeviceProfiles.band10,
];
const _background = 0xff203040;
const _sample = MakerPreviewData(second: 7);
const _evidenceVariable = 'MAKER_TEXT_ROTATION_EVIDENCE_DIR';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);
  final evidence = <_Evidence>[];
  var scheduled = 0;
  var passed = 0;

  // Counting every registered regression also prevents filtered runs from
  // publishing a bundle that appears to represent the complete suite.
  void regression(String description, FutureOr<void> Function() body) {
    scheduled++;
    test(description, () async {
      await body();
      passed++;
    }, timeout: const Timeout(Duration(minutes: 3)));
  }

  tearDownAll(() async {
    final output = Platform.environment[_evidenceVariable];
    if (output == null || output.trim().isEmpty) return;
    if (passed != scheduled || evidence.length != _profiles.length) return;
    await _writeEvidence(output, evidence, passed, scheduled);
  });

  regression(
    'legacy style and schema 1/2 projects default rotation to zero',
    () {
      expect(const MakerStyle().textRotation, 0);
      expect(MakerStyle.fromJson(<String, dynamic>{}).textRotation, 0);
      for (final version in [1, 2]) {
        final original = _project(_label());
        final legacy = _json(original.toJson())..['schemaVersion'] = version;
        for (final component in legacy['components'] as List) {
          (component['style'] as Map).remove('textRotation');
        }
        final reopened = WatchfaceProject.fromJson(legacy);
        expect(
          reopened.components.every((c) => c.style.textRotation == 0),
          isTrue,
        );
        expect(reopened.toJson(), original.toJson());
      }
    },
  );

  regression('quarter turns survive style, component and project JSON without moving the frame', () {
    for (final angle in _angles) {
      final style = const MakerStyle(
        color: 0xb0f08020,
        fontSize: 20,
        letterSpacing: 2.25,
        bold: true,
        opacity: .65,
        alignment: 'right',
      ).copyWith(textRotation: angle);
      expect(style.textRotation, angle);
      expect(style.copyWith(fontSize: 21).textRotation, angle);
      expect(style.toJson()['textRotation'], angle);
      expect(
        MakerStyle.fromJson(_json(style.toJson())).toJson(),
        style.toJson(),
      );
      final label = _label().copyWith(style: style);
      final beforeRect = _json(label.rect.toJson());
      final reopened = MakerComponent.fromJson(_json(label.toJson()));
      expect(reopened.style.textRotation, angle);
      expect(reopened.toJson(), label.toJson());
      expect(reopened.rect.toJson(), beforeRect);
      final project = _project(label);
      expect(
        WatchfaceProject.fromJson(_json(project.toJson())).toJson(),
        project.toJson(),
      );
    }
    expect(
      const MakerStyle(textRotation: 270)
          .copyWith(textRotation: 0)
          .textRotation,
      0,
    );
  });

  regression('rotation JSON accepts only four integer values and never normalizes malformed input', () {
    for (final invalid in <Object?>[
      null,
      true,
      false,
      '',
      '0',
      '90',
      '270',
      0.0,
      90.0,
      180.0,
      270.0,
      .5,
      -360,
      -90,
      -1,
      1,
      45,
      89,
      91,
      179,
      181,
      269,
      271,
      360,
      450,
      double.nan,
      double.infinity,
      double.negativeInfinity,
      <Object>[],
      <String, Object>{},
    ]) {
      expect(
        () => MakerStyle.fromJson(<String, dynamic>{'textRotation': invalid}),
        throwsFormatException,
        reason: 'style rotation=$invalid',
      );
      final component = _json(_label().toJson());
      (component['style'] as Map)['textRotation'] = invalid;
      expect(
        () => MakerComponent.fromJson(component),
        throwsFormatException,
        reason: 'component rotation=$invalid',
      );
      final project = _json(_project(_label()).toJson());
      (project['components'] as List).last['style']['textRotation'] = invalid;
      expect(
        () => WatchfaceProject.fromJson(project),
        throwsFormatException,
        reason: 'project rotation=$invalid',
      );
    }
  });

  for (final type in MakerComponentType.values.where(
    (t) => t != MakerComponentType.text,
  )) {
    final typeName = type.name;
    regression(
      '$typeName rejects nonzero rotation at parser and candidate boundaries',
      () async {
        final component = MakerComponent.create(
          type: type,
          profile: MakerDeviceProfiles.band10,
          layer: type == MakerComponentType.background ? 0 : 1,
        );
        expect(
          MakerComponent.fromJson(_json(component.toJson())).style.textRotation,
          0,
        );
        for (final angle in _angles.skip(1)) {
          final invalid = component.copyWith(
            style: component.style.copyWith(textRotation: angle),
          );
          expect(invalid.validateTextRotation, throwsFormatException);
          expect(
            () => MakerComponent.fromJson(_json(invalid.toJson())),
            throwsA(
              isA<FormatException>().having(
                (e) => e.message,
                'message',
                contains('旋转'),
              ),
            ),
          );
          final base = _blank(MakerDeviceProfiles.band10);
          final project = type == MakerComponentType.background
              ? base.copyWith(components: [invalid])
              : base.addComponent(invalid);
          expect(
            () => MakerProjectSceneAdapter.validate(project),
            throwsA(
              isA<FormatException>().having(
                (e) => e.message,
                'message',
                contains('旋转'),
              ),
            ),
          );
          final issue = MakerDiagnostics.inspect(project)
              .singleWhere((d) => d.code == 'invalid_project');
          expect(issue.severity, MakerDiagnosticSeverity.error);
          expect(issue.componentId, isNull);
          expect(issue.message, contains('旋转'));
          await expectLater(_build(project), throwsFormatException);
        }
      },
    );
  }

  regression('direct malformed text reports invalid_project without crashing editor diagnostics', () async {
    for (final angle in [-90, 45, 360]) {
      final label = _label().copyWith(style: MakerStyle(textRotation: angle));
      final project = _project(label);
      expect(label.validateTextRotation, throwsFormatException);
      expect(
        () => MakerEditorDiagnostics.measure(label),
        throwsFormatException,
      );
      final painter = _painter(label);
      try {
        expect(
          () => MakerTextMetrics.textSize(label, painter),
          throwsFormatException,
        );
        final recorder = ui.PictureRecorder();
        try {
          expect(
            () => MakerTextMetrics.paintText(Canvas(recorder), label, painter),
            throwsFormatException,
          );
        } finally {
          recorder.endRecording().dispose();
        }
      } finally {
        painter.dispose();
      }
      final issues = MakerEditorDiagnostics.inspect(project);
      final issue = issues.singleWhere((d) => d.code == 'invalid_project');
      expect(issue.severity, MakerDiagnosticSeverity.error);
      expect(issue.componentId, isNull);
      expect(
        issue.message,
        angle == 45 ? '文字旋转须为 0、90、180 或 270 度' : 'style.textRotation 不是范围内的整数',
      );
      expect(issues.where((d) => d.code == 'text_overflow'), isEmpty);
      expect(MakerEditorDiagnostics.repair(project, issue), isNull);
      await expectLater(_build(project), throwsFormatException);
    }
  });

  regression('rotation changes participate in dirty state, undo, redo and branch replacement', () {
    final original = _project(_label());
    final history = ProjectHistory(original);
    for (final angle in _angles.skip(1)) {
      history.apply(_rotate(history.current, 'label', angle));
      expect(_component(history.current, 'label').style.textRotation, angle);
      expect(history.isDirty, isTrue);
    }
    history.markSaved();
    expect(history.isDirty, isFalse);
    for (final angle in [180, 90, 0]) {
      history.undo();
      expect(_component(history.current, 'label').style.textRotation, angle);
      expect(history.isDirty, isTrue);
    }
    for (final angle in [90, 180, 270]) {
      history.redo();
      expect(_component(history.current, 'label').style.textRotation, angle);
    }
    expect(history.isDirty, isFalse);
    history.undo();
    history.apply(_rotate(history.current, 'label', 0));
    expect(history.canRedo, isFalse);
    expect(
      _component(history.current, 'label').rect.toJson(),
      _label().rect.toJson(),
    );
  });

  regression('component duplication retains rotation, spacing and crop as independent state', () {
    final original = _project(
      _label().copyWith(
        style: const MakerStyle(
          textRotation: 270,
          letterSpacing: 3.5,
          opacity: .55,
          alignment: 'right',
        ),
        crop: const MakerImageCrop(zoom: 2, x: .2, y: .8),
      ),
    );
    final before = _json(original.toJson());
    final duplicated = original.duplicateComponent(
      'label',
      newId: 'label-copy',
    );
    final copy = _component(duplicated, 'label-copy');
    expect(copy.style.toJson(), _component(original, 'label').style.toJson());
    expect(copy.crop.toJson(), _component(original, 'label').crop.toJson());
    final changed = duplicated.updateComponent(
      copy.copyWith(style: copy.style.copyWith(textRotation: 90)),
    );
    expect(_component(changed, 'label-copy').style.textRotation, 90);
    expect(_component(changed, 'label').style.textRotation, 270);
    expect(original.toJson(), before);
  });

  regression('profile adaptation retains quarter turns on hidden locked text while scaling local geometry', () {
    for (final source in MakerDeviceProfiles.all) {
      for (final angle in _angles) {
        final label = _label().copyWith(
          visible: false,
          locked: true,
          style: MakerStyle(
            textRotation: angle,
            fontSize: 20,
            letterSpacing: 3,
          ),
        );
        final original = _project(label, profile: source);
        final before = _json(original.toJson());
        for (final target in MakerDeviceProfiles.all) {
          final scale = math.min(
            target.width / source.width,
            target.height / source.height,
          );
          final adapted = original.adaptToProfile(target);
          final text = _component(adapted, 'label');
          expect(text.style.textRotation, angle);
          expect(text.style.fontSize, closeTo(20 * scale, 1e-9));
          expect(text.style.letterSpacing, closeTo(3 * scale, 1e-9));
          expect(text.rect.width, closeTo(label.rect.width * scale, 1e-9));
          expect(text.rect.height, closeTo(label.rect.height * scale, 1e-9));
          expect(text.visible, isFalse);
          expect(text.locked, isTrue);
          expect(
            WatchfaceProject.fromJson(_json(adapted.toJson())).toJson(),
            adapted.toJson(),
          );
        }
        expect(original.toJson(), before);
      }
    }
  });

  regression('save/reopen, portable JSON, wfproject ZIP, duplication and restore retain every angle', () async {
    final root = await Directory.systemTemp.createTemp(
      'maker-text-rotation-storage-',
    );
    try {
      var repository = MakerProjectRepository(rootDirectory: root);
      final original = _project(_label());
      for (final angle in _angles) {
        final project = _rotate(original, 'label', angle);
        await repository.save(project);
        repository = MakerProjectRepository(rootDirectory: root);
        expect((await repository.load(project.id))!.toJson(), project.toJson());
        final portable = await repository.exportProjectJson(project);
        final packed = await repository.exportProject(project);
        expect(packed.take(2), [0x50, 0x4b]);
        final archive = ZipDecoder().decodeBytes(packed);
        final jsonFile = archive.files.singleWhere(
          (f) => f.name == 'project.json',
        );
        final raw = jsonDecode(
          utf8.decode(jsonFile.content as List<int>),
        ) as Map<String, dynamic>;
        expect(WatchfaceProject.fromJson(raw).toJson(), project.toJson());
        for (final bytes in [portable, packed]) {
          final imported = await repository.importProject(bytes);
          expect(imported.id, isNot(project.id));
          expect(_content(imported), _content(project));
          expect(
            _component(
              (await repository.load(imported.id))!,
              'label',
            ).style.textRotation,
            angle,
          );
        }
      }
      final copy = await repository.duplicate(original.id);
      expect(copy.id, isNot(original.id));
      expect(_component(copy, 'label').style.textRotation, 270);
      final adapted = await repository.duplicateForProfile(
        original.id,
        profile: MakerDeviceProfiles.band8Pro,
      );
      expect(adapted.profile.id, 'band8pro');
      expect(_component(adapted, 'label').style.textRotation, 270);
      final points = await repository.listRestorePoints(original.id);
      expect(
        points.map((p) => _component(p.project, 'label').style.textRotation),
        [180, 90, 0],
      );
      final selected = points.singleWhere(
        (p) => _component(p.project, 'label').style.textRotation == 90,
      );
      final restored = await repository.restorePoint(original.id, selected.id);
      expect(restored.id, original.id);
      expect(_component(restored, 'label').style.textRotation, 90);
      repository = MakerProjectRepository(rootDirectory: root);
      expect(
        _component(
          (await repository.load(original.id))!,
          'label',
        ).style.textRotation,
        90,
      );
      expect(
        (await repository.listRestorePoints(original.id))
            .map((p) => _component(p.project, 'label').style.textRotation),
        contains(270),
      );
      expect(
        _component(
          (await repository.load(copy.id))!,
          'label',
        ).style.textRotation,
        270,
      );
      expect(
        _component(
          (await repository.load(adapted.id))!,
          'label',
        ).style.textRotation,
        270,
      );
    } finally {
      await root.delete(recursive: true);
    }
  });

  regression('real text measurements swap occupied width and height only on odd quarter turns', () {
    final base = _label().copyWith(
      text: 'Rotation >',
      style: const MakerStyle(fontSize: 22, letterSpacing: 2.5),
    );
    final independent = _painter(base);
    try {
      expect(independent.width, greaterThan(independent.height * 2));
      for (final angle in _angles) {
        final label = base.copyWith(
          style: base.style.copyWith(textRotation: angle),
        );
        final actual = MakerTextMetrics.text(label, label.text);
        try {
          final expected = angle == 90 || angle == 270
              ? Size(independent.height, independent.width)
              : independent.size;
          expect(actual.size, independent.size);
          expect(MakerTextMetrics.textSize(label, actual), expected);
          expect(MakerEditorDiagnostics.measure(label), expected);
          expect(label.rect.toJson(), base.rect.toJson());
        } finally {
          actual.dispose();
        }
      }
    } finally {
      independent.dispose();
    }
  });

  for (final angle in _angles) {
    regression(
      '$angle degree center paint matches independent local coordinates for all alignments and clipping',
      () async {
        for (final alignment in ['left', 'center', 'right']) {
          for (final text in ['R1>', 'OVERSIZED ROTATION >']) {
            final label = _label().copyWith(
              text: text,
              rect: const MakerRect(x: 71, y: 83, width: 66.5, height: 107.25),
              style: MakerStyle(
                textRotation: angle,
                alignment: alignment,
                fontSize: 20,
                letterSpacing: 2.25,
                color: 0xb0f08020,
                opacity: .65,
              ),
            );
            const origin = Offset(13.25, 17.5);
            final painter = MakerTextMetrics.text(
              label,
              label.text,
              color: _color(label.style.color, label.style.opacity),
            );
            final independent = _painter(label);
            try {
              final actual = await _raster(
                104,
                145,
                (canvas) => MakerTextMetrics.paintText(
                  canvas,
                  label,
                  painter,
                  origin: origin,
                ),
              );
              final expected = await _raster(
                104,
                145,
                (canvas) => _paintOracleText(
                  canvas,
                  label,
                  independent,
                  origin: origin,
                ),
              );
              _expectPixels(
                actual,
                expected,
                '$angle $alignment $text',
                tolerance: 2,
              );
              _expectOutsideTransparent(
                actual,
                Rect.fromLTWH(
                  origin.dx,
                  origin.dy,
                  label.rect.width,
                  label.rect.height,
                ),
              );
              expect(_nontransparent(actual), greaterThan(0));
              expect(label.rect.x, 71);
              expect(label.rect.y, 83);
            } finally {
              painter.dispose();
              independent.dispose();
            }
          }
        }
      },
    );
  }

  regression('rotation fit uses swapped logical dimensions at exact and subpixel boundaries', () async {
    for (final angle in _angles) {
      final label = _label().copyWith(
        text: 'WW',
        style: MakerStyle(textRotation: angle, fontSize: 24, letterSpacing: 5),
      );
      final painter = _painter(label);
      try {
        final swapped = angle == 90 || angle == 270;
        final width = swapped ? painter.height : painter.width;
        final height = swapped ? painter.width : painter.height;
        final exact = label.copyWith(
          rect: MakerRect(x: 10.25, y: 20.25, width: width, height: height),
        );
        expect(
          MakerEditorDiagnostics.inspect(_project(exact))
              .where((d) => d.code == 'text_overflow'),
          isEmpty,
        );
        final result = await _build(_project(exact));
        final layer = result.decodedScene.elements
            .whereType<NativeSceneImage>()
            .single
            .image;
        _expectPixels(
          layer,
          await _oracleTextLayer(exact),
          '$angle exact fit',
          tolerance: 2,
        );
        for (final rect in [
          exact.rect.copyWith(width: width - .125),
          exact.rect.copyWith(height: height - .125),
        ]) {
          final project = _project(exact.copyWith(rect: rect));
          final issue = MakerEditorDiagnostics.inspect(project)
              .singleWhere((d) => d.code == 'text_overflow');
          expect(issue.componentId, label.id);
          await expectLater(
            _build(project),
            throwsA(
              isA<FormatException>().having(
                (e) => e.message,
                'message',
                contains('文字放不下'),
              ),
            ),
          );
        }
      } finally {
        painter.dispose();
      }
    }
  });

  regression(
    'empty rotated text remains a transparent resource and reports empty_text',
    () async {
      for (final angle in _angles) {
        final label = _label().copyWith(
          text: '',
          rect: const MakerRect(x: 0, y: 0, width: 40, height: 44),
          style: MakerStyle(textRotation: angle, fontSize: 20),
        );
        final project = _project(label);
        final issues = MakerEditorDiagnostics.inspect(project);
        expect(
          issues.singleWhere((d) => d.code == 'empty_text').componentId,
          label.id,
        );
        expect(issues.where((d) => d.code == 'text_overflow'), isEmpty);
        final result = await _build(project);
        final image = result.decodedScene.elements
            .whereType<NativeSceneImage>()
            .single
            .image;
        expect((image.width, image.height), (40, 44));
        expect(_nontransparent(image), 0);
        _expectPixels(
          image,
          await _oracleTextLayer(label),
          '$angle empty text',
        );
      }
    },
  );

  regression('overflow repair preserves rotation, opacity and spacing and keeps the fixed frame', () async {
    final label = _label().copyWith(
      text: 'WWWW',
      rect: const MakerRect(x: 12, y: 24, width: 24, height: 100),
      style: const MakerStyle(
        textRotation: 90,
        fontSize: 40,
        letterSpacing: 2,
        opacity: .6,
        alignment: 'right',
      ),
    );
    final project = _project(label);
    final issue = MakerEditorDiagnostics.inspect(project)
        .singleWhere((d) => d.code == 'text_overflow');
    final repaired = MakerEditorDiagnostics.repair(project, issue);
    expect(repaired, isNotNull);
    expect(repaired!.style.textRotation, 90);
    expect(repaired.style.letterSpacing, 2);
    expect(repaired.style.opacity, .6);
    expect(repaired.style.alignment, 'right');
    expect(repaired.style.fontSize, lessThan(label.style.fontSize));
    expect(repaired.rect.toJson(), label.rect.toJson());
    final fixed = project.updateComponent(repaired);
    expect(
      MakerEditorDiagnostics.inspect(fixed)
          .where((d) => d.code == 'text_overflow'),
      isEmpty,
    );
    await _build(fixed);
  });

  regression(
    'rotation does not enable Band 8 export or disabled Band 9/11 codecs',
    () async {
      expect(MakerBinTarget.all.where((t) => t.canExport).map((t) => t.id), [
        'band8pro',
        'band9pro',
        'band10',
      ]);
      for (final profile in [
        MakerDeviceProfiles.band8,
        MakerDeviceProfiles.band9,
        MakerDeviceProfiles.band11,
      ]) {
        final target = MakerBinTarget.byId(profile.id);
        expect(target.canExport, isFalse);
        expect(profile.binExportCapability, MakerExportCapability.unavailable);
        if (profile.id == 'band8') {
          expect(target.canSerialize, isTrue);
          expect(target.canRecognize, isTrue);
          expect(target.limitation, contains('诊断'));
        } else {
          expect(target.canSerialize, isFalse);
          expect(target.canRecognize, isFalse);
        }
        final project = _project(
          _label().copyWith(style: const MakerStyle(textRotation: 90)),
          profile: profile,
        );
        expect(
          MakerDiagnostics.inspect(project)
              .singleWhere((d) => d.code == 'bin_export_unavailable')
              .severity,
          MakerDiagnosticSeverity.info,
        );
        await expectLater(
          _build(project),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'limitation',
              target.limitation,
            ),
          ),
        );
      }
    },
  );

  regression(
    'rotated static-only preview stays stable when simulated values change',
    () async {
      for (final angle in _angles) {
        final project = _project(
          _label().copyWith(
            style: MakerStyle(textRotation: angle, fontSize: 20),
          ),
        );
        final target = MakerBinTarget.byId(project.profile.id);
        final result = await _build(project);
        final bytesBefore = Uint8List.fromList(result.binary.bytes);
        final expected = await _oracle(
          project,
          previewWidth: target.previewWidth,
          previewHeight: target.previewHeight,
        );
        final changed = await result.renderPreview(
          const MakerPreviewData(second: 59, steps: 999999, battery: 100),
        );
        _expectPixels(
          await _decodePng(changed),
          expected.full,
          '$angle static-only values',
          tolerance: 2,
        );
        _expectPixels(
          await _decodePng(result.previewPng),
          expected.full,
          '$angle static-only original',
          tolerance: 2,
        );
        expect(result.binary.bytes, orderedEquals(bytesBefore));
      }
    },
  );

  for (final profile in _profiles) {
    final profileId = profile.id;
    regression(
      '$profileId actual BIN and PNG four-corner rotation match independent pixels with crop and opacity',
      () async {
        final root = await Directory.systemTemp.createTemp(
          'maker-text-rotation-candidate-',
        );
        ui.Image? photo;
        try {
          final repository = MakerProjectRepository(rootDirectory: root);
          final source = await _photo();
          final sourcePng = await _png(source);
          photo = await _image(source);
          var project = await repository.addImage(
            _fixture(profile),
            sourcePng,
            fileName: 'rotation-photo.png',
          );
          final asset = project.assets.single;
          project = project.addComponent(
            MakerComponent(
              id: 'photo',
              type: MakerComponentType.image,
              layer: 5,
              rect: MakerRect(
                x: 16.25,
                y: 180.25,
                width: profile.width - 32.5,
                height: 80.5,
              ),
              assetId: asset.id,
              crop: const MakerImageCrop(zoom: 1.7, x: .18, y: .77),
              style: const MakerStyle(backgroundColor: 0x70205080, opacity: .7),
            ),
          );
          final images = <String, ui.Image>{asset.id: photo};
          final before = _json(project.toJson());
          await repository.save(project);
          final reopened = (await MakerProjectRepository(rootDirectory: root)
              .load(project.id))!;
          expect(reopened.toJson(), project.toJson());
          final portable = await repository.exportProjectJson(project);
          final packed = await repository.exportProject(project);
          final embeddedAssets =
              (jsonDecode(utf8.decode(portable)) as Map)['embeddedAssets']
                  as Map;
          expect(base64Decode(embeddedAssets[asset.id] as String), sourcePng);
          for (final bytes in [portable, packed]) {
            final imported = await repository.importProject(bytes);
            expect(_content(imported), _content(project));
            expect(await repository.readAsset(imported, asset.id), sourcePng);
          }
          final target = MakerBinTarget.byId(profile.id);
          final scene = await MakerSceneRasterizer.rasterize(
            project,
            nativeId: '123456789',
            images: images,
            previewData: _sample,
            previewWidth: target.previewWidth,
            previewHeight: target.previewHeight,
          );
          final result = await _build(project, images: images);
          final inspection = const MakerBinCompiler().inspect(
            result.binary.bytes,
            targetId: profile.id,
          );
          final decoded = inspection.decodedScene;
          expect(inspection.deviceValidated, isFalse);
          expect(result.binary.deviceValidated, isFalse);
          expect(
            result.binary.sha256Hex,
            crypto.sha256.convert(result.binary.bytes).toString(),
          );
          expect(
            (decoded.width, decoded.height),
            (profile.width, profile.height),
          );
          expect(
            (decoded.preview.width, decoded.preview.height),
            (target.previewWidth, target.previewHeight),
          );
          final report = jsonDecode(utf8.decode(result.reportJson)) as Map;
          expect(report['candidateOnly'], isTrue);
          expect(report['deviceValidated'], isFalse);
          expect((report['target'] as Map)['id'], profile.id);
          expect(
            (report['candidate'] as Map)['sha256'],
            result.binary.sha256Hex,
          );
          final oracle = await _oracle(
            project,
            images: images,
            previewWidth: target.previewWidth,
            previewHeight: target.previewHeight,
          );
          _expectStaticLayers(project, scene, oracle, 'scene');
          _expectStaticLayers(project, decoded, oracle, 'BIN readback');
          _expectPixels(
            scene.preview,
            oracle.embedded,
            '$profileId scene embedded',
            tolerance: 2,
          );
          _expectPixels(
            decoded.preview,
            oracle.embedded,
            '$profileId BIN embedded',
            tolerance: 2,
          );
          _expectPixels(
            await _decodePng(result.previewPng),
            oracle.full,
            '$profileId full PNG',
            tolerance: 2,
          );
          _expectPixels(
            await _decodePng(result.embeddedPreviewPng),
            oracle.embedded,
            '$profileId embedded PNG',
            tolerance: 2,
          );
          _expectPixels(
            await NativeSceneRenderer.render(
              decoded,
              valueFor: _sample.sourceValue,
            ),
            oracle.full,
            '$profileId decoded scene',
            tolerance: 2,
          );
          final editorPng = await renderMakerPng(
            project,
            data: _sample,
            images: images,
          );
          _expectPixels(
            await _decodePng(editorPng),
            oracle.full,
            '$profileId editor PNG',
            tolerance: 2,
          );
          final directCanvas = await _raster(
            profile.width,
            profile.height,
            (canvas) =>
                MakerCanvasPainter(
                  document: project,
                  data: _sample,
                  images: images,
                ).paint(
                  canvas,
                  Size(profile.width.toDouble(), profile.height.toDouble()),
                ),
          );
          final directExpected = await _directOracle(project, images: images);
          _expectPixels(
            directCanvas,
            directExpected,
            '$profileId direct MakerCanvasPainter',
            tolerance: 2,
          );
          final baselineProject = project.copyWith(
            components: [
              for (final c in project.components)
                if (c.type == MakerComponentType.text)
                  c.copyWith(style: c.style.copyWith(textRotation: 0))
                else
                  c,
            ],
          );
          final baseline = await _build(baselineProject, images: images);
          final baselineOracle = await _oracle(
            baselineProject,
            images: images,
            previewWidth: target.previewWidth,
            previewHeight: target.previewHeight,
          );
          _expectPixels(
            await _decodePng(baseline.previewPng),
            baselineOracle.full,
            '$profileId zero rotation',
            tolerance: 2,
          );
          _expectNumbersUnchanged(baseline.decodedScene, decoded);
          final actualStatics = decoded.elements
              .whereType<NativeSceneImage>()
              .toList();
          final baselineStatics = baseline.decodedScene.elements
              .whereType<NativeSceneImage>()
              .toList();
          for (var i = 0; i < _angles.length; i++) {
            expect(_nontransparent(actualStatics[i].image), greaterThan(0));
            if (i == 0) {
              _expectPixels(
                actualStatics[i].image,
                baselineStatics[i].image,
                'zero-degree baseline',
              );
            } else {
              expect(
                actualStatics[i].image.rgba,
                isNot(orderedEquals(baselineStatics[i].image.rgba)),
                reason:
                    'quarter turn must change the asymmetric glyph at corner $i',
              );
            }
          }
          _expectPixels(
            actualStatics.last.image,
            baselineStatics.last.image,
            'photo crop remains unchanged',
          );
          final binaryBeforePreview = Uint8List.fromList(result.binary.bytes);
          final laterSample = const MakerPreviewData(second: 59);
          final secondPreview = await result.renderPreview(laterSample);
          final secondOracle = await _oracle(
            project,
            images: images,
            previewWidth: target.previewWidth,
            previewHeight: target.previewHeight,
            data: laterSample,
          );
          _expectPixels(
            await _decodePng(secondPreview),
            secondOracle.full,
            '$profileId changed seconds preview',
            tolerance: 2,
          );
          expect(secondPreview, isNot(orderedEquals(result.previewPng)));
          expect(result.binary.bytes, orderedEquals(binaryBeforePreview));
          expect(
            result.binary.sha256Hex,
            crypto.sha256.convert(result.binary.bytes).toString(),
          );
          expect(project.toJson(), before);
          evidence.add(
            _Evidence(
              project: project,
              result: result,
              oracle: oracle,
              editorPng: editorPng,
              directPng: await _png(directCanvas),
              directOraclePng: await _png(directExpected),
              portable: portable,
              packed: packed,
              assets: <String, Uint8List>{asset.path: sourcePng},
            ),
          );
        } finally {
          photo?.dispose();
          await root.delete(recursive: true);
        }
      },
    );
  }
}

Map<String, dynamic> _json(Map value) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);
Map<String, Object?> _content(WatchfaceProject project) => project.toJson()
  ..remove('id')
  ..remove('updatedAt');
MakerComponent _component(WatchfaceProject project, String id) =>
    project.components.singleWhere((c) => c.id == id);
WatchfaceProject _rotate(WatchfaceProject project, String id, int angle) {
  final component = _component(project, id);
  return project.updateComponent(
    component.copyWith(style: component.style.copyWith(textRotation: angle)),
  );
}

MakerComponent _label() => const MakerComponent(
  id: 'label',
  type: MakerComponentType.text,
  layer: 1,
  rect: MakerRect(x: 12, y: 24, width: 96, height: 132),
  text: 'R1>',
  style: MakerStyle(fontSize: 20),
);
WatchfaceProject _blank(MakerDeviceProfile profile) {
  final project = WatchfaceProject.create(
    profile: profile,
    template: MakerTemplate.blank,
    id: 'rotation-${profile.id}',
    name: 'Text rotation',
    now: DateTime.utc(2026, 12, 4),
  );
  return project.copyWith(
    components: [
      project.components.single.copyWith(
        id: 'background',
        style: const MakerStyle(color: _background),
      ),
    ],
  );
}

WatchfaceProject _project(
  MakerComponent label, {
  MakerDeviceProfile profile = MakerDeviceProfiles.band10,
}) => _blank(profile).addComponent(label);
Future<MakerBinExportResult> _build(
  WatchfaceProject project, {
  Map<String, ui.Image> images = const {},
}) => MakerBinExportService.build(
  project,
  targetId: project.profile.id,
  images: images,
  previewData: _sample,
);

WatchfaceProject _fixture(MakerDeviceProfile profile) {
  var project = _blank(profile);
  final width = profile.width.toDouble(), height = profile.height.toDouble();
  final frames = [
    const MakerRect(x: 0, y: 0, width: 120, height: 54),
    MakerRect(x: width - 54, y: 0, width: 54, height: 120),
    MakerRect(x: 0, y: height - 54, width: 120, height: 54),
    MakerRect(x: width - 54, y: height - 120, width: 54, height: 120),
  ];
  const alignments = ['left', 'center', 'right', 'left'];
  const colors = [0xfff08020, 0xb020d0f0, 0xffd0e0f0, 0xff9def84];
  for (var i = 0; i < _angles.length; i++) {
    final angle = _angles[i], number = i + 1;
    project = project.addComponent(
      MakerComponent(
        id: 'corner-$angle',
        type: MakerComponentType.text,
        layer: i + 1,
        text: 'R$number>',
        rect: frames[i],
        style: MakerStyle(
          textRotation: angle,
          fontSize: 20,
          letterSpacing: 1.5,
          bold: i == 2,
          alignment: alignments[i],
          color: colors[i],
          opacity: i == 1 ? .65 : 1,
        ),
      ),
    );
  }
  return project.addComponent(
    MakerComponent(
      id: 'seconds',
      type: MakerComponentType.seconds,
      layer: 6,
      rect: MakerRect(x: 12, y: 320, width: width - 24, height: 32),
      style: const MakerStyle(
        fontSize: 18,
        digitSpacing: 3,
        alignment: 'left',
        color: 0xb0abcdef,
        opacity: .8,
      ),
    ),
  );
}

Color _color(int argb, double opacity) =>
    Color(argb).withValues(alpha: ((argb >> 24) & 255) / 255 * opacity);

// Oracle text, coordinates, crop and composition below do not call
// MakerTextMetrics, MakerProjectSceneAdapter or NativeSceneRenderer.
TextPainter _painter(MakerComponent c, {String? text}) => TextPainter(
  text: TextSpan(
    text: text ?? c.text,
    style: TextStyle(
      fontFamily: c.style.fontFamily == 'sans'
          ? 'MakerSans'
          : c.style.fontFamily,
      fontSize: c.style.fontSize,
      letterSpacing: c.type == MakerComponentType.text
          ? c.style.letterSpacing
          : 0,
      fontWeight: c.style.bold ? FontWeight.w700 : FontWeight.w400,
      color: _color(c.style.color, c.style.opacity),
      height: 1,
    ),
  ),
  textDirection: TextDirection.ltr,
  maxLines: 1,
)..layout();

void _paintOracleText(
  Canvas canvas,
  MakerComponent c,
  TextPainter painter, {
  Offset origin = Offset.zero,
}) {
  final frameWidth = c.rect.width, frameHeight = c.rect.height;
  final turns = c.style.textRotation ~/ 90;
  final localWidth = turns.isOdd ? frameHeight : frameWidth;
  final localHeight = turns.isOdd ? frameWidth : frameHeight;
  final fraction = c.style.alignment == 'left'
      ? 0.0
      : c.style.alignment == 'right'
      ? 1.0
      : .5;
  final x = (localWidth - painter.width) * fraction;
  final y = (localHeight - painter.height) / 2;
  // Exact maps from local coordinates into the fixed frame, derived from
  // rotating the local center onto the frame center in screen coordinates:
  // 90: (u,v)->(frameWidth-v,u); 270: (u,v)->(v,frameHeight-u).
  final (a, b, d, e, tx, ty) = switch (turns) {
    0 => (1.0, 0.0, 0.0, 1.0, 0.0, 0.0),
    1 => (0.0, 1.0, -1.0, 0.0, frameWidth, 0.0),
    2 => (-1.0, 0.0, 0.0, -1.0, frameWidth, frameHeight),
    3 => (0.0, -1.0, 1.0, 0.0, 0.0, frameHeight),
    _ => throw StateError('Oracle only accepts quarter turns'),
  };
  canvas.save();
  try {
    canvas.clipRect(
      Rect.fromLTWH(origin.dx, origin.dy, frameWidth, frameHeight),
    );
    canvas.translate(origin.dx, origin.dy);
    canvas.transform(
      Float64List.fromList([a, b, 0, 0, d, e, 0, 0, 0, 0, 1, 0, tx, ty, 0, 1]),
    );
    painter.paint(canvas, Offset(x, y));
  } finally {
    canvas.restore();
  }
}

Future<NativeRgbaImage> _oracleTextLayer(MakerComponent c) async {
  final width = c.rect.right.round() - c.rect.x.round();
  final height = c.rect.bottom.round() - c.rect.y.round();
  final painter = _painter(c);
  try {
    return await _raster(width, height, (canvas) {
      canvas.scale(width / c.rect.width, height / c.rect.height);
      _paintOracleText(canvas, c, painter);
    });
  } finally {
    painter.dispose();
  }
}

typedef _Sprite = ({int x, int y, NativeRgbaImage image});
typedef _Oracle = ({
  Map<String, NativeRgbaImage> layers,
  NativeRgbaImage full,
  NativeRgbaImage embedded,
});

Future<_Oracle> _oracle(
  WatchfaceProject project, {
  Map<String, ui.Image> images = const {},
  required int previewWidth,
  required int previewHeight,
  MakerPreviewData data = _sample,
}) async {
  final layers = <String, NativeRgbaImage>{};
  final sprites = <_Sprite>[];
  for (final c in project.sortedComponents.skip(1)) {
    if (c.type == MakerComponentType.seconds) {
      sprites.addAll(await _secondsSprites(c, data));
      continue;
    }
    final NativeRgbaImage layer;
    if (c.type == MakerComponentType.text) {
      layer = await _oracleTextLayer(c);
    } else if (c.type == MakerComponentType.image) {
      final image = images[c.assetId]!;
      final width = c.rect.right.round() - c.rect.x.round();
      final height = c.rect.bottom.round() - c.rect.y.round();
      final scale =
          math.max(c.rect.width / image.width, c.rect.height / image.height) *
          c.crop.zoom;
      final sourceWidth = math.min(
        image.width.toDouble(),
        c.rect.width / scale,
      );
      final sourceHeight = math.min(
        image.height.toDouble(),
        c.rect.height / scale,
      );
      final source = Rect.fromLTWH(
        (image.width - sourceWidth) * c.crop.x,
        (image.height - sourceHeight) * c.crop.y,
        sourceWidth,
        sourceHeight,
      );
      layer = await _raster(width, height, (canvas) {
        canvas.scale(width / c.rect.width, height / c.rect.height);
        final bounds = Rect.fromLTWH(0, 0, c.rect.width, c.rect.height);
        canvas.clipRect(bounds);
        canvas.drawRect(
          bounds,
          Paint()..color = _color(c.style.backgroundColor, c.style.opacity),
        );
        canvas.drawImageRect(
          image,
          source,
          bounds,
          Paint()
            ..filterQuality = FilterQuality.high
            ..color = Color.fromRGBO(255, 255, 255, c.style.opacity),
        );
      });
    } else {
      throw StateError('Unexpected oracle component');
    }
    layers[c.id] = layer;
    sprites.add((x: c.rect.x.round(), y: c.rect.y.round(), image: layer));
  }
  final owned = <ui.Image>[];
  try {
    for (final sprite in sprites) {
      owned.add(await _image(sprite.image));
    }
    final full = await _raster(project.profile.width, project.profile.height, (
      canvas,
    ) {
      canvas.drawRect(
        Rect.fromLTWH(
          0,
          0,
          project.profile.width.toDouble(),
          project.profile.height.toDouble(),
        ),
        Paint()..color = const Color(_background),
      );
      for (var i = 0; i < sprites.length; i++) {
        canvas.drawImage(
          owned[i],
          Offset(sprites[i].x.toDouble(), sprites[i].y.toDouble()),
          Paint(),
        );
      }
    });
    return (
      layers: layers,
      full: full,
      embedded: await _resize(full, previewWidth, previewHeight),
    );
  } finally {
    for (final image in owned) {
      image.dispose();
    }
  }
}

Future<List<_Sprite>> _secondsSprites(
  MakerComponent c,
  MakerPreviewData data,
) async {
  final painters = [for (var i = 0; i < 10; i++) _painter(c, text: '$i')];
  try {
    final width = painters.map((p) => p.width.ceil()).reduce(math.max);
    final height = painters.map((p) => p.height.ceil()).reduce(math.max);
    final y =
        c.rect.y.round() +
        (((c.rect.bottom.round() - c.rect.y.round()) - height) / 2).round();
    var x = c.rect.x.round();
    final result = <_Sprite>[];
    // A two-digit seconds source keeps its leading zero and its internal gap.
    final value = data.second.toString().padLeft(2, '0');
    for (final code in value.codeUnits) {
      final painter = painters[code - 48];
      final image = await _raster(
        width,
        height,
        (canvas) =>
            painter.paint(canvas, Offset((width - painter.width) / 2, 0)),
      );
      result.add((x: x, y: y, image: image));
      x += width + c.style.digitSpacing;
    }
    return result;
  } finally {
    for (final painter in painters) {
      painter.dispose();
    }
  }
}

Future<NativeRgbaImage> _directOracle(
  WatchfaceProject project, {
  Map<String, ui.Image> images = const {},
  MakerPreviewData data = _sample,
}) async {
  final text = <String, TextPainter>{};
  final digits = <String, List<TextPainter>>{};
  try {
    for (final c in project.sortedComponents.where((c) => c.visible)) {
      if (c.type == MakerComponentType.text) text[c.id] = _painter(c);
      if (c.type == MakerComponentType.seconds) {
        digits[c.id] = [for (var i = 0; i < 10; i++) _painter(c, text: '$i')];
      }
    }
    // The editor fallback paints directly at logical coordinates. Unlike the
    // BIN path, a fractional image frame is not rounded and re-scaled first.
    return await _raster(project.profile.width, project.profile.height, (
      canvas,
    ) {
      for (final c in project.sortedComponents.where((c) => c.visible)) {
        final bounds = Rect.fromLTWH(
          c.rect.x,
          c.rect.y,
          c.rect.width,
          c.rect.height,
        );
        canvas.save();
        try {
          canvas.clipRect(bounds);
          switch (c.type) {
            case MakerComponentType.background:
              canvas.drawRect(
                bounds,
                Paint()..color = _color(c.style.color, c.style.opacity),
              );
              break;
            case MakerComponentType.text:
              _paintOracleText(canvas, c, text[c.id]!, origin: bounds.topLeft);
              break;
            case MakerComponentType.image:
              canvas.drawRect(
                bounds,
                Paint()
                  ..color = _color(c.style.backgroundColor, c.style.opacity),
              );
              final image = images[c.assetId]!;
              final scale =
                  math.max(
                    bounds.width / image.width,
                    bounds.height / image.height,
                  ) *
                  c.crop.zoom;
              final sourceWidth = math.min(
                image.width.toDouble(),
                bounds.width / scale,
              );
              final sourceHeight = math.min(
                image.height.toDouble(),
                bounds.height / scale,
              );
              canvas.drawImageRect(
                image,
                Rect.fromLTWH(
                  (image.width - sourceWidth) * c.crop.x,
                  (image.height - sourceHeight) * c.crop.y,
                  sourceWidth,
                  sourceHeight,
                ),
                bounds,
                Paint()
                  ..filterQuality = FilterQuality.high
                  ..color = Color.fromRGBO(255, 255, 255, c.style.opacity),
              );
              break;
            case MakerComponentType.seconds:
              if (c.style.alignment != 'left') {
                throw StateError('Seconds oracle fixture must be left aligned');
              }
              final painters = digits[c.id]!;
              final width = painters
                  .map((p) => p.width.ceil())
                  .reduce(math.max);
              final height = painters
                  .map((p) => p.height.ceil())
                  .reduce(math.max);
              var x = c.rect.x.round().toDouble();
              final y =
                  c.rect.y.round() +
                  ((c.rect.bottom.round() - c.rect.y.round() - height) / 2)
                      .round();
              for (final code
                  in data.second.toString().padLeft(2, '0').codeUnits) {
                final painter = painters[code - 48];
                painter.paint(
                  canvas,
                  Offset(x + (width - painter.width) / 2, y.toDouble()),
                );
                x += width + c.style.digitSpacing;
              }
              break;
            default:
              throw StateError('Unexpected direct oracle component');
          }
        } finally {
          canvas.restore();
        }
      }
    });
  } finally {
    for (final painter in text.values) {
      painter.dispose();
    }
    for (final painters in digits.values) {
      for (final painter in painters) {
        painter.dispose();
      }
    }
  }
}

Future<NativeRgbaImage> _photo() => _raster(96, 72, (canvas) {
  const colors = [0xffe04020, 0xff20a050, 0xff2050d0, 0xffe0c030];
  for (var i = 0; i < colors.length; i++) {
    canvas.drawRect(
      Rect.fromLTWH((i % 2) * 48.0, (i ~/ 2) * 36.0, 48, 36),
      Paint()..color = Color(colors[i]),
    );
  }
  canvas.drawRect(
    const Rect.fromLTWH(17, 11, 19, 43),
    Paint()..color = const Color(0xfff0f0f0),
  );
  canvas.drawCircle(
    const Offset(74, 51),
    11,
    Paint()..color = const Color(0xff101020),
  );
});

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

Future<NativeRgbaImage> _decodePng(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  ui.Image? image;
  try {
    image = (await codec.getNextFrame()).image;
    return await _pixels(image);
  } finally {
    image?.dispose();
    codec.dispose();
  }
}

// Raw Flutter image descriptors consume premultiplied pixels. Keep the oracle
// resources straight RGBA and premultiply an owned copy for composition only.
Future<ui.Image> _image(NativeRgbaImage source) async {
  final bytes = Uint8List.fromList(source.rgba);
  for (var at = 0; at < bytes.length; at += 4) {
    final alpha = bytes[at + 3];
    for (var channel = 0; channel < 3; channel++) {
      bytes[at + channel] = (bytes[at + channel] * alpha + 127) ~/ 255;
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

Future<Uint8List> _png(NativeRgbaImage source) async {
  final image = await _image(source);
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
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

int _nontransparent(NativeRgbaImage image) {
  var result = 0;
  for (var at = 3; at < image.rgba.length; at += 4) {
    if (image.rgba[at] != 0) result++;
  }
  return result;
}

void _expectOutsideTransparent(NativeRgbaImage image, Rect bounds) {
  var escaped = 0;
  // Leave one antialias pixel at fractional clip edges; anything farther out
  // must remain transparent even when an oversized painter is rotated.
  final allowed = bounds.inflate(1);
  for (var y = 0; y < image.height; y++) {
    for (var x = 0; x < image.width; x++) {
      if (!allowed.contains(Offset(x + .5, y + .5)) &&
          image.rgba[(y * image.width + x) * 4 + 3] != 0) {
        escaped++;
      }
    }
  }
  expect(escaped, 0, reason: 'rotated text must remain inside the fixed frame');
}

void _expectPixels(
  NativeRgbaImage actual,
  NativeRgbaImage expected,
  String label, {
  int tolerance = 0,
}) {
  expect(
    (actual.width, actual.height),
    (expected.width, expected.height),
    reason: label,
  );
  expect(actual.rgba.length, expected.rgba.length, reason: label);
  var mismatches = 0, maximum = 0;
  int? first;
  for (var at = 0; at < actual.rgba.length; at++) {
    final difference = (actual.rgba[at] - expected.rgba[at]).abs();
    if (difference > tolerance) {
      mismatches++;
      first ??= at;
      maximum = math.max(maximum, difference);
    }
  }
  expect(
    mismatches,
    0,
    reason:
        '$label: max channel error $maximum; first byte $first; tolerance $tolerance',
  );
}

void _expectStaticLayers(
  WatchfaceProject project,
  NativeSceneInput scene,
  _Oracle oracle,
  String label,
) {
  final components = project.sortedComponents
      .where(
        (c) =>
            c.type == MakerComponentType.text ||
            c.type == MakerComponentType.image,
      )
      .toList();
  final resources = scene.elements.whereType<NativeSceneImage>().toList();
  expect(resources, hasLength(components.length), reason: label);
  for (var i = 0; i < components.length; i++) {
    final c = components[i], actual = resources[i];
    expect(
      (actual.x, actual.y, actual.image.width, actual.image.height),
      (
        c.rect.x.round(),
        c.rect.y.round(),
        c.rect.right.round() - c.rect.x.round(),
        c.rect.bottom.round() - c.rect.y.round(),
      ),
      reason: '$label ${c.id}',
    );
    _expectPixels(
      actual.image,
      oracle.layers[c.id]!,
      '$label ${c.id}',
      tolerance: 2,
    );
  }
}

void _expectNumbersUnchanged(NativeSceneInput before, NativeSceneInput after) {
  final a = before.numbers.single, b = after.numbers.single;
  expect(
    (
      b.source,
      b.x,
      b.y,
      b.align,
      b.spacing,
      b.leadingZero,
      b.count,
      b.digitWidth,
      b.height,
    ),
    (
      a.source,
      a.x,
      a.y,
      a.align,
      a.spacing,
      a.leadingZero,
      a.count,
      a.digitWidth,
      a.height,
    ),
  );
  expect(b.source, 'second');
  expect(b.spacing, 3);
  expect(b.leadingZero, isTrue);
  expect(b.count, 2);
  for (var i = 0; i < 10; i++) {
    _expectPixels(b.digits[i], a.digits[i], 'unrotated numeric glyph $i');
  }
}

final class _Evidence {
  const _Evidence({
    required this.project,
    required this.result,
    required this.oracle,
    required this.editorPng,
    required this.directPng,
    required this.directOraclePng,
    required this.portable,
    required this.packed,
    required this.assets,
  });
  final WatchfaceProject project;
  final MakerBinExportResult result;
  final _Oracle oracle;
  final Uint8List editorPng, directPng, directOraclePng, portable, packed;
  final Map<String, Uint8List> assets;
}

Future<NativeRgbaImage> _comparison(
  NativeRgbaImage actual,
  NativeRgbaImage expected,
) async {
  final left = await _image(expected);
  final right = await _image(actual);
  try {
    return await _raster(actual.width * 2, actual.height, (canvas) {
      canvas.drawImage(left, Offset.zero, Paint());
      canvas.drawImage(right, Offset(actual.width.toDouble(), 0), Paint());
    });
  } finally {
    left.dispose();
    right.dispose();
  }
}

Future<void> _writeEvidence(
  String output,
  List<_Evidence> entries,
  int passed,
  int scheduled,
) async {
  expect(passed, scheduled);
  expect(entries.map((e) => e.project.profile.id).toSet(), {
    'band8pro',
    'band9pro',
    'band10',
  });
  final version = RegExp(
    r'^version:\s*([^\s#]+)',
    multiLine: true,
  ).firstMatch(await File('pubspec.yaml').readAsString())?.group(1);
  expect(
    version,
    '0.9.14+29',
    reason: 'Evidence must identify the current application build',
  );
  final timestamp = DateTime.now().toUtc();
  final stamp = timestamp.toIso8601String().replaceAll(':', '-');
  final name = 'text-rotation-$stamp-${newMakerId()}';
  final directory = Directory('$output/$name');
  final staging = Directory('$output/.$name.part');
  if (await directory.exists() || await staging.exists()) {
    throw StateError('Evidence destination already exists');
  }
  await staging.create(recursive: true);
  final hashes = <String, String>{};
  final lengths = <String, int>{};
  Future<void> put(String path, List<int> bytes) async {
    final file = File('${staging.path}/$path');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    hashes[path] = crypto.sha256.convert(bytes).toString();
    lengths[path] = bytes.length;
  }

  final profiles = <Map<String, Object?>>[];
  for (final entry in entries) {
    final id = entry.project.profile.id;
    final prefix = '$id/';
    await put('${prefix}candidate.bin', entry.result.binary.bytes);
    await put(
      '${prefix}candidate.sha256',
      utf8.encode('${entry.result.binary.sha256Hex}  candidate.bin\n'),
    );
    await put('${prefix}candidate.preview.png', entry.result.previewPng);
    await put(
      '${prefix}candidate.embedded.png',
      entry.result.embeddedPreviewPng,
    );
    await put('${prefix}candidate.report.json', entry.result.reportJson);
    await put('${prefix}editor.preview.png', entry.editorPng);
    await put('${prefix}direct-canvas.preview.png', entry.directPng);
    await put('${prefix}direct-canvas.oracle.png', entry.directOraclePng);
    await put('${prefix}oracle.preview.png', await _png(entry.oracle.full));
    await put(
      '${prefix}oracle.embedded.png',
      await _png(entry.oracle.embedded),
    );
    await put(
      '${prefix}comparison.oracle-left.actual-right.png',
      await _png(
        await _comparison(
          await _decodePng(entry.result.previewPng),
          entry.oracle.full,
        ),
      ),
    );
    await put('${prefix}sample.portable.json', entry.portable);
    await put('${prefix}sample.wfproject', entry.packed);
    await put(
      '${prefix}raw/project.json',
      utf8.encode(
        const JsonEncoder.withIndent('  ').convert(entry.project.toJson()),
      ),
    );
    for (final asset in entry.assets.entries) {
      await put('${prefix}raw/${asset.key}', asset.value);
    }
    final components = entry.project.sortedComponents
        .where(
          (c) =>
              c.type == MakerComponentType.text ||
              c.type == MakerComponentType.image,
        )
        .toList();
    final actual = entry.result.decodedScene.elements
        .whereType<NativeSceneImage>()
        .toList();
    for (var i = 0; i < components.length; i++) {
      final component = components[i];
      await put(
        '${prefix}resources/${component.id}.actual.png',
        await _png(actual[i].image),
      );
      await put(
        '${prefix}resources/${component.id}.oracle.png',
        await _png(entry.oracle.layers[component.id]!),
      );
    }
    profiles.add({
      'id': id,
      'width': entry.project.profile.width,
      'height': entry.project.profile.height,
      'candidateOnly': true,
      'deviceValidated': false,
      'candidateSha256': entry.result.binary.sha256Hex,
      'corners': [
        for (final c in components.where(
          (c) => c.type == MakerComponentType.text,
        ))
          {
            'componentId': c.id,
            'rotation': c.style.textRotation,
            'text': c.text,
            'alignment': c.style.alignment,
            'letterSpacing': c.style.letterSpacing,
            'opacity': c.style.opacity,
            'rect': c.rect.toJson(),
          },
      ],
    });
  }
  final manifest = <String, Object?>{
    'schema': 'watchfacemaker.text-rotation-evidence.v1',
    'version': version,
    'generatedAtUtc': timestamp.toIso8601String(),
    'testSuite': 'test/features/maker/maker_text_rotation_test.dart',
    'testsPassed': passed,
    'testsScheduled': scheduled,
    'completeSuite': true,
    'candidateOnly': true,
    'deviceValidated': false,
    'oracle': 'Independent TextPainter, exact local-to-frame quarter-turn matrices, crop geometry and Canvas composition',
    'profiles': profiles,
    'artifactsSha256': hashes,
    'artifactBytes': lengths,
  };
  final manifestBytes = utf8.encode(
    const JsonEncoder.withIndent('  ').convert(manifest),
  );
  await File('${staging.path}/manifest.sha256').writeAsString(
    '${crypto.sha256.convert(manifestBytes)}  manifest.json\n',
    flush: true,
  );
  await File('${staging.path}/manifest.json')
      .writeAsBytes(manifestBytes, flush: true);
  // A failed write leaves only an unpublished .part directory. The final,
  // unique UTC directory becomes visible after every artifact and hash exists.
  await staging.rename(directory.path);
}
