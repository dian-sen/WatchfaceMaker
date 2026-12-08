import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_export_service.dart';
import 'package:oronbox/src/features/maker/compiler/maker_project_scene_adapter.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_renderer.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_canvas.dart';
import 'package:oronbox/src/features/maker/presentation/maker_editor_diagnostics.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';
import 'package:oronbox/src/features/maker/presentation/maker_text_metrics.dart';

const _profiles = [
  MakerDeviceProfiles.band8Pro,
  MakerDeviceProfiles.band9Pro,
  MakerDeviceProfiles.band10,
];
const _background = 0xff203040;
const _sample = MakerPreviewData(
  hour: 9,
  minute: 8,
  second: 7,
  year: 2026,
  month: 12,
  day: 31,
  battery: 86,
  steps: 6280,
);
const _samples = [
  _sample,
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
const _cases = <(MakerComponentType, String)>[
  (MakerComponentType.time, ''),
  (MakerComponentType.time, 'HH:mm'),
  (MakerComponentType.time, 'HH:mm:ss'),
  (MakerComponentType.seconds, ''),
  (MakerComponentType.date, ''),
  (MakerComponentType.date, 'MM/dd'),
  (MakerComponentType.date, 'dd/MM'),
  (MakerComponentType.date, 'yyyy-MM-dd'),
  (MakerComponentType.battery, ''),
  (MakerComponentType.steps, ''),
];
// Independent display budgets: do not obtain expectations from NativeSources.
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);
  final evidence = <_Evidence>[];
  var scheduled = 0, passed = 0;
  void regression(String description, FutureOr<void> Function() body) {
    scheduled++;
    test(description, () async {
      await body();
      passed++;
    }, timeout: const Timeout(Duration(minutes: 3)));
  }

  tearDownAll(() async {
    final output = Platform.environment['MAKER_DIGIT_SPACING_EVIDENCE_DIR'];
    // A filtered, skipped, or failing run must not publish a complete bundle.
    if (output != null &&
        output.isNotEmpty &&
        passed == scheduled &&
        evidence.length == _profiles.length) {
      await _writeEvidence(output, evidence, passed);
    }
  });

  regression(
    'legacy JSON defaults digitSpacing to zero without schema migration',
    () {
      final original = _fixture(MakerDeviceProfiles.band10, spaced: false);
      final legacy = _json(original.toJson());
      for (final c in legacy['components'] as List) {
        (c['style'] as Map).remove('digitSpacing');
      }
      final reopened = WatchfaceProject.fromJson(legacy);
      expect(reopened.schemaVersion, original.schemaVersion);
      expect(reopened.toJson(), original.toJson());
      expect(const MakerStyle().digitSpacing, 0);
      expect(MakerStyle.fromJson(<String, dynamic>{}).digitSpacing, 0);
    },
  );

  regression(
    'whole-pixel endpoints survive style, component and project JSON',
    () {
      for (final spacing in [0, 1, 17, 64]) {
        final style = const MakerStyle(
          fontSize: 24,
          alignment: 'right',
        ).copyWith(digitSpacing: spacing);
        expect(style.toJson()['digitSpacing'], spacing);
        expect(style.copyWith(fontSize: 25).digitSpacing, spacing);
        expect(
          MakerStyle.fromJson(_json(style.toJson())).toJson(),
          style.toJson(),
        );
        for (final type in MakerComponentType.values.where(
          (t) => t.isNumeric,
        )) {
          final c = _number(type).copyWith(style: style);
          expect(
            MakerComponent.fromJson(_json(c.toJson())).toJson(),
            c.toJson(),
          );
          final p = _project(c);
          expect(
            WatchfaceProject.fromJson(_json(p.toJson())).toJson(),
            p.toJson(),
          );
        }
      }
      expect(
        const MakerStyle(digitSpacing: 64)
            .copyWith(digitSpacing: 0)
            .digitSpacing,
        0,
      );
    },
  );

  regression(
    'fractional, nonfinite, malformed and out-of-range digit spacing fails',
    () async {
      for (final invalid in <Object>[
        -1,
        65,
        0.0,
        1.5,
        64.0,
        double.nan,
        double.infinity,
        double.negativeInfinity,
        '2',
        true,
        <Object>[],
        <String, Object>{},
      ]) {
        expect(
          () => MakerStyle.fromJson({'digitSpacing': invalid}),
          throwsFormatException,
          reason: 'style spacing=$invalid',
        );
        final json = _json(
          _project(_number(MakerComponentType.seconds)).toJson(),
        );
        (json['components'] as List).last['style']['digitSpacing'] = invalid;
        expect(
          () => WatchfaceProject.fromJson(json),
          throwsFormatException,
          reason: 'project spacing=$invalid',
        );
      }
      for (final invalid in [-1, 65, 255]) {
        final p = _project(
          _number(MakerComponentType.seconds)
              .copyWith(style: MakerStyle(digitSpacing: invalid)),
        );
        expect(
          () => MakerProjectSceneAdapter.validate(p),
          throwsFormatException,
        );
        await expectLater(_build(p), throwsFormatException);
      }
    },
  );

  regression('only five numeric types allow digit spacing; static letter spacing stays separate', () async {
    expect(MakerComponentType.values.where((t) => t.isNumeric).toSet(), {
      MakerComponentType.time,
      MakerComponentType.seconds,
      MakerComponentType.date,
      MakerComponentType.battery,
      MakerComponentType.steps,
    });
    for (final type in [
      MakerComponentType.text,
      MakerComponentType.image,
      MakerComponentType.background,
    ]) {
      final c = MakerComponent.create(
        type: type,
        profile: MakerDeviceProfiles.band10,
      );
      expect(MakerComponent.fromJson(_json(c.toJson())).style.digitSpacing, 0);
      final invalid = c.copyWith(style: c.style.copyWith(digitSpacing: 1));
      expect(
        () => MakerComponent.fromJson(_json(invalid.toJson())),
        throwsFormatException,
      );
      final base = _project(null);
      final p = type == MakerComponentType.background
          ? base.copyWith(components: [invalid])
          : base.addComponent(invalid);
      expect(() => MakerProjectSceneAdapter.validate(p), throwsFormatException);
      await expectLater(_build(p), throwsFormatException);
    }
    final label =
        MakerComponent.create(
          type: MakerComponentType.text,
          profile: MakerDeviceProfiles.band10,
        ).copyWith(
          text: 'AB',
          style: const MakerStyle(fontSize: 16, letterSpacing: 3.5),
        );
    expect(
      MakerComponent.fromJson(_json(label.toJson())).style.letterSpacing,
      3.5,
    );
    expect(label.style.digitSpacing, 0);
    for (final type in MakerComponentType.values.where((t) => t.isNumeric)) {
      final invalid = _number(type)
          .copyWith(style: const MakerStyle(letterSpacing: 1, digitSpacing: 3));
      expect(
        () => MakerComponent.fromJson(_json(invalid.toJson())),
        throwsFormatException,
      );
      expect(
        () => MakerProjectSceneAdapter.validate(_project(invalid)),
        throwsFormatException,
      );
    }
  });

  regression(
    'digit spacing participates in duplicate, dirty state, undo and redo',
    () {
      final original = _project(_number(MakerComponentType.seconds));
      final history = ProjectHistory(original);
      final changed = original.updateComponent(
        _component(
          original,
          'number',
        ).copyWith(style: const MakerStyle(fontSize: 16, digitSpacing: 11)),
      );
      history.apply(changed);
      expect(history.isDirty, isTrue);
      history.undo();
      expect(history.current.toJson(), original.toJson());
      expect(history.isDirty, isFalse);
      history.redo();
      expect(history.current.toJson(), changed.toJson());
      history.markSaved();
      expect(history.isDirty, isFalse);
      final copied = changed.duplicateComponent('number', newId: 'number-copy');
      expect(_component(copied, 'number-copy').style.digitSpacing, 11);
      final reset = copied.updateComponent(
        _component(copied, 'number-copy').copyWith(
          style: _component(
            copied,
            'number-copy',
          ).style.copyWith(digitSpacing: 0),
        ),
      );
      expect(_component(reset, 'number').style.digitSpacing, 11);
      expect(_component(reset, 'number-copy').style.digitSpacing, 0);
    },
  );

  regression('adaptation rounds scaled digit spacing and rejects rather than clamps over 64', () {
    for (final source in MakerDeviceProfiles.all) {
      final p = _project(
        _number(MakerComponentType.seconds).copyWith(
          visible: false,
          locked: true,
          style: const MakerStyle(fontSize: 20, digitSpacing: 7),
        ),
        profile: source,
      );
      final before = _json(p.toJson());
      for (final target in MakerDeviceProfiles.all) {
        final scale = math.min(
          target.width / source.width,
          target.height / source.height,
        );
        final adapted = p.adaptToProfile(target);
        final c = _component(adapted, 'number');
        expect(c.style.digitSpacing, (7 * scale).round());
        expect(c.style.fontSize, closeTo(20 * scale, 1e-10));
        expect((c.visible, c.locked), (false, true));
        expect(adapted.components.first.style.digitSpacing, 0);
        expect(
          WatchfaceProject.fromJson(_json(adapted.toJson())).toJson(),
          adapted.toJson(),
        );
      }
      expect(p.toJson(), before);
    }
    final p = _project(
      _number(MakerComponentType.seconds)
          .copyWith(style: const MakerStyle(fontSize: 16, digitSpacing: 64)),
      profile: MakerDeviceProfiles.band8,
    );
    final before = _json(p.toJson());
    expect(
      () => p.adaptToProfile(MakerDeviceProfiles.band10),
      throwsFormatException,
    );
    expect(p.toJson(), before);
  });

  regression('real repository reopens photos, JSON/ZIP, copies, adaptation and restore points', () async {
    final directory = await Directory.systemTemp.createTemp(
      'maker-digit-spacing-',
    );
    addTearDown(() => directory.delete(recursive: true));
    var repository = MakerProjectRepository(rootDirectory: directory);
    var original = _fixture(MakerDeviceProfiles.band8Pro, spaced: true);
    // The maximum-spacing row cannot be upscaled; this fixture is downscaled.
    final photo = await _png(_solid(3, 4, [24, 168, 78, 255]));
    original = await repository.addImage(
      original,
      photo,
      fileName: 'spacing.png',
    );
    final asset = original.assets.single;
    original = original.addComponent(
      MakerComponent(
        id: 'photo',
        type: MakerComponentType.image,
        layer: 20,
        assetId: asset.id,
        rect: const MakerRect(x: 2, y: 460, width: 12, height: 12),
      ),
    );
    await repository.save(original);
    repository = MakerProjectRepository(rootDirectory: directory);
    expect((await repository.load(original.id))!.toJson(), original.toJson());
    for (final bytes in [
      await repository.exportProjectJson(original),
      await repository.exportProject(original),
    ]) {
      final imported = await repository.importProject(bytes);
      expect(imported.id, isNot(original.id));
      expect(_content(imported), _content(original));
      final reopened = (await MakerProjectRepository(rootDirectory: directory)
          .load(imported.id))!;
      expect(reopened.toJson(), imported.toJson());
      expect(
        await repository.readAsset(reopened, asset.id),
        orderedEquals(photo),
      );
    }
    final copy = await repository.duplicate(original.id);
    expect(copy.id, isNot(original.id));
    expect(
      copy.components.map((c) => c.toJson()),
      original.components.map((c) => c.toJson()),
    );
    expect(await repository.readAsset(copy, asset.id), orderedEquals(photo));
    final adapted = await repository.duplicateForProfile(
      original.id,
      profile: MakerDeviceProfiles.band10,
      expectedSource: original,
    );
    final scale = math.min(212 / 336, 520 / 480);
    for (final c in original.components.where((c) => c.type.isNumeric)) {
      expect(
        _component(adapted, c.id).style.digitSpacing,
        (c.style.digitSpacing * scale).round(),
      );
    }
    expect(await repository.readAsset(adapted, asset.id), orderedEquals(photo));
    expect(
      (await MakerProjectRepository(rootDirectory: directory).load(adapted.id))!
          .toJson(),
      adapted.toJson(),
    );
    final changed = original.updateComponent(
      _component(original, 'n0').copyWith(
        style: _component(original, 'n0').style.copyWith(digitSpacing: 12),
      ),
    );
    await repository.save(changed);
    final points = await repository.listRestorePoints(original.id);
    expect(points, hasLength(1));
    final restored = await repository.restorePoint(
      original.id,
      points.single.id,
    );
    expect(_component(restored, 'n0').style.digitSpacing, 3);
    expect(
      _component((await repository.load(copy.id))!, 'n0').style.digitSpacing,
      3,
    );
    expect(
      await repository.readAsset(restored, asset.id),
      orderedEquals(photo),
    );
  });

  for (final (type, format) in _cases) {
    regression(
      'maximum source budgets, spacing-only overflow and repair: TYPE FORMAT'
          .replaceAll('TYPE', type.name)
          .replaceAll('FORMAT', format),
      () async {
        final c = _number(
          type,
          format: format,
        ).copyWith(style: const MakerStyle(fontSize: 24, digitSpacing: 5));
        for (final spacing in [0, 5, 64]) {
          final candidate = c.copyWith(
            style: c.style.copyWith(digitSpacing: spacing),
          );
          final independent = _Glyphs(candidate);
          final actual = MakerTextMetrics.numberLayout(candidate)!;
          try {
            expect(actual.digitWidth, independent.digitWidth);
            expect(actual.markerWidth, independent.markerWidth);
            expect(actual.spacing, spacing);
            expect(actual.size, independent.size);
            expect(MakerEditorDiagnostics.measure(candidate), independent.size);
            expect(
              actual.width,
              _sources(candidate).fold<int>(
                    0,
                    (sum, source) =>
                        sum +
                        _counts[source]! * independent.digitWidth +
                        (_counts[source]! - 1) * spacing,
                  ) +
                  (_sources(candidate).length -
                          1 +
                          (type == MakerComponentType.battery ? 1 : 0)) *
                      independent.markerWidth,
            );
          } finally {
            actual.dispose();
            independent.dispose();
          }
        }
        final independent = _Glyphs(c);
        final width = independent.size.width,
            height = independent.height.toDouble();
        independent.dispose();
        final exact = _project(
          c.copyWith(
            rect: c.rect.copyWith(width: width, height: height),
          ),
        );
        expect(
          MakerEditorDiagnostics.inspect(exact)
              .where((d) => d.code == 'text_overflow'),
          isEmpty,
        );
        await _build(exact);
        final short = c.copyWith(
          rect: c.rect.copyWith(width: width - .25, height: height + 2),
        );
        final p = _project(short);
        final zero = p.updateComponent(
          short.copyWith(style: short.style.copyWith(digitSpacing: 0)),
        );
        expect(
          MakerEditorDiagnostics.inspect(zero)
              .where((d) => d.code == 'text_overflow'),
          isEmpty,
        );
        final issue = MakerEditorDiagnostics.inspect(p)
            .singleWhere((d) => d.code == 'text_overflow');
        await expectLater(_build(p), throwsFormatException);
        final fixed = MakerEditorDiagnostics.repair(p, issue)!;
        expect(fixed.style.digitSpacing, 5);
        expect(fixed.style.fontSize, lessThan(24));
        final fixedMetrics = _Glyphs(fixed);
        try {
          expect(fixedMetrics.size.width, lessThanOrEqualTo(fixed.rect.width));
        } finally {
          fixedMetrics.dispose();
        }
        final repaired = p.updateComponent(fixed);
        expect(
          MakerEditorDiagnostics.inspect(repaired)
              .where((d) => d.code == 'text_overflow'),
          isEmpty,
        );
        await _build(repaired);
      },
    );
  }

  regression(
    'overflow repair cannot pretend to fit a gap wider than the frame',
    () async {
      final c = _number(MakerComponentType.steps).copyWith(
        style: const MakerStyle(fontSize: 32, digitSpacing: 64),
        rect: const MakerRect(x: 0, y: 10, width: 212, height: 48),
      );
      final p = _project(c);
      final issue = MakerEditorDiagnostics.inspect(p)
          .singleWhere((d) => d.code == 'text_overflow');
      expect(MakerEditorDiagnostics.repair(p, issue), isNull);
      await expectLater(_build(p), throwsFormatException);
    },
  );

  for (final format in ['hh:mm', 'hh:mm:ss']) {
    regression(
      '12-hour FORMAT keeps editing-only digit spacing and rejects BIN'
          .replaceAll('FORMAT', format),
      () async {
        final c = _number(MakerComponentType.time, format: format).copyWith(
          style: const MakerStyle(
            fontSize: 16,
            digitSpacing: 9,
            alignment: 'left',
          ),
        );
        expect(MakerTextMetrics.numberLayout(c), isNull);
        final independent = _Glyphs(c),
            editing = MakerTextMetrics.numberLayout(c, editingOnly: true)!;
        try {
          expect(editing.size, independent.size);
        } finally {
          independent.dispose();
          editing.dispose();
        }
        final p = _project(c);
        final oracle = await _oracle(p);
        for (final hour in [0, 12, 13, 23]) {
          final data = MakerPreviewData(
            hour: hour,
            minute: 8,
            second: 7,
            year: 2026,
            month: 12,
            day: 31,
            battery: 86,
            steps: 6280,
          );
          _expectPixels(
            await _decodePng(await renderMakerPng(p, data: data)),
            await _renderOracle(oracle, data),
            '12-hour fallback $format hour=$hour',
            tolerance: 2,
          );
        }
        await expectLater(_build(p), throwsFormatException);
      },
    );
  }

  regression('single-source odd widths stay inside component frames at both canvas edges', () {
    final background = _solid(212, 520, [32, 48, 64, 255]);
    for (final type in [
      MakerComponentType.seconds,
      MakerComponentType.battery,
      MakerComponentType.steps,
    ]) {
      final count = type == MakerComponentType.seconds
          ? 2
          : type == MakerComponentType.battery
          ? 3
          : 6;
      final unit = type == MakerComponentType.battery
          ? _solid(2, 5, [255, 0, 0, 255])
          : null;
      final width = count * 3 + (count - 1) * 5 + (unit?.width ?? 0);
      for (final alignment in ['left', 'center', 'right']) {
        for (final rightEdge in [false, true]) {
          final frameWidth = width + (alignment == 'center' ? 1 : 0);
          final origin = rightEdge ? 212 - frameWidth : 0;
          final c = _number(type).copyWith(
            rect: MakerRect(
              x: origin.toDouble(),
              y: 10,
              width: frameWidth.toDouble(),
              height: 5,
            ),
            style: MakerStyle(
              fontSize: 16,
              digitSpacing: 5,
              alignment: alignment,
            ),
          );
          final scene = MakerProjectSceneAdapter.adapt(
            _project(c),
            nativeId: '123456789',
            background: background,
            preview: background,
            numberGlyphs: {
              c.id: List.generate(
                10,
                (i) => _solid(3, 5, [i * 20, 255, 0, 255]),
              ),
            },
            units: unit == null ? {} : {c.id: unit},
          );
          final n = scene.numbers.single;
          final expectedAnchor = alignment == 'left'
              ? origin
              : alignment == 'right'
              ? origin + frameWidth
              : origin + frameWidth ~/ 2;
          expect(
            (n.x, n.y, n.align, n.spacing, n.maxWidth),
            (expectedAnchor, 10, alignment, 5, width),
          );
          expect(n.left, greaterThanOrEqualTo(origin));
          expect(n.left + n.maxWidth, lessThanOrEqualTo(origin + frameWidth));
          expect(n.leadingZero, type == MakerComponentType.seconds);
          expect(n.unit?.width, unit?.width);
        }
      }
    }
  });

  regression('odd single-source centers require an extra frame pixel and BIN anchors stay in their component', () async {
    for (final type in [
      MakerComponentType.seconds,
      MakerComponentType.battery,
      MakerComponentType.steps,
    ]) {
      MakerComponent? odd;
      var width = 0, height = 0;
      // Measure the packaged glyphs independently. Battery includes its unit
      // width, so find an actual font size with an odd complete sprite width.
      for (var fontSize = 16; fontSize <= 32; fontSize++) {
        final candidate = _number(type).copyWith(
          style: MakerStyle(
            fontSize: fontSize.toDouble(),
            digitSpacing: 1,
            alignment: 'center',
          ),
        );
        final glyphs = _Glyphs(candidate);
        try {
          if (glyphs.width.isOdd) {
            odd = candidate;
            width = glyphs.width;
            height = glyphs.height;
            break;
          }
        } finally {
          glyphs.dispose();
        }
      }
      expect(
        odd,
        isNotNull,
        reason: '${type.name} needs a real odd-width fixture',
      );
      expect(width.isOdd, isTrue);
      final tight = odd!.copyWith(
        rect: MakerRect(
          x: 10,
          y: 16,
          width: width.toDouble(),
          height: height.toDouble(),
        ),
      );
      final metrics = MakerTextMetrics.numberLayout(tight)!;
      try {
        expect(metrics.width, width);
        expect(metrics.size, Size(width + 1.0, height.toDouble()));
      } finally {
        metrics.dispose();
      }
      final tightProject = _project(tight);
      expect(
        MakerEditorDiagnostics.inspect(
          tightProject,
        ).where((d) => d.code == 'text_overflow' && d.componentId == tight.id),
        hasLength(1),
      );
      await expectLater(_build(tightProject), throwsFormatException);
      for (final alignment in ['left', 'center', 'right']) {
        final c = tight.copyWith(
          rect: tight.rect.copyWith(width: width + 1.0),
          style: tight.style.copyWith(alignment: alignment),
        );
        final project = _project(c);
        expect(
          MakerEditorDiagnostics.inspect(project)
              .where((d) => d.code == 'text_overflow'),
          isEmpty,
        );
        final result = await _build(project);
        final decoded = const MakerBinCompiler()
            .inspect(result.binary.bytes, targetId: project.profile.id)
            .decodedScene;
        final number = decoded.numbers.single;
        final expectedAnchor = alignment == 'left'
            ? 10
            : alignment == 'right'
            ? 10 + width + 1
            : 10 + (width + 1) ~/ 2;
        expect(
          (number.x, number.align, number.spacing, number.maxWidth),
          (expectedAnchor, alignment, 1, width),
        );
        expect(number.left, greaterThanOrEqualTo(10));
        expect(
          number.left + number.maxWidth,
          lessThanOrEqualTo(10 + width + 1),
        );
        final oracle = await _oracle(project);
        _expectScene(decoded, oracle);
        _expectPixels(
          await _decodePng(await result.renderPreview(_samples.last)),
          await _renderOracle(oracle, _samples.last),
          '${type.name} odd-width $alignment maximum-value BIN preview',
          tolerance: 2,
        );
      }
    }
  });

  regression(
    'same-size preview resizing returns the original straight-alpha pixels',
    () async {
      final source = _solid(2, 3, [240, 70, 10, 123]);
      final resized = await NativeSceneRenderer.resize(
        source,
        width: 2,
        height: 3,
      );
      expect(identical(resized, source), isTrue);
      expect(resized.rgba, orderedEquals(source.rgba));
    },
  );

  for (final profile in _profiles) {
    regression(
      'PROFILE actual BIN spacing, resources and dynamic previews match independent pixels'
          .replaceAll('PROFILE', profile.id),
      () async {
        final project = _fixture(profile, spaced: true),
            baseline = _fixture(profile, spaced: false);
        final before = _json(project.toJson());
        final result = await _build(project), zero = await _build(baseline);
        final inspection = const MakerBinCompiler().inspect(
          result.binary.bytes,
          targetId: profile.id,
        );
        final decoded = inspection.decodedScene;
        expect(result.binary.deviceValidated, isFalse);
        expect(inspection.deviceValidated, isFalse);
        final expectedPreview = profile.id == 'band10'
            ? (212, 520)
            : (230, 328);
        expect((
          decoded.preview.width,
          decoded.preview.height,
        ), expectedPreview);
        final oracle = await _oracle(project),
            zeroOracle = await _oracle(baseline);
        _expectScene(decoded, oracle);
        _expectScene(zero.decodedScene, zeroOracle);
        for (var i = 0; i < decoded.numbers.length; i++) {
          final a = decoded.numbers[i], b = zero.decodedScene.numbers[i];
          expect(b.spacing, 0);
          expect(a.leadingZero, b.leadingZero);
          for (var digit = 0; digit < 10; digit++) {
            _expectPixels(
              a.digits[digit],
              b.digits[digit],
              'gap does not alter source $i digit $digit',
            );
          }
          if (a.unit != null) {
            _expectPixels(a.unit!, b.unit!, 'gap does not alter unit');
          }
        }
        final full = await _renderOracle(oracle, _sample);
        final embedded = await _resize(
          full,
          expectedPreview.$1,
          expectedPreview.$2,
        );
        final zeroFull = await _renderOracle(zeroOracle, _sample);
        final zeroEmbedded = await _resize(
          zeroFull,
          expectedPreview.$1,
          expectedPreview.$2,
        );
        _expectPixels(
          await _decodePng(result.previewPng),
          full,
          'full candidate',
          tolerance: 2,
        );
        _expectPixels(
          decoded.preview,
          embedded,
          'embedded BIN preview',
          tolerance: 2,
        );
        _expectPixels(
          await _decodePng(result.embeddedPreviewPng),
          embedded,
          'embedded PNG',
          tolerance: 2,
        );
        _expectPixels(
          await _decodePng(zero.previewPng),
          zeroFull,
          'zero-gap full',
          tolerance: 2,
        );
        _expectPixels(
          zero.decodedScene.preview,
          zeroEmbedded,
          'zero-gap embedded',
          tolerance: 2,
        );
        expect(full.rgba, isNot(orderedEquals(zeroFull.rgba)));
        _expectPixels(
          await _decodePng(await renderMakerPng(project, data: _sample)),
          full,
          'editor resource preview',
          tolerance: 2,
        );
        final bytesBefore = Uint8List.fromList(result.binary.bytes);
        final shaBefore = crypto.sha256.convert(bytesBefore).toString();
        final previews = <Uint8List>[];
        for (final data in _samples) {
          final png = await result.renderPreview(data);
          previews.add(png);
          _expectPixels(
            await _decodePng(png),
            await _renderOracle(oracle, data),
            'decoded dynamic preview $data',
            tolerance: 2,
          );
        }
        expect(previews[0], isNot(orderedEquals(previews[1])));
        expect(previews[1], isNot(orderedEquals(previews[2])));
        expect(result.binary.bytes, orderedEquals(bytesBefore));
        expect(
          crypto.sha256.convert(result.binary.bytes).toString(),
          shaBefore,
        );
        expect(result.binary.sha256Hex, shaBefore);
        final report = jsonDecode(utf8.decode(result.reportJson)) as Map;
        expect(report['candidateOnly'], isTrue);
        expect(report['deviceValidated'], isFalse);
        expect((report['candidate'] as Map)['sha256'], shaBefore);
        expect(
          (report['numericWidgets'] as List).map((n) => n['spacing']),
          decoded.numbers.map((n) => n.spacing),
        );
        expect(project.toJson(), before);
        evidence.add(
          _Evidence(project, result, baseline, zero, full, embedded, previews),
        );
      },
    );
  }
}

