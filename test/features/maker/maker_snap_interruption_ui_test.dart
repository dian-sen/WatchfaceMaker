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

const _a = 'interruption-a';
const _b = 'interruption-b';
const _profile = MakerDeviceProfiles.band8Pro;
const _guideX = ValueKey('maker-center-guide-x');
const _guideY = ValueKey('maker-center-guide-y');

// Geometry/history tests need no export assets or native codec work. The shared
// renderer's missing-background validation leaves the actual Editor UI active.
WatchfaceProject _project() {
  final base = WatchfaceProject.create(
    profile: _profile,
    id: 'snap-interruption',
    name: '拖动中断回归',
    template: MakerTemplate.blank,
    now: DateTime.utc(2026, 12, 2),
  );
  return base.copyWith(
    components: [
      MakerComponent(
        id: _a,
        type: MakerComponentType.text,
        layer: 1,
        text: 'A',
        rect: _center().copyWith(
          x: _center().x - 45.25,
          y: _center().y - 43.75,
        ),
        style: const MakerStyle(fontSize: 16),
      ),
      const MakerComponent(
        id: _b,
        type: MakerComponentType.text,
        layer: 2,
        text: 'B',
        rect: MakerRect(x: 14, y: 32, width: 60, height: 36),
        style: MakerStyle(fontSize: 16),
      ),
    ],
  );
}

MakerRect _center() => MakerRect(
  x: (_profile.width - 48) / 2,
  y: (_profile.height - 48) / 2,
  width: 48,
  height: 48,
);

class _MemoryRepository extends MakerProjectRepository {
  int assetReads = 0;
  final saved = <WatchfaceProject>[];

  @override
  Future<void> save(WatchfaceProject project) async => saved.add(project);

  @override
  Future<Uint8List?> readAsset(WatchfaceProject project, String assetId) async {
    assetReads++;
    throw StateError('无资源手势回归不应读取磁盘图片');
  }
}

MakerCanvas _canvas(WidgetTester tester) =>
    tester.widget<MakerCanvas>(find.byType(MakerCanvas));

WatchfaceProject _document(WidgetTester tester) => _canvas(tester).document;

MakerComponent _component(WatchfaceProject project, String id) =>
    project.components.firstWhere((component) => component.id == id);

Map<String, Object?> _content(WatchfaceProject project) =>
    project.toJson()..remove('updatedAt');

void _expectDocument(WidgetTester tester, WatchfaceProject expected) =>
    expect(_content(_document(tester)), _content(expected));

void _expectGuides({required bool shown}) {
  expect(find.byKey(_guideX), shown ? findsOneWidget : findsNothing);
  expect(find.byKey(_guideY), shown ? findsOneWidget : findsNothing);
}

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

// Never invoke an onPressed/onTap callback. Pointer 2 has its own gesture arena
// while pointer 1 stays captured by the canvas drag recognizer.
Future<void> _tapWithSecondPointer(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pump();
  expect(target.hitTestable(), findsOneWidget, reason: '目标必须在真实命中区域内');
  final tap = await tester.startGesture(tester.getCenter(target), pointer: 2);
  await tap.up();
  await tester.pump();
}

Future<_MemoryRepository> _openEditor(
  WidgetTester tester,
  WatchfaceProject project,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(800, 1200);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final repository = _MemoryRepository();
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
  await _tapWithSecondPointer(tester, find.text('图层'));
  await _tapWithSecondPointer(tester, _row(_a));
  expect(_canvas(tester).selectedId, _a);
  return repository;
}

Future<TestGesture> _dragAToCenter(WidgetTester tester) async {
  final paint = find.byWidgetPredicate(
    (widget) => widget is CustomPaint && widget.painter is MakerCanvasPainter,
  );
  expect(paint, findsOneWidget);
  final bounds = tester.getRect(paint);
  final rect = _component(_document(tester), _a).rect;
  final scale = bounds.width / _profile.width;
  final point =
      bounds.topLeft +
      Offset(rect.x + rect.width / 2, rect.y + rect.height / 2) * scale;
  final gesture = await tester.startGesture(point, pointer: 1);
  await gesture.moveBy(
    Offset(_center().x - rect.x, _center().y - rect.y) * scale,
  );
  await tester.pump();
  expect(
    _component(_document(tester), _a).rect.x,
    closeTo(_center().x, 0.000001),
  );
  expect(
    _component(_document(tester), _a).rect.y,
    closeTo(_center().y, 0.000001),
  );
  _expectGuides(shown: true);
  return gesture;
}

