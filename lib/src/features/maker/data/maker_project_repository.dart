import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:image/image.dart' as image;
import 'package:path_provider/path_provider.dart';

import '../domain/maker_domain.dart';

part 'maker_project_codec.dart';

class MakerImportLimits {
  const MakerImportLimits({
    this.maxInputBytes = 16 * 1024 * 1024,
    this.maxExpandedBytes = 32 * 1024 * 1024,
    this.maxImageBytes = 8 * 1024 * 1024,
    this.maxJsonBytes = 512 * 1024,
    this.maxFiles = 128,
    this.maxComponents = 128,
    this.maxAssets = 64,
    this.maxImageEdge = 4096,
    this.maxImagePixels = 8000000,
    this.maxExpansionRatio = 200,
    this.maxJsonDepth = 32,
  });
  final int maxInputBytes;
  final int maxExpandedBytes;
  final int maxImageBytes;
  final int maxJsonBytes;
  final int maxFiles;
  final int maxComponents;
  final int maxAssets;
  final int maxImageEdge;
  final int maxImagePixels;
  final int maxExpansionRatio;
  final int maxJsonDepth;

  void _validate() {
    if ([
      maxInputBytes,
      maxExpandedBytes,
      maxImageBytes,
      maxJsonBytes,
      maxFiles,
      maxComponents,
      maxAssets,
      maxImageEdge,
      maxImagePixels,
      maxExpansionRatio,
      maxJsonDepth,
    ].any((value) => value <= 0)) {
      throw ArgumentError('导入限额必须大于零');
    }
  }
}

/// Private project storage. Importing never executes files or follows their paths.
/// Each public operation is serialized across instances and file-locked on IO.
class MakerProjectRepository {
  MakerProjectRepository({
    Directory? rootDirectory,
    this.limits = const MakerImportLimits(),
  }) : _providedRoot = rootDirectory {
    limits._validate();
  }
  final Directory? _providedRoot;
  final MakerImportLimits limits;
  Future<Directory>? _rootFuture;
  static final Map<String, Future<void>> _queues = {};
  Future<Directory> get _root => _rootFuture ??= _openRoot();

  Future<Directory> _openRoot() async {
    final root =
        _providedRoot ??
        Directory('${(await getApplicationSupportDirectory()).path}/projects');
    final type = await FileSystemEntity.type(root.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.directory) {
      throw const FileSystemException('工程根目录不是私有普通目录');
    }
    await root.create(recursive: true);
    return root.absolute;
  }

  Future<T> _exclusive<T>(Future<T> Function(Directory root) action) async {
    final root = await _root;
    final key = root.path;
    final previous = _queues[key] ?? Future<void>.value();
    final release = Completer<void>();
    final tail = previous.then((_) => release.future);
    _queues[key] = tail;
    await previous;
    RandomAccessFile? lock;
    try {
      final file = await _file(root, '.lock');
      lock = await file.open(mode: FileMode.append);
      await lock.lock(FileLock.exclusive);
      return await action(root);
    } finally {
      if (lock != null) await lock.close();
      release.complete();
      if (identical(_queues[key], tail)) _queues.remove(key);
    }
  }

  Future<File> _file(Directory root, String path) async {
    if (path.isEmpty ||
        path
            .split('/')
            .any(
              (part) =>
                  part == '.' ||
                  part == '..' ||
                  !RegExp(r'^[a-zA-Z0-9_.-]+$').hasMatch(part),
            )) {
      throw const FormatException('工程路径无效');
    }
    var current = root.path;
    if (await FileSystemEntity.type(current, followLinks: false) !=
        FileSystemEntityType.directory) {
      throw const FileSystemException('工程目录已变化');
    }
    for (final part in path.split('/')) {
      current = '$current/$part';
      final type = await FileSystemEntity.type(current, followLinks: false);
      if (type == FileSystemEntityType.link ||
          (type != FileSystemEntityType.notFound &&
              type != FileSystemEntityType.file &&
              type != FileSystemEntityType.directory)) {
        throw const FileSystemException('工程目录包含链接或特殊文件');
      }
    }
    return File(current);
  }

  String _validId(String id) {
    if (!isSafeMakerId(id)) throw const FormatException('工程标识符无效');
    return id;
  }

  Future<Uint8List?> _read(Directory root, String path, int maximum) async {
    final file = await _file(root, path);
    if (!await file.exists()) return null;
    if (await file.length() > maximum) {
      throw const FormatException('工程文件超过资源限额');
    }
    // Bound the stream too: a growing or swapped file cannot force an oversized allocation.
    final output = BytesBuilder(copy: false);
    await for (final chunk in file.openRead()) {
      if (output.length + chunk.length > maximum) {
        throw const FormatException('工程文件超过资源限额');
      }
      output.add(chunk);
    }
    return output.takeBytes();
  }