Map<String, dynamic> _json(Map value) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);
Map<String, Object?> _content(WatchfaceProject p) => p.toJson()
  ..remove('id')
  ..remove('updatedAt');
MakerComponent _component(WatchfaceProject p, String id) =>
    p.components.singleWhere((c) => c.id == id);
MakerComponent _number(MakerComponentType type, {String format = ''}) =>
    MakerComponent(
      id: 'number',
      type: type,
      layer: 1,
      format: format,
      rect: const MakerRect(x: 8, y: 16, width: 176, height: 48),
      style: const MakerStyle(fontSize: 16, alignment: 'left'),
    );
WatchfaceProject _project(
  MakerComponent? component, {
  MakerDeviceProfile profile = MakerDeviceProfiles.band10,
}) {
  var p = WatchfaceProject.create(
    profile: profile,
    template: MakerTemplate.blank,
    id: 'digit-spacing',
    name: 'Digit spacing',
    now: DateTime.utc(2026, 12, 3),
  );
  p = p.updateComponent(
    p.components.first.copyWith(style: const MakerStyle(color: _background)),
  );
  return component == null ? p : p.addComponent(component);
}

Future<MakerBinExportResult> _build(WatchfaceProject p) =>
    MakerBinExportService.build(
      p,
      targetId: p.profile.id,
      images: const <String, ui.Image>{},
      previewData: _sample,
    );
