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
const _optionTypes = [MakerComponentType.battery, MakerComponentType.steps];
const _background = 0xff203040;
const _zero = MakerPreviewData(
  hour: 0,
  minute: 0,
  second: 0,
  year: 1,
  month: 1,
  day: 1,
  battery: 0,
  steps: 0,
);
const _mid = MakerPreviewData(
  hour: 9,
  minute: 8,
  second: 7,
  year: 2026,
  month: 6,
  day: 5,
  battery: 7,
  steps: 42,
);
const _max = MakerPreviewData(
  hour: 23,
  minute: 59,
  second: 59,
  year: 9999,
  month: 12,
  day: 31,
  battery: 100,
  steps: 999999,
);
const _samples = [_zero, _mid, _max];
// Independent display budgets; these are not imported from NativeSources.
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
  var scheduled = 0, passed = 0;
  void regression(String description, FutureOr<void> Function() body) {
    scheduled++;
    test(description, () async {
      await body();
      passed++;
    }, timeout: const Timeout(Duration(minutes: 5)));
  }

  tearDownAll(() async {
    final output = Platform.environment['MAKER_NUMBER_OPTIONS_EVIDENCE_DIR'];
    // A failed, skipped or filtered suite cannot publish a success manifest.
    if (output != null &&
        output.isNotEmpty &&
        passed == scheduled &&
        scheduled == 31 &&
        evidence.length == _profiles.length) {
      await _writeEvidence(output, evidence, passed);
    }
  });

  regression(
    'legacy components keep omitted fields and identical project JSON',
    () {
      var project = _project(null);
      for (final type in MakerComponentType.values) {
        final c = MakerComponent.create(type: type, profile: project.profile);
        final legacy = _json(c.toJson())
          ..remove('leadingZero')
          ..remove('unitText');
        final reopened = MakerComponent.fromJson(legacy);
        expect(reopened.leadingZero, isFalse);
        expect(reopened.unitText, isNull);
        expect(reopened.toJson(), legacy);
        if (type != MakerComponentType.background &&
            type != MakerComponentType.image) {
          project = project.addComponent(c.copyWith(id: type.name));
        }
      }
      final legacy = _json(project.toJson());
      expect(legacy['schemaVersion'], 2);
      final reopened = WatchfaceProject.fromJson(legacy);
      expect(reopened.toJson(), legacy);
      for (final c in reopened.components) {
        expect(c.toJson().containsKey('leadingZero'), isFalse);
        expect(c.toJson().containsKey('unitText'), isFalse);
      }
    },
  );

  regression(
    'number option getters distinguish defaults, hidden units and custom text',
    () {
      for (final type in MakerComponentType.values) {
        final c = _component(type);
        expect(c.hasNumberOptions, _optionTypes.contains(type));
        expect(c.padsWithZero, type == MakerComponentType.seconds);
        expect(
          c.effectiveUnitText,
          type == MakerComponentType.battery ? '%' : '',
        );
      }
      for (final type in _optionTypes) {
        final c = _component(type);
        expect(c.copyWith(unitText: '').effectiveUnitText, '');
        expect(c.copyWith(unitText: ' 步🦶').effectiveUnitText, ' 步🦶');
        expect(c.copyWith(leadingZero: true).padsWithZero, isTrue);
        expect(c.copyWith(unitText: '').unitText, isNotNull);
      }
    },
  );

  regression(
    'zero is one digit when unpadded and fixed 3 or 6 digits when padded',
    () {
      for (final (type, count, maximum) in [
        (MakerComponentType.battery, 3, 100),
        (MakerComponentType.steps, 6, 999999),
      ]) {
        for (final unit in <String?>[null, '', 'µA']) {
          final suffix =
              unit ?? (type == MakerComponentType.battery ? '%' : '');
          for (final padded in [false, true]) {
            final c = _component(type)
                .copyWith(leadingZero: padded, unitText: unit);
            for (final value in [0, 7, maximum]) {
              final expected =
                  (padded ? '$value'.padLeft(count, '0') : '$value') + suffix;
              expect(c.displayText(battery: value, steps: value), expected);
            }
            expect(
              c.displayText(battery: -1, steps: -1),
              (padded ? '0'.padLeft(count, '0') : '0') + suffix,
            );
            expect(
              c.displayText(battery: maximum + 1, steps: maximum + 1),
              '$maximum$suffix',
            );
          }
        }
      }
    },
  );

  regression('unit length counts Unicode scalars, including twelve supplementary characters', () {
    final twelveAstral = List.filled(12, '\u{1f6b6}').join();
    expect(twelveAstral.length, 24);
    expect(twelveAstral.runes.length, 12);
    for (final value in [
      '',
      '123456789012',
      twelveAstral,
      ' 步🦶',
      'µA/m²',
      List.filled(6, 'e\u0301').join(),
    ]) {
      for (final type in _optionTypes) {
        final c = _component(type).copyWith(unitText: value, leadingZero: true);
        expect(MakerComponent.fromJson(_json(c.toJson())).unitText, value);
        expect(
          () => MakerProjectSceneAdapter.validate(_project(c)),
          returnsNormally,
        );
      }
    }
  });

  regression(
    'leadingZero JSON rejects coercion from numbers, strings and containers',
    () {
      for (final bad in <Object>[
        0,
        1,
        0.0,
        'true',
        'false',
        <Object>[],
        <String, Object>{},
      ]) {
        final json = _json(_component(MakerComponentType.battery).toJson())
          ..['leadingZero'] = bad;
        expect(
          () => MakerComponent.fromJson(json),
          throwsFormatException,
          reason: 'leadingZero=$bad',
        );
        final project = _json(
          _project(_component(MakerComponentType.steps)).toJson(),
        );
        (project['components'] as List).last['leadingZero'] = bad;
        expect(() => WatchfaceProject.fromJson(project), throwsFormatException);
      }
    },
  );

  regression('unit JSON rejects malformed types, thirteen scalars, controls and unpaired surrogates', () {
    for (final bad in <Object>[
      1,
      false,
      <Object>[],
      <String, Object>{},
      ..._invalidUnits(),
    ]) {
      final json = _json(_component(MakerComponentType.battery).toJson())
        ..['unitText'] = bad;
      expect(
        () => MakerComponent.fromJson(json),
        throwsFormatException,
        reason: 'unit code units: ${bad is String ? bad.codeUnits : bad}',
      );
    }
  });

  regression(
    'every other component rejects nondefault options, including an empty unit',
    () {
      for (final type in MakerComponentType.values.where(
        (t) => !_optionTypes.contains(t),
      )) {
        final base = type == MakerComponentType.background
            ? _project(null).components.first
            : _component(type);
        for (final c in [
          base.copyWith(leadingZero: true),
          base.copyWith(unitText: ''),
          base.copyWith(unitText: 'u'),
        ]) {
          expect(
            () => MakerComponent.fromJson(_json(c.toJson())),
            throwsFormatException,
          );
          final project = type == MakerComponentType.background
              ? _project(null).copyWith(components: [c])
              : _project(c);
          expect(
            () => MakerProjectSceneAdapter.validate(project),
            throwsFormatException,
          );
        }
      }
    },
  );

  regression(
    'directly constructed invalid units cannot bypass candidate validation',
    () async {
      for (final type in _optionTypes) {
        for (final unit in _invalidUnits()) {
          final project = _project(_component(type).copyWith(unitText: unit));
          expect(
            () => MakerProjectSceneAdapter.validate(project),
            throwsFormatException,
          );
          await expectLater(_build(project), throwsFormatException);
        }
      }
    },
  );

  regression('copyWith preserves choices and explicit clear restores the old unit default', () {
    for (final type in _optionTypes) {
      final original = _component(type)
          .copyWith(leadingZero: true, unitText: ' km');
      final moved = original.copyWith(
        rect: original.rect.copyWith(x: 12),
        unitText: null,
      );
      expect((moved.leadingZero, moved.unitText), (true, ' km'));
      final hidden = moved.copyWith(unitText: '', leadingZero: false);
      expect(hidden.toJson().containsKey('leadingZero'), isFalse);
      expect(hidden.toJson()['unitText'], '');
      final reset = hidden.copyWith(clearUnitText: true);
      expect(reset.unitText, isNull);
      expect(reset.toJson().containsKey('unitText'), isFalse);
      expect(
        reset.effectiveUnitText,
        type == MakerComponentType.battery ? '%' : '',
      );
      expect((original.leadingZero, original.unitText), (true, ' km'));
    }
  });

  regression('only nondefault option fields serialize and project JSON preserves opacity', () {
    for (final type in _optionTypes) {
      for (final padded in [false, true]) {
        for (final unit in <String?>[null, '', '%', '步🦶']) {
          final c = _component(type).copyWith(
            leadingZero: padded,
            unitText: unit,
            style: const MakerStyle(
              fontSize: 18,
              opacity: .01,
              color: 0x80d2e4f6,
            ),
          );
          final json = c.toJson();
          expect(json.containsKey('leadingZero'), padded);
          expect(json.containsKey('unitText'), unit != null);
          expect(json.containsKey('opacity'), isFalse);
          expect((json['style'] as Map)['opacity'], .01);
          final p = _project(c);
          expect(
            WatchfaceProject.fromJson(_json(p.toJson())).toJson(),
            p.toJson(),
          );
        }
      }
    }
  });

  regression('opacity JSON retains 0, .01, .5 and 1 but rejects nonfinite and malformed values', () {
    for (final opacity in [0.0, .01, .5, 1.0]) {
      final style = MakerStyle(opacity: opacity, color: 0x80d2e4f6);
      expect(
        MakerStyle.fromJson(_json(style.toJson())).toJson(),
        style.toJson(),
      );
    }
    for (final bad in <Object>[
      -.01,
      1.01,
      double.nan,
      double.infinity,
      double.negativeInfinity,
      '.5',
      true,
      <Object>[],
    ]) {
      expect(
        () => MakerStyle.fromJson({'opacity': bad}),
        throwsFormatException,
      );
      final json = _json(
        _project(_component(MakerComponentType.text)).toJson(),
      );
      (json['components'] as List).last['style']['opacity'] = bad;
      expect(() => WatchfaceProject.fromJson(json), throwsFormatException);
    }
  });

  regression('direct NaN and out-of-range opacity fail for static text and all five numeric types', () async {
    for (final type in MakerComponentType.values.where(
      (t) => t.isNumeric || t == MakerComponentType.text,
    )) {
      for (final opacity in [
        double.nan,
        double.infinity,
        double.negativeInfinity,
        -.01,
        1.01,
      ]) {
        final c = _component(type)
            .copyWith(style: MakerStyle(fontSize: 18, opacity: opacity));
        expect(
          () => MakerProjectSceneAdapter.validate(_project(c)),
          throwsFormatException,
        );
      }
      await expectLater(
        _build(
          _project(
            _component(type).copyWith(
              style: const MakerStyle(fontSize: 18, opacity: double.nan),
            ),
          ),
        ),
        throwsFormatException,
      );
    }
  });

  regression(
    'seconds and multi-source clocks and dates retain fixed zero padding',
    () async {
      final now = DateTime(2026, 1, 2, 3, 4, 5);
      for (final (type, format, expected) in [
        (MakerComponentType.seconds, '', '05'),
        (MakerComponentType.time, 'HH:mm', '03:04'),
        (MakerComponentType.time, 'HH:mm:ss', '03:04:05'),
        (MakerComponentType.date, 'MM/dd', '01/02'),
        (MakerComponentType.date, 'dd/MM', '02/01'),
        (MakerComponentType.date, 'yyyy-MM-dd', '2026-01-02'),
      ]) {
        final c = _component(type, format: format);
        expect(c.displayText(now: now), expected);
        expect(c.leadingZero, isFalse);
        expect(c.unitText, isNull);
        final decoded = (await _build(_project(c))).decodedScene;
        expect(decoded.numbers.every((n) => n.leadingZero), isTrue);
        expect(decoded.numbers.every((n) => n.unit == null), isTrue);
        for (final n in decoded.numbers) {
          expect(n.count, n.source == 'year' ? 4 : 2);
        }
      }
    },
  );

  regression('options and alpha participate in dirty state, undo, redo and component duplicate', () {
    final original = _project(_component(MakerComponentType.battery));
    final history = ProjectHistory(original);
    final edited = original.updateComponent(
      _find(original, 'number').copyWith(
        leadingZero: true,
        unitText: 'mAh',
        style: const MakerStyle(fontSize: 18, opacity: .5, color: 0x80d2e4f6),
      ),
    );
    history.apply(edited);
    expect(history.isDirty, isTrue);
    history.undo();
    expect(history.current.toJson(), original.toJson());
    expect(history.isDirty, isFalse);
    history.redo();
    expect(history.current.toJson(), edited.toJson());
    history.markSaved();
    expect(history.isDirty, isFalse);
    final duplicated = edited.duplicateComponent('number', newId: 'copy');
    final copy = _find(duplicated, 'copy');
    expect(
      (copy.leadingZero, copy.unitText, copy.style.opacity, copy.style.color),
      (true, 'mAh', .5, 0x80d2e4f6),
    );
    final reset = duplicated.updateComponent(
      copy.copyWith(leadingZero: false, clearUnitText: true),
    );
    expect(
      (_find(reset, 'number').leadingZero, _find(reset, 'number').unitText),
      (true, 'mAh'),
    );
    expect(
      (_find(reset, 'copy').leadingZero, _find(reset, 'copy').unitText),
      (false, null),
    );
  });

  regression('real repository reopens JSON, ZIP, independent copies and adapted projects', () async {
    final directory = await Directory.systemTemp.createTemp(
      'maker-number-options-',
    );
    addTearDown(() => directory.delete(recursive: true));
    var repository = MakerProjectRepository(rootDirectory: directory);
    final original = _fixture(MakerDeviceProfiles.band8Pro);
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
      expect(
        (await MakerProjectRepository(rootDirectory: directory)
                .load(imported.id))!
            .toJson(),
        imported.toJson(),
      );
    }
    final copy = await repository.duplicate(original.id);
    expect(copy.id, isNot(original.id));
    expect(
      copy.components.map((c) => c.toJson()),
      original.components.map((c) => c.toJson()),
    );
    final adapted = await repository.duplicateForProfile(
      original.id,
      profile: MakerDeviceProfiles.band10,
      expectedSource: original,
    );
    for (final c in original.components) {
      final a = _find(adapted, c.id);
      expect(
        (a.leadingZero, a.unitText, a.style.opacity, a.style.color),
        (c.leadingZero, c.unitText, c.style.opacity, c.style.color),
      );
    }
    expect(
      (await MakerProjectRepository(rootDirectory: directory).load(adapted.id))!
          .toJson(),
      adapted.toJson(),
    );
    final modified = original.updateComponent(
      _find(original, 'row3').copyWith(
        leadingZero: false,
        unitText: '',
        style: _find(original, 'row3').style.copyWith(opacity: 0),
      ),
    );
    await repository.save(modified);
    final points = await repository.listRestorePoints(original.id);
    expect(points, hasLength(1));
    final restored = await repository.restorePoint(
      original.id,
      points.single.id,
    );
    expect(_find(restored, 'row3').toJson(), _find(original, 'row3').toJson());
    expect(
      (await repository.load(copy.id))!.components.map((c) => c.toJson()),
      original.components.map((c) => c.toJson()),
    );
  });

  regression(
    'profile adaptation preserves semantic choices without changing the source',
    () {
      for (final source in MakerDeviceProfiles.all) {
        var original = _project(null, profile: source);
        for (var i = 0; i < _optionTypes.length; i++) {
          original = original.addComponent(
            _component(_optionTypes[i]).copyWith(
              id: 'option$i',
              layer: i + 1,
              leadingZero: true,
              unitText: i == 0 ? '' : '步🦶',
              locked: true,
              visible: false,
              rect: MakerRect(
                x: 8,
                y: 16,
                width: source.width - 16.0,
                height: 48,
              ),
              style: const MakerStyle(
                fontSize: 18,
                digitSpacing: 3,
                opacity: .01,
                color: 0x80d2e4f6,
              ),
            ),
          );
        }
        final before = _json(original.toJson());
        for (final target in _profiles) {
          final adapted = original.adaptToProfile(target);
          for (final c in original.components.skip(1)) {
            final a = _find(adapted, c.id);
            expect(
              (
                a.leadingZero,
                a.unitText,
                a.style.opacity,
                a.style.color,
                a.locked,
                a.visible,
              ),
              (true, c.unitText, .01, 0x80d2e4f6, true, false),
            );
          }
          expect(
            WatchfaceProject.fromJson(_json(adapted.toJson())).toJson(),
            adapted.toJson(),
          );
        }
        expect(original.toJson(), before);
      }
    },
  );

  for (final type in _optionTypes) {
    regression(
      '${type.name} reserves its maximum source budget with unit and repairs overflow',
      () async {
        final customUnit = type == MakerComponentType.battery ? 'mAh' : 'km';
        final base = _component(type).copyWith(
          leadingZero: true,
          unitText: customUnit,
          style: const MakerStyle(
            fontSize: 28,
            digitSpacing: 3,
            alignment: 'center',
            opacity: .5,
            color: 0x80d2e4f6,
          ),
        );
        for (final unit in <String?>[null, '', customUnit]) {
          double? unpaddedWidth;
          for (final padded in [false, true]) {
            final c = base.copyWith(
              leadingZero: padded,
              clearUnitText: unit == null,
              unitText: unit,
            );
            final expected = _Glyphs(c),
                actual = MakerTextMetrics.numberLayout(c)!;
            try {
              expect(actual.width, expected.width);
              expect(actual.size, expected.size);
              expect(MakerEditorDiagnostics.measure(c), expected.size);
              final budget = type == MakerComponentType.battery ? 3 : 6;
              expect(
                actual.width,
                budget * expected.digitWidth +
                    (budget - 1) * 3 +
                    expected.markerWidth,
              );
              if (padded) expect(actual.size.width, unpaddedWidth);
              unpaddedWidth = actual.size.width;
            } finally {
              expected.dispose();
              actual.dispose();
            }
          }
        }
        final glyphs = _Glyphs(base);
        final needed = glyphs.size;
        glyphs.dispose();
        final exact = base.copyWith(
          rect: base.rect.copyWith(width: needed.width, height: needed.height),
        );
        expect(_overflow(_project(exact)), isEmpty);
        await _build(_project(exact));
        final short = exact.copyWith(
          rect: exact.rect.copyWith(width: needed.width - .25),
        );
        final project = _project(short);
        final issue = _overflow(project).single;
        await expectLater(_build(project), throwsFormatException);
        final repaired = MakerEditorDiagnostics.repair(project, issue)!;
        expect(
          (
            repaired.leadingZero,
            repaired.unitText,
            repaired.style.opacity,
            repaired.style.digitSpacing,
          ),
          (true, customUnit, .5, 3),
        );
        expect(repaired.style.fontSize, lessThan(28));
        expect(_overflow(project.updateComponent(repaired)), isEmpty);
        final independent = _Glyphs(repaired);
        expect(independent.size.width, lessThanOrEqualTo(repaired.rect.width));
        independent.dispose();
        await _build(project.updateComponent(repaired));
      },
    );
  }

  regression('overflow repair refuses a unit that cannot fit at the minimum readable font', () async {
    for (final type in _optionTypes) {
      final c = _component(type).copyWith(
        leadingZero: true,
        unitText: 'WWWWWWWWWWWW',
        rect: const MakerRect(x: 8, y: 16, width: 20, height: 40),
        style: const MakerStyle(fontSize: 32),
      );
      final project = _project(c);
      expect(
        MakerEditorDiagnostics.repair(project, _overflow(project).single),
        isNull,
      );
      await expectLater(_build(project), throwsFormatException);
    }
  });

  regression('adapter requires exactly the unit resources selected by null, empty or custom units', () {
    final background = _solid(212, 520, [32, 48, 64, 255]);
    final unitImage = _solid(2, 5, [200, 70, 30, 255]);
    for (final type in _optionTypes) {
      for (final unit in <String?>[null, '', 'u']) {
        final c = _component(type).copyWith(unitText: unit, leadingZero: true);
        final hasUnit = unit == null
            ? type == MakerComponentType.battery
            : unit.isNotEmpty;
        NativeSceneInput adapt(Map<String, NativeRgbaImage> units) =>
            MakerProjectSceneAdapter.adapt(
              _project(c),
              nativeId: '123456789',
              background: background,
              preview: background,
              numberGlyphs: {
                c.id: List.generate(
                  10,
                  (i) => _solid(3, 5, [i * 20, 220, 90, 255]),
                ),
              },
              units: units,
            );
        final correct = hasUnit
            ? {c.id: unitImage}
            : <String, NativeRgbaImage>{};
        final scene = adapt(correct);
        expect(scene.numbers.single.unit != null, hasUnit);
        expect(scene.numbers.single.leadingZero, isTrue);
        expect(
          scene.numbers.single.count,
          type == MakerComponentType.battery ? 3 : 6,
        );
        expect(
          () => adapt(hasUnit ? {} : {c.id: unitImage}),
          throwsFormatException,
        );
        expect(
          () => adapt({...correct, 'extra': unitImage}),
          throwsFormatException,
        );
      }
    }
  });

  regression('odd maximum widths keep left, center and right anchors inside both canvas edges', () {
    final background = _solid(212, 520, [32, 48, 64, 255]);
    for (final type in _optionTypes) {
      final count = type == MakerComponentType.battery ? 3 : 6;
      final maximumWidth = count * 3 + (count - 1) * 5 + 2;
      expect(maximumWidth.isOdd, isTrue);
      for (final padded in [false, true]) {
        for (final alignment in ['left', 'center', 'right']) {
          for (final rightEdge in [false, true]) {
            final width = maximumWidth + (alignment == 'center' ? 1 : 0);
            final left = rightEdge ? 212 - width : 0;
            final c = _component(type).copyWith(
              leadingZero: padded,
              unitText: 'u',
              rect: MakerRect(
                x: left.toDouble(),
                y: 10,
                width: width.toDouble(),
                height: 5,
              ),
              style: MakerStyle(
                fontSize: 16,
                digitSpacing: 5,
                alignment: alignment,
              ),
            );
            final n = MakerProjectSceneAdapter.adapt(
              _project(c),
              nativeId: '123456789',
              background: background,
              preview: background,
              numberGlyphs: {
                c.id: List.generate(
                  10,
                  (i) => _solid(3, 5, [i * 20, 220, 0, 255]),
                ),
              },
              units: {
                c.id: _solid(2, 5, [255, 0, 0, 255]),
              },
            ).numbers.single;
            final anchor = alignment == 'left'
                ? left
                : alignment == 'right'
                ? left + width
                : left + width ~/ 2;
            expect(
              (n.x, n.y, n.maxWidth, n.leadingZero, n.count),
              (anchor, 10, maximumWidth, padded, count),
            );
            expect(n.left, greaterThanOrEqualTo(left));
            expect(n.left + n.maxWidth, lessThanOrEqualTo(left + width));
          }
        }
      }
    }
  });

  regression('real odd-width unit glyphs need one spare center pixel and survive BIN alignment', () async {
    for (final type in _optionTypes) {
      MakerComponent? odd;
      var width = 0, height = 0;
      for (var size = 16; size <= 30 && odd == null; size++) {
        for (final spacing in [0, 1]) {
          final c = _component(type).copyWith(
            leadingZero: true,
            unitText: type == MakerComponentType.battery ? '%' : 'km',
            style: MakerStyle(
              fontSize: size.toDouble(),
              digitSpacing: spacing,
              alignment: 'center',
            ),
          );
          final glyphs = _Glyphs(c);
          if (glyphs.width.isOdd) {
            odd = c;
            width = glyphs.width;
            height = glyphs.height;
          }
          glyphs.dispose();
          if (odd != null) break;
        }
      }
      expect(
        odd,
        isNotNull,
        reason: '${type.name} must exercise an odd real sprite width',
      );
      final tight = odd!.copyWith(
        rect: MakerRect(
          x: 10,
          y: 16,
          width: width.toDouble(),
          height: height.toDouble(),
        ),
      );
      expect(_overflow(_project(tight)), hasLength(1));
      await expectLater(_build(_project(tight)), throwsFormatException);
      for (final alignment in ['left', 'center', 'right']) {
        final c = tight.copyWith(
          rect: tight.rect.copyWith(width: width + 1.0),
          style: tight.style.copyWith(alignment: alignment),
        );
        final project = _project(c), result = await _build(_project(c));
        final oracle = await _oracle(project);
        _expectScene(_decode(result, project.profile).decodedScene, oracle);
        _expectRawProperties(result.binary.bytes, oracle);
        for (final data in [_zero, _max]) {
          _expectPixels(
            await _decodePng(await result.renderPreview(data)),
            await _renderOracle(oracle, data),
            'odd ${type.name} $alignment',
            tolerance: 2,
          );
        }
      }
    }
  });

  regression('changing padding preserves digit and unit pixels, maximum width and source count', () async {
    for (final type in _optionTypes) {
      final c = _component(type).copyWith(
        unitText: 'm',
        style: const MakerStyle(
          fontSize: 24,
          digitSpacing: 4,
          alignment: 'right',
        ),
      );
      final unpadded = await _build(_project(c));
      final padded = await _build(_project(c.copyWith(leadingZero: true)));
      final a = unpadded.decodedScene.numbers.single,
          b = padded.decodedScene.numbers.single;
      expect((a.leadingZero, b.leadingZero), (false, true));
      expect((a.count, a.maxWidth, a.x, a.y), (b.count, b.maxWidth, b.x, b.y));
      for (var i = 0; i < 10; i++) {
        _expectPixels(a.digits[i], b.digits[i], 'unchanged digit $i');
      }
      _expectPixels(a.unit!, b.unit!, 'unchanged unit');
      final zeroA = await _decodePng(await unpadded.renderPreview(_zero));
      final zeroB = await _decodePng(await padded.renderPreview(_zero));
      expect(zeroA.rgba, isNot(orderedEquals(zeroB.rgba)));
      _expectPixels(
        zeroA,
        await _renderOracle(await _oracle(_project(c)), _zero),
        'unpadded zero remains visible',
        tolerance: 2,
      );
      final pa = _propertyOffsets(unpadded.binary.bytes).single;
      final pb = _propertyOffsets(padded.binary.bytes).single;
      expect(unpadded.binary.bytes[pa + 3] ^ padded.binary.bytes[pb + 3], 4);
    }
  });

  regression('actual BIN rejects altered fixed source counts, invalid flags and unit references', () async {
    final project = _project(
      _component(MakerComponentType.battery)
          .copyWith(leadingZero: true, unitText: 'mAh'),
    );
    final result = await _build(project);
    final at = _propertyOffsets(result.binary.bytes).single;
    for (final (relativeOffset, value) in [(2, 6), (3, 0x94), (19, 3)]) {
      final changed = Uint8List.fromList(result.binary.bytes)
        ..[at + relativeOffset] = value;
      expect(
        () => const MakerBinCompiler().inspect(
          changed,
          targetId: project.profile.id,
        ),
        throwsFormatException,
      );
    }
  });

  regression('zero-width Unicode units retain one resource pixel in BIN and fallback alignment', () async {
    for (final type in _optionTypes) {
      MakerComponent? base;
      for (var size = 16; size <= 30; size++) {
        final candidate = _component(type).copyWith(
          unitText: '\u200b',
          style: MakerStyle(fontSize: size.toDouble(), digitSpacing: 1),
        );
        final glyphs = _Glyphs(candidate);
        final usable = glyphs.digitWidth.isOdd;
        expect(glyphs.marker!.width, 0);
        expect(glyphs.markerWidth, 1);
        glyphs.dispose();
        if (usable) {
          base = candidate;
          break;
        }
      }
      expect(base, isNotNull);
      final seed = base!;
      for (final padded in [false, true]) {
        for (final alignment in ['left', 'center', 'right']) {
          final c = seed.copyWith(
            leadingZero: padded,
            style: seed.style.copyWith(alignment: alignment),
          );
          final project = _project(c), result = await _build(_project(c));
          expect(c.effectiveUnitText, '\u200b');
          final decoded = _decode(result, project.profile).decodedScene;
          final oracle = await _oracle(project);
          _expectScene(decoded, oracle);
          _expectRawProperties(result.binary.bytes, oracle);
          final n = decoded.numbers.single;
          expect(n.unit!.width, 1);
          expect(n.unit!.rgba.every((v) => v == 0), isTrue);
          final expectedAnchor = alignment == 'left'
              ? 8
              : alignment == 'right'
              ? 204
              : 106;
          expect(n.x, expectedAnchor);
          for (final data in _samples) {
            final expected = await _renderOracle(oracle, data);
            _expectPixels(
              await _decodePng(await result.renderPreview(data)),
              expected,
              'zero-width ${type.name} $alignment padded=$padded BIN',
              tolerance: 2,
            );
            _expectPixels(
              await _fallback(c, data),
              expected,
              'zero-width ${type.name} $alignment padded=$padded fallback',
              tolerance: 2,
            );
          }
        }
      }
    }
  });

  for (final profile in _profiles) {
    regression(
      '${profile.id} real BIN flags, unit references and zero/mid/max pixels match an independent oracle',
      () async {
        final project = _fixture(profile);
        final before = _json(project.toJson());
        final result = await _build(project);
        final inspection = _decode(result, profile),
            decoded = inspection.decodedScene;
        final oracle = await _oracle(project);
        _expectScene(decoded, oracle);
        _expectRawProperties(result.binary.bytes, oracle);
        expect(result.binary.deviceValidated, isFalse);
        expect(inspection.deviceValidated, isFalse);
        final previewSize = profile.id == 'band10' ? (212, 520) : (230, 328);
        expect((decoded.preview.width, decoded.preview.height), previewSize);
        final full = await _renderOracle(oracle, _mid);
        final embedded = await _resize(full, previewSize.$1, previewSize.$2);
        _expectPixels(
          await _decodePng(result.previewPng),
          full,
          'candidate full preview',
          tolerance: 2,
        );
        _expectPixels(
          decoded.preview,
          embedded,
          'BIN embedded preview',
          tolerance: 2,
        );
        _expectPixels(
          await _decodePng(result.embeddedPreviewPng),
          embedded,
          'embedded PNG',
          tolerance: 2,
        );
        _expectPixels(
          await _decodePng(await renderMakerPng(project, data: _mid)),
          full,
          'editor export preview',
          tolerance: 2,
        );
        final bytesBefore = Uint8List.fromList(result.binary.bytes);
        final hash = crypto.sha256.convert(bytesBefore).toString();
        final previews = <Uint8List>[], expectedSamples = <NativeRgbaImage>[];
        for (final data in _samples) {
          final png = await result.renderPreview(data),
              expected = await _renderOracle(oracle, data);
          previews.add(png);
          expectedSamples.add(expected);
          _expectPixels(
            await _decodePng(png),
            expected,
            'decoded simulation ${data.battery}/${data.steps}',
            tolerance: 2,
          );
        }
        expect(previews[0], isNot(orderedEquals(previews[1])));
        expect(previews[1], isNot(orderedEquals(previews[2])));
        expect(result.binary.bytes, orderedEquals(bytesBefore));
        expect(result.binary.sha256Hex, hash);
        expect(crypto.sha256.convert(result.binary.bytes).toString(), hash);
        final report = jsonDecode(utf8.decode(result.reportJson)) as Map;
        expect(report['candidateOnly'], isTrue);
        expect(report['deviceValidated'], isFalse);
        expect((report['candidate'] as Map)['sha256'], hash);
        final numeric = report['numericWidgets'] as List;
        expect(
          numeric.map((n) => n['leadingZero']),
          oracle.numbers.map((n) => n.leadingZero),
        );
        expect(
          numeric.map((n) => n['digits']),
          oracle.numbers.map((n) => n.count),
        );
        expect(
          numeric.map((n) => n['unitWidth']),
          oracle.numbers.map((n) => n.unit?.width ?? 0),
        );
        expect(project.toJson(), before);
        evidence.add(
          _Evidence(project, result, full, embedded, previews, expectedSamples),
        );
      },
    );

    regression(
      '${profile.id} alpha 0/.01/.5/1 multiplies intrinsic 0x80 alpha in static text, five numeric types, markers and units',
      () async {
        final baselineProject = _alphaFixture(profile, opacity: 1);
        final baseline = await _build(baselineProject);
        final baselineScene = _decode(baseline, profile).decodedScene;
        final baselineResources = _resources(baselineScene);
        final baselineOracle = await _oracle(baselineProject);
        _expectScene(baselineScene, baselineOracle);
        for (final opacity in [0.0, .01, .5, 1.0]) {
          final project = _alphaFixture(profile, opacity: opacity);
          final result = opacity == 1 ? baseline : await _build(project);
          final scene = _decode(result, profile).decodedScene;
          final oracle = opacity == 1 ? baselineOracle : await _oracle(project);
          _expectScene(scene, oracle);
          _expectRawProperties(result.binary.bytes, oracle);
          final resources = _resources(scene);
          expect(resources, hasLength(baselineResources.length));
          final expectedPeak = (128 * opacity).round();
          for (var i = 0; i < resources.length; i++) {
            final image = resources[i], original = baselineResources[i];
            expect(
              (image.width, image.height),
              (original.width, original.height),
            );
            final peak = _peakAlpha(image);
            if (opacity == 0) {
              expect(
                image.rgba.every((v) => v == 0),
                isTrue,
                reason: 'fully hidden resource $i',
              );
            } else {
              expect(
                peak,
                greaterThan(0),
                reason: 'resource $i remains present at opacity $opacity',
              );
              expect(
                peak,
                closeTo(expectedPeak, 1),
                reason: 'intrinsicAlpha × opacity for resource $i',
              );
              if (opacity != 1) expect(peak, lessThan(_peakAlpha(original)));
            }
          }
          for (final data in [_zero, _mid, _max]) {
            final expected = await _renderOracle(oracle, data);
            final actual = await _decodePng(await result.renderPreview(data));
            _expectPixels(
              actual,
              expected,
              'alpha $opacity dynamic pixels',
              tolerance: 2,
            );
            if (opacity == 0) {
              _expectPixels(
                actual,
                _solid(profile.width, profile.height, [32, 48, 64, 255]),
                'opacity zero background',
              );
            } else {
              expect(
                actual.rgba,
                isNot(
                  orderedEquals(
                    _solid(profile.width, profile.height, [
                      32,
                      48,
                      64,
                      255,
                    ]).rgba,
                  ),
                ),
              );
            }
          }
          final full = await _renderOracle(oracle, _mid);
          final previewSize = profile.id == 'band10' ? (212, 520) : (230, 328);
          _expectPixels(
            await _decodePng(result.previewPng),
            full,
            'alpha $opacity full PNG',
            tolerance: 2,
          );
          _expectPixels(
            scene.preview,
            await _resize(full, previewSize.$1, previewSize.$2),
            'alpha $opacity embedded pixels',
            tolerance: 2,
          );
          _expectPixels(
            await _decodePng(await renderMakerPng(project, data: _mid)),
            full,
            'alpha $opacity editor preview',
            tolerance: 2,
          );
        }
      },
    );
  }
}

