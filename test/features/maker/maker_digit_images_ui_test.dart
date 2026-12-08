import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:cross_file/cross_file.dart';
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

const _a = 'digit-image-a';
const _b = 'digit-image-b';
const _profile = MakerDeviceProfiles.band8Pro;
const _editKey = ValueKey('maker-digit-images-edit');
const _resetKey = ValueKey('maker-digit-images-reset');
const _dialogKey = ValueKey('maker-digit-images-dialog');
const _applyKey = ValueKey('maker-digit-images-apply');
const _cancelKey = ValueKey('maker-digit-images-cancel');
const _errorKey = ValueKey('maker-digit-images-error');
const _maxImageBytes = 1024 * 1024;

WatchfaceProject _project({
  MakerComponentType type = MakerComponentType.battery,
  bool locked = false,
}) =>
    WatchfaceProject.create(
      profile: _profile,
      id: 'digit-images-ui',
      name: '自定义数字图片',
      template: MakerTemplate.blank,
      now: DateTime.utc(2026, 12, 3),
    ).copyWith(
      components: [
        const MakerComponent(
          id: 'digit-images-background',
          type: MakerComponentType.background,
          rect: MakerRect(x: 0, y: 0, width: 336, height: 480),
          style: MakerStyle(color: 0xFF101820),
        ),
        MakerComponent(
          id: _a,
          type: type,
          layer: 1,
          locked: locked,
          text: type == MakerComponentType.text ? 'A TEXT' : '',
          rect: const MakerRect(x: 24, y: 70, width: 280, height: 180),
          style: const MakerStyle(fontSize: 24, alignment: 'left'),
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

// Complete images, with a small per-digit marker for distinct ordered hashes.
Uint8List _png(
  int digit, {
  int width = 12,
  int height = 16,
  bool rgba = false,
}) {
  final bitmap = image.Image(width: width, height: height, numChannels: 4);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      bitmap.setPixelRgba(
        x,
        y,
        rgba ? 210 : 30 + digit * 18,
        rgba ? 28 : 160 - digit * 9,
        rgba ? 76 : 60 + digit * 11,
        rgba ? (x < width ~/ 3 ? 0 : 160) : 255,
      );
    }
  }
  bitmap.setPixelRgba(
    width - 1,
    height - 1,
    210,
    28 + digit,
    76,
    rgba ? 160 : 255,
  );
  return Uint8List.fromList(image.encodePng(bitmap));
}

Uint8List _jpeg(int digit) => Uint8List.fromList(
  image.encodeJpg(image.decodePng(_png(digit))!, quality: 90),
);
List<Uint8List> _digits({bool rgba = false}) => [
  for (var i = 0; i < 10; i++) _png(i, rgba: rgba),
];
Uint8List _padded(Uint8List bytes, int length) {
  // Keep a valid PNG: append a CRC-correct ancillary chunk before IEND.
  // Trailing zeroes would be a format error, independent of the byte budget.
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

// IHDR passes dimension inspection; omitted image data must fail real decoding.
Uint8List _truncatedPng() => Uint8List.sublistView(_png(9), 0, 33);
Uint8List _brokenPngDataWithValidCrc(Uint8List original) {
  final bytes = Uint8List.fromList(original);
  final data = ByteData.sublistView(bytes);
  for (var position = 8; position + 12 <= bytes.length;) {
    final length = data.getUint32(position);
    final end = position + length + 12;
    final type = ascii.decode(bytes.sublist(position + 4, position + 8));
    if (type == 'IDAT' && length > 0) {
      // Break the zlib header, then recalculate the PNG chunk checksum. A size
      // rejection must happen before either inflate or native image decoding.
      bytes[position + 8] ^= 0xff;
      data.setUint32(
        end - 4,
        getCrc32(Uint8List.sublistView(bytes, position + 4, end - 4)),
      );
      return bytes;
    }
    position = end;
  }
  throw StateError('Fixture PNG must have a nonempty IDAT chunk.');
}

base class _Picked extends PlatformFile {
  _Picked(
    this.data, {
    this.fileName = 'digit.png',
    bool actualLength = true,
    int? declaredLength,
    this.readGate,
  }) : _declaredLength = actualLength ? data.length : declaredLength,
       uri = Uri.file('/test/$fileName');
  final Uint8List data;
  final String fileName;
  final int? _declaredLength;
  final Completer<Uint8List>? readGate;
  int reads = 0;
  @override
  final Uri uri;
  @override
  String get name => fileName;
  @override
  XFile get xFile => XFile.fromData(data, name: fileName);
  @override
  int? lengthSync() => _declaredLength;
  @override
  Future<int?> length() async => _declaredLength;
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

// Real repository validation/IO; only record calls and run them in the real zone.
class _DiskRepository extends MakerProjectRepository {
  _DiskRepository(Directory root)
    : _ioZone = Zone.current,
      super(rootDirectory: root);
  final Zone _ioZone;
  final writes = <Future<void>>[];
  final imageReads = <Future<Uint8List?>>[];
  final assignments = <Future<WatchfaceProject>>[];
  int reads = 0;
  Completer<void>? readGate;
  Completer<void>? assignmentGate;
  Completer<void>? completionGate;
  final assignmentGuards = <bool Function()?>[];
  final assignmentAcceptors = <bool Function(WatchfaceProject)?>[];
  final assignmentProjects = <WatchfaceProject>[];
  final assignmentResults = <WatchfaceProject>[];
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
  Future<WatchfaceProject> setDigitImages(
    WatchfaceProject project,
    String componentId,
    List<Uint8List> images, {
    bool Function()? isCurrent,
    bool Function(WatchfaceProject)? accept,
  }) {
    final gate = assignmentGate;
    final completion = completionGate;
    final callbackZone = Zone.current;
    assignmentGuards.add(isCurrent);
    assignmentAcceptors.add(accept);
    assignmentProjects.add(project);
    final result = _ioZone.run(() async {
      if (gate != null) await gate.future;
      final next = await super.setDigitImages(
        project,
        componentId,
        images,
        isCurrent: isCurrent,
        // The synchronous UI callback owns fake widget timers, not disk IO.
        accept: accept == null
            ? null
            : (next) => callbackZone.run(() => accept(next)),
      );
      assignmentResults.add(next);
      if (completion != null) await completion.future;
      return next;
    });
    assignments.add(result);
    return result;
  }
}

class _Fixture {
  const _Fixture(this.root, this.repository, this.project, this.picker);
  final Directory root;
  final _DiskRepository repository;
  final WatchfaceProject project;
  final _Picker picker;
}

Finder _canvasFinder() => find.byType(MakerCanvas, skipOffstage: false);
MakerCanvas _canvas(WidgetTester tester) =>
    tester.widget<MakerCanvas>(_canvasFinder());
WatchfaceProject _document(WidgetTester tester) => _canvas(tester).document;
MakerComponent _component(WatchfaceProject project, [String id = _a]) =>
    project.components.firstWhere((component) => component.id == id);
MakerDigitImages? _table(WidgetTester tester, [String id = _a]) =>
    _component(_document(tester), id).digitImages;
Map<String, Object?> _content(WatchfaceProject project) =>
    project.toJson()..remove('updatedAt');
Finder _slot(int digit) => find.byKey(ValueKey('maker-digit-image-$digit'));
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
  // Native codecs and files advance in real time, without advancing autosave.
  for (var i = 0; i < 400 && !ready(); i++) {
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
  MakerProjectRepository repository,
) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(800, 1500);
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
  List<Uint8List>? initialImages,
}) async {
  final root = (await tester.runAsync(
    () => Directory.systemTemp.createTemp('maker-digit-images-ui-'),
  ))!;
  final seed = project ?? _project();
  final prepared = (await tester.runAsync(() async {
    final repository = _DiskRepository(root);
    final document = initialImages == null
        ? seed
        : await repository.setDigitImages(seed, _a, initialImages);
    await repository.save(document);
    repository.writes.clear();
    repository.assignments.clear();
    return (repository: repository, document: document);
  }))!;
  addTearDown(() async {
    await _close(tester, prepared.repository);
    await tester.runAsync(() async {
      if (await root.exists()) await root.delete(recursive: true);
    });
  });
  final oldPicker = FilePickerPlatform.instance;
  final picker = _Picker();
  FilePickerPlatform.instance = picker;
  addTearDown(() => FilePickerPlatform.instance = oldPicker);
  await _openEditor(tester, prepared.document, prepared.repository);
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
    reason: 'The real style button must open the dialog.',
  );
  await tester.pump(const Duration(milliseconds: 250));
}

