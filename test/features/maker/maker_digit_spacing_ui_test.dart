import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oronbox/src/app/app_localizations_delegates.dart';
import 'package:oronbox/src/app/generated/app_localizations.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_canvas.dart';
import 'package:oronbox/src/features/maker/presentation/maker_editor_page.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';

const _a = 'digit-spacing-a';
const _b = 'digit-spacing-b';
const _spacingKey = ValueKey('maker-digit-spacing');
const _resetKey = ValueKey('maker-digit-spacing-reset');
const _letterKey = ValueKey('maker-letter-spacing');
const _letterResetKey = ValueKey('maker-letter-spacing-reset');
const _profile = MakerDeviceProfiles.band8Pro;

// These fixtures intentionally omit background/assets. They verify editor
// wiring, gestures and persistence, not successful native-scene rendering.
WatchfaceProject _project({
  MakerComponentType aType = MakerComponentType.time,
  MakerComponentType bType = MakerComponentType.seconds,
  bool aLocked = false,
  int spacing = 0,
  double bLetterSpacing = 0,
}) {
  final base = WatchfaceProject.create(
    profile: _profile,
    id: 'digit-spacing-ui',
    name: '动态数字间距',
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
          digitSpacing: spacing,
          alignment: 'left',
        ),
      ),
      MakerComponent(
        id: _b,
        type: bType,
        layer: 2,
        text: bType == MakerComponentType.text ? 'B TEXT' : '',
        rect: const MakerRect(x: 24, y: 300, width: 280, height: 60),
        style: MakerStyle(
          fontSize: 18,
          letterSpacing: bLetterSpacing,
          alignment: 'left',
        ),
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
  ) async => throw StateError('无资源数字间距测试不应读取照片');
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

int _spacing(WidgetTester tester, [String id = _a]) =>
    _component(_document(tester), id).style.digitSpacing;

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

void _expectCaption(int value) =>
    expect(find.text('数字间距 $value 像素'), findsOneWidget);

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

Future<TestGesture> _dragToMax(
  WidgetTester tester, {
  Key key = _spacingKey,
}) async {
  final finder = find.byKey(key);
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
  WatchfaceProject expected, {
  double value = 7,
}) async {
  final canUndo = _undoEnabled(tester);
  final canRedo = _redoEnabled(tester);
  oldSlider.onChangeStart!(value);
  await tester.pump();
  _expectDocument(tester, expected);
  oldSlider.onChanged!(value);
  await tester.pump();
  _expectDocument(tester, expected);
  oldSlider.onChangeEnd!(value);
  await tester.pump();
  _expectDocument(tester, expected);
  expect(_undoEnabled(tester), canUndo);
  expect(_redoEnabled(tester), canRedo);
}

