import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:cross_file/cross_file.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:material_ui/material_ui.dart';
import 'package:oronbox/src/app/app_localizations_delegates.dart';
import 'package:oronbox/src/app/generated/app_localizations.dart';
import 'package:oronbox/src/features/maker/data/maker_project_repository.dart';
import 'package:oronbox/src/features/maker/domain/maker_domain.dart';
import 'package:oronbox/src/features/maker/presentation/maker_canvas.dart';
import 'package:oronbox/src/features/maker/presentation/maker_editor_page.dart';
import 'package:oronbox/src/features/maker/presentation/maker_fonts.dart';
import 'package:oronbox/src/features/maker/presentation/maker_image_plan.dart';

const _a = 'unit-image-a';
const _b = 'unit-image-b';
const _profile = MakerDeviceProfiles.band8Pro;
const _editKey = ValueKey('maker-edit-unit-image');
const _clearKey = ValueKey('maker-clear-unit-image');
const _dialogKey = ValueKey('maker-unit-image-dialog');
const _pickKey = ValueKey('maker-unit-image-pick');
const _applyKey = ValueKey('maker-unit-image-apply');
const _cancelKey = ValueKey('maker-unit-image-cancel');
const _errorKey = ValueKey('maker-unit-image-error');
const _textKey = ValueKey('maker-number-unit');
const _textInputKey = ValueKey('maker-number-unit-input');
const _maxBytes = 1024 * 1024;

WatchfaceProject _project({
  MakerComponentType type = MakerComponentType.battery,
  bool locked = false,
  String? unitText,
  double opacity = 1,
}) =>
    WatchfaceProject.create(
      profile: _profile,
      id: 'unit-image-ui',
      name: '单位图片交互',
      template: MakerTemplate.blank,
      now: DateTime.utc(2026, 12, 5),
    ).copyWith(
      components: [
        const MakerComponent(
          id: 'unit-image-background',
          type: MakerComponentType.background,
          rect: MakerRect(x: 0, y: 0, width: 336, height: 480),
          style: MakerStyle(color: 0xFF101820),
        ),
        MakerComponent(
          id: _a,
          type: type,
          layer: 1,
          locked: locked,
          unitText: unitText,
          text: type == MakerComponentType.text ? 'A TEXT' : '',
          rect: const MakerRect(x: 24, y: 70, width: 280, height: 180),
          style: MakerStyle(fontSize: 24, opacity: opacity, alignment: 'left'),
        ),
        const MakerComponent(
          id: _b,
          type: MakerComponentType.steps,
          layer: 2,
          rect: MakerRect(x: 24, y: 320, width: 280, height: 60),
          style: MakerStyle(fontSize: 24, alignment: 'left'),
        ),
      ],
    );

Uint8List _png({int width = 19, int height = 11, int marker = 0}) {
  final bitmap = image.Image(width: width, height: height, numChannels: 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      bitmap.setPixelRgba(x, y, 220, 24 + marker, 68, x < width ~/ 3 ? 0 : 192);
    }
  }
  return Uint8List.fromList(image.encodePng(bitmap));
}

Uint8List _jpeg() => Uint8List.fromList(
  image.encodeJpg(image.decodePng(_png(width: 31, height: 17))!, quality: 90),
);

Uint8List _paddedPng(Uint8List bytes, int length) {
  // Ancillary chunk with a valid CRC: this isolates the byte budget from format.
  final payloadLength = length - bytes.length - 12;
  if (payloadLength < 0) throw ArgumentError.value(length);
  final result = Uint8List(length);
  final at = bytes.length - 12;
  result.setRange(0, at, bytes);
  final data = ByteData.sublistView(result);
  data.setUint32(at, payloadLength);
  result.setRange(at + 4, at + 8, ascii.encode('raNd'));
  data.setUint32(
    at + 8 + payloadLength,
    getCrc32(Uint8List.sublistView(result, at + 4, at + 8 + payloadLength)),
  );
  result.setRange(length - 12, length, bytes.sublist(bytes.length - 12));
  return result;
}

base class _Picked extends PlatformFile {
  _Picked(
    this.data, {
    this.fileName = 'unit.png',
    bool knownLength = true,
    int? declaredLength,
    this.lengthGate,
    this.readGate,
  }) : _declaredLength = knownLength ? declaredLength ?? data.length : null,
       uri = Uri.file('/test/$fileName');
  final Uint8List data;
  final String fileName;
  final int? _declaredLength;
  final Completer<int?>? lengthGate;
  final Completer<Uint8List>? readGate;
  int reads = 0;
  int resolutions = 0;
  @override
  final Uri uri;
  @override
  String get name => fileName;
  @override
  XFile get xFile => XFile.fromData(data, name: fileName);
  @override
  int? lengthSync() => _declaredLength;
  @override
  Future<int?> length() {
    resolutions++;
    return lengthGate?.future ?? Future.value(_declaredLength);
  }

  @override
  Future<Uint8List> readAsBytes() {
    reads++;
    return readGate?.future ?? Future.value(data);
  }

  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(data);
}

class _Picker extends FilePickerPlatform {
  PlatformFile? next;
  Completer<PlatformFile?>? pending;
  int picks = 0;
  final types = <FileType>[];
  final extensions = <List<String>?>[];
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
    picks++;
    types.add(type);
    extensions.add(allowedExtensions?.toList());
    final gate = pending;
    pending = null;
    if (gate != null) return gate.future;
    final result = next;
    next = null;
    return result;
  }
}

// Real validation, locking, asset writes, and manifest IO. Gates only control
// when the actual transaction is entered or when its accepted result returns.
class _DiskRepository extends MakerProjectRepository {
  _DiskRepository(Directory root)
    : _ioZone = Zone.current,
      super(rootDirectory: root);
  final Zone _ioZone;
  final writes = <Future<void>>[];
  final imageReads = <Future<Uint8List?>>[];
  final assignments = <Future<WatchfaceProject>>[];
  final assignmentCompletions = <Future<void>>[];
  final assignmentFailures = <Object>[];
  var expectedAssignmentFailures = 0;
  final assignmentProjects = <WatchfaceProject>[];
  final assignmentResults = <WatchfaceProject>[];
  final guards = <bool Function()?>[];
  final acceptors = <bool Function(WatchfaceProject)?>[];
  Completer<void>? readGate;
  Completer<void>? assignmentGate;
  Completer<void>? completionGate;
  int reads = 0;
  @override
  Future<void> save(WatchfaceProject project) {
    final result = _ioZone.run(() => super.save(project));
    writes.add(result);
    return result;
  }