Future<void> _idleDialog(WidgetTester tester) => _until(
  tester,
  () =>
      find.byKey(_dialogKey).evaluate().isNotEmpty &&
      tester.widget<OutlinedButton>(_slot(0)).onPressed != null,
  reason: 'The dialog must finish real file/codec work.',
);
Future<void> _pick(
  WidgetTester tester,
  _Picker picker,
  int digit,
  PlatformFile? picked,
) async {
  picker.next = picked;
  final before = picker.picks;
  await _tap(tester, _slot(digit));
  await _idleDialog(tester);
  expect(picker.picks, before + 1);
  expect(picker.types.last, FileType.custom);
  expect(picker.extensions.last, ['png', 'jpg', 'jpeg']);
}

Future<void> _fill(
  WidgetTester tester,
  _Picker picker,
  List<Uint8List> bytes,
) async {
  for (var digit = 0; digit < bytes.length; digit++) {
    await _pick(
      tester,
      picker,
      digit,
      _Picked(bytes[digit], fileName: '$digit.png'),
    );
  }
}

Future<void> _cancel(WidgetTester tester) async {
  await _tap(tester, find.byKey(_cancelKey));
  await tester.pump(const Duration(milliseconds: 250));
  await _until(
    tester,
    () => find.byKey(_dialogKey).evaluate().isEmpty,
    reason: 'Cancel must complete the route.',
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
    reason: 'Batch application must finish IO and release the editor.',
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
      final directory = Directory(
        '${fixture.root.path}/${fixture.project.id}/assets',
      );
      if (!await directory.exists()) return <String>[];
      final paths = await directory.list().map((entry) => entry.path).toList();
      paths.sort();
      return paths;
    }))!;