Future<TestGesture> _dragAtZero(WidgetTester tester) async {
  final finder = find.byKey(_spacingKey);
  await tester.ensureVisible(finder);
  await tester.pump();
  expect(finder.hitTestable(), findsOneWidget);
  final bounds = tester.getRect(finder);
  final drag = await tester.startGesture(
    Offset(bounds.left + 1, bounds.center.dy),
    pointer: 1,
  );
  // Win the real drag arena while remaining clamped at zero.
  await drag.moveBy(const Offset(-80, 0));
  await tester.pump();
  expect(tester.widget<Slider>(finder).value, 0);
  return drag;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);

  for (final type in [
    MakerComponentType.time,
    MakerComponentType.seconds,
    MakerComponentType.date,
    MakerComponentType.battery,
    MakerComponentType.steps,
  ]) {
    testWidgets('${type.name} 仅显示整数数字间距控件，默认零且未选中时隐藏', (tester) async {
      final initial = _project(aType: type);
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
      final slider = tester.widget<Slider>(find.byKey(_spacingKey));
      expect(slider.min, 0);
      expect(slider.max, 64);
      expect(slider.divisions, 64);
      expect(slider.value, 0);
      expect(slider.label, '0');
      expect(slider.onChanged, isNotNull);
      expect(slider.onChangeStart, isNotNull);
      expect(slider.onChangeEnd, isNotNull);
      expect(find.byKey(_letterKey), findsNothing);
      expect(find.byKey(_letterResetKey), findsNothing);
      expect(find.text('重置数字间距'), findsOneWidget);
      expect(
        tester.widget<TextButton>(find.byKey(_resetKey)).onPressed,
        isNull,
      );
      _expectCaption(0);
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      expect(repository.saved, isEmpty);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }

  testWidgets('静态文字保留半像素字距，图片背景与锁定数字不显示数字间距', (tester) async {
    for (final fixture in [
      (type: MakerComponentType.text, locked: false, spacing: 0),
      (type: MakerComponentType.image, locked: false, spacing: 0),
      (type: MakerComponentType.background, locked: false, spacing: 0),
      (type: MakerComponentType.time, locked: true, spacing: 9),
    ]) {
      final initial = _project(
        aType: fixture.type,
        aLocked: fixture.locked,
        spacing: fixture.spacing,
      );
      await _openEditor(tester, initial, _MemoryRepository());
      await _selectStyle(tester, _a);
      expect(find.byKey(_spacingKey), findsNothing);
      expect(find.byKey(_resetKey), findsNothing);
      expect(find.textContaining(RegExp(r'数字间距.*像素')), findsNothing);
      if (fixture.type == MakerComponentType.text) {
        final slider = tester.widget<Slider>(find.byKey(_letterKey));
        expect(slider.min, 0);
        expect(slider.max, 64);
        expect(slider.divisions, 128);
        expect(slider.value, 0);
        expect(find.text('字距 0.0 像素'), findsOneWidget);
        expect(find.text('重置字距'), findsOneWidget);
      } else {
        expect(find.byKey(_letterKey), findsNothing);
      }
      if (fixture.locked) {
        expect(find.text('组件已锁定，请先在「图层」解锁。'), findsOneWidget);
        expect(_spacing(tester), 9);
      }
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      expect(tester.takeException(), isNull);
      await _close(tester);
    }
  });

  testWidgets('数字间距真实拖动以一像素步进更新文档，一次撤销且释放800ms后保存', (tester) async {
    final initial = _project();
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    final drag = await _dragToMax(tester);
    final finder = find.byKey(_spacingKey);
    final bounds = tester.getRect(finder);
    await drag.moveTo(bounds.center);
    await tester.pump();
    final middle = _spacing(tester);
    expect(middle, inExclusiveRange(0, 64));
    var next = middle;
    for (var pixel = 1; pixel <= 32 && next == middle; pixel++) {
      await drag.moveTo(Offset(bounds.center.dx + pixel, bounds.center.dy));
      await tester.pump();
      final slider = tester.widget<Slider>(finder);
      expect(slider.value, slider.value.roundToDouble());
      expect(slider.value, _spacing(tester).toDouble());
      next = _spacing(tester);
    }
    expect(next, middle + 1, reason: '真实手势必须能到达相邻的整数档位');
    _expectCaption(next);
    await drag.moveTo(Offset(bounds.right + 80, bounds.center.dy));
    await tester.pump();
    final changed = _document(tester);
    expect(_spacing(tester), 64);
    _expectCaption(64);
    final painter =
        tester.widget<CustomPaint>(_paint()).painter! as MakerCanvasPainter;
    expect(_content(painter.document), _content(changed));
    expect(_component(changed, _b).toJson(), _component(initial, _b).toJson());
    await tester.pump(const Duration(milliseconds: 900));
    expect(repository.saved, isEmpty, reason: '按住滑块时不能保存未提交事务');
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 799));
    expect(repository.saved, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    expect(_content(repository.saved.single), _content(changed));
    await _tap(tester, find.byTooltip('撤销'));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    expect(_redoEnabled(tester), isTrue);
    await _tap(tester, find.byTooltip('重做'));
    _expectDocument(tester, changed);
    expect(_redoEnabled(tester), isFalse);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('重置数字间距只改目标样式并可独立撤销重做', (tester) async {
    final initial = _project(spacing: 13);
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    _expectCaption(13);
    await _tap(tester, find.byKey(_resetKey));
    final expected = initial.updateComponent(
      _component(initial, _a).copyWith(
        style: _component(initial, _a).style.copyWith(digitSpacing: 0),
      ),
    );
    _expectDocument(tester, expected);
    _expectCaption(0);
    expect(tester.widget<TextButton>(find.byKey(_resetKey)).onPressed, isNull);
    await _tap(tester, find.byTooltip('撤销'));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    expect(_redoEnabled(tester), isTrue);
    await _tap(tester, find.byTooltip('重做'));
    _expectDocument(tester, expected);
    expect(_redoEnabled(tester), isFalse);
    await tester.pump(const Duration(milliseconds: 799));
    expect(repository.saved, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    expect(_content(repository.saved.single), _content(expected));
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('零变化数字间距拖动不制造历史，并恢复此前被暂停的自动保存', (tester) async {
    final initial = _project();
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    await _tap(tester, find.byTooltip('粗体'));
    final dirty = _document(tester);
    expect(_component(dirty, _a).style.bold, isTrue);
    expect(_spacing(tester), 0);
    expect(repository.saved, isEmpty);
    final drag = await _dragAtZero(tester);
    await tester.pump(const Duration(milliseconds: 900));
    _expectDocument(tester, dirty);
    expect(repository.saved, isEmpty);
    await drag.up();
    await tester.pump();
    _expectDocument(tester, dirty);
    await tester.pump(const Duration(milliseconds: 799));
    expect(repository.saved, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    expect(_content(repository.saved.single), _content(dirty));
    await _tap(tester, find.byTooltip('撤销'));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse, reason: '零变化拖动不能插入第二个历史步骤');
    await _tap(tester, find.byTooltip('重做'));
    _expectDocument(tester, dirty);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('数字A切选静态B再回A使旧回调失效，两种间距事务互不串改', (tester) async {
    final initial = _project(
      bType: MakerComponentType.text,
      bLetterSpacing: 4.5,
    );
    await _openEditor(tester, initial, _MemoryRepository());
    await _selectStyle(tester, _a);
    final oldDigit = tester.widget<Slider>(find.byKey(_spacingKey));
    final dragA = await _dragToMax(tester);
    final onlyA = _document(tester);
    await _selectOnCanvas(tester, _b);
    expect(find.byKey(_spacingKey), findsNothing);
    expect(tester.widget<Slider>(find.byKey(_letterKey)).value, 4.5);
    await _lateCallbacks(tester, oldDigit, onlyA);
    await dragA.up();
    await tester.pump();
    await _selectOnCanvas(tester, _a);
    await _lateCallbacks(tester, oldDigit, onlyA);
    await _selectOnCanvas(tester, _b);
    final oldLetter = tester.widget<Slider>(find.byKey(_letterKey));
    final dragB = await _dragToMax(tester, key: _letterKey);
    final both = _document(tester);
    expect(_component(both, _b).style.letterSpacing, 64);
    expect(_component(both, _b).style.digitSpacing, 0);
    expect(_component(both, _a).style.letterSpacing, 0);
    await _lateCallbacks(tester, oldDigit, both);
    await dragB.up();
    await tester.pump();
    await _selectOnCanvas(tester, _a);
    await _lateCallbacks(tester, oldLetter, both, value: 7.5);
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

  for (final action in ['lock', 'delete', 'undo']) {
    testWidgets('数字间距拖动期间$action 后旧回调与旧指针不能追加历史', (tester) async {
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
          await _tap(tester, find.text('样式'));
          expect(find.byKey(_spacingKey), findsNothing);
          expect(find.byKey(_resetKey), findsNothing);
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
        await _tap(tester, find.byTooltip('撤销'));
        _expectDocument(tester, spaced);
        // Undo restores the original id/unlocked target, so id checks alone
        // cannot protect this state from the captured old closure.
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

  testWidgets('切换面板提交数字间距并拒绝旧回调，画布pan起始切选仍能继续移动', (tester) async {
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

    final bounds = tester.getRect(_paint());
    final originalB = _component(spaced, _b).rect;
    final scale = bounds.width / _profile.width;
    final point =
        bounds.topLeft +
        Offset(
              originalB.x + originalB.width / 2,
              originalB.y + originalB.height / 2,
            ) *
            scale;
    final pan = await tester.startGesture(point, pointer: 2);
    await pan.moveBy(Offset(24 * scale, 0));
    await tester.pump();
    expect(_canvas(tester).selectedId, _b);
    await pan.moveBy(Offset(0, 36 * scale));
    await tester.pump();
    final moved = _document(tester);
    expect(_component(moved, _b).rect.y, greaterThan(originalB.y));
    expect(_component(moved, _a).toJson(), _component(spaced, _a).toJson());
    await pan.up();
    await tester.pump();
    await _lateCallbacks(tester, oldSlider, moved);
    await _tap(tester, find.byTooltip('撤销'));
    _expectDocument(tester, spaced);
    await _tap(tester, find.byTooltip('撤销'));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('按住数字间距进入预览固定忙时快照，返回后提交一次并恢复保存', (tester) async {
    final initial = _project();
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    final oldSlider = tester.widget<Slider>(find.byKey(_spacingKey));
    final drag = await _dragToMax(tester);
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
      reason: '旧指针释放之前必须确实进入busy状态',
    );
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.undo, skipOffstage: false),
          )
          .onPressed,
      isNull,
    );
    oldSlider.onChangeStart!(7);
    oldSlider.onChanged!(7);
    await tester.pump();
    expectSnapshots();
    oldSlider.onChangeEnd!(7);
    await tester.pump();
    expectSnapshots();
    await drag.moveBy(const Offset(-80, 0));
    await tester.pump();
    expectSnapshots();
    await drag.up();
    await tester.pump();
    expectSnapshots();
    await _tap(tester, find.byType(BackButton));
    // Observe both route removal and completion of the editor's awaited push.
    for (
      var frame = 0;
      frame < 40 &&
          (find.text('模拟预览').evaluate().isNotEmpty ||
              find.byType(LinearProgressIndicator).evaluate().isNotEmpty);
      frame++
    ) {
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(find.text('模拟预览'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    _expectDocument(tester, snapshot);
    await _lateCallbacks(tester, oldSlider, snapshot);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    expect(_content(repository.saved.single), _content(snapshot));
    await _tap(tester, find.byTooltip('撤销'));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    expect(_redoEnabled(tester), isTrue);
    await _lateCallbacks(tester, oldSlider, initial);
    await _tap(tester, find.byTooltip('重做'));
    _expectDocument(tester, snapshot);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('数字间距800ms自动保存真实JSON，独立仓库加载并重开编辑器保留整数值', (tester) async {
    final root = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('maker-digit-spacing-ui-'),
    ))!;
    addTearDown(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
    final initial = _project();
    // Construct inside runAsync: _DiskRepository captures this real I/O Zone.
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
      return (project: loaded, manifest: manifest, repository: freshRepository);
    }))!;
    expect(_content(disk.project), _content(changed));
    final components = disk.manifest['components'] as List<dynamic>;
    final savedA = components.cast<Map<String, dynamic>>().singleWhere(
      (component) => component['id'] == _a,
    );
    final savedStyle = savedA['style'] as Map<String, dynamic>;
    expect(savedStyle['digitSpacing'], 64);
    expect(savedStyle['digitSpacing'], isA<int>());
    expect(savedStyle['letterSpacing'], 0);
    expect(
      _component(disk.project, _b).toJson(),
      _component(initial, _b).toJson(),
    );
    await _close(tester);
    await _openEditor(tester, disk.project, disk.repository);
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