WatchfaceProject _fixture(MakerDeviceProfile profile, {required bool spaced}) {
  var p = _project(null, profile: profile);
  const rows = <(MakerComponentType, String, String, int)>[
    (MakerComponentType.time, 'HH:mm:ss', 'left', 3),
    (MakerComponentType.date, 'yyyy-MM-dd', 'center', 4),
    (MakerComponentType.seconds, '', 'right', 64),
    (MakerComponentType.battery, '', 'right', 7),
    (MakerComponentType.steps, '', 'center', 4),
    (MakerComponentType.time, 'HH:mm', 'center', 9),
    (MakerComponentType.date, 'dd/MM', 'right', 5),
    (MakerComponentType.battery, '', 'left', 6),
    (MakerComponentType.battery, '', 'center', 3),
  ];
  for (var i = 0; i < rows.length; i++) {
    final (type, format, alignment, gap) = rows[i];
    p = p.addComponent(
      _number(type, format: format).copyWith(
        id: 'n$i',
        layer: i + 1,
        rect: MakerRect(
          x: 0,
          y: 24.0 + i * 48,
          width: profile.width.toDouble(),
          height: 32,
        ),
        style: MakerStyle(
          fontSize: 16,
          digitSpacing: spaced ? gap : 0,
          alignment: alignment,
          color: i.isEven ? 0xfff1d18a : 0xff7fe0ef,
          bold: i == 1,
          opacity: i == 0 ? .65 : 1,
        ),
      ),
    );
  }
  return p;
}