  Future<void> _atomicWrite(
    Directory root,
    String path,
    Uint8List bytes,
  ) async {
    final target = await _file(root, path);
    await target.parent.create(recursive: true);
    await _file(root, path);
    final staging = await _file(root, '$path.${newMakerId()}.part');
    try {
      await staging.writeAsBytes(bytes, flush: true);
      await staging.rename(target.path);
    } finally {
      if (await staging.exists()) await staging.delete();
    }
  }

  WatchfaceProject _parse(Uint8List bytes) =>
      _MakerCodec(limits).parseJson(bytes);

  Future<WatchfaceProject?> load(String id) =>
      _exclusive((root) => _load(root, _validId(id)));

  Future<WatchfaceProject?> _load(Directory root, String id) async {
    var found = false;
    for (final name in ['project.json', 'project.backup.json']) {
      Uint8List? bytes;
      try {
        bytes = await _read(root, '$id/$name', limits.maxJsonBytes);
        if (bytes == null) continue;
        found = true;
        final project = _parse(bytes);
        if (project.id != id) throw const FormatException('工程标识符与目录不一致');
        await _verifyAssets(root, project);
        if (name != 'project.json') {
          await _atomicWrite(root, '$id/project.json', bytes);
        }
        return project;
      } on FormatException {
        found = true;
      }
    }
    if (found) throw const FormatException('工程和恢复副本均已损坏');
    return null;
  }

