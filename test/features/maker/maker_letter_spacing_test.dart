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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);
  final evidence = <_Evidence>[];
  var scheduled = 0;
  var passed = 0;

  // A filtered or failing run must not publish a complete evidence bundle.
  void regression(String description, FutureOr<void> Function() body) {
    scheduled++;
    test(description, () async {
      await body();
      passed++;
    }, timeout: const Timeout(Duration(minutes: 3)));
  }

  tearDownAll(() async {
    final output = Platform.environment['MAKER_LETTER_SPACING_EVIDENCE_DIR'];
    if (output != null &&
        output.isNotEmpty &&
        passed == scheduled &&
        evidence.length == _profiles.length) {
      await _writeEvidence(output, evidence, passed);
    }
  });

  regression('legacy projects default missing letterSpacing to zero', () {
    final original = _fixture(MakerDeviceProfiles.band10, spaced: false);
    final legacy = _json(original.toJson());
    for (final value in legacy['components'] as List) {
      (value['style'] as Map).remove('letterSpacing');
    }
    final reopened = WatchfaceProject.fromJson(legacy);
    expect(reopened.schemaVersion, original.schemaVersion);
    expect(reopened.toJson(), original.toJson());
    expect(
      reopened.components.every((c) => c.style.letterSpacing == 0),
      isTrue,
    );
    expect(const MakerStyle().letterSpacing, 0);
    expect(MakerStyle.fromJson(<String, dynamic>{}).letterSpacing, 0);
  });

  regression(
    'zero, fractional and maximum spacing survive style and project JSON',
    () {
      for (final spacing in [0.0, .125, 3.75, 64.0]) {
        final style = const MakerStyle(
          fontSize: 24,
          bold: true,
          alignment: 'right',
          color: 0xffabcdef,
        ).copyWith(letterSpacing: spacing);
        expect(style.letterSpacing, spacing);
        expect(style.copyWith(fontSize: 25).letterSpacing, spacing);
        expect(style.toJson()['letterSpacing'], spacing);
        expect(
          MakerStyle.fromJson(_json(style.toJson())).toJson(),
          style.toJson(),
        );
        final project = _project(_label().copyWith(style: style));
        final reopened = WatchfaceProject.fromJson(_json(project.toJson()));
        expect(_component(reopened, 'label').style.letterSpacing, spacing);
        expect(reopened.toJson(), project.toJson());
      }
      expect(
        const MakerStyle(letterSpacing: 4)
            .copyWith(letterSpacing: 0)
            .letterSpacing,
        0,
      );
    },
  );

  regression(
    'malformed, negative, excessive and nonfinite spacing is rejected',
    () async {
      for (final invalid in <Object>[
        -.001,
        64.001,
        double.nan,
        double.infinity,
        double.negativeInfinity,
        '2',
        true,
        <Object>[],
        <String, Object>{},
      ]) {
        final style = <String, dynamic>{'letterSpacing': invalid};
        expect(
          () => MakerStyle.fromJson(style),
          throwsFormatException,
          reason: 'spacing=$invalid',
        );
        final json = _json(_project(_label()).toJson());
        (json['components'] as List).last['style']['letterSpacing'] = invalid;
        expect(
          () => WatchfaceProject.fromJson(json),
          throwsFormatException,
          reason: 'project spacing=$invalid',
        );
      }
      for (final invalid in [
        -.001,
        64.001,
        double.nan,
        double.infinity,
        double.negativeInfinity,
      ]) {
        final project = _project(
          _label().copyWith(style: MakerStyle(letterSpacing: invalid)),
        );
        expect(
          () => MakerProjectSceneAdapter.validate(project),
          throwsFormatException,
        );
        await expectLater(_build(project), throwsFormatException);
      }
    },
  );

  for (final type in MakerComponentType.values.where(
    (value) => value != MakerComponentType.text,
  )) {
    regression(
      'TYPE nonzero spacing is rejected at model and export boundaries'
          .replaceFirst('TYPE', type.name),
      () async {
        final zero = MakerComponent.create(
          type: type,
          profile: MakerDeviceProfiles.band10,
        );
        expect(
          MakerComponent.fromJson(_json(zero.toJson())).style.letterSpacing,
          0,
        );
        final invalid = zero.copyWith(
          style: zero.style.copyWith(letterSpacing: 1),
        );
        expect(
          () => MakerComponent.fromJson(_json(invalid.toJson())),
          throwsFormatException,
        );
        final base = WatchfaceProject.create(
          profile: MakerDeviceProfiles.band10,
          template: MakerTemplate.blank,
        );
        final project = type == MakerComponentType.background
            ? base.copyWith(components: [invalid])
            : base.addComponent(invalid);
        expect(
          () => MakerProjectSceneAdapter.validate(project),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              contains('字距'),
            ),
          ),
        );
        await expectLater(_build(project), throwsFormatException);
      },
    );
  }

  regression('spacing edits participate in dirty state, undo and redo', () {
    final original = _project(_label());
    final history = ProjectHistory(original);
    final changed = original.updateComponent(
      _component(
        original,
        'label',
      ).copyWith(style: const MakerStyle(letterSpacing: 5.5)),
    );
    history.apply(changed);
    expect(history.isDirty, isTrue);
    expect(_component(history.current, 'label').style.letterSpacing, 5.5);
    history.undo();
    expect(history.current.toJson(), original.toJson());
    expect(history.isDirty, isFalse);
    history.redo();
    expect(history.current.toJson(), changed.toJson());
    history.markSaved();
    expect(history.isDirty, isFalse);
    history.undo();
    expect(history.isDirty, isTrue);
    history.redo();
    expect(history.isDirty, isFalse);
  });

  regression('component copies retain spacing and change independently', () {
    final original = _project(
      _label().copyWith(
        style: const MakerStyle(letterSpacing: 7.25, alignment: 'right'),
      ),
    );
    final before = _json(original.toJson());
    final copied = original.duplicateComponent('label', newId: 'label-copy');
    final copy = _component(copied, 'label-copy');
    expect(copy.style.toJson(), _component(original, 'label').style.toJson());
    final changed = copied.updateComponent(
      copy.copyWith(style: copy.style.copyWith(letterSpacing: 0)),
    );
    expect(_component(changed, 'label-copy').style.letterSpacing, 0);
    expect(_component(changed, 'label').style.letterSpacing, 7.25);
    expect(original.toJson(), before);
  });

  regression('profile adaptation scales spacing with fonts, including hidden locked text', () {
    for (final sourceProfile in MakerDeviceProfiles.all) {
      final original = _project(
        _label().copyWith(
          visible: false,
          locked: true,
          style: const MakerStyle(fontSize: 24, letterSpacing: 7.5),
        ),
        profile: sourceProfile,
      );
      final before = _json(original.toJson());
      for (final target in MakerDeviceProfiles.all) {
        final scale = math.min(
          target.width / sourceProfile.width,
          target.height / sourceProfile.height,
        );
        final adapted = original.adaptToProfile(target);
        final text = _component(adapted, 'label');
        expect(text.style.letterSpacing, closeTo(7.5 * scale, 1e-10));
        expect(text.style.fontSize, closeTo(24 * scale, 1e-10));
        expect(text.visible, isFalse);
        expect(text.locked, isTrue);
        expect(adapted.components.first.style.letterSpacing, 0);
        expect(
          WatchfaceProject.fromJson(_json(adapted.toJson())).toJson(),
          adapted.toJson(),
        );
      }
      expect(original.toJson(), before);
    }
    final maximum = _project(
      _label().copyWith(style: const MakerStyle(letterSpacing: 64)),
      profile: MakerDeviceProfiles.band8,
    );
    final before = _json(maximum.toJson());
    expect(
      () => maximum.adaptToProfile(MakerDeviceProfiles.band10),
      throwsFormatException,
    );
    expect(maximum.toJson(), before);
  });

  regression(
    'save, reopen, JSON/ZIP import, duplicate and restore preserve spacing',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'maker-letter-spacing-',
      );
      addTearDown(() => root.delete(recursive: true));
      var repository = MakerProjectRepository(rootDirectory: root);
      final original = _project(
        _label().copyWith(style: const MakerStyle(letterSpacing: 3.75)),
      );
      await repository.save(original);
      repository = MakerProjectRepository(rootDirectory: root);
      expect((await repository.load(original.id))!.toJson(), original.toJson());
      for (final bytes in [
        await repository.exportProjectJson(original),
        await repository.exportProject(original),
      ]) {
        final imported = await repository.importProject(bytes);
        expect(imported.id, isNot(original.id));
        expect(_content(imported), _content(original));
        expect(
          _component(
            (await repository.load(imported.id))!,
            'label',
          ).style.letterSpacing,
          3.75,
        );
      }
      final copy = await repository.duplicate(original.id);
      expect(copy.id, isNot(original.id));
      expect(
        _component(copy, 'label').style.toJson(),
        _component(original, 'label').style.toJson(),
      );
      final changed = original.updateComponent(
        _component(
          original,
          'label',
        ).copyWith(style: const MakerStyle(letterSpacing: 12.5)),
      );
      await repository.save(changed);
      repository = MakerProjectRepository(rootDirectory: root);
      final points = await repository.listRestorePoints(original.id);
      expect(points, hasLength(1));
      expect(
        _component(points.single.project, 'label').style.letterSpacing,
        3.75,
      );
      final restored = await repository.restorePoint(
        original.id,
        points.single.id,
      );
      expect(restored.id, original.id);
      expect(_component(restored, 'label').style.letterSpacing, 3.75);
      expect(
        _component(
          (await repository.load(original.id))!,
          'label',
        ).style.letterSpacing,
        3.75,
      );
      expect(
        (await repository.listRestorePoints(original.id))
            .map((p) => _component(p.project, 'label').style.letterSpacing),
        contains(12.5),
      );
      expect(
        _component(
          (await repository.load(copy.id))!,
          'label',
        ).style.letterSpacing,
        3.75,
      );
    },
  );

  regression(
    'diagnostics and export reject spacing-only and subpixel overflow',
    () async {
      final label = _label().copyWith(
        text: 'WW',
        style: const MakerStyle(fontSize: 24, letterSpacing: 16),
      );
      final spaced = _painter(label);
      final zero = _painter(
        label.copyWith(style: label.style.copyWith(letterSpacing: 0)),
      );
      try {
        expect(spaced.width, greaterThan(zero.width + 16));
        expect(MakerEditorDiagnostics.measure(label), spaced.size);
        final short = label.copyWith(
          rect: label.rect.copyWith(width: (spaced.width + zero.width) / 2),
        );
        final zeroProject = _project(
          short.copyWith(style: short.style.copyWith(letterSpacing: 0)),
        );
        expect(
          MakerEditorDiagnostics.inspect(zeroProject)
              .where((d) => d.code == 'text_overflow'),
          isEmpty,
        );
        await _build(zeroProject);
        for (final rect in [
          short.rect,
          short.rect.copyWith(width: spaced.width - .125),
          short.rect.copyWith(
            width: spaced.width + 1,
            height: spaced.height - .125,
          ),
        ]) {
          final project = _project(label.copyWith(rect: rect));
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
        final exact = _project(
          label.copyWith(
            rect: label.rect.copyWith(
              width: spaced.width,
              height: spaced.height,
            ),
          ),
        );
        expect(
          MakerEditorDiagnostics.inspect(exact)
              .where((d) => d.code == 'text_overflow'),
          isEmpty,
        );
        await _build(exact);
      } finally {
        spaced.dispose();
        zero.dispose();
      }
    },
  );

  regression(
    'overflow repair keeps spacing and refuses a false minimum-size fit',
    () async {
      final label = _label().copyWith(
        text: 'WW',
        rect: const MakerRect(x: 12, y: 24, width: 80, height: 48),
        style: const MakerStyle(fontSize: 40, letterSpacing: 10),
      );
      final project = _project(label);
      final issue = MakerEditorDiagnostics.inspect(project)
          .singleWhere((d) => d.code == 'text_overflow');
      final fixed = MakerEditorDiagnostics.repair(project, issue)!;
      expect(fixed.style.letterSpacing, 10);
      expect(fixed.style.fontSize, lessThan(40));
      expect(
        MakerEditorDiagnostics.inspect(project.updateComponent(fixed))
            .where((d) => d.code == 'text_overflow'),
        isEmpty,
      );
      await _build(project.updateComponent(fixed));
      final impossible = label.copyWith(
        style: label.style.copyWith(letterSpacing: 64),
        rect: label.rect.copyWith(width: 128),
      );
      final impossibleProject = _project(impossible);
      final impossibleIssue = MakerEditorDiagnostics.inspect(impossibleProject)
          .singleWhere((d) => d.code == 'text_overflow');
      expect(
        MakerEditorDiagnostics.repair(impossibleProject, impossibleIssue),
        isNull,
      );
      await expectLater(_build(impossibleProject), throwsFormatException);
    },
  );

  regression('numeric measurements never inherit static text spacing', () {
    for (final type in [
      MakerComponentType.time,
      MakerComponentType.seconds,
      MakerComponentType.date,
      MakerComponentType.battery,
      MakerComponentType.steps,
    ]) {
      final number = MakerComponent.create(
        type: type,
        profile: MakerDeviceProfiles.band10,
      );
      final invalid = number.copyWith(
        style: number.style.copyWith(letterSpacing: 64),
      );
      expect(
        MakerEditorDiagnostics.measure(invalid),
        MakerEditorDiagnostics.measure(number),
      );
      final ordinary = MakerTextMetrics.text(number, '0123');
      final guarded = MakerTextMetrics.text(invalid, '0123');
      try {
        expect(guarded.size, ordinary.size);
      } finally {
        ordinary.dispose();
        guarded.dispose();
      }
    }
  });

  for (final profile in _profiles) {
    regression(
      'PROFILE actual BIN, editor and previews match independent spacing oracles'
          .replaceFirst('PROFILE', profile.id),
      () async {
        final project = _fixture(profile, spaced: true);
        final before = _json(project.toJson());
        final zeroProject = _fixture(profile, spaced: false);
        final result = await _build(project);
        final zeroResult = await _build(zeroProject);
        final inspection = const MakerBinCompiler().inspect(
          result.binary.bytes,
          targetId: profile.id,
        );
        final decoded = inspection.decodedScene;
        expect(result.binary.deviceValidated, isFalse);
        expect(inspection.deviceValidated, isFalse);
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
          (inspection.target.previewWidth, inspection.target.previewHeight),
        );
        final report = _json(jsonDecode(utf8.decode(result.reportJson)) as Map);
        expect(report['candidateOnly'], isTrue);
        expect(report['deviceValidated'], isFalse);
        expect(report['candidate']['sha256'], result.binary.sha256Hex);
        final oracle = await _oracle(
          project,
          _sample,
          previewWidth: inspection.target.previewWidth,
          previewHeight: inspection.target.previewHeight,
        );
        final zeroOracle = await _oracle(
          zeroProject,
          _sample,
          previewWidth: inspection.target.previewWidth,
          previewHeight: inspection.target.previewHeight,
        );
        final layers = project.sortedComponents
            .where((c) => c.type == MakerComponentType.text)
            .toList();
        final statics = decoded.elements
            .take(layers.length)
            .cast<NativeSceneImage>()
            .toList();
        final zeroStatics = zeroResult.decodedScene.elements
            .take(layers.length)
            .cast<NativeSceneImage>()
            .toList();
        for (var index = 0; index < layers.length; index++) {
          final layer = layers[index];
          final resource = statics[index];
          expect(
            (
              resource.x,
              resource.y,
              resource.image.width,
              resource.image.height,
            ),
            (
              layer.rect.x.round(),
              layer.rect.y.round(),
              layer.rect.right.round() - layer.rect.x.round(),
              layer.rect.bottom.round() - layer.rect.y.round(),
            ),
          );
          _expectPixels(
            resource.image,
            oracle.layers[index],
            'ID resource'.replaceFirst('ID', layer.id),
          );
          _expectPixels(
            zeroStatics[index].image,
            zeroOracle.layers[index],
            'ID zero resource'.replaceFirst('ID', layer.id),
          );
          expect(
            resource.image.rgba,
            isNot(orderedEquals(zeroStatics[index].image.rgba)),
            reason: layer.id,
          );
        }
        _expectNumbersUnchanged(zeroResult.decodedScene, decoded);
        _expectPixels(
          await _decodePng(result.previewPng),
          oracle.full,
          'full preview',
          tolerance: 2,
        );
        _expectPixels(
          decoded.preview,
          oracle.embedded,
          'embedded BIN preview',
          tolerance: 2,
        );
        _expectPixels(
          await _decodePng(result.embeddedPreviewPng),
          oracle.embedded,
          'embedded PNG preview',
          tolerance: 2,
        );
        _expectPixels(
          await _decodePng(zeroResult.previewPng),
          zeroOracle.full,
          'zero full preview',
          tolerance: 2,
        );
        _expectPixels(
          zeroResult.decodedScene.preview,
          zeroOracle.embedded,
          'zero embedded preview',
          tolerance: 2,
        );
        await _expectEditor(project, oracle.full);
        await _expectEditor(zeroProject, zeroOracle.full);
        expect(project.toJson(), before);
        expect(
          crypto.sha256.convert(result.binary.bytes).toString(),
          result.binary.sha256Hex,
        );
        evidence.add(
          _Evidence(project, result, zeroProject, zeroResult, oracle),
        );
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

MakerComponent _label() => const MakerComponent(
  id: 'label',
  type: MakerComponentType.text,
  layer: 1,
  text: 'MAKER',
  rect: MakerRect(x: 12, y: 24, width: 160, height: 48),
  style: MakerStyle(fontSize: 24),
);

WatchfaceProject _project(
  MakerComponent label, {
  MakerDeviceProfile profile = MakerDeviceProfiles.band10,
}) => WatchfaceProject.create(
  profile: profile,
  template: MakerTemplate.blank,
  id: 'letter-spacing',
  now: DateTime.utc(2026, 12, 1),
).addComponent(label);

Future<MakerBinExportResult> _build(WatchfaceProject project) =>
    MakerBinExportService.build(
      project,
      targetId: project.profile.id,
      images: const <String, ui.Image>{},
      previewData: _sample,
    );

WatchfaceProject _fixture(MakerDeviceProfile profile, {required bool spaced}) {
  var project = WatchfaceProject.create(
    profile: profile,
    template: MakerTemplate.blank,
    id: 'spacing-PROFILE'.replaceFirst('PROFILE', profile.id),
    name: 'Letter spacing',
    now: DateTime.utc(2026, 12, 1),
  );
  project = project.updateComponent(
    project.components.first.copyWith(
      style: const MakerStyle(color: _background),
    ),
  );
  const alignments = ['left', 'center', 'right'];
  const texts = ['MAKER', 'A B', 'AB'];
  const spacings = [2.5, 6.0, 64.0];
  for (var i = 0; i < alignments.length; i++) {
    project = project.addComponent(
      MakerComponent(
        id: 'label-INDEX'.replaceFirst('INDEX', '$i'),
        type: MakerComponentType.text,
        layer: i + 1,
        text: texts[i],
        rect: MakerRect(
          x: 12.25,
          y: 24.75 + i * 60,
          width: profile.width - 24.5,
          height: 40.5,
        ),
        style: MakerStyle(
          fontSize: 18,
          letterSpacing: spaced ? spacings[i] : 0,
          alignment: alignments[i],
          bold: i == 1,
          color: i == 0 ? 0xb0f08020 : 0xffd0e0f0,
          opacity: i == 0 ? .65 : 1,
        ),
      ),
    );
  }
  const types = [
    MakerComponentType.time,
    MakerComponentType.date,
    MakerComponentType.battery,
    MakerComponentType.steps,
    MakerComponentType.seconds,
  ];
  for (var i = 0; i < types.length; i++) {
    project = project.addComponent(
      MakerComponent(
        id: types[i].name,
        type: types[i],
        layer: i + 4,
        rect: MakerRect(
          x: 12,
          y: 220.0 + i * 40,
          width: profile.width - 24.0,
          height: 32,
        ),
        style: const MakerStyle(fontSize: 16, alignment: 'left'),
        format: types[i] == MakerComponentType.time
            ? 'HH:mm:ss'
            : types[i] == MakerComponentType.date
            ? 'yyyy-MM-dd'
            : '',
      ),
    );
  }
  return project;
}

// Expected geometry and pixels below deliberately bypass MakerTextMetrics,
// MakerSceneRasterizer, MakerProjectSceneAdapter and NativeSceneRenderer.
TextPainter _painter(
  MakerComponent component, {
  String? text,
  double? spacing,
}) => TextPainter(
  text: TextSpan(
    text: text ?? component.text,
    style: TextStyle(
      fontSize: component.style.fontSize,
      letterSpacing: spacing ?? component.style.letterSpacing,
      fontFamily: 'MakerSans',
      fontWeight: component.style.bold ? FontWeight.w700 : FontWeight.w400,
      color: Color(component.style.color).withValues(
        alpha:
            ((component.style.color >> 24) & 255) /
            255 *
            component.style.opacity,
      ),
      height: 1,
    ),
  ),
  textDirection: TextDirection.ltr,
  maxLines: 1,
)..layout();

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

typedef _Oracle = ({
  List<NativeRgbaImage> layers,
  NativeRgbaImage full,
  NativeRgbaImage embedded,
});
typedef _Sprite = ({int x, int y, NativeRgbaImage image});

Future<_Oracle> _oracle(
  WatchfaceProject project,
  MakerPreviewData data, {
  required int previewWidth,
  required int previewHeight,
}) async {
  final layers = <NativeRgbaImage>[];
  final sprites = <_Sprite>[];
  for (final component in project.sortedComponents.where((c) => c.visible)) {
    if (component.type == MakerComponentType.background) continue;
    if (component.type != MakerComponentType.text) {
      sprites.addAll(await _numberSprites(component, data));
      continue;
    }
    final rect = component.rect;
    final width = rect.right.round() - rect.x.round();
    final height = rect.bottom.round() - rect.y.round();
    final painter = _painter(component);
    try {
      expect(painter.width, lessThanOrEqualTo(rect.width));
      expect(painter.height, lessThanOrEqualTo(rect.height));
      final image = await _raster(width, height, (canvas) {
        canvas.scale(width / rect.width, height / rect.height);
        canvas.clipRect(Rect.fromLTWH(0, 0, rect.width, rect.height));
        final x = switch (component.style.alignment) {
          'left' => 0.0,
          'right' => rect.width - painter.width,
          _ => (rect.width - painter.width) / 2,
        };
        painter.paint(canvas, Offset(x, (rect.height - painter.height) / 2));
      });
      layers.add(image);
      sprites.add((x: rect.x.round(), y: rect.y.round(), image: image));
    } finally {
      painter.dispose();
    }
  }
  final images = <ui.Image>[];
  try {
    for (final sprite in sprites) {
      images.add(await _image(sprite.image));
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
      for (var index = 0; index < sprites.length; index++) {
        canvas.drawImage(
          images[index],
          Offset(sprites[index].x.toDouble(), sprites[index].y.toDouble()),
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
    for (final image in images) {
      image.dispose();
    }
  }
}

// Derive the fixture's visible values and equal-width glyph cells from Flutter,
// without asking the production scene adapter or text metrics for either.
Future<List<_Sprite>> _numberSprites(
  MakerComponent component,
  MakerPreviewData data,
) async {
  expect(component.style.alignment, 'left');
  String two(int value) => value.toString().padLeft(2, '0');
  final value = switch (component.type) {
    MakerComponentType.time =>
      '${two(data.hour)}:${two(data.minute)}:${two(data.second)}',
    MakerComponentType.date =>
      '${data.year}-${two(data.month)}-${two(data.day)}',
    MakerComponentType.seconds => two(data.second),
    MakerComponentType.battery => '${data.battery}%',
    MakerComponentType.steps => '${data.steps}',
    _ => throw StateError('Unexpected fixture component: ${component.type}'),
  };
  final markerText = switch (component.type) {
    MakerComponentType.time => ':',
    MakerComponentType.date => '-',
    MakerComponentType.battery => '%',
    _ => null,
  };
  final digits = List.generate(
    10,
    (digit) => _painter(component, text: '$digit', spacing: 0),
  );
  final marker = markerText == null
      ? null
      : _painter(component, text: markerText, spacing: 0);
  try {
    final width = digits.map((p) => p.width.ceil()).reduce(math.max);
    final height = math.max(
      digits.map((p) => p.height.ceil()).reduce(math.max),
      marker?.height.ceil() ?? 0,
    );
    final frames = <NativeRgbaImage>[];
    for (final painter in digits) {
      frames.add(
        await _raster(
          width,
          height,
          (canvas) =>
              painter.paint(canvas, Offset((width - painter.width) / 2, 0)),
        ),
      );
    }
    final markerFrame = marker == null
        ? null
        : await _raster(
            math.max(1, marker.width.ceil()),
            height,
            (canvas) => marker.paint(canvas, Offset.zero),
          );
    var x = component.rect.x.round();
    final pixelHeight =
        component.rect.bottom.round() - component.rect.y.round();
    final y = component.rect.y.round() + ((pixelHeight - height) / 2).round();
    final sprites = <_Sprite>[];
    for (final character in value.split('')) {
      final digit = int.tryParse(character);
      final image = digit == null ? markerFrame! : frames[digit];
      sprites.add((x: x, y: y, image: image));
      x += image.width;
    }
    return sprites;
  } finally {
    for (final painter in digits) {
      painter.dispose();
    }
    marker?.dispose();
  }
}

// Raw Flutter images use premultiplied color; keep expected resource buffers
// straight RGBA and convert an owned copy only when compositing them.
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
  // When the target is already full resolution, keep the original raster.
  // Re-rasterizing identical dimensions is not a no-op for fractional-alpha
  // pixels and would make the independent oracle test a needless second blend.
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
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return Uint8List.fromList(
      bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
    );
  } finally {
    image.dispose();
  }
}

Future<void> _expectEditor(
  WatchfaceProject project,
  NativeRgbaImage expected,
) async {
  _expectPixels(
    await _decodePng(await renderMakerPng(project, data: _sample)),
    expected,
    'editor resource preview',
    tolerance: 2,
  );
  final statics = project.copyWith(
    components: project.components
        .where(
          (c) =>
              c.type == MakerComponentType.background ||
              c.type == MakerComponentType.text,
        )
        .toList(),
  );
  final size = Size(
    project.profile.width.toDouble(),
    project.profile.height.toDouble(),
  );
  final fallback = await _raster(
    project.profile.width,
    project.profile.height,
    (canvas) => MakerCanvasPainter(
      document: statics,
      data: _sample,
    ).paint(canvas, size),
  );
  final painters = <TextPainter>[];
  try {
    final independent = await _raster(
      project.profile.width,
      project.profile.height,
      (canvas) {
        canvas.drawRect(
          Offset.zero & size,
          Paint()..color = const Color(_background),
        );
        for (final component in statics.sortedComponents.where(
          (c) => c.visible && c.type == MakerComponentType.text,
        )) {
          final rect = component.rect;
          final painter = _painter(component);
          painters.add(painter);
          final x = switch (component.style.alignment) {
            'left' => rect.x,
            'right' => rect.right - painter.width,
            _ => rect.x + (rect.width - painter.width) / 2,
          };
          canvas.save();
          canvas.clipRect(
            Rect.fromLTWH(rect.x, rect.y, rect.width, rect.height),
          );
          painter.paint(
            canvas,
            Offset(x, rect.y + (rect.height - painter.height) / 2),
          );
          canvas.restore();
        }
      },
    );
    _expectPixels(
      fallback,
      independent,
      'editor fallback keeps natural spaced-text alignment',
    );
  } finally {
    for (final painter in painters) {
      painter.dispose();
    }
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
  var mismatches = 0;
  int? first;
  var maximum = 0;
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
        '$label: max channel error $maximum; '
        'first mismatch at byte $first (tolerance $tolerance)',
  );
}

void _expectNumbersUnchanged(NativeSceneInput before, NativeSceneInput after) {
  final original = before.numbers, actual = after.numbers;
  expect(actual.map((n) => n.source), [
    'hour',
    'minute',
    'second',
    'year',
    'month',
    'day',
    'battery',
    'steps',
    'second',
  ]);
  expect(actual, hasLength(original.length));
  for (var index = 0; index < original.length; index++) {
    final a = original[index], b = actual[index];
    expect(
      (
        b.source,
        b.x,
        b.y,
        b.align,
        b.leadingZero,
        b.spacing,
        b.digitWidth,
        b.height,
        b.count,
      ),
      (
        a.source,
        a.x,
        a.y,
        a.align,
        a.leadingZero,
        a.spacing,
        a.digitWidth,
        a.height,
        a.count,
      ),
    );
    expect(b.spacing, 0);
    expect(b.leadingZero, b.source != 'battery' && b.source != 'steps');
    for (var digit = 0; digit < 10; digit++) {
      _expectPixels(
        b.digits[digit],
        a.digits[digit],
        '${b.source} digit $digit',
      );
    }
    expect(b.unit == null, a.unit == null);
    if (b.unit != null) _expectPixels(b.unit!, a.unit!, '${b.source} unit');
  }
  // Time/date separators remain identical too; only the first three images
  // represent the deliberately changed static labels.
  final oldMarkers = before.elements
      .whereType<NativeSceneImage>()
      .skip(3)
      .toList();
  final newMarkers = after.elements
      .whereType<NativeSceneImage>()
      .skip(3)
      .toList();
  expect(newMarkers, hasLength(oldMarkers.length));
  for (var i = 0; i < oldMarkers.length; i++) {
    expect(
      (newMarkers[i].x, newMarkers[i].y),
      (oldMarkers[i].x, oldMarkers[i].y),
    );
    _expectPixels(newMarkers[i].image, oldMarkers[i].image, 'separator $i');
  }
}

final class _Evidence {
  const _Evidence(
    this.project,
    this.result,
    this.zeroProject,
    this.zeroResult,
    this.oracle,
  );
  final WatchfaceProject project, zeroProject;
  final MakerBinExportResult result, zeroResult;
  final _Oracle oracle;
}

Future<void> _writeEvidence(
  String output,
  List<_Evidence> entries,
  int testsPassed,
) async {
  final version = await File('pubspec.yaml').readAsString();
  expect(
    RegExp(
      r'^version:\s+0\.9\.11(?:\+\d+)?\s*$',
      multiLine: true,
    ).hasMatch(version),
    isTrue,
    reason: 'Only a current 0.9.11 run may publish letter-spacing evidence',
  );
  final timestamp = DateTime.now().toUtc();
  final name =
      '0.9.11-letter-spacing-${timestamp.toIso8601String().replaceAll(':', '-')}';
  final directory = Directory('$output/$name');
  if (await directory.exists()) {
    throw StateError('Evidence directory already exists');
  }
  await directory.create(recursive: true);
  final manifest = <String, Object?>{
    'schema': 'watchfacemaker.letter-spacing-evidence.v1',
    'version': '0.9.11',
    'generatedAtUtc': timestamp.toIso8601String(),
    'candidateOnly': true,
    'deviceValidated': false,
    'testSuite': 'test/features/maker/maker_letter_spacing_test.dart',
    'testsPassed': testsPassed,
    'oracle': 'Independent Flutter TextPainter, equal-cell numeric glyphs, and Canvas composition',
    'profiles': <Map<String, Object?>>[],
  };
  for (final entry in entries) {
    final profile = entry.project.profile;
    final hashes = <String, String>{};
    Future<void> put(String path, List<int> bytes) async {
      final file = File('${directory.path}/${profile.id}/$path');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
      hashes[path] = crypto.sha256.convert(bytes).toString();
    }

    final result = entry.result, baseline = entry.zeroResult;
    await put('candidate.bin', result.binary.bytes);
    await put(
      'candidate.sha256',
      utf8.encode('${result.binary.sha256Hex}  candidate.bin\n'),
    );
    await put('candidate.preview.png', result.previewPng);
    await put('candidate.embedded.png', result.embeddedPreviewPng);
    await put('candidate.report.json', result.reportJson);
    await put(
      'sample.project.json',
      utf8.encode(
        const JsonEncoder.withIndent('  ').convert(
          entry.project.toJson()..['embeddedAssets'] = <String, String>{},
        ),
      ),
    );
    await put(
      'zero-spacing.project.json',
      utf8.encode(
        const JsonEncoder.withIndent('  ').convert(
          entry.zeroProject.toJson()..['embeddedAssets'] = <String, String>{},
        ),
      ),
    );
    await put('zero-spacing.bin', baseline.binary.bytes);
    await put('zero-spacing.preview.png', baseline.previewPng);
    await put('zero-spacing.embedded.png', baseline.embeddedPreviewPng);
    await put('zero-spacing.report.json', baseline.reportJson);
    await put('oracle.preview.png', await _png(entry.oracle.full));
    await put('oracle.embedded.png', await _png(entry.oracle.embedded));
    final actualLayers = result.decodedScene.elements
        .take(3)
        .cast<NativeSceneImage>()
        .toList();
    for (var index = 0; index < entry.oracle.layers.length; index++) {
      await put(
        'resources/label-$index.actual.png',
        await _png(actualLayers[index].image),
      );
      await put(
        'resources/label-$index.oracle.png',
        await _png(entry.oracle.layers[index]),
      );
    }
    (manifest['profiles'] as List<Map<String, Object?>>).add({
      'id': profile.id,
      'width': profile.width,
      'height': profile.height,
      'candidateOnly': true,
      'deviceValidated': false,
      'candidateSha256': result.binary.sha256Hex,
      'staticTextSpacing': [
        for (final component in entry.project.sortedComponents)
          if (component.type == MakerComponentType.text)
            {
              'id': component.id,
              'text': component.text,
              'alignment': component.style.alignment,
              'letterSpacing': component.style.letterSpacing,
            },
      ],
      'artifactsSha256': hashes,
    });
  }
  await File('${directory.path}/manifest.json').writeAsString(
    const JsonEncoder.withIndent('  ').convert(manifest),
    flush: true,
  );
}
