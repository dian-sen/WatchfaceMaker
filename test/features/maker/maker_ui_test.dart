import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:cross_file/cross_file.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/rendering.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';
import 'package:oronbox/src/features/maker/compiler/maker_bin_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_renderer.dart';
import 'package:oronbox/src/features/maker/compiler/maker_scene_rasterizer.dart';
import 'package:oronbox/src/features/maker/presentation/maker_bin_export_page.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_inspector.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_input.dart';
import 'package:oronbox/src/features/maker/compiler/native_scene_compiler.dart';
import 'package:oronbox/src/features/maker/compiler/native_face_input.dart';
import 'package:oronbox/src/features/maker/presentation/maker_research_preview_page.dart';
import 'package:oronbox/src/app/app_localizations_delegates.dart';
import 'package:oronbox/src/app/generated/app_localizations.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_canvas.dart';
import 'package:oronbox/src/features/maker/presentation/maker_crop_page.dart';
import 'package:oronbox/src/features/maker/presentation/maker_editor_page.dart';
import 'package:oronbox/src/features/maker/presentation/maker_home_page.dart';

class _Repository extends MakerProjectRepository {
  final List<WatchfaceProject> saved = [];
  List<WatchfaceProject> projects = [];
  Completer<void>? saveGate;
  Completer<Uint8List?>? imageGate;
  final Map<String, Uint8List> imageBytesById = {};
  bool failSave = false;
  bool failDuplicate = false;
  Completer<void>? duplicateGate;
  int duplicateCalls = 0;
  Completer<void>? loadGate;
  int loadCalls = 0;
  bool failLoad = false;
  Completer<void>? deleteGate;
  int deleteCalls = 0;
  List<MakerRestorePoint> restorePoints = [];
  Completer<void>? historyGate;
  Completer<void>? restoreGate;
  bool failHistory = false;
  bool failRestore = false;
  int historyCalls = 0;
  int restoreCalls = 0;
  String? restoredPointId;

  @override
  Future<List<MakerRestorePoint>> listRestorePoints(String id) async {
    historyCalls++;
    await historyGate?.future;
    if (failHistory) throw StateError('test history failure');
    return restorePoints;
  }

  @override
  Future<WatchfaceProject> restorePoint(String id, String pointId) async {
    restoreCalls++;
    restoredPointId = pointId;
    await restoreGate?.future;
    if (failRestore) throw const FormatException('恢复点已变化或不可用，请重新打开恢复列表');
    final point = restorePoints.firstWhere((point) => point.id == pointId);
    final restored = point.project.copyWith(updatedAt: DateTime.now().toUtc());
    projects = [
      for (final p in projects)
        if (p.id == id) restored else p,
    ];
    return restored;
  }

  @override
  Future<WatchfaceProject> duplicate(String id) async {
    duplicateCalls++;
    await duplicateGate?.future;
    if (failDuplicate) throw StateError('test duplicate failure');
    final copy = projects
        .firstWhere((p) => p.id == id)
        .copyWith(id: 'copied-ui-project', name: '测试作品 副本');
    projects = [...projects, copy];
    return copy;
  }

  int reads = 0;
  Uint8List? storedImage;
  Uint8List? exportedJsonBytes;
  WatchfaceProject? exportedJsonProject;
  Uint8List? importedBytes;

  @override
  Future<Uint8List> exportProjectJson(WatchfaceProject project) async {
    exportedJsonProject = project;
    return exportedJsonBytes ?? Uint8List(0);
  }

  @override
  Future<WatchfaceProject> importProject(Uint8List bytes) async {
    importedBytes = Uint8List.fromList(bytes);
    return _project().copyWith(id: 'imported-ui-project');
  }

  @override
  Future<WatchfaceProject> addImage(
    WatchfaceProject project,
    Uint8List bytes, {
    String fileName = 'image',
  }) async {
    storedImage = Uint8List.fromList(bytes);
    final hash = crypto.sha256.convert(bytes).toString();
    final asset = MakerAsset(
      id: 'picked-photo',
      path: 'assets/$hash.png',
      mimeType: 'image/png',
      bytes: bytes.length,
      sha256: hash,
      width: 1,
      height: 1,
    );
    return project.copyWith(assets: [...project.assets, asset]);
  }

  @override
  Future<List<WatchfaceProject>> listProjects() async => projects;

  @override
  Future<WatchfaceProject?> load(String id) async {
    loadCalls++;
    await loadGate?.future;
    if (failLoad) throw StateError('test load failure');
    return projects.where((p) => p.id == id).firstOrNull;
  }

  @override
  Future<void> delete(String id) async {
    deleteCalls++;
    await deleteGate?.future;
    projects = projects.where((p) => p.id != id).toList();
  }

  @override
  Future<void> save(WatchfaceProject project) async {
    saved.add(project);
    await saveGate?.future;
    if (failSave) throw StateError('test save failure');
  }

  @override
  Future<Uint8List?> readAsset(WatchfaceProject project, String assetId) {
    reads++;
    final bytes = imageBytesById[assetId];
    return bytes == null ? imageGate!.future : Future.value(bytes);
  }
}

base class _Picked extends PlatformFile {
  _Picked(this.data, {this.fileName = 'photo.png'})
    : uri = Uri.file('/test/$fileName');
  final Uint8List data;
  final String fileName;
  @override
  final Uri uri;
  @override
  String get name => fileName;
  @override
  XFile get xFile => XFile.fromData(
    data,
    name: fileName,
    mimeType: 'application/octet-stream',
  );
  @override
  int? lengthSync() => data.length;
  @override
  Future<int?> length() async => data.length;
  @override
  Future<Uint8List> readAsBytes() async => data;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(data);
}

class _SavedFile {
  _SavedFile(this.fileName, this.mimeType, Uint8List data)
    : bytes = Uint8List.fromList(data);

  final String fileName;
  final String mimeType;
  final Uint8List bytes;
}

class _Picker extends FilePickerPlatform {
  int pickCount = 0;
  FileType? lastType;
  List<String>? lastAllowedExtensions;
  Uint8List? picked;
  PlatformFile? pickedFile;
  String pickedName = 'photo.png';
  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    pickCount++;
    lastType = type;
    lastAllowedExtensions = allowedExtensions;
    return pickedFile ??
        (picked == null ? null : _Picked(picked!, fileName: pickedName));
  }

  Uint8List? bytes;
  String? fileName;
  String? mimeType;
  bool cancelSave = false;
  Object? saveError;
  final List<_SavedFile> saveAttempts = [];
  final List<_SavedFile> savedFiles = [];

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    this.bytes = bytes;
    this.fileName = fileName;
    this.mimeType = mimeType;
    final attempt = _SavedFile(fileName, mimeType, bytes);
    saveAttempts.add(attempt);
    if (saveError != null) throw saveError!;
    if (cancelSave) return null;
    savedFiles.add(attempt);
    return Uri.parse('file:///test/$fileName');
  }
}

WatchfaceProject _project() => WatchfaceProject.create(
  profile: MakerDeviceProfiles.band9,
  name: '测试作品',
  id: 'ui-test',
);

Future<void> _editor(
  WidgetTester tester,
  _Repository repository, {
  WatchfaceProject? project,
  bool isNew = false,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh'),
      localizationsDelegates: appLocalizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: MakerEditorPage(
        project: project ?? _project(),
        repository: repository,
        isNew: isNew,
      ),
    ),
  );
  await tester.pump();
}

MakerCanvas _canvas(WidgetTester tester) =>
    tester.widget<MakerCanvas>(find.byType(MakerCanvas));