// None of the following oracle code uses MakerTextMetrics, the scene adapter,
// MakerSceneRasterizer or NativeSceneRenderer for expected pixels or geometry.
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
  _ => throw StateError('Unexpected oracle component'),
};
String? _symbol(MakerComponent c) => switch (c.type) {
  MakerComponentType.time => ':',
  MakerComponentType.date => c.format == 'yyyy-MM-dd' ? '-' : '/',
  MakerComponentType.battery => '%',
  _ => null,
};
TextPainter _painter(MakerComponent c, String text) => TextPainter(
  text: TextSpan(
    text: text,
    style: TextStyle(
      fontFamily: 'MakerSans',
      fontSize: c.style.fontSize,
      letterSpacing: 0,
      fontWeight: c.style.bold ? FontWeight.w700 : FontWeight.w400,
      height: 1,
      color: Color(c.style.color).withValues(
        alpha: ((c.style.color >> 24) & 255) / 255 * c.style.opacity,
      ),
    ),
  ),
  textDirection: TextDirection.ltr,
  maxLines: 1,
)..layout();

final class _Glyphs {
  _Glyphs(this.component) {
    digits = List.generate(10, (i) => _painter(component, '$i'));
    final symbol = _symbol(component);
    marker = symbol == null ? null : _painter(component, symbol);
    digitWidth = digits.map((p) => p.width.ceil()).reduce(math.max);
    height = math.max(
      digits.map((p) => p.height.ceil()).reduce(math.max),
      marker?.height.ceil() ?? 0,
    );
    markerWidth = marker == null ? 0 : math.max(1, marker!.width.ceil());
    final sources = _sources(component);
    width =
        sources.fold<int>(
          0,
          (sum, source) =>
              sum +
              _counts[source]! * digitWidth +
              (_counts[source]! - 1) * component.style.digitSpacing,
        ) +
        (sources.length -
                1 +
                (component.type == MakerComponentType.battery ? 1 : 0)) *
            markerWidth;
  }
  final MakerComponent component;
  late final List<TextPainter> digits;
  late final TextPainter? marker;
  late final int digitWidth, height, markerWidth, width;
  Size get size => Size(
    (width +
            (component.style.alignment == 'center' &&
                    _sources(component).length == 1 &&
                    width.isOdd
                ? 1
                : 0))
        .toDouble(),
    height.toDouble(),
  );
  void dispose() {
    for (final p in digits) {
      p.dispose();
    }
    marker?.dispose();
  }
}

