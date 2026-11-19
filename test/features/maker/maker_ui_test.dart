import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:cross_file/cross_file.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';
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
  bool failSave = false;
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
  Future<WatchfaceProject?> load(String id) async =>
      projects.where((p) => p.id == id).firstOrNull;

  @override
  Future<void> save(WatchfaceProject project) async {
    saved.add(project);
    await saveGate?.future;
    if (failSave) throw StateError('test save failure');
  }

  @override
  Future<Uint8List?> readAsset(WatchfaceProject project, String assetId) {
    reads++;
    return imageGate!.future;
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);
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
    await tester.tap(find.widgetWithText(ChoiceChip, '12小时'));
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
    await tester.tap(find.widgetWithText(ChoiceChip, '日/月'));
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
    await tester.tap(find.text('简约模板'));
    await tester.tap(find.text(MakerDeviceProfiles.band9Pro.name));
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

  testWidgets('导出菜单始终阻止未经真机验证的设备BIN', (tester) async {
    await _editor(tester, _Repository(), project: _project());
    await tester.tap(find.text('导出'));
    await tester.pumpAndSettle();
    expect(find.text('设备 BIN · 尚未验证'), findsOneWidget);
    expect(find.textContaining('暂不可导出安装'), findsOneWidget);
    final item = tester.widget<ListTile>(
      find.widgetWithText(ListTile, '设备 BIN · 尚未验证'),
    );
    expect(item.enabled, isFalse);
    await _close(tester);
  });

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
