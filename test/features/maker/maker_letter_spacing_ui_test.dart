import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oronbox/src/app/app_localizations_delegates.dart';
import 'package:oronbox/src/app/generated/app_localizations.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_canvas.dart';
import 'package:oronbox/src/features/maker/presentation/maker_editor_page.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';

const _a = 'spacing-a';
const _b = 'spacing-b';
const _spacingKey = ValueKey('maker-letter-spacing');
const _resetKey = ValueKey('maker-letter-spacing-reset');
const _profile = MakerDeviceProfiles.band8Pro;

// The default fixture omits background/assets so native-scene validation needs
// no image codecs. Type-visibility cases replace A with each other type.
WatchfaceProject _project({
  MakerComponentType aType = MakerComponentType.text,
  bool aLocked = false,
  double spacing = 0,
}) {
  final base = WatchfaceProject.create(
    profile: _profile,
    id: 'letter-spacing-ui',
    name: '静态文字字距',
    template: MakerTemplate.blank,
    now: DateTime.utc(2026, 12, 2),
  );
  return base.copyWith(
    components: [
      MakerComponent(
        id: _a,
        type: aType,
        layer: 1,
        locked: aLocked,
        text: aType == MakerComponentType.text ? 'ABCD' : '',
        rect: const MakerRect(x: 24, y: 100, width: 280, height: 60),
        style: MakerStyle(
          fontSize: 18,
          letterSpacing: spacing,
          alignment: 'left',
        ),
      ),
      const MakerComponent(
        id: _b,
        type: MakerComponentType.text,
        layer: 2,
        text: 'B TEXT',
        rect: MakerRect(x: 24, y: 300, width: 280, height: 60),
        style: MakerStyle(fontSize: 18, alignment: 'left'),
      ),
    ],
  );
}

class _MemoryRepository extends MakerProjectRepository {
  final saved = <WatchfaceProject>[];

  @override
  Future<void> save(WatchfaceProject project) async => saved.add(project);

  @override
  Future<Uint8List?> readAsset(
    WatchfaceProject project,
    String assetId,
  ) async => throw StateError('无资源字距测试不应读取照片');
}

// Track completion only; save/load/serialization and atomic file IO are real.
class _DiskRepository extends MakerProjectRepository {
  _DiskRepository(Directory root)
    : _ioZone = Zone.current,
      super(rootDirectory: root);

  // Capture runAsync's real zone. The 800ms trigger remains on the Widget
  // test clock, while real file completions must not wait on a paused fake zone.
  final Zone _ioZone;
  final writes = <Future<void>>[];

  @override
  Future<void> save(WatchfaceProject project) {
    final write = _ioZone.run(() => super.save(project));
    writes.add(write);
    return write;
  }
}

MakerCanvas _canvas(WidgetTester tester) =>
    tester.widget<MakerCanvas>(find.byType(MakerCanvas));

WatchfaceProject _document(WidgetTester tester) => _canvas(tester).document;

MakerComponent _component(WatchfaceProject project, String id) =>
    project.components.firstWhere((component) => component.id == id);

double _spacing(WidgetTester tester, [String id = _a]) =>
    _component(_document(tester), id).style.letterSpacing;

Map<String, Object?> _content(WatchfaceProject project) =>
    project.toJson()..remove('updatedAt');

void _expectDocument(WidgetTester tester, WatchfaceProject expected) =>
    expect(_content(_document(tester)), _content(expected));

Finder _paint() => find.byWidgetPredicate(
  (widget) => widget is CustomPaint && widget.painter is MakerCanvasPainter,
);

Finder _row(String id) => find.byKey(ValueKey('maker-layer-$id'));

Finder _rowAction(String id, String tooltip) =>
    find.descendant(of: _row(id), matching: find.byTooltip(tooltip));

bool _undoEnabled(WidgetTester tester) =>
    tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
        .onPressed !=
    null;

bool _redoEnabled(WidgetTester tester) =>
    tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.redo))
        .onPressed !=
    null;

