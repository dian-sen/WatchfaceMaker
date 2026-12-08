part of 'maker_project_repository.dart';

/// A verified, local saved version. This metadata is never exported in a project.
class MakerRestorePoint {
  const MakerRestorePoint({required this.id, required this.project});
  final String id;
  final WatchfaceProject project;
}

class _MakerSavedState {
  _MakerSavedState(this.current, Iterable<WatchfaceProject> history)
    : history = List.unmodifiable(history);
  final WatchfaceProject current;
  final List<WatchfaceProject> history;
}

extension _MakerProjectHistory on MakerProjectRepository {
  int get _maxSavedBytes => limits.maxJsonBytes * 4 + 4096;

  String _restoreContent(WatchfaceProject project) =>
      jsonEncode(project.toJson()..remove('updatedAt'));

  String _restoreId(WatchfaceProject project) => crypto.sha256
      .convert(utf8.encode(jsonEncode(project.toJson())))
      .toString();

  List<WatchfaceProject> _distinctRestoreProjects(
    WatchfaceProject current,
    Iterable<WatchfaceProject> candidates,
  ) {
    final seen = <String>{_restoreContent(current)};
    final result = <WatchfaceProject>[];
    for (final candidate in candidates) {
      if (seen.add(_restoreContent(candidate))) result.add(candidate);
      if (result.length == 3) break;
    }
    return result;
  }

  Uint8List _encodeSavedState(_MakerSavedState state) => Uint8List.fromList(
    utf8.encode(
      jsonEncode({
        ...state.current.toJson(),
        if (state.history.isNotEmpty)
          'localRestorePoints': state.history.map((p) => p.toJson()).toList(),
      }),
    ),
  );

  WatchfaceProject _parseSavedProject(Map<String, dynamic> json, String id) {
    final project = _parse(Uint8List.fromList(utf8.encode(jsonEncode(json))));
    if (project.id != id) {
      throw const FormatException('工程标识符与目录不一致');
    }
    return project;
  }

  Future<_MakerSavedState?> _loadSavedState(Directory root, String id) async {
    var found = false;
    for (final name in ['project.json', 'project.backup.json']) {
      try {
        final bytes = await _read(root, '$id/$name', _maxSavedBytes);
        if (bytes == null) continue;
        found = true;
        final value = _MakerCodec(limits)._decodeJson(bytes, _maxSavedBytes);
        final historyJson = value.remove('localRestorePoints');
        WatchfaceProject? current;
        try {
          current = _parseSavedProject(value, id);
          await _verifyAssets(root, current);
        } on FormatException {
          current = null;
        }
        final history = <WatchfaceProject>[];
        if (historyJson is List) {
          for (final entry in historyJson.take(3)) {
            try {
              if (entry is! Map<String, dynamic> ||
                  entry.containsKey('localRestorePoints')) {
                continue;
              }
              final project = _parseSavedProject(entry, id);
              await _verifyAssets(root, project);
              history.add(project);
            } on FormatException {
              // An invalid old snapshot must not hide a valid current project.
              continue;
            } on FileSystemException {
              continue;
            }
          }
        }
        final needsRepair = current == null || name != 'project.json';
        current ??= history.firstOrNull;
        if (current == null) continue;
        final state = _MakerSavedState(
          current,
          _distinctRestoreProjects(current, history),
        );
        if (needsRepair) {
          await _atomicWrite(
            root,
            '$id/project.json',
            _encodeSavedState(state),
          );
        }
        return state;
      } on FormatException {
        found = true;
      }
    }
    if (found) throw const FormatException('工程和恢复副本均已损坏');
    return null;
  }
}