typedef _Sprite = ({double x, double y, NativeRgbaImage image});

final class _ExpectedNumber {
  const _ExpectedNumber(
    this.component,
    this.source,
    this.x,
    this.y,
    this.align,
    this.leadingZero,
    this.digits,
    this.unit,
  );
  final MakerComponent component;
  final String source, align;
  final int x, y;
  final bool leadingZero;
  final List<NativeRgbaImage> digits;
  final NativeRgbaImage? unit;
  int get count => _counts[source]!;
  int get spacing => component.style.digitSpacing;
}

final class _Oracle {
  const _Oracle(this.project, this.numbers, this.markers);
  final WatchfaceProject project;
  final List<_ExpectedNumber> numbers;
  final List<_Sprite> markers;
}

Future<_Oracle> _oracle(WatchfaceProject p) async {
  final numbers = <_ExpectedNumber>[], markers = <_Sprite>[];
  for (final c in p.sortedComponents.where(
    (c) => c.type.isNumeric && c.visible,
  )) {
    final glyphs = _Glyphs(c);
    try {
      final frames = <NativeRgbaImage>[];
      for (final painter in glyphs.digits) {
        frames.add(
          await _raster(
            glyphs.digitWidth,
            glyphs.height,
            (canvas) => painter.paint(
              canvas,
              Offset((glyphs.digitWidth - painter.width) / 2, 0),
            ),
          ),
        );
      }
      final markerPainter = glyphs.marker;
      final marker = markerPainter == null
          ? null
          : await _raster(
              glyphs.markerWidth,
              glyphs.height,
              (canvas) => markerPainter.paint(canvas, Offset.zero),
            );
      final left = c.rect.x.round(), top = c.rect.y.round();
      final frameWidth = c.rect.right.round() - left;
      final frameHeight = c.rect.bottom.round() - top;
      final y = top + ((frameHeight - glyphs.height) / 2).round();
      final sources = _sources(c);
      if (sources.length == 1) {
        int anchor;
        if (c.style.alignment == 'left') {
          anchor = left;
        } else if (c.style.alignment == 'right') {
          anchor = left + frameWidth;
        } else {
          final margin = (glyphs.width + 1) ~/ 2;
          final center = (left + frameWidth / 2).round();
          anchor = math.max(
            left + margin,
            math.min(left + frameWidth - margin, center),
          );
        }
        numbers.add(
          _ExpectedNumber(
            c,
            sources.single,
            anchor,
            y,
            c.style.alignment,
            c.type == MakerComponentType.seconds,
            frames,
            marker,
          ),
        );
      } else {
        var x =
            left +
            (c.style.alignment == 'left'
                ? 0
                : c.style.alignment == 'right'
                ? frameWidth - glyphs.width
                : ((frameWidth - glyphs.width) / 2).round());
        for (var i = 0; i < sources.length; i++) {
          final source = sources[i];
          numbers.add(
            _ExpectedNumber(c, source, x, y, 'left', true, frames, null),
          );
          x +=
              _counts[source]! * glyphs.digitWidth +
              (_counts[source]! - 1) * c.style.digitSpacing;
          if (i + 1 < sources.length) {
            markers.add((x: x.toDouble(), y: y.toDouble(), image: marker!));
            x += marker.width;
          }
        }
      }
    } finally {
      glyphs.dispose();
    }
  }
  return _Oracle(p, numbers, markers);
}

