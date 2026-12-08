import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oronbox/src/app/app_localizations_delegates.dart';
import 'package:oronbox/src/app/generated/app_localizations.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_canvas.dart';
import 'package:oronbox/src/features/maker/presentation/maker_editor_page.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';

const _targetId = 'snap-target';
const _guideX = ValueKey('maker-center-guide-x');
const _guideY = ValueKey('maker-center-guide-y');
const _epsilon = 0.000001;

// The geometry fixtures deliberately omit an export background. Native scene
// validation then finishes without image codecs, leaving the real widget/pointer
// path inexpensive. The export test supplies a complete, exportable project.
WatchfaceProject _project(
  MakerDeviceProfile profile,
  MakerRect rect, {
  bool locked = false,
  bool visible = true,
  MakerComponentType type = MakerComponentType.text,
  bool exportable = false,
}) {
  final base = WatchfaceProject.create(
    id: 'snap-ui-test',
    name: '中心吸附测试',
    profile: profile,
    template: MakerTemplate.blank,
    now: DateTime.utc(2026, 12, 2),
  );
  final component = MakerComponent(
    id: _targetId,
    type: type,
    rect: rect,
    layer: 1,
    locked: locked,
    visible: visible,
    text: type == MakerComponentType.text ? 'X' : '',
    style: const MakerStyle(fontSize: 16, color: 0xFFFFFFFF),
  );
  return base.copyWith(
    components: [if (exportable) ...base.components, component],
  );
}

MakerRect _centered(MakerDeviceProfile profile) => MakerRect(
  x: (profile.width - 48) / 2,
  y: (profile.height - 48) / 2,
  width: 48,
  height: 48,
);

MakerRect _approach(MakerDeviceProfile profile, double scale) {
  final center = _centered(profile);
  return center.copyWith(x: center.x - 32 / scale, y: center.y - 32 / scale);
}

MakerComponent _component(WatchfaceProject project) =>
    project.components.firstWhere((component) => component.id == _targetId);

Finder _paint() => find.byWidgetPredicate(
  (widget) => widget is CustomPaint && widget.painter is MakerCanvasPainter,
);

Rect _canvasBounds(WidgetTester tester) => tester.getRect(_paint());

Offset _componentPoint(WidgetTester tester, WatchfaceProject project) {
  final bounds = _canvasBounds(tester);
  final rect = _component(project).rect;
  final scale = bounds.width / project.profile.width;
  return bounds.topLeft +
      Offset(rect.x + rect.width / 2, rect.y + rect.height / 2) * scale;
}

void _expectRect(MakerRect actual, MakerRect expected) {
  expect(actual.x, closeTo(expected.x, _epsilon));
  expect(actual.y, closeTo(expected.y, _epsilon));
  expect(actual.width, closeTo(expected.width, _epsilon));
  expect(actual.height, closeTo(expected.height, _epsilon));
}

void _expectGuides(WidgetTester tester, {required bool x, required bool y}) {
  final bounds = _canvasBounds(tester);
  for (final entry in [(key: _guideX, shown: x), (key: _guideY, shown: y)]) {
    final finder = find.byKey(entry.key);
    expect(finder, entry.shown ? findsOneWidget : findsNothing);
    if (!entry.shown) continue;
    final ignoring = find.ancestor(
      of: finder,
      matching: find.byType(IgnorePointer),
    );
    expect(ignoring, findsWidgets);
    expect(
      tester
          .widgetList<IgnorePointer>(ignoring)
          .any((widget) => widget.ignoring),
      isTrue,
      reason: '参考线必须让指针穿透，后续小位移仍由原手势处理',
    );
    final line = tester.getRect(finder);
    if (entry.key == _guideX) {
      expect(line.center.dx, closeTo(bounds.center.dx, _epsilon));
      expect(line.height, closeTo(bounds.height, _epsilon));
      expect(line.width, lessThanOrEqualTo(2));
    } else {
      expect(line.center.dy, closeTo(bounds.center.dy, _epsilon));
      expect(line.width, closeTo(bounds.width, _epsilon));
      expect(line.height, lessThanOrEqualTo(2));
    }
  }
}

void _viewport(WidgetTester tester, [Size size = const Size(1200, 1400)]) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

class _CanvasHarness {
  _CanvasHarness(this.document);

