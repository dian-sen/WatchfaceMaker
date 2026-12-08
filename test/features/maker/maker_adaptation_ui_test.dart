import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oronbox/src/app/app_localizations_delegates.dart';
import 'package:oronbox/src/app/generated/app_localizations.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_adapt_project_sheet.dart';
import 'package:oronbox/src/features/maker/presentation/maker_canvas.dart';
import 'package:oronbox/src/features/maker/presentation/maker_editor_page.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';
import 'package:oronbox/src/features/maker/presentation/maker_home_page.dart';

class _Repository extends MakerProjectRepository {
  List<WatchfaceProject> projects = [];
  Completer<void>? loadGate, copyGate, imageGate;
  bool failLoad = false, failCopy = false;
  int loadCalls = 0, copyCalls = 0, duplicateCalls = 0;
  int historyCalls = 0, deleteCalls = 0, reads = 0, completedReads = 0;
  WatchfaceProject? expected;
  MakerDeviceProfile? selected;
  Uint8List? imageBytes;
  Map<String, Uint8List> imageBytesById = {};

  @override
  Future<List<WatchfaceProject>> listProjects() async => List.of(projects);

  @override
  Future<WatchfaceProject?> load(String id) async {
    loadCalls++;
    await loadGate?.future;
    if (failLoad) throw StateError('load failed');
    return projects.where((project) => project.id == id).firstOrNull;
  }

  @override
  Future<WatchfaceProject> duplicateForProfile(
    String id, {
    required MakerDeviceProfile profile,
    WatchfaceProject? expectedSource,
  }) async {
    copyCalls++;
    expected = expectedSource;
    selected = profile;
    await copyGate?.future;
    if (failCopy) throw const FormatException('原作品已变化，请重新打开适配预览');
    final copy = expectedSource!
        .adaptToProfile(profile)
        .copyWith(id: 'adapted-copy', name: '适配后的作品');
    projects = [...projects, copy];
    return copy;
  }

  @override
  Future<WatchfaceProject> duplicate(String id) async {
    duplicateCalls++;
    throw StateError('unexpected duplicate');
  }

  @override
  Future<List<MakerRestorePoint>> listRestorePoints(String id) async {
    historyCalls++;
    return [];
  }

  @override
  Future<void> delete(String id) async => deleteCalls++;

  @override
  Future<Uint8List?> readAsset(WatchfaceProject project, String assetId) async {
    reads++;
    await imageGate?.future;
    completedReads++;
    return imageBytesById[assetId] ?? imageBytes;
  }
}

WatchfaceProject _project() {
  final base = WatchfaceProject.create(
    id: 'adapt-ui',
    name: '跨机型适配测试作品',
    profile: MakerDeviceProfiles.band9Pro,
    template: MakerTemplate.blank,
    now: DateTime.utc(2026, 12, 1),
  );
  return base.addComponent(
    MakerComponent.create(
      type: MakerComponentType.time,
      profile: base.profile,
    ).copyWith(
      id: 'clock',
      rect: const MakerRect(x: 12.25, y: 48.5, width: 240, height: 64),
      style: const MakerStyle(fontSize: 24, cornerRadius: 2.25),
    ),
  );
}

Future<void> _home(WidgetTester tester, _Repository repository) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(360, 900);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh'),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MakerHomePage(repository: repository),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _menu() => find.byKey(const ValueKey('maker-project-menu-adapt-ui'));
Finder _create() => find.byKey(const ValueKey('maker-adapt-create'));
Finder _cancel() => find.byKey(const ValueKey('maker-adapt-cancel'));
MakerCanvas _canvas(WidgetTester tester) => tester.widget<MakerCanvas>(
  find.byKey(const ValueKey('maker-adapt-preview')),
);