int _value(MakerPreviewData data, String source) => switch (source) {
  'hour' => data.hour,
  'minute' => data.minute,
  'second' => data.second,
  'year' => data.year,
  'month' => data.month,
  'day' => data.day,
  'battery' => data.battery,
  'steps' => data.steps,
  _ => throw StateError(source),
};
Future<NativeRgbaImage> _renderOracle(
  _Oracle oracle,
  MakerPreviewData data,
) async {
  final sprites = <_Sprite>[...oracle.markers];
  for (final n in oracle.numbers) {
    var value = _value(data, n.source);
    if (n.source == 'hour' && n.component.format.startsWith('hh')) {
      value = value % 12 == 0 ? 12 : value % 12;
    }
    var text = '$value';
    if (n.leadingZero) text = text.padLeft(n.count, '0');
    final digitWidth = n.digits.first.width;
    final bodyWidth = text.length * digitWidth + (text.length - 1) * n.spacing;
    final width = bodyWidth + (n.unit?.width ?? 0);
    final left = n.align == 'left'
        ? n.x.toDouble()
        : n.align == 'right'
        ? n.x - width.toDouble()
        : n.x - width / 2;
    for (var i = 0; i < text.length; i++) {
      sprites.add((
        x: left + i * (digitWidth + n.spacing),
        y: n.y.toDouble(),
        image: n.digits[text.codeUnitAt(i) - 48],
      ));
    }
    if (n.unit != null) {
      sprites.add((x: left + bodyWidth, y: n.y.toDouble(), image: n.unit!));
    }
  }
  final images = <ui.Image>[];
  try {
    for (final sprite in sprites) {
      images.add(await _image(sprite.image));
    }
    final profile = oracle.project.profile;
    return await _raster(profile.width, profile.height, (canvas) {
      canvas.drawRect(
        Rect.fromLTWH(
          0,
          0,
          profile.width.toDouble(),
          profile.height.toDouble(),
        ),
        Paint()..color = const Color(_background),
      );
      for (var i = 0; i < sprites.length; i++) {
        canvas.drawImage(
          images[i],
          Offset(sprites[i].x, sprites[i].y),
          Paint(),
        );
      }
    });
  } finally {
    for (final image in images) {
      image.dispose();
    }
  }
}

