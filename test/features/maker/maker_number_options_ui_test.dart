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

const _a = 'number-options-a';
const _b = 'number-options-b';
const _profile = MakerDeviceProfiles.band8Pro;
const _leadingKey = ValueKey('maker-leading-zero');
const _unitKey = ValueKey('maker-number-unit');
const _unitInputKey = ValueKey('maker-number-unit-input');
const _opacityKey = ValueKey('maker-component-opacity');
const _imageOpacityKey = ValueKey('maker-image-opacity');
const _digitKey = ValueKey('maker-digit-spacing');
const _letterKey = ValueKey('maker-letter-spacing');
const _fontKey = ValueKey('maker-font-size');
const _widthKey = ValueKey('maker-width');
const _heightKey = ValueKey('maker-height');

// No background or photo assets are needed for editor wiring and history. These
// tests never interpret a native-scene error as successful pixel rendering.
// Scene/model tests independently verify the rendered digits, suffix and alpha.
WatchfaceProject _project({
  MakerComponentType aType = MakerComponentType.battery,
  MakerComponentType bType = MakerComponentType.steps,
  bool locked = false,
  bool leadingZero = false,
  String? unitText,
  double opacity = 1,
}) {
  final base = WatchfaceProject.create(
    profile: _profile,
    id: 'number-options-ui',
    name: '数字选项与不透明度',
    template: MakerTemplate.blank,
    now: DateTime.utc(2026, 12, 4),
  );
  return base.copyWith(
    components: [
      MakerComponent(
        id: _a,
        type: aType,
        layer: 1,
        locked: locked,
        leadingZero: leadingZero,
        unitText: unitText,
        text: aType == MakerComponentType.text ? 'A TEXT' : '',
        rect: const MakerRect(x: 24, y: 100, width: 280, height: 60),
        style: MakerStyle(fontSize: 18, opacity: opacity, alignment: 'left'),
      ),
      MakerComponent(
        id: _b,
        type: bType,
        layer: 2,
        text: bType == MakerComponentType.text ? 'B TEXT' : '',
        rect: const MakerRect(x: 24, y: 300, width: 280, height: 60),
        style: const MakerStyle(fontSize: 18, alignment: 'left'),
      ),
    ],
  );
}

class _MemoryRepository extends MakerProjectRepository {
  final saved = <WatchfaceProject>[];
  int assetReads = 0;

  @override
  Future<void> save(WatchfaceProject project) async => saved.add(project);

  @override
  Future<Uint8List?> readAsset(WatchfaceProject project, String assetId) async {
    assetReads++;
    throw StateError('无照片的数字选项 UI 测试不应读取图片');
  }
}

class _DeferredRepository extends _MemoryRepository {
  Completer<void>? saveGate;

  @override
  Future<void> save(WatchfaceProject project) async {
    saved.add(project);
    await saveGate?.future;
  }
}

// Preserve real serialization, locking and atomic IO. Only record completions.
class _DiskRepository extends MakerProjectRepository {
  _DiskRepository(Directory root)
    : _ioZone = Zone.current,
      super(rootDirectory: root);

  // Construct in runAsync so IO continues outside the paused Widget-test zone.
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
  // Keep a distinct pointer for controls used while slider fingers are down.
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

Future<void> _selectOnCanvas(WidgetTester tester, String id) async {
  final bounds = tester.getRect(_paint());
  final rect = _component(_document(tester), id).rect;
  final scale = bounds.width / _profile.width;
  final point =
      bounds.topLeft +
      Offset(rect.x + rect.width / 2, rect.y + rect.height / 2) * scale;
  final tap = await tester.startGesture(point, pointer: 3);
  await tap.up();
  await tester.pump();
  expect(_canvas(tester).selectedId, id);
}

Future<TestGesture> _dragSlider(
  WidgetTester tester,
  Key key, {
  bool maximum = false,
  int pointer = 1,
}) async {
  final finder = find.byKey(key);
  expect(finder, findsOneWidget);
  await tester.ensureVisible(finder);
  await tester.pump();
  expect(finder.hitTestable(), findsOneWidget);
  final bounds = tester.getRect(finder);
  final gesture = await tester.startGesture(bounds.center, pointer: pointer);
  await gesture.moveTo(
    Offset(maximum ? bounds.right + 80 : bounds.left - 80, bounds.center.dy),
  );
  await tester.pump();
  return gesture;
}

Future<void> _moveSlider(
  WidgetTester tester,
  TestGesture gesture,
  Key key, {
  required bool maximum,
}) async {
  final bounds = tester.getRect(find.byKey(key));
  await gesture.moveTo(
    Offset(maximum ? bounds.right + 80 : bounds.left - 80, bounds.center.dy),
  );
  await tester.pump();
}

Future<void> _lateSlider(
  WidgetTester tester,
  Slider oldSlider,
  WatchfaceProject expected, {
  double value = .25,
}) async {
  final undo = _undoEnabled(tester);
  final redo = _redoEnabled(tester);
  // Only intentionally stale callbacks are invoked directly. User edits above
  // and below must pass through real pointer gestures and real dialog buttons.
  oldSlider.onChangeStart!(value);
  await tester.pump();
  _expectDocument(tester, expected);
  oldSlider.onChanged!(value);
  await tester.pump();
  _expectDocument(tester, expected);
  oldSlider.onChangeEnd!(value);
  await tester.pump();
  _expectDocument(tester, expected);
  expect(_undoEnabled(tester), undo);
  expect(_redoEnabled(tester), redo);
}

Future<void> _lateNumberControls(
  WidgetTester tester,
  SwitchListTile oldLeading,
  OutlinedButton oldUnit,
  WatchfaceProject expected,
) async {
  oldLeading.onChanged!(!oldLeading.value);
  oldUnit.onPressed!();
  await tester.pump();
  _expectDocument(tester, expected);
  expect(find.text('编辑单位'), findsNothing);
}

Future<void> _openUnit(WidgetTester tester) async {
  await _tap(tester, find.byKey(_unitKey));
  await tester.pump(const Duration(milliseconds: 250));
  expect(find.text('编辑单位'), findsOneWidget);
  expect(find.byKey(_unitInputKey), findsOneWidget);
}

Future<void> _finishUnit(WidgetTester tester, String action) async {
  await _tap(
    tester,
    find.widgetWithText(action == '确定' ? FilledButton : TextButton, action),
  );
  for (
    var frame = 0;
    frame < 40 &&
        (find.text('编辑单位').evaluate().isNotEmpty ||
            find.byType(LinearProgressIndicator).evaluate().isNotEmpty);
    frame++
  ) {
    await tester.pump(const Duration(milliseconds: 25));
  }
  expect(find.text('编辑单位'), findsNothing);
  expect(find.byType(LinearProgressIndicator), findsNothing);
  // The TextField controller is retained briefly by the outgoing route.
  await tester.pump(const Duration(milliseconds: 450));
}

Future<void> _editUnit(WidgetTester tester, String value) async {
  await _openUnit(tester);
  await tester.enterText(find.byKey(_unitInputKey), value);
  await _finishUnit(tester, '确定');
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 450));
}