  @override
  Future<Uint8List?> readAsset(WatchfaceProject project, String assetId) {
    reads++;
    final gate = readGate;
    final result = _ioZone.run(() async {
      if (gate != null) await gate.future;
      return super.readAsset(project, assetId);
    });
    imageReads.add(result);
    return result;
  }

  @override
  Future<WatchfaceProject> setUnitImage(
    WatchfaceProject project,
    String componentId,
    Uint8List bytes, {
    bool Function()? isCurrent,
    bool Function(WatchfaceProject)? accept,
  }) {
    final before = assignmentGate;
    final after = completionGate;
    final callbackZone = Zone.current;
    assignmentProjects.add(project);
    guards.add(isCurrent);
    acceptors.add(accept);
    final delivered = Completer<WatchfaceProject>();
    // Errors do not cross Flutter's runAsync error-zone boundary by awaiting a
    // foreign Future. Observe real IO in its own zone and explicitly deliver the
    // same value/error in the caller zone, so the editor's real catch can run.
    final completed = _ioZone.run(() async {
      try {
        if (before != null) await before.future;
        final next = await super.setUnitImage(
          project,
          componentId,
          bytes,
          isCurrent: isCurrent,
          accept: accept == null
              ? null
              : (next) => callbackZone.run(() => accept(next)),
        );
        assignmentResults.add(next);
        if (after != null) await after.future;
        callbackZone.run(() => delivered.complete(next));
      } catch (error, stack) {
        assignmentFailures.add(error);
        callbackZone.run(() => delivered.completeError(error, stack));
      }
    });
    assignmentCompletions.add(completed);
    assignments.add(delivered.future);
    return delivered.future;
  }
}

class _Fixture {
  const _Fixture(this.root, this.repository, this.project, this.picker);
  final Directory root;
  final _DiskRepository repository;
  final WatchfaceProject project;
  final _Picker picker;
}

Finder _canvasFinder() => find.byWidgetPredicate(
  (widget) => widget is MakerCanvas && widget.onSelect != null,
  skipOffstage: false,
);
MakerCanvas _canvas(WidgetTester tester) =>
    tester.widget<MakerCanvas>(_canvasFinder());
WatchfaceProject _document(WidgetTester tester) => _canvas(tester).document;
MakerComponent _component(WatchfaceProject document, [String id = _a]) =>
    document.components.firstWhere((component) => component.id == id);
MakerUnitImage? _unit(WidgetTester tester, [String id = _a]) =>
    _component(_document(tester), id).unitImage;
Map<String, Object?> _content(WatchfaceProject document) =>
    document.toJson()..remove('updatedAt');
Finder _row(String id) => find.byKey(ValueKey('maker-layer-$id'));
Finder _paint() => find.byWidgetPredicate(
  (widget) => widget is CustomPaint && widget.painter is MakerCanvasPainter,
);
bool _undo(WidgetTester tester) =>
    tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.undo))
        .onPressed !=
    null;
bool _redo(WidgetTester tester) =>
    tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.redo))
        .onPressed !=
    null;
bool _canApply(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byKey(_applyKey)).onPressed != null;

Future<void> _tap(WidgetTester tester, Finder target) async {
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pump();
  expect(target.hitTestable(), findsOneWidget);
  final gesture = await tester.startGesture(
    tester.getCenter(target),
    pointer: 3,
  );
  await gesture.up();
  await tester.pump();
}

Future<void> _until(
  WidgetTester tester,
  bool Function() ready, {
  required String reason,
}) async {
  // Advance IO/codecs in real time without firing the editor's 800 ms autosave.
  for (var attempt = 0; attempt < 400 && !ready(); attempt++) {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
  }
  await tester.pump();
  expect(ready(), isTrue, reason: reason);
}

