# 0.9.7：十套模板、模板预览与工程副本

源码版本：**0.9.7+22**；记录日期：2026-12-01。沿用 Flutter，不构建 APK。本轮完善模板起点与工程复用；整个产品的剩余工作见 [功能完成清单](maker-feature-status.md)。

## 使用方式

1. 在作品首页点“开始制作”，选择设备，再选择十套内置模板之一。选择页会按所选设备比例绘制模板的实际组件。
2. 照片与照片下方两个起点会引导选图。选图前显示排版和提示；它们不会在尚未选择照片时伪装成已有照片。
3. 进入编辑器后，模板组件沿用现有的拖动、精确布局、样式、图层、六向对齐和撤销重做。
4. 复制已有工程：在首页该作品的菜单选择“创建副本”。副本读取最新已保存内容，使用新工程 ID 和独立素材目录；复制结束后显示在作品列表中。
5. 打开副本继续修改。原件与副本各自保存，删除其中一份不会删除另一份的素材。工程 JSON/ZIP 可以继续导出、导入和重新打开。

十套模板分别为空白、简约、运动、照片、照片下方、含秒时钟、信息面板、左对齐排版、大日期和小字留白。原先四个模板保留，新模板使用已经实现的组件和格式；不引入新的 schema 字段，也没有把心率或天气填成假数据组件。

## 本轮实现

| 范围 | 行为与边界 | 入口 |
|---|---|---|
| 模板目录与工程生成 | 十套可编辑排版，适配六个现有画布；含秒格式使用 HH:mm:ss | [模型类型](../lib/src/features/maker/domain/maker_models.dart)、[工程工厂](../lib/src/features/maker/domain/watchface_project.dart) |
| 模板实际预览 | 重用 MakerCanvas，选择设备或模板后更新当前预览；照片起点说明待选图状态 | [作品首页](../lib/src/features/maker/presentation/maker_home_page.dart) |
| 工程副本 | 整个操作置于已有仓库串行队列中；校验并复制每份素材，再保存新工程；失败清理新目录，保留源工程 | [工程仓库](../lib/src/features/maker/data/maker_project_repository.dart) |
| 长名称 | 追加“ 副本”时按 Unicode 完整字符保留前缀，使名称不超过原生元数据的 60 个 UTF-8 字节；不修改源名称 | [副本回归](../test/features/maker/maker_project_duplicate_test.dart) |
| 首页异步操作 | 打开、创建、导入、复制、删除期间互斥；打开作品的锁保持到编辑器退出并刷新列表；失败/缺失/取消后释放 | [首页交互回归](../test/features/maker/maker_ui_test.dart) |

副本保留组件 ID、样式、锁定/隐藏、层序、取景、素材记录和原始创建时间；新工程 ID、名称与更新时间独立。这里复制的是已保存工程，编辑器内尚未保存的修改须先保存。复制不执行跨机型布局转换。

## 回归覆盖

本批新增 28 项测试：4 项模板、7 项 Widget 交互和 17 项工程副本测试。模板测试包含三个候选机型各十套排版的内部编译/检查/解码矩阵；一个测试可以覆盖多个样例，不把 30 份样例额外计作 30 项测试。

- 模板：六画布的 schema-2 往返、组件框边界和文字/数字容纳；三候选机型的真实工程保存、ZIP/JSON、动态来源顺序及完整解码预览 RGBA。
- 首页：360px 模板选择与预览、创建/复制、错误重试、慢加载的重复点击、旧回调互斥、缺失工程恢复、删除确认取消与待写盘保护。
- 副本：跨仓库实例读取最新磁盘内容、完整字段与素材、原件/副本修改和删除隔离、ZIP/内嵌 JSON 往返、缺失/损坏素材后的失败清理、八次并发复制，以及七组中文/ASCII/emoji 名称边界。
- 实际副本候选：名称从生成 BIN 再检查并与报告比对；照片原件删除后，重新读取副本素材生成候选，当前预览与内嵌缩略图逐字节等于原件生成的 PNG。

以上均为本仓库内部的编译、严格检查和解码往返，不是独立第三方解析或设备固件验收。相同的整屏像素不代表已经逐项验证所有被遮挡资源和未显示的数字帧。

## 最终验证结果

最终聚焦 Flutter 回归 **296 项通过、4 项跳过、0 项失败**：