void _expectScene(NativeSceneInput actual, _Oracle oracle) {
  expect(actual.numbers, hasLength(oracle.numbers.length));
  for (var i = 0; i < oracle.numbers.length; i++) {
    final n = actual.numbers[i], expected = oracle.numbers[i];
    expect(
      (n.source, n.x, n.y, n.align, n.leadingZero, n.spacing, n.count),
      (
        expected.source,
        expected.x,
        expected.y,
        expected.align,
        expected.leadingZero,
        expected.spacing,
        expected.count,
      ),
      reason: 'number $i',
    );
    for (var digit = 0; digit < 10; digit++) {
      _expectPixels(
        n.digits[digit],
        expected.digits[digit],
        'number $i source digit $digit',
      );
    }
    expect(n.unit == null, expected.unit == null);
    if (n.unit != null) {
      _expectPixels(n.unit!, expected.unit!, 'number $i unit');
    }
  }
  final markers = actual.elements.whereType<NativeSceneImage>().toList();
  expect(markers, hasLength(oracle.markers.length));
  for (var i = 0; i < markers.length; i++) {
    final marker = markers[i], expected = oracle.markers[i];
    expect(
      (marker.x, marker.y),
      (expected.x.toInt(), expected.y.toInt()),
      reason: 'separator $i receives no extra gap',
    );
    _expectPixels(marker.image, expected.image, 'separator $i pixels');
  }
}

