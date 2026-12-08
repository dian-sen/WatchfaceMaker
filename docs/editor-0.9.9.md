# 0.9.9：另存跨机型适配副本

更新：2026-12-02；源码版本 **0.9.9+24**。沿用 Flutter；本轮不构建、安装或发布 APK。

本轮补齐“从已保存作品创建另一机型的独立副本”，验证和样例归档已完成。产品整体仍未全部完成，剩余项目见 [功能完成清单](<maker-feature-status.md>)。适配画布不等于获得候选导出或安装资格。

## 使用方式

1. 保存作品并回到“我的作品”，打开作品菜单，选择“适配到其他机型”。面板读取最新已保存内容，不使用首页旧列表里的工程快照。
2. 选择目标预设画布，检查真实组件/照片预览、尺寸、候选资格和排版提示。六个预设来源各提供另外五个目标；合法自定义来源也可适配到预设画布，不支持任意新增目标尺寸。
3. 点击“创建适配副本”。成功后仍留在首页，打开名称带“适配版”的新作品继续调整取景、文字和布局；原作品不变。
4. 为副本单独保存、导出 PNG 或生成有资格的候选 BIN。Band 8/9/11 副本只能编辑与预览，不能因此启用候选导出。

面板取消不创建副本。确认创建后仓库写入不提供中止；离开首页只停止界面更新，不撤销已经开始的复制。异步加载、切换目标、失败和取消后可以重新操作，旧按钮回调不能重复提交或绕过当前目标的门禁。

## 适配与存储契约

设源画布为 sw×sh、目标为 tw×th：

~~~text
s  = min(tw / sw, th / sh)
dx = max(0, (tw - sw * s) / 2)
dy = max(0, (th - sh * s) / 2)
前景：x' = dx + x*s，y' = dy + y*s，宽高等比缩放
背景：框设为 (0, 0, tw, th)
~~~

- 先校验源工程，包括隐藏、锁定和背景组件；源框已经越界时拒绝，不用居中或背景铺满掩盖原问题。目标 ID 与尺寸必须匹配已有预设。
- 成对计算左右、上下边界，只修正浮点计算舍入；缩放后无法满足原有元数据范围时拒绝，不夹到合法值或放宽 schema。
- 文字及动态数字字号乘 s；背景和图片不使用字体，因此保留其 fontSize。所有组件的圆角半径乘 s。组件 ID、列表顺序、层级、隐藏/锁定、颜色、透明度、字体家族/粗体、文字/数字格式及归一化取景保持原值。
- 背景铺满会改变照片的可见裁切；前景按源画布等比居中。不是内容识别排版、逐个组件避让或跨机型无损转换，创建后仍应检查文字和照片。
- 仓库在排它锁内重新读取源工程，比对预览快照除 updatedAt 外的完整工程内容。源内容改变时提示重新打开预览；只有更新时间改变可继续。
- 新副本使用独立 ID、目录和原素材文件副本，名称按 Unicode 字符截断到含后缀最多 60 个 UTF-8 字节；保留创建时间、刷新修改时间。本地恢复历史不带入副本，原件删除后副本仍可重开；复制失败只清理新目录，不改原件。