| 检查 | 结果 | 最终日志 |
|---|---|---|
| Maker 非 UI 与八个安装隔离/资源文件 | 245 通过、3 跳过 | [非 UI 日志](evidence/editor-0.9.7/non-ui-tests-final.utf8.log) |
| UI 分片 0 | 25 通过、1 跳过 | [UI 0 日志](evidence/editor-0.9.7/ui-shard-0-final.utf8.log) |
| UI 分片 1 | 26 通过、0 跳过 | [UI 1 日志](evidence/editor-0.9.7/ui-shard-1-final.utf8.log) |
| Maker 源码与测试静态分析（含 info） | 无诊断 | [分析日志](evidence/editor-0.9.7/analyze-final.utf8.log) |
| 七个变更 Dart 文件格式检查 | 0 个文件需要修改 | [格式日志](evidence/editor-0.9.7/format-final.utf8.log) |
| Python 工具测试 | 22 通过 | [工具日志](evidence/editor-0.9.7/python-tests-final.utf8.log) |

三项非 UI 跳过沿用缺失的私有样本，另一项为未设置输出目录时跳过的可选 Widget 截图。此前单个 UI 进程曾因测试 VM 内存不足中断；最终使用两个独立进程串行完成全部 UI，以表中最终日志计数。本机结果仍不构成 Android 手机性能或原生文件选择器验收。

## 可重开样例

[三机型十模板样例 ZIP](evidence/editor-0.9.7/template-candidate-samples-0.9.7.zip)包含 30 组样例；每组有可编辑工程 JSON、候选 BIN、实际解码预览 PNG、文件内缩略图和报告，共 150 个文件，另附一份 [SHA-256 清单](evidence/editor-0.9.7/samples/manifest.json)。照片样例的工程 JSON 内嵌渐变 PNG 素材，不依赖外部路径。

归档共 151 个条目，已检查 CRC、候选大小/哈希、预览尺寸、工程素材和归档内文件哈希。ZIP 大小 1,994,067 字节，SHA-256：f1cba6943eb6542d22c27da3ec7ccb8b5d58161762e60743a68e6cec864bf833。

| 示例 | 可编辑工程 |
|---|---|
| 8 Pro 含秒时钟 | [工程 JSON](evidence/editor-0.9.7/samples/band8pro/secondsClock/sample.project.json) |
| 9 Pro 照片下方 | [工程 JSON](evidence/editor-0.9.7/samples/band9pro/photoBottom/sample.project.json) |
| Band 10 信息面板 | [工程 JSON](evidence/editor-0.9.7/samples/band10/dashboard/sample.project.json) |

人工查看了 9 Pro 照片下方、9 Pro 含秒时钟和 Band 10 信息面板的实际候选预览，未见明显裁切。这里的照片为可复现渐变素材，不是手机照片/Android 屏幕验收。

## 复现命令

在项目根目录使用固定 Flutter 3.47.9 / Dart 3.13.7 和已有 wasm hook 缓存。完整 Flutter 范围为 Maker 目录及下列八个安装隔离/资源文件；不是继承仓库的全部测试。UI 分成两个独立进程串行执行，降低本机测试虚拟机的峰值内存。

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

重新生成样例请使用未用过的新目录；随机候选 ID 会改变文件名和哈希。以下命令运行模板矩阵并调用 [归档校验工具](../tool/package_maker_template_samples.py)，不会覆盖本轮已交付归档。

~~~powershell
$env:MAKER_TEMPLATE_SAMPLE_DIR=Join-Path $PWD 'docs/evidence/editor-0.9.7/reproduced-samples'
& 'D:/WatchfaceTools/flutter/bin/flutter.bat' test --no-pub --concurrency=1 --reporter expanded test/features/maker/maker_templates_test.dart
$env:MAKER_TEMPLATE_SAMPLE_DIR=$null
python -B tool/package_maker_template_samples.py docs/evidence/editor-0.9.7/reproduced-samples docs/evidence/editor-0.9.7/reproduced-template-samples.zip
~~~

## 保留的发布边界

候选仍只开放 8 Pro、9 Pro、10；Band 8 仅结构诊断，Band 9/11 禁用，六机型 deviceValidated 均为 false。本轮没有增加设备资格、心率、天气、12 小时候选、AOD、动画、Lua 或安装入口。下一步及首发缺口见 [功能完成清单](maker-feature-status.md)。APK、原生文件选择器、手机性能、签名和对应固件验证继续单独验收。