void _expectCaption(double value) => expect(
  find.textContaining(
    RegExp(r'字距\s*' + RegExp.escape(value.toStringAsFixed(1)) + r'\s*像素'),
  ),
  findsOneWidget,
);

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pump();
  expect(target.hitTestable(), findsOneWidget);
  // Pointer 2 can activate a different real control while Slider pointer 1 is
  // still down. Only the deliberately stale Slider callbacks below are invoked.
  final tap = await tester.startGesture(tester.getCenter(target), pointer: 2);
  await tap.up();
  await tester.pump();
}

Future<void> _openEditor(
  WidgetTester tester,
  WatchfaceProject project,
  MakerProjectRepository repository, {
  Size viewport = const Size(800, 1200),
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = viewport;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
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

Future<void> _selectStyle(WidgetTester tester, String id) async {
  await _tap(tester, find.text('图层'));
  await _tap(tester, _row(id));
  expect(_canvas(tester).selectedId, id);
  await _tap(tester, find.text('样式'));
}

Future<void> _selectOnCanvas(WidgetTester tester, String id) async {
  final bounds = tester.getRect(_paint());
  final rect = _component(_document(tester), id).rect;
  final scale = bounds.width / _profile.width;
  final point =
      bounds.topLeft +
      Offset(rect.x + rect.width / 2, rect.y + rect.height / 2) * scale;
  final tap = await tester.startGesture(point, pointer: 2);
  await tap.up();
  await tester.pump();
  expect(_canvas(tester).selectedId, id);
}

Future<TestGesture> _dragToMax(WidgetTester tester) async {
  final finder = find.byKey(_spacingKey);
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pump();
  expect(finder.hitTestable(), findsOneWidget);
  final bounds = tester.getRect(finder);
  final gesture = await tester.startGesture(bounds.center, pointer: 1);
  await gesture.moveTo(Offset(bounds.right + 80, bounds.center.dy));
  await tester.pump();
  expect(tester.widget<Slider>(finder).value, 64);
  return gesture;
}

Future<void> _lateCallbacks(
  WidgetTester tester,
  Slider oldSlider,
  WatchfaceProject expected,
) async {
  final canUndo = _undoEnabled(tester);
  final canRedo = _redoEnabled(tester);
  oldSlider.onChanged!(7.5);
  await tester.pump();
  _expectDocument(tester, expected);
  oldSlider.onChangeEnd!(7.5);
  await tester.pump();
  _expectDocument(tester, expected);
  expect(_undoEnabled(tester), canUndo);
  expect(_redoEnabled(tester), canRedo);
}

Future<Uint8List> _canvasPixels(WidgetTester tester) async {
  final painter =
      tester.widget<CustomPaint>(_paint()).painter! as MakerCanvasPainter;
  // Rasterize the actual painter currently installed by MakerCanvas. This also
  // catches a preview wired to an old snapshot despite the Slider value changing.
  final bytes = await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    painter.paint(
      ui.Canvas(recorder),
      Size(_profile.width.toDouble(), _profile.height.toDouble()),
    );
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(_profile.width, _profile.height);
      try {
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        return Uint8List.fromList(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  });
  return bytes!;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);

  testWidgets('静态文字样式只出现一组半像素字距控件，默认值为零', (tester) async {
    final initial = _project();
    final repository = _MemoryRepository();
    await _openEditor(
      tester,
      initial,
      repository,
      viewport: const Size(360, 900),
    );
    expect(find.byKey(_spacingKey), findsNothing);
    await _tap(tester, find.text('样式'));
    expect(find.byKey(_spacingKey), findsNothing);
    await _selectStyle(tester, _a);
    expect(find.byKey(_spacingKey), findsOneWidget);
    expect(find.byKey(_resetKey), findsOneWidget);
    final slider = tester.widget<Slider>(find.byKey(_spacingKey));
    expect(slider.min, 0);
    expect(slider.max, 64);
    expect(slider.divisions, 128);
    expect(slider.value, 0);
    expect(slider.onChanged, isNotNull);
    expect(slider.onChangeStart, isNotNull);
    expect(slider.onChangeEnd, isNotNull);
    expect(tester.widget(find.byKey(_resetKey)), isA<TextButton>());
    _expectCaption(0);
    expect(_undoEnabled(tester), isFalse);
    _expectDocument(tester, initial);
    expect(repository.saved, isEmpty);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  for (final type in MakerComponentType.values.where(
    (type) => type != MakerComponentType.text,
  )) {
    testWidgets('${type.name} 样式不暴露字距且切选不会污染其他类型', (tester) async {
      final initial = _project(aType: type);
      await _openEditor(tester, initial, _MemoryRepository());
      await _selectStyle(tester, _a);
      expect(find.byKey(_spacingKey), findsNothing);
      expect(find.byKey(_resetKey), findsNothing);
      expect(find.textContaining(RegExp(r'字距.*像素')), findsNothing);
      _expectDocument(tester, initial);
      await _selectStyle(tester, _b);
      final drag = await _dragToMax(tester);
      await drag.up();
      await tester.pump();
      expect(_spacing(tester, _b), 64);
      expect(
        _component(_document(tester), _a).toJson(),
        _component(initial, _a).toJson(),
      );
      await _selectStyle(tester, _a);
      expect(find.byKey(_spacingKey), findsNothing);
      expect(find.byKey(_resetKey), findsNothing);
      expect(_spacing(tester), 0);
      await _tap(tester, find.byTooltip('撤销'));
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }

  testWidgets('锁定静态文字不暴露字距控件或改变既有字距', (tester) async {
    final initial = _project(aLocked: true, spacing: 4.5);
    await _openEditor(tester, initial, _MemoryRepository());
    await _selectStyle(tester, _a);
    expect(find.byKey(_spacingKey), findsNothing);
    expect(find.byKey(_resetKey), findsNothing);
    expect(find.text('组件已锁定，请先在「图层」解锁。'), findsOneWidget);
    expect(_spacing(tester), 4.5);
    expect(_undoEnabled(tester), isFalse);
    _expectDocument(tester, initial);
    await _close(tester);
  });

  for (final cancel in [false, true]) {
    testWidgets(
      '字距真实拖动即时更新画布，${cancel ? 'cancel' : 'release'} 仅提交一次并延迟800ms保存',
      (tester) async {
        final initial = _project();
        final repository = _MemoryRepository();
        await _openEditor(tester, initial, repository);
        await _selectStyle(tester, _a);
        final beforePixels = await _canvasPixels(tester);
        final drag = await _dragToMax(tester);
        final bounds = tester.getRect(find.byKey(_spacingKey));
        await drag.moveTo(Offset(bounds.center.dx, bounds.center.dy));
        await tester.pump();
        var middle = _spacing(tester);
        // Walk a few real pointer pixels from center until a half-pixel tick is
        // reached. This catches onChanged rounding to integers despite divisions.
        for (
          var pixel = 1;
          pixel <= 8 && middle == middle.roundToDouble();
          pixel++
        ) {
          await drag.moveTo(Offset(bounds.center.dx + pixel, bounds.center.dy));
          await tester.pump();
          middle = _spacing(tester);
        }
        expect(middle, inExclusiveRange(0, 64));
        expect(middle - middle.floorToDouble(), .5);
        expect(middle * 2, (middle * 2).roundToDouble());
        await drag.moveTo(Offset(bounds.right + 80, bounds.center.dy));
        await tester.pump();
        final changed = _document(tester);
        expect(_spacing(tester), 64);
        _expectCaption(64);
        expect(
          _component(changed, _b).toJson(),
          _component(initial, _b).toJson(),
        );
        final livePainter =
            tester.widget<CustomPaint>(_paint()).painter! as MakerCanvasPainter;
        expect(_content(livePainter.document), _content(changed));
        final changedPixels = await _canvasPixels(tester);
        expect(changedPixels, isNot(orderedEquals(beforePixels)));
        await tester.pump(const Duration(milliseconds: 900));
        expect(
          repository.saved,
          isEmpty,
          reason: '手指未结束的 pending transaction 不应提前自动保存',
        );
        if (cancel) {
          await drag.cancel();
        } else {
          await drag.up();
        }
        await tester.pump();
        _expectDocument(tester, changed);
        await tester.pump(const Duration(milliseconds: 799));
        expect(repository.saved, isEmpty);
        await tester.pump(const Duration(milliseconds: 1));
        await tester.pump();
        expect(repository.saved, hasLength(1));
        expect(_content(repository.saved.single), _content(changed));
        await _tap(tester, find.byTooltip('撤销'));
        _expectDocument(tester, initial);
        expect(
          _undoEnabled(tester),
          isFalse,
          reason: '拖动的多个 onChanged 只能留下一个撤销步骤',
        );
        expect(_redoEnabled(tester), isTrue);
        await _tap(tester, find.byTooltip('重做'));
        _expectDocument(tester, changed);
        expect(_redoEnabled(tester), isFalse);
        await tester.pump(const Duration(milliseconds: 800));
        await tester.pump();
        expect(repository.saved, hasLength(1), reason: '撤销后立即重做到已保存内容不应追加重复保存');
        expect(tester.takeException(), isNull);
        await _close(tester);
      },
    );
  }

  testWidgets('字距重置为零可独立撤销重做，未选中文字和其他样式不变', (tester) async {
    final initial = _project(spacing: 12.5);
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    _expectCaption(12.5);
    await _tap(tester, find.byKey(_resetKey));
    final reset = _document(tester);
    expect(_spacing(tester), 0);
    _expectCaption(0);
    final expected = initial.updateComponent(
      _component(initial, _a).copyWith(
        style: _component(initial, _a).style.copyWith(letterSpacing: 0),
      ),
    );
    _expectDocument(tester, expected);
    await _tap(tester, find.byTooltip('撤销'));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    expect(_redoEnabled(tester), isTrue);
    await _tap(tester, find.byTooltip('重做'));
    _expectDocument(tester, reset);
    expect(_redoEnabled(tester), isFalse);
    await tester.pump(const Duration(milliseconds: 799));
    expect(repository.saved, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    expect(_content(repository.saved.single), _content(reset));
    await _close(tester);
  });

  testWidgets('A拖动切选B后旧字距回调不能串改，回切A及B新事务也不复活旧回调', (tester) async {
    final initial = _project();
    await _openEditor(tester, initial, _MemoryRepository());
    await _selectStyle(tester, _a);
    final oldSlider = tester.widget<Slider>(find.byKey(_spacingKey));
    final dragA = await _dragToMax(tester);
    final onlyA = _document(tester);
    await _selectOnCanvas(tester, _b);
    await _lateCallbacks(tester, oldSlider, onlyA);
    await dragA.up();
    await tester.pump();
    _expectDocument(tester, onlyA);
    expect(_spacing(tester, _b), 0);
    await _selectOnCanvas(tester, _a);
    await _lateCallbacks(tester, oldSlider, onlyA);
    await _selectOnCanvas(tester, _b);
    final dragB = await _dragToMax(tester);
    final both = _document(tester);
    await _lateCallbacks(tester, oldSlider, both);
    await dragB.up();
    await tester.pump();
    await _tap(tester, find.byTooltip('撤销'));
    _expectDocument(tester, onlyA);
    await _tap(tester, find.byTooltip('撤销'));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    await _tap(tester, find.byTooltip('重做'));
    _expectDocument(tester, onlyA);
    await _tap(tester, find.byTooltip('重做'));
    _expectDocument(tester, both);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  for (final changed in [true, false]) {
    testWidgets('按住字距第二指预览，忙时释放后返回：${changed ? '提交一次并恢复自动保存' : '零变化不产生空历史'}', (
      tester,
    ) async {
      final initial = _project();
      final repository = _MemoryRepository();
      await _openEditor(tester, initial, repository);
      await _selectStyle(tester, _a);
      final oldSlider = tester.widget<Slider>(find.byKey(_spacingKey));
      final TestGesture drag;
      if (changed) {
        drag = await _dragToMax(tester);
      } else {
        final slider = find.byKey(_spacingKey);
        await tester.ensureVisible(slider);
        await tester.pump();
        final bounds = tester.getRect(slider);
        drag = await tester.startGesture(
          Offset(bounds.left + 1, bounds.center.dy),
          pointer: 1,
        );
        // Win the real drag arena while remaining clamped at the zero end.
        await drag.moveBy(const Offset(-80, 0));
        await tester.pump();
        expect(_spacing(tester), 0);
        _expectDocument(tester, initial);
      }
      final snapshot = _document(tester);
      await _tap(tester, find.text('预览'));
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('模拟预览'), findsOneWidget);
      final editorCanvas = find.byWidgetPredicate(
        (widget) => widget is MakerCanvas && widget.onSelect != null,
        skipOffstage: false,
      );
      final previewCanvas = find.byWidgetPredicate(
        (widget) => widget is MakerCanvas && widget.onSelect == null,
      );
      void expectSnapshots() {
        expect(editorCanvas, findsOneWidget);
        expect(previewCanvas, findsOneWidget);
        expect(
          _content(tester.widget<MakerCanvas>(editorCanvas).document),
          _content(snapshot),
        );
        expect(
          _content(tester.widget<MakerCanvas>(previewCanvas).document),
          _content(snapshot),
        );
      }

      expectSnapshots();
      expect(
        find.byType(LinearProgressIndicator, skipOffstage: false),
        findsOneWidget,
        reason: '释放旧指针前必须确实处于编辑器 busy 状态',
      );
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.undo, skipOffstage: false),
            )
            .onPressed,
        isNull,
      );
      oldSlider.onChanged!(7.5);
      await tester.pump();
      expectSnapshots();
      oldSlider.onChangeEnd!(7.5);
      await tester.pump();
      expectSnapshots();
      await drag.moveBy(const Offset(-80, 0));
      await tester.pump();
      expectSnapshots();
      await drag.up();
      await tester.pump();
      expectSnapshots();
      await _tap(tester, find.byType(BackButton));
      // Observe the route actually leaving; do not assume one large pump
      // starts and finishes the framework's asynchronous pop transition.
      for (
        var frame = 0;
        frame < 40 && find.text('模拟预览').evaluate().isNotEmpty;
        frame++
      ) {
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(find.text('模拟预览'), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      _expectDocument(tester, snapshot);
      await _lateCallbacks(tester, oldSlider, snapshot);
      expect(
        _component(_document(tester), _b).toJson(),
        _component(initial, _b).toJson(),
      );
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pump();
      if (changed) {
        expect(
          repository.saved,
          hasLength(1),
          reason: '进入预览结束 pending 后必须恢复被滑块暂停的自动保存',
        );
        expect(_content(repository.saved.single), _content(snapshot));
        await _tap(tester, find.byTooltip('撤销'));
        _expectDocument(tester, initial);
        expect(_undoEnabled(tester), isFalse);
        expect(_redoEnabled(tester), isTrue);
        await _lateCallbacks(tester, oldSlider, initial);
        await _tap(tester, find.byTooltip('重做'));
        _expectDocument(tester, snapshot);
        expect(_redoEnabled(tester), isFalse);
        await tester.pump(const Duration(milliseconds: 800));
        await tester.pump();
        expect(repository.saved, hasLength(1));
      } else {
        expect(repository.saved, isEmpty);
        expect(_undoEnabled(tester), isFalse);
        expect(_redoEnabled(tester), isFalse);
        _expectDocument(tester, initial);
      }
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }

  testWidgets('切换面板会结束字距事务，返回样式后旧回调不能复活或新增history', (tester) async {
    final initial = _project();
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    final oldSlider = tester.widget<Slider>(find.byKey(_spacingKey));
    final drag = await _dragToMax(tester);
    final spaced = _document(tester);
    await _tap(tester, find.text('添加'));
    expect(find.byKey(_spacingKey), findsNothing);
    await _lateCallbacks(tester, oldSlider, spaced);
    await drag.moveBy(const Offset(-80, 0));
    await tester.pump();
    _expectDocument(tester, spaced);
    await drag.up();
    await tester.pump();
    await _tap(tester, find.text('样式'));
    expect(tester.widget<Slider>(find.byKey(_spacingKey)).value, 64);
    await _lateCallbacks(tester, oldSlider, spaced);
    await tester.pump(const Duration(milliseconds: 799));
    expect(repository.saved, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    expect(_content(repository.saved.single), _content(spaced));
    await _tap(tester, find.byTooltip('撤销'));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    await _tap(tester, find.byTooltip('重做'));
    _expectDocument(tester, spaced);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  for (final action in ['lock', 'delete', 'undo']) {
    testWidgets('A字距拖动期间$action 后旧回调与旧指针均失效且不追加history', (tester) async {
      final initial = _project();
      await _openEditor(tester, initial, _MemoryRepository());
      await _selectStyle(tester, _a);
      final oldSlider = tester.widget<Slider>(find.byKey(_spacingKey));
      final drag = await _dragToMax(tester);
      final spaced = _document(tester);
      switch (action) {
        case 'lock':
          await _tap(tester, find.text('图层'));
          await _tap(tester, _rowAction(_a, '锁定组件'));
          expect(_component(_document(tester), _a).locked, isTrue);
          break;
        case 'delete':
          await _tap(tester, find.text('图层'));
          await _tap(tester, find.text('删除'));
          expect(_document(tester).components.any((c) => c.id == _a), isFalse);
          break;
        case 'undo':
          await _tap(tester, find.byTooltip('撤销'));
          _expectDocument(tester, initial);
          expect(_redoEnabled(tester), isTrue);
          break;
      }
      final interrupted = _document(tester);
      await _lateCallbacks(tester, oldSlider, interrupted);
      await drag.moveBy(const Offset(-80, 0));
      await tester.pump();
      _expectDocument(tester, interrupted);
      await drag.up();
      await tester.pump();
      _expectDocument(tester, interrupted);
      if (action != 'undo') {
        // Undo restores the same A id (and unlocks it for lock). The revision
        // guard must still reject the captured callback, not just check id/lock.
        await _tap(tester, find.byTooltip('撤销'));
        _expectDocument(tester, spaced);
        await _lateCallbacks(tester, oldSlider, spaced);
        await _tap(tester, find.byTooltip('撤销'));
        _expectDocument(tester, initial);
      }
      expect(_undoEnabled(tester), isFalse);
      expect(_redoEnabled(tester), isTrue);
      await _lateCallbacks(tester, oldSlider, initial);
      await _tap(tester, find.byTooltip('重做'));
      _expectDocument(tester, spaced);
      if (action != 'undo') {
        await _tap(tester, find.byTooltip('重做'));
        _expectDocument(tester, interrupted);
      }
      expect(_redoEnabled(tester), isFalse);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }

  testWidgets('字距800ms自动保存写入真实仓库，重新加载并重开编辑器保留值', (tester) async {
    final root = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('maker-letter-spacing-ui-'),
    ))!;
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    final initial = _project();
    final repository = (await tester.runAsync(() async {
      final value = _DiskRepository(root);
      await value.save(initial);
      return value;
    }))!;
    expect(repository.writes, hasLength(1));
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    final drag = await _dragToMax(tester);
    await drag.up();
    await tester.pump();
    final changed = _document(tester);
    await tester.pump(const Duration(milliseconds: 799));
    expect(repository.writes, hasLength(1));
    final before = (await tester.runAsync(() => repository.load(initial.id)))!;
    expect(_content(before), _content(initial));
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(repository.writes, hasLength(2));
    await tester.runAsync(
      () => Future.wait(repository.writes).timeout(const Duration(seconds: 15)),
    );
    await tester.pump();
    final disk = (await tester.runAsync(() async {
      final freshRepository = MakerProjectRepository(rootDirectory: root);
      final loaded = (await freshRepository.load(initial.id))!;
      final manifest = jsonDecode(
        await File('${root.path}/${initial.id}/project.json').readAsString(),
      ) as Map<String, dynamic>;
      return (project: loaded, manifest: manifest);
    }))!;
    expect(_content(disk.project), _content(changed));
    final components = disk.manifest['components'] as List<dynamic>;
    final savedA = components.cast<Map<String, dynamic>>().singleWhere(
      (component) => component['id'] == _a,
    );
    expect((savedA['style'] as Map<String, dynamic>)['letterSpacing'], 64);
    expect(
      _component(disk.project, _b).toJson(),
      _component(initial, _b).toJson(),
    );
    await _close(tester);
    await _openEditor(
      tester,
      disk.project,
      MakerProjectRepository(rootDirectory: root),
    );
    await _selectStyle(tester, _a);
    expect(tester.widget<Slider>(find.byKey(_spacingKey)).value, 64);
    expect(_spacing(tester), 64);
    _expectCaption(64);
    _expectDocument(tester, changed);
    expect(_undoEnabled(tester), isFalse);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });
}
