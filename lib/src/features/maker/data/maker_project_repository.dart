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
part 'maker_project_history.dart';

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
      try {
        if (lock != null) await lock.close();
      } finally {
        // A failed OS close must not leave subsequent project IO waiting forever.
        release.complete();
        if (identical(_queues[key], tail)) _queues.remove(key);
      }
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

  Future<WatchfaceProject?> _load(Directory root, String id) async =>
      (await _loadSavedState(root, id))?.current;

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

  /// The three most recent different saved contents, newest first, excluding current.
  Future<List<MakerRestorePoint>> listRestorePoints(String id) =>
      _exclusive((root) async {
        final state = await _loadSavedState(root, _validId(id));
        return List.unmodifiable([
          for (final project in state?.history ?? <WatchfaceProject>[])
            MakerRestorePoint(id: _restoreId(project), project: project),
        ]);
      });

  /// Restore under the same project ID, retaining the pre-restore current version.
  Future<WatchfaceProject> restorePoint(String id, String pointId) =>
      _exclusive((root) async {
        _validId(id);
        if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(pointId)) {
          throw const FormatException('恢复点标识符无效');
        }
        final state = await _loadSavedState(root, id);
        final selected = state?.history
            .where((project) => _restoreId(project) == pointId)
            .firstOrNull;
        if (selected == null) {
          throw const FormatException('恢复点已变化或不可用，请重新打开恢复列表');
        }
        final restored = selected.copyWith(updatedAt: DateTime.now().toUtc());
        await _save(root, restored);
        return restored;
      });

  Future<void> save(WatchfaceProject project) =>
      _exclusive((root) => _save(root, project));

  Future<void> _save(Directory root, WatchfaceProject project) async {
    _validId(project.id);
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(project.toJson())));
    _parse(bytes);
    await _verifyAssets(root, project);
    final previous = await _loadSavedState(root, project.id);
    final history = _distinctRestoreProjects(project, [
      if (previous != null) previous.current,
      ...?previous?.history,
    ]);
    // Commit the current project and its three prior versions together. The
    // backup remains a complete previously verified state if replacement fails.
    if (previous != null &&
        _restoreContent(previous.current) != _restoreContent(project)) {
      await _atomicWrite(
        root,
        '${project.id}/project.backup.json',
        _encodeSavedState(previous),
      );
    }
    await _atomicWrite(
      root,
      '${project.id}/project.json',
      _encodeSavedState(_MakerSavedState(project, history)),
    );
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

  /// Attach an ordered, fully verified 0–9 image table without saving a history step.
  /// An optional synchronous accept callback commits the document before the lock
  /// closes, so disposal while closing cannot discard an already written table.
  Future<WatchfaceProject> setDigitImages(
    WatchfaceProject project,
    String componentId,
    List<Uint8List> images, {
    bool Function()? isCurrent,
    bool Function(WatchfaceProject next)? accept,
  }) async {
    if (isCurrent?.call() == false) return project;
    if (images.length != 10 ||
        images.any((b) => b.isEmpty || b.length > 1024 * 1024) ||
        images.fold<int>(0, (sum, b) => sum + b.length) > 8 * 1024 * 1024) {
      throw const FormatException('请选择 0–9 十张图片，每张最多 1 MiB，合计最多 8 MiB');
    }
    final safeImages = images.map((b) => Uint8List.fromList(b)).toList();
    return _exclusive((root) async {
      bool current() => isCurrent?.call() ?? true;
      if (!current()) return project;
      _validId(project.id);
      final codec = _MakerCodec(limits);
      codec.parseJson(
        Uint8List.fromList(utf8.encode(jsonEncode(project.toJson()))),
      );
      final component = project.components
          .where((c) => c.id == componentId)
          .firstOrNull;
      if (component == null || !component.type.isNumeric || component.locked) {
        throw const FormatException('请选择未锁定的动态数字组件');
      }
      final infos = safeImages
          .map((bytes) => codec.imageInfo(bytes, maxEdge: 512))
          .toList();
      final info = infos.first;
      if (info.width > 512 ||
          info.height > 512 ||
          infos.any((i) => i.width != info.width || i.height != info.height)) {
        throw const FormatException('十张数字图片须同尺寸，边长为 1–512 像素');
      }
      final assets = project.assets.toList();
      final ids = <String>[];
      final pending = <String, Uint8List>{};
      for (var index = 0; index < safeImages.length; index++) {
        final bytes = safeImages[index];
        final hash = crypto.sha256.convert(bytes).toString();
        var asset = assets.where((a) => a.sha256 == hash).firstOrNull;
        if (asset == null) {
          final mime = infos[index].mime;
          asset = MakerAsset(
            id: newMakerId(),
            path: 'assets/$hash.${mime == 'image/png' ? 'png' : 'jpg'}',
            mimeType: mime,
            bytes: bytes.length,
            sha256: hash,
            width: info.width,
            height: info.height,
          );
          assets.add(asset);
        }
        ids.add(asset.id);
        pending[asset.path] = bytes;
      }
      final table = MakerDigitImages(
        assetIds: ids,
        width: info.width,
        height: info.height,
      );
      final attached = component.copyWith(digitImages: table);
      final next = project.copyWith(assets: assets).updateComponent(attached);
      codec.parseJson(
        Uint8List.fromList(utf8.encode(jsonEncode(next.toJson()))),
      );
      // All metadata, limits and existing files are checked before the first write.
      final writes = <String, Uint8List>{};
      for (final entry in pending.entries) {
        final old = await _read(
          root,
          '${project.id}/${entry.key}',
          limits.maxImageBytes,
        );
        if (!current()) return project;
        if (old == null) {
          writes[entry.key] = entry.value;
        } else if (crypto.sha256.convert(old).toString() !=
            crypto.sha256.convert(entry.value).toString()) {
          throw const FormatException('数字图片文件与已有内容不一致');
        }
      }
      final written = <String>[];
      var completed = false;
      try {
        for (final entry in writes.entries) {
          if (!current()) return project;
          final relative = '${project.id}/${entry.key}';
          written.add(relative);
          await _atomicWrite(root, relative, entry.value);
          if (!current()) return project;
        }
        if (!current()) return project;
        final result =
            jsonEncode(component.digitImages?.toJson()) ==
                    jsonEncode(table.toJson()) &&
                assets.length == project.assets.length
            ? project
            : next;
        // No await may separate acceptance from completion: the caller adopts
        // the document now, while the files still belong to this transaction.
        if (accept?.call(result) == false) return project;
        completed = true;
        return result;
      } finally {
        if (!completed) {
          // Roll back only files created by this transaction, retaining old assets.
          for (final relative in written) {
            final file = await _file(root, relative);
            if (await file.exists()) await file.delete();
          }
        }
      }
    });
  }

  /// Attach one image unit. The synchronous accept callback owns the history step.
  /// Only files created by this transaction are rolled back before acceptance.
  Future<WatchfaceProject> setUnitImage(
    WatchfaceProject project,
    String componentId,
    Uint8List image, {
    bool Function()? isCurrent,
    bool Function(WatchfaceProject next)? accept,
  }) async {
    if (isCurrent?.call() == false) return project;
    if (image.isEmpty || image.length > MakerUnitImage.maxImageBytes) {
      throw const FormatException('单位图片须为不超过 1 MiB 的静态 PNG/JPEG');
    }
    final safeBytes = Uint8List.fromList(image);
    return _exclusive((root) async {
      bool current() => isCurrent?.call() ?? true;
      if (!current()) return project;
      _validId(project.id);
      final codec = _MakerCodec(limits);
      codec.parseJson(
        Uint8List.fromList(utf8.encode(jsonEncode(project.toJson()))),
      );
      final component = project.components
          .where((c) => c.id == componentId)
          .firstOrNull;
      if (component == null ||
          !component.hasNumberOptions ||
          component.locked) {
        throw const FormatException('请选择未锁定的电量或步数组件');
      }
      final info = codec.imageInfo(safeBytes, maxEdge: 512);
      final hash = crypto.sha256.convert(safeBytes).toString();
      final assets = project.assets.toList();
      var asset = assets.where((a) => a.sha256 == hash).firstOrNull;
      if (asset == null) {
        asset = MakerAsset(
          id: newMakerId(),
          path: 'assets/$hash.${info.mime == 'image/png' ? 'png' : 'jpg'}',
          mimeType: info.mime,
          bytes: safeBytes.length,
          sha256: hash,
          width: info.width,
          height: info.height,
        );
        assets.add(asset);
      } else {
        codec.verifyAsset(asset, safeBytes);
      }
      final unit = MakerUnitImage(
        assetId: asset.id,
        width: info.width,
        height: info.height,
      );
      final next = project
          .copyWith(assets: assets)
          .updateComponent(component.copyWith(unitImage: unit));
      codec.parseJson(
        Uint8List.fromList(utf8.encode(jsonEncode(next.toJson()))),
      );
      final relative = '${project.id}/${asset.path}';
      final old = await _read(root, relative, limits.maxImageBytes);
      if (!current()) return project;
      if (old != null && crypto.sha256.convert(old).toString() != hash) {
        throw const FormatException('单位图片文件与已有内容不一致');
      }
      var wrote = false, completed = false;
      try {
        if (old == null) {
          if (!current()) return project;
          wrote = true;
          await _atomicWrite(root, relative, safeBytes);
          if (!current()) return project;
        }
        if (!current()) return project;
        final result =
            jsonEncode(component.unitImage?.toJson()) ==
                    jsonEncode(unit.toJson()) &&
                assets.length == project.assets.length
            ? project
            : next;
        // Acceptance and completion cannot be separated by an await.
        if (accept?.call(result) == false) return project;
        completed = true;
        return result;
      } finally {
        if (!completed && wrote) {
          final file = await _file(root, relative);
          if (await file.exists()) await file.delete();
        }
      }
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

  /// Copy the latest saved project and its verified assets into independent storage.
  Future<WatchfaceProject> duplicate(String id) => _exclusive((root) async {
    final original = await _load(root, _validId(id));
    if (original == null) throw const FormatException('作品已不存在，请刷新后重试');
    return _copySavedProject(root, original, suffix: ' 副本');
  });

  /// Copy a freshly reloaded project after the user has previewed its adaptation.
  Future<WatchfaceProject> duplicateForProfile(
    String id, {
    required MakerDeviceProfile profile,
    WatchfaceProject? expectedSource,
  }) => _exclusive((root) async {
    final original = await _load(root, _validId(id));
    if (original == null) throw const FormatException('作品已不存在，请刷新后重试');
    if (expectedSource != null &&
        _restoreContent(expectedSource) != _restoreContent(original)) {
      throw const FormatException('原作品已变化，请重新打开适配预览');
    }
    if (profile.id == original.profile.id) {
      throw const FormatException('请选择与原作品不同的机型');
    }
    final adapted = original.adaptToProfile(profile);
    return _copySavedProject(root, adapted, suffix: ' 适配版');
  });

  Future<WatchfaceProject> _copySavedProject(
    Directory root,
    WatchfaceProject original, {
    required String suffix,
  }) async {
    String nextId;
    do {
      nextId = newMakerId();
    } while (await FileSystemEntity.type(
          '${root.path}/$nextId',
          followLinks: false,
        ) !=
        FileSystemEntityType.notFound);
    // Native candidate metadata allows at most 60 UTF-8 bytes for the name.
    var remainingBytes = 60 - utf8.encode(suffix).length;
    final prefix = StringBuffer();
    for (final rune in original.name.runes) {
      final character = String.fromCharCode(rune);
      final byteCount = utf8.encode(character).length;
      if (byteCount > remainingBytes) {
        break;
      }
      prefix.write(character);
      remainingBytes -= byteCount;
    }
    final project = original.copyWith(id: nextId, name: '$prefix$suffix');
    try {
      for (final asset in original.assets) {
        final bytes = await _read(
          root,
          '${original.id}/${asset.path}',
          limits.maxImageBytes,
        );
        if (bytes == null) throw const FormatException('工程缺少图片文件');
        _MakerCodec(limits).verifyAsset(asset, bytes);
        await _atomicWrite(root, '$nextId/${asset.path}', bytes);
      }
      await _save(root, project);
      return project;
    } catch (_) {
      await _file(root, '$nextId/project.json');
      final directory = Directory('${root.path}/$nextId');
      if (await directory.exists()) await directory.delete(recursive: true);
      rethrow;
    }
  }

  Future<void> delete(String id) => _exclusive((root) async {
    _validId(id);
    await _file(root, '$id/project.json');
    final directory = Directory('${root.path}/$id');
    if (await directory.exists()) await directory.delete(recursive: true);
  });
}