Future<Map<String, Uint8List>> _diskFiles(
  WidgetTester tester,
  _Fixture fixture,
) async => (await tester.runAsync(() async {
  final files = <String, Uint8List>{};
  await for (final entity in fixture.root.list(
    recursive: true,
    followLinks: false,
  )) {
    if (entity is File) {
      files[entity.path.substring(fixture.root.path.length)] = await entity
          .readAsBytes();
    }
  }
  return files;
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
}) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
  for (var cycle = 0; cycle < 8; cycle++) {
    final count =
        repository.writes.length +
        repository.imageReads.length +
        repository.assignments.length;
    await tester.runAsync(() async {
      await Future.wait<Object?>([
        ...repository.writes,
        ...repository.imageReads,
        if (waitForAssignments) ...repository.assignments,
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
}

Future<void> _waitPreview(WidgetTester tester) => _until(
  tester,
  () {
    final paints = _paint().evaluate();
    if (paints.length != 1) return false;
    final painter =
        (paints.single.widget as CustomPaint).painter! as MakerCanvasPainter;
    final ids = _document(tester).components
        .expand((component) => component.digitImages?.assetIds ?? <String>[])
        .toSet();
    return painter.previewImage != null &&
        ids.every(_canvas(tester).images.containsKey);
  },
  reason:
      'Pixel checks require the actual native scene and every decoded glyph.',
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
        final data = (await rendered.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        return Uint8List.fromList(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      } finally {
        rendered.dispose();
      }
    } finally {
      picture.dispose();
    }
  }))!;
}

({int count, int height, int maxRed}) _redGlyphs(Uint8List pixels) {
  var count = 0, minY = _profile.height, maxY = -1, maxRed = 0;
  for (var y = 72; y < 248; y++) {
    for (var x = 26; x < 302; x++) {
      final offset = (y * _profile.width + x) * 4;
      final red = pixels[offset],
          green = pixels[offset + 1],
          blue = pixels[offset + 2];
      if (red > 5 && red > green * 2 && red > blue * 1.4) {
        count++;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
        if (red > maxRed) maxRed = red;
      }
    }
  }
  return (
    count: count,
    height: count == 0 ? 0 : maxY - minY + 1,
    maxRed: maxRed,
  );
}

Future<TestGesture> _sliderDrag(
  WidgetTester tester,
  String key, {
  double fraction = 1.2,
  int pointer = 1,
}) async {
  final finder = find.byKey(ValueKey(key));
  await tester.ensureVisible(finder);
  await tester.pump();
  final bounds = tester.getRect(finder);
  final gesture = await tester.startGesture(bounds.center, pointer: pointer);
  await gesture.moveTo(
    Offset(bounds.left + bounds.width * fraction, bounds.center.dy),
  );
  await tester.pump();
  return gesture;
}

Future<void> _staleButton(
  WidgetTester tester,
  OutlinedButton old,
  WatchfaceProject expected,
  _DiskRepository repository,
) async {
  final undo = _undo(tester),
      redo = _redo(tester),
      calls = repository.assignments.length;
  // Deliberately deliver a callback retained from a retired widget.
  old.onPressed!();
  await tester.pump();
  expect(find.byKey(_dialogKey), findsNothing);
  expect(_content(_document(tester)), _content(expected));
  expect(repository.assignments, hasLength(calls));
  expect(_undo(tester), undo);
  expect(_redo(tester), redo);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(MakerFonts.loadForTests);

  testWidgets('五种数字组件均能通过样式按钮打开按0至9排序的图片对话框', (tester) async {
    for (final type in [
      MakerComponentType.time,
      MakerComponentType.date,
      MakerComponentType.seconds,
      MakerComponentType.battery,
      MakerComponentType.steps,
    ]) {
      final fixture = await _fixture(tester, project: _project(type: type));
      await _selectStyle(tester);
      await _openDialog(tester);
      for (var digit = 0; digit < 10; digit++) {
        expect(_slot(digit), findsOneWidget);
        expect(
          find.descendant(of: _slot(digit), matching: find.text('$digit')),
          findsOneWidget,
        );
      }
      expect(_canApply(tester), isFalse);
      await _cancel(tester);
      await _expectUntouched(tester, fixture);
      await _close(tester, fixture.repository);
    }
  });
  testWidgets('静态文字照片背景和锁定数字均不显示自定义数字入口', (tester) async {
    for (final type in [
      MakerComponentType.text,
      MakerComponentType.image,
      MakerComponentType.background,
    ]) {
      final fixture = await _fixture(tester, project: _project(type: type));
      await _selectStyle(tester);
      expect(find.byKey(_editKey), findsNothing);
      expect(find.byKey(_resetKey), findsNothing);
      await _expectUntouched(tester, fixture);
      await _close(tester, fixture.repository);
    }
    final locked = await _fixture(tester, project: _project(locked: true));
    await _selectStyle(tester);
    expect(find.byKey(_editKey), findsNothing);
    await _expectUntouched(tester, locked);
    await _close(tester, locked.repository);
  });
  testWidgets('空对话框和系统选图取消均不创建资源或历史', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    await _openDialog(tester);
    await _pick(tester, fixture.picker, 0, null);
    expect(find.text('已选择 0/10'), findsOneWidget);
    expect(_canApply(tester), isFalse);
    expect(find.byKey(_errorKey), findsNothing);
    await _cancel(tester);
    await _expectUntouched(tester, fixture);
    await _close(tester, fixture.repository);
  });
  testWidgets('九张有效图仍禁用应用且真实解码失败的第十张不能补齐', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    await _openDialog(tester);
    final digits = _digits();
    await _fill(tester, fixture.picker, digits.take(9).toList());
    expect(find.text('已选择 9/10'), findsOneWidget);
    expect(_canApply(tester), isFalse);
    await _pick(tester, fixture.picker, 9, _Picked(_truncatedPng()));
    expect(find.byKey(_errorKey), findsOneWidget);
    expect(find.text('已选择 9/10'), findsOneWidget);
    expect(_canApply(tester), isFalse);
    expect(fixture.repository.assignments, isEmpty);
    expect(await _assetFiles(tester, fixture), isEmpty);
    await _pick(tester, fixture.picker, 9, _Picked(digits[9]));
    expect(_canApply(tester), isTrue);
    await _cancel(tester);
    await _expectUntouched(tester, fixture);
    await _close(tester, fixture.repository);
  });
  testWidgets('替换成异尺寸或损坏文件保留原槽位及完整可应用草稿', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    await _openDialog(tester);
    await _fill(tester, fixture.picker, _digits());
    final before = tester
        .widget<RawImage>(
          find.descendant(of: _slot(4), matching: find.byType(RawImage)),
        )
        .image;
    for (final bad in [_png(4, width: 13), _truncatedPng()]) {
      await _pick(tester, fixture.picker, 4, _Picked(bad));
      expect(find.byKey(_errorKey), findsOneWidget);
      expect(_canApply(tester), isTrue);
      expect(
        tester
            .widget<RawImage>(
              find.descendant(of: _slot(4), matching: find.byType(RawImage)),
            )
            .image,
        same(before),
      );
    }
    expect(find.text('已选择 10/10'), findsOneWidget);
    await _cancel(tester);
    await _expectUntouched(tester, fixture);
    await _close(tester, fixture.repository);
  });
  testWidgets('拒绝伪PNG空数据和超过512的宽高并接受1与512边界', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    await _openDialog(tester);
    for (final bad in [
      Uint8List(0),
      Uint8List.fromList([137, 80, 78, 71]),
      _png(0, width: 513),
      _png(0, height: 513),
    ]) {
      await _pick(tester, fixture.picker, 0, _Picked(bad));
      expect(find.byKey(_errorKey), findsOneWidget);
      expect(find.text('已选择 0/10'), findsOneWidget);
    }
    await _pick(
      tester,
      fixture.picker,
      0,
      _Picked(_png(0, width: 1, height: 1)),
    );
    expect(find.text('已选择 1/10'), findsOneWidget);
    await _tap(tester, find.byKey(const ValueKey('maker-digit-images-clear')));
    await _pick(
      tester,
      fixture.picker,
      0,
      _Picked(_png(0, width: 512, height: 512)),
    );
    final decoded = tester
        .widget<RawImage>(
          find.descendant(of: _slot(0), matching: find.byType(RawImage)),
        )
        .image!;
    expect(decoded.width, 512);
    expect(decoded.height, 512);
    await _cancel(tester);
    await _expectUntouched(tester, fixture);
    await _close(tester, fixture.repository);
  });
  testWidgets('单张预算同时检查声明大小和实读大小且未知大小不能绕过', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    await _openDialog(tester);
    final valid = _png(0);
    final oversized = _Picked(
      valid,
      actualLength: false,
      declaredLength: _maxImageBytes + 1,
    );
    final unknown = _Picked(valid, actualLength: false);
    final lying = _Picked(
      _padded(valid, _maxImageBytes + 1),
      actualLength: false,
      declaredLength: valid.length,
    );
    for (final bad in [oversized, unknown, lying]) {
      await _pick(tester, fixture.picker, 0, bad);
      expect(find.byKey(_errorKey), findsOneWidget);
      expect(find.text('已选择 0/10'), findsOneWidget);
    }
    expect(oversized.reads, 0);
    expect(unknown.reads, 0);
    expect(lying.reads, 1);
    await _pick(
      tester,
      fixture.picker,
      0,
      _Picked(_padded(valid, _maxImageBytes)),
    );
    expect(find.text('已选择 1/10'), findsOneWidget);
    await _cancel(tester);
    await _expectUntouched(tester, fixture);
    await _close(tester, fixture.repository);
  });
  testWidgets('八MiB累计上限拒绝第九张并保持前八张', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    await _openDialog(tester);
    for (var digit = 0; digit < 8; digit++) {
      await _pick(
        tester,
        fixture.picker,
        digit,
        _Picked(_padded(_png(digit), _maxImageBytes)),
      );
    }
    expect(find.text('已选择 8/10'), findsOneWidget);
    await _pick(tester, fixture.picker, 8, _Picked(_png(8)));
    expect(find.byKey(_errorKey), findsOneWidget);
    expect(find.text('已选择 8/10'), findsOneWidget);
    expect(
      find.descendant(of: _slot(8), matching: find.byType(RawImage)),
      findsNothing,
    );
    expect(_canApply(tester), isFalse);
    await _cancel(tester);
    await _expectUntouched(tester, fixture);
    await _close(tester, fixture.repository);
  });
  testWidgets('十张真实PNG和JPEG统一确认只提交一次历史且800ms后保存', (tester) async {
    final fixture = await _fixture(tester);
    final bytes = [
      for (var digit = 0; digit < 10; digit++)
        digit.isEven ? _png(digit) : _jpeg(digit),
    ];
    await _selectStyle(tester);
    await _openDialog(tester);
    await _fill(tester, fixture.picker, bytes);
    expect(fixture.repository.assignments, isEmpty);
    expect(await _assetFiles(tester, fixture), isEmpty);
    await _apply(tester);
    expect(fixture.repository.assignments, hasLength(1));
    expect(_table(tester)!.assetIds, hasLength(10));
    expect(_table(tester)!.width, 12);
    expect(_table(tester)!.height, 16);
    final applied = _document(tester);
    expect(
      _component(applied, _b).toJson(),
      _component(fixture.project, _b).toJson(),
    );
    await tester.pump(const Duration(milliseconds: 799));
    expect(fixture.repository.writes, isEmpty);
    final before = (await tester.runAsync(
      () =>
          MakerProjectRepository(rootDirectory: fixture.root)
              .load(fixture.project.id),
    ))!;
    expect(_content(before), _content(fixture.project));
    await tester.pump(const Duration(milliseconds: 1));
    await tester.runAsync(() => Future.wait(fixture.repository.writes));
    expect(fixture.repository.writes, hasLength(1));
    await _tap(tester, find.byTooltip('撤销'));
    expect(_content(_document(tester)), _content(fixture.project));
    expect(_undo(tester), isFalse);
    expect(_redo(tester), isTrue);
    await _tap(tester, find.byTooltip('重做'));
    expect(_content(_document(tester)), _content(applied));
    expect(_redo(tester), isFalse);
    await _close(tester, fixture.repository);
  });
  testWidgets('完整替换草稿取消保留既有数字表文件和重做分支', (tester) async {
    final fixture = await _fixture(tester, initialImages: _digits());
    await _selectStyle(tester);
    final drag = await _sliderDrag(tester, 'maker-font-size');
    await drag.up();
    await tester.pump();
    final resized = _document(tester);
    await _tap(tester, find.byTooltip('撤销'));
    final beforeFiles = await _assetFiles(tester, fixture);
    await _openDialog(tester);
    await _idleDialog(tester);
    expect(_canApply(tester), isTrue);
    await _pick(tester, fixture.picker, 0, _Picked(_png(9)));
    await _cancel(tester);
    expect(_content(_document(tester)), _content(fixture.project));
    expect(_undo(tester), isFalse);
    expect(_redo(tester), isTrue);
    expect(fixture.repository.assignments, isEmpty);
    expect(await _assetFiles(tester, fixture), beforeFiles);
    await _tap(tester, find.byTooltip('重做'));
    expect(_content(_document(tester)), _content(resized));
    await _close(tester, fixture.repository);
  });
  testWidgets('重开原表直接应用是无变化操作不增资源不清重做', (tester) async {
    final fixture = await _fixture(tester, initialImages: _digits());
    await _selectStyle(tester);
    final drag = await _sliderDrag(tester, 'maker-font-size');
    await drag.up();
    await tester.pump();
    await _tap(tester, find.byTooltip('撤销'));
    final beforeFiles = await _assetFiles(tester, fixture);
    await _openDialog(tester);
    await _idleDialog(tester);
    expect(_canApply(tester), isTrue);
    expect(find.text('已选择 10/10'), findsOneWidget);
    await _apply(tester);
    expect(_content(_document(tester)), _content(fixture.project));
    expect(_undo(tester), isFalse);
    expect(_redo(tester), isTrue);
    expect(await _assetFiles(tester, fixture), beforeFiles);
    await _save(tester, fixture.repository);
    expect(fixture.repository.writes, isEmpty);
    await _close(tester, fixture.repository);
  });
  testWidgets('恢复内置数字保留共享素材并能独立撤销重做', (tester) async {
    final fixture = await _fixture(tester, initialImages: _digits());
    await _selectStyle(tester);
    final beforeFiles = await _assetFiles(tester, fixture);
    await _tap(tester, find.byKey(_resetKey));
    expect(_table(tester), isNull);
    expect(
      _document(tester).assets.map((asset) => asset.toJson()).toList(),
      fixture.project.assets.map((asset) => asset.toJson()).toList(),
    );
    expect(await _assetFiles(tester, fixture), beforeFiles);
    final reset = _document(tester);
    await _tap(tester, find.byTooltip('撤销'));
    expect(_content(_document(tester)), _content(fixture.project));
    expect(_undo(tester), isFalse);
    await _tap(tester, find.byTooltip('重做'));
    expect(_content(_document(tester)), _content(reset));
    expect(_redo(tester), isFalse);
    expect(fixture.repository.assignments, isEmpty);
    await _close(tester, fixture.repository);
  });
  testWidgets('原色RGBA字图真实进入原生预览且字号和透明度改变像素', (tester) async {
    final seed = _project();
    final colored = seed.updateComponent(
      _component(seed).copyWith(
        // Isolate glyph scaling/alpha: the default percent unit at 120px would
        // exceed this frame, independently of the image cell assertions.
        unitText: '',
        style: _component(seed).style.copyWith(color: 0xFF00FF00),
      ),
    );
    final fixture = await _fixture(tester, project: colored);
    await _selectStyle(tester);
    await _openDialog(tester);
    await _fill(tester, fixture.picker, _digits(rgba: true));
    await _apply(tester);
    final glyphTable = _table(tester)!.toJson();
    final small = _redGlyphs(await _canvasPixels(tester));
    expect(small.count, greaterThan(30));
    // Component text is green. Red pixels come from the uploaded RGBA images.
    expect(small.maxRed, inInclusiveRange(70, 194));
    final grow = await _sliderDrag(tester, 'maker-font-size');
    await grow.up();
    await tester.pump();
    final large = _redGlyphs(await _canvasPixels(tester));
    expect(_component(_document(tester)).style.fontSize, 120);
    expect(large.height, greaterThan(small.height * 2));
    expect(large.count, greaterThan(small.count * 2));
    final fade = await _sliderDrag(
      tester,
      'maker-component-opacity',
      fraction: 0.45,
    );
    await fade.up();
    await tester.pump();
    final faded = _redGlyphs(await _canvasPixels(tester));
    expect(
      _component(_document(tester)).style.opacity,
      inExclusiveRange(0.1, 0.8),
    );
    expect(faded.count, greaterThan(0));
    expect(faded.maxRed, lessThan(large.maxRed - 20));
    expect(_table(tester)!.toJson(), glyphTable);
    expect(tester.takeException(), isNull);
    await _close(tester, fixture.repository);
  });
  testWidgets('A切B再切A后旧数字图片按钮不能作用于相同id', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    final old = tester.widget<OutlinedButton>(find.byKey(_editKey));
    await _tap(tester, find.text('图层'));
    await _tap(tester, _row(_b));
    await _tap(tester, _row(_a));
    await _tap(tester, find.text('样式'));
    await _staleButton(tester, old, fixture.project, fixture.repository);
    await _openDialog(tester);
    await _cancel(tester);
    await _expectUntouched(tester, fixture);
    await _close(tester, fixture.repository);
  });
  testWidgets('锁定再解锁后旧数字图片按钮仍被修订号拒绝', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    final old = tester.widget<OutlinedButton>(find.byKey(_editKey));
    await _tap(tester, find.text('图层'));
    await _tap(
      tester,
      find.descendant(of: _row(_a), matching: find.byTooltip('锁定组件')),
    );
    expect(_component(_document(tester)).locked, isTrue);
    await _staleButton(tester, old, _document(tester), fixture.repository);
    await _tap(
      tester,
      find.descendant(of: _row(_a), matching: find.byTooltip('解锁组件')),
    );
    await _tap(tester, find.text('样式'));
    expect(_component(_document(tester)).locked, isFalse);
    await _staleButton(tester, old, _document(tester), fixture.repository);
    await _openDialog(tester);
    await _cancel(tester);
    expect(fixture.repository.assignments, isEmpty);
    await _close(tester, fixture.repository);
  });
  testWidgets('删除再撤销恢复相同组件也不会复活旧数字图片按钮', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    final old = tester.widget<OutlinedButton>(find.byKey(_editKey));
    await _tap(tester, find.text('图层'));
    await _tap(tester, find.text('删除'));
    expect(
      _document(tester).components.any((component) => component.id == _a),
      isFalse,
    );
    await _staleButton(tester, old, _document(tester), fixture.repository);
    await _tap(tester, find.byTooltip('撤销'));
    expect(_content(_document(tester)), _content(fixture.project));
    await _selectStyle(tester);
    await _staleButton(tester, old, fixture.project, fixture.repository);
    expect(_redo(tester), isTrue);
    await _openDialog(tester);
    await _cancel(tester);
    expect(_redo(tester), isTrue);
    expect(fixture.repository.assignments, isEmpty);
    await _close(tester, fixture.repository);
  });
  testWidgets('离开样式标签再返回使旧数字图片按钮失效', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    final old = tester.widget<OutlinedButton>(find.byKey(_editKey));
    await _tap(tester, find.text('背景'));
    await _tap(tester, find.text('样式'));
    await _staleButton(tester, old, fixture.project, fixture.repository);
    await _openDialog(tester);
    await _cancel(tester);
    await _expectUntouched(tester, fixture);
    await _close(tester, fixture.repository);
  });
  testWidgets('既有数字表读取期间忙状态阻止旧按钮重复打开', (tester) async {
    final fixture = await _fixture(tester, initialImages: _digits());
    await _waitPreview(tester);
    await _selectStyle(tester);
    final old = tester.widget<OutlinedButton>(find.byKey(_editKey));
    final gate = Completer<void>();
    fixture.repository.readGate = gate;
    final reads = fixture.repository.reads;
    await _tap(tester, find.byKey(_editKey));
    expect(
      tester.widget<OutlinedButton>(find.byKey(_editKey)).onPressed,
      isNull,
    );
    expect(find.byKey(_dialogKey), findsNothing);
    old.onPressed!();
    old.onPressed!();
    await tester.pump();
    expect(fixture.repository.reads, reads + 1);
    expect(fixture.repository.assignments, isEmpty);
    gate.complete();
    fixture.repository.readGate = null;
    await _until(
      tester,
      () => find.byKey(_dialogKey).evaluate().isNotEmpty,
      reason: 'Only the original busy request may open the dialog.',
    );
    await tester.pump(const Duration(milliseconds: 250));
    await _idleDialog(tester);
    expect(find.byKey(_dialogKey), findsOneWidget);
    expect(_canApply(tester), isTrue);
    await _cancel(tester);
    expect(_content(_document(tester)), _content(fixture.project));
    expect(_undo(tester), isFalse);
    expect(fixture.repository.assignments, isEmpty);
    await _close(tester, fixture.repository);
  });
  testWidgets('等待系统选择或读取字图时取消始终可点且晚到结果无效', (tester) async {
    for (final waitingForPicker in [true, false]) {
      final fixture = await _fixture(tester);
      await _selectStyle(tester);
      await _openDialog(tester);
      final pickerGate = Completer<PlatformFile?>();
      final readGate = Completer<Uint8List>();
      final picked = _Picked(
        _png(0),
        readGate: waitingForPicker ? null : readGate,
      );
      if (waitingForPicker) {
        fixture.picker.pending = pickerGate;
      } else {
        fixture.picker.next = picked;
      }
      await _tap(tester, _slot(0));
      expect(tester.widget<OutlinedButton>(_slot(0)).onPressed, isNull);
      expect(
        tester.widget<TextButton>(find.byKey(_cancelKey)).onPressed,
        isNotNull,
      );
      expect(_canApply(tester), isFalse);
      expect(find.byType(LinearProgressIndicator), findsWidgets);
      await _cancel(tester);
      if (waitingForPicker) {
        pickerGate.complete(picked);
      } else {
        expect(picked.reads, 1);
        readGate.complete(picked.data);
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
      expect(find.byKey(_dialogKey), findsNothing);
      await _expectUntouched(tester, fixture);
      expect(tester.takeException(), isNull);
      await _close(tester, fixture.repository);
    }
  });
  testWidgets('字图读取期间卸载编辑器不会写资源历史或向已销毁状态回调', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    await _openDialog(tester);
    final gate = Completer<Uint8List>();
    final picked = _Picked(_png(0), readGate: gate);
    fixture.picker.next = picked;
    await _tap(tester, _slot(0));
    expect(picked.reads, 1);
    await _close(tester, fixture.repository);
    gate.complete(picked.data);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(fixture.repository.assignments, isEmpty);
    expect(fixture.repository.writes, isEmpty);
    expect(await _assetFiles(tester, fixture), isEmpty);
    final loaded = (await tester.runAsync(
      () =>
          MakerProjectRepository(rootDirectory: fixture.root)
              .load(fixture.project.id),
    ))!;
    expect(_content(loaded), _content(fixture.project));
  });
  testWidgets('确认十图后事务等待期间卸载编辑器不会留下字图或修改工程文件', (tester) async {
    final fixture = await _fixture(tester);
    final originalFiles = await _diskFiles(tester, fixture);
    await _selectStyle(tester);
    await _openDialog(tester);
    await _fill(tester, fixture.picker, _digits());
    final gate = Completer<void>();
    fixture.repository.assignmentGate = gate;
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    expect(_canApply(tester), isTrue);
    await _tap(tester, find.byKey(_applyKey));
    await tester.pump(const Duration(milliseconds: 250));
    await _until(
      tester,
      () => fixture.repository.assignments.length == 1,
      reason: 'Apply must reach the real repository transaction.',
    );
    final snapshot = fixture.repository.assignmentProjects.single;
    expect(snapshot, same(_document(tester)));
    expect(find.byKey(_dialogKey), findsNothing);
    expect(
      tester.widget<OutlinedButton>(find.byKey(_editKey)).onPressed,
      isNull,
    );
    expect(_content(_document(tester)), _content(fixture.project));
    expect(_undo(tester), isFalse);
    expect(_redo(tester), isFalse);
    final guard = fixture.repository.assignmentGuards.last;
    expect(
      guard,
      isNotNull,
      reason: 'The editor must forward its liveness guard to the transaction.',
    );
    final isCurrent = guard!;
    expect(isCurrent(), isTrue);
    expect(await _diskFiles(tester, fixture), originalFiles);
    await _close(tester, fixture.repository, waitForAssignments: false);
    expect(isCurrent(), isFalse);
    gate.complete();
    fixture.repository.assignmentGate = null;
    final cancelled = await tester.runAsync(
      () => fixture.repository.assignments.single.timeout(
        const Duration(seconds: 15),
      ),
    );
    expect(cancelled, same(snapshot));
    await tester.pump(const Duration(milliseconds: 800));
    expect(tester.takeException(), isNull);
    expect(fixture.repository.writes, isEmpty);
    expect(await _assetFiles(tester, fixture), isEmpty);
    final fresh = (await tester.runAsync(
      () async => _DiskRepository(fixture.root),
    ))!;
    final loaded = (await tester.runAsync(
      () => fresh.load(fixture.project.id),
    ))!;
    expect(_content(loaded), _content(fixture.project));
    // Compare the manifest, restore-point files, and every other root file by
    // actual bytes, so a stale transaction cannot leave unreferenced glyphs.
    expect(await _diskFiles(tester, fixture), originalFiles);
    await _openEditor(tester, loaded, fresh);
    await _selectStyle(tester);
    expect(_table(tester), isNull);
    expect(_undo(tester), isFalse);
    expect(_redo(tester), isFalse);
    expect(_content(_document(tester)), _content(fixture.project));
    await _close(tester, fresh);
  });
  testWidgets('仓库已接受十图但调用尚未返回时卸载会保存已接受工程和全部原图', (tester) async {
    final fixture = await _fixture(tester);
    final digits = _digits();
    await _selectStyle(tester);
    await _openDialog(tester);
    await _fill(tester, fixture.picker, digits);
    final gate = Completer<void>();
    fixture.repository.completionGate = gate;
    addTearDown(() {
      if (!gate.isCompleted) gate.complete();
    });
    expect(_canApply(tester), isTrue);
    await _tap(tester, find.byKey(_applyKey));
    await tester.pump(const Duration(milliseconds: 250));
    await _until(
      tester,
      () => fixture.repository.assignmentResults.length == 1,
      reason: 'The real repository must finish before the return gate holds the caller.',
    );
    expect(fixture.repository.assignments, hasLength(1));
    expect(fixture.repository.assignmentAcceptors.single, isNotNull);
    final accepted = fixture.repository.assignmentResults.single;
    final snapshot = fixture.repository.assignmentProjects.single;
    expect(accepted, isNot(same(snapshot)));
    expect(_component(snapshot).digitImages, isNull);
    expect(_component(accepted).digitImages!.assetIds, hasLength(10));
    expect(_content(_document(tester)), _content(accepted));
    expect(find.byKey(_dialogKey), findsNothing);
    expect(
      tester.widget<OutlinedButton>(find.byKey(_editKey)).onPressed,
      isNull,
    );
    expect(gate.isCompleted, isFalse);
    expect(fixture.repository.writes, isEmpty);
    expect(await _assetFiles(tester, fixture), hasLength(10));
    final beforeDispose = (await tester.runAsync(
      () =>
          MakerProjectRepository(rootDirectory: fixture.root)
              .load(fixture.project.id),
    ))!;
    expect(_content(beforeDispose), _content(fixture.project));
    await _close(tester, fixture.repository, waitForAssignments: false);
    expect(fixture.repository.writes, hasLength(1));
    expect(gate.isCompleted, isFalse);
    gate.complete();
    fixture.repository.completionGate = null;
    final returned = await tester.runAsync(
      () => fixture.repository.assignments.single.timeout(
        const Duration(seconds: 15),
      ),
    );
    expect(returned, same(accepted));
    await tester.pump(const Duration(milliseconds: 800));
    expect(fixture.repository.writes, hasLength(1));
    final fresh = (await tester.runAsync(
      () async => _DiskRepository(fixture.root),
    ))!;
    final loaded = (await tester.runAsync(
      () => fresh.load(fixture.project.id),
    ))!;
    expect(_content(loaded), _content(accepted));
    final table = _component(loaded).digitImages!;
    expect(table.assetIds, hasLength(10));
    expect(table.width, 12);
    expect(table.height, 16);
    expect(loaded.assets, hasLength(10));
    for (var digit = 0; digit < 10; digit++) {
      final actual = await tester.runAsync(
        () => fresh.readAsset(loaded, table.assetIds[digit]),
      );
      expect(actual, digits[digit]);
    }
    expect(await _assetFiles(tester, fixture), hasLength(10));
    expect(tester.takeException(), isNull);
  });
  testWidgets('小于一MiB的2048像素PNG在inflate或原生解码前按512上限拒绝', (tester) async {
    final fixture = await _fixture(tester);
    final large = Uint8List.fromList(
      image.encodePng(image.Image(width: 2048, height: 2048, numChannels: 4)),
    );
    expect(large.length, lessThan(_maxImageBytes));
    expect(ByteData.sublistView(large).getUint32(16), 2048);
    expect(ByteData.sublistView(large).getUint32(20), 2048);
    final invalidData = _brokenPngDataWithValidCrc(large);
    await _selectStyle(tester);
    await _openDialog(tester);
    for (final bytes in [large, invalidData]) {
      await _pick(tester, fixture.picker, 0, _Picked(bytes));
      expect(find.byKey(_errorKey), findsOneWidget);
      final message = tester.widget<Text>(find.byKey(_errorKey)).data!;
      expect(message, contains('512'));
      expect(message, isNot(contains('CRC')));
      expect(message, isNot(contains('解码')));
      expect(find.text('已选择 0/10'), findsOneWidget);
      expect(
        find.descendant(of: _slot(0), matching: find.byType(RawImage)),
        findsNothing,
      );
      expect(_canApply(tester), isFalse);
    }
    await _cancel(tester);
    await _expectUntouched(tester, fixture);
    expect(tester.takeException(), isNull);
    await _close(tester, fixture.repository);
  });
  testWidgets('双指打开数字图片时先提交字号手势且迟到手势不能改草稿', (tester) async {
    final fixture = await _fixture(tester);
    await _selectStyle(tester);
    final drag = await _sliderDrag(tester, 'maker-font-size', pointer: 1);
    final oldSlider = tester.widget<Slider>(
      find.byKey(const ValueKey('maker-font-size')),
    );
    final resized = _document(tester);
    expect(_component(resized).style.fontSize, 120);
    await _openDialog(
      tester,
    ); // _tap uses a second pointer while drag remains down.
    expect(_content(_document(tester)), _content(resized));
    oldSlider.onChanged?.call(8);
    oldSlider.onChangeEnd?.call(8);
    await drag.moveBy(const Offset(-90, 0));
    await drag.up();
    await tester.pump();
    expect(_content(_document(tester)), _content(resized));
    await _cancel(tester);
    expect(_undo(tester), isTrue);
    await _tap(tester, find.byTooltip('撤销'));
    expect(_content(_document(tester)), _content(fixture.project));
    expect(_undo(tester), isFalse);
    expect(_redo(tester), isTrue);
    expect(fixture.repository.assignments, isEmpty);
    expect(tester.takeException(), isNull);
    await _close(tester, fixture.repository);
  });
  testWidgets('UI导入字图后实际800ms落盘并由新仓库重开和JSON及ZIP往返', (tester) async {
    final fixture = await _fixture(tester);
    final originals = _digits(rgba: true);
    await _selectStyle(tester);
    await _openDialog(tester);
    await _fill(tester, fixture.picker, originals);
    await _apply(tester);
    final applied = _document(tester);
    await _save(tester, fixture.repository);
    expect(fixture.repository.writes, hasLength(1));
    final saved = (await tester.runAsync(() async {
      final fresh = MakerProjectRepository(rootDirectory: fixture.root);
      final loaded = (await fresh.load(fixture.project.id))!;
      final manifest = jsonDecode(
        await File('${fixture.root.path}/${loaded.id}/project.json')
            .readAsString(),
      ) as Map<String, dynamic>;
      final json = await fresh.exportProjectJson(loaded);
      final zip = await fresh.exportProject(loaded);
      final ordered = <Uint8List>[];
      for (final id in _component(loaded).digitImages!.assetIds) {
        ordered.add((await fresh.readAsset(loaded, id))!);
      }
      return (
        project: loaded,
        manifest: manifest,
        json: json,
        zip: zip,
        bytes: ordered,
      );
    }))!;
    expect(_content(saved.project), _content(applied));
    final componentJson = (saved.manifest['components'] as List)
        .cast<Map<String, dynamic>>()
        .singleWhere((value) => value['id'] == _a);
    expect(
      componentJson['digitImages'],
      _component(applied).digitImages!.toJson(),
    );
    expect(saved.bytes, originals);
    final exportedJson =
        jsonDecode(utf8.decode(saved.json)) as Map<String, dynamic>;
    final embedded = exportedJson['embeddedAssets'] as Map<String, dynamic>;
    final ids = _component(applied).digitImages!.assetIds;
    for (var digit = 0; digit < 10; digit++) {
      expect(base64Decode(embedded[ids[digit]] as String), originals[digit]);
    }
    final archive = ZipDecoder().decodeBytes(saved.zip);
    expect(archive.files.any((file) => file.name == 'project.json'), isTrue);
    for (final asset in applied.assets) {
      final archived = archive.files.singleWhere(
        (file) => file.name == asset.path,
      );
      expect(archived.content, originals[ids.indexOf(asset.id)]);
    }
    for (final encoded in [saved.json, saved.zip]) {
      final roundtrip = (await tester.runAsync(() async {
        final fresh = MakerProjectRepository(rootDirectory: fixture.root);
        final imported = await fresh.importProject(encoded);
        final bytes = <Uint8List>[];
        for (final id in _component(imported).digitImages!.assetIds) {
          bytes.add((await fresh.readAsset(imported, id))!);
        }
        return (project: imported, bytes: bytes);
      }))!;
      expect(roundtrip.project.id, isNot(applied.id));
      expect(
        _component(roundtrip.project).digitImages!.toJson(),
        _component(applied).digitImages!.toJson(),
      );
      expect(roundtrip.bytes, originals);
    }
    await _close(tester, fixture.repository);
    final fresh = (await tester.runAsync(
      () async => _DiskRepository(fixture.root),
    ))!;
    await _openEditor(tester, saved.project, fresh);
    await _selectStyle(tester);
    expect(find.text('数字图片：自定义 0–9'), findsOneWidget);
    expect(_content(_document(tester)), _content(applied));
    expect(_undo(tester), isFalse);
    expect(_redo(tester), isFalse);
    await _waitPreview(tester);
    expect(_redGlyphs(await _canvasPixels(tester)).count, greaterThan(30));
    await _openDialog(tester);
    await _idleDialog(tester);
    expect(find.text('已选择 10/10'), findsOneWidget);
    expect(_canApply(tester), isTrue);
    await _cancel(tester);
    expect(tester.takeException(), isNull);
    await _close(tester, fresh);
  });
}