  WatchfaceProject document;
  String? selectedId = _targetId;
  final moves = <Offset>[];
  final captureKey = GlobalKey();
  int starts = 0;
  int ends = 0;

  Future<void> pump(
    WidgetTester tester, {
    required double scale,
    bool interactive = true,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: document.profile.width * scale,
            height: document.profile.height * scale,
            child: StatefulBuilder(
              builder: (context, setState) => RepaintBoundary(
                key: captureKey,
                child: MakerCanvas(
                  document: document,
                  selectedId: selectedId,
                  onSelect: interactive
                      ? (id) => setState(() => selectedId = id)
                      : null,
                  onDragStart: interactive ? () => starts++ : null,
                  onDragEnd: interactive ? () => ends++ : null,
                  onMove: interactive
                      ? (id, delta) {
                          expect(id, _targetId);
                          moves.add(delta);
                          setState(() {
                            final component = _component(document);
                            final rect = component.rect;
                            // This is the existing Editor delta contract. Do not
                            // implement snapping in the harness itself.
                            final maxX = document.profile.width - rect.width;
                            final maxY = document.profile.height - rect.height;
                            document = document.updateComponent(
                              component.copyWith(
                                rect: rect.copyWith(
                                  x: (rect.x + delta.dx)
                                      .clamp(0, maxX < 0 ? 0 : maxX)
                                      .toDouble(),
                                  y: (rect.y + delta.dy)
                                      .clamp(0, maxY < 0 ? 0 : maxY)
                                      .toDouble(),
                                ),
                              ),
                            );
                          });
                        }
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      _canvasBounds(tester).width,
      closeTo(document.profile.width * scale, _epsilon),
    );
  }
}

class _MemoryRepository extends MakerProjectRepository {
  final saved = <WatchfaceProject>[];
  int assetReads = 0;

  @override
  Future<void> save(WatchfaceProject project) async => saved.add(project);

  @override
  Future<Uint8List?> readAsset(WatchfaceProject project, String assetId) async {
    assetReads++;
    throw StateError('无资源测试不应读取磁盘图片');
  }
}

Future<void> _editor(
  WidgetTester tester,
  WatchfaceProject project,
  _MemoryRepository repository,
) async {
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh'),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MakerEditorPage(project: project, repository: repository),
    ),
  );
  await tester.pump();
}

WatchfaceProject _editorDocument(WidgetTester tester) =>
    tester.widget<MakerCanvas>(find.byType(MakerCanvas)).document;

bool _canUndo(WidgetTester tester) =>
    tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
        .onPressed !=
    null;

bool _canRedo(WidgetTester tester) =>
    tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.redo))
        .onPressed !=
    null;

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

typedef _Exports = ({
  Uint8List png,
  Uint8List bin,
  Uint8List binPreview,
  int width,
  int height,
});

Future<_Exports> _exports(WatchfaceProject project) async {
  final png = await renderMakerPng(project);
  final target = MakerBinTarget.byId(project.profile.id);
  final scene = await MakerSceneRasterizer.rasterize(
    project,
    nativeId: '123456789',
    previewWidth: target.previewWidth,
    previewHeight: target.previewHeight,
  );
  final bin = const MakerBinCompiler().compile(
    scene,
    targetId: project.profile.id,
  );
  final decoded = bin.inspection.decodedScene.preview;
  return (
    png: png,
    bin: bin.bytes,
    binPreview: decoded.rgba,
    width: decoded.width,
    height: decoded.height,
  );
}

List<List<int>> _guidePixels(Uint8List pixels, int width, int height) => [
  pixels.sublist(
    (5 * width + width ~/ 2) * 4,
    (5 * width + width ~/ 2) * 4 + 4,
  ),
  pixels.sublist(
    ((height ~/ 2) * width + 5) * 4,
    ((height ~/ 2) * width + 5) * 4 + 4,
  ),
];

// Optional desktop Flutter widget captures, not Android/device screenshots.
// No file is written unless the parent runner explicitly supplies this path.
Future<void> _writeEvidence(
  WidgetTester tester,
  GlobalKey captureKey,
  String name,
) async {
  final output = Platform.environment['MAKER_SNAP_EVIDENCE_DIR'];
  if (output == null || output.isEmpty) return;
  final boundary =
      captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final directory = Directory(output);
    await directory.create(recursive: true);
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await File('${directory.path}/$name').writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
    } finally {
      image.dispose();
    }
  });
}