Map<String, dynamic> _json(Map value) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);
Map<String, Object?> _content(WatchfaceProject p) => p.toJson()
  ..remove('id')
  ..remove('updatedAt');
MakerComponent _find(WatchfaceProject p, String id) =>
    p.components.singleWhere((c) => c.id == id);
List<MakerDiagnostic> _overflow(WatchfaceProject p) =>
    MakerEditorDiagnostics.inspect(p)
        .where((d) => d.code == 'text_overflow')
        .toList();
List<String> _invalidUnits() => [
  '1234567890123',
  List.filled(13, '\u{1f6b6}').join(),
  'a\u0000b',
  'a\tb',
  'a\nb',
  'a\rb',
  'a\u001fb',
  'a\u007fb',
  'a\u0085b',
  'a\u009fb',
  'a\u2028b',
  'a\u2029b',
  String.fromCharCode(0xd800),
  String.fromCharCode(0xdc00),
];
MakerComponent _component(MakerComponentType type, {String format = ''}) =>
    MakerComponent(
      id: 'number',
      type: type,
      layer: 1,
      format: format,
      text: type == MakerComponentType.text ? 'A 42' : '',
      rect: const MakerRect(x: 8, y: 16, width: 196, height: 48),
      style: const MakerStyle(fontSize: 18, alignment: 'left'),
    );
