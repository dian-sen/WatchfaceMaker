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
import 'package:oronbox/src/features/maker/presentation/maker_editor_diagnostics.dart';
import 'package:oronbox/src/features/maker/presentation/maker_editor_page.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';

const _a = 'text-rotation-a';
const _b = 'text-rotation-b';
const _angles = [0, 90, 180, 270];
const _profile = MakerDeviceProfiles.band8Pro;
const _letterKey = ValueKey('maker-letter-spacing');
const _opacityKey = ValueKey('maker-component-opacity');
const _fontKey = ValueKey('maker-font-size');
const _widthKey = ValueKey('maker-width');
const _heightKey = ValueKey('maker-height');

WatchfaceProject _project({
  MakerComponentType type = MakerComponentType.text,
  bool locked = false,
  int rotation = 0,
  String alignment = 'left',
}) {
  final base = WatchfaceProject.create(
    profile: _profile,
    id: 'text-rotation-ui',
    name: '静态文字旋转',
    template: MakerTemplate.blank,
    now: DateTime.utc(2026, 12, 4),
  );
  return base.copyWith(
    components: [
      MakerComponent(
        id: _a,
        type: type,
        layer: 1,
        locked: locked,
        text: type == MakerComponentType.text ? 'ABCD' : '',
        rect: const MakerRect(x: 24, y: 100, width: 280, height: 60),
        style: MakerStyle(
          fontSize: 18,
          textRotation: rotation,
          alignment: alignment,
        ),
      ),
      const MakerComponent(
        id: _b,
        type: MakerComponentType.text,
        layer: 2,
        text: 'B TEXT',
        rect: MakerRect(x: 24, y: 300, width: 280, height: 60),
        style: MakerStyle(fontSize: 18, alignment: 'right'),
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
  ) async => throw StateError('无图片的文字旋转测试不应读取资源');
}

class _DeferredRepository extends _MemoryRepository {
  Completer<void>? saveGate;

  @override
  Future<void> save(WatchfaceProject project) async {
    saved.add(project);
    await saveGate?.future;
  }
}

class _DiskRepository extends MakerProjectRepository {
  _DiskRepository(Directory root)
    : _ioZone = Zone.current,
      super(rootDirectory: root);
  final Zone _ioZone;
  final writes = <Future<void>>[];

  @override
  Future<void> save(WatchfaceProject project) {
    final write = _ioZone.run(() => super.save(project));
    writes.add(write);
    return write;
  }
}

Finder _editorCanvas() => find.byWidgetPredicate(
  (widget) => widget is MakerCanvas && widget.onSelect != null,
  skipOffstage: false,
);

MakerCanvas _canvas(WidgetTester tester) =>
    tester.widget<MakerCanvas>(_editorCanvas());

WatchfaceProject _document(WidgetTester tester) => _canvas(tester).document;

MakerComponent _component(WatchfaceProject project, [String id = _a]) =>
    project.components.firstWhere((component) => component.id == id);

Map<String, Object?> _content(WatchfaceProject project) =>
    project.toJson()..remove('updatedAt');

void _expectDocument(WidgetTester tester, WatchfaceProject expected) =>
    expect(_content(_document(tester)), _content(expected));

WatchfaceProject _rotated(
  WatchfaceProject project,
  int angle, [
  String id = _a,
]) {
  final component = _component(project, id);
  return project.updateComponent(
    component.copyWith(style: component.style.copyWith(textRotation: angle)),
  );
}

Finder _chip(int angle, {bool skipOffstage = true}) => find.byKey(
  ValueKey('maker-text-rotation-$angle'),
  skipOffstage: skipOffstage,
);

ChoiceChip _choice(WidgetTester tester, int angle) =>
    tester.widget<ChoiceChip>(_chip(angle));

void _expectChoice(WidgetTester tester, int angle) {
  for (final candidate in _angles) {
    final chip = _choice(tester, candidate);
    expect(chip.label, isA<Text>());
    expect((chip.label as Text).data, '$candidate°');
    expect(chip.selected, candidate == angle);
  }
}

Finder _historyIcon(IconData icon, {bool skipOffstage = true}) =>
    find.widgetWithIcon(IconButton, icon, skipOffstage: skipOffstage);

bool _undoEnabled(WidgetTester tester) =>
    tester.widget<IconButton>(_historyIcon(Icons.undo)).onPressed != null;

bool _redoEnabled(WidgetTester tester) =>
    tester.widget<IconButton>(_historyIcon(Icons.redo)).onPressed != null;

Finder _row(String id) => find.byKey(ValueKey('maker-layer-$id'));

Finder _lockAction(String id) => find.descendant(
  of: _row(id),
  matching: find.widgetWithIcon(IconButton, Icons.lock_open),
);

Finder _paint() => find.byWidgetPredicate(
  (widget) => widget is CustomPaint && widget.painter is MakerCanvasPainter,
);

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pump();
  expect(target.hitTestable(), findsOneWidget);
  final tap = await tester.startGesture(tester.getCenter(target), pointer: 3);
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

Offset _canvasCenter(WidgetTester tester, String id) {
  final bounds = tester.getRect(_paint());
  final rect = _component(_document(tester), id).rect;
  final scale = bounds.width / _profile.width;
  return bounds.topLeft +
      Offset(rect.x + rect.width / 2, rect.y + rect.height / 2) * scale;
}

Future<void> _selectOnCanvas(WidgetTester tester, String id) async {
  final tap = await tester.startGesture(_canvasCenter(tester, id), pointer: 3);
  await tap.up();
  await tester.pump();
  expect(_canvas(tester).selectedId, id);
}

Future<TestGesture> _dragSlider(WidgetTester tester, Key key) async {
  final target = find.byKey(key);
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pump();
  expect(target.hitTestable(), findsOneWidget);
  final bounds = tester.getRect(target);
  final drag = await tester.startGesture(bounds.center, pointer: 1);
  await drag.moveTo(Offset(bounds.left - 80, bounds.center.dy));
  await tester.pump();
  return drag;
}

Future<void> _lateChoice(
  WidgetTester tester,
  ChoiceChip oldChip,
  WatchfaceProject expected,
) async {
  final undo = _undoEnabled(tester);
  final redo = _redoEnabled(tester);
  oldChip.onSelected!(true);
  oldChip.onSelected!(false);
  await tester.pump();
  _expectDocument(tester, expected);
  expect(_undoEnabled(tester), undo);
  expect(_redoEnabled(tester), redo);
}

Future<void> _lateSlider(
  WidgetTester tester,
  Slider oldSlider,
  WatchfaceProject expected,
) async {
  final undo = _undoEnabled(tester);
  final redo = _redoEnabled(tester);
  oldSlider.onChangeStart!(oldSlider.max);
  oldSlider.onChanged!(oldSlider.max);
  oldSlider.onChangeEnd!(oldSlider.max);
  await tester.pump();
  _expectDocument(tester, expected);
  expect(_undoEnabled(tester), undo);
  expect(_redoEnabled(tester), redo);
}

Future<void> _returnFromPreview(WidgetTester tester) async {
  await _tap(tester, find.byType(BackButton));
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
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 450));
}