  Future<List<WatchfaceProject>> listProjects() => _exclusive((root) async {
    final result = <WatchfaceProject>[];
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final id = entity.path.split(Platform.pathSeparator).last;
      if (!isSafeMakerId(id)) continue;
      try {
        final project = await _load(root, id);
        if (project != null) result.add(project);
      } on FormatException {
        continue;
      } on FileSystemException {
        continue;
      }
    }
    result.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return List.unmodifiable(result);
  });

  Future<void> save(WatchfaceProject project) =>
      _exclusive((root) => _save(root, project));

  Future<void> _save(Directory root, WatchfaceProject project) async {
    _validId(project.id);
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(project.toJson())));
    _parse(bytes);
    await _verifyAssets(root, project);
    // Preserve only a fully valid previous version. Recovery leaves that backup intact.
    final previous = await _load(root, project.id);
    if (previous != null) {
      await _atomicWrite(
        root,
        '${project.id}/project.backup.json',
        Uint8List.fromList(utf8.encode(jsonEncode(previous.toJson()))),
      );
    }
    await _atomicWrite(root, '${project.id}/project.json', bytes);
  }

  Future<void> _verifyAssets(Directory root, WatchfaceProject project) async {
    for (final asset in project.assets) {
      final bytes = await _read(
        root,
        '${project.id}/${asset.path}',
        limits.maxImageBytes,
      );
      if (bytes == null) throw const FormatException('工程缺少图片文件');
      _MakerCodec(limits).verifyAsset(asset, bytes);
    }
  }

  Future<Uint8List?> readAsset(WatchfaceProject project, String assetId) =>
      _exclusive((root) async {
        _validId(project.id);
        final assets = project.assets.where((asset) => asset.id == assetId);
        if (assets.isEmpty) return null;
        final asset = MakerAsset.fromJson(
          Map<String, dynamic>.from(assets.first.toJson()),
        );
        final bytes = await _read(
          root,
          '${project.id}/${asset.path}',
          limits.maxImageBytes,
        );
        if (bytes != null) _MakerCodec(limits).verifyAsset(asset, bytes);
        return bytes;
      });

  Future<WatchfaceProject> addImage(
    WatchfaceProject project,
    Uint8List bytes, {
    String fileName = 'image',
  }) async {
    if (bytes.isEmpty || bytes.length > limits.maxImageBytes) {
      throw const FormatException('图片为空或文件过大');
    }
    final safeBytes = Uint8List.fromList(bytes);
    return _exclusive((root) async {
      _validId(project.id);
      _parse(Uint8List.fromList(utf8.encode(jsonEncode(project.toJson()))));
      final codec = _MakerCodec(limits);
      final info = codec.imageInfo(safeBytes);
      final hash = crypto.sha256.convert(safeBytes).toString();
      final existing = project.assets.where((asset) => asset.sha256 == hash);
      if (existing.isNotEmpty) {
        await _atomicWrite(
          root,
          '${project.id}/${existing.first.path}',
          safeBytes,
        );
        return project;
      }
      if (project.assets.length >= limits.maxAssets) {
        throw const FormatException('图片数量已达上限');
      }
      final asset = MakerAsset(
        id: newMakerId(),
        path: 'assets/$hash.${info.mime == 'image/png' ? 'png' : 'jpg'}',
        mimeType: info.mime,
        bytes: safeBytes.length,
        sha256: hash,
        width: info.width,
        height: info.height,
      );
      final next = project.copyWith(assets: [...project.assets, asset]);
      _parse(Uint8List.fromList(utf8.encode(jsonEncode(next.toJson()))));
      await _atomicWrite(root, '${project.id}/${asset.path}', safeBytes);
      return next;
    });
  }

  /// Engineering archive only: never a firmware BIN or an executable project.
  Future<Uint8List> exportProjectJson(WatchfaceProject project) =>
      _exclusive((root) async {
        _validId(project.id);
        final codec = _MakerCodec(limits);
        final value = Map<String, dynamic>.from(project.toJson());
        final embedded = <String, String>{};
        var total = 0;
        for (final asset in project.assets) {
          final image = await _read(
            root,
            '${project.id}/${asset.path}',
            limits.maxImageBytes,
          );
          if (image == null) throw const FormatException('工程缺少图片，无法导出');
          codec.verifyAsset(asset, image);
          total += image.length;
          if (total > limits.maxExpandedBytes) {
            throw const FormatException('JSON 素材总量超限，请改用工程 ZIP');
          }
          embedded[asset.id] = base64Encode(image);
        }
        if (embedded.isNotEmpty) value['embeddedAssets'] = embedded;
        final bytes = Uint8List.fromList(utf8.encode(jsonEncode(value)));
        if (bytes.length > limits.maxInputBytes) {
          throw const FormatException('含图片 JSON 超过 16 MB，请改用工程 ZIP');
        }
        codec.parseJsonWithEmbeddedAssets(bytes);
        return bytes;
      });

  Future<Uint8List> exportProject(WatchfaceProject project) => _exclusive((
    root,
  ) async {
    _validId(project.id);
    final codec = _MakerCodec(limits);
    final json = Uint8List.fromList(utf8.encode(jsonEncode(project.toJson())));
    codec.parseJson(json);
    final files = <String, Uint8List>{'project.json': json};
    for (final asset in project.assets) {
      final bytes = await _read(
        root,
        '${project.id}/${asset.path}',
        limits.maxImageBytes,
      );
      if (bytes == null) throw const FormatException('工程缺少图片，无法导出');
      codec.verifyAsset(asset, bytes);
      files[asset.path] = bytes;
    }
    if (files.length > limits.maxFiles ||
        files.values.fold<int>(0, (sum, bytes) => sum + bytes.length) >
            limits.maxExpandedBytes) {
      throw const FormatException('工程资源超过导出限额');
    }
    // Already-compressed images use STORE. This avoids compression bombs and
    // guarantees exported packages can be reimported under the same limits.
    final archive = Archive();
    for (final entry in files.entries) {
      archive.add(
        ArchiveFile.noCompress(entry.key, entry.value.length, entry.value),
      );
    }
    final bytes = Uint8List.fromList(ZipEncoder().encode(archive));
    if (bytes.length > limits.maxInputBytes) {
      throw const FormatException('导出工程超过包体限额');
    }
    return bytes;
  });

  Future<WatchfaceProject> importProject(Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > limits.maxInputBytes) {
      throw const FormatException('导入文件为空或超过限额');
    }
    // Snapshot caller-owned mutable buffers before the first asynchronous step.
    final safeBytes = Uint8List.fromList(bytes);
    final codec = _MakerCodec(limits);
    final isZip =
        safeBytes.length >= 4 && safeBytes[0] == 0x50 && safeBytes[1] == 0x4b;
    final files = isZip
        ? codec.readZip(safeBytes)
        : <String, Uint8List>{'project.json': safeBytes};
    final json = files['project.json'];
    if (json == null) throw const FormatException('工程包缺少 project.json');
    final parsed = isZip ? null : codec.parseJsonWithEmbeddedAssets(json);
    final original = parsed?.project ?? codec.parseJson(json);
    final allowed = {
      'project.json',
      ...original.assets.map((asset) => asset.path),
    };
    if (files.keys.any((path) => !allowed.contains(path))) {
      throw const FormatException('工程包含未声明或不支持的文件');
    }
    if (isZip) {
      for (final asset in original.assets) {
        final imageBytes = files[asset.path];
        if (imageBytes == null) throw const FormatException('工程包缺少声明的图片');
        codec.verifyAsset(asset, imageBytes);
      }
    }
    final assetBytes = parsed?.assets ?? const <String, Uint8List>{};
    return _exclusive((root) async {
      String id;
      do {
        id = newMakerId();
      } while (await FileSystemEntity.type(
            '${root.path}/$id',
            followLinks: false,
          ) !=
          FileSystemEntityType.notFound);
      final project = original.copyWith(id: id);
      try {
        for (final asset in project.assets) {
          final imageBytes = assetBytes[asset.id] ?? files[asset.path];
          if (imageBytes == null) throw const FormatException('工程包缺少图片');
          await _atomicWrite(root, '$id/${asset.path}', imageBytes);
        }
        await _save(root, project);
        return project;
      } catch (_) {
        final directory = Directory('${root.path}/$id');
        if (await directory.exists()) await directory.delete(recursive: true);
        rethrow;
      }
    });
  }

  Future<void> delete(String id) => _exclusive((root) async {
    _validId(id);
    await _file(root, '$id/project.json');
    final directory = Directory('${root.path}/$id');
    if (await directory.exists()) await directory.delete(recursive: true);
  });
}
