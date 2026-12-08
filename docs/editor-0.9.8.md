# 0.9.8：最近三个本地恢复点

更新：2026-12-01；源码版本 **0.9.8+23**。继续使用 Flutter；本轮不构建、安装或发布 APK。

产品计划尚未全部完成，当前能力与缺口见 [功能完成清单](maker-feature-status.md)。本轮补齐工程误改后找回已保存版本的能力，不改变候选后端的设备验证状态。

## 使用方式

1. 在编辑器修改并保存作品。每次保存不同内容时，将保存前的版本放入恢复历史，最多保留最近三个不同的旧版本；仅更新时间不会占用新位置。
2. 回到“我的作品”，打开作品菜单，选择“恢复历史”。列表按从新到旧排列，显示作品名、本地保存时间（精确到秒）、设备与组件数。
3. 选择一项并确认恢复。恢复完成后留在首页，打开作品即可继续编辑；恢复前的当前版本成为最新恢复点，可以再次找回。

取消列表或确认对话框不会恢复内容。无旧版本时显示提示；恢复点已过期或素材损坏时明确失败，重新打开列表后可重试。查看、确认与写回期间首页操作互斥，避免旧回调重复打开或删除工程；离开页面后不再更新已销毁的界面。

## 存储与兼容契约

- 当前工程与最多三个旧工程写入同一个本地 JSON 封套，以一次原子文件替换提交；完整的上一份有效封套仍作为备用文件。保存与恢复复用跨仓库实例的排它队列和文件锁。
- 工程 schema 仍为 2，普通 schema 1/2 旧工程及旧版纯 JSON 备用文件可继续读取；旧工程下次保存后自然开始积累恢复点。
- 只忽略 updatedAt 比较内容，保留其余完整工程属性。恢复使用相同工程 ID 和原创建时间，刷新修改时间；组件、层级、隐藏/锁定、样式、原图片与取景保持原版本数据。
- 恢复标识由已保存快照计算，写回前在锁内重新验证；过期或跨工程标识不能恢复。界面不会绕过仓库校验。
- 当前和每个历史快照分别校验格式与素材。单点损坏会被过滤，不隐藏合法当前工程；当前语义或素材损坏时可回退到有效历史，整体 JSON 语法损坏时依靠备用文件。坏历史在下次保存时清理，不承诺查询即重写。
- 每个快照保留原 512 KiB 元数据上限，本地完整封套读上限为 4 × 单点上限 + 4096 字节；导入/导出既有大小、路径和素材校验不放宽。
- 本地历史不进入工程 ZIP、内嵌图片 JSON 或新建独立副本。副本从当前已保存内容开始，在独立目录积累自己的历史；删除原工程不会影响已导出的工程或独立副本。

恢复点仅覆盖已保存内容，不替代编辑器撤销栈或外部备份。历史原素材目前保留在本地目录，尚无素材垃圾回收和总磁盘配额；删除整个作品会同时删除其本地恢复历史。没有注入“备用已写成功但主文件替换失败”或实际断电场景，不能把本轮回归表述为断电可靠性验收。

实现入口：[恢复仓库](../lib/src/features/maker/data/maker_project_repository.dart)、[封套与校验](../lib/src/features/maker/data/maker_project_history.dart)、[首页交互](../lib/src/features/maker/presentation/maker_home_page.dart)。

## 验证结果

本轮完整聚焦 Flutter 回归 **331 项通过、4 项跳过、0 项失败**：非 UI 274 项通过，UI 两个分片共 57 项通过。新增真实仓储恢复测试 29 项和新增恢复交互 6 项已计入总数，不重复相加。Python 工具 22 项通过，Maker 静态分析无诊断。

| 检查 | 结果 | 日志 |
|---|---|---|
| 新增真实仓储恢复测试与三目标实际 BIN 回读 | 29 项通过（计入下方非 UI 总数，不重复相加） | [仓储日志](evidence/editor-0.9.8/restore-repository-tests.utf8.log) |
| Maker 非 UI 与八个安装隔离/资源文件 | 274 项通过、3 项跳过、0 项失败 | [非 UI 日志](evidence/editor-0.9.8/non-ui-tests-final.utf8.log) |
| UI 分片 0 | 28 项通过、1 项跳过、0 项失败 | [UI 0 日志](evidence/editor-0.9.8/ui-shard-0-final.utf8.log) |
| UI 分片 1 | 29 项通过、0 项跳过、0 项失败 | [UI 1 日志](evidence/editor-0.9.8/ui-shard-1-final.utf8.log) |
| Maker 源码与测试静态分析（含 info） | 无诊断 | [分析日志](evidence/editor-0.9.8/analyze-final.utf8.log) |
| 五个变更 Dart 文件格式检查 | 通过，0 个变化 | [格式日志](evidence/editor-0.9.8/format-final.utf8.log) |
| Python 工具测试 | 22 项通过 | [工具日志](evidence/editor-0.9.8/python-tests-final.utf8.log) |

真实仓储回归使用临时目录与实际 PNG，覆盖轮转、内容去重、恢复后再次找回、全部字段、旧 schema/备用文件、坏历史隔离、丢失/损坏图片、元数据限额、不安全路径、过期标识、跨实例并发和导入/导出/副本隔离。三个候选目标还比较改图前、改图后与恢复后的实际 BIN 回读场景、整幅预览及内嵌缩略图；不是仅比较源工程 JSON。交互回归覆盖 360px、长名称、取消、查询/写回互斥、失败重试和异步期间页面销毁。