Future<void> _releaseAndClose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);

  for (final action in ['lock', 'hide', 'delete']) {
    testWidgets(
      'second pointer $action during snapped drag survives release and has ordered undo/redo',
      (tester) async {
        final initial = _project();
        final repository = await _openEditor(tester, initial);
        final drag = await _dragAToCenter(tester);
        final centered = _document(tester);
        switch (action) {
          case 'lock':
            await _tapWithSecondPointer(tester, _rowAction(_a, '锁定组件'));
            expect(_component(_document(tester), _a).locked, isTrue);
            break;
          case 'hide':
            await _tapWithSecondPointer(tester, _rowAction(_a, '隐藏组件'));
            expect(_component(_document(tester), _a).visible, isFalse);
            break;
          case 'delete':
            // Only the selected A row exposes its delete action. The text center
            // is inside that real TextButton, away from row lock/visibility icons.
            await _tapWithSecondPointer(tester, find.text('删除'));
            expect(
              _document(tester).components
                  .any((component) => component.id == _a),
              isFalse,
            );
            break;
        }
        final changed = _document(tester);
        _expectGuides(shown: false);
        await drag.moveBy(const Offset(31, 17));
        await tester.pump();
        _expectDocument(tester, changed);
        await drag.up();
        await tester.pump();
        _expectDocument(tester, changed);
        _expectGuides(shown: false);

        await _tapWithSecondPointer(tester, find.byTooltip('撤销'));
        _expectDocument(tester, centered);
        expect(_component(_document(tester), _a).locked, isFalse);
        expect(_component(_document(tester), _a).visible, isTrue);
        await _tapWithSecondPointer(tester, find.byTooltip('撤销'));
        _expectDocument(tester, initial);
        expect(_undoEnabled(tester), isFalse);
        expect(_redoEnabled(tester), isTrue);
        await _tapWithSecondPointer(tester, find.byTooltip('重做'));
        _expectDocument(tester, centered);
        await _tapWithSecondPointer(tester, find.byTooltip('重做'));
        _expectDocument(tester, changed);
        expect(_redoEnabled(tester), isFalse);
        expect(repository.assetReads, 0);
        await _releaseAndClose(tester);
      },
    );
  }

  testWidgets(
    'undo during pending drag commits then undoes drag without losing redo or earlier history',
    (tester) async {
      final initial = _project();
      final repository = await _openEditor(tester, initial);
      await _tapWithSecondPointer(tester, _rowAction(_b, '锁定组件'));
      final earlier = _document(tester);
      expect(_component(earlier, _b).locked, isTrue);
      expect(_undoEnabled(tester), isTrue);
      final drag = await _dragAToCenter(tester);
      final centered = _document(tester);
      await _tapWithSecondPointer(tester, find.byTooltip('撤销'));
      _expectDocument(tester, earlier);
      _expectGuides(shown: false);
      expect(_redoEnabled(tester), isTrue);
      await drag.moveBy(const Offset(37, 19));
      await tester.pump();
      _expectDocument(tester, earlier);
      await drag.up();
      await tester.pump();
      _expectDocument(tester, earlier);
      expect(_redoEnabled(tester), isTrue);
      await _tapWithSecondPointer(tester, find.byTooltip('重做'));
      _expectDocument(tester, centered);
      await _tapWithSecondPointer(tester, find.byTooltip('撤销'));
      _expectDocument(tester, earlier);
      await _tapWithSecondPointer(tester, find.byTooltip('撤销'));
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      await _tapWithSecondPointer(tester, find.byTooltip('重做'));
      _expectDocument(tester, earlier);
      await _tapWithSecondPointer(tester, find.byTooltip('重做'));
      _expectDocument(tester, centered);
      expect(_redoEnabled(tester), isFalse);
      expect(repository.assetReads, 0);
      await _releaseAndClose(tester);
    },
  );

  testWidgets(
    'selecting B during A drag immediately clears guides and old pointer cannot move either layer',
    (tester) async {
      final initial = _project();
      final repository = await _openEditor(tester, initial);
      final drag = await _dragAToCenter(tester);
      final centered = _document(tester);
      await _tapWithSecondPointer(tester, _row(_b));
      expect(_canvas(tester).selectedId, _b);
      _expectGuides(shown: false);
      _expectDocument(tester, centered);
      await drag.moveBy(const Offset(43, 21));
      await tester.pump();
      _expectDocument(tester, centered);
      expect(_canvas(tester).selectedId, _b);
      _expectGuides(shown: false);
      await drag.up();
      await tester.pump();
      _expectDocument(tester, centered);
      expect(
        _component(_document(tester), _b).rect.toJson(),
        _component(initial, _b).rect.toJson(),
      );
      await _tapWithSecondPointer(tester, find.byTooltip('撤销'));
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      await _tapWithSecondPointer(tester, find.byTooltip('重做'));
      _expectDocument(tester, centered);
      expect(_redoEnabled(tester), isFalse);
      expect(repository.assetReads, 0);
      await _releaseAndClose(tester);
    },
  );

  for (final finish in ['release', 'cancel', 'selection']) {
    testWidgets(
      'stationary clamped drag restores pending autosave on $finish',
      (tester) async {
        final base = _project();
        final initial = base.updateComponent(
          _component(base, _a).copyWith(rect: _center().copyWith(x: 0, y: 0)),
        );
        final repository = await _openEditor(tester, initial);
        await _tapWithSecondPointer(tester, _rowAction(_b, '锁定组件'));
        final dirty = _document(tester);
        expect(repository.saved, isEmpty);
        final paint = find.byWidgetPredicate(
          (widget) =>
              widget is CustomPaint && widget.painter is MakerCanvasPainter,
        );
        final bounds = tester.getRect(paint);
        final scale = bounds.width / _profile.width;
        final drag = await tester.startGesture(
          bounds.topLeft + Offset(24, 24) * scale,
          pointer: 1,
        );
        // Win the pan recognizer while the component remains clamped at (0, 0).
        await drag.moveBy(const Offset(-32, -32));
        await tester.pump();
        _expectDocument(tester, dirty);
        _expectGuides(shown: false);
        if (finish == 'selection') {
          await _tapWithSecondPointer(tester, _row(_b));
          expect(_canvas(tester).selectedId, _b);
          await drag.moveBy(const Offset(20, 20));
          await tester.pump();
          _expectDocument(tester, dirty);
          await drag.up();
        } else if (finish == 'cancel') {
          await drag.cancel();
        } else {
          await drag.up();
        }
        await tester.pump();
        _expectDocument(tester, dirty);
        await tester.pump(const Duration(milliseconds: 900));
        await tester.pump();
        expect(repository.saved, hasLength(1));
        expect(_content(repository.saved.single), _content(dirty));
        await _tapWithSecondPointer(tester, find.byTooltip('撤销'));
        _expectDocument(tester, initial);
        expect(_undoEnabled(tester), isFalse, reason: '无位移的手势不新增历史');
        await _tapWithSecondPointer(tester, find.byTooltip('重做'));
        _expectDocument(tester, dirty);
        await _releaseAndClose(tester);
      },
    );
  }

  testWidgets(
    'redo with pending drag preserves the new edit and cannot resurrect the abandoned history branch',
    (tester) async {
      final initial = _project();
      final repository = await _openEditor(tester, initial);
      await _tapWithSecondPointer(tester, _rowAction(_b, '锁定组件'));
      expect(_component(_document(tester), _b).locked, isTrue);
      await _tapWithSecondPointer(tester, find.byTooltip('撤销'));
      _expectDocument(tester, initial);
      expect(_redoEnabled(tester), isTrue);
      final drag = await _dragAToCenter(tester);
      final centered = _document(tester);
      // The toolbar still offers the previous redo while drag is uncommitted.
      // A real new edit branches history; committing it must discard that redo.
      expect(_redoEnabled(tester), isTrue);
      await _tapWithSecondPointer(tester, find.byTooltip('重做'));
      _expectDocument(tester, centered);
      expect(_component(_document(tester), _b).locked, isFalse);
      expect(_redoEnabled(tester), isFalse);
      _expectGuides(shown: false);
      await drag.moveBy(const Offset(29, 11));
      await tester.pump();
      _expectDocument(tester, centered);
      await drag.up();
      await tester.pump();
      _expectDocument(tester, centered);
      _expectGuides(shown: false);
      await _tapWithSecondPointer(tester, find.byTooltip('撤销'));
      _expectDocument(tester, initial);
      expect(_undoEnabled(tester), isFalse);
      await _tapWithSecondPointer(tester, find.byTooltip('重做'));
      _expectDocument(tester, centered);
      expect(_component(_document(tester), _b).locked, isFalse);
      expect(_redoEnabled(tester), isFalse);
      expect(repository.assetReads, 0);
      await _releaseAndClose(tester);
    },
  );
}
