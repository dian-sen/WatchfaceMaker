import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oronbox/src/app/theme/coloros_design_tokens.dart';

import '../data/maker_project_repository.dart';
import '../domain/maker_domain.dart';
import 'maker_editor_page.dart';
import 'maker_adapt_project_sheet.dart';
import 'maker_canvas.dart';
import 'maker_research_preview_page.dart';

class MakerHomePage extends StatefulWidget {
  const MakerHomePage({super.key, this.repository});
  final MakerProjectRepository? repository;
  @override
  State<MakerHomePage> createState() => _MakerHomePageState();
}

class _MakerHomePageState extends State<MakerHomePage> {
  late final MakerProjectRepository _repository =
      widget.repository ?? MakerProjectRepository();
  List<WatchfaceProject> _projects = [];
  bool _loading = true;
  bool _importing = false;
  bool _duplicating = false;
  bool _opening = false;
  bool _deleting = false;
  bool _restoring = false;
  bool _adapting = false;
  bool get _busy =>
      _importing ||
      _duplicating ||
      _opening ||
      _deleting ||
      _restoring ||
      _adapting;
  String? _error;
  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final projects = await _repository.listProjects();
      if (mounted) setState(() => _projects = projects);
    } catch (error) {
      if (mounted) setState(() => _error = '读取作品失败：$error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> _open(
    WatchfaceProject project, {
    bool isNew = false,
    bool startWithPhoto = false,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MakerEditorPage(
          project: project,
          repository: _repository,
          isNew: isNew,
          startWithPhoto: startWithPhoto,
        ),
      ),
    );
    if (mounted) await _reload();
  }

  Future<void> _openSaved(String id) async {
    if (_busy) return;
    setState(() => _opening = true);
    try {
      final loaded = await _repository.load(id);
      if (!mounted) return;
      if (loaded == null) {
        _message('作品已不存在，请刷新后重试');
        return;
      }
      await _open(loaded);
    } catch (error) {
      _message('打开失败：$error');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _newProject() async {
    if (_busy) return;
    setState(() => _opening = true);
    try {
      final result = await showModalBottomSheet<_NewProjectOptions>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (_) => const _NewProjectSheet(),
      );
      if (result == null || !mounted) return;
      final project = WatchfaceProject.create(
        profile: result.profile,
        name: '我的${result.template.label}',
        template: result.template,
      );
      await _open(
        project,
        isNew: true,
        startWithPhoto: result.template.startsWithPhoto,
      );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _import() async {
    if (_busy) return;
    setState(() => _importing = true);
    try {
      final picked = await FilePicker.pickFile(type: FileType.any);
      if (picked == null) return;
      const maxBytes = 16 * 1024 * 1024;
      final declaredLength = await picked.length();
      if (declaredLength != null && declaredLength > maxBytes) {
        throw const FormatException('文件不能超过 16 MB');
      }
      final output = BytesBuilder(copy: false);
      await for (final chunk in picked.readAsByteStream()) {
        if (chunk.length > maxBytes - output.length) {
          throw const FormatException('文件不能超过 16 MB');
        }
        output.add(chunk);
      }
      final Uint8List bytes = output.takeBytes();
      final dot = picked.name.lastIndexOf('.');
      final extension = dot < 0 ? '' : picked.name.substring(dot).toLowerCase();
      if (extension == '.face') {
        if (!_isExperimentalFace(bytes)) {
          throw const FormatException('研究包文件头无效');
        }
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => MakerResearchPreviewPage(bytes: bytes),
          ),
        );
        return;
      }
      if (!const ['.json', '.zip', '.wfproject'].contains(extension)) {
        throw const FormatException('仅支持 .json、.zip、.wfproject 或实验研究包 .face');
      }
      final project = await _repository.importProject(bytes);
      if (mounted) await _open(project);
    } catch (error) {
      _message('导入失败：$error');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  bool _isExperimentalFace(Uint8List bytes) =>
      bytes.length >= 4 &&
      bytes[0] == 0x5a &&
      bytes[1] == 0xa5 &&
      bytes[2] == 0x34 &&
      bytes[3] == 0x12;

  Future<void> _duplicate(WatchfaceProject project) async {
    if (_busy) return;
    setState(() => _duplicating = true);
    try {
      final copy = await _repository.duplicate(project.id);
      if (mounted) await _reload();
      _message('已创建“${copy.name}”，可在我的作品中打开编辑');
    } catch (error) {
      _message('创建副本失败：$error');
    } finally {
      if (mounted) setState(() => _duplicating = false);
    }
  }

  Future<void> _adaptProject(WatchfaceProject project) async {
    if (_busy) return;
    setState(() => _adapting = true);
    try {
      final source = await _repository.load(project.id);
      if (!mounted) return;
      if (source == null) {
        _message('作品已不存在，请刷新后重试');
        return;
      }
      final target = await showModalBottomSheet<MakerDeviceProfile>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (_) =>
            MakerAdaptProjectSheet(source: source, repository: _repository),
      );
      if (target == null || !mounted) return;
      final copy = await _repository.duplicateForProfile(
        source.id,
        profile: target,
        expectedSource: source,
      );
      if (mounted) await _reload();
      _message('已创建“${copy.name}”，可在我的作品中打开调整');
    } catch (error) {
      _message('适配失败：$error');
    } finally {
      if (mounted) setState(() => _adapting = false);
    }
  }

  Future<void> _restoreHistory(WatchfaceProject project) async {
    if (_busy) return;
    setState(() => _restoring = true);
    try {
      final points = await _repository.listRestorePoints(project.id);
      if (!mounted) return;
      if (points.isEmpty) {
        _message('暂无恢复点；保存不同内容后会保留最近 3 个版本');
        return;
      }
      final selected = await showModalBottomSheet<MakerRestorePoint>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (sheetContext) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.7,
          ),
          child: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '恢复历史',
                    style: Theme.of(sheetContext).textTheme.titleLarge,
                  ),
                  const SizedBox(height: 8),
                  const Text('最近 3 个不同的已保存版本，按从新到旧排列。不包含未保存的编辑。'),
                  const SizedBox(height: 12),
                  for (final point in points)
                    ListTile(
                      key: ValueKey('maker-restore-point-${point.id}'),
                      leading: const Icon(Icons.history_rounded),
                      title: Text(
                        point.project.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${_restoreDate(point.project.updatedAt)} · '
                        '${point.project.profile.name} · '
                        '${point.project.components.length} 个组件',
                      ),
                      onTap: () => Navigator.pop(sheetContext, point),
                    ),
                  TextButton(
                    key: const ValueKey('maker-restore-list-cancel'),
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('取消'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if (selected == null || !mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('恢复这个版本？'),
          content: Text(
            '将恢复“${selected.project.name}”（${_restoreDate(selected.project.updatedAt)}）的已保存内容。'
            '恢复前的版本会保留为最新恢复点。',
          ),
          actions: [
            TextButton(
              key: const ValueKey('maker-restore-confirm-cancel'),
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const ValueKey('maker-restore-confirm'),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('确认恢复'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await _repository.restorePoint(project.id, selected.id);
      if (mounted) await _reload();
      _message('已恢复，可打开作品继续编辑；恢复前的版本仍可从恢复历史找回');
    } catch (error) {
      _message('恢复失败：$error');
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  Future<void> _delete(WatchfaceProject project) async {
    if (_busy) return;
    setState(() => _deleting = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('删除作品？'),
          content: Text('“${project.name}”将从本机删除。已导出的工程不受影响。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('删除'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      await _repository.delete(project.id);
      if (mounted) await _reload();
    } catch (error) {
      _message('删除失败：$error');
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Watchface Maker'),
        actions: [
          IconButton(
            tooltip: '导入工程',
            onPressed: _busy ? null : _import,
            icon: _importing
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.file_open_outlined),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : _newProject,
        icon: const Icon(Icons.add_rounded),
        label: const Text('新建表盘'),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _reload,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
              ColorOsDesignTokens.pagePadding,
              12,
              ColorOsDesignTokens.pagePadding,
              104,
            ),
            children: [
              Text('我的作品', style: Theme.of(context).textTheme.headlineLarge),
              const SizedBox(height: 8),
              Text(
                '选个模板，把喜欢的照片和信息放到手腕上。',
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 24),
              Card(
                color: colors.primaryContainer,
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.auto_awesome_outlined, size: 32),
                      const SizedBox(height: 12),
                      Text(
                        '第一次制作？从这里开始',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      const Text('1 选择手环和模板\n2 添加照片、拖动组件\n3 保存作品，导出工程或预览图'),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _busy ? null : _newProject,
                        icon: const Icon(Icons.add),
                        label: const Text('开始制作'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              if (_loading)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        Text(_error!),
                        TextButton(onPressed: _reload, child: const Text('重试')),
                      ],
                    ),
                  ),
                )
              else if (_projects.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 28),
                  child: Column(
                    children: [
                      Icon(Icons.watch_outlined, size: 56),
                      SizedBox(height: 12),
                      Text('还没有作品'),
                      SizedBox(height: 8),
                      Text('新建一个表盘，或导入之前保存的工程。'),
                    ],
                  ),
                )
              else
                ..._projects.map(
                  (project) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Card(
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 12,
                        ),
                        leading: const Icon(Icons.watch_rounded, size: 36),
                        title: Text(
                          project.name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${project.profile.name} · ${project.profile.width} × ${project.profile.height}\n'
                          '上次保存 ${_date(project.updatedAt)}',
                        ),
                        isThreeLine: true,
                        onTap: _busy ? null : () => _openSaved(project.id),
                        trailing: PopupMenuButton<String>(
                          key: ValueKey('maker-project-menu-${project.id}'),
                          tooltip: '作品操作',
                          enabled: !_busy,
                          onSelected: (action) {
                            if (action == 'duplicate') {
                              _duplicate(project);
                            } else if (action == 'adapt') {
                              _adaptProject(project);
                            } else if (action == 'restore') {
                              _restoreHistory(project);
                            } else if (action == 'delete') {
                              _delete(project);
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'duplicate',
                              child: Text('创建副本'),
                            ),
                            PopupMenuItem(
                              value: 'adapt',
                              child: Text('适配到其他机型'),
                            ),
                            PopupMenuItem(
                              value: 'restore',
                              child: Text('恢复历史'),
                            ),
                            PopupMenuItem(value: 'delete', child: Text('删除作品')),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 16),
              Text(
                '本机离线保存。工程与 PNG 是设计文件，不能作为设备 BIN 安装。',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _restoreDate(DateTime date) {
    final local = date.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    final second = local.second.toString().padLeft(2, '0');
    return '${local.year}/${local.month}/${local.day} $hour:$minute:$second';
  }

  String _date(DateTime date) =>
      '${date.month}/${date.day} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
}

class _NewProjectOptions {
  const _NewProjectOptions(this.profile, this.template);
  final MakerDeviceProfile profile;
  final MakerTemplate template;
}

class _NewProjectSheet extends StatefulWidget {
  const _NewProjectSheet();
  @override
  State<_NewProjectSheet> createState() => _NewProjectSheetState();
}

class _NewProjectSheetState extends State<_NewProjectSheet> {
  MakerDeviceProfile _profile = MakerDeviceProfiles.band9;
  MakerTemplate _template = MakerTemplate.photo;
  late WatchfaceProject _preview = _makePreview();

  WatchfaceProject _makePreview() =>
      WatchfaceProject.create(profile: _profile, template: _template);

  void _select({MakerDeviceProfile? profile, MakerTemplate? template}) =>
      setState(() {
        _profile = profile ?? _profile;
        _template = template ?? _template;
        _preview = _makePreview();
      });
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('新建表盘', style: Theme.of(context).textTheme.headlineSmall),
          const SizedBox(height: 16),
          const Text('选择你的设备'),
          const SizedBox(height: 8),
          ...MakerDeviceProfiles.all.map(
            (profile) => Card(
              child: ListTile(
                leading: Icon(
                  _profile.id == profile.id
                      ? Icons.radio_button_checked
                      : Icons.radio_button_off,
                ),
                title: Text(profile.name),
                subtitle: Text(
                  '${profile.width} × ${profile.height} 像素 · '
                  '${profile.binExportCapability == MakerExportCapability.candidate ? '可导出候选 BIN，未真机验证' : '仅编辑与预览'}',
                ),
                onTap: () => _select(profile: profile),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text('选择起点'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              for (final template in [
                MakerTemplate.photo,
                MakerTemplate.minimal,
                ...MakerTemplate.values.where(
                  (value) =>
                      value != MakerTemplate.photo &&
                      value != MakerTemplate.minimal,
                ),
              ])
                ChoiceChip(
                  key: ValueKey('maker-template-${template.name}'),
                  label: Text(template.label),
                  selected: _template == template,
                  onSelected: (_) => _select(template: template),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(_template.description),
          const SizedBox(height: 16),
          Center(
            child: SizedBox(
              height: 180,
              child: AspectRatio(
                aspectRatio: _profile.width / _profile.height,
                child: IgnorePointer(
                  child: MakerCanvas(
                    key: const ValueKey('maker-template-preview'),
                    document: _preview,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          const Text('布局预览；照片模板选图后显示你的照片。', textAlign: TextAlign.center),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, _NewProjectOptions(_profile, _template)),
            child: const Text('创建并开始编辑'),
          ),
        ],
      ),
    ),
  );
}