NativeRgbaImage _solid(int width, int height, List<int> color) =>
    NativeRgbaImage(
      width: width,
      height: height,
      rgba: List.generate(width * height * 4, (i) => color[i % 4]),
    );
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
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return Uint8List.fromList(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    );
  } finally {
    image.dispose();
  }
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
  var mismatches = 0, maximum = 0;
  int? first;
  for (var at = 0; at < actual.rgba.length; at++) {
    final error = (actual.rgba[at] - expected.rgba[at]).abs();
    if (error > tolerance) {
      mismatches++;
      first ??= at;
      maximum = math.max(maximum, error);
    }
  }
  expect(
    mismatches,
    0,
    reason:
        '$label: max channel error $maximum, first byte $first, tolerance $tolerance',
  );
}

final class _Evidence {
  const _Evidence(
    this.project,
    this.result,
    this.baseline,
    this.zero,
    this.full,
    this.embedded,
    this.samples,
  );
  final WatchfaceProject project, baseline;
  final MakerBinExportResult result, zero;
  final NativeRgbaImage full, embedded;
  final List<Uint8List> samples;
}

Future<void> _writeEvidence(
  String output,
  List<_Evidence> entries,
  int testsPassed,
) async {
  final pubspec = await File('pubspec.yaml').readAsString();
  expect(
    RegExp(r'^version:\s+0\.9\.12\+27\s*$', multiLine: true).hasMatch(pubspec),
    isTrue,
    reason: 'Only a complete 0.9.12+27 run may publish digit-spacing evidence',
  );
  final generated = DateTime.now().toUtc();
  final name =
      '0.9.12+27-digit-spacing-${generated.toIso8601String().replaceAll(':', '-')}';
  final directory = Directory('$output/$name');
  if (await directory.exists()) {
    throw StateError('Evidence directory already exists');
  }
  await directory.create(recursive: true);
  final profiles = <Map<String, Object?>>[];
  for (final entry in entries) {
    final profile = entry.project.profile;
    final hashes = <String, String>{};
    Future<void> put(String path, List<int> bytes) async {
      final file = File('${directory.path}/${profile.id}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
      hashes[path] = crypto.sha256.convert(bytes).toString();
    }

    for (final (prefix, project, result) in [
      ('spaced', entry.project, entry.result),
      ('source-zero-gap', entry.baseline, entry.zero),
    ]) {
      await put('$prefix.bin', result.binary.bytes);
      await put(
        '$prefix.sha256',
        utf8.encode('${result.binary.sha256Hex}  $prefix.bin\n'),
      );
      await put(
        '$prefix.project.json',
        utf8.encode(
          const JsonEncoder.withIndent(
            '  ',
          ).convert(project.toJson()..['embeddedAssets'] = <String, String>{}),
        ),
      );
      await put('$prefix.preview.png', result.previewPng);
      await put('$prefix.embedded.png', result.embeddedPreviewPng);
      await put('$prefix.report.json', result.reportJson);
    }
    await put('oracle.preview.png', await _png(entry.full));
    await put('oracle.embedded.png', await _png(entry.embedded));
    for (var i = 0; i < entry.samples.length; i++) {
      await put('simulation-$i.png', entry.samples[i]);
    }
    profiles.add({
      'id': profile.id,
      'width': profile.width,
      'height': profile.height,
      'embeddedPreview': {
        'width': entry.result.decodedScene.preview.width,
        'height': entry.result.decodedScene.preview.height,
      },
      'candidateOnly': true,
      'deviceValidated': false,
      'spacedSha256': entry.result.binary.sha256Hex,
      'sourceSha256': entry.zero.binary.sha256Hex,
      'numericComponents': [
        for (final c in entry.project.sortedComponents.where(
          (c) => c.type.isNumeric,
        ))
          {
            'id': c.id,
            'type': c.type.name,
            'format': c.format,
            'alignment': c.style.alignment,
            'digitSpacing': c.style.digitSpacing,
          },
      ],
      'artifactsSha256': hashes,
    });
  }
  await File('${directory.path}/manifest.json').writeAsString(
    const JsonEncoder.withIndent('  ').convert({
      'schema': 'watchfacemaker.digit-spacing-evidence.v1',
      'version': '0.9.12+27',
      'generatedAtUtc': generated.toIso8601String(),
      'candidateOnly': true,
      'deviceValidated': false,
      'testSuite': 'test/features/maker/maker_digit_spacing_test.dart',
      'testsPassed': testsPassed,
      'oracle': 'Independent TextPainter glyphs, source budgets and Canvas composition',
      'simulationChangesBinBytes': false,
      'profiles': profiles,
    }),
    flush: true,
  );
}