Future<void> _open(WidgetTester tester) async {
  await tester.tap(_menu());
  await tester.pumpAndSettle();
  await tester.tap(find.text('适配到其他机型'));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

Future<void> _engine(WidgetTester tester, bool Function() ready) async {
  // Flush a target selection before checking: the previous Canvas is still
  // mounted until its scheduled frame, so existence alone can report stale ready.
  await tester.pump();
  for (var i = 0; i < 400 && !ready(); i++) {
    await tester.pump(const Duration(milliseconds: 25));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  await tester.pump();
  expect(
    ready(),
    isTrue,
    reason: find
        .byType(Text)
        .evaluate()
        .map((element) {
          final text = element.widget as Text;
          return text.data ?? text.textSpan?.toPlainText() ?? '';
        })
        .join(' | '),
  );
}

MakerCanvasPainter _painter(WidgetTester tester) =>
    tester
            .widget<CustomPaint>(
              find.descendant(
                of: find.byKey(const ValueKey('maker-adapt-preview')),
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is CustomPaint &&
                      widget.painter is MakerCanvasPainter,
                ),
              ),
            )
            .painter!
        as MakerCanvasPainter;

List<ui.Image> _trackImages() {
  final images = <ui.Image>[];
  final previous = ui.Image.onCreate;
  ui.Image.onCreate = (image) {
    previous?.call(image);
    images.add(image);
  };
  addTearDown(() => ui.Image.onCreate = previous);
  return images;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);

  testWidgets(
    'adaptation at 360px previews all target canvases and cancels without writes',
    (tester) async {
      final original = _project();
      final before = jsonEncode(original.toJson());
      final repository = _Repository()..projects = [original];
      await _home(tester, repository);
      await _open(tester);
      expect(
        find.byKey(const ValueKey('maker-adapt-target-band9pro')),
        findsNothing,
      );
      for (final target in MakerDeviceProfiles.all.where(
        (p) => p.id != original.profile.id,
      )) {
        await _tap(
          tester,
          find.byKey(ValueKey('maker-adapt-target-${target.id}')),
        );
        final preview = _canvas(tester).document;
        expect(preview.profile.toJson(), target.toJson());
        final actual = preview.components.firstWhere((c) => c.id == 'clock');
        final expected = original
            .adaptToProfile(target)
            .components
            .firstWhere((c) => c.id == 'clock');
        expect(actual.toJson(), expected.toJson());
        expect(
          find.text('${target.width} × ${target.height} 像素'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      }
      expect(find.text('仅编辑与预览，不能导出候选 BIN。'), findsOneWidget);
      await _tap(tester, _cancel());
      expect(repository.copyCalls, 0);
      expect(jsonEncode(original.toJson()), before);
      expect(tester.widget<PopupMenuButton<String>>(_menu()).enabled, isTrue);
      expect(find.byType(MakerEditorPage), findsNothing);
      await _close(tester);
    },
  );

  testWidgets(
    'adaptation locks stale callbacks from source loading through copy and reload',
    (tester) async {
      final original = _project();
      final repository = _Repository()
        ..projects = [original]
        ..loadGate = Completer<void>()
        ..copyGate = Completer<void>();
      await _home(tester, repository);
      final staleMenu = tester
          .widget<PopupMenuButton<String>>(_menu())
          .onSelected!;
      final staleOpen = tester
          .widget<ListTile>(find.widgetWithText(ListTile, original.name))
          .onTap!;
      final staleNew = tester
          .widget<FloatingActionButton>(find.byType(FloatingActionButton))
          .onPressed!;
      staleMenu('adapt');
      staleMenu('adapt');
      staleMenu('duplicate');
      staleMenu('restore');
      staleMenu('delete');
      staleOpen();
      staleNew();
      await tester.pumpAndSettle();
      expect(repository.loadCalls, 1);
      expect(
        repository.duplicateCalls +
            repository.historyCalls +
            repository.deleteCalls,
        0,
      );
      repository.loadGate!.complete();
      await tester.pumpAndSettle();
      await _tap(
        tester,
        find.byKey(const ValueKey('maker-adapt-target-band10')),
      );
      final preview = _canvas(tester).document;
      await tester.ensureVisible(_create());
      final staleCreate = tester.widget<FilledButton>(_create()).onPressed!;
      final staleCancel = tester.widget<TextButton>(_cancel()).onPressed!;
      staleCreate();
      staleCreate();
      staleCancel();
      await tester.pumpAndSettle();
      staleMenu('adapt');
      staleMenu('duplicate');
      staleMenu('restore');
      staleMenu('delete');
      staleOpen();
      staleNew();
      await tester.pumpAndSettle();
      expect(repository.copyCalls, 1);
      expect(repository.loadCalls, 1);
      expect(
        repository.duplicateCalls +
            repository.historyCalls +
            repository.deleteCalls,
        0,
      );
      expect(repository.expected!.toJson(), original.toJson());
      expect(repository.selected!.id, 'band10');
      expect(
        repository.expected!
            .adaptToProfile(repository.selected!)
            .components
            .map((c) => c.toJson()),
        preview.components.map((c) => c.toJson()),
      );
      repository.copyGate!.complete();
      await tester.pumpAndSettle();
      expect(repository.projects, hasLength(2));
      expect(find.byType(MakerHomePage), findsOneWidget);
      expect(find.byType(MakerEditorPage), findsNothing);
      expect(find.text('适配后的作品'), findsOneWidget);
      expect(tester.widget<PopupMenuButton<String>>(_menu()).enabled, isTrue);
      expect(tester.takeException(), isNull);
      await _close(tester);
    },
  );

  for (final missing in [false, true]) {
    testWidgets(
      'adaptation source ${missing ? "missing" : "load failure"} releases busy and permits retry',
      (tester) async {
        final original = _project();
        final repository = _Repository()..projects = [original];
        await _home(tester, repository);
        if (missing) {
          repository.projects = [];
        } else {
          repository.failLoad = true;
        }
        await _open(tester);
        expect(find.byType(MakerAdaptProjectSheet), findsNothing);
        expect(repository.copyCalls, 0);
        expect(tester.widget<PopupMenuButton<String>>(_menu()).enabled, isTrue);
        repository.projects = [original];
        repository.failLoad = false;
        await _open(tester);
        expect(find.byType(MakerAdaptProjectSheet), findsOneWidget);
        await _tap(tester, _cancel());
        expect(repository.loadCalls, 2);
        expect(tester.takeException(), isNull);
        await _close(tester);
      },
    );
  }

  testWidgets('adaptation write failure retains source and permits retry', (
    tester,
  ) async {
    final original = _project();
    final repository = _Repository()
      ..projects = [original]
      ..failCopy = true;
    await _home(tester, repository);
    await _open(tester);
    await _tap(tester, _create());
    expect(find.textContaining('原作品已变化'), findsOneWidget);
    expect(repository.projects.single.toJson(), original.toJson());
    expect(tester.widget<PopupMenuButton<String>>(_menu()).enabled, isTrue);
    repository.failCopy = false;
    await _open(tester);
    await _tap(tester, _create());
    expect(repository.copyCalls, 2);
    expect(repository.projects, hasLength(2));
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  for (final duringCopy in [false, true]) {
    testWidgets(
      'adaptation unmount during ${duringCopy ? "copy" : "source loading"} is safe',
      (tester) async {
        final repository = _Repository()..projects = [_project()];
        if (duringCopy) {
          repository.copyGate = Completer<void>();
        } else {
          repository.loadGate = Completer<void>();
        }
        await _home(tester, repository);
        await _open(tester);
        if (duringCopy) {
          await _tap(tester, _create());
        }
        await _close(tester);
        if (duringCopy) {
          repository.copyGate!.complete();
        } else {
          repository.loadGate!.complete();
        }
        await tester.pumpAndSettle();
        expect(repository.copyCalls, duringCopy ? 1 : 0);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'adaptation rejects stale create callbacks before and after the next target is ready',
    (tester) async {
      final repository = _Repository()..projects = [_project()];
      await _home(tester, repository);
      await _open(tester);
      expect(_canvas(tester).document.profile.id, 'band8pro');
      final staleCreate = tester.widget<FilledButton>(_create()).onPressed!;
      final target = find.byKey(const ValueKey('maker-adapt-target-band10'));
      await tester.ensureVisible(target);
      await tester.tap(target);
      staleCreate(); // State changed, but the old button is still on screen.
      await tester.pumpAndSettle();
      expect(repository.copyCalls, 0);
      expect(_canvas(tester).document.profile.id, 'band10');
      expect(tester.widget<FilledButton>(_create()).onPressed, isNotNull);
      staleCreate(); // A new valid preview must not revive an old revision.
      await tester.pump();
      expect(repository.copyCalls, 0);
      await _tap(tester, _create());
      expect(repository.copyCalls, 1);
      expect(repository.selected!.id, 'band10');
      expect(find.byType(MakerAdaptProjectSheet), findsNothing);
      staleCreate(); // Disposed route callbacks must also be harmless.
      await tester.pump();
      expect(repository.copyCalls, 1);
      expect(tester.takeException(), isNull);
      await _close(tester);
    },
  );

  for (final unmountHome in [false, true]) {
    testWidgets(
      'adaptation ${unmountHome ? "unmounts" : "cancels"} during native rendering and releases image handles',
      (tester) async {
        final base = _project();
        final source = base.copyWith(
          components: [
            for (final component in base.components)
              component.copyWith(
                style: component.style.copyWith(cornerRadius: 0),
              ),
          ],
        );
        final repository = _Repository()..projects = [source];
        await _home(tester, repository);
        await tester.tap(_menu());
        await tester.pumpAndSettle();
        final images = _trackImages();
        await tester.tap(find.text('适配到其他机型'));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('maker-adapt-preview')),
          findsOneWidget,
        );
        expect(
          _painter(tester).previewImage,
          isNull,
          reason: 'Close while the native resource raster has not published a preview',
        );
        final staleCancel = tester.widget<TextButton>(_cancel()).onPressed!;
        final staleTarget = tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('maker-adapt-target-band10')),
            )
            .onSelected!;
        if (unmountHome) {
          await _close(tester);
        } else {
          staleCancel();
          await tester.pumpAndSettle();
          expect(find.byType(MakerHomePage), findsOneWidget);
          expect(
            tester.widget<PopupMenuButton<String>>(_menu()).enabled,
            isTrue,
          );
        }
        var lastCount = -1;
        var settled = 0;
        await _engine(tester, () {
          settled =
              images.isNotEmpty &&
                  images.length == lastCount &&
                  images.every((image) => image.debugDisposed)
              ? settled + 1
              : 0;
          lastCount = images.length;
          return settled >= 5;
        });
        staleCancel();
        staleTarget(true);
        await tester.pump();
        expect(find.byType(MakerAdaptProjectSheet), findsNothing);
        expect(repository.copyCalls, 0);
        expect(images, isNotEmpty);
        expect(images.every((image) => image.debugDisposed), isTrue);
        expect(tester.takeException(), isNull);
        if (!unmountHome) await _close(tester);
      },
    );
  }

  testWidgets(
    'adaptation rejects an unrepresentable target without creating a copy',
    (tester) async {
      final base = _project();
      final clock = base.components.firstWhere((c) => c.id == 'clock');
      final source = base.updateComponent(
        clock.copyWith(style: clock.style.copyWith(fontSize: 1)),
      );
      final repository = _Repository()..projects = [source];
      await _home(tester, repository);
      await _open(tester);
      final staleCreate = tester.widget<FilledButton>(_create()).onPressed!;
      final target = find.byKey(const ValueKey('maker-adapt-target-band10'));
      await tester.ensureVisible(target);
      await tester.tap(target);
      staleCreate();
      await tester.pumpAndSettle();
      staleCreate();
      await tester.pump();
      expect(find.textContaining('无法适配：'), findsOneWidget);
      expect(tester.widget<FilledButton>(_create()).onPressed, isNull);
      expect(repository.copyCalls, 0);
      await _tap(tester, _cancel());
      expect(tester.takeException(), isNull);
      await _close(tester);
    },
  );

  testWidgets(
    'adaptation photo budget is isolated per target and recovers after an oversized target',
    (tester) async {
      final assets = <MakerAsset>[];
      final photoBytes = <String, Uint8List>{};
      for (var i = 0; i < 5; i++) {
        final png = await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          final canvas = ui.Canvas(recorder);
          canvas.drawRect(
            const ui.Rect.fromLTWH(0, 0, 2000, 2000),
            ui.Paint()..color = Color(0xFF234567 + i * 0x010101),
          );
          final picture = recorder.endRecording();
          try {
            final image = await picture.toImage(2000, 2000);
            try {
              final data = (await image.toByteData(
                format: ui.ImageByteFormat.png,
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
        final hash = crypto.sha256.convert(png!).toString();
        final asset = MakerAsset(
          id: 'photo-$i',
          path: 'assets/$hash.png',
          mimeType: 'image/png',
          bytes: png.length,
          sha256: hash,
          width: 2000,
          height: 2000,
        );
        assets.add(asset);
        photoBytes[asset.id] = png;
      }
      expect(assets.map((asset) => asset.path).toSet(), hasLength(5));
      final base = WatchfaceProject.create(
        id: 'adapt-ui',
        name: '五照片预算',
        profile: MakerDeviceProfiles.band8,
        template: MakerTemplate.blank,
      );
      final source = base.copyWith(
        assets: assets,
        components: [
          ...base.components,
          for (final asset in assets)
            MakerComponent(
              id: asset.id,
              type: MakerComponentType.image,
              rect: const MakerRect(x: 40, y: 90, width: 100, height: 300),
              assetId: asset.id,
              crop: const MakerImageCrop(zoom: 4),
            ),
        ],
      );
      final repository = _Repository()
        ..projects = [source]
        ..imageBytesById = photoBytes;
      await _home(tester, repository);
      await tester.tap(_menu());
      await tester.pumpAndSettle();
      await tester.tap(find.text('适配到其他机型'));
      await _engine(
        tester,
        () => find
            .byKey(const ValueKey('maker-adapt-preview'))
            .evaluate()
            .isNotEmpty,
      );
      expect(_canvas(tester).document.profile.id, 'band8pro');
      expect(
        _canvas(tester).images.values
            .fold<int>(0, (sum, image) => sum + image.width * image.height),
        6914880,
      );
      expect(tester.widget<FilledButton>(_create()).onPressed, isNotNull);
      expect(repository.reads, 5);
      final staleCreate = tester.widget<FilledButton>(_create()).onPressed!;
      final previousImages = _canvas(tester).images.values.toList();
      var target = find.byKey(const ValueKey('maker-adapt-target-band10'));
      await tester.ensureVisible(target);
      await tester.tap(target);
      staleCreate();
      await _engine(
        tester,
        () => find.textContaining('适配预览照片总像素过多').evaluate().isNotEmpty,
      );
      expect(tester.widget<FilledButton>(_create()).onPressed, isNull);
      staleCreate();
      await tester.pump();
      expect(repository.copyCalls, 0);
      expect(repository.reads, 5);
      expect(previousImages.every((image) => image.debugDisposed), isTrue);
      target = find.byKey(const ValueKey('maker-adapt-target-band9'));
      await tester.ensureVisible(target);
      await tester.tap(target);
      await _engine(
        tester,
        () => find
            .byKey(const ValueKey('maker-adapt-preview'))
            .evaluate()
            .isNotEmpty,
      );
      expect(
        _canvas(tester).images.values
            .fold<int>(0, (sum, image) => sum + image.width * image.height),
        7200000,
      );
      expect(tester.widget<FilledButton>(_create()).onPressed, isNotNull);
      expect(repository.reads, 10);
      staleCreate();
      await tester.pump();
      expect(repository.copyCalls, 0);
      await _tap(tester, _create());
      expect(repository.copyCalls, 1);
      expect(repository.selected!.id, 'band9');
      expect(tester.takeException(), isNull);
      await _close(tester);
    },
  );

  testWidgets(
    'adaptation shows decoded photo pixels at the latest target and disposes pending loads',
    (tester) async {
      final png = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        canvas.drawRect(
          const ui.Rect.fromLTWH(0, 0, 48, 64),
          ui.Paint()..color = const Color(0xFF123456),
        );
        canvas.drawRect(
          const ui.Rect.fromLTWH(0, 0, 24, 64),
          ui.Paint()..color = const Color(0xFFCC6633),
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(48, 64);
        try {
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!;
          return Uint8List.fromList(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          );
        } finally {
          image.dispose();
          picture.dispose();
        }
      });
      final asset = MakerAsset(
        id: 'photo',
        path: 'assets/${crypto.sha256.convert(png!).toString()}.png',
        mimeType: 'image/png',
        bytes: png.length,
        sha256: crypto.sha256.convert(png).toString(),
        width: 48,
        height: 64,
      );
      final base = _project();
      final source = base.copyWith(
        assets: [asset],
        components: [
          for (final c in base.components)
            if (c.type == MakerComponentType.background)
              c.copyWith(
                assetId: asset.id,
                crop: const MakerImageCrop(zoom: 1.5, x: .2, y: .8),
              )
            else
              c.copyWith(style: c.style.copyWith(cornerRadius: 0)),
        ],
      );
      final repository = _Repository()
        ..projects = [source]
        ..imageBytes = png
        ..imageGate = Completer<void>();
      await _home(tester, repository);
      await tester.tap(_menu());
      await tester.pumpAndSettle();
      await tester.tap(find.text('适配到其他机型'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(tester.widget<FilledButton>(_create()).onPressed, isNull);
      expect(repository.reads, 1);
      // The first asset read is still pending: two newer revisions must
      // supersede it before any old decoded photo can be published.
      await tester.tap(find.byKey(const ValueKey('maker-adapt-target-band10')));
      await tester.tap(find.byKey(const ValueKey('maker-adapt-target-band11')));
      repository.imageGate!.complete();
      await _engine(
        tester,
        () => find
            .byKey(const ValueKey('maker-adapt-preview'))
            .evaluate()
            .isNotEmpty,
      );
      expect(_canvas(tester).document.profile.id, 'band11');
      expect(_canvas(tester).images.keys, [asset.id]);
      expect(repository.reads, 2);
      for (final id in ['band10', 'band8', 'band11', 'band10']) {
        final previousImages = _canvas(tester).images.values.toList();
        final target = find.byKey(ValueKey('maker-adapt-target-$id'));
        await tester.ensureVisible(target);
        await tester.tap(target);
        await _engine(
          tester,
          () => find
              .byKey(const ValueKey('maker-adapt-preview'))
              .evaluate()
              .isNotEmpty,
        );
        expect(_canvas(tester).document.profile.id, id);
        expect(previousImages.every((image) => image.debugDisposed), isTrue);
      }
      await _engine(tester, () => _painter(tester).previewImage != null);
      final painted = _painter(tester).previewImage!.clone();
      final actual = await tester.runAsync(() async {
        try {
          final data = (await painted.toByteData(
            format: ui.ImageByteFormat.rawStraightRgba,
          ))!;
          return Uint8List.fromList(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          );
        } finally {
          painted.dispose();
        }
      });
      final preview = _canvas(tester);
      final expected = await tester.runAsync(
        () => MakerSceneRasterizer.rasterize(
          preview.document,
          nativeId: '123456789',
          images: preview.images,
          previewData: preview.data,
        ),
      );
      expect(actual, orderedEquals(expected!.preview.rgba));
      expect(repository.reads, 6);
      await _tap(tester, _cancel());
      for (final unmountHome in [false, true]) {
        repository.imageGate = Completer<void>();
        await tester.tap(_menu());
        await tester.pumpAndSettle();
        await tester.tap(find.text('适配到其他机型'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
        expect(repository.completedReads, repository.reads - 1);
        final staleCancel = tester.widget<TextButton>(_cancel()).onPressed!;
        final staleTarget = tester
            .widget<ChoiceChip>(
              find.byKey(const ValueKey('maker-adapt-target-band10')),
            )
            .onSelected!;
        if (unmountHome) {
          await _close(tester);
        } else {
          await _tap(tester, _cancel());
          expect(find.byType(MakerHomePage), findsOneWidget);
          expect(
            tester.widget<PopupMenuButton<String>>(_menu()).enabled,
            isTrue,
          );
        }
        repository.imageGate!.complete();
        await _engine(
          tester,
          () => repository.completedReads == repository.reads,
        );
        staleCancel();
        staleTarget(true);
        await tester.pump();
        expect(find.byType(MakerAdaptProjectSheet), findsNothing);
        expect(repository.copyCalls, 0);
        expect(tester.takeException(), isNull);
      }
    },
  );
}