WatchfaceProject _project(
  MakerComponent? component, {
  MakerDeviceProfile profile = MakerDeviceProfiles.band10,
}) {
  var p = WatchfaceProject.create(
    profile: profile,
    template: MakerTemplate.blank,
    id: 'number-options',
    name: 'Number options',
    now: DateTime.utc(2026, 12, 4),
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
      previewData: _mid,
    );
MakerBinInspection _decode(
  MakerBinExportResult result,
  MakerDeviceProfile profile,
) => const MakerBinCompiler().inspect(
  Uint8List.fromList(result.binary.bytes),
  targetId: profile.id,
);

WatchfaceProject _fixture(MakerDeviceProfile profile) {
  var p = _project(null, profile: profile);
  const rows = <(MakerComponentType, String, String, bool, String?)>[
    (MakerComponentType.time, 'HH:mm:ss', 'left', false, null),
    (MakerComponentType.date, 'yyyy-MM-dd', 'center', false, null),
    (MakerComponentType.seconds, '', 'right', false, null),
    (MakerComponentType.battery, '', 'right', true, 'mAh'),
    (MakerComponentType.steps, '', 'center', true, 'km'),
    (MakerComponentType.battery, '', 'left', false, ''),
    (MakerComponentType.steps, '', 'right', false, ''),
    (MakerComponentType.battery, '', 'center', false, null),
    (MakerComponentType.steps, '', 'left', false, null),
    (MakerComponentType.battery, '', 'left', true, 'µA'),
    (MakerComponentType.steps, '', 'right', true, '步🦶'),
    (MakerComponentType.text, '', 'center', false, null),
  ];
  for (var i = 0; i < rows.length; i++) {
    final (type, format, alignment, padded, unit) = rows[i];
    p = p.addComponent(
      _component(type, format: format).copyWith(
        id: 'row$i',
        layer: i + 1,
        leadingZero: padded,
        unitText: unit,
        rect: MakerRect(
          x: 0,
          y: 12.0 + i * 38,
          width: profile.width.toDouble(),
          height: 32,
        ),
        style: MakerStyle(
          fontSize: 16,
          alignment: alignment,
          digitSpacing: type.isNumeric ? i % 4 : 0,
          letterSpacing: type == MakerComponentType.text ? 2.5 : 0,
          color: i.isEven ? 0x80e1f2d3 : 0xff7fe0ef,
          opacity: i == 2
              ? 0
              : i == 9
              ? .01
              : i == 3
              ? .5
              : 1,
          bold: i == 1,
        ),
      ),
    );
  }
  return p;
}

WatchfaceProject _alphaFixture(
  MakerDeviceProfile profile, {
  required double opacity,
}) {
  var p = _project(null, profile: profile);
  const types = [
    MakerComponentType.text,
    MakerComponentType.time,
    MakerComponentType.seconds,
    MakerComponentType.date,
    MakerComponentType.battery,
    MakerComponentType.steps,
  ];
  for (var i = 0; i < types.length; i++) {
    final type = types[i];
    p = p.addComponent(
      _component(
        type,
        format: type == MakerComponentType.time
            ? 'HH:mm:ss'
            : type == MakerComponentType.date
            ? 'yyyy-MM-dd'
            : '',
      ).copyWith(
        id: 'alpha$i',
        layer: i + 1,
        leadingZero: _optionTypes.contains(type),
        unitText: type == MakerComponentType.battery
            ? 'mAh'
            : type == MakerComponentType.steps
            ? 'km'
            : null,
        rect: MakerRect(
          x: 0,
          y: 16.0 + i * 66,
          width: profile.width.toDouble(),
          height: 48,
        ),
        style: MakerStyle(
          fontSize: 20,
          color: 0x80d2e4f6,
          opacity: opacity,
          bold: true,
          digitSpacing: type.isNumeric ? 2 : 0,
          letterSpacing: type == MakerComponentType.text ? 3.5 : 0,
          alignment: ['left', 'center', 'right'][i % 3],
        ),
      ),
    );
  }
  return p;
}

// Expected geometry and pixels below are built with independent TextPainters,
// scalar budgets and Canvas composition. They do not call MakerTextMetrics,
// MakerSceneRasterizer, NativeSceneRenderer or the project scene adapter.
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
bool _padding(MakerComponent c) => switch (c.type) {
  MakerComponentType.battery || MakerComponentType.steps => c.leadingZero,
  _ => true,
};
TextPainter _painter(MakerComponent c, String text) => TextPainter(
  text: TextSpan(
    text: text,
    style: TextStyle(
      fontFamily: c.style.fontFamily == 'sans'
          ? 'MakerSans'
          : c.style.fontFamily,
      fontSize: c.style.fontSize,
      height: 1,
      fontWeight: c.style.bold ? FontWeight.w700 : FontWeight.w400,
      letterSpacing: c.type == MakerComponentType.text
          ? c.style.letterSpacing
          : 0,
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
    markerWidth = marker == null ? 0 : math.max(1, marker!.width.ceil());
    height = math.max(
      digits.map((p) => p.height.ceil()).reduce(math.max),
      marker?.height.ceil() ?? 0,
    );
    final sources = _sources(component);
    width =
        sources.fold<int>(
          0,
          (sum, s) =>
              sum +
              _counts[s]! * digitWidth +
              (_counts[s]! - 1) * component.style.digitSpacing,
        ) +
        (sources.length == 1 ? (marker == null ? 0 : 1) : sources.length - 1) *
            markerWidth;
  }
  final MakerComponent component;
  late final List<TextPainter> digits;
  late final TextPainter? marker;
  late final int digitWidth, markerWidth, height, width;
  Size get size => Size(
    (width +
            (_sources(component).length == 1 &&
                    component.style.alignment == 'center' &&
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
  const _Oracle(this.project, this.elements);
  final WatchfaceProject project;
  final List<Object> elements;
  List<_ExpectedNumber> get numbers =>
      elements.whereType<_ExpectedNumber>().toList();
  List<_Sprite> get statics => elements.whereType<_Sprite>().toList();
}

Future<_Oracle> _oracle(WatchfaceProject p) async {
  final elements = <Object>[];
  for (final c in p.sortedComponents.where(
    (c) => c.visible && c.type != MakerComponentType.background,
  )) {
    final left = c.rect.x.round(), top = c.rect.y.round();
    final frameWidth = c.rect.right.round() - left;
    final frameHeight = c.rect.bottom.round() - top;
    if (c.type == MakerComponentType.text) {
      final painter = _painter(c, c.text);
      try {
        final image = await _raster(frameWidth, frameHeight, (canvas) {
          canvas.scale(frameWidth / c.rect.width, frameHeight / c.rect.height);
          canvas.clipRect(Rect.fromLTWH(0, 0, c.rect.width, c.rect.height));
          final x = c.style.alignment == 'left'
              ? 0.0
              : c.style.alignment == 'right'
              ? c.rect.width - painter.width
              : (c.rect.width - painter.width) / 2;
          painter.paint(
            canvas,
            Offset(x, (c.rect.height - painter.height) / 2),
          );
        });
        elements.add((x: left.toDouble(), y: top.toDouble(), image: image));
      } finally {
        painter.dispose();
      }
      continue;
    }
    final sources = _sources(c);
    if (sources.isEmpty) {
      throw StateError('Oracle only accepts numeric and text fixtures');
    }
    final glyphs = _Glyphs(c);
    try {
      final digits = <NativeRgbaImage>[];
      for (final painter in glyphs.digits) {
        digits.add(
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
      final y = top + ((frameHeight - glyphs.height) / 2).round();
      if (sources.length == 1) {
        final radius = (glyphs.width + 1) ~/ 2;
        final anchor = c.style.alignment == 'left'
            ? left
            : c.style.alignment == 'right'
            ? left + frameWidth
            : math.max(
                left + radius,
                math.min(
                  left + frameWidth - radius,
                  (left + frameWidth / 2).round(),
                ),
              );
        elements.add(
          _ExpectedNumber(
            c,
            sources.single,
            anchor,
            y,
            c.style.alignment,
            _padding(c),
            digits,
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
          elements.add(
            _ExpectedNumber(c, source, x, y, 'left', true, digits, null),
          );
          x +=
              _counts[source]! * glyphs.digitWidth +
              (_counts[source]! - 1) * c.style.digitSpacing;
          if (i + 1 < sources.length) {
            elements.add((x: x.toDouble(), y: y.toDouble(), image: marker!));
            x += marker.width;
          }
        }
      }
    } finally {
      glyphs.dispose();
    }
  }
  return _Oracle(p, elements);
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
  final sprites = <_Sprite>[];
  for (final e in oracle.elements) {
    if (e is _Sprite) {
      sprites.add(e);
      continue;
    }
    final n = e as _ExpectedNumber;
    var text = '${_value(data, n.source)}';
    if (n.leadingZero) text = text.padLeft(n.count, '0');
    final digitWidth = n.digits.first.width;
    final bodyWidth = text.length * digitWidth + (text.length - 1) * n.spacing;
    final width = bodyWidth + (n.unit?.width ?? 0);
    final x = n.align == 'left'
        ? n.x.toDouble()
        : n.align == 'right'
        ? n.x - width.toDouble()
        : n.x - width / 2;
    for (var i = 0; i < text.length; i++) {
      sprites.add((
        x: x + i * (digitWidth + n.spacing),
        y: n.y.toDouble(),
        image: n.digits[text.codeUnitAt(i) - 48],
      ));
    }
    if (n.unit != null) {
      sprites.add((x: x + bodyWidth, y: n.y.toDouble(), image: n.unit!));
    }
  }
  final owned = <ui.Image>[];
  try {
    for (final s in sprites) {
      owned.add(await _image(s.image));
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
        canvas.drawImage(owned[i], Offset(sprites[i].x, sprites[i].y), Paint());
      }
    });
  } finally {
    for (final image in owned) {
      image.dispose();
    }
  }
}

void _expectScene(NativeSceneInput actual, _Oracle oracle) {
  final profile = oracle.project.profile;
  _expectPixels(
    actual.background,
    _solid(profile.width, profile.height, [32, 48, 64, 255]),
    'decoded background',
  );
  expect(actual.elements, hasLength(oracle.elements.length));
  for (var i = 0; i < oracle.elements.length; i++) {
    final expected = oracle.elements[i];
    if (expected is _Sprite) {
      final image = actual.elements[i] as NativeSceneImage;
      expect(
        (image.x, image.y),
        (expected.x.toInt(), expected.y.toInt()),
        reason: 'static $i anchor',
      );
      _expectPixels(image.image, expected.image, 'static $i pixels');
    } else {
      final e = expected as _ExpectedNumber;
      final n = actual.elements[i] as NativeSceneNumber;
      expect(
        (n.source, n.x, n.y, n.align, n.leadingZero, n.spacing, n.count),
        (e.source, e.x, e.y, e.align, e.leadingZero, e.spacing, e.count),
        reason: 'number $i',
      );
      for (var digit = 0; digit < 10; digit++) {
        _expectPixels(
          n.digits[digit],
          e.digits[digit],
          'number $i digit $digit',
        );
      }
      expect(n.unit == null, e.unit == null);
      if (e.unit != null) _expectPixels(n.unit!, e.unit!, 'number $i unit');
    }
  }
}

List<NativeRgbaImage> _resources(NativeSceneInput scene) => [
  for (final e in scene.elements)
    if (e is NativeSceneImage)
      e.image
    else if (e is NativeSceneNumber) ...[
      ...e.digits,
      if (e.unit != null) e.unit!,
    ],
];
int _peakAlpha(NativeRgbaImage image) {
  var peak = 0;
  for (var i = 3; i < image.rgba.length; i += 4) {
    peak = math.max(peak, image.rgba[i]);
  }
  return peak;
}

List<int> _propertyOffsets(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  final count = data.getUint32(0xe8, Endian.little);
  final table = data.getUint32(0xec, Endian.little);
  return List.generate(
    count,
    (i) => data.getUint32(table + i * 16 + 8, Endian.little),
  );
}

void _expectRawProperties(Uint8List bytes, _Oracle oracle) {
  final data = ByteData.sublistView(bytes);
  final properties = _propertyOffsets(bytes), numbers = oracle.numbers;
  expect(properties, hasLength(numbers.length));
  final singleCount = data.getUint32(0xc0, Endian.little);
  final singleTable = data.getUint32(0xc4, Endian.little);
  final staticCount = oracle.statics.length;
  expect(
    singleCount,
    1 + staticCount + numbers.where((n) => n.unit != null).length,
  );
  var unitIndex = 1 + staticCount;
  for (var i = 0; i < numbers.length; i++) {
    final n = numbers[i], at = properties[i], code = _codes[n.source]!;
    expect((bytes[at], bytes[at + 1]), code, reason: 'actual source code $i');
    expect(bytes[at + 2], n.count, reason: 'fixed source budget $i');
    final alignment = n.align == 'right'
        ? 0
        : n.align == 'left'
        ? 1
        : 2;
    expect(
      bytes[at + 3],
      0x10 | (n.leadingZero ? 4 : 0) | alignment,
      reason: 'actual flag $i',
    );
    expect(bytes[at + 13], n.spacing);
    final reference =
        bytes[at + 16] | bytes[at + 17] << 8 | bytes[at + 18] << 16;
    if (n.unit == null) {
      expect((reference, bytes[at + 19]), (0, 0));
    } else {
      expect(
        (reference, bytes[at + 19]),
        (unitIndex, 2),
        reason: 'unit must refer to its own type2 resource',
      );
      final resourceOffset = data.getUint32(
        singleTable + reference * 16 + 8,
        Endian.little,
      );
      expect(
        (
          data.getUint16(resourceOffset + 4, Endian.little),
          data.getUint16(resourceOffset + 6, Endian.little),
        ),
        (n.unit!.width, n.unit!.height),
      );
      unitIndex++;
    }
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
  // Raw Flutter descriptors consume premultiplied pixels. The oracle and BIN
  // retain straight RGBA; convert a copy, never the expected resource itself.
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

Future<NativeRgbaImage> _fallback(
  MakerComponent c,
  MakerPreviewData data,
) async {
  final layout = MakerTextMetrics.numberLayout(
    c,
    color: Color(
      c.style.color,
    ).withValues(alpha: ((c.style.color >> 24) & 255) / 255 * c.style.opacity),
  )!;
  try {
    return await _raster(212, 520, (canvas) {
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 212, 520),
        Paint()..color = const Color(_background),
      );
      layout.paint(canvas, c, canvasWidth: 212, valueFor: data.sourceValue);
    });
  } finally {
    layout.dispose();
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

final class _Evidence {
  const _Evidence(
    this.project,
    this.result,
    this.full,
    this.embedded,
    this.samples,
    this.oracleSamples,
  );
  final WatchfaceProject project;
  final MakerBinExportResult result;
  final NativeRgbaImage full, embedded;
  final List<Uint8List> samples;
  final List<NativeRgbaImage> oracleSamples;
}

Future<void> _writeEvidence(
  String output,
  List<_Evidence> entries,
  int testsPassed,
) async {
  final pubspec = await File('pubspec.yaml').readAsString();
  expect(
    RegExp(r'^version:\s+0\.9\.13\+28\s*$', multiLine: true).hasMatch(pubspec),
    isTrue,
    reason: 'Only a complete 0.9.13+28 run may publish number-options evidence',
  );
  expect(testsPassed, 31);
  expect(entries.map((e) => e.project.profile.id).toSet(), {
    'band8pro',
    'band9pro',
    'band10',
  });
  final generated = DateTime.now().toUtc();
  final name =
      '0.9.13+28-number-options-${generated.toIso8601String().replaceAll(':', '-')}';
  final directory = Directory('$output/$name');
  if (await directory.exists()) {
    throw StateError('Evidence directory already exists');
  }
  await directory.create(recursive: true);
  final profiles = <Map<String, Object?>>[];
  for (final e in entries) {
    final profile = e.project.profile;
    final hashes = <String, String>{};
    Future<void> put(String path, List<int> bytes) async {
      final file = File('${directory.path}/${profile.id}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
      hashes[path] = crypto.sha256.convert(bytes).toString();
    }

    await put('candidate.bin', e.result.binary.bytes);
    await put(
      'candidate.sha256',
      utf8.encode('${e.result.binary.sha256Hex}  candidate.bin\n'),
    );
    await put(
      'project.json',
      utf8.encode(
        const JsonEncoder.withIndent(
          '  ',
        ).convert(e.project.toJson()..['embeddedAssets'] = <String, String>{}),
      ),
    );
    await put('full.preview.png', e.result.previewPng);
    await put('decoded.embedded.png', e.result.embeddedPreviewPng);
    await put('report.json', e.result.reportJson);
    await put('oracle.full.png', await _png(e.full));
    await put('oracle.embedded.png', await _png(e.embedded));
    for (var i = 0; i < _samples.length; i++) {
      final sample = ['zero', 'mid', 'max'][i];
      await put('$sample.preview.png', e.samples[i]);
      await put('$sample.oracle.png', await _png(e.oracleSamples[i]));
    }
    profiles.add({
      'id': profile.id,
      'width': profile.width,
      'height': profile.height,
      'embeddedPreview': {
        'width': e.result.decodedScene.preview.width,
        'height': e.result.decodedScene.preview.height,
      },
      'candidateOnly': true,
      'deviceValidated': false,
      'candidateSha256': e.result.binary.sha256Hex,
      'components': [
        for (final c in e.project.sortedComponents)
          {
            'id': c.id,
            'type': c.type.name,
            'format': c.format,
            'alignment': c.style.alignment,
            'leadingZero': c.leadingZero,
            'unitText': c.unitText,
            'opacity': c.style.opacity,
            'color': c.style.color,
            'digitSpacing': c.style.digitSpacing,
          },
      ],
      'artifactsSha256': hashes,
    });
  }
  // Write this last: a partial bundle never carries an all-tests-passed claim.
  await File('${directory.path}/manifest.json').writeAsString(
    const JsonEncoder.withIndent('  ').convert({
      'schema': 'watchfacemaker.number-options-evidence.v1',
      'version': '0.9.13+28',
      'generatedAtUtc': generated.toIso8601String(),
      'allTestsPassed': true,
      'testsPassed': testsPassed,
      'candidateOnly': true,
      'deviceValidated': false,
      'testSuite': 'test/features/maker/maker_number_options_test.dart',
      'oracle': 'Independent TextPainter glyphs, fixed source budgets, Unicode units and Canvas composition',
      'alpha': {
        'intrinsicColorAlpha': 128,
        'opacities': [0, .01, .5, 1],
        'coverage': [
          'text',
          'time',
          'seconds',
          'date',
          'battery',
          'steps',
          'separators',
          'units',
        ],
      },
      'simulationChangesBinBytes': false,
      'profiles': profiles,
    }),
    flush: true,
  );
}