实现：[适配模型](<../lib/src/features/maker/domain/watchface_project.dart#L268-L372>)、[仓库复制](<../lib/src/features/maker/data/maker_project_repository.dart#L472-L535>)、[首页](<../lib/src/features/maker/presentation/maker_home_page.dart#L196-L227>)、[预览面板](<../lib/src/features/maker/presentation/maker_adapt_project_sheet.dart>)。

## 预览、预算与本轮修复

面板按当前目标和照片取景规划可见素材的解码尺寸；需求超过 **8,000,000 像素**时，在该次预览的 readAsset/codec 分配前拒绝。不同目标分别计算，超限目标失败后仍可切回合法目标；这不免除仓库加载时的素材完整性检查。

图片读取串行化并绑定目标 revision。切换时先移除旧画布，再释放旧照片；过期读取、取消及页面销毁后不发布旧图像，返回的 codec/图像会释放。已经开始的文件读取或引擎任务不保证瞬时中止。预算限制当前解码照片缓存，不是整个原生渲染的峰值内存保证。

结构错误、源越界、缩放后超元数据范围、缺图/读图失败和超预算会阻止当前目标创建。一般排版诊断只显示提示，可创建后修正；它不代表候选检查已通过。

本轮关闭的具体问题：

- 合法小数贴边经单独缩放后可能多出极小越界，或自定义源画布居中留白出现极小负数。现在成对变换边界、留白非负；真实源越界仍拒绝。
- 背景/图片的未使用字号原来一起缩放，会把合法字号 1/512 或小画布工程误拒。现在只缩放实际文字/数字字号，保留真正字体上下限拒绝。
- 旧“创建”回调原来可能读取新的可变目标，绕过刚切换目标的加载、预算或失败状态。现在绑定目标与 revision，并在提交时重查 mounted、关闭状态、当前目标、加载、错误及布局。
- 新 UI 回归的图片夹具改为真实 PNG、SHA-256 与合法资产路径；等待先推进一帧，避免把旧画布当作新目标已完成。没有降低预算或逐像素断言。

## 实际验证结果

**Flutter 456 项通过、4 项跳过、0 项失败；Python 45 项通过。** 完整范围是 Maker 目录及八个安装隔离/资源文件，不是上游仓库全部测试，也不是实体设备传输。

| 检查 | 结果 | 日志 |
|---|---|---|
| 新适配模型/真实仓库/三目标实际 BIN | 112 项通过，已计入下方非 UI 总数 | [矩阵与样例](<evidence/editor-0.9.9/adaptation-model-samples.utf8.log>) |
| Maker 非 UI 与八个关联文件（共 38 文件） | 386 项通过、3 项跳过 | [完整非 UI](<evidence/editor-0.9.9/maker-regression-final.utf8.log>) |
| 原编辑器 UI 分片 0 | 28 项通过、1 项跳过 | [UI 0](<evidence/editor-0.9.9/ui-shard-0-final.utf8.log>) |
| 原编辑器 UI 分片 1 | 29 项通过 | [UI 1](<evidence/editor-0.9.9/ui-shard-1-final.utf8.log>) |
| 新适配 UI | 13 项通过 | [适配 UI](<evidence/editor-0.9.9/adaptation-ui-final.utf8.log>) |
| Maker 源码/测试 analyze --fatal-infos | No issues found | [分析](<evidence/editor-0.9.9/analyze-clean-final.utf8.log>) |
| Maker 源码/测试格式检查 | 74 文件，0 个变化 | [格式](<evidence/editor-0.9.9/format-final.utf8.log>) |
| Python 工具 | 45 项通过，含新增 23 项包装测试 | [Python](<evidence/editor-0.9.9/python-tests-final.utf8.log>) |

112 项由模型 74、仓库 35、实际 BIN 3 组成，覆盖六预设机型 36 种组合、四边小数/custom 画布、全部字段、真实 PNG、最新/过期快照、独立素材、历史隔离、并发、失效素材、ZIP/内嵌 JSON 和普通副本不退化。实际候选回读检查资源、字形、分隔符/单位、锚点、顺序、完整 RGBA 和内嵌预览，不是只比较工程 JSON。13 项新 UI 覆盖 360px、忙碌互斥、失败重试、旧回调、真实待完成读图 A→B→C、取消/销毁、图像句柄释放、超限拒绝与逐像素一致性。

三项非 UI 跳过是未配置私有 Band 9 Pro 样本和两份私有 Studio 对照；一项 UI 跳过是未设置 MAKER_LAYOUT_EVIDENCE_DIR 的可选截图。它们不计为通过。早期 intl 初始化 OOM、无效测试夹具及一次测试多余非空断言的分析失败均不计为成功；修复/重启后按 --no-pub、单并发、独立 UI 分片实际跑通。没有修改 SDK/依赖或杀用户进程，不宣称 Android 内存问题已经验收。

## 可重开的三个候选适配样例

[下载样例 ZIP](<evidence/editor-0.9.9/watchface-maker-0.9.9-adaptation-candidates.zip>)；[逐文件清单](<evidence/editor-0.9.9/adaptation-samples/manifest.json>)；[归档摘要](<evidence/editor-0.9.9/adaptation-archive-summary.json>)；[本轮验证摘要](<evidence/editor-0.9.9/verification-summary.json>)。

三个目标各一组 source/adapted 对照，包含 **6 个候选 BIN**、实际 BIN 全尺寸预览、文件内预览、固定生成报告、可导入内嵌素材 JSON、单工程包及独立原始工程/素材目录；48 个文件加 1 份清单，ZIP 共 **49 条目**。归档大小 **2,053,283 字节**，SHA-256：

~~~text
d257e4d052ac05dc1e9216ae75ed9f8f77c612406ef046264d9b134aed1fdaa9
~~~

| 适配目标 | 来源 | 完整/内嵌预览 | 副本候选字节数 | 查看 |
|---|---|---|---:|---|
| Band 8 Pro | Band 9 Pro | 336×480 / 230×328 | 918,679 | [副本预览](<evidence/editor-0.9.9/adaptation-samples/band8pro/adapted.preview.png>) |
| Band 9 Pro | Band 8 Pro | 336×480 / 230×328 | 918,679 | [副本预览](<evidence/editor-0.9.9/adaptation-samples/band9pro/adapted.preview.png>) |
| Band 10 | Band 9 Pro | 212×520 / 212×520 | 819,689 | [副本预览](<evidence/editor-0.9.9/adaptation-samples/band10/adapted.preview.png>) |

每组布局如下（stage 为 source/adapted）：

~~~text
<target>/
  <stage>.candidate.bin
  <stage>.preview.png
  <stage>.embedded.png
  <stage>.report.json
  <stage>.project.json        # 含 embeddedAssets，可导入
  <stage>.wfproject           # 单工程 ZIP，可导入
  <stage>-project/project.json
  <stage>-project/assets/<sha256>.png
~~~

先解压证据包，再在“制作”首页导入各组的独立 JSON 或 wfproject。例如 [Band 10 副本 JSON](<evidence/editor-0.9.9/adaptation-samples/band10/adapted.project.json>) 与 [Band 10 单工程包](<evidence/editor-0.9.9/adaptation-samples/band10/adapted.wfproject>)。**整个证据 ZIP 不是单工程包，也不能安装；候选 BIN 同样禁止安装。** 原始目录和可导入文件不携带源工程本地恢复历史。

已目视检查三目标实际 BIN 预览。两个 Pro 的画布和预览像素相同，但格式参数仍独立；Band 10 前景等比缩小居中、背景重新铺满。样例使用生成的渐变 PNG，不是 Android 截图、用户实拍照片或手环验收：

![Band 9 Pro 源工程的实际 BIN 预览](<evidence/editor-0.9.9/adaptation-samples/band10/source.preview.png>)
![Band 10 适配副本的实际 BIN 预览](<evidence/editor-0.9.9/adaptation-samples/band10/adapted.preview.png>)

[包装校验工具](<../tool/package_maker_adaptation_samples.py>)检查候选哈希/字节数/目标声明、PNG 尺寸与 CRC、八数字来源、素材与工程/ZIP 一致性、几何样式及归档读回；[23 项工具回归](<../test/tool/package_maker_adaptation_samples_test.py>)使用明确标注的合成包装夹具。Python 不解析固件 BIN、PNG CRC 不等于完整像素解码；真实 BIN 与像素证据由上述 Dart 用例提供，均不代表固件兼容。

## 复现命令

项目根目录，现有 Flutter 3.47.9 / Dart 3.13.7、合法 wasm hook 缓存和本机 Python：

~~~powershell
$env:Path='D:/WatchfaceTools/mingit/cmd;'+$env:Path
$env:PUB_CACHE='D:/WatchfaceTools/pub-cache'
$env:NO_PROXY='127.0.0.1,localhost'
$env:no_proxy=$env:NO_PROXY
$env:MAKER_ADAPTATION_SAMPLE_DIR=$null
$flutter='D:/WatchfaceTools/flutter/bin/flutter.bat'
$dart='D:/WatchfaceTools/flutter/bin/cache/dart-sdk/bin/dart.exe'
$python='C:/Users/Administrator/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/python.exe'
$nonUi=Get-ChildItem test/features/maker -Filter '*_test.dart' |
  Where-Object { $_.Name -notin @('maker_ui_test.dart','maker_adaptation_ui_test.dart') } |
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
& $flutter test --no-pub --concurrency=1 --reporter=expanded @checks
& $flutter test --no-pub --concurrency=1 --reporter=expanded --total-shards=2 --shard-index=0 test/features/maker/maker_ui_test.dart
& $flutter test --no-pub --concurrency=1 --reporter=expanded --total-shards=2 --shard-index=1 test/features/maker/maker_ui_test.dart
& $flutter test --no-pub --concurrency=1 --reporter=expanded test/features/maker/maker_adaptation_ui_test.dart
& $dart analyze --fatal-infos lib/src/features/maker test/features/maker
& $dart format --output=none --set-exit-if-changed lib/src/features/maker test/features/maker
& $python -B -m unittest discover -s test/tool -p '*_test.py' -v
~~~

逐条确认退出码为 0。重新生成样例必须选未用过的新目录和归档，避免覆盖交付证据；新 ID/时间会使新一轮哈希不同：

~~~powershell
$samples='docs/evidence/editor-0.9.9/reproduced-samples'
$archive='docs/evidence/editor-0.9.9/reproduced-candidates.zip'
if ((Test-Path $samples) -or (Test-Path $archive)) { throw '请选择未使用的样例和归档路径' }
$env:MAKER_ADAPTATION_SAMPLE_DIR=Join-Path $PWD $samples
try {
  & $flutter test --no-pub --concurrency=1 --reporter=expanded test/features/maker/maker_project_adaptation_test.dart
  if ($LASTEXITCODE -ne 0) { throw '适配样例测试失败，停止归档' }
} finally { $env:MAKER_ADAPTATION_SAMPLE_DIR=$null }
& $python -B tool/package_maker_adaptation_samples.py $samples $archive
~~~

## 仍未完成与发布边界

- 候选只有 Band 8 Pro、9 Pro、10；Band 8 仍为逐位时间布局尚未完成的结构诊断，Band 9/11 仍禁用。六机型均为 deviceValidated=false，不因尺寸相同或适配副本而改变。
- 心率/天气、专业字体与图片数字表、AOD/动画/Lua/点击、社区/云同步、批量智能适配及完善迁移管理仍未完成；12 小时时间仍仅编辑/预览，候选拒绝。
- 原生文件选择器、系统分享、Android 字体回退、手机内存/帧率和新用户任务验收未完成。已有 UI 年份滑杆范围为 2000–2099，不宣称任意 API 年份在全部 UI 路径都已验收。
- 本地历史仍不是外部备份，素材总磁盘回收和断电故障注入未验收。没有对应固件安装、重启/切换/卸载或签名发布结果。
- 源码版本已递增，APK 仍待后续大批次与设备门槛完成后统一处理；本轮没有 Android build、安装或发布。