Future<Directory> _diskRoot(WidgetTester tester) async {
  final root = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('maker-text-rotation-ui-'),
  ))!;
  addTearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });
  return root;
}

Future<_DiskRepository> _seedDisk(
  WidgetTester tester,
  Directory root,
  WatchfaceProject initial,
) async => (await tester.runAsync(() async {
  final repository = _DiskRepository(root);
  await repository.save(initial);
  return repository;
}))!;

Future<void> _waitWrites(
  WidgetTester tester,
  _DiskRepository repository,
) async {
  await tester.runAsync(
    () => Future.wait(repository.writes).timeout(const Duration(seconds: 15)),
  );
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);

  testWidgets('旋转仅供未锁定静态文字，默认0度且未选中、数字、图片和背景均隐藏', (tester) async {
    final fixtures = <Map<String, Object>>[
      {'type': MakerComponentType.text, 'locked': false},
      {'type': MakerComponentType.text, 'locked': true},
      {'type': MakerComponentType.time, 'locked': false},
      {'type': MakerComponentType.seconds, 'locked': false},
      {'type': MakerComponentType.date, 'locked': false},
      {'type': MakerComponentType.battery, 'locked': false},
      {'type': MakerComponentType.steps, 'locked': false},
      {'type': MakerComponentType.image, 'locked': false},
      {'type': MakerComponentType.background, 'locked': false},
    ];
    for (final fixture in fixtures) {
      final initial = _project(
        type: fixture['type']! as MakerComponentType,
        locked: fixture['locked']! as bool,
      );
      await _openEditor(
        tester,
        initial,
        _MemoryRepository(),
        viewport: const Size(360, 900),
      );
      await _tap(tester, find.text('样式'));
      for (final angle in _angles) {
        expect(_chip(angle), findsNothing);
      }
      await _selectStyle(tester, _a);
      final visible =
          initial.components.first.style.textRotation == 0 &&
          initial.components.first.type == MakerComponentType.text &&
          !initial.components.first.locked;
      if (visible) {
        _expectChoice(tester, 0);
        expect(find.text('文字旋转（顺时针）'), findsOneWidget);
      } else {
        for (final angle in _angles) {
          expect(_chip(angle), findsNothing);
        }
      }
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      expect(tester.takeException(), isNull);
      await _close(tester);
    }
  });

  testWidgets('真实Chip标签和ValueKey固定，四角切换不改组件框、对齐和邻层', (tester) async {
    final initial = _project(alignment: 'center');
    await _openEditor(tester, initial, _MemoryRepository());
    await _selectStyle(tester, _a);
    _expectChoice(tester, 0);
    for (final angle in [90, 180, 270, 0]) {
      await _tap(tester, _chip(angle));
      final expected = _rotated(initial, angle);
      _expectDocument(tester, expected);
      _expectChoice(tester, angle);
      expect(
        _component(_document(tester)).rect.toJson(),
        _component(initial).rect.toJson(),
      );
      expect(_component(_document(tester)).style.alignment, 'center');
      expect(
        _component(_document(tester), _b).toJson(),
        _component(initial, _b).toJson(),
      );
      final painter =
          tester.widget<CustomPaint>(_paint()).painter! as MakerCanvasPainter;
      expect(_content(painter.document), _content(expected));
    }
    expect(_undoEnabled(tester), isTrue);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('left、center、right排版角度均可真实切换并逐次撤销重做', (tester) async {
    for (final alignment in ['left', 'center', 'right']) {
      final initial = _project(alignment: alignment);
      await _openEditor(tester, initial, _MemoryRepository());
      await _selectStyle(tester, _a);
      final states = <WatchfaceProject>[initial];
      for (final angle in [90, 180, 270]) {
        await _tap(tester, _chip(angle));
        states.add(_document(tester));
        expect(_component(states.last).style.alignment, alignment);
      }
      for (var i = states.length - 2; i >= 0; i--) {
        await _tap(tester, _historyIcon(Icons.undo));
        _expectDocument(tester, states[i]);
      }
      for (var i = 1; i < states.length; i++) {
        await _tap(tester, _historyIcon(Icons.redo));
        _expectDocument(tester, states[i]);
      }
      expect(_redoEnabled(tester), isFalse);
      await _close(tester);
    }
  });

  testWidgets('同角度真实点击是no-op，不增加历史或自动保存', (tester) async {
    final initial = _project(rotation: 90);
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    await _tap(tester, _chip(90));
    await _tap(tester, _chip(90));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    await tester.pump(const Duration(milliseconds: 900));
    expect(repository.saved, isEmpty);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('无待提交编辑切换标签后旧rotation callback失效，不追加历史或保存', (tester) async {
    final initial = _project();
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    final oldChip = _choice(tester, 270);
    await _tap(tester, find.text('背景'));
    oldChip.onSelected!(true);
    oldChip.onSelected!(false);
    await tester.pump();
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    expect(_redoEnabled(tester), isFalse);
    await tester.pump(const Duration(milliseconds: 900));
    expect(repository.saved, isEmpty);
    await _tap(tester, find.text('样式'));
    await _lateChoice(tester, oldChip, initial);
    await _tap(tester, _chip(90));
    _expectDocument(tester, _rotated(initial, 90));
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    await tester.pump(const Duration(milliseconds: 900));
    expect(repository.saved, isEmpty);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('旧rotation callback经过A-B-A真实切选后失效，B和历史不串改', (tester) async {
    final initial = _project();
    await _openEditor(tester, initial, _MemoryRepository());
    await _selectStyle(tester, _a);
    final oldChip = _choice(tester, 270);
    await _selectOnCanvas(tester, _b);
    await _lateChoice(tester, oldChip, initial);
    await _tap(tester, _chip(90));
    final bChanged = _rotated(initial, 90, _b);
    await _selectOnCanvas(tester, _a);
    await _lateChoice(tester, oldChip, bChanged);
    await _tap(tester, _chip(180));
    final both = _rotated(bChanged, 180);
    await _lateChoice(tester, oldChip, both);
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, bChanged);
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    await _close(tester);
  });

  for (final action in ['lock', 'delete', 'undo']) {
    testWidgets('旧callback经过$action后失效，undo恢复同一id也不能复活', (tester) async {
      final initial = _project();
      await _openEditor(tester, initial, _MemoryRepository());
      await _selectStyle(tester, _a);
      await _tap(tester, _chip(90));
      final rotated = _rotated(initial, 90);
      final oldChip = _choice(tester, 270);
      if (action == 'lock') {
        await _tap(tester, find.text('图层'));
        await _tap(tester, _lockAction(_a));
        await _tap(tester, find.text('样式'));
      } else if (action == 'delete') {
        await _tap(tester, find.text('图层'));
        await _tap(tester, find.text('删除'));
      } else {
        await _tap(tester, _historyIcon(Icons.undo));
      }
      final interrupted = _document(tester);
      await _lateChoice(tester, oldChip, interrupted);
      if (action != 'undo') {
        await _tap(tester, _historyIcon(Icons.undo));
        _expectDocument(tester, rotated);
        await _lateChoice(tester, oldChip, rotated);
        await _tap(tester, _historyIcon(Icons.undo));
        _expectDocument(tester, initial);
      }
      expect(_undoEnabled(tester), isFalse);
      await _tap(tester, _historyIcon(Icons.redo));
      _expectDocument(tester, rotated);
      await _lateChoice(tester, oldChip, rotated);
      if (action != 'undo') {
        await _tap(tester, _historyIcon(Icons.redo));
        _expectDocument(tester, interrupted);
      }
      expect(_redoEnabled(tester), isFalse);
      await _close(tester);
    });
  }

  testWidgets('新角度进入预览busy固定快照，真Back等待路由退出后旧callback仍失效', (tester) async {
    final initial = _project();
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    await _tap(tester, _chip(270));
    final snapshot = _rotated(initial, 270);
    final oldChip = _choice(tester, 90);
    await _tap(tester, find.text('预览'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('模拟预览'), findsOneWidget);
    final preview = find.byWidgetPredicate(
      (widget) => widget is MakerCanvas && widget.onSelect == null,
    );
    expect(preview, findsOneWidget);
    expect(
      _content(tester.widget<MakerCanvas>(preview).document),
      _content(snapshot),
    );
    expect(
      find.byType(LinearProgressIndicator, skipOffstage: false),
      findsOneWidget,
    );
    oldChip.onSelected!(true);
    await tester.pump();
    _expectDocument(tester, snapshot);
    await _returnFromPreview(tester);
    await _lateChoice(tester, oldChip, snapshot);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    await _close(tester);
  });

  testWidgets('dispose后旧rotation callback不会setState或追加保存', (tester) async {
    final repository = _MemoryRepository();
    await _openEditor(tester, _project(), repository);
    await _selectStyle(tester, _a);
    final oldChip = _choice(tester, 270);
    await _close(tester);
    oldChip.onSelected!(true);
    oldChip.onSelected!(false);
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.byType(MakerEditorPage), findsNothing);
    expect(repository.saved, isEmpty);
    expect(tester.takeException(), isNull);
  });

  final sliders = <String, Key>{
    '字距': _letterKey,
    '不透明度': _opacityKey,
    '字号': _fontKey,
    '宽度': _widthKey,
    '高度': _heightKey,
  };
  for (final entry in sliders.entries) {
    testWidgets('pending${entry.key}先提交一次再旋转，旧release不能污染', (tester) async {
      final initial = _project(rotation: 180);
      final repository = _MemoryRepository();
      await _openEditor(tester, initial, repository);
      await _selectStyle(tester, _a);
      final oldSlider = tester.widget<Slider>(find.byKey(entry.value));
      final drag = await _dragSlider(tester, entry.value);
      final pending = _document(tester);
      await _tap(tester, _chip(90));
      final rotated = _rotated(pending, 90);
      _expectDocument(tester, rotated);
      await _lateSlider(tester, oldSlider, rotated);
      await drag.moveBy(const Offset(160, 0));
      await tester.pump();
      await drag.up();
      await tester.pump();
      _expectDocument(tester, rotated);
      await tester.pump(const Duration(milliseconds: 799));
      expect(repository.saved, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(repository.saved, hasLength(1));
      expect(_content(repository.saved.single), _content(rotated));
      await _tap(tester, _historyIcon(Icons.undo));
      _expectDocument(tester, pending);
      await _tap(tester, _historyIcon(Icons.undo));
      _expectDocument(tester, initial);
      await _tap(tester, _historyIcon(Icons.redo));
      await _tap(tester, _historyIcon(Icons.redo));
      _expectDocument(tester, rotated);
      await _close(tester);
    });
  }

  testWidgets('pending Canvas真实拖动先提交再选角，旧move与release不得追加第三步', (tester) async {
    final initial = _project();
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    final oldCanvas = _canvas(tester);
    final drag = await tester.startGesture(
      _canvasCenter(tester, _a),
      pointer: 1,
    );
    await drag.moveBy(const Offset(35, 24));
    await tester.pump();
    final pending = _document(tester);
    await _tap(tester, _chip(270));
    final rotated = _rotated(pending, 270);
    oldCanvas.onMove!(_a, const Offset(80, 80));
    oldCanvas.onDragEnd!();
    await drag.moveBy(const Offset(-30, -20));
    await tester.pump();
    await drag.up();
    await tester.pump();
    _expectDocument(tester, rotated);
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, pending);
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, initial);
    await _tap(tester, _historyIcon(Icons.redo));
    await _tap(tester, _historyIcon(Icons.redo));
    _expectDocument(tester, rotated);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    await _close(tester);
  });

  testWidgets('旋转后的静态文字溢出可诊断修复，保留角度和组件框并可撤销', (tester) async {
    var initial = _project();
    final original = _component(initial);
    initial = initial.updateComponent(
      original.copyWith(
        text: 'ROTATION OVERFLOW',
        rect: const MakerRect(x: 24, y: 100, width: 240, height: 100),
        style: original.style.copyWith(fontSize: 24),
      ),
    );
    await _openEditor(tester, initial, _MemoryRepository());
    await _selectStyle(tester, _a);
    await _tap(tester, _chip(90));
    final rotated = _rotated(initial, 90);
    final issue = MakerEditorDiagnostics.inspect(rotated).firstWhere(
      (item) => item.componentId == _a && item.code == 'text_overflow',
    );
    final repair = MakerEditorDiagnostics.repair(rotated, issue);
    expect(repair, isNotNull);
    expect(repair!.style.textRotation, 90);
    expect(repair.rect.toJson(), _component(rotated).rect.toJson());
    final fixed = rotated.updateComponent(repair);
    await _tap(tester, find.byTooltip('检查问题'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text(issue.message), findsOneWidget);
    await _tap(tester, find.widgetWithText(TextButton, '修正'));
    await tester.pump(const Duration(milliseconds: 350));
    _expectDocument(tester, fixed);
    expect(
      MakerEditorDiagnostics.inspect(
        _document(tester),
      ).where((item) => item.componentId == _a && item.code == 'text_overflow'),
      isEmpty,
    );
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, rotated);
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    await _tap(tester, _historyIcon(Icons.redo));
    _expectDocument(tester, rotated);
    await _tap(tester, _historyIcon(Icons.redo));
    _expectDocument(tester, fixed);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('800ms真实磁盘JSON保存两个角度并独立仓库reopen，无重复写盘', (tester) async {
    final root = await _diskRoot(tester);
    final initial = _project();
    final repository = await _seedDisk(tester, root, initial);
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    await _tap(tester, _chip(90));
    await _selectOnCanvas(tester, _b);
    await _tap(tester, _chip(270));
    final changed = _document(tester);
    await tester.pump(const Duration(milliseconds: 799));
    expect(repository.writes, hasLength(1));
    final before = (await tester.runAsync(() => repository.load(initial.id)))!;
    expect(_content(before), _content(initial));
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(repository.writes, hasLength(2));
    await _waitWrites(tester, repository);
    final disk = (await tester.runAsync(() async {
      final fresh = MakerProjectRepository(rootDirectory: root);
      final project = (await fresh.load(initial.id))!;
      final json = jsonDecode(
        await File('${root.path}/${initial.id}/project.json').readAsString(),
      ) as Map<String, dynamic>;
      return (repository: fresh, project: project, json: json);
    }))!;
    expect(_content(disk.project), _content(changed));
    final components = (disk.json['components'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    expect(
      (components.singleWhere((item) => item['id'] == _a)['style']
          as Map)['textRotation'],
      90,
    );
    expect(
      (components.singleWhere((item) => item['id'] == _b)['style']
          as Map)['textRotation'],
      270,
    );
    await _tap(tester, _historyIcon(Icons.undo));
    await _tap(tester, _historyIcon(Icons.redo));
    expect(repository.writes, hasLength(2));
    await _close(tester);
    await _openEditor(tester, disk.project, disk.repository);
    await _selectStyle(tester, _a);
    _expectChoice(tester, 90);
    await _selectOnCanvas(tester, _b);
    _expectChoice(tester, 270);
    _expectDocument(tester, changed);
    await _close(tester);
  });

  testWidgets('手动保存旋转使用不可变快照，较旧IO完成后最新角度再保存一次', (tester) async {
    final initial = _project();
    final repository = _DeferredRepository();
    final gate = Completer<void>();
    repository.saveGate = gate;
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    await _tap(tester, _chip(90));
    final first = _rotated(initial, 90);
    await _tap(tester, find.widgetWithText(TextButton, '保存'));
    expect(repository.saved, hasLength(1));
    expect(_content(repository.saved.single), _content(first));
    await _tap(tester, _chip(180));
    final latest = _rotated(first, 180);
    _expectDocument(tester, latest);
    repository.saveGate = null;
    gate.complete();
    await tester.pump();
    await tester.pump();
    expect(repository.saved, hasLength(2));
    expect(_content(repository.saved.last), _content(latest));
    await _close(tester);
  });
}
