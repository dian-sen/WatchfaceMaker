import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oronbox/src/app/theme/coloros_design_tokens.dart';

import '../data/maker_project_repository.dart';
import '../domain/maker_domain.dart';
import 'maker_editor_page.dart';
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

  Future<void> _newProject() async {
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
      name: result.photo ? '我的照片表盘' : '我的简约表盘',
      template: result.photo ? MakerTemplate.photo : MakerTemplate.minimal,
    );
    await _open(project, isNew: true, startWithPhoto: result.photo);
  }

  Future<void> _import() async {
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

  Future<void> _delete(WatchfaceProject project) async {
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
    if (confirmed != true) return;
    try {
      await _repository.delete(project.id);
      if (mounted) await _reload();
    } catch (error) {
      _message('删除失败：$error');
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
            onPressed: _importing ? null : _import,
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
        onPressed: _newProject,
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
                        onPressed: _newProject,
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
                        onTap: () async {
                          try {
                            final loaded = await _repository.load(project.id);
                            if (loaded == null) {
                              _message('作品已不存在，请刷新后重试');
                              return;
                            }
                            if (mounted) await _open(loaded);
                          } catch (error) {
                            _message('打开失败：$error');
                          }
                        },
                        trailing: IconButton(
                          tooltip: '删除${project.name}',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _delete(project),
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

  String _date(DateTime date) =>
      '${date.month}/${date.day} ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
}

class _NewProjectOptions {
  const _NewProjectOptions(this.profile, this.photo);
  final MakerDeviceProfile profile;
  final bool photo;
}

class _NewProjectSheet extends StatefulWidget {
  const _NewProjectSheet();
  @override
  State<_NewProjectSheet> createState() => _NewProjectSheetState();
}

class _NewProjectSheetState extends State<_NewProjectSheet> {
  MakerDeviceProfile _profile = MakerDeviceProfiles.band9;
  bool _photo = true;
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
                subtitle: Text('${profile.width} × ${profile.height} 像素'),
                onTap: () => setState(() => _profile = profile),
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
              ChoiceChip(
                label: const Text('照片模板'),
                avatar: const Icon(Icons.photo_outlined),
                selected: _photo,
                onSelected: (_) => setState(() => _photo = true),
              ),
              ChoiceChip(
                label: const Text('简约模板'),
                avatar: const Icon(Icons.schedule),
                selected: !_photo,
                onSelected: (_) => setState(() => _photo = false),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            _photo
                ? '创建后直接选择照片并调整取景，时间放在上方；取消选图也可稍后添加。'
                : '从干净的底色和数字时间开始，自由添加信息。',
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, _NewProjectOptions(_profile, _photo)),
            child: const Text('创建并开始编辑'),
          ),
        ],
      ),
    ),
  );
}