4 项跳过为三项需要私有样本的回归及一项可选 Widget 截图，不属于恢复功能失败。此前一次含依赖检查的测试进程因 DartWorker 线程创建失败退出，未计为通过；本轮使用已有依赖的 --no-pub、单并发及独立 UI 分片。完整测试范围为 Maker 目录与下列八个安装隔离/资源文件，不是继承仓库的全部测试。Widget 回归不构成 Android 字体、原生选择器、性能或真实设备验收。

## 可重开恢复对照样例

三目标样例使用可复现渐变 PNG，按 before / current / restored 保存三阶段。每阶段包含内嵌原图片的可编辑工程 JSON、候选 BIN、从该 BIN 回读后的预览 PNG、内嵌缩略图和候选报告。导入某个阶段工程只创建独立工程，不携带源工程本地恢复历史。

已校验 [恢复对照样例包](evidence/editor-0.9.8/restore-candidate-samples-0.9.8.zip) 和 [文件清单](evidence/editor-0.9.8/samples/manifest.json)：9 组、45 个阶段文件及 1 份清单，共 46 个 ZIP 条目，归档大小 1,996,511 字节，SHA-256 为 `2048dbae3a7a17979a66cf11fa0b52fa8b6adecbd03ab87582e55832e95278cc`。[校验日志](evidence/editor-0.9.8/sample-archive-verification.utf8.log)记录了归档摘要。

已目视检查 Band 9 Pro 三阶段实际 BIN 预览；恢复后渐变照片与取景回到修改前，修改后的照片与之明显不同。此处使用生成的图片测试夹具，不代表真实手环或 Android 照片选择器验收。

## 复现命令

项目根目录使用现有 Flutter 3.47.9 / Dart 3.13.7 与 wasm hook 缓存。Windows 环境示例：

~~~powershell
$env:Path='D:/WatchfaceTools/mingit/cmd;'+$env:Path
$env:PUB_CACHE='D:/WatchfaceTools/pub-cache'
$env:NO_PROXY='127.0.0.1,localhost'
$env:no_proxy='127.0.0.1,localhost'
& 'D:/WatchfaceTools/flutter/bin/cache/dart-sdk/bin/dart.exe' analyze --fatal-infos lib/src/features/maker test/features/maker
$nonUi=Get-ChildItem test/features/maker -Filter '*_test.dart' |
  Where-Object { $_.Name -ne 'maker_ui_test.dart' } |
  ForEach-Object FullName
$related=@(
  'test/device/core/watchface_install_payload_test.dart'
  'test/device/xiaomi/xiaomi_watchface_install_system_test.dart'
  'test/device/xiaomi/xiaomi_mass_install_safety_test.dart'
  'test/device/xiaomi/xiaomi_spp_mass_install_safety_test.dart'
  'test/device/xiaomi/xiaomi_mass_packet_test.dart'
  'test/features/resources/services/research_watchface_install_guard_test.dart'
  'test/features/resources/services/watchface_queue_target_test.dart'
  'test/features/resources/services/resource_payload_analyzer_test.dart'
)
$checks=@($nonUi)+$related
& 'D:/WatchfaceTools/flutter/bin/flutter.bat' test --no-pub --concurrency=1 --reporter expanded @checks
& 'D:/WatchfaceTools/flutter/bin/flutter.bat' test --no-pub --concurrency=1 --reporter expanded --total-shards=2 --shard-index=0 test/features/maker/maker_ui_test.dart
& 'D:/WatchfaceTools/flutter/bin/flutter.bat' test --no-pub --concurrency=1 --reporter expanded --total-shards=2 --shard-index=1 test/features/maker/maker_ui_test.dart
python -B -m unittest discover -s test/tool -p '*_test.py' -v
~~~

重新生成样例使用未用过的新目录，避免覆盖已交付证据。候选标识和恢复时间变化会使新一轮哈希不同。[归档校验脚本](../tool/package_maker_restore_samples.py)检查九组文件、候选摘要、素材哈希、预览尺寸、恢复前后工程与预览一致性，并重新读取 ZIP 校验所有条目。

~~~powershell
$env:MAKER_RESTORE_SAMPLE_DIR=Join-Path $PWD 'docs/evidence/editor-0.9.8/reproduced-samples'
& 'D:/WatchfaceTools/flutter/bin/flutter.bat' test --no-pub --concurrency=1 --reporter expanded test/features/maker/maker_project_restore_test.dart
$env:MAKER_RESTORE_SAMPLE_DIR=$null
python -B tool/package_maker_restore_samples.py docs/evidence/editor-0.9.8/reproduced-samples docs/evidence/editor-0.9.8/reproduced-restore-samples.zip
~~~

## 设备与发布边界

8 Pro、9 Pro、10 仍仅开放候选 BIN；Band 8 仍限结构诊断，候选导出关闭；Band 9/11 仍关闭。六个型号均为 deviceValidated=false。没有新增心率/天气、切换机型自动适配、专业字体排版或安装后端；这些待办保留在 [功能完成清单](maker-feature-status.md)。实际固件、安装/切换/重启及下一次 APK 验收仍待对应设备与样本。