Future<Directory> _diskRoot(WidgetTester tester) async {
  final root = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('maker-number-options-ui-'),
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

  for (final type in [MakerComponentType.battery, MakerComponentType.steps]) {
    testWidgets('${type.name} 数字选项默认关闭补零、默认单位与零值提示正确', (tester) async {
      final initial = _project(aType: type);
      final repository = _MemoryRepository();
      await _openEditor(
        tester,
        initial,
        repository,
        viewport: const Size(360, 900),
      );
      await _tap(tester, find.text('样式'));
      expect(find.byKey(_leadingKey), findsNothing);
      expect(find.byKey(_unitKey), findsNothing);
      await _selectStyle(tester, _a);
      final leading = tester.widget<SwitchListTile>(find.byKey(_leadingKey));
      expect(leading.value, isFalse);
      expect(leading.onChanged, isNotNull);
      expect(find.text('补前导零'), findsOneWidget);
      final hint = (leading.subtitle! as Text).data!;
      expect(hint, contains(type == MakerComponentType.battery ? '3' : '6'));
      expect(hint, contains('0'));
      final component = _component(_document(tester));
      expect(component.hasNumberOptions, isTrue);
      expect(component.leadingZero, isFalse);
      expect(component.padsWithZero, isFalse);
      expect(component.unitText, isNull);
      expect(
        component.effectiveUnitText,
        type == MakerComponentType.battery ? '%' : '',
      );
      expect(
        component.displayText(battery: 0, steps: 0),
        type == MakerComponentType.battery ? '0%' : '0',
      );
      expect(
        find.text(type == MakerComponentType.battery ? '单位：%' : '单位：不显示'),
        findsOneWidget,
      );
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      expect(repository.saved, isEmpty);
      expect(repository.assetReads, 0);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }

  testWidgets('其它类型、背景和锁定数字隐藏数字选项，背景锁定时也隐藏不透明度', (tester) async {
    for (final fixture in [
      (type: MakerComponentType.time, locked: false),
      (type: MakerComponentType.seconds, locked: false),
      (type: MakerComponentType.date, locked: false),
      (type: MakerComponentType.text, locked: false),
      (type: MakerComponentType.image, locked: false),
      (type: MakerComponentType.background, locked: false),
      (type: MakerComponentType.battery, locked: true),
      (type: MakerComponentType.steps, locked: true),
    ]) {
      final initial = _project(aType: fixture.type, locked: fixture.locked);
      await _openEditor(tester, initial, _MemoryRepository());
      await _selectStyle(tester, _a);
      expect(find.byKey(_leadingKey), findsNothing);
      expect(find.byKey(_unitKey), findsNothing);
      if (fixture.locked || fixture.type == MakerComponentType.background) {
        expect(find.byKey(_opacityKey), findsNothing);
        expect(find.byKey(_imageOpacityKey), findsNothing);
      }
      if (fixture.locked) {
        expect(find.text('组件已锁定，请先在「图层」解锁。'), findsOneWidget);
      }
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      expect(tester.takeException(), isNull);
      await _close(tester);
    }
  });

  testWidgets('补零真实开关只改选中数字，每次编辑各有一次撤销重做', (tester) async {
    for (final type in [MakerComponentType.battery, MakerComponentType.steps]) {
      final initial = _project(aType: type);
      await _openEditor(tester, initial, _MemoryRepository());
      await _selectStyle(tester, _a);
      await _tap(tester, find.byKey(_leadingKey));
      final on = initial.updateComponent(
        _component(initial).copyWith(leadingZero: true),
      );
      _expectDocument(tester, on);
      expect(
        tester.widget<SwitchListTile>(find.byKey(_leadingKey)).value,
        isTrue,
      );
      expect(_component(_document(tester)).padsWithZero, isTrue);
      expect(
        _component(_document(tester), _b).toJson(),
        _component(initial, _b).toJson(),
      );
      await _tap(tester, _historyIcon(Icons.undo));
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      expect(_redoEnabled(tester), isTrue);
      await _tap(tester, _historyIcon(Icons.redo));
      _expectDocument(tester, on);
      await _tap(tester, find.byKey(_leadingKey));
      _expectDocument(tester, initial);
      await _tap(tester, _historyIcon(Icons.undo));
      _expectDocument(tester, on);
      await _tap(tester, _historyIcon(Icons.undo));
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      await _tap(tester, _historyIcon(Icons.redo));
      _expectDocument(tester, on);
      await _tap(tester, _historyIcon(Icons.redo));
      _expectDocument(tester, initial);
      expect(_redoEnabled(tester), isFalse);
      expect(tester.takeException(), isNull);
      await _close(tester);
    }
  });

  for (final type in [MakerComponentType.battery, MakerComponentType.steps]) {
    testWidgets('${type.name} 空串明确隐藏单位，恢复默认清除覆盖并可逐次撤销', (tester) async {
      final initial = _project(aType: type, unitText: '自定义');
      await _openEditor(tester, initial, _MemoryRepository());
      await _selectStyle(tester, _a);
      await _editUnit(tester, '');
      final hidden = initial.updateComponent(
        _component(initial).copyWith(unitText: ''),
      );
      _expectDocument(tester, hidden);
      expect(_component(_document(tester)).unitText, '');
      expect(_component(_document(tester)).effectiveUnitText, '');
      expect(find.text('单位：不显示'), findsOneWidget);
      await _openUnit(tester);
      expect(
        tester.widget<TextField>(find.byKey(_unitInputKey)).controller!.text,
        '',
      );
      await _finishUnit(tester, '恢复默认');
      final restored = hidden.updateComponent(
        _component(hidden).copyWith(clearUnitText: true),
      );
      _expectDocument(tester, restored);
      expect(_component(_document(tester)).unitText, isNull);
      expect(
        _component(_document(tester)).effectiveUnitText,
        type == MakerComponentType.battery ? '%' : '',
      );
      await _tap(tester, _historyIcon(Icons.undo));
      _expectDocument(tester, hidden);
      await _tap(tester, _historyIcon(Icons.undo));
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      await _tap(tester, _historyIcon(Icons.redo));
      _expectDocument(tester, hidden);
      await _tap(tester, _historyIcon(Icons.redo));
      _expectDocument(tester, restored);
      expect(_redoEnabled(tester), isFalse);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }

  testWidgets('自定义单位按 Unicode 标量接受12个字符并保留首尾空格', (tester) async {
    final initial = _project();
    await _openEditor(tester, initial, _MemoryRepository());
    await _selectStyle(tester, _a);
    final twelveScalars = List.filled(12, '😀').join();
    expect(twelveScalars.runes.length, 12);
    expect(twelveScalars.length, 24);
    await _editUnit(tester, twelveScalars);
    final unicode = initial.updateComponent(
      _component(initial).copyWith(unitText: twelveScalars),
    );
    _expectDocument(tester, unicode);
    await _openUnit(tester);
    expect(
      tester.widget<TextField>(find.byKey(_unitInputKey)).controller!.text,
      twelveScalars,
    );
    await _finishUnit(tester, '取消');
    _expectDocument(tester, unicode);
    await _editUnit(tester, ' 步/天 ');
    final spaces = unicode.updateComponent(
      _component(unicode).copyWith(unitText: ' 步/天 '),
    );
    _expectDocument(tester, spaces);
    expect(find.text('单位： 步/天 '), findsOneWidget);
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, unicode);
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('非法长度、换行和控制字符确认不关闭单位对话框也不更改历史', (tester) async {
    final initial = _project(unitText: '原单位');
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    await _openUnit(tester);
    for (final invalid in [
      '1234567890123',
      List.filled(13, '😀').join(),
      '步\t数',
      '步\u0000数',
      '步\u007f数',
      '步\u0085数',
      '步\u2028数',
      '步\u2029数',
      '步\n数',
      '步\r数',
    ]) {
      await tester.enterText(find.byKey(_unitInputKey), invalid);
      // Single-line IMEs may filter LF before validation. Inject a restored
      // editing value to exercise the validator as well as the real OK button.
      final controller = tester
          .widget<TextField>(find.byKey(_unitInputKey))
          .controller!;
      controller.value = TextEditingValue(
        text: invalid,
        selection: TextSelection.collapsed(offset: invalid.length),
      );
      await tester.pump();
      await _tap(tester, find.widgetWithText(FilledButton, '确定'));
      expect(find.text('编辑单位'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.byKey(_unitInputKey))
            .decoration!
            .errorText,
        isNotEmpty,
      );
      _expectDocument(tester, initial);
      expect(
        tester.widget<IconButton>(_historyIcon(Icons.undo)).onPressed,
        isNull,
      );
    }
    await _finishUnit(tester, '取消');
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    expect(repository.saved, isEmpty);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('单位取消、相同值确定与已是默认的恢复默认均不增加历史', (tester) async {
    final initial = _project();
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    await _openUnit(tester);
    expect(
      tester.widget<TextField>(find.byKey(_unitInputKey)).controller!.text,
      '%',
    );
    await tester.enterText(find.byKey(_unitInputKey), '取消的单位');
    await _finishUnit(tester, '取消');
    _expectDocument(tester, initial);
    await _openUnit(tester);
    await _finishUnit(tester, '恢复默认');
    _expectDocument(tester, initial);
    await _editUnit(tester, '%');
    final explicit = initial.updateComponent(
      _component(initial).copyWith(unitText: '%'),
    );
    _expectDocument(tester, explicit);
    await _editUnit(tester, '%');
    _expectDocument(tester, explicit);
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    await _tap(tester, _historyIcon(Icons.redo));
    _expectDocument(tester, explicit);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('数字选项旧回调经过切选、锁定恢复和单位busy屏障后均失效', (tester) async {
    final initial = _project();
    await _openEditor(tester, initial, _MemoryRepository());
    await _selectStyle(tester, _a);
    final oldLeading = tester.widget<SwitchListTile>(find.byKey(_leadingKey));
    final oldUnit = tester.widget<OutlinedButton>(find.byKey(_unitKey));
    await _selectOnCanvas(tester, _b);
    await _lateNumberControls(tester, oldLeading, oldUnit, initial);
    await _selectOnCanvas(tester, _a);
    await _lateNumberControls(tester, oldLeading, oldUnit, initial);
    await _tap(tester, find.text('图层'));
    await _tap(tester, _lockAction(_a));
    final locked = _document(tester);
    expect(_component(locked).locked, isTrue);
    await _lateNumberControls(tester, oldLeading, oldUnit, locked);
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, initial);
    await _lateNumberControls(tester, oldLeading, oldUnit, initial);
    await _tap(tester, find.text('样式'));
    final beforeDialogLeading = tester.widget<SwitchListTile>(
      find.byKey(_leadingKey),
    );
    final beforeDialogUnit = tester.widget<OutlinedButton>(
      find.byKey(_unitKey),
    );
    final beforeDialogOpacity = tester.widget<Slider>(find.byKey(_opacityKey));
    await _openUnit(tester);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(
      tester.widget<IconButton>(_historyIcon(Icons.undo)).onPressed,
      isNull,
    );
    beforeDialogLeading.onChanged!(true);
    beforeDialogUnit.onPressed!();
    beforeDialogOpacity.onChangeStart!(.25);
    beforeDialogOpacity.onChanged!(.25);
    beforeDialogOpacity.onChangeEnd!(.25);
    await tester.pump();
    expect(find.text('编辑单位'), findsOneWidget);
    _expectDocument(tester, initial);
    await tester.enterText(find.byKey(_unitInputKey), '电量');
    await _finishUnit(tester, '确定');
    final edited = initial.updateComponent(
      _component(initial).copyWith(unitText: '电量'),
    );
    _expectDocument(tester, edited);
    await _lateNumberControls(
      tester,
      beforeDialogLeading,
      beforeDialogUnit,
      edited,
    );
    await _lateSlider(tester, beforeDialogOpacity, edited);
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    await _lateNumberControls(
      tester,
      beforeDialogLeading,
      beforeDialogUnit,
      initial,
    );
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  for (final type in [
    MakerComponentType.time,
    MakerComponentType.seconds,
    MakerComponentType.date,
    MakerComponentType.battery,
    MakerComponentType.steps,
    MakerComponentType.text,
    MakerComponentType.image,
  ]) {
    testWidgets('${type.name} 不透明度真实拖动覆盖0与1，每段一条历史及800ms保存', (tester) async {
      final initial = _project(aType: type);
      final repository = _MemoryRepository();
      final key = type == MakerComponentType.image
          ? _imageOpacityKey
          : _opacityKey;
      final otherKey = type == MakerComponentType.image
          ? _opacityKey
          : _imageOpacityKey;
      await _openEditor(tester, initial, repository);
      await _selectStyle(tester, _a);
      expect(find.byKey(otherKey), findsNothing);
      final slider = tester.widget<Slider>(find.byKey(key));
      expect(slider.min, 0);
      expect(slider.max, 1);
      expect(slider.divisions, 100);
      expect(slider.value, 1);
      expect(slider.label, '100%');
      expect(slider.onChanged, isNotNull);
      expect(slider.onChangeStart, isNotNull);
      expect(slider.onChangeEnd, isNotNull);
      final drag = await _dragSlider(tester, key);
      expect(_component(_document(tester)).style.opacity, 0);
      final bounds = tester.getRect(find.byKey(key));
      await drag.moveTo(bounds.center);
      await tester.pump();
      final middle = _component(_document(tester)).style.opacity;
      expect(middle, inExclusiveRange(0, 1));
      expect(middle * 100, closeTo((middle * 100).round(), .000001));
      expect(
        tester.widget<Slider>(find.byKey(key)).label,
        '${(middle * 100).round()}%',
      );
      await _moveSlider(tester, drag, key, maximum: false);
      final transparent = initial.updateComponent(
        _component(initial)
            .copyWith(style: _component(initial).style.copyWith(opacity: 0)),
      );
      _expectDocument(tester, transparent);
      expect(
        find.text(type == MakerComponentType.image ? '图片不透明度 0%' : '不透明度 0%'),
        findsOneWidget,
      );
      final painter =
          tester.widget<CustomPaint>(_paint()).painter! as MakerCanvasPainter;
      expect(_content(painter.document), _content(transparent));
      expect(
        _component(_document(tester), _b).toJson(),
        _component(initial, _b).toJson(),
      );
      await tester.pump(const Duration(milliseconds: 900));
      expect(repository.saved, isEmpty);
      await drag.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 799));
      expect(repository.saved, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();
      expect(repository.saved, hasLength(1));
      expect(_content(repository.saved.single), _content(transparent));
      await _tap(tester, _historyIcon(Icons.undo));
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      expect(_redoEnabled(tester), isTrue);
      await _tap(tester, _historyIcon(Icons.redo));
      _expectDocument(tester, transparent);
      final opaqueDrag = await _dragSlider(tester, key, maximum: true);
      await opaqueDrag.up();
      await tester.pump();
      _expectDocument(tester, initial);
      expect(tester.widget<Slider>(find.byKey(key)).label, '100%');
      await _tap(tester, _historyIcon(Icons.undo));
      _expectDocument(tester, transparent);
      await _tap(tester, _historyIcon(Icons.undo));
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      expect(repository.assetReads, 0);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }

  testWidgets('零变化不透明度手势不增加历史并恢复此前暂停的自动保存', (tester) async {
    final initial = _project(opacity: 0);
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    await _tap(tester, find.byKey(_leadingKey));
    final dirty = _document(tester);
    await tester.ensureVisible(find.byKey(_opacityKey));
    await tester.pump();
    final bounds = tester.getRect(find.byKey(_opacityKey));
    final drag = await tester.startGesture(
      Offset(bounds.left + 1, bounds.center.dy),
      pointer: 1,
    );
    await drag.moveBy(const Offset(-80, 0));
    await tester.pump();
    _expectDocument(tester, dirty);
    await tester.pump(const Duration(milliseconds: 900));
    expect(repository.saved, isEmpty);
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 799));
    expect(repository.saved, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    expect(_content(repository.saved.single), _content(dirty));
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    await _tap(tester, _historyIcon(Icons.redo));
    _expectDocument(tester, dirty);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('不透明度切选、锁定、删除、撤销与切tab后旧指针回调不能串改', (tester) async {
    for (final action in ['select', 'lock', 'delete', 'undo', 'tab']) {
      final initial = _project();
      await _openEditor(tester, initial, _MemoryRepository());
      await _selectStyle(tester, _a);
      final oldSlider = tester.widget<Slider>(find.byKey(_opacityKey));
      final drag = await _dragSlider(tester, _opacityKey);
      final transparent = _document(tester);
      expect(_component(transparent).style.opacity, 0);
      switch (action) {
        case 'select':
          await _selectOnCanvas(tester, _b);
          expect(_component(_document(tester), _b).style.opacity, 1);
          break;
        case 'lock':
          await _tap(tester, find.text('图层'));
          await _tap(tester, _lockAction(_a));
          expect(_component(_document(tester)).locked, isTrue);
          break;
        case 'delete':
          await _tap(tester, find.text('图层'));
          await _tap(tester, find.text('删除'));
          expect(_document(tester).components.any((c) => c.id == _a), isFalse);
          break;
        case 'undo':
          await _tap(tester, _historyIcon(Icons.undo));
          _expectDocument(tester, initial);
          break;
        case 'tab':
          await _tap(tester, find.text('添加'));
          expect(find.byKey(_opacityKey), findsNothing);
          break;
      }
      final interrupted = _document(tester);
      await _lateSlider(tester, oldSlider, interrupted);
      await drag.moveBy(const Offset(160, 0));
      await tester.pump();
      _expectDocument(tester, interrupted);
      await drag.up();
      await tester.pump();
      _expectDocument(tester, interrupted);
      if (action == 'lock' || action == 'delete') {
        await _tap(tester, _historyIcon(Icons.undo));
        _expectDocument(tester, transparent);
        await _lateSlider(tester, oldSlider, transparent);
      }
      if (action != 'undo') {
        await _tap(tester, _historyIcon(Icons.undo));
        _expectDocument(tester, initial);
      }
      expect(_undoEnabled(tester), isFalse);
      expect(_redoEnabled(tester), isTrue);
      await _lateSlider(tester, oldSlider, initial);
      await _tap(tester, _historyIcon(Icons.redo));
      _expectDocument(tester, transparent);
      if (action == 'lock' || action == 'delete') {
        await _tap(tester, _historyIcon(Icons.redo));
        _expectDocument(tester, interrupted);
      }
      expect(_redoEnabled(tester), isFalse);
      expect(tester.takeException(), isNull);
      await _close(tester);
    }
  });

  testWidgets('按住不透明度进入预览busy固定快照，真实返回后旧回调仍失效', (tester) async {
    final initial = _project();
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    final oldSlider = tester.widget<Slider>(find.byKey(_opacityKey));
    final drag = await _dragSlider(tester, _opacityKey);
    final snapshot = _document(tester);
    await _tap(tester, find.text('预览'));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('模拟预览'), findsOneWidget);
    final previewCanvas = find.byWidgetPredicate(
      (widget) => widget is MakerCanvas && widget.onSelect == null,
    );
    void expectSnapshots() {
      _expectDocument(tester, snapshot);
      expect(previewCanvas, findsOneWidget);
      expect(
        _content(tester.widget<MakerCanvas>(previewCanvas).document),
        _content(snapshot),
      );
    }

    expectSnapshots();
    expect(
      find.byType(LinearProgressIndicator, skipOffstage: false),
      findsOneWidget,
    );
    expect(
      tester
          .widget<IconButton>(_historyIcon(Icons.undo, skipOffstage: false))
          .onPressed,
      isNull,
    );
    oldSlider.onChangeStart!(.25);
    oldSlider.onChanged!(.25);
    oldSlider.onChangeEnd!(.25);
    await tester.pump();
    expectSnapshots();
    await drag.moveBy(const Offset(160, 0));
    await tester.pump();
    expectSnapshots();
    await drag.up();
    await tester.pump();
    expectSnapshots();
    await _tap(tester, find.byType(BackButton));
    // Wait for route removal AND the editor's awaited push to leave busy.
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
    await _lateSlider(tester, oldSlider, snapshot);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    expect(_content(repository.saved.single), _content(snapshot));
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    await _lateSlider(tester, oldSlider, initial);
    await _tap(tester, _historyIcon(Icons.redo));
    _expectDocument(tester, snapshot);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('编辑器dispose后旧不透明度和数字选项回调不会setState或追加保存', (tester) async {
    final initial = _project();
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    final oldSlider = tester.widget<Slider>(find.byKey(_opacityKey));
    final oldLeading = tester.widget<SwitchListTile>(find.byKey(_leadingKey));
    final oldUnit = tester.widget<OutlinedButton>(find.byKey(_unitKey));
    final drag = await _dragSlider(tester, _opacityKey);
    await _close(tester);
    final savedCount = repository.saved.length;
    final savedContent = repository.saved.map(_content).toList();
    oldSlider.onChangeStart!(.25);
    oldSlider.onChanged!(.25);
    oldSlider.onChangeEnd!(.25);
    oldLeading.onChanged!(true);
    oldUnit.onPressed!();
    await drag.moveBy(const Offset(160, 0));
    await drag.up();
    await tester.pump(const Duration(milliseconds: 900));
    expect(find.byType(MakerEditorPage), findsNothing);
    expect(find.text('编辑单位'), findsNothing);
    expect(repository.saved, hasLength(savedCount));
    expect(repository.saved.map(_content).toList(), savedContent);
    expect(tester.takeException(), isNull);
  });

  testWidgets('双指交错间距、不透明度、字号与宽高时先开始的控件拥有事务', (tester) async {
    for (final pair in [
      (type: MakerComponentType.battery, first: _opacityKey, second: _digitKey),
      (type: MakerComponentType.battery, first: _digitKey, second: _opacityKey),
      (type: MakerComponentType.battery, first: _opacityKey, second: _fontKey),
      (type: MakerComponentType.battery, first: _fontKey, second: _opacityKey),
      (type: MakerComponentType.battery, first: _widthKey, second: _opacityKey),
      (
        type: MakerComponentType.battery,
        first: _opacityKey,
        second: _heightKey,
      ),
      (type: MakerComponentType.battery, first: _heightKey, second: _widthKey),
      (type: MakerComponentType.text, first: _letterKey, second: _opacityKey),
      (type: MakerComponentType.text, first: _opacityKey, second: _letterKey),
    ]) {
      final initial = _project(aType: pair.type, opacity: .7);
      final repository = _MemoryRepository();
      await _openEditor(tester, initial, repository);
      await _selectStyle(tester, _a);
      final oldFirst = tester.widget<Slider>(find.byKey(pair.first));
      final oldSecond = tester.widget<Slider>(find.byKey(pair.second));
      final firstMaximum = pair.first != _opacityKey;
      final first = await _dragSlider(
        tester,
        pair.first,
        maximum: firstMaximum,
      );
      final firstOnly = _document(tester);
      expect(_content(firstOnly), isNot(_content(initial)));
      final second = await _dragSlider(
        tester,
        pair.second,
        maximum: pair.second != _opacityKey,
        pointer: 2,
      );
      _expectDocument(tester, firstOnly);
      await second.up();
      await tester.pump();
      _expectDocument(tester, firstOnly);
      await tester.pump(const Duration(milliseconds: 900));
      expect(repository.saved, isEmpty, reason: '第二指释放不能提交第一指事务');
      final firstBounds = tester.getRect(find.byKey(pair.first));
      await first.moveTo(firstBounds.center);
      await tester.pump();
      final firstFinal = _document(tester);
      expect(_content(firstFinal), isNot(_content(firstOnly)));
      expect(
        _component(firstFinal, _b).toJson(),
        _component(initial, _b).toJson(),
      );
      await first.up();
      await tester.pump();
      await _lateSlider(tester, oldFirst, firstFinal, value: oldFirst.min);
      await _lateSlider(tester, oldSecond, firstFinal, value: oldSecond.max);
      await _tap(tester, _historyIcon(Icons.undo));
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      await _tap(tester, _historyIcon(Icons.redo));
      _expectDocument(tester, firstFinal);
      // After the owner ends, the other control may start a fresh transaction.
      final freshSecond = await _dragSlider(
        tester,
        pair.second,
        maximum: true,
        pointer: 2,
      );
      final both = _document(tester);
      expect(_content(both), isNot(_content(firstFinal)));
      await freshSecond.up();
      await tester.pump();
      await _tap(tester, _historyIcon(Icons.undo));
      _expectDocument(tester, firstFinal);
      await _tap(tester, _historyIcon(Icons.undo));
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      expect(tester.takeException(), isNull);
      await _close(tester);
    }
  });

  testWidgets('不透明度owner期间微调与旧画布end不能拆分事务或提前保存', (tester) async {
    final initial = _project();
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    final oldCanvas = _canvas(tester);
    final oldSlider = tester.widget<Slider>(find.byKey(_opacityKey));
    final drag = await _dragSlider(tester, _opacityKey);
    final transparent = _document(tester);
    oldCanvas.onDragEnd!();
    await tester.pump();
    _expectDocument(tester, transparent);
    await _tap(tester, find.widgetWithIcon(IconButton, Icons.arrow_forward));
    _expectDocument(tester, transparent);
    expect(
      _component(_document(tester)).rect.toJson(),
      _component(initial).rect.toJson(),
    );
    await tester.pump(const Duration(milliseconds: 900));
    expect(repository.saved, isEmpty);
    final bounds = tester.getRect(find.byKey(_opacityKey));
    await drag.moveTo(bounds.center);
    await tester.pump();
    final changed = _document(tester);
    expect(_component(changed).style.opacity, inExclusiveRange(0, 1));
    await drag.up();
    await tester.pump();
    await _lateSlider(tester, oldSlider, changed);
    await tester.pump(const Duration(milliseconds: 799));
    expect(repository.saved, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    expect(_content(repository.saved.single), _content(changed));
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    await _tap(tester, _historyIcon(Icons.redo));
    _expectDocument(tester, changed);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('较早deferred保存完成仍不能在新滑杆owner按住时恢复autosave', (tester) async {
    final initial = _project();
    final repository = _DeferredRepository();
    final saveGate = Completer<void>();
    repository.saveGate = saveGate;
    addTearDown(() {
      if (!saveGate.isCompleted) saveGate.complete();
    });
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    await _tap(tester, find.byKey(_leadingKey));
    final options = _document(tester);
    await _tap(tester, find.widgetWithText(TextButton, '保存'));
    expect(repository.saved, hasLength(1));
    expect(_content(repository.saved.single), _content(options));
    final oldSlider = tester.widget<Slider>(find.byKey(_opacityKey));
    final drag = await _dragSlider(tester, _opacityKey);
    final transparent = _document(tester);
    repository.saveGate = null;
    saveGate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    expect(repository.saved, hasLength(1), reason: '前一笔IO完成不能安排owner期间的保存');
    _expectDocument(tester, transparent);
    final bounds = tester.getRect(find.byKey(_opacityKey));
    await drag.moveTo(bounds.center);
    await tester.pump();
    final changed = _document(tester);
    expect(_component(changed).style.opacity, inExclusiveRange(0, 1));
    await tester.pump(const Duration(milliseconds: 900));
    expect(repository.saved, hasLength(1));
    await drag.up();
    await tester.pump();
    await _lateSlider(tester, oldSlider, changed);
    await tester.pump(const Duration(milliseconds: 799));
    expect(repository.saved, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(repository.saved, hasLength(2));
    expect(_content(repository.saved.last), _content(changed));
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, options);
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    await _tap(tester, _historyIcon(Icons.redo));
    _expectDocument(tester, options);
    await _tap(tester, _historyIcon(Icons.redo));
    _expectDocument(tester, changed);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('等待旧IO的autosave不能提交后来开始的新滑杆owner', (tester) async {
    final initial = _project();
    final repository = _DeferredRepository();
    final saveGate = Completer<void>();
    repository.saveGate = saveGate;
    addTearDown(() {
      if (!saveGate.isCompleted) saveGate.complete();
    });
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    await _tap(tester, find.byKey(_leadingKey));
    final options = _document(tester);
    // Quiet S1 begins real repository work and remains pending on the gate.
    await tester.pump(const Duration(milliseconds: 799));
    expect(repository.saved, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    expect(_content(repository.saved.single), _content(options));
    // A discrete edit rearms the timer. S2 then waits for S1 inside _save,
    // before B acquires slider ownership; cancelling a timer cannot cancel S2.
    await _tap(tester, find.widgetWithIcon(IconButton, Icons.format_bold));
    final beforeDrag = _document(tester);
    expect(_component(beforeDrag).style.bold, isTrue);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    final oldSlider = tester.widget<Slider>(find.byKey(_opacityKey));
    final drag = await _dragSlider(tester, _opacityKey);
    final transparent = _document(tester);
    expect(_component(transparent).style.opacity, 0);
    repository.saveGate = null;
    saveGate.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 900));
    expect(repository.saved, hasLength(1), reason: '等待旧IO的S2不能提交后来开始的B');
    _expectDocument(tester, transparent);
    expect(find.textContaining('未保存'), findsOneWidget);
    final bounds = tester.getRect(find.byKey(_opacityKey));
    await drag.moveTo(bounds.center);
    await tester.pump();
    final changed = _document(tester);
    expect(_component(changed).style.opacity, inExclusiveRange(0, 1));
    expect(_component(changed).leadingZero, isTrue);
    expect(_component(changed).style.bold, isTrue);
    await tester.pump(const Duration(milliseconds: 900));
    expect(repository.saved, hasLength(1));
    await drag.up();
    await tester.pump();
    await _lateSlider(tester, oldSlider, changed);
    await tester.pump(const Duration(milliseconds: 799));
    expect(repository.saved, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(repository.saved, hasLength(2));
    expect(_content(repository.saved.last), _content(changed));
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, beforeDrag);
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, options);
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    await _tap(tester, _historyIcon(Icons.redo));
    _expectDocument(tester, options);
    await _tap(tester, _historyIcon(Icons.redo));
    _expectDocument(tester, beforeDrag);
    await _tap(tester, _historyIcon(Icons.redo));
    _expectDocument(tester, changed);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('生命周期保存提交pending滑杆时结束owner并废弃旧指针回调', (tester) async {
    final initial = _project();
    final repository = _MemoryRepository();
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    final oldSlider = tester.widget<Slider>(find.byKey(_opacityKey));
    final drag = await _dragSlider(tester, _opacityKey);
    final snapshot = _document(tester);
    addTearDown(() {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(repository.saved, hasLength(1));
    expect(_content(repository.saved.single), _content(snapshot));
    await _lateSlider(tester, oldSlider, snapshot);
    await drag.moveBy(const Offset(160, 0));
    await tester.pump();
    _expectDocument(tester, snapshot);
    await drag.up();
    await tester.pump();
    _expectDocument(tester, snapshot);
    await tester.pump(const Duration(milliseconds: 900));
    expect(repository.saved, hasLength(1));
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, initial);
    expect(_undoEnabled(tester), isFalse);
    await _lateSlider(tester, oldSlider, initial);
    await _tap(tester, _historyIcon(Icons.redo));
    _expectDocument(tester, snapshot);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('数字选项与不透明度800ms自动保存真实JSON并由独立仓库重开', (tester) async {
    final root = await _diskRoot(tester);
    final initial = _project();
    final repository = await _seedDisk(tester, root, initial);
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    await _tap(tester, find.byKey(_leadingKey));
    await _editUnit(tester, '');
    await _selectStyle(tester, _b);
    await _tap(tester, find.byKey(_leadingKey));
    await _editUnit(tester, '步');
    await _selectStyle(tester, _a);
    final drag = await _dragSlider(tester, _opacityKey);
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
    await _waitWrites(tester, repository);
    final disk = (await tester.runAsync(() async {
      final fresh = MakerProjectRepository(rootDirectory: root);
      final project = (await fresh.load(initial.id))!;
      final manifest = jsonDecode(
        await File('${root.path}/${initial.id}/project.json').readAsString(),
      ) as Map<String, dynamic>;
      return (repository: fresh, project: project, manifest: manifest);
    }))!;
    expect(_content(disk.project), _content(changed));
    final jsonComponents = (disk.manifest['components'] as List<dynamic>)
        .cast<Map<String, dynamic>>();
    final jsonA = jsonComponents.singleWhere((c) => c['id'] == _a);
    final jsonB = jsonComponents.singleWhere((c) => c['id'] == _b);
    expect(jsonA['leadingZero'], isTrue);
    expect(jsonA['unitText'], '');
    expect((jsonA['style'] as Map<String, dynamic>)['opacity'], 0);
    expect(jsonB['leadingZero'], isTrue);
    expect(jsonB['unitText'], '步');
    await _close(tester);
    await _openEditor(tester, disk.project, disk.repository);
    await _selectStyle(tester, _a);
    expect(
      tester.widget<SwitchListTile>(find.byKey(_leadingKey)).value,
      isTrue,
    );
    expect(find.text('单位：不显示'), findsOneWidget);
    expect(tester.widget<Slider>(find.byKey(_opacityKey)).value, 0);
    await _selectStyle(tester, _b);
    expect(
      tester.widget<SwitchListTile>(find.byKey(_leadingKey)).value,
      isTrue,
    );
    expect(find.text('单位：步'), findsOneWidget);
    _expectDocument(tester, changed);
    expect(_undoEnabled(tester), isFalse);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('手动保存提交尚未释放的不透明度并重开，旧回调不能覆盖已保存选项', (tester) async {
    final root = await _diskRoot(tester);
    final initial = _project();
    final repository = await _seedDisk(tester, root, initial);
    await _openEditor(tester, initial, repository);
    await _selectStyle(tester, _a);
    await _tap(tester, find.byKey(_leadingKey));
    await _editUnit(tester, '电');
    final options = _document(tester);
    final oldSlider = tester.widget<Slider>(find.byKey(_opacityKey));
    final drag = await _dragSlider(tester, _opacityKey);
    final changed = _document(tester);
    await _tap(tester, find.widgetWithText(TextButton, '保存'));
    expect(repository.writes, hasLength(2));
    await _waitWrites(tester, repository);
    _expectDocument(tester, changed);
    await _lateSlider(tester, oldSlider, changed);
    await drag.moveBy(const Offset(160, 0));
    await tester.pump();
    _expectDocument(tester, changed);
    await drag.up();
    await tester.pump();
    _expectDocument(tester, changed);
    await _tap(tester, _historyIcon(Icons.undo));
    _expectDocument(tester, options);
    await _tap(tester, _historyIcon(Icons.redo));
    _expectDocument(tester, changed);
    await tester.pump(const Duration(milliseconds: 900));
    expect(repository.writes, hasLength(2));
    final disk = (await tester.runAsync(() async {
      final fresh = MakerProjectRepository(rootDirectory: root);
      return (repository: fresh, project: (await fresh.load(initial.id))!);
    }))!;
    expect(_content(disk.project), _content(changed));
    await _close(tester);
    await _openEditor(tester, disk.project, disk.repository);
    await _selectStyle(tester, _a);
    expect(
      tester.widget<SwitchListTile>(find.byKey(_leadingKey)).value,
      isTrue,
    );
    expect(find.text('单位：电'), findsOneWidget);
    expect(tester.widget<Slider>(find.byKey(_opacityKey)).value, 0);
    _expectDocument(tester, changed);
    expect(_undoEnabled(tester), isFalse);
    expect(_redoEnabled(tester), isFalse);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });
}