Future<List<List<int>>> _pngGuidePixels(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final frame = await codec.getNextFrame();
    try {
      final data = (await frame.image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      ))!;
      return _guidePixels(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        frame.image.width,
        frame.image.height,
      );
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);

  final displays = [
    (profile: MakerDeviceProfiles.band9, scale: 0.5),
    (profile: MakerDeviceProfiles.band8Pro, scale: 1.0),
    (profile: MakerDeviceProfiles.band10, scale: 2.0),
  ];
  final thresholdCases = [
    (
      name: 'inside both axes',
      residual: const Offset(4.5, -4.5),
      x: true,
      y: true,
    ),
    (
      name: 'at inclusive 5px limit',
      residual: const Offset(5, -5),
      x: true,
      y: true,
    ),
    (
      name: 'outside both axes',
      residual: const Offset(5.5, -5.5),
      x: false,
      y: false,
    ),
    (
      name: 'only x inside',
      residual: const Offset(4.5, 5.5),
      x: true,
      y: false,
    ),
    (
      name: 'only y inside',
      residual: const Offset(5.5, 4.5),
      x: false,
      y: true,
    ),
  ];

  for (final display in displays) {
    for (final sample in thresholdCases) {
      testWidgets(
        'center snap ${display.profile.id} ${display.scale}x: ${sample.name}',
        (tester) async {
          _viewport(tester);
          final profile = display.profile;
          final scale = display.scale;
          final center = _centered(profile);
          final harness = _CanvasHarness(
            _project(profile, _approach(profile, scale)),
          );
          await harness.pump(tester, scale: scale);
          _expectGuides(tester, x: false, y: false);
          final gesture = await tester.startGesture(
            _componentPoint(tester, harness.document),
          );
          await gesture.moveBy(const Offset(32, 32) + sample.residual);
          await tester.pump();
          _expectRect(
            _component(harness.document).rect,
            center.copyWith(
              x: center.x + (sample.x ? 0 : sample.residual.dx / scale),
              y: center.y + (sample.y ? 0 : sample.residual.dy / scale),
            ),
          );
          expect(harness.starts, 1);
          expect(harness.moves, isNotEmpty);
          _expectGuides(tester, x: sample.x, y: sample.y);
          await gesture.up();
          await tester.pump();
          _expectGuides(tester, x: false, y: false);
          expect(harness.ends, 1);
          await _close(tester);
        },
      );
    }
  }

  for (final scale in [0.5, 2.0]) {
    testWidgets(
      'small updates escape snap without losing raw travel at $scale x',
      (tester) async {
        _viewport(tester);
        const profile = MakerDeviceProfiles.band10;
        final center = _centered(profile);
        final harness = _CanvasHarness(
          _project(profile, _approach(profile, scale)),
        );
        await harness.pump(tester, scale: scale);
        final gesture = await tester.startGesture(
          _componentPoint(tester, harness.document),
        );
        await gesture.moveBy(const Offset(34, 34));
        await tester.pump();
        _expectRect(_component(harness.document).rect, center);
        final movesAtCenter = harness.moves.length;
        for (var i = 0; i < 3; i++) {
          await gesture.moveBy(const Offset(1, 0));
          await tester.pump();
          _expectRect(_component(harness.document).rect, center);
          _expectGuides(tester, x: true, y: true);
        }
        expect(harness.moves.length, movesAtCenter, reason: '吸附内的未变化位置无需发送假位移');
        await gesture.moveBy(const Offset(1, 0));
        await tester.pump();
        _expectRect(
          _component(harness.document).rect,
          center.copyWith(x: center.x + 6 / scale),
        );
        _expectGuides(tester, x: false, y: true);
        await gesture.moveBy(const Offset(1, 0));
        await tester.pump();
        _expectRect(
          _component(harness.document).rect,
          center.copyWith(x: center.x + 7 / scale),
        );
        await gesture.moveBy(const Offset(-3, 0));
        await tester.pump();
        _expectRect(_component(harness.document).rect, center);
        _expectGuides(tester, x: true, y: true);
        await gesture.up();
        await tester.pump();
        _expectGuides(tester, x: false, y: false);
        await _close(tester);
      },
    );
  }

  for (final farEdge in [false, true]) {
    testWidgets(
      'clamp at ${farEdge ? 'right/bottom' : 'left/top'} reverses immediately',
      (tester) async {
        _viewport(tester);
        const profile = MakerDeviceProfiles.band8Pro;
        const scale = 0.5;
        final center = _centered(profile);
        final maxX = profile.width - center.width;
        final maxY = profile.height - center.height;
        final initial = center.copyWith(
          x: farEdge ? maxX - 30 : 30,
          y: farEdge ? maxY - 30 : 30,
        );
        final harness = _CanvasHarness(_project(profile, initial));
        await harness.pump(tester, scale: scale);
        final gesture = await tester.startGesture(
          _componentPoint(tester, harness.document),
        );
        await gesture.moveBy(
          Offset(farEdge ? 120 : -120, farEdge ? 120 : -120),
        );
        await tester.pump();
        _expectRect(
          _component(harness.document).rect,
          initial.copyWith(x: farEdge ? maxX : 0, y: farEdge ? maxY : 0),
        );
        _expectGuides(tester, x: false, y: false);
        await gesture.moveBy(Offset(farEdge ? -1 : 1, farEdge ? -1 : 1));
        await tester.pump();
        _expectRect(
          _component(harness.document).rect,
          initial.copyWith(
            x: farEdge ? maxX - 2 : 2,
            y: farEdge ? maxY - 2 : 2,
          ),
        );
        await gesture.up();
        await tester.pump();
        await _close(tester);
      },
    );
  }

  for (final oversizedX in [true, false]) {
    testWidgets(
      'oversized ${oversizedX ? 'x' : 'y'} axis does not prevent other axis snapping',
      (tester) async {
        _viewport(tester);
        const profile = MakerDeviceProfiles.band8Pro;
        final center = _centered(profile);
        final initial = oversizedX
            ? center.copyWith(
                x: 0,
                width: (profile.width + 4).toDouble(),
                y: center.y - 32,
              )
            : center.copyWith(
                y: 0,
                height: (profile.height + 4).toDouble(),
                x: center.x - 32,
              );
        final harness = _CanvasHarness(_project(profile, initial));
        await harness.pump(tester, scale: 1);
        final bounds = _canvasBounds(tester);
        final point = oversizedX
            ? Offset(
                bounds.center.dx,
                bounds.top + initial.y + initial.height / 2,
              )
            : Offset(
                bounds.left + initial.x + initial.width / 2,
                bounds.center.dy,
              );
        final gesture = await tester.startGesture(point);
        await gesture.moveBy(
          oversizedX ? const Offset(25, 34) : const Offset(34, 25),
        );
        await tester.pump();
        _expectRect(
          _component(harness.document).rect,
          initial.copyWith(
            x: oversizedX ? 0 : center.x,
            y: oversizedX ? center.y : 0,
          ),
        );
        _expectGuides(tester, x: !oversizedX, y: oversizedX);
        await gesture.up();
        await tester.pump();
        _expectGuides(tester, x: false, y: false);
        await _close(tester);
      },
    );
  }

  for (final cancel in [false, true]) {
    testWidgets(
      '${cancel ? 'cancel' : 'end'} clears guides and raw position before next gesture',
      (tester) async {
        _viewport(tester);
        const profile = MakerDeviceProfiles.band8Pro;
        final center = _centered(profile);
        final harness = _CanvasHarness(
          _project(profile, _approach(profile, 1)),
        );
        await harness.pump(tester, scale: 1);
        final first = await tester.startGesture(
          _componentPoint(tester, harness.document),
        );
        await first.moveBy(const Offset(34, 34));
        await tester.pump();
        _expectRect(_component(harness.document).rect, center);
        _expectGuides(tester, x: true, y: true);
        if (cancel) {
          await first.cancel();
        } else {
          await first.up();
        }
        await tester.pump();
        _expectGuides(tester, x: false, y: false);
        final next = await tester.startGesture(
          _componentPoint(tester, harness.document),
        );
        await next.moveBy(const Offset(26, 0));
        await tester.pump();
        _expectRect(
          _component(harness.document).rect,
          center.copyWith(x: center.x + 26),
        );
        _expectGuides(tester, x: false, y: true);
        await next.up();
        await tester.pump();
        _expectGuides(tester, x: false, y: false);
        expect(harness.starts, 2);
        expect(harness.ends, 2);
        await _close(tester);
      },
    );
  }

  for (final blocked in ['locked', 'background', 'hidden']) {
    testWidgets('$blocked component cannot move or show guides', (
      tester,
    ) async {
      _viewport(tester);
      const profile = MakerDeviceProfiles.band8Pro;
      final initial = _approach(profile, 1);
      final harness = _CanvasHarness(
        _project(
          profile,
          initial,
          locked: blocked == 'locked',
          visible: blocked != 'hidden',
          type: blocked == 'background'
              ? MakerComponentType.background
              : MakerComponentType.text,
        ),
      );
      await harness.pump(tester, scale: 1);
      final before = harness.document.toJson();
      final gesture = await tester.startGesture(
        _componentPoint(tester, harness.document),
      );
      await gesture.moveBy(const Offset(34, 34));
      await tester.pump();
      _expectGuides(tester, x: false, y: false);
      expect(harness.moves, isEmpty);
      expect(harness.starts, 0);
      expect(harness.document.toJson(), before);
      await gesture.up();
      await tester.pump();
      _expectGuides(tester, x: false, y: false);
      await _close(tester);
    });
  }

  testWidgets('static selection and real down/up do not snap or show guides', (
    tester,
  ) async {
    _viewport(tester);
    const profile = MakerDeviceProfiles.band8Pro;
    final initial = _centered(profile).copyWith(x: _centered(profile).x + 2);
    final harness = _CanvasHarness(_project(profile, initial));
    await harness.pump(tester, scale: 1);
    _expectGuides(tester, x: false, y: false);
    final gesture = await tester.startGesture(
      _componentPoint(tester, harness.document),
    );
    await tester.pump();
    _expectGuides(tester, x: false, y: false);
    await gesture.up();
    await tester.pump();
    _expectRect(_component(harness.document).rect, initial);
    _expectGuides(tester, x: false, y: false);
    expect(harness.moves, isEmpty);
    expect(harness.starts, 0);
    await _close(tester);
  });

  testWidgets('read-only Canvas ignores real drag without guides or mutation', (
    tester,
  ) async {
    _viewport(tester);
    const profile = MakerDeviceProfiles.band8Pro;
    final harness = _CanvasHarness(_project(profile, _approach(profile, 1)));
    await harness.pump(tester, scale: 1, interactive: false);
    final before = harness.document.toJson();
    final gesture = await tester.startGesture(
      _componentPoint(tester, harness.document),
    );
    await gesture.moveBy(const Offset(34, 34));
    await tester.pump();
    _expectGuides(tester, x: false, y: false);
    await gesture.cancel();
    await tester.pump();
    expect(harness.document.toJson(), before);
    expect(harness.moves, isEmpty);
    expect(harness.starts, 0);
    expect(harness.ends, 0);
    await _close(tester);
  });

  testWidgets('Editor multi-update snapped drag is one undo and precise redo', (
    tester,
  ) async {
    _viewport(tester, const Size(800, 1200));
    const profile = MakerDeviceProfiles.band8Pro;
    final center = _centered(profile);
    final initial = center.copyWith(x: center.x - 45.25, y: center.y - 43.75);
    final repository = _MemoryRepository();
    final project = _project(profile, initial);
    await _editor(tester, project, repository);
    expect(_canUndo(tester), isFalse);
    final scale = _canvasBounds(tester).width / profile.width;
    final gesture = await tester.startGesture(
      _componentPoint(tester, _editorDocument(tester)),
    );
    await gesture.moveBy(Offset(25 * scale, 24 * scale));
    await tester.pump();
    await gesture.moveBy(Offset(22.25 * scale, 21.75 * scale));
    await tester.pump();
    _expectRect(_component(_editorDocument(tester)).rect, center);
    _expectGuides(tester, x: true, y: true);
    for (var i = 0; i < 8; i++) {
      await gesture.moveBy(Offset(scale, 0));
      await tester.pump();
    }
    final expected = center.copyWith(x: center.x + 10);
    _expectRect(_component(_editorDocument(tester)).rect, expected);
    await gesture.up();
    await tester.pump();
    _expectGuides(tester, x: false, y: false);
    expect(_canUndo(tester), isTrue);
    expect(_canRedo(tester), isFalse);
    await tester.tap(find.byTooltip('撤销'));
    await tester.pump();
    _expectRect(_component(_editorDocument(tester)).rect, initial);
    expect(_canUndo(tester), isFalse, reason: '一次手势的多次 update 只占一个撤销步骤');
    expect(_canRedo(tester), isTrue);
    await tester.tap(find.byTooltip('重做'));
    await tester.pump();
    _expectRect(_component(_editorDocument(tester)).rect, expected);
    expect(_canUndo(tester), isTrue);
    expect(_canRedo(tester), isFalse);
    expect(repository.assetReads, 0);
    await _close(tester);
  });

  testWidgets(
    'Editor stationary down/up leaves history empty; preview drag is read-only',
    (tester) async {
      _viewport(tester, const Size(800, 1200));
      const profile = MakerDeviceProfiles.band8Pro;
      final initial = _centered(profile)
          .copyWith(x: _centered(profile).x + 2.25);
      final project = _project(profile, initial);
      final repository = _MemoryRepository();
      await _editor(tester, project, repository);
      final down = await tester.startGesture(
        _componentPoint(tester, _editorDocument(tester)),
      );
      await tester.pump();
      _expectGuides(tester, x: false, y: false);
      await down.up();
      await tester.pump();
      _expectRect(_component(_editorDocument(tester)).rect, initial);
      expect(_canUndo(tester), isFalse);
      expect(_canRedo(tester), isFalse);
      await tester.tap(find.text('预览'));
      await tester.pumpAndSettle();
      expect(find.text('模拟预览'), findsOneWidget);
      final preview = tester.widget<MakerCanvas>(find.byType(MakerCanvas));
      expect(preview.onMove, isNull);
      final gesture = await tester.startGesture(
        _componentPoint(tester, preview.document),
      );
      await gesture.moveBy(const Offset(34, 34));
      await tester.pump();
      _expectGuides(tester, x: false, y: false);
      await gesture.up();
      await tester.pump();
      _expectRect(
        _component(
          tester.widget<MakerCanvas>(find.byType(MakerCanvas)).document,
        ).rect,
        initial,
      );
      Navigator.of(tester.element(find.text('模拟预览'))).pop();
      await tester.pumpAndSettle();
      _expectRect(_component(_editorDocument(tester)).rect, initial);
      expect(_canUndo(tester), isFalse);
      expect(repository.saved, isEmpty);
      expect(repository.assetReads, 0);
      await _close(tester);
    },
  );

  testWidgets(
    'active guides cannot enter actual PNG or compiled BIN bytes/pixels',
    (tester) async {
      _viewport(tester);
      const profile = MakerDeviceProfiles.band8Pro;
      final center = _centered(profile);
      final harness = _CanvasHarness(
        _project(profile, _approach(profile, 1), exportable: true),
      );
      final clean = harness.document.updateComponent(
        _component(harness.document).copyWith(rect: center),
      );
      final expected = (await tester.runAsync(() => _exports(clean)))!;
      await harness.pump(tester, scale: 1);
      final gesture = await tester.startGesture(
        _componentPoint(tester, harness.document),
      );
      await gesture.moveBy(const Offset(34, 34));
      await tester.pump();
      _expectRect(_component(harness.document).rect, center);
      _expectGuides(tester, x: true, y: true);
      await _writeEvidence(tester, harness.captureKey, 'active-guides.png');
      final active = (await tester.runAsync(() => _exports(harness.document)))!;
      expect(active.png, orderedEquals(expected.png));
      expect(active.bin, orderedEquals(expected.bin));
      final pngPixels = (await tester.runAsync(
        () => _pngGuidePixels(active.png),
      ))!;
      final cleanPngPixels = (await tester.runAsync(
        () => _pngGuidePixels(expected.png),
      ))!;
      final cleanBinPixels = _guidePixels(
        expected.binPreview,
        expected.width,
        expected.height,
      );
      expect(
        pngPixels,
        cleanPngPixels,
        reason: 'PNG 中参考线位置的像素应与没有显示参考线的实际输出一致',
      );
      expect(
        _guidePixels(active.binPreview, active.width, active.height),
        cleanBinPixels,
        reason: '解码 BIN 预览中的参考线位置应与干净输出一致',
      );
      await gesture.up();
      await tester.pump();
      _expectGuides(tester, x: false, y: false);
      await _writeEvidence(tester, harness.captureKey, 'released.png');
      final ended = (await tester.runAsync(() => _exports(harness.document)))!;
      expect(ended.png, orderedEquals(active.png));
      expect(ended.bin, orderedEquals(active.bin));
      await _close(tester);
    },
  );
}
