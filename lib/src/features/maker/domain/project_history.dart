part of 'maker_domain.dart';

/// In-memory undo history. Timestamps alone never create edits or dirty state.
class ProjectHistory {
  ProjectHistory(WatchfaceProject initial, {this.maxEntries = 60})
    : _entries = [initial],
      _saved = _content(initial) {
    if (maxEntries < 2 || maxEntries > 1000) {
      throw ArgumentError.value(maxEntries, 'maxEntries', '应为 2 到 1000');
    }
  }
  final int maxEntries;
  final List<WatchfaceProject> _entries;
  int _index = 0;
  String _saved;
  WatchfaceProject get current => _entries[_index];
  bool get canUndo => _index > 0;
  bool get canRedo => _index + 1 < _entries.length;
  bool get isDirty => _content(current) != _saved;

  static String _content(WatchfaceProject project) {
    final json = project.toJson()..remove('updatedAt');
    return jsonEncode(json);
  }

  WatchfaceProject apply(WatchfaceProject next) {
    if (_content(current) == _content(next)) return current;
    if (next.id != current.id) throw ArgumentError('切换工程请调用 reset');
    _entries.removeRange(_index + 1, _entries.length);
    _entries.add(next);
    if (_entries.length > maxEntries) _entries.removeAt(0);
    _index = _entries.length - 1;
    return current;
  }

  WatchfaceProject undo() {
    if (canUndo) _index--;
    return current;
  }

  WatchfaceProject redo() {
    if (canRedo) _index++;
    return current;
  }

  void markSaved() => _saved = _content(current);
  void reset(WatchfaceProject project) {
    _entries
      ..clear()
      ..add(project);
    _index = 0;
    markSaved();
  }
}