Future<void> _openEditor(
  WidgetTester tester,
  WatchfaceProject project,
  MakerProjectRepository repository, {
  Size viewport = const Size(800, 1500),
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

Future<_Fixture> _fixture(
  WidgetTester tester, {
  WatchfaceProject? project,
  Uint8List? initialImage,
  List<Uint8List>? initialDigits,
  Size viewport = const Size(800, 1500),
}) async {
  final root = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('maker-unit-image-ui-'),
  ))!;
  final prepared = (await tester.runAsync(() async {
    final repository = _DiskRepository(root);
    var document = project ?? _project();
    if (initialDigits != null) {
      document = await repository.setDigitImages(document, _a, initialDigits);
    }
    if (initialImage != null) {
      document = await repository.setUnitImage(document, _a, initialImage);
    }
    await repository.save(document);
    repository.writes.clear();
    repository.assignments.clear();
    repository.assignmentCompletions.clear();
    repository.assignmentFailures.clear();
    repository.assignmentProjects.clear();
    repository.assignmentResults.clear();
    repository.guards.clear();
    repository.acceptors.clear();
    return (repository: repository, document: document);
  }))!;
  final previousPicker = FilePickerPlatform.instance;
  final picker = _Picker();
  FilePickerPlatform.instance = picker;
  addTearDown(() => FilePickerPlatform.instance = previousPicker);
  addTearDown(() async {
    await _close(tester, prepared.repository);
    await tester.runAsync(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
  });
  await _openEditor(
    tester,
    prepared.document,
    prepared.repository,
    viewport: viewport,
  );
  return _Fixture(root, prepared.repository, prepared.document, picker);
}

Future<void> _selectStyle(WidgetTester tester, [String id = _a]) async {
  await _tap(tester, find.text('图层'));
  await _tap(tester, _row(id));
  expect(_canvas(tester).selectedId, id);
  await _tap(tester, find.text('样式'));
}

Future<void> _openDialog(WidgetTester tester) async {
  await _tap(tester, find.byKey(_editKey));
  await _until(
    tester,
    () => find.byKey(_dialogKey).evaluate().isNotEmpty,
    reason: 'The real unit-image style button must open the dialog.',
  );
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _idleDialog(WidgetTester tester) => _until(
  tester,
  () =>
      find.byKey(_dialogKey).evaluate().isNotEmpty &&
      tester.widget<OutlinedButton>(find.byKey(_pickKey)).onPressed != null,
  reason: 'The single-image draft must finish real file and codec work.',
);
Future<void> _pick(
  WidgetTester tester,
  _Picker picker,
  PlatformFile? file,
) async {
  picker.next = file;
  final before = picker.picks;
  await _tap(tester, find.byKey(_pickKey));
  await _idleDialog(tester);
  expect(picker.picks, before + 1);
  expect(picker.types.last, FileType.custom);
  expect(picker.extensions.last, ['png', 'jpg', 'jpeg']);
}

Future<void> _cancel(WidgetTester tester) async {
  await _tap(tester, find.byKey(_cancelKey));
  await tester.pump(const Duration(milliseconds: 250));
  await _until(
    tester,
    () => find.byKey(_dialogKey).evaluate().isEmpty,
    reason: 'Cancel must complete the single-image route.',
  );
}

Future<void> _apply(WidgetTester tester) async {
  expect(_canApply(tester), isTrue);
  await _tap(tester, find.byKey(_applyKey));
  await tester.pump(const Duration(milliseconds: 250));
  await _until(
    tester,
    () =>
        find.byKey(_dialogKey).evaluate().isEmpty &&
        find.byKey(_editKey).evaluate().isNotEmpty &&
        tester.widget<OutlinedButton>(find.byKey(_editKey)).onPressed != null,
    reason:
        'Apply must finish the real repository transaction and release busy.',
  );
}

Future<void> _save(WidgetTester tester, _DiskRepository repository) async {
  await tester.pump(const Duration(milliseconds: 800));
  await tester.runAsync(
    () => Future.wait(repository.writes).timeout(const Duration(seconds: 15)),
  );
  await tester.pump();
}

Future<List<String>> _assetFiles(WidgetTester tester, _Fixture fixture) async =>
    (await tester.runAsync(() async {
      final assets = Directory(
        '${fixture.root.path}/${fixture.project.id}/assets',
      );
      if (!await assets.exists()) return <String>[];
      final files = await assets.list().map((entry) => entry.path).toList();
      files.sort();
      return files;
    }))!;
Future<Map<String, Uint8List>> _diskFiles(
  WidgetTester tester,
  _Fixture fixture,
) async => (await tester.runAsync(() async {
  final result = <String, Uint8List>{};
  await for (final entity in fixture.root.list(
    recursive: true,
    followLinks: false,
  )) {
    if (entity is File) {
      final relative = entity.path
          .substring(fixture.root.path.length)
          .replaceAll(Platform.pathSeparator, '/');
      // This repository-control file is OS-locked during legitimate reads on
      // Windows; it is not an asset/manifest and has no project-content bytes.
      if (relative == '/.lock') continue;
      result[relative] = await entity.readAsBytes();
    }
  }
  return result;
}))!;
Future<void> _expectUntouched(WidgetTester tester, _Fixture fixture) async {
  expect(_content(_document(tester)), _content(fixture.project));
  expect(fixture.repository.assignments, isEmpty);
  expect(_undo(tester), isFalse);
  expect(_redo(tester), isFalse);
  await _save(tester, fixture.repository);
  expect(fixture.repository.writes, isEmpty);
  expect(await _assetFiles(tester, fixture), isEmpty);
}

Future<void> _close(
  WidgetTester tester,
  _DiskRepository repository, {
  bool waitForAssignments = true,
  bool waitForReads = true,
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 450));
  for (var cycle = 0; cycle < 8; cycle++) {
    final count =
        repository.writes.length +
        repository.imageReads.length +
        repository.assignments.length;
    await tester.runAsync(() async {
      await Future.wait<Object?>([
        ...repository.writes,
        if (waitForReads) ...repository.imageReads,
        if (waitForAssignments) ...repository.assignmentCompletions,
      ]).timeout(const Duration(seconds: 15));
    });
    await tester.pump();
    if (cycle > 0 &&
        count ==
            repository.writes.length +
                repository.imageReads.length +
                repository.assignments.length) {
      break;
    }
  }
  expect(
    repository.assignmentFailures,
    hasLength(repository.expectedAssignmentFailures),
    reason: 'Every real transaction failure must be expected and explicitly asserted.',
  );
}

RawImage _draftImage(WidgetTester tester) => tester.widget<RawImage>(
  find.descendant(of: find.byKey(_dialogKey), matching: find.byType(RawImage)),
);
Future<void> _openText(WidgetTester tester) async {
  await _tap(tester, find.byKey(_textKey));
  await tester.pump(const Duration(milliseconds: 250));
  expect(find.text('编辑单位'), findsOneWidget);
}

Future<void> _finishText(WidgetTester tester, String action) async {
  await _tap(
    tester,
    find.widgetWithText(action == '确定' ? FilledButton : TextButton, action),
  );
  await tester.pump(const Duration(milliseconds: 250));
  await _until(
    tester,
    () => find.text('编辑单位').evaluate().isEmpty,
    reason: 'The real text-unit action must finish its route.',
  );
  await tester.pump(const Duration(milliseconds: 450));
}

Future<void> _text(WidgetTester tester, String value) async {
  await _openText(tester);
  await tester.enterText(find.byKey(_textInputKey), value);
  await _finishText(tester, '确定');
}

Future<void> _waitPreview(WidgetTester tester) => _until(
  tester,
  () {
    final paints = _paint().evaluate();
    if (paints.length != 1) return false;
    final painter =
        (paints.single.widget as CustomPaint).painter! as MakerCanvasPainter;
    final ids = _document(tester).components
        .where((c) => c.visible)
        .expand((component) => component.referencedAssetIds)
        .toSet();
    return identical(painter.document, _document(tester)) &&
        painter.previewImage != null &&
        ids.every(_canvas(tester).images.containsKey);
  },
  reason: 'Pixel assertions require the actual native preview and every asset.',
);
Future<Uint8List> _canvasPixels(WidgetTester tester) async {
  await _waitPreview(tester);
  final painter =
      tester.widget<CustomPaint>(_paint()).painter! as MakerCanvasPainter;
  return (await tester.runAsync(() async {
    final recorder = ui.PictureRecorder();
    painter.paint(
      ui.Canvas(recorder),
      Size(_profile.width.toDouble(), _profile.height.toDouble()),
    );
    final picture = recorder.endRecording();
    try {
      final rendered = await picture.toImage(_profile.width, _profile.height);
      try {
        final bytes = (await rendered.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        return Uint8List.fromList(
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        );
      } finally {
        rendered.dispose();
      }
    } finally {
      picture.dispose();
    }
  }))!;
}

({int count, int maxRed}) _redUnit(Uint8List pixels) {
  var count = 0, maxRed = 0;
  for (var y = 72; y < 248; y++) {
    for (var x = 26; x < 302; x++) {
      final offset = (y * _profile.width + x) * 4;
      final red = pixels[offset],
          green = pixels[offset + 1],
          blue = pixels[offset + 2];
      if (red > 30 && red > green * 1.5 && red > blue * 1.15) {
        count++;
        if (red > maxRed) maxRed = red;
      }
    }
  }
  return (count: count, maxRed: maxRed);
}

List<Uint8List> _blueDigits() => [
  for (var digit = 0; digit < 10; digit++) _blueDigit(digit),
];
Uint8List _blueDigit(int digit) {
  final bitmap = image.Image(width: 13, height: 21, numChannels: 4);
  for (var y = 0; y < bitmap.height; y++) {
    for (var x = 0; x < bitmap.width; x++) {
      bitmap.setPixelRgba(x, y, 20 + digit, 72, 220, 255);
    }
  }
  return Uint8List.fromList(image.encodePng(bitmap));
}

Future<void> _staleControls(
  WidgetTester tester,
  OutlinedButton edit,
  TextButton? clear,
  WatchfaceProject expected,
  _DiskRepository repository,
) async {
  final undo = _undo(tester),
      redo = _redo(tester),
      count = repository.assignments.length;
  // Direct calls are only for callbacks deliberately retained from retired UI.
  edit.onPressed!();
  clear?.onPressed?.call();
  await tester.pump();
  expect(find.byKey(_dialogKey), findsNothing);
  expect(_content(_document(tester)), _content(expected));
  expect(repository.assignments, hasLength(count));
  expect(_undo(tester), undo);
  expect(_redo(tester), redo);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);

  testWidgets('只有未锁定电量和步数组件提供单位图片入口', (tester) async {
    for (final type in [MakerComponentType.battery, MakerComponentType.steps]) {
      final fixture = await _fixture(tester, project: _project(type: type));
      await _selectStyle(tester);
      expect(find.byKey(_editKey), findsOneWidget);
      await _openDialog(tester);
      expect(find.byKey(_pickKey), findsOneWidget);
      expect(_canApply(tester), isFalse);
      await _cancel(tester);
      await _expectUntouched(tester, fixture);
      await _close(tester, fixture.repository);
    }
    for (final type in [
      MakerComponentType.time,
      MakerComponentType.date,
      MakerComponentType.seconds,
      MakerComponentType.text,
      MakerComponentType.image,
      MakerComponentType.background,
    ]) {
      final fixture = await _fixture(tester, project: _project(type: type));
      await _selectStyle(tester);
      expect(find.byKey(_editKey), findsNothing);
      expect(find.byKey(_clearKey), findsNothing);
      await _expectUntouched(tester, fixture);
      await _close(tester, fixture.repository);
    }
    final locked = await _fixture(tester, project: _project(locked: true));
    await _selectStyle(tester);
    expect(find.byKey(_editKey), findsNothing);
    await _expectUntouched(tester, locked);
  });

  testWidgets('360像素单图草稿选换与取消不写资源历史或工程', (tester) async {
    final fixture = await _fixture(tester, viewport: const Size(360, 1400));
    final originalFiles = await _diskFiles(tester, fixture);
    await _selectStyle(tester);
    await _openDialog(tester);
    final viewport = Offset.zero & const Size(360, 1400);
    expect(viewport.contains(tester.getTopLeft(find.byKey(_pickKey))), isTrue);
    expect(
      viewport.contains(tester.getBottomRight(find.byKey(_applyKey))),
      isTrue,
    );
    await _pick(tester, fixture.picker, null);
    expect(_canApply(tester), isFalse);
    await _pick(tester, fixture.picker, _Picked(_png(), fileName: 'first.png'));
    expect(_canApply(tester), isTrue);
    final first = tester
        .widget<RawImage>(
          find.descendant(
            of: find.byKey(_dialogKey),
            matching: find.byType(RawImage),
          ),
        )
        .image!;
    expect((first.width, first.height), (19, 11));
    await _pick(
      tester,
      fixture.picker,
      _Picked(_jpeg(), fileName: 'replacement.jpg'),
    );
    final replacement = tester
        .widget<RawImage>(
          find.descendant(
            of: find.byKey(_dialogKey),
            matching: find.byType(RawImage),
          ),
        )
        .image!;
    expect((replacement.width, replacement.height), (31, 17));
    expect(_unit(tester), isNull);
    expect(_undo(tester), isFalse);
    expect(await _assetFiles(tester, fixture), isEmpty);
    await _cancel(tester);
    await _expectUntouched(tester, fixture);
    expect(await _diskFiles(tester, fixture), originalFiles);
    expect(tester.takeException(), isNull);
  });

  testWidgets('非法文件不创建草稿且可重选PNG JPEG及1和512像素边界', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    await _openDialog(tester);
    for (final invalid in [
      Uint8List(0),
      Uint8List.fromList(utf8.encode('PNG is not an image')),
      Uint8List.sublistView(_png(), 0, 33),
      _png(width: 513),
      _png(height: 513),
      Uint8List.fromList(image.encodeGif(image.Image(width: 8, height: 8))),
    ]) {
      await _pick(tester, fixture.picker, _Picked(invalid));
      expect(find.byKey(_errorKey), findsOneWidget);
      expect(_canApply(tester), isFalse);
      expect(
        find.descendant(
          of: find.byKey(_dialogKey),
          matching: find.byType(RawImage),
        ),
        findsNothing,
      );
      expect(fixture.repository.assignments, isEmpty);
      expect(await _assetFiles(tester, fixture), isEmpty);
    }
    for (final valid in [
      _png(width: 1, height: 1),
      _png(width: 512, height: 512),
      _jpeg(),
    ]) {
      await _pick(tester, fixture.picker, _Picked(valid));
      expect(find.byKey(_errorKey), findsNothing);
      expect(_canApply(tester), isTrue);
      final decoded = image.decodeImage(valid)!;
      expect(
        (_draftImage(tester).image!.width, _draftImage(tester).image!.height),
        (decoded.width, decoded.height),
      );
    }
    final previous = _draftImage(tester).image!;
    await _pick(tester, fixture.picker, _Picked(_png(width: 513)));
    expect(find.byKey(_errorKey), findsOneWidget);
    expect(_draftImage(tester).image, same(previous));
    expect(
      _canApply(tester),
      isTrue,
      reason: 'Invalid replacement must keep the last valid draft.',
    );
    await _cancel(tester);
    await _expectUntouched(tester, fixture);
  });

  testWidgets('单图声明大小实读大小和未知大小均受一MiB限制且失败能重选', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    await _openDialog(tester);
    final oversized = _paddedPng(_png(), _maxBytes + 1);
    final declared = _Picked(_png(), declaredLength: _maxBytes + 1);
    final unknown = _Picked(_png(), knownLength: false);
    final actual = _Picked(oversized, declaredLength: 32);
    for (final rejected in [declared, unknown, actual]) {
      await _pick(tester, fixture.picker, rejected);
      expect(find.byKey(_errorKey), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(_errorKey)).data,
        contains('1 MiB'),
      );
      expect(_canApply(tester), isFalse);
    }
    expect(declared.reads, 0);
    expect(unknown.reads, 0);
    expect(actual.reads, 1);
    final boundary = _paddedPng(_png(), _maxBytes);
    await _pick(tester, fixture.picker, _Picked(boundary));
    expect(find.byKey(_errorKey), findsNothing);
    expect(_canApply(tester), isTrue);
    expect(
      (_draftImage(tester).image!.width, _draftImage(tester).image!.height),
      (19, 11),
    );
    await _cancel(tester);
    await _expectUntouched(tester, fixture);
  });

  for (final type in [MakerComponentType.battery, MakerComponentType.steps]) {
    testWidgets('${type.name} 单图应用只增加一次history并原样保存重开', (tester) async {
      final fixture = await _fixture(
        tester,
        project: _project(type: type, unitText: '先前文字', opacity: .65),
      );
      final bytes = type == MakerComponentType.battery ? _png() : _jpeg();
      final decoded = image.decodeImage(bytes)!;
      await _selectStyle(tester);
      await _openDialog(tester);
      await _pick(tester, fixture.picker, _Picked(bytes));
      expect(_content(_document(tester)), _content(fixture.project));
      await _apply(tester);
      final applied = _document(tester);
      final component = _component(applied);
      final unit = component.unitImage!;
      expect((unit.width, unit.height), (decoded.width, decoded.height));
      expect(component.unitText, isNull);
      expect(component.effectiveUnitText, '');
      expect(component.style.opacity, .65);
      expect(
        _component(applied, _b).toJson(),
        _component(fixture.project, _b).toJson(),
      );
      expect(fixture.repository.assignments, hasLength(1));
      expect(fixture.repository.acceptors.single, isNotNull);
      expect(fixture.repository.writes, isEmpty);
      expect(await _assetFiles(tester, fixture), hasLength(1));
      await _tap(tester, find.byTooltip('撤销'));
      expect(_content(_document(tester)), _content(fixture.project));
      expect(
        _undo(tester),
        isFalse,
        reason: 'One apply must be exactly one history entry.',
      );
      expect(_redo(tester), isTrue);
      await _tap(tester, find.byTooltip('重做'));
      expect(_content(_document(tester)), _content(applied));
      expect(_redo(tester), isFalse);
      await _save(tester, fixture.repository);
      expect(fixture.repository.writes, hasLength(1));
      final saved = (await tester.runAsync(() async {
        final fresh = MakerProjectRepository(rootDirectory: fixture.root);
        final loaded = (await fresh.load(applied.id))!;
        final actual = await fresh.readAsset(loaded, unit.assetId);
        final manifest = jsonDecode(
          await File('${fixture.root.path}/${applied.id}/project.json')
              .readAsString(),
        ) as Map<String, dynamic>;
        return (document: loaded, bytes: actual, manifest: manifest);
      }))!;
      expect(_content(saved.document), _content(applied));
      expect(saved.bytes, bytes);
      final encoded = (saved.manifest['components'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((c) => c['id'] == _a);
      expect(encoded['unitImage'], unit.toJson());
      expect(encoded['unitText'], isNull);
      await _close(tester, fixture.repository);
      final fresh = (await tester.runAsync(
        () async => _DiskRepository(fixture.root),
      ))!;
      await _openEditor(tester, saved.document, fresh);
      await _selectStyle(tester);
      expect(_undo(tester), isFalse);
      expect(_redo(tester), isFalse);
      await _waitPreview(tester);
      expect(
        (
          _canvas(tester).images[unit.assetId]!.width,
          _canvas(tester).images[unit.assetId]!.height,
        ),
        (decoded.width, decoded.height),
      );
      await _openDialog(tester);
      await _idleDialog(tester);
      expect(_canApply(tester), isTrue);
      expect(
        (_draftImage(tester).image!.width, _draftImage(tester).image!.height),
        (decoded.width, decoded.height),
      );
      await _cancel(tester);
      expect(fresh.writes, isEmpty);
      expect(tester.takeException(), isNull);
      await _close(tester, fresh);
    });
  }

  testWidgets('原图直接应用和同图重选是no-op保留重做分支与磁盘文件', (tester) async {
    final bytes = _png();
    final fixture = await _fixture(tester, initialImage: bytes);
    final files = await _diskFiles(tester, fixture);
    await _selectStyle(tester);
    await _tap(tester, find.byKey(const ValueKey('maker-leading-zero')));
    await _tap(tester, find.byTooltip('撤销'));
    expect(_redo(tester), isTrue);
    for (final reselect in [false, true]) {
      await _openDialog(tester);
      await _idleDialog(tester);
      if (reselect) await _pick(tester, fixture.picker, _Picked(bytes));
      await _apply(tester);
      expect(_content(_document(tester)), _content(fixture.project));
      expect(_undo(tester), isFalse);
      expect(_redo(tester), isTrue);
    }
    await _save(tester, fixture.repository);
    expect(fixture.repository.writes, isEmpty);
    expect(await _diskFiles(tester, fixture), files);
    await _openDialog(tester);
    await _idleDialog(tester);
    await _pick(tester, fixture.picker, _Picked(_jpeg()));
    await _cancel(tester);
    expect(_content(_document(tester)), _content(fixture.project));
    expect(_redo(tester), isTrue);
    expect(await _diskFiles(tester, fixture), files);
  });

  for (final type in [MakerComponentType.battery, MakerComponentType.steps]) {
    for (final action in ['text', 'hidden', 'default', 'clear']) {
      testWidgets('${type.name} 图片转$action清图并可独立撤销，重复选择不增历史', (tester) async {
        final digits = _blueDigits();
        final fixture = await _fixture(
          tester,
          project: _project(type: type, opacity: .6),
          initialImage: _png(),
          initialDigits: digits,
        );
        final files = await _assetFiles(tester, fixture);
        final initial = fixture.project;
        final table = _component(initial).digitImages!;
        await _selectStyle(tester);
        if (action == 'clear') {
          await _tap(tester, find.byKey(_clearKey));
        } else if (action == 'default') {
          await _openText(tester);
          await _finishText(tester, '恢复默认');
        } else {
          await _text(tester, action == 'hidden' ? '' : '公里');
        }
        final changed = _document(tester);
        final component = _component(changed);
        final String? expected = action == 'text'
            ? '公里'
            : action == 'hidden'
            ? ''
            : null;
        expect(component.unitImage, isNull);
        expect(component.unitText, expected);
        expect(
          component.effectiveUnitText,
          expected ?? (type == MakerComponentType.battery ? '%' : ''),
        );
        expect(component.digitImages!.toJson(), table.toJson());
        expect(component.style.opacity, .6);
        expect(
          _component(changed, _b).toJson(),
          _component(initial, _b).toJson(),
        );
        expect(
          fixture.repository.assignments,
          isEmpty,
          reason: 'Choosing text or default must not import another image.',
        );
        expect(
          await _assetFiles(tester, fixture),
          files,
          reason: 'Undo and shared references retain the original assets.',
        );
        // Confirm the same text/default a second time using the real dialog.
        if (expected == null) {
          await _openText(tester);
          await _finishText(tester, '恢复默认');
        } else {
          await _text(tester, expected);
        }
        expect(_content(_document(tester)), _content(changed));
        await _tap(tester, find.byTooltip('撤销'));
        expect(_content(_document(tester)), _content(initial));
        expect(_undo(tester), isFalse);
        expect(_redo(tester), isTrue);
        await _tap(tester, find.byTooltip('重做'));
        expect(_content(_document(tester)), _content(changed));
        expect(_redo(tester), isFalse);
        await _save(tester, fixture.repository);
        final loaded = (await tester.runAsync(
          () =>
              MakerProjectRepository(rootDirectory: fixture.root)
                  .load(initial.id),
        ))!;
        expect(_content(loaded), _content(changed));
        expect(await _assetFiles(tester, fixture), files);
        expect(tester.takeException(), isNull);
        await _close(tester, fixture.repository);
      });
    }
  }

  testWidgets('切换来源锁定解锁删除恢复和离开标签均使旧图片按钮失效', (tester) async {
    final fixture = await _fixture(tester, initialImage: _png());
    await _selectStyle(tester);
    var oldEdit = tester.widget<OutlinedButton>(find.byKey(_editKey));
    var oldClear = tester.widget<TextButton>(find.byKey(_clearKey));
    await _tap(tester, find.text('图层'));
    await _tap(tester, _row(_b));
    await _tap(tester, _row(_a));
    await _tap(tester, find.text('样式'));
    await _staleControls(
      tester,
      oldEdit,
      oldClear,
      fixture.project,
      fixture.repository,
    );
    oldEdit = tester.widget<OutlinedButton>(find.byKey(_editKey));
    oldClear = tester.widget<TextButton>(find.byKey(_clearKey));
    await _tap(tester, find.text('图层'));
    await _tap(
      tester,
      find.descendant(of: _row(_a), matching: find.byTooltip('锁定组件')),
    );
    expect(_component(_document(tester)).locked, isTrue);
    await _staleControls(
      tester,
      oldEdit,
      oldClear,
      _document(tester),
      fixture.repository,
    );
    await _tap(
      tester,
      find.descendant(of: _row(_a), matching: find.byTooltip('解锁组件')),
    );
    await _tap(tester, find.text('样式'));
    await _staleControls(
      tester,
      oldEdit,
      oldClear,
      _document(tester),
      fixture.repository,
    );
    oldEdit = tester.widget<OutlinedButton>(find.byKey(_editKey));
    oldClear = tester.widget<TextButton>(find.byKey(_clearKey));
    await _tap(tester, find.text('背景'));
    await _tap(tester, find.text('样式'));
    await _staleControls(
      tester,
      oldEdit,
      oldClear,
      _document(tester),
      fixture.repository,
    );
    oldEdit = tester.widget<OutlinedButton>(find.byKey(_editKey));
    oldClear = tester.widget<TextButton>(find.byKey(_clearKey));
    await _tap(tester, find.text('图层'));
    await _tap(tester, find.text('删除'));
    final removed = _document(tester);
    expect(removed.components.any((c) => c.id == _a), isFalse);
    await _staleControls(
      tester,
      oldEdit,
      oldClear,
      removed,
      fixture.repository,
    );
    await _tap(tester, find.byTooltip('撤销'));
    await _selectStyle(tester);
    await _staleControls(
      tester,
      oldEdit,
      oldClear,
      _document(tester),
      fixture.repository,
    );
    expect(_redo(tester), isTrue);
    await _openDialog(tester);
    await _idleDialog(tester);
    await _cancel(tester);
    expect(_redo(tester), isTrue);
    expect(fixture.repository.assignments, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('picker尺寸解析和字节读取pending时可取消且晚到结果无效', (tester) async {
    for (final stage in ['picker', 'resolution', 'read']) {
      final fixture = await _fixture(tester);
      final originalFiles = await _diskFiles(tester, fixture);
      await _selectStyle(tester);
      await _openDialog(tester);
      final pickerGate = Completer<PlatformFile?>();
      final lengthGate = Completer<int?>();
      final readGate = Completer<Uint8List>();
      final picked = _Picked(
        _png(),
        lengthGate: stage == 'resolution' ? lengthGate : null,
        readGate: stage == 'read' ? readGate : null,
      );
      if (stage == 'picker') {
        fixture.picker.pending = pickerGate;
      } else {
        fixture.picker.next = picked;
      }
      await _tap(tester, find.byKey(_pickKey));
      expect(
        tester.widget<OutlinedButton>(find.byKey(_pickKey)).onPressed,
        isNull,
      );
      expect(_canApply(tester), isFalse);
      expect(
        tester.widget<TextButton>(find.byKey(_cancelKey)).onPressed,
        isNotNull,
      );
      await _cancel(tester);
      if (stage == 'picker') {
        pickerGate.complete(picked);
      } else if (stage == 'resolution') {
        lengthGate.complete(picked.data.length);
      } else {
        readGate.complete(picked.data);
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(find.byKey(_dialogKey), findsNothing);
      expect(picked.reads, stage == 'read' ? 1 : 0);
      await _expectUntouched(tester, fixture);
      expect(await _diskFiles(tester, fixture), originalFiles);
      expect(tester.takeException(), isNull);
      await _close(tester, fixture.repository);
    }
  });

  testWidgets('pending picker和解析期间卸载不写资源或向已销毁状态回调', (tester) async {
    for (final stage in ['picker', 'resolution', 'read']) {
      final fixture = await _fixture(tester);
      final originalFiles = await _diskFiles(tester, fixture);
      await _selectStyle(tester);
      await _openDialog(tester);
      final pickerGate = Completer<PlatformFile?>();
      final lengthGate = Completer<int?>();
      final readGate = Completer<Uint8List>();
      final picked = _Picked(
        _png(),
        lengthGate: stage == 'resolution' ? lengthGate : null,
        readGate: stage == 'read' ? readGate : null,
      );
      if (stage == 'picker') {
        fixture.picker.pending = pickerGate;
      } else {
        fixture.picker.next = picked;
      }
      await _tap(tester, find.byKey(_pickKey));
      await _close(tester, fixture.repository);
      if (stage == 'picker') {
        pickerGate.complete(picked);
      } else if (stage == 'resolution') {
        lengthGate.complete(picked.data.length);
      } else {
        readGate.complete(picked.data);
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(fixture.repository.assignments, isEmpty);
      expect(fixture.repository.writes, isEmpty);
      expect(await _diskFiles(tester, fixture), originalFiles);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('原图读取pending禁止重复打开且卸载后不弹出迟到dialog', (tester) async {
    final fixture = await _fixture(tester, initialImage: _png());
    await _waitPreview(tester);
    await _selectStyle(tester);
    final oldEdit = tester.widget<OutlinedButton>(find.byKey(_editKey));
    final gate = Completer<void>();
    fixture.repository.readGate = gate;
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    final reads = fixture.repository.reads;
    final files = await _diskFiles(tester, fixture);
    await _tap(tester, find.byKey(_editKey));
    expect(find.byKey(_dialogKey), findsNothing);
    expect(
      tester.widget<OutlinedButton>(find.byKey(_editKey)).onPressed,
      isNull,
    );
    oldEdit.onPressed!();
    await tester.pump();
    expect(fixture.repository.reads, reads + 1);
    await _close(tester, fixture.repository, waitForReads: false);
    gate.complete();
    fixture.repository.readGate = null;
    await tester.runAsync(
      () =>
          Future.wait(fixture.repository.imageReads)
              .timeout(const Duration(seconds: 15)),
    );
    await tester.pump();
    expect(find.byKey(_dialogKey), findsNothing);
    expect(fixture.repository.assignments, isEmpty);
    expect(fixture.repository.writes, isEmpty);
    expect(await _diskFiles(tester, fixture), files);
    expect(tester.takeException(), isNull);
  });

  testWidgets('取消草稿后旧应用按钮不能越过来源切换复活旧保存结果', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    await _openDialog(tester);
    await _pick(tester, fixture.picker, _Picked(_png()));
    final oldApply = tester.widget<FilledButton>(find.byKey(_applyKey));
    expect(oldApply.onPressed, isNotNull);
    await _cancel(tester);
    await _selectStyle(tester, _b);
    // This is an intentionally late callback, never a replacement for user taps.
    oldApply.onPressed!();
    await tester.pump();
    expect(_component(_document(tester)).unitImage, isNull);
    expect(_component(_document(tester), _b).unitImage, isNull);
    await _expectUntouched(tester, fixture);
    await _selectStyle(tester);
    await _openDialog(tester);
    await _pick(tester, fixture.picker, _Picked(_jpeg()));
    await _apply(tester);
    final applied = _document(tester);
    final calls = fixture.repository.assignments.length;
    oldApply.onPressed!();
    await tester.pump();
    expect(_content(_document(tester)), _content(applied));
    expect(fixture.repository.assignments, hasLength(calls));
    await _tap(tester, find.byTooltip('撤销'));
    expect(_content(_document(tester)), _content(fixture.project));
    expect(_undo(tester), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('事务接收前卸载使guard和旧accept失效且不留下孤儿或工程写入', (tester) async {
    final fixture = await _fixture(tester);
    final originalFiles = await _diskFiles(tester, fixture);
    await _selectStyle(tester);
    await _openDialog(tester);
    await _pick(tester, fixture.picker, _Picked(_png()));
    final gate = Completer<void>();
    fixture.repository.assignmentGate = gate;
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    await _tap(tester, find.byKey(_applyKey));
    await tester.pump(const Duration(milliseconds: 250));
    await _until(
      tester,
      () => fixture.repository.assignments.length == 1,
      reason: 'The real dialog result must enter setUnitImage.',
    );
    final snapshot = fixture.repository.assignmentProjects.single;
    final guard = fixture.repository.guards.single!;
    final accept = fixture.repository.acceptors.single!;
    expect(guard(), isTrue);
    expect(_undo(tester), isFalse);
    expect(_content(_document(tester)), _content(snapshot));
    expect(
      tester.widget<OutlinedButton>(find.byKey(_editKey)).onPressed,
      isNull,
    );
    expect(await _diskFiles(tester, fixture), originalFiles);
    await _close(tester, fixture.repository, waitForAssignments: false);
    expect(guard(), isFalse);
    expect(
      accept(snapshot),
      isFalse,
      reason: 'A late save callback cannot accept into a disposed editor.',
    );
    gate.complete();
    fixture.repository.assignmentGate = null;
    WatchfaceProject? returned;
    unawaited(
      fixture.repository.assignments.single.then((next) {
        returned = next;
      }),
    );
    // The delivered Future belongs to the FakeAsync caller zone. Pump that
    // zone while real IO finishes instead of blocking it inside runAsync.
    await _until(
      tester,
      () => returned != null,
      reason:
          'The real transaction must deliver its result in the editor zone.',
    );
    expect(returned, same(snapshot));
    await tester.pump(const Duration(milliseconds: 800));
    expect(fixture.repository.writes, isEmpty);
    expect(await _assetFiles(tester, fixture), isEmpty);
    expect(await _diskFiles(tester, fixture), originalFiles);
    final loaded = (await tester.runAsync(
      () =>
          MakerProjectRepository(rootDirectory: fixture.root).load(snapshot.id),
    ))!;
    expect(_content(loaded), _content(fixture.project));
    expect(tester.takeException(), isNull);
  });

  testWidgets('同步accept已提交而返回pending时卸载仍保存接受工程和原图', (tester) async {
    final fixture = await _fixture(tester, project: _project(unitText: '原先文字'));
    final bytes = _png();
    await _selectStyle(tester);
    await _openDialog(tester);
    await _pick(tester, fixture.picker, _Picked(bytes));
    final gate = Completer<void>();
    fixture.repository.completionGate = gate;
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    await _tap(tester, find.byKey(_applyKey));
    await tester.pump(const Duration(milliseconds: 250));
    await _until(
      tester,
      () => fixture.repository.assignmentResults.length == 1,
      reason: 'The actual repository must synchronously accept before its return gate.',
    );
    final accepted = fixture.repository.assignmentResults.single;
    final snapshot = fixture.repository.assignmentProjects.single;
    final unit = _component(accepted).unitImage!;
    expect(accepted, isNot(same(snapshot)));
    expect(_content(_document(tester)), _content(accepted));
    expect(_component(accepted).unitText, isNull);
    expect(
      _undo(tester),
      isFalse,
      reason: 'The accepted transaction remains busy until its return; toolbar actions are disabled.',
    );
    expect(
      tester.widget<OutlinedButton>(find.byKey(_editKey)).onPressed,
      isNull,
    );
    expect(fixture.repository.writes, isEmpty);
    expect(gate.isCompleted, isFalse);
    expect(await _assetFiles(tester, fixture), hasLength(1));
    final onDiskBeforeDispose = (await tester.runAsync(
      () =>
          MakerProjectRepository(rootDirectory: fixture.root).load(snapshot.id),
    ))!;
    expect(_content(onDiskBeforeDispose), _content(snapshot));
    await _close(tester, fixture.repository, waitForAssignments: false);
    expect(fixture.repository.writes, hasLength(1));
    final accept = fixture.repository.acceptors.single!;
    expect(accept(snapshot), isFalse);
    gate.complete();
    fixture.repository.completionGate = null;
    WatchfaceProject? returned;
    unawaited(
      fixture.repository.assignments.single.then((next) {
        returned = next;
      }),
    );
    // The delivered Future belongs to the FakeAsync caller zone. Pump that
    // zone while real IO finishes instead of blocking it inside runAsync.
    await _until(
      tester,
      () => returned != null,
      reason:
          'The real transaction must deliver its result in the editor zone.',
    );
    expect(returned, same(accepted));
    await tester.pump(const Duration(milliseconds: 800));
    expect(fixture.repository.writes, hasLength(1));
    final saved = (await tester.runAsync(() async {
      final fresh = MakerProjectRepository(rootDirectory: fixture.root);
      final document = (await fresh.load(accepted.id))!;
      return (
        document: document,
        bytes: await fresh.readAsset(document, unit.assetId),
      );
    }))!;
    expect(_content(saved.document), _content(accepted));
    expect(saved.bytes, bytes);
    expect(
      (
        _component(saved.document).unitImage!.width,
        _component(saved.document).unitImage!.height,
      ),
      (19, 11),
    );
    expect(await _assetFiles(tester, fixture), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('真实原子写失败不提交历史，排除路径冲突后同图可重试', (tester) async {
    final fixture = await _fixture(tester);
    final bytes = _png();
    final hash = crypto.sha256.convert(bytes).toString();
    // A directory at the final asset path lets staging write succeed while the
    // real atomic rename fails. No repository override manufactures an error.
    final blocker = Directory(
      '${fixture.root.path}/${fixture.project.id}/assets/$hash.png',
    );
    await tester.runAsync(() => blocker.create(recursive: true));
    final originalFiles = await _diskFiles(tester, fixture);
    await _selectStyle(tester);
    await _openDialog(tester);
    await _pick(tester, fixture.picker, _Picked(bytes));
    fixture.repository.expectedAssignmentFailures = 1;
    await _apply(tester);
    expect(fixture.repository.assignments, hasLength(1));
    await tester.runAsync(
      () => fixture.repository.assignmentCompletions.single.timeout(
        const Duration(seconds: 15),
      ),
    );
    expect(fixture.repository.assignmentFailures, hasLength(1));
    expect(
      fixture.repository.assignmentFailures.single,
      isA<FileSystemException>(),
    );
    expect(_content(_document(tester)), _content(fixture.project));
    expect(_undo(tester), isFalse);
    expect(_redo(tester), isFalse);
    expect(fixture.repository.writes, isEmpty);
    expect(
      await _diskFiles(tester, fixture),
      originalFiles,
      reason: 'Failed staging must not leave .part or history files.',
    );
    expect(find.textContaining('图片单位设置失败'), findsWidgets);
    await tester.runAsync(() => blocker.delete());
    await _openDialog(tester);
    await _pick(tester, fixture.picker, _Picked(bytes));
    await _apply(tester);
    expect(fixture.repository.assignments, hasLength(2));
    final applied = _document(tester);
    expect(_component(applied).unitImage, isNotNull);
    expect(await _assetFiles(tester, fixture), hasLength(1));
    await _save(tester, fixture.repository);
    final saved = (await tester.runAsync(
      () =>
          MakerProjectRepository(rootDirectory: fixture.root).load(applied.id),
    ))!;
    expect(_content(saved), _content(applied));
    await _tap(tester, find.byTooltip('撤销'));
    expect(_content(_document(tester)), _content(fixture.project));
    expect(_undo(tester), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('单位图和0至9数字图共存，planner与缓存保留原尺寸且opacity改变真实像素', (tester) async {
    await _fixture(
      tester,
      initialImage: _png(width: 47, height: 29),
      initialDigits: _blueDigits(),
    );
    await _waitPreview(tester);
    await _selectStyle(tester);
    final initial = _document(tester);
    final component = _component(initial);
    final unit = component.unitImage!;
    final table = component.digitImages!;
    expect(component.unitText, isNull);
    expect(component.effectiveUnitText, '');
    final plans = {
      for (final plan in MakerImagePlans.forProject(initial))
        plan.asset.id: (plan.width, plan.height),
    };
    expect(plans[unit.assetId], (47, 29));
    for (final id in table.assetIds) {
      expect(plans[id], (13, 21));
      expect(
        (_canvas(tester).images[id]!.width, _canvas(tester).images[id]!.height),
        (13, 21),
      );
    }
    expect(
      (
        _canvas(tester).images[unit.assetId]!.width,
        _canvas(tester).images[unit.assetId]!.height,
      ),
      (47, 29),
    );
    final opaque = _redUnit(await _canvasPixels(tester));
    expect(
      opaque.count,
      greaterThan(20),
      reason: 'The red unit image must be present beside blue digits.',
    );
    expect(opaque.maxRed, greaterThan(100));
    await _selectStyle(tester);
    final slider = find.byKey(const ValueKey('maker-component-opacity'));
    await tester.ensureVisible(slider);
    await tester.pump();
    final bounds = tester.getRect(slider);
    final gesture = await tester.startGesture(bounds.center);
    await gesture.moveTo(
      Offset(bounds.left + bounds.width * .25, bounds.center.dy),
    );
    await gesture.up();
    await tester.pump();
    final changed = _document(tester);
    expect(_component(changed).style.opacity, lessThan(.5));
    expect(_component(changed).unitImage!.toJson(), unit.toJson());
    expect(_component(changed).digitImages!.toJson(), table.toJson());
    final faded = _redUnit(await _canvasPixels(tester));
    expect(faded.count, greaterThan(10));
    expect(faded.maxRed, lessThan(opaque.maxRed));
    await _tap(tester, find.byTooltip('撤销'));
    expect(_content(_document(tester)), _content(initial));
    final restored = _redUnit(await _canvasPixels(tester));
    expect(restored, opaque);
    expect(_undo(tester), isFalse);
    expect(tester.takeException(), isNull);
  });
}