Future<void> _addDate(WidgetTester tester) async {
  await tester.tap(find.text('添加'));
  await tester.pump();
  await tester.tap(find.widgetWithText(ActionChip, '日期'));
  await tester.pump();
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

WatchfaceProject _candidateProject(MakerDeviceProfile profile) =>
    WatchfaceProject.create(
      profile: profile,
      name: '候选测试',
      id: 'ui-${profile.id}',
      now: DateTime.utc(2026, 6, 18),
    );

void _binTestViewport(WidgetTester tester) {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(800, 1800);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpEngineUntil(
  WidgetTester tester,
  bool Function() ready, {
  required String reason,
}) async {
  // Codecs and PNG encoding advance outside the widget test's fake clock.
  for (var i = 0; i < 400 && !ready(); i++) {
    await tester.pump(const Duration(milliseconds: 25));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  await tester.pump();
  expect(ready(), isTrue, reason: reason);
}

Future<Uint8List> _solidPng(WidgetTester tester, Color color) async {
  final bytes = await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(color, BlendMode.src);
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(2000, 2000);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return Uint8List.fromList(
          data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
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

Future<({WatchfaceProject project, _Repository repository, List<String> ids})>
_largePhotoProject(
  WidgetTester tester, {
  required List<(String, double)> photos,
}) async {
  final assets = <MakerAsset>[];
  final bytesById = <String, Uint8List>{};
  final components = <MakerComponent>[];
  final base = WatchfaceProject.create(
    profile: MakerDeviceProfiles.band8Pro,
    template: MakerTemplate.blank,
    name: '照片缓存回归',
  );
  for (var i = 0; i < photos.length; i++) {
    final (id, zoom) = photos[i];
    final png = await _solidPng(
      tester,
      Color(0xFF000000 | ((i + 1) * 0x00010101)),
    );
    final hash = crypto.sha256.convert(png).toString();
    assets.add(
      MakerAsset(
        id: id,
        path: 'assets/$hash.png',
        mimeType: 'image/png',
        bytes: png.length,
        sha256: hash,
        width: 2000,
        height: 2000,
      ),
    );
    bytesById[id] = png;
    components.add(
      MakerComponent.create(
        type: MakerComponentType.image,
        profile: base.profile,
        layer: i + 1,
      ).copyWith(
        assetId: id,
        crop: MakerImageCrop(zoom: zoom),
        rect: const MakerRect(x: 0, y: 0, width: 336, height: 480),
      ),
    );
  }
  final repository = _Repository()..imageBytesById.addAll(bytesById);
  return (
    project: base.copyWith(
      assets: assets,
      components: [...base.components, ...components],
    ),
    repository: repository,
    ids: photos.map((photo) => photo.$1).toList(),
  );
}

Finder _dimensionSlider(double max) => find.byWidgetPredicate(
  (widget) => widget is Slider && widget.min == 24 && widget.max == max,
);

Future<void> _dragSliderToEdge(
  WidgetTester tester,
  Finder slider, {
  required bool toMax,
}) async {
  await tester.ensureVisible(slider);
  await tester.pumpAndSettle();
  final distance = tester.getSize(slider).width + 100;
  await tester.dragFrom(
    tester.getCenter(slider),
    Offset(toMax ? distance : -distance, 0),
  );
  await tester.pump();
}

Future<void> _selectPhotoLayer(WidgetTester tester, int rowFromTop) async {
  await tester.tap(find.text('图层'));
  await tester.pumpAndSettle();
  final photo = find.widgetWithText(ListTile, '图片').at(rowFromTop);
  await tester.ensureVisible(photo);
  await tester.tap(photo);
  await tester.pumpAndSettle();
  await tester.tap(find.text('样式'));
  await tester.pumpAndSettle();
}

Future<void> _setSelectedPhotoZoom(
  WidgetTester tester, {
  required bool toMax,
}) async {
  final cropButton = find.text('调整取景');
  await tester.ensureVisible(cropButton);
  await tester.tap(cropButton);
  await tester.pumpAndSettle();
  final slider = find.byKey(const ValueKey('crop-zoom'));
  await _dragSliderToEdge(tester, slider, toMax: toMax);
  await tester.tap(find.byKey(const ValueKey('crop-done')));
  await tester.pumpAndSettle();
}

int _decodedCachePixels(MakerCanvas canvas) => canvas.images.values.fold(
  0,
  (total, image) => total + image.width * image.height,
);

Future<MakerBinExportPage> _openBinCandidate(WidgetTester tester) async {
  await tester.tap(find.text('导出'));
  await tester.pumpAndSettle();
  final item = find.widgetWithText(ListTile, '候选 BIN · 生成并预览');
  await tester.ensureVisible(item);
  await tester.pumpAndSettle();
  expect(tester.widget<ListTile>(item).enabled, isTrue);
  expect(tester.widget<ListTile>(item).onTap, isNotNull);
  await tester.tap(item);
  await _pumpEngineUntil(
    tester,
    () => find.byType(MakerBinExportPage).evaluate().isNotEmpty,
    reason: '编辑器应完成真实候选编译并打开 BIN 预览页',
  );
  await tester.pumpAndSettle();
  expect(find.text('BIN 候选预览'), findsOneWidget);
  return tester.widget<MakerBinExportPage>(find.byType(MakerBinExportPage));
}

Uint8List _binPreviewBytes(WidgetTester tester) {
  final image = tester.widget<Image>(
    find.descendant(
      of: find.byType(MakerBinExportPage),
      matching: find.byType(Image),
    ),
  );
  return Uint8List.fromList((image.image as MemoryImage).bytes);
}

Future<_SavedFile> _saveBinOutput(
  WidgetTester tester,
  _Picker picker,
  String label,
) async {
  ScaffoldMessenger.of(tester.element(find.byType(MakerBinExportPage)))
      .clearSnackBars();
  final attempts = picker.saveAttempts.length;
  final button = find.text(label);
  await tester.ensureVisible(button);
  await tester.pumpAndSettle();
  await tester.tap(button);
  await _pumpEngineUntil(
    tester,
    () => picker.saveAttempts.length == attempts + 1,
    reason: '$label 应调用文件选择器且仅调用一次',
  );
  await tester.pumpAndSettle();
  return picker.saveAttempts.last;
}

Future<NativeRgbaImage> _decodePng(WidgetTester tester, Uint8List png) async =>
    (await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(png);
      try {
        final frame = await codec.getNextFrame();
        try {
          final data = await frame.image.toByteData(
            format: ui.ImageByteFormat.rawStraightRgba,
          );
          return NativeRgbaImage(
            width: frame.image.width,
            height: frame.image.height,
            rgba: data!.buffer.asUint8List(
              data.offsetInBytes,
              data.lengthInBytes,
            ),
          );
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    }))!;

Future<void> _tapMakerAction(WidgetTester tester, String key) async {
  final action = find.byKey(ValueKey(key));
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
}

Future<void> _selectMakerLayer(WidgetTester tester, String id) async {
  await tester.tap(find.text('图层'));
  await tester.pumpAndSettle();
  final row = find.byKey(ValueKey('maker-layer-$id'));
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

Future<void> _openMakerLayout(WidgetTester tester, String id) async {
  await _selectMakerLayer(tester, id);
  await tester.tap(find.text('样式'));
  await tester.pumpAndSettle();
  await _tapMakerAction(tester, 'maker-layout');
}

Future<void> _enterMakerLayout(
  WidgetTester tester, {
  required String x,
  required String y,
  required String width,
  required String height,
}) async {
  for (final entry in {
    'layout-x': x,
    'layout-y': y,
    'layout-width': width,
    'layout-height': height,
  }.entries) {
    final field = find.byKey(ValueKey(entry.key));
    await tester.ensureVisible(field);
    await tester.enterText(field, entry.value);
    await tester.pump();
  }
}

MakerComponent _makerComponent(WidgetTester tester, String id) =>
    _canvas(tester).document.components.firstWhere((c) => c.id == id);

List<String> _makerForegroundOrder(WidgetTester tester) =>
    _canvas(tester).document.sortedComponents
        .where((c) => c.type != MakerComponentType.background)
        .map((c) => c.id)
        .toList();

bool _makerTextActionEnabled(WidgetTester tester, String key) =>
    tester.widget<TextButton>(find.byKey(ValueKey(key))).onPressed != null;

Future<void> _writeMakerEvidencePng(
  WidgetTester tester,
  GlobalKey captureKey,
  Directory directory,
  String name,
) async {
  final boundary =
      captureKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    await directory.create(recursive: true);
    final image = await boundary.toImage(pixelRatio: 1);
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final bytes = data!.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      await File('${directory.path}/$name').writeAsBytes(bytes, flush: true);
    } finally {
      image.dispose();
    }
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);

  testWidgets('可选导出真实360px Maker布局与图层操作界面截图', (tester) async {
    final output = Platform.environment['MAKER_LAYOUT_EVIDENCE_DIR'];
    if (output == null || output.trim().isEmpty) return;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final base = WatchfaceProject.create(
      profile: MakerDeviceProfiles.band8Pro,
      template: MakerTemplate.blank,
      name: '布局截图证据',
    );
    final text = MakerComponent.create(
      type: MakerComponentType.text,
      profile: base.profile,
      layer: 0,
    ).copyWith(id: 'layout-evidence-text', text: '实际界面');
    final captureKey = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: captureKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: MakerEditorPage(
            project: base.addComponent(text),
            repository: _Repository(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _selectMakerLayer(tester, text.id);
    await tester.ensureVisible(find.byKey(const ValueKey('maker-bottom')));
    await tester.pumpAndSettle();
    await _writeMakerEvidencePng(
      tester,
      captureKey,
      Directory(output),
      'maker-layer-actions-360px.png',
    );
    await tester.tap(find.text('样式'));
    await tester.pumpAndSettle();
    await _tapMakerAction(tester, 'maker-layout');
    await _enterMakerLayout(
      tester,
      x: '12.25',
      y: '23.5',
      width: '80.75',
      height: '40.25',
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('layout-x')))
          .controller!
          .text,
      '12.25',
    );
    await _writeMakerEvidencePng(
      tester,
      captureKey,
      Directory(output),
      'maker-layout-dialog-keyboard-insets-360px.png',
    );
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await _tapMakerAction(tester, 'layout-cancel');
    expect(tester.takeException(), isNull);
    await _close(tester);
  }, skip: !Platform.environment.containsKey('MAKER_LAYOUT_EVIDENCE_DIR'));

  testWidgets('精确布局取消和无效输入不改工程，分数提交仅占一次撤销且保存', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final base = WatchfaceProject.create(
      profile: MakerDeviceProfiles.band8Pro,
      template: MakerTemplate.blank,
      name: '精确布局',
    );
    final text =
        MakerComponent.create(
          type: MakerComponentType.text,
          profile: base.profile,
          layer: 0,
        ).copyWith(
          id: 'layout-text',
          rect: const MakerRect(x: 10, y: 20, width: 100, height: 60),
        );
    final project = base.addComponent(text);
    final repository = _Repository();
    await _editor(tester, repository, project: project);

    await _openMakerLayout(tester, text.id);
    await _enterMakerLayout(
      tester,
      x: '12.25',
      y: '23.5',
      width: '80.75',
      height: '40.25',
    );
    await _tapMakerAction(tester, 'layout-cancel');
    expect(_canvas(tester).document.toJson(), project.toJson());
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
          .onPressed,
      isNull,
    );

    await _openMakerLayout(tester, text.id);
    final invalid =
        <({String x, String y, String width, String height, String error})>[
          (x: 'NaN', y: '20', width: '100', height: '60', error: '请输入有效数字。'),
          (
            x: '0',
            y: 'Infinity',
            width: '100',
            height: '60',
            error: '请输入有效数字。',
          ),
          (x: '-1', y: '20', width: '100', height: '60', error: '位置不能小于 0。'),
          (
            x: '0',
            y: '0',
            width: '0.001',
            height: '60',
            error: '宽度和高度必须至少为 0.01。',
          ),
          (
            x: '300',
            y: '20',
            width: '100',
            height: '60',
            error: '组件框不能超出画布边界。',
          ),
          (
            x: '10',
            y: '450',
            width: '100',
            height: '60',
            error: '组件框不能超出画布边界。',
          ),
        ];
    for (final value in invalid) {
      await _enterMakerLayout(
        tester,
        x: value.x,
        y: value.y,
        width: value.width,
        height: value.height,
      );
      await _tapMakerAction(tester, 'layout-submit');
      expect(find.text(value.error), findsOneWidget);
      expect(_canvas(tester).document.toJson(), project.toJson());
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
            .onPressed,
        isNull,
      );
    }
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    await _enterMakerLayout(
      tester,
      x: '12.25',
      y: '23.5',
      width: '80.75',
      height: '40.25',
    );
    expect(tester.takeException(), isNull);
    await _tapMakerAction(tester, 'layout-submit');
    final changed = _makerComponent(tester, text.id).rect;
    expect(changed.toJson(), {
      'x': 12.25,
      'y': 23.5,
      'width': 80.75,
      'height': 40.25,
    });
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('撤销'));
    await tester.pumpAndSettle();
    expect(_makerComponent(tester, text.id).rect.toJson(), text.rect.toJson());
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byTooltip('重做'));
    await tester.pumpAndSettle();
    expect(_makerComponent(tester, text.id).rect.toJson(), changed.toJson());
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(
      repository.saved.last.components
          .firstWhere((c) => c.id == text.id)
          .rect
          .toJson(),
      changed.toJson(),
    );
    expect(
      WatchfaceProject.fromJson(repository.saved.last.toJson()).components
          .firstWhere((c) => c.id == text.id)
          .rect
          .toJson(),
      changed.toJson(),
    );
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('复制照片保留资源取景与样式，副本可独立精调并撤销重做保存', (tester) async {
    _binTestViewport(tester);
    final png = await _solidPng(tester, const Color(0xFF334455));
    final hash = crypto.sha256.convert(png).toString();
    final asset = MakerAsset(
      id: 'layout-copy-photo',
      path: 'assets/$hash.png',
      mimeType: 'image/png',
      bytes: png.length,
      sha256: hash,
      width: 2000,
      height: 2000,
    );
    final base = WatchfaceProject.create(
      profile: MakerDeviceProfiles.band8Pro,
      template: MakerTemplate.blank,
      name: '照片副本',
    );
    final source =
        MakerComponent.create(
          type: MakerComponentType.image,
          profile: base.profile,
          layer: 0,
        ).copyWith(
          id: 'copy-source',
          assetId: asset.id,
          rect: const MakerRect(x: 12, y: 20, width: 80, height: 80),
          crop: const MakerImageCrop(x: 0.2, y: 0.8, zoom: 2.5),
          style: const MakerStyle(opacity: 0.45, color: 0xFF123456),
        );
    final project = base.copyWith(
      assets: [asset],
      components: [...base.components, source],
    );
    final repository = _Repository()..imageBytesById[asset.id] = png;
    await _editor(tester, repository, project: project);
    await _pumpEngineUntil(
      tester,
      () => _canvas(tester).images.containsKey(asset.id),
      reason: '照片应完成实际解码',
    );
    await _selectMakerLayer(tester, source.id);
    await tester.tap(find.text('样式'));
    await tester.pumpAndSettle();
    await _tapMakerAction(tester, 'maker-duplicate');
    final clone = _canvas(tester).document.components.last;
    expect(clone.id, isNot(source.id));
    expect(_canvas(tester).selectedId, clone.id);
    expect(clone.assetId, source.assetId);
    expect(clone.crop.toJson(), source.crop.toJson());
    expect(clone.style.toJson(), source.style.toJson());
    expect(clone.rect.toJson(), {
      'x': 20.0,
      'y': 28.0,
      'width': 80.0,
      'height': 80.0,
    });
    expect(_canvas(tester).document.assets.length, 1);
    expect(_makerForegroundOrder(tester), [source.id, clone.id]);

    await _tapMakerAction(tester, 'maker-layout');
    await _enterMakerLayout(
      tester,
      x: '13.25',
      y: '24.5',
      width: '72.75',
      height: '80.25',
    );
    await _tapMakerAction(tester, 'layout-submit');
    final changed = _makerComponent(tester, clone.id).rect.toJson();
    expect(changed, {'x': 13.25, 'y': 24.5, 'width': 72.75, 'height': 80.25});
    expect(
      _makerComponent(tester, source.id).rect.toJson(),
      source.rect.toJson(),
    );
    expect(
      _makerComponent(tester, source.id).crop.toJson(),
      source.crop.toJson(),
    );
    await tester.tap(find.byTooltip('撤销'));
    await tester.pumpAndSettle();
    expect(
      _makerComponent(tester, clone.id).rect.toJson(),
      clone.rect.toJson(),
    );
    await tester.tap(find.byTooltip('撤销'));
    await tester.pumpAndSettle();
    expect(
      _canvas(tester).document.components.any((c) => c.id == clone.id),
      isFalse,
    );
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
          .onPressed,
      isNull,
    );
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('重做'));
      await tester.pumpAndSettle();
    }
    expect(_canvas(tester).selectedId, clone.id);
    expect(_makerComponent(tester, clone.id).rect.toJson(), changed);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final saved = WatchfaceProject.fromJson(repository.saved.last.toJson());
    expect(saved.assets.single.id, asset.id);
    expect(
      saved.components.firstWhere((c) => c.id == clone.id).rect.toJson(),
      changed,
    );
    expect(
      saved.components.firstWhere((c) => c.id == source.id).rect.toJson(),
      source.rect.toJson(),
    );
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('图层置顶置底复用排序，边界与锁定禁用且窄屏可操作', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final base = WatchfaceProject.create(
      profile: MakerDeviceProfiles.band8Pro,
      template: MakerTemplate.blank,
      name: '图层排序',
    );
    MakerComponent layer(String id, int index, {bool locked = false}) =>
        MakerComponent.create(
          type: MakerComponentType.text,
          profile: base.profile,
          layer: index,
        ).copyWith(id: id, text: id, locked: locked);
    final project = base.copyWith(
      components: [
        ...base.components,
        layer('layer-a', 0),
        layer('layer-b', 1, locked: true),
        layer('layer-c', 2),
      ],
    );
    final repository = _Repository();
    await _editor(tester, repository, project: project);
    await _selectMakerLayer(tester, 'layer-a');
    expect(_makerTextActionEnabled(tester, 'maker-bottom'), isFalse);
    expect(_makerTextActionEnabled(tester, 'maker-lower'), isFalse);
    expect(_makerTextActionEnabled(tester, 'maker-top'), isTrue);
    await _tapMakerAction(tester, 'maker-top');
    expect(_makerForegroundOrder(tester), ['layer-b', 'layer-c', 'layer-a']);
    expect(_makerTextActionEnabled(tester, 'maker-top'), isFalse);
    expect(_makerTextActionEnabled(tester, 'maker-raise'), isFalse);
    await tester.tap(find.byTooltip('撤销'));
    await tester.pumpAndSettle();
    expect(_makerForegroundOrder(tester), ['layer-a', 'layer-b', 'layer-c']);
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byTooltip('重做'));
    await tester.pumpAndSettle();
    await _tapMakerAction(tester, 'maker-bottom');
    expect(_makerForegroundOrder(tester), ['layer-a', 'layer-b', 'layer-c']);
    expect(_makerTextActionEnabled(tester, 'maker-bottom'), isFalse);
    await _tapMakerAction(tester, 'maker-raise');
    expect(_makerForegroundOrder(tester), ['layer-b', 'layer-a', 'layer-c']);
    await _tapMakerAction(tester, 'maker-lower');
    expect(_makerForegroundOrder(tester), ['layer-a', 'layer-b', 'layer-c']);
    expect(
      _canvas(tester).document.sortedComponents.first.type,
      MakerComponentType.background,
    );
    expect(_makerComponent(tester, 'layer-b').locked, isTrue);

    await _selectMakerLayer(tester, 'layer-b');
    for (final key in [
      'maker-duplicate',
      'maker-top',
      'maker-bottom',
      'maker-raise',
      'maker-lower',
    ]) {
      expect(
        _makerTextActionEnabled(tester, key),
        isFalse,
        reason: '锁定组件禁用 $key',
      );
    }
    await tester.tap(find.text('样式'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('maker-layout')), findsNothing);
    expect(find.byKey(const ValueKey('maker-duplicate')), findsNothing);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(
      repository.saved.last.sortedComponents
          .where((c) => c.type != MakerComponentType.background)
          .map((c) => c.id),
      ['layer-a', 'layer-b', 'layer-c'],
    );
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('照片起点只选图一次，取消后保留模板并可继续编辑', (tester) async {
    final previous = FilePickerPlatform.instance;
    final picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    final repository = _Repository();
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
    await tester.tap(find.text('开始制作'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('创建并开始编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('创建并开始编辑'));
    await tester.pumpAndSettle();
    expect(picker.pickCount, 1);
    expect(repository.storedImage, isNull);
    final document = _canvas(tester).document;
    expect(document.assets, isEmpty);
    expect(
      document.components
          .firstWhere((c) => c.type == MakerComponentType.time)
          .rect
          .y,
      closeTo(document.profile.height * .12, .01),
    );
    await _addDate(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(picker.pickCount, 1);
    expect(repository.saved, isNotEmpty);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('时间日期格式和居中操作可撤销并保存', (tester) async {
    final repository = _Repository();
    await _editor(tester, repository);
    await tester.tap(find.text('图层'));
    await tester.pump();
    final timeLayer = find.widgetWithText(ListTile, '数字时间');
    await tester.ensureVisible(timeLayer);
    await tester.tap(timeLayer);
    await tester.tap(find.text('样式'));
    await tester.pumpAndSettle();
    final twelveHour = find.widgetWithText(ChoiceChip, '12小时');
    await tester.ensureVisible(twelveHour);
    await tester.pumpAndSettle();
    expect(twelveHour.hitTestable(), findsOneWidget);
    await tester.tap(twelveHour);
    await tester.pump();
    expect(
      _canvas(tester).document.components
          .firstWhere((c) => c.type == MakerComponentType.time)
          .format,
      'hh:mm',
    );
    await tester.tap(find.byTooltip('撤销'));
    await tester.pump();
    expect(
      _canvas(tester).document.components
          .firstWhere((c) => c.type == MakerComponentType.time)
          .format,
      'HH:mm',
    );
    final center = find.text('垂直居中');
    await tester.ensureVisible(center);
    await tester.pumpAndSettle();
    await tester.tap(center);
    await tester.pump();
    final time = _canvas(tester).document.components
        .firstWhere((c) => c.type == MakerComponentType.time);
    expect(
      time.rect.y,
      closeTo(
        (_canvas(tester).document.profile.height - time.rect.height) / 2,
        .01,
      ),
    );
    await _addDate(tester);
    final dayMonth = find.widgetWithText(ChoiceChip, '日/月');
    await tester.ensureVisible(dayMonth);
    await tester.pumpAndSettle();
    expect(dayMonth.hitTestable(), findsOneWidget);
    await tester.tap(dayMonth);
    await tester.pump();
    expect(_canvas(tester).document.components.last.format, 'dd/MM');
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(repository.saved.last.components.last.format, 'dd/MM');
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('工程选择器不过滤未知MIME并将wfproject完整交给导入器', (tester) async {
    final previous = FilePickerPlatform.instance;
    final picker = _Picker()
      ..pickedFile = _Picked(
        Uint8List.fromList([0x50, 0x4b, 3, 4, 9]),
        fileName: '带照片.wfproject',
      );
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    final repository = _Repository();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MakerHomePage(repository: repository),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('导入工程'));
    await tester.pumpAndSettle();
    expect(picker.lastType, FileType.any);
    expect(picker.lastAllowedExtensions, isNull);
    expect(repository.importedBytes, [0x50, 0x4b, 3, 4, 9]);
    await _close(tester);
  });

  testWidgets('experimental face opens a labeled read-only decoded preview', (
    tester,
  ) async {
    NativeRgbaImage solid(int w, int h, List<int> rgba) => NativeRgbaImage(
      width: w,
      height: h,
      rgba: List.generate(w * h * 4, (i) => rgba[i % 4]),
    );
    final digits = List.generate(10, (i) => solid(6, 8, [i * 16, 20, 40, 255]));
    final bg = solid(192, 490, [12, 18, 28, 255]);
    final candidate = const NativeSceneCompiler()
        .compile(
          NativeSceneInput(
            width: 192,
            height: 490,
            id: '123456789',
            name: 'Preview test',
            background: bg,
            preview: solid(96, 245, [12, 18, 28, 255]),
            numbers: [
              NativeSceneNumber(x: 40, y: 50, source: 'hour', digits: digits),
              NativeSceneNumber(x: 80, y: 50, source: 'minute', digits: digits),
            ],
          ),
        )
        .bytes;
    final previous = FilePickerPlatform.instance;
    final picker = _Picker()
      ..pickedFile = _Picked(candidate, fileName: 'test.experimental.face');
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    final repository = _Repository();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: MakerHomePage(repository: repository),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('导入工程'));
    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 100 && find.byType(RawImage).evaluate().isEmpty; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pumpAndSettle();
    expect(find.byType(MakerResearchPreviewPage), findsOneWidget);
    expect(find.textContaining('这是实验研究包，不是可安装 BIN'), findsOneWidget);
    expect(find.textContaining('192 × 490'), findsOneWidget);
    expect(find.byType(RawImage), findsOneWidget);
    expect(repository.importedBytes, isNull);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('360px手机制作页和导出面板无溢出且可滚动', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _editor(tester, _Repository());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('检查问题'));
    await tester.pumpAndSettle();
    expect(find.textContaining('编辑检查'), findsWidgets);
    Navigator.of(tester.element(find.textContaining('编辑检查').first)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('设备 BIN · 尚未验证'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _close(tester);
  });
  testWidgets('取消照片取景不会修改工程或写入资产', (tester) async {
    final prior = FilePickerPlatform.instance,
        picker = _Picker()
          ..picked = base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
          );
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = prior);
    final repository = _Repository();
    await _editor(tester, repository);
    final before = jsonEncode(_canvas(tester).document.toJson());
    await tester.tap(find.text('添加'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ActionChip, '图片'));
    for (
      var i = 0;
      i < 80 && find.byKey(const ValueKey('crop-preview')).evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 25));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    expect(find.byKey(const ValueKey('crop-preview')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.byType(BackButton));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(find.byType(MakerCropPage), findsNothing);
    expect(repository.storedImage, isNull);
    expect(jsonEncode(_canvas(tester).document.toJson()), before);
    await _close(tester);
  });
  testWidgets('实验研究包导出保留动态时分且不可安装', (tester) async {
    final previous = FilePickerPlatform.instance, picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    await _editor(tester, _Repository());
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ListTile>(find.widgetWithText(ListTile, '设备 BIN · 尚未验证'))
          .enabled,
      isFalse,
    );
    final export = find.widgetWithText(ListTile, '实验研究包（不可安装）');
    await tester.ensureVisible(export);
    await tester.pumpAndSettle();
    await tester.tap(export);
    for (var i = 0; i < 240 && picker.bytes == null; i++) {
      await tester.pump(const Duration(milliseconds: 25));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    expect(picker.bytes, isNotNull);
    expect(picker.fileName, endsWith('.experimental.face'));
    final report = NativeSceneInspector.inspect(picker.bytes!);
    expect(report.deviceValidated, isFalse);
    expect(report.numbers.map((n) => n.source), [
      'hour',
      'minute',
      'month',
      'day',
    ]);
    await _close(tester);
  });
  testWidgets('字号无法装下时不保存不完整实验包', (tester) async {
    final previous = FilePickerPlatform.instance, picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    final p = _project(),
        t = p.components.firstWhere((c) => c.type == MakerComponentType.time);
    await _editor(
      tester,
      _Repository(),
      project: p.updateComponent(
        t.copyWith(rect: const MakerRect(x: 10, y: 10, width: 8, height: 8)),
      ),
    );
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    final export = find.widgetWithText(ListTile, '实验研究包（不可安装）');
    await tester.ensureVisible(export);
    await tester.pumpAndSettle();
    await tester.tap(export);
    for (
      var i = 0;
      i < 180 && find.textContaining('实验导出被阻止').evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 25));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    expect(picker.bytes, isNull);
    expect(find.textContaining('实验导出被阻止'), findsOneWidget);
    await _close(tester);
  });
  for (final profile in [
    MakerDeviceProfiles.band8Pro,
    MakerDeviceProfiles.band9Pro,
    MakerDeviceProfiles.band10,
  ]) {
    testWidgets('${profile.id} 编辑器候选BIN、实际解码PNG和报告保持一致', (tester) async {
      _binTestViewport(tester);
      final previous = FilePickerPlatform.instance;
      final picker = _Picker();
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = previous);
      final repository = _Repository();
      final project = _candidateProject(profile);
      await _editor(tester, repository, project: project);
      final page = await _openBinCandidate(tester);
      expect(picker.saveAttempts, isEmpty, reason: '进入预览页不得自动保存文件');
      expect(find.text('候选文件已通过结构校验，尚未真机验证。'), findsOneWidget);
      expect(page.projectName, project.name);
      expect(page.result.binary.deviceValidated, isFalse);

      final bin = await _saveBinOutput(tester, picker, '保存候选 BIN');
      expect(bin.fileName, endsWith('.${profile.id}.candidate.bin'));
      expect(bin.mimeType, 'application/octet-stream');
      expect(bin.bytes, orderedEquals(page.result.binary.bytes));
      expect(find.text('已保存：${bin.fileName}'), findsOneWidget);
      final hash = crypto.sha256.convert(bin.bytes).toString();
      expect(page.result.binary.sha256Hex, hash);
      final inspected = const MakerBinCompiler().inspect(
        bin.bytes,
        targetId: profile.id,
      );
      expect(inspected.target.id, profile.id);
      expect(inspected.deviceValidated, isFalse);
      expect(inspected.width, profile.width);
      expect(inspected.height, profile.height);
      expect(inspected.numbers.map((n) => n.source), [
        'hour',
        'minute',
        'month',
        'day',
      ]);

      final visiblePreview = _binPreviewBytes(tester);
      final png = await _saveBinOutput(tester, picker, '保存当前预览 PNG');
      expect(png.fileName, '${bin.fileName}.preview.png');
      expect(png.mimeType, 'image/png');
      expect(png.bytes, orderedEquals(visiblePreview));
      final decoded = await _decodePng(tester, png.bytes);
      final expected = await tester.runAsync(
        () => NativeSceneRenderer.render(
          inspected.decodedScene,
          valueFor: const MakerPreviewData().sourceValue,
        ),
      );
      expect(decoded.width, profile.width);
      expect(decoded.height, profile.height);
      expect(decoded.rgba, orderedEquals(expected!.rgba));

      final savedReport = await _saveBinOutput(tester, picker, '保存校验报告');
      expect(savedReport.fileName, '${bin.fileName}.report.json');
      expect(savedReport.mimeType, 'application/json');
      final report =
          jsonDecode(utf8.decode(savedReport.bytes)) as Map<String, dynamic>;
      expect(report['schema'], 'watchfacemaker.bin-candidate.v1');
      expect(report['candidateOnly'], isTrue);
      expect(report['deviceValidated'], isFalse);
      expect(report['target']['id'], profile.id);
      expect(report['target']['canvas'], {
        'width': profile.width,
        'height': profile.height,
      });
      expect(report['candidate']['fileName'], bin.fileName);
      expect(report['candidate']['sha256'], hash);
      expect(report['candidate']['bytes'], bin.bytes.length);
      expect(report['candidate']['faceId'], inspected.id);
      expect(
        report['candidate']['decodedResourceBytes'],
        inspected.decodedBytes,
      );
      expect(report['candidate']['resourceSigns'], inspected.imageSigns);
      expect(report['safetyBudgets']['areFirmwareLimits'], isFalse);
      expect(report['previewSample']['hour'], 10);
      expect(report['previewSample']['minute'], 8);

      final embedded = await _saveBinOutput(tester, picker, '保存文件内缩略图');
      expect(embedded.fileName, '${bin.fileName}.embedded.png');
      expect(embedded.mimeType, 'image/png');
      final thumbnail = await _decodePng(tester, embedded.bytes);
      expect(thumbnail.width, inspected.target.previewWidth);
      expect(thumbnail.height, inspected.target.previewHeight);
      expect(
        thumbnail.rgba,
        orderedEquals(inspected.decodedScene.preview.rgba),
      );
      expect(
        tester.widget<SelectableText>(find.byType(SelectableText)).data,
        'SHA-256: $hash',
      );
      expect(picker.savedFiles, hasLength(4));
      expect(picker.saveAttempts, hasLength(4));
      expect(repository.saved, isEmpty, reason: '生成候选不应修改编辑工程');
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }

  testWidgets('360px六向画布对齐保留小数尺寸并支持单步撤销保存和保护', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final base = _candidateProject(MakerDeviceProfiles.band9Pro);
    const source = MakerComponent(
      id: 'align-ui',
      type: MakerComponentType.text,
      layer: 5,
      rect: MakerRect(x: 12.25, y: 23.5, width: 80.75, height: 40.25),
      text: 'ALIGN',
      style: MakerStyle(fontSize: 18.5, alignment: 'right', color: 0xff98dcff),
    );
    final locked = source.copyWith(id: 'align-locked', layer: 6, locked: true);
    final project = base.addComponent(source).addComponent(locked);
    final repository = _Repository();
    await _editor(tester, repository, project: project);
    await _selectMakerLayer(tester, source.id);
    await tester.tap(find.text('样式'));
    await tester.pumpAndSettle();
    final order = _makerForegroundOrder(tester);
    for (final spec in [
      ('left', 0.0, 23.5),
      ('horizontalCenter', 127.625, 23.5),
      ('right', 255.25, 23.5),
      ('top', 255.25, 0.0),
      ('verticalCenter', 255.25, 219.875),
      ('bottom', 255.25, 439.75),
    ]) {
      final before = _makerComponent(tester, source.id);
      await _tapMakerAction(tester, 'maker-align-${spec.$1}');
      final aligned = _makerComponent(tester, source.id);
      expect(aligned.toJson(), {
        ...before.toJson(),
        'rect': {...before.rect.toJson(), 'x': spec.$2, 'y': spec.$3},
      });
      expect(_makerForegroundOrder(tester), order);
      await tester.tap(find.byTooltip('撤销'));
      await tester.pumpAndSettle();
      expect(_makerComponent(tester, source.id).toJson(), before.toJson());
      await tester.tap(find.byTooltip('重做'));
      await tester.pumpAndSettle();
      expect(_makerComponent(tester, source.id).toJson(), aligned.toJson());
      expect(tester.takeException(), isNull);
    }
    final bottom = _makerComponent(tester, source.id);
    await _tapMakerAction(tester, 'maker-align-bottom');
    await tester.tap(find.byTooltip('撤销'));
    await tester.pumpAndSettle();
    expect(_makerComponent(tester, source.id).rect.y, 219.875);
    await tester.tap(find.byTooltip('重做'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repository.saved, isNotEmpty);
    expect(
      repository.saved.last.components
          .firstWhere((c) => c.id == source.id)
          .toJson(),
      bottom.toJson(),
    );
    for (final id in [locked.id, base.components.first.id]) {
      await _selectMakerLayer(tester, id);
      await tester.tap(find.text('样式'));
      await tester.pumpAndSettle();
      for (final alignment in MakerCanvasAlignment.values) {
        expect(
          find.byKey(ValueKey('maker-align-${alignment.name}')),
          findsNothing,
        );
      }
    }
    expect(_makerComponent(tester, locked.id).toJson(), locked.toJson());
    expect(
      _canvas(tester).document.components.first.toJson(),
      base.components.first.toJson(),
    );
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('对齐拒绝超大框且不会新增撤销步骤或静默缩放', (tester) async {
    final base = _candidateProject(MakerDeviceProfiles.band10);
    final source =
        MakerComponent.create(
          type: MakerComponentType.text,
          profile: base.profile,
        ).copyWith(
          id: 'oversized-align',
          text: 'X',
          rect: const MakerRect(x: 0, y: 12, width: 213, height: 24.5),
        );
    final repository = _Repository();
    await _editor(tester, repository, project: base.addComponent(source));
    await _selectMakerLayer(tester, source.id);
    await tester.tap(find.text('样式'));
    await tester.pumpAndSettle();
    await _tapMakerAction(tester, 'maker-align-right');
    expect(find.text('组件位置或尺寸无效，请先修正位置与尺寸。'), findsOneWidget);
    expect(_makerComponent(tester, source.id).toJson(), source.toJson());
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
          .onPressed,
      isNull,
    );
    expect(repository.saved, isEmpty);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('对齐先提交未结束的尺寸拖动且保存不会恢复旧位置', (tester) async {
    final base = _candidateProject(MakerDeviceProfiles.band10);
    const source = MakerComponent(
      id: 'pending-align',
      type: MakerComponentType.text,
      rect: MakerRect(x: 12.25, y: 23.5, width: 80.75, height: 40.25),
      text: 'A',
      style: MakerStyle(fontSize: 18),
    );
    final repository = _Repository();
    await _editor(tester, repository, project: base.addComponent(source));
    await _selectMakerLayer(tester, source.id);
    await tester.tap(find.text('样式'));
    await tester.pumpAndSettle();
    final widthSlider = tester.widget<Slider>(_dimensionSlider(212));
    widthSlider.onChangeStart?.call(100.5);
    widthSlider.onChanged!(100.5);
    await tester.pump();
    expect(_makerComponent(tester, source.id).rect.width, 100.5);
    await _tapMakerAction(tester, 'maker-align-right');
    expect(_makerComponent(tester, source.id).rect.x, 111.5);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    final saved = repository.saved.last.components.firstWhere(
      (c) => c.id == source.id,
    );
    expect(saved.rect.x, 111.5);
    expect(saved.rect.width, 100.5);
    await tester.tap(find.byTooltip('撤销'));
    await tester.pumpAndSettle();
    expect(
      _makerComponent(tester, source.id).rect.toJson(),
      source.rect.copyWith(width: 100.5).toJson(),
    );
    await tester.tap(find.byTooltip('撤销'));
    await tester.pumpAndSettle();
    expect(
      _makerComponent(tester, source.id).rect.toJson(),
      source.rect.toJson(),
    );
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('秒数组件与含秒格式支持真实添加、复制、撤销和保存', (tester) async {
    _binTestViewport(tester);
    final project = _candidateProject(MakerDeviceProfiles.band8Pro);
    final repository = _Repository();
    final clock = project.components.firstWhere(
      (c) => c.type == MakerComponentType.time,
    );
    await _editor(tester, repository, project: project);
    await _selectMakerLayer(tester, clock.id);
    await tester.tap(find.text('样式'));
    await tester.pumpAndSettle();
    await _tapMakerAction(tester, 'maker-format-HH:mm:ss');
    expect(_makerComponent(tester, clock.id).format, 'HH:mm:ss');
    await tester.tap(find.byTooltip('撤销'));
    await tester.pump();
    expect(_makerComponent(tester, clock.id).format, 'HH:mm');
    await tester.tap(find.byTooltip('重做'));
    await tester.pump();
    expect(_makerComponent(tester, clock.id).format, 'HH:mm:ss');
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    final addSeconds = find.widgetWithText(ActionChip, '秒数');
    await tester.ensureVisible(addSeconds);
    await tester.tap(addSeconds);
    await tester.pumpAndSettle();
    final seconds = _canvas(tester).document.components.last;
    expect(seconds.type, MakerComponentType.seconds);
    expect(seconds.displayText(now: DateTime(2026, 6, 18, 10, 8, 9)), '09');
    final addedCount = _canvas(tester).document.components.length;
    await _tapMakerAction(tester, 'maker-duplicate');
    final copy = _canvas(tester).document.components.last;
    expect(copy.id, isNot(seconds.id));
    expect(copy.type, MakerComponentType.seconds);
    expect(copy.style.toJson(), seconds.style.toJson());
    await tester.tap(find.byTooltip('撤销'));
    await tester.pump();
    expect(_canvas(tester).document.components.length, addedCount);
    await tester.tap(find.byTooltip('重做'));
    await tester.pump();
    expect(_canvas(tester).document.components.last.id, copy.id);
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(repository.saved, isNotEmpty);
    final saved = repository.saved.last;
    expect(
      saved.components.where((c) => c.type == MakerComponentType.seconds),
      hasLength(2),
    );
    expect(
      saved.components.firstWhere((c) => c.id == clock.id).format,
      'HH:mm:ss',
    );
    expect(WatchfaceProject.fromJson(saved.toJson()).toJson(), saved.toJson());
    expect(clock.format, 'HH:mm');
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('模拟预览秒滑块保留其他值并刷新实际画布到最新秒值', (tester) async {
    _binTestViewport(tester);
    var project = _candidateProject(MakerDeviceProfiles.band8Pro);
    final clock = project.components.firstWhere(
      (c) => c.type == MakerComponentType.time,
    );
    project = project.updateComponent(
      clock.copyWith(
        format: 'HH:mm:ss',
        style: clock.style.copyWith(fontSize: 24),
      ),
    );
    project = project.addComponent(
      MakerComponent.create(
        type: MakerComponentType.seconds,
        profile: project.profile,
      ).copyWith(
        id: 'preview-seconds',
        rect: const MakerRect(x: 12, y: 180, width: 200, height: 48),
      ),
    );
    final repository = _Repository();
    await _editor(tester, repository, project: project);
    await tester.tap(find.text('预览'));
    await tester.pumpAndSettle();
    expect(find.text('模拟预览'), findsOneWidget);
    MakerCanvasPainter painter() =>
        tester
                .widget<CustomPaint>(
                  find.descendant(
                    of: find.byType(MakerCanvas),
                    matching: find.byWidgetPredicate(
                      (w) =>
                          w is CustomPaint && w.painter is MakerCanvasPainter,
                    ),
                  ),
                )
                .painter!
            as MakerCanvasPainter;
    Future<Uint8List> pixels() async {
      await _pumpEngineUntil(
        tester,
        () => painter().previewImage != null,
        reason: '最新秒值必须生成实际原生资源画布',
      );
      final image = painter().previewImage!.clone();
      final value = await tester.runAsync(() async {
        try {
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawStraightRgba,
          );
          return Uint8List.fromList(
            data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          );
        } finally {
          image.dispose();
        }
      });
      final sample = _canvas(tester).data;
      final expected = await tester.runAsync(
        () => MakerSceneRasterizer.rasterize(
          project,
          nativeId: '123456789',
          images: {},
          previewData: sample,
        ),
      );
      expect(value, orderedEquals(expected!.preview.rgba));
      return value!;
    }

    Future<void> dragSecond(bool maximum) async {
      final slider = find.byKey(const ValueKey('preview-second'));
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
      final width = tester.getSize(slider).width;
      await tester.drag(slider, Offset(maximum ? width : -width, 0));
      await tester.pump();
    }

    final zero = await pixels();
    await dragSecond(true);
    expect(_canvas(tester).data.second, 59);
    expect(_canvas(tester).data.hour, 10);
    expect(_canvas(tester).data.minute, 8);
    final fiftyNine = await pixels();
    expect(fiftyNine, isNot(orderedEquals(zero)));
    final minute = find.byKey(const ValueKey('preview-minute'));
    await tester.ensureVisible(minute);
    await tester.pumpAndSettle();
    await tester.drag(minute, Offset(tester.getSize(minute).width, 0));
    await tester.pump();
    expect(_canvas(tester).data.minute, 59);
    expect(_canvas(tester).data.second, 59);
    // Leave several codec/render requests pending and verify only the newest wins.
    await dragSecond(false);
    await dragSecond(true);
    await dragSecond(false);
    expect(_canvas(tester).data.second, 0);
    expect(_canvas(tester).data.minute, 59);
    await pixels();
    expect(repository.saved, isEmpty);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('八个模拟数据滑块只更新解码预览，不改变BIN、缩略图或报告', (tester) async {
    _binTestViewport(tester);
    final previous = FilePickerPlatform.instance;
    final picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    var project = WatchfaceProject.create(
      profile: MakerDeviceProfiles.band8Pro,
      template: MakerTemplate.activity,
      id: 'ui-all-numeric-sources',
      now: DateTime.utc(2026, 6, 18),
    );
    final date = project.components.firstWhere(
      (c) => c.type == MakerComponentType.date,
    );
    project = project.updateComponent(
      date.copyWith(
        format: 'yyyy-MM-dd',
        style: date.style.copyWith(fontSize: 14),
      ),
    );
    final clock = project.components.firstWhere(
      (c) => c.type == MakerComponentType.time,
    );
    project = project.updateComponent(
      clock.copyWith(
        format: 'HH:mm:ss',
        style: clock.style.copyWith(fontSize: 24),
      ),
    );
    await _editor(tester, _Repository(), project: project);
    final page = await _openBinCandidate(tester);
    final originalBin = await _saveBinOutput(tester, picker, '保存候选 BIN');
    final originalPng = _binPreviewBytes(tester);
    final originalReport = Uint8List.fromList(page.result.reportJson);
    final originalEmbedded = Uint8List.fromList(page.result.embeddedPreviewPng);
    final originalHash = crypto.sha256.convert(originalBin.bytes).toString();
    for (final source in [
      'hour',
      'minute',
      'second',
      'year',
      'month',
      'day',
      'battery',
      'steps',
    ]) {
      final slider = find.byKey(ValueKey('bin-preview-$source'));
      await tester.ensureVisible(slider);
      final before = tester.widget<Slider>(slider);
      expect(before.onChanged, isNotNull);
      await tester.drag(slider, Offset(tester.getSize(slider).width, 0));
      await tester.pump();
      expect(tester.widget<Slider>(slider).value, before.max);
    }
    await _pumpEngineUntil(
      tester,
      () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
      reason: '最后一次模拟数据必须完成异步预览，之后才允许保存当前PNG',
    );
    final changed = _binPreviewBytes(tester);
    expect(changed, isNot(orderedEquals(originalPng)));
    final png = await _saveBinOutput(tester, picker, '保存当前预览 PNG');
    expect(png.bytes, orderedEquals(changed));
    final inspected = const MakerBinCompiler().inspect(
      originalBin.bytes,
      targetId: 'band8pro',
    );
    expect(inspected.numbers.map((n) => n.source).toSet(), {
      'hour',
      'minute',
      'second',
      'year',
      'month',
      'day',
      'battery',
      'steps',
    });
    final expected = await tester.runAsync(
      () => NativeSceneRenderer.render(
        inspected.decodedScene,
        valueFor: const MakerPreviewData(
          hour: 23,
          minute: 59,
          second: 59,
          year: 2099,
          month: 12,
          day: 31,
          battery: 100,
          steps: 999999,
        ).sourceValue,
      ),
    );
    final decoded = await _decodePng(tester, png.bytes);
    expect(decoded.rgba, orderedEquals(expected!.rgba));
    final bin = await _saveBinOutput(tester, picker, '保存候选 BIN');
    expect(bin.fileName, originalBin.fileName);
    expect(bin.bytes, orderedEquals(originalBin.bytes));
    expect(crypto.sha256.convert(bin.bytes).toString(), originalHash);
    final embedded = await _saveBinOutput(tester, picker, '保存文件内缩略图');
    expect(embedded.bytes, orderedEquals(originalEmbedded));
    final report = await _saveBinOutput(tester, picker, '保存校验报告');
    expect(report.bytes, orderedEquals(originalReport));
    final reportJson =
        jsonDecode(utf8.decode(report.bytes)) as Map<String, dynamic>;
    expect(reportJson['previewSample']['hour'], 10);
    expect(reportJson['previewSample']['second'], 0);
    expect(reportJson['candidate']['sha256'], originalHash);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('四种候选保存取消或失败都不报成功，失败后可重试', (tester) async {
    _binTestViewport(tester);
    final previous = FilePickerPlatform.instance;
    final picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    await _editor(
      tester,
      _Repository(),
      project: _candidateProject(MakerDeviceProfiles.band8Pro),
    );
    final page = await _openBinCandidate(tester);
    for (final cancel in [true, false]) {
      picker.cancelSave = cancel;
      picker.saveError = cancel ? null : StateError('test picker save failure');
      for (final label in ['保存候选 BIN', '保存当前预览 PNG', '保存校验报告', '保存文件内缩略图']) {
        await _saveBinOutput(tester, picker, label);
        expect(picker.savedFiles, isEmpty);
        expect(find.textContaining('已保存：'), findsNothing);
        expect(find.text('导出成功'), findsNothing);
        expect(
          cancel
              ? find.text('已取消保存')
              : find.textContaining('保存失败：Bad state: test picker save failure'),
          findsOneWidget,
        );
        expect(
          tester
              .widget<FilledButton>(
                find
                    .ancestor(
                      of: find.text('保存候选 BIN'),
                      matching: find.byWidgetPredicate(
                        (widget) => widget is FilledButton,
                      ),
                    )
                    .first,
              )
              .onPressed,
          isNotNull,
          reason: '取消或失败后必须恢复可保存状态',
        );
        expect(find.byType(MakerBinExportPage), findsOneWidget);
      }
    }
    expect(picker.saveAttempts, hasLength(8));
    picker.saveError = null;
    final recovered = await _saveBinOutput(tester, picker, '保存候选 BIN');
    expect(picker.savedFiles, hasLength(1));
    expect(recovered.bytes, orderedEquals(page.result.binary.bytes));
    expect(find.text('已保存：${recovered.fileName}'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('已开放机型的空图片组件仍禁用候选BIN入口', (tester) async {
    final base = _candidateProject(MakerDeviceProfiles.band8Pro);
    final project = base.addComponent(
      MakerComponent.create(
        type: MakerComponentType.image,
        profile: base.profile,
      ),
    );
    await _editor(tester, _Repository(), project: project);
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    final item = find.widgetWithText(ListTile, '候选 BIN · 生成并预览');
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(item).enabled, isFalse);
    expect(tester.widget<ListTile>(item).onTap, isNull);
    expect(find.textContaining('图片组件尚未选择图片'), findsWidgets);
    expect(find.byType(MakerBinExportPage), findsNothing);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('照片未加载或资源缺失时不开放候选BIN保存', (tester) async {
    final repository = _Repository()..imageGate = Completer<Uint8List?>();
    final base = _candidateProject(MakerDeviceProfiles.band8Pro);
    final asset = MakerAsset(
      id: 'missing-bin-photo',
      path: 'assets/${'c' * 64}.png',
      mimeType: 'image/png',
      bytes: 1,
      sha256: 'c' * 64,
      width: 1,
      height: 1,
    );
    final project = base.copyWith(
      assets: [asset],
      components: [
        for (final component in base.components)
          component.type == MakerComponentType.background
              ? component.copyWith(assetId: asset.id)
              : component,
      ],
    );
    await _editor(tester, repository, project: project);
    for (final missing in [false, true]) {
      if (missing) repository.imageGate!.complete(null);
      await tester.pump();
      await tester.tap(find.text('导出'));
      await tester.pumpAndSettle();
      final item = find.widgetWithText(ListTile, '候选 BIN · 生成并预览');
      await tester.ensureVisible(item);
      await tester.pumpAndSettle();
      expect(tester.widget<ListTile>(item).enabled, isFalse);
      expect(tester.widget<ListTile>(item).onTap, isNull);
      expect(find.textContaining('照片尚未载入'), findsWidgets);
      expect(find.byType(MakerBinExportPage), findsNothing);
      Navigator.of(tester.element(item)).pop();
      await tester.pumpAndSettle();
    }
    expect(repository.reads, 1);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('候选生成时发现字形放不下不会打开预览或保存不完整BIN', (tester) async {
    final previous = FilePickerPlatform.instance;
    final picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    final base = _candidateProject(MakerDeviceProfiles.band8Pro);
    final time = base.components.firstWhere(
      (c) => c.type == MakerComponentType.time,
    );
    await _editor(
      tester,
      _Repository(),
      project: base.updateComponent(
        time.copyWith(rect: const MakerRect(x: 10, y: 10, width: 8, height: 8)),
      ),
    );
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    final item = find.widgetWithText(ListTile, '候选 BIN · 生成并预览');
    await tester.ensureVisible(item);
    await tester.pumpAndSettle();
    expect(tester.widget<ListTile>(item).enabled, isTrue);
    await tester.tap(item);
    await _pumpEngineUntil(
      tester,
      () => find.textContaining('BIN 候选生成被阻止').evaluate().isNotEmpty,
      reason: '光栅阶段的字形错误必须反馈到编辑器并停止候选生成',
    );
    expect(find.byType(MakerBinExportPage), findsNothing);
    expect(picker.saveAttempts, isEmpty);
    expect(picker.savedFiles, isEmpty);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('360px手机候选预览与八个模拟控件可滚动且无溢出', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await _editor(
      tester,
      _Repository(),
      project: _candidateProject(MakerDeviceProfiles.band8Pro),
    );
    await _openBinCandidate(tester);
    final scrollable = find
        .descendant(
          of: find.byType(MakerBinExportPage),
          matching: find.byType(Scrollable),
        )
        .first;
    for (final source in [
      'hour',
      'minute',
      'second',
      'year',
      'month',
      'day',
      'battery',
      'steps',
    ]) {
      final slider = find.byKey(ValueKey('bin-preview-$source'));
      await tester.scrollUntilVisible(slider, 200, scrollable: scrollable);
      await tester.ensureVisible(slider);
      await tester.pumpAndSettle();
      expect(tester.widget<Slider>(slider).onChanged, isNotNull);
      expect(tester.takeException(), isNull);
    }
    await _close(tester);
  });

  testWidgets('检查问题可定位越界组件并修正且支持撤销', (tester) async {
    final base = WatchfaceProject.create(
      profile: MakerDeviceProfiles.band9,
      template: MakerTemplate.blank,
    );
    final text =
        MakerComponent.create(
          type: MakerComponentType.text,
          profile: base.profile,
        ).copyWith(
          text: 'A',
          rect: const MakerRect(x: -10, y: 20, width: 100, height: 50),
        );
    await _editor(tester, _Repository(), project: base.addComponent(text));
    await tester.tap(find.byTooltip('检查问题'));
    await tester.pumpAndSettle();
    expect(find.textContaining('组件超出'), findsOneWidget);
    await tester.tap(find.text('修正').first);
    await tester.pumpAndSettle();
    expect(_canvas(tester).document.components.last.rect.x, 0);
    await tester.tap(find.byTooltip('撤销'));
    await tester.pump();
    expect(_canvas(tester).document.components.last.rect.x, -10);
    await _close(tester);
  });
  testWidgets('图片组件可选图、调整取景并保存缩放位置', (tester) async {
    final previous = FilePickerPlatform.instance;
    final picker = _Picker();
    picker.picked = Uint8List.fromList(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
      ),
    );
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    final repo = _Repository()..imageGate = Completer<Uint8List?>();
    repo.imageGate!.complete(picker.picked);
    await _editor(tester, repo, project: _project());
    await tester.tap(find.text('添加'));
    await tester.pump();
    await tester.tap(find.widgetWithText(ActionChip, '图片'));
    await tester.pump();
    for (
      var i = 0;
      i < 20 && find.byKey(const ValueKey('crop-preview')).evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 25));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    expect(find.byKey(const ValueKey('crop-preview')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    final zoom = find.byKey(const ValueKey('crop-zoom'));
    await tester.drag(zoom, const Offset(40, 0));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const ValueKey('crop-done')));
    for (
      var i = 0;
      i < 20 && find.byType(MakerCropPage).evaluate().isNotEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    for (var i = 0; i < 50 && (_canvas(tester).images.isEmpty); i++) {
      await tester.pump(const Duration(milliseconds: 25));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    final image = _canvas(tester).document.components
        .firstWhere((c) => c.type == MakerComponentType.image);
    expect(image.assetId, isNotNull);
    expect(image.crop.zoom, greaterThan(1));
    expect(repo.storedImage, picker.picked, reason: '原图不应被裁切覆盖');
    for (
      var i = 0;
      i < 80 &&
          tester
                  .widget<IconButton>(
                    find.widgetWithIcon(IconButton, Icons.undo),
                  )
                  .onPressed ==
              null;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 25));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    expect(
      tester
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byTooltip('撤销'));
    await tester.pump();
    expect(
      _canvas(tester).document.components
          .any((c) => c.type == MakerComponentType.image),
      isFalse,
    );
    await tester.tap(find.byTooltip('重做'));
    await tester.pump();
    expect(
      _canvas(tester).document.components
          .firstWhere((c) => c.type == MakerComponentType.image)
          .crop
          .toJson(),
      image.crop.toJson(),
    );
    await _close(tester);
  });

  testWidgets(
    '360px new project offers all ten templates and previews selected device before creating',
    (tester) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = _Repository();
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
      await tester.tap(find.text('开始制作'));
      await tester.pumpAndSettle();
      for (final template in MakerTemplate.values) {
        final chip = find.byKey(ValueKey('maker-template-${template.name}'));
        await tester.ensureVisible(chip);
        await tester.pumpAndSettle();
        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(tester.widget<ChoiceChip>(chip).selected, isTrue);
        expect(find.text(template.description), findsOneWidget);
        final preview = tester
            .widget<MakerCanvas>(
              find.byKey(const ValueKey('maker-template-preview')),
            )
            .document;
        expect(
          preview.components.map((c) => c.type),
          WatchfaceProject.create(
            profile: preview.profile,
            template: template,
          ).components.map((c) => c.type),
        );
      }
      final seconds = find.byKey(const ValueKey('maker-template-secondsClock'));
      await tester.ensureVisible(seconds);
      await tester.pumpAndSettle();
      await tester.tap(seconds);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(MakerDeviceProfiles.band10.name));
      await tester.pumpAndSettle();
      await tester.tap(find.text(MakerDeviceProfiles.band10.name));
      await tester.pumpAndSettle();
      final preview = tester
          .widget<MakerCanvas>(
            find.byKey(const ValueKey('maker-template-preview')),
          )
          .document;
      expect(preview.profile.id, 'band10');
      expect(
        preview.components
            .firstWhere((c) => c.type == MakerComponentType.time)
            .format,
        'HH:mm:ss',
      );
      await tester.ensureVisible(find.text('创建并开始编辑'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('创建并开始编辑'));
      await tester.pumpAndSettle();
      final opened = _canvas(tester).document;
      expect(opened.profile.id, 'band10');
      expect(opened.name, '我的含秒时钟');
      expect(
        opened.components.map((c) => c.toJson()..remove('id')).toList(),
        preview.components.map((c) => c.toJson()..remove('id')).toList(),
      );
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(repository.saved, isNotEmpty);
      expect(tester.takeException(), isNull);
      await _close(tester);
    },
  );

  testWidgets(
    'project copy menu disables actions while saving and leaves both projects available',
    (tester) async {
      final repository = _Repository()
        ..projects = [_project()]
        ..duplicateGate = Completer<void>();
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
      final menu = find.byKey(
        ValueKey('maker-project-menu-${repository.projects.first.id}'),
      );
      await tester.ensureVisible(menu);
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('创建副本'));
      await tester.pumpAndSettle();
      expect(repository.duplicateCalls, 1);
      expect(tester.widget<PopupMenuButton<String>>(menu).enabled, isFalse);
      expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNull,
      );
      repository.duplicateGate!.complete();
      await tester.pumpAndSettle();
      expect(repository.projects, hasLength(2));
      expect(find.text('测试作品 副本'), findsOneWidget);
      expect(tester.widget<PopupMenuButton<String>>(menu).enabled, isTrue);
      await tester.ensureVisible(find.text('测试作品 副本'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('测试作品 副本'));
      await tester.pumpAndSettle();
      expect(_canvas(tester).document.id, 'copied-ui-project');
      expect(tester.takeException(), isNull);
      await _close(tester);
    },
  );

  testWidgets('project copy failure keeps source and permits retry', (
    tester,
  ) async {
    final repository = _Repository()
      ..projects = [_project()]
      ..failDuplicate = true;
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
    final menu = find.byKey(
      ValueKey('maker-project-menu-${repository.projects.first.id}'),
    );
    for (var attempt = 0; attempt < 2; attempt++) {
      await tester.ensureVisible(menu);
      await tester.pumpAndSettle();
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('创建副本'));
      await tester.pumpAndSettle();
      if (attempt == 0) {
        expect(find.textContaining('创建副本失败'), findsOneWidget);
        expect(repository.projects, hasLength(1));
        expect(tester.widget<PopupMenuButton<String>>(menu).enabled, isTrue);
        repository.failDuplicate = false;
      }
    }
    expect(repository.duplicateCalls, 2);
    expect(repository.projects, hasLength(2));
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets(
    'slow project load accepts only one open and blocks stale home actions',
    (tester) async {
      _binTestViewport(tester);
      final first = _project();
      final second = first.copyWith(id: 'another-ui-project', name: '另一个作品');
      final repository = _Repository()
        ..projects = [first, second]
        ..loadGate = Completer<void>();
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
      final firstTap = tester
          .widget<ListTile>(find.widgetWithText(ListTile, first.name))
          .onTap!;
      final secondTap = tester
          .widget<ListTile>(find.widgetWithText(ListTile, second.name))
          .onTap!;
      final staleMenu = tester
          .widget<PopupMenuButton<String>>(
            find.byKey(ValueKey('maker-project-menu-${first.id}')),
          )
          .onSelected!;
      final staleNew = tester
          .widget<FloatingActionButton>(find.byType(FloatingActionButton))
          .onPressed!;
      firstTap();
      firstTap();
      secondTap();
      staleMenu('duplicate');
      staleMenu('delete');
      staleMenu('restore');
      staleNew();
      await tester.pumpAndSettle();
      expect(repository.loadCalls, 1);
      expect(repository.duplicateCalls, 0);
      expect(repository.deleteCalls, 0);
      expect(repository.historyCalls, 0);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('创建并开始编辑'), findsNothing);
      expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, first.name))
            .onTap,
        isNull,
      );
      repository.loadGate!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MakerEditorPage, skipOffstage: false), findsOneWidget);
      expect(_canvas(tester).document.id, first.id);
      await tester.tap(find.byTooltip('返回作品'));
      await tester.pumpAndSettle();
      expect(find.byType(MakerEditorPage, skipOffstage: false), findsNothing);
      expect(
        tester
            .widget<ListTile>(find.widgetWithText(ListTile, first.name))
            .onTap,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
      await _close(tester);
    },
  );

  for (final missing in [false, true]) {
    testWidgets(
      'project open ${missing ? 'missing' : 'failure'} releases busy state and allows retry',
      (tester) async {
        _binTestViewport(tester);
        final original = _project();
        final repository = _Repository()
          ..projects = [original]
          ..failLoad = !missing;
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
        if (missing) repository.projects = [];
        await tester.tap(find.text(original.name));
        await tester.pumpAndSettle();
        expect(
          find.textContaining(missing ? '作品已不存在' : '打开失败'),
          findsOneWidget,
        );
        expect(find.byType(MakerEditorPage), findsNothing);
        expect(
          tester
              .widget<FloatingActionButton>(find.byType(FloatingActionButton))
              .onPressed,
          isNotNull,
        );
        repository.projects = [original];
        repository.failLoad = false;
        await tester.tap(find.text(original.name));
        await tester.pumpAndSettle();
        expect(repository.loadCalls, 2);
        expect(
          find.byType(MakerEditorPage, skipOffstage: false),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await _close(tester);
      },
    );
  }

  testWidgets(
    'pending deletion excludes opens and copying until storage completes',
    (tester) async {
      _binTestViewport(tester);
      final first = _project();
      final second = first.copyWith(id: 'remaining-ui-project', name: '保留作品');
      final repository = _Repository()
        ..projects = [first, second]
        ..deleteGate = Completer<void>();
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
      final staleOpen = tester
          .widget<ListTile>(find.widgetWithText(ListTile, second.name))
          .onTap!;
      final menu = find.byKey(ValueKey('maker-project-menu-${first.id}'));
      final staleMenu = tester
          .widget<PopupMenuButton<String>>(menu)
          .onSelected!;
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除作品'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '取消'));
      await tester.pumpAndSettle();
      expect(repository.deleteCalls, 0);
      expect(tester.widget<PopupMenuButton<String>>(menu).enabled, isTrue);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除作品'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await tester.pumpAndSettle();
      staleOpen();
      staleMenu('duplicate');
      await tester.pumpAndSettle();
      expect(repository.deleteCalls, 1);
      expect(repository.loadCalls, 0);
      expect(repository.duplicateCalls, 0);
      expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNull,
      );
      repository.deleteGate!.complete();
      await tester.pumpAndSettle();
      expect(repository.projects.map((p) => p.id), [second.id]);
      expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
      await _close(tester);
    },
  );

  Future<void> homeForRestore(
    WidgetTester tester,
    _Repository repository,
  ) async {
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

  Future<void> openRestoreList(WidgetTester tester, String id) async {
    await tester.tap(find.byKey(ValueKey('maker-project-menu-$id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('恢复历史'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'restore history at 360px cancels, confirms and opens restored content',
    (tester) async {
      tester.view.physicalSize = const Size(360, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final current = _project();
      final points = List.generate(
        3,
        (i) => MakerRestorePoint(
          id: List.filled(64, '$i').join(),
          project: current.copyWith(
            name: '历史版本$i：照片与时间布局调整后的一个较长作品名称',
            updatedAt: DateTime.utc(2026, 11, 30, 10, 8, i),
          ),
        ),
      );
      final repository = _Repository()
        ..projects = [current]
        ..restorePoints = points
        ..restoreGate = Completer<void>();
      await homeForRestore(tester, repository);
      final menu = find.byKey(ValueKey('maker-project-menu-${current.id}'));
      final staleMenu = tester
          .widget<PopupMenuButton<String>>(menu)
          .onSelected!;
      final staleOpen = tester
          .widget<ListTile>(find.widgetWithText(ListTile, current.name))
          .onTap!;
      final staleNew = tester
          .widget<FloatingActionButton>(find.byType(FloatingActionButton))
          .onPressed!;
      await openRestoreList(tester, current.id);
      for (final point in points) {
        expect(
          find.byKey(ValueKey('maker-restore-point-${point.id}')),
          findsOneWidget,
        );
      }
      expect(find.textContaining('不包含未保存的编辑'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(
        find.byKey(const ValueKey('maker-restore-list-cancel')),
      );
      await tester.tap(find.byKey(const ValueKey('maker-restore-list-cancel')));
      await tester.pumpAndSettle();
      expect(repository.restoreCalls, 0);
      expect(tester.widget<PopupMenuButton<String>>(menu).enabled, isTrue);
      await openRestoreList(tester, current.id);
      await tester.tap(
        find.byKey(ValueKey('maker-restore-point-${points.first.id}')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('恢复前的版本会保留'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('maker-restore-confirm-cancel')),
      );
      await tester.pumpAndSettle();
      expect(repository.restoreCalls, 0);
      await openRestoreList(tester, current.id);
      await tester.tap(
        find.byKey(ValueKey('maker-restore-point-${points.first.id}')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('maker-restore-confirm')));
      await tester.pumpAndSettle();
      staleMenu('restore');
      staleMenu('duplicate');
      staleMenu('delete');
      staleOpen();
      staleNew();
      await tester.pumpAndSettle();
      expect(repository.restoreCalls, 1);
      expect(repository.restoredPointId, points.first.id);
      expect(repository.historyCalls, 3);
      expect(repository.loadCalls, 0);
      expect(repository.duplicateCalls, 0);
      expect(repository.deleteCalls, 0);
      expect(find.byType(MakerEditorPage), findsNothing);
      expect(tester.widget<PopupMenuButton<String>>(menu).enabled, isFalse);
      repository.restoreGate!.complete();
      await tester.pumpAndSettle();
      expect(repository.projects.single.id, current.id);
      expect(repository.projects.single.name, points.first.project.name);
      expect(find.byType(MakerEditorPage), findsNothing);
      expect(tester.widget<PopupMenuButton<String>>(menu).enabled, isTrue);
      await tester.tap(
        find.widgetWithText(ListTile, points.first.project.name),
      );
      await tester.pumpAndSettle();
      expect(
        _canvas(tester).document.toJson()..remove('updatedAt'),
        points.first.project.toJson()..remove('updatedAt'),
      );
      expect(tester.takeException(), isNull);
      await _close(tester);
    },
  );

  testWidgets(
    'restore history pending lookup excludes stale actions and empty result unlocks',
    (tester) async {
      _binTestViewport(tester);
      final current = _project();
      final repository = _Repository()
        ..projects = [current]
        ..historyGate = Completer<void>();
      await homeForRestore(tester, repository);
      final staleMenu = tester
          .widget<PopupMenuButton<String>>(
            find.byKey(ValueKey('maker-project-menu-${current.id}')),
          )
          .onSelected!;
      final staleOpen = tester
          .widget<ListTile>(find.widgetWithText(ListTile, current.name))
          .onTap!;
      final staleNew = tester
          .widget<FloatingActionButton>(find.byType(FloatingActionButton))
          .onPressed!;
      staleMenu('restore');
      staleMenu('restore');
      staleMenu('duplicate');
      staleMenu('delete');
      staleOpen();
      staleNew();
      await tester.pumpAndSettle();
      expect(repository.historyCalls, 1);
      expect(repository.restoreCalls, 0);
      expect(repository.loadCalls, 0);
      expect(repository.duplicateCalls, 0);
      expect(repository.deleteCalls, 0);
      expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNull,
      );
      repository.historyGate!.complete();
      await tester.pumpAndSettle();
      expect(find.textContaining('暂无恢复点'), findsOneWidget);
      expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
      await _close(tester);
    },
  );

  for (final failAtLookup in [true, false]) {
    testWidgets(
      'restore history ${failAtLookup ? 'lookup failure' : 'expired point'} unlocks and retries',
      (tester) async {
        _binTestViewport(tester);
        final current = _project();
        final point = MakerRestorePoint(
          id: List.filled(64, 'a').join(),
          project: current.copyWith(name: '待恢复作品'),
        );
        final repository = _Repository()
          ..projects = [current]
          ..restorePoints = [point]
          ..failHistory = failAtLookup
          ..failRestore = !failAtLookup;
        await homeForRestore(tester, repository);
        await openRestoreList(tester, current.id);
        if (!failAtLookup) {
          await tester.tap(
            find.byKey(ValueKey('maker-restore-point-${point.id}')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('maker-restore-confirm')));
          await tester.pumpAndSettle();
        }
        expect(find.textContaining('恢复失败'), findsOneWidget);
        expect(repository.projects.single.name, current.name);
        expect(
          tester
              .widget<FloatingActionButton>(find.byType(FloatingActionButton))
              .onPressed,
          isNotNull,
        );
        repository.failHistory = false;
        repository.failRestore = false;
        await openRestoreList(tester, current.id);
        await tester.tap(
          find.byKey(ValueKey('maker-restore-point-${point.id}')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('maker-restore-confirm')));
        await tester.pumpAndSettle();
        expect(repository.projects.single.name, point.project.name);
        expect(repository.restoreCalls, failAtLookup ? 1 : 2);
        expect(find.byType(MakerEditorPage), findsNothing);
        expect(tester.takeException(), isNull);
        await _close(tester);
      },
    );
  }

  for (final duringLookup in [true, false]) {
    testWidgets(
      'restore history unmount during ${duringLookup ? 'lookup' : 'write'} ignores completion safely',
      (tester) async {
        _binTestViewport(tester);
        final current = _project();
        final gate = Completer<void>();
        final point = MakerRestorePoint(
          id: List.filled(64, 'b').join(),
          project: current,
        );
        final repository = _Repository()
          ..projects = [current]
          ..restorePoints = [point]
          ..historyGate = duringLookup ? gate : null
          ..restoreGate = duringLookup ? null : gate;
        await homeForRestore(tester, repository);
        await openRestoreList(tester, current.id);
        if (!duringLookup) {
          await tester.tap(
            find.byKey(ValueKey('maker-restore-point-${point.id}')),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('maker-restore-confirm')));
          await tester.pumpAndSettle();
        }
        await tester.pumpWidget(const SizedBox.shrink());
        gate.complete();
        await tester.pumpAndSettle();
        expect(repository.historyCalls, 1);
        expect(repository.restoreCalls, duringLookup ? 0 : 1);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('新建选择设备模板，保留小白四入口并自动保存新工程', (tester) async {
    final repository = _Repository();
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
    await tester.tap(find.text('开始制作'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('简约模板'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('简约模板'));
    await tester.ensureVisible(find.text(MakerDeviceProfiles.band9Pro.name));
    await tester.pumpAndSettle();
    await tester.tap(find.text(MakerDeviceProfiles.band9Pro.name));
    await tester.ensureVisible(find.text('创建并开始编辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('创建并开始编辑'));
    await tester.pumpAndSettle();
    expect(find.byType(MakerEditorPage), findsOneWidget);
    for (final label in ['背景', '添加', '样式', '图层']) {
      expect(find.widgetWithText(NavigationDestination, label), findsOneWidget);
    }
    expect(
      _canvas(tester).document.profile.id,
      MakerDeviceProfiles.band9Pro.id,
    );
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(repository.saved, hasLength(1));
    expect(find.textContaining('未保存'), findsNothing);
    await _close(tester);
  });

  testWidgets('打开已有作品，添加组件、撤销重做并手动保存', (tester) async {
    final repository = _Repository()..projects = [_project()];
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
    await tester.tap(find.text('测试作品'));
    await tester.pumpAndSettle();
    final original = _canvas(tester).document.components.length;
    await _addDate(tester);
    expect(_canvas(tester).document.components, hasLength(original + 1));
    await tester.tap(find.byTooltip('撤销'));
    await tester.pump();
    expect(_canvas(tester).document.components, hasLength(original));
    await tester.tap(find.byTooltip('重做'));
    await tester.pump();
    expect(_canvas(tester).document.components, hasLength(original + 1));
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(repository.saved.single.components, hasLength(original + 1));
    expect(find.textContaining('未保存'), findsNothing);
    await _close(tester);
  });

  testWidgets('连续编辑防抖，保存中新增编辑不会被旧快照覆盖', (tester) async {
    final repository = _Repository()..saveGate = Completer<void>();
    await _editor(tester, repository);
    final original = _canvas(tester).document.components.length;
    await _addDate(tester);
    await tester.pump(const Duration(milliseconds: 500));
    await _addDate(tester);
    await tester.pump(const Duration(milliseconds: 799));
    expect(repository.saved, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(repository.saved.single.components, hasLength(original + 2));
    await _addDate(tester);
    expect(_canvas(tester).document.components, hasLength(original + 3));
    repository.saveGate!.complete();
    await tester.pump();
    expect(_canvas(tester).document.components, hasLength(original + 3));
    expect(find.textContaining('未保存'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    expect(repository.saved, hasLength(2));
    expect(repository.saved.last.components, hasLength(original + 3));
    expect(find.textContaining('未保存'), findsNothing);
    await _close(tester);
  });

  testWidgets('照片组件宽高滑块缩小再放大后立即刷新画布分辨率', (tester) async {
    _binTestViewport(tester);
    final png = await _solidPng(tester, const Color(0xFF234567));
    final hash = crypto.sha256.convert(png).toString();
    final asset = MakerAsset(
      id: 'resize-photo',
      path: 'assets/$hash.png',
      mimeType: 'image/png',
      bytes: png.length,
      sha256: hash,
      width: 2000,
      height: 2000,
    );
    final base = WatchfaceProject.create(
      profile: MakerDeviceProfiles.band8Pro,
      template: MakerTemplate.blank,
      name: '照片尺寸滑块',
    );
    final photo =
        MakerComponent.create(
          type: MakerComponentType.image,
          profile: base.profile,
          layer: 1,
        ).copyWith(
          assetId: asset.id,
          rect: const MakerRect(x: 0, y: 0, width: 336, height: 480),
        );
    final project = base.copyWith(
      assets: [asset],
      components: [...base.components, photo],
    );
    final repository = _Repository()..imageBytesById[asset.id] = png;
    await _editor(tester, repository, project: project);
    await _pumpEngineUntil(
      tester,
      () => _canvas(tester).images[asset.id]?.width == 480,
      reason: '336×480框内的方形照片初始应按裁剪分辨率解码',
    );
    expect(repository.reads, 1);

    await _selectPhotoLayer(tester, 0);
    await _dragSliderToEdge(tester, _dimensionSlider(336), toMax: false);
    await _dragSliderToEdge(tester, _dimensionSlider(480), toMax: false);
    await _pumpEngineUntil(
      tester,
      () => _canvas(tester).images[asset.id]?.width == 24,
      reason: '宽高都缩至最小后应释放不再需要的大尺寸缓存',
    );
    expect(_canvas(tester).images[asset.id]!.height, 24);
    expect(repository.reads, 2);

    await _dragSliderToEdge(tester, _dimensionSlider(336), toMax: true);
    await _pumpEngineUntil(
      tester,
      () => _canvas(tester).images[asset.id]?.width == 336,
      reason: '放大宽度结束拖动后应同步刷新照片解码尺寸',
    );
    await _dragSliderToEdge(tester, _dimensionSlider(480), toMax: true);
    await _pumpEngineUntil(
      tester,
      () => _canvas(tester).images[asset.id]?.width == 480,
      reason: '放大高度结束拖动后应在进入预览前恢复完整框所需分辨率',
    );
    expect(_canvas(tester).images[asset.id]!.height, 480);
    final resized = _canvas(tester).document.components
        .firstWhere((component) => component.id == photo.id);
    expect(resized.rect.width, 336);
    expect(resized.rect.height, 480);
    expect(repository.reads, 4);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('三张大照片先缩小A再放大C可在缓存预算内恢复清晰度', (tester) async {
    _binTestViewport(tester);
    final setup = await _largePhotoProject(
      tester,
      photos: [('photo-A', 4), ('photo-B', 4), ('photo-C', 1)],
    );
    await _editor(tester, setup.repository, project: setup.project);
    await _pumpEngineUntil(
      tester,
      () => setup.ids.every(_canvas(tester).images.containsKey),
      reason: '三张合法照片都应完成初次加载',
    );
    final ids = setup.ids;
    expect(_canvas(tester).images[ids[0]]!.width, 1920);
    expect(_canvas(tester).images[ids[1]]!.width, 1920);
    expect(_canvas(tester).images[ids[2]]!.width, 480);
    expect(_decodedCachePixels(_canvas(tester)), 7603200);

    await _selectPhotoLayer(tester, 2);
    await _setSelectedPhotoZoom(tester, toMax: false);
    await _pumpEngineUntil(
      tester,
      () => _canvas(tester).images[ids[0]]?.width == 480,
      reason: '将A的取景缩放降至1倍后应及时释放像素预算',
    );
    expect(_canvas(tester).images[ids[1]]!.width, 1920);
    expect(_canvas(tester).images[ids[2]]!.width, 480);
    expect(_decodedCachePixels(_canvas(tester)), 4147200);

    await _selectPhotoLayer(tester, 0);
    await _setSelectedPhotoZoom(tester, toMax: true);
    await _pumpEngineUntil(
      tester,
      () => _canvas(tester).images[ids[2]]?.width == 1920,
      reason: 'A缩小后放大C应在8M预算内成功解码',
    );
    expect(_canvas(tester).images[ids[0]]!.width, 480);
    expect(_canvas(tester).images[ids[1]]!.width, 1920);
    expect(_canvas(tester).images[ids[2]]!.height, 1920);
    final crops = _canvas(tester).document.components
        .where((component) => component.assetId != null)
        .map((component) => component.crop.zoom);
    expect(crops, orderedEquals([1, 4, 4]));
    expect(_decodedCachePixels(_canvas(tester)), 7603200);
    expect(setup.repository.reads, 5);
    expect(find.textContaining('照片读取失败'), findsNothing);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('第三张照片超出8M缓存预算时预检拒绝且不追加解码', (tester) async {
    _binTestViewport(tester);
    final setup = await _largePhotoProject(
      tester,
      photos: [('photo-A', 4), ('photo-B', 4), ('photo-C', 1)],
    );
    await _editor(tester, setup.repository, project: setup.project);
    await _pumpEngineUntil(
      tester,
      () => setup.ids.every(_canvas(tester).images.containsKey),
      reason: '预算测试的三张照片初始都应加载',
    );
    final ids = setup.ids;
    expect(_decodedCachePixels(_canvas(tester)), 7603200);
    final readsBefore = setup.repository.reads;

    await _selectPhotoLayer(tester, 0);
    await _setSelectedPhotoZoom(tester, toMax: true);
    await _pumpEngineUntil(
      tester,
      () => find.textContaining('预览照片总像素过多').evaluate().isNotEmpty,
      reason: '第三张放大后总需求超过8M时应显示预检拒绝提示',
    );
    expect(_canvas(tester).images[ids[0]]!.width, 1920);
    expect(_canvas(tester).images[ids[1]]!.width, 1920);
    expect(_canvas(tester).images[ids[2]]!.width, 480);
    expect(_canvas(tester).images[ids[2]]!.height, 480);
    expect(
      _canvas(tester).document.components
          .firstWhere((component) => component.assetId == ids[2])
          .crop
          .zoom,
      4,
    );
    expect(_decodedCachePixels(_canvas(tester)), 7603200);
    expect(setup.repository.reads, readsBefore);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('放大照片取景会重读原图，实际BIN保留原生像素细节', (tester) async {
    _binTestViewport(tester);
    final previous = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _Picker();
    addTearDown(() => FilePickerPlatform.instance = previous);
    final photo = (await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawRect(
        const Rect.fromLTWH(0, 0, 1600, 1600),
        Paint()..color = Colors.black,
      );
      for (var x = 0; x < 1600; x += 2) {
        canvas.drawRect(
          Rect.fromLTWH(x.toDouble(), 0, 1, 1600),
          Paint()
            ..color = Colors.white
            ..isAntiAlias = false,
        );
      }
      final picture = recorder.endRecording();
      try {
        final image = await picture.toImage(1600, 1600);
        final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        return (
          image: image,
          png: Uint8List.fromList(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          ),
        );
      } finally {
        picture.dispose();
      }
    }))!;
    addTearDown(photo.image.dispose);
    final hash = crypto.sha256.convert(photo.png).toString();
    final asset = MakerAsset(
      id: 'detail-photo',
      path: 'assets/$hash.png',
      mimeType: 'image/png',
      bytes: photo.png.length,
      sha256: hash,
      width: 1600,
      height: 1600,
    );
    final base = WatchfaceProject.create(
      profile: MakerDeviceProfiles.band8Pro,
      template: MakerTemplate.blank,
      name: 'Photo detail',
    );
    final project = base
        .copyWith(assets: [asset])
        .updateComponent(base.components.single.copyWith(assetId: asset.id));
    final repository = _Repository()
      ..imageGate = (Completer<Uint8List?>()..complete(photo.png));
    await _editor(tester, repository, project: project);
    await _pumpEngineUntil(
      tester,
      () => _canvas(tester).images.containsKey(asset.id),
      reason: '初次打开应从持久化PNG加载画布照片',
    );
    expect(_canvas(tester).images[asset.id]!.width, 480);
    expect(repository.reads, 1);
    await tester.tap(find.text('调整取景'));
    await _pumpEngineUntil(
      tester,
      () => find.byType(MakerCropPage).evaluate().isNotEmpty,
      reason: '已有照片应可重新调整取景',
    );
    await tester.pumpAndSettle();
    final zoom = find.byKey(const ValueKey('crop-zoom'));
    await tester.drag(zoom, Offset(tester.getSize(zoom).width, 0));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('crop-done')));
    await _pumpEngineUntil(
      tester,
      () =>
          find.byType(MakerCropPage).evaluate().isEmpty &&
          _canvas(tester).images[asset.id]?.width == 1600,
      reason: '4倍取景应重新解码原图，不能继续放大480px缓存',
    );
    expect(_canvas(tester).document.components.single.crop.zoom, 4);
    expect(repository.reads, 2);
    final edited = _canvas(tester).document;
    final expected = (await tester.runAsync(
      () => renderMakerPng(edited, images: {asset.id: photo.image}),
    ))!;
    final page = await _openBinCandidate(tester);
    final actualPixels = await _decodePng(tester, page.result.previewPng);
    final expectedPixels = await _decodePng(tester, expected);
    expect(
      actualPixels.rgba,
      orderedEquals(expectedPixels.rgba),
      reason: '通过真实缓存加载和取景操作后的BIN应与原图光栅结果逐像素一致',
    );
    expect(repository.reads, 2, reason: '导出复用已经满足取景分辨率的缓存');
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('锁定背景阻止旧照片和改色回调，解锁后恢复编辑', (tester) async {
    _binTestViewport(tester);
    final previous = FilePickerPlatform.instance;
    final picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previous);
    await _editor(tester, _Repository());
    final original = _canvas(tester).document.components.firstWhere(
      (component) => component.type == MakerComponentType.background,
    );

    final photoAction = tester
        .widget<FilledButton>(
          find.ancestor(
            of: find.text('选择照片'),
            matching: find.byWidgetPredicate(
              (widget) => widget is FilledButton,
            ),
          ),
        )
        .onPressed!;
    final colorAction = tester
        .widget<InkWell>(
          find.descendant(
            of: find.bySemanticsLabel('颜色 ffffffff'),
            matching: find.byType(InkWell),
          ),
        )
        .onTap!;
    final navigation = find.byType(NavigationBar);
    await tester.tap(
      find.descendant(of: navigation, matching: find.text('图层')),
    );
    await tester.pump();
    final background = find.widgetWithText(ListTile, '背景');
    final lock = find.descendant(
      of: background,
      matching: find.byTooltip('锁定组件'),
    );
    await tester.ensureVisible(lock);
    await tester.tap(lock);
    await tester.pump();

    // Invoke callbacks captured before locking: state guards must still hold.
    photoAction();
    colorAction();
    await tester.pump();
    expect(picker.pickCount, 0);
    final locked = _canvas(tester).document.components.firstWhere(
      (component) => component.type == MakerComponentType.background,
    );
    expect(locked.toJson(), original.copyWith(locked: true).toJson());

    await tester.tap(
      find.descendant(of: navigation, matching: find.text('背景')),
    );
    await tester.pump();
    expect(find.text('背景已锁定，请先在「图层」解锁。'), findsOneWidget);
    expect(find.text('选择照片'), findsNothing);
    expect(find.bySemanticsLabel('颜色 ffffffff'), findsNothing);

    await tester.tap(
      find.descendant(of: navigation, matching: find.text('图层')),
    );
    await tester.pump();
    final unlock = find.descendant(
      of: find.widgetWithText(ListTile, '背景'),
      matching: find.byTooltip('解锁组件'),
    );
    await tester.ensureVisible(unlock);
    await tester.tap(unlock);
    await tester.pump();
    await tester.tap(
      find.descendant(of: navigation, matching: find.text('背景')),
    );
    await tester.pump();
    await tester.tap(find.text('选择照片'));
    await tester.pump();
    expect(picker.pickCount, 1);
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('照片不透明度可撤销重做和保存，隐藏文字样式控件', (tester) async {
    _binTestViewport(tester);
    final base = _project();
    final image = MakerComponent.create(
      type: MakerComponentType.image,
      profile: base.profile,
    );
    final repository = _Repository();
    await _editor(tester, repository, project: base.addComponent(image));

    await tester.tap(find.text('图层'));
    await tester.pump();
    final layer = find.widgetWithText(ListTile, '图片');
    await tester.ensureVisible(layer);
    await tester.tap(layer);
    await tester.pump();
    await tester.tap(find.text('样式'));
    await tester.pump();
    expect(find.byTooltip('粗体'), findsNothing);
    expect(find.text('左对齐'), findsNothing);
    expect(find.bySemanticsLabel('颜色 ffffffff'), findsNothing);

    final opacity = find.byKey(const ValueKey('maker-image-opacity'));
    await tester.ensureVisible(opacity);
    await tester.drag(opacity, Offset(-tester.getSize(opacity).width / 3, 0));
    await tester.pump();
    final changed = _canvas(tester).document.components
        .firstWhere((component) => component.id == image.id);
    expect(changed.style.opacity, inInclusiveRange(0, .99));
    expect(changed.style.fontSize, image.style.fontSize);
    expect(changed.style.bold, image.style.bold);

    await tester.tap(find.byTooltip('撤销'));
    await tester.pump();
    expect(
      _canvas(tester).document.components
          .firstWhere((component) => component.id == image.id)
          .style
          .opacity,
      1,
    );
    await tester.tap(find.byTooltip('重做'));
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(
      repository.saved.last.components
          .firstWhere((component) => component.id == image.id)
          .style
          .opacity,
      changed.style.opacity,
    );
    expect(tester.takeException(), isNull);
    await _close(tester);
  });

  testWidgets('文字组件显示编辑入口并能修改内容', (tester) async {
    final base = _project();
    final text = MakerComponent.create(
      type: MakerComponentType.text,
      profile: base.profile,
    );
    final project = base.addComponent(text);
    await _editor(tester, _Repository(), project: project);
    await tester.tap(find.text('图层'));
    await tester.pump();
    final textLayer = find.widgetWithText(ListTile, '文字');
    await tester.ensureVisible(textLayer);
    await tester.pumpAndSettle();
    await tester.tap(textLayer);
    await tester.pump();
    await tester.tap(find.text('样式'));
    await tester.pump();
    expect(find.text('编辑文字'), findsOneWidget);
    await tester.tap(find.text('编辑文字'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '手腕新文字');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(
      _canvas(tester).document.components
          .firstWhere((c) => c.id == text.id)
          .text,
      '手腕新文字',
    );
    await _close(tester);
  });

  for (final profile in [
    MakerDeviceProfiles.band9,
    MakerDeviceProfiles.band11,
    MakerDeviceProfile.custom(
      id: 'custom-same-size-as-band8',
      name: '自定义192x490',
      width: 192,
      height: 490,
    ),
  ]) {
    testWidgets('${profile.id} 保留禁用设备BIN，不因尺寸相同而放行', (tester) async {
      await _editor(tester, _Repository(), project: _candidateProject(profile));
      await tester.tap(find.text('导出'));
      await tester.pumpAndSettle();
      final finder = find.widgetWithText(ListTile, '设备 BIN · 尚未验证');
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      final item = tester.widget<ListTile>(finder);
      expect(item.enabled, isFalse);
      expect(item.onTap, isNull);
      expect((item.subtitle! as Text).data, profile.binExportReason);
      expect(find.text('候选 BIN · 生成并预览'), findsNothing);
      expect(find.byType(MakerBinExportPage), findsNothing);
      expect(tester.takeException(), isNull);
      await _close(tester);
    });
  }

  testWidgets('退到后台立即保存，失败保留未保存状态并允许重试', (tester) async {
    final repository = _Repository()..failSave = true;
    await _editor(tester, repository);
    await _addDate(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(repository.saved, hasLength(1));
    expect(find.textContaining('未保存'), findsOneWidget);
    expect(find.textContaining('保存失败'), findsOneWidget);
    repository.failSave = false;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.tap(find.text('保存'));
    await tester.pump();
    expect(repository.saved, hasLength(2));
    expect(find.textContaining('未保存'), findsNothing);
    await _close(tester);
  });

  testWidgets('照片背景改色后撤销重做会重新加载引用图片', (tester) async {
    final repository = _Repository()..imageGate = Completer<Uint8List?>();
    repository.imageGate!.complete(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
      ),
    );
    final base = _project();
    final project = base.copyWith(
      assets: [
        MakerAsset(
          id: 'history-photo',
          path: 'assets/${'b' * 64}.png',
          mimeType: 'image/png',
          bytes: 1,
          sha256: 'b' * 64,
          width: 1,
          height: 1,
        ),
      ],
      components: [
        ...base.components.where(
          (c) => c.type != MakerComponentType.background,
        ),
        MakerComponent.create(
          type: MakerComponentType.background,
          profile: base.profile,
        ).copyWith(assetId: 'history-photo', layer: -1),
      ],
    );
    await _editor(tester, repository, project: project);
    for (var i = 0; i < 30 && _canvas(tester).images.isEmpty; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    expect(_canvas(tester).images.keys, contains('history-photo'));
    final color = find.bySemanticsLabel('颜色 ffffffff');
    expect(color, findsOneWidget);
    await tester.tap(color);
    await tester.pump();
    expect(
      _canvas(tester).document.components
          .any((c) => c.assetId == 'history-photo'),
      false,
    );
    await tester.tap(find.byTooltip('撤销'));
    for (var i = 0; i < 30 && _canvas(tester).images.isEmpty; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    expect(
      _canvas(tester).document.components
          .any((c) => c.assetId == 'history-photo'),
      true,
    );
    expect(_canvas(tester).images.keys, contains('history-photo'));
    expect(repository.reads, greaterThanOrEqualTo(2));
    await _close(tester);
  });

  testWidgets('导出能力真实展示，设备 BIN 禁用，PNG 等图片加载再输出', (tester) async {
    final previousPicker = FilePickerPlatform.instance;
    final picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previousPicker);
    final repository = _Repository()..imageGate = Completer<Uint8List?>();
    final base = _project();
    final asset = MakerAsset(
      id: 'photo',
      path: 'assets/${'a' * 64}.png',
      mimeType: 'image/png',
      bytes: 1,
      sha256: 'a' * 64,
      width: 1,
      height: 1,
    );
    final project = base.copyWith(
      assets: [asset],
      components: [
        ...base.components.where(
          (c) => c.type != MakerComponentType.background,
        ),
        MakerComponent.create(
          type: MakerComponentType.background,
          profile: base.profile,
        ).copyWith(assetId: asset.id, layer: -1),
      ],
    );
    await _editor(tester, repository, project: project);
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    expect(find.text('工程 ZIP（.wfproject）'), findsOneWidget);
    expect(find.text('工程 JSON'), findsOneWidget);
    final bin = tester.widget<ListTile>(
      find.widgetWithText(ListTile, '设备 BIN · 尚未验证'),
    );
    expect(bin.enabled, isFalse);
    expect(bin.onTap, isNull);
    await tester.tap(find.text('预览 PNG'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(picker.bytes, isNull);
    expect(repository.reads, 1, reason: '导出应等待已在进行的图片加载');
    repository.imageGate!.complete(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
      ),
    );
    // Image codec and PNG encoder run on the engine rather than the fake clock.
    for (var i = 0; i < 100 && picker.bytes == null; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await tester.pump();
    expect(picker.mimeType, 'image/png');
    expect(picker.fileName, '测试作品.png');
    expect(picker.bytes, isNotNull);
    final codec = await tester.runAsync(
      () => ui.instantiateImageCodec(picker.bytes!),
    );
    final frame = await tester.runAsync(() => codec!.getNextFrame());
    expect(frame!.image.width, project.profile.width);
    expect(frame.image.height, project.profile.height);
    frame.image.dispose();
    codec!.dispose();
    await _close(tester);
  });

  testWidgets('含图工程JSON导出由仓库读取照片字节', (tester) async {
    final previousPicker = FilePickerPlatform.instance;
    final picker = _Picker();
    FilePickerPlatform.instance = picker;
    addTearDown(() => FilePickerPlatform.instance = previousPicker);
    final repository = _Repository()..imageGate = Completer<Uint8List?>();
    final base = _project();
    final asset = MakerAsset(
      id: 'photo',
      path: 'assets/${'a' * 64}.png',
      mimeType: 'image/png',
      bytes: 1,
      sha256: 'a' * 64,
      width: 1,
      height: 1,
    );
    final project = base.copyWith(
      assets: [asset],
      components: [
        ...base.components.where(
          (c) => c.type != MakerComponentType.background,
        ),
        MakerComponent.create(
          type: MakerComponentType.background,
          profile: base.profile,
        ).copyWith(assetId: asset.id, layer: -1),
      ],
    );
    await _editor(tester, repository, project: project);
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('工程 JSON'));
    await tester.pump(const Duration(milliseconds: 400));
    repository.imageGate!.complete(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
      ),
    );
    for (var i = 0; i < 40 && picker.bytes == null; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    expect(repository.exportedJsonProject?.assets.single.id, 'photo');
    expect(picker.fileName, '测试作品.json');
    expect(picker.mimeType, 'application/json');
    expect(picker.bytes, isNotNull);
    await _close(tester);
  });
}
