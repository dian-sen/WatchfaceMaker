# 0.9.5 秒数编辑与候选验证记录

日期：2026-11-30。源码版本 **0.9.5+20**，沿用 Flutter。本批增加独立秒数组件、24 小时含秒时间，以及编辑预览和候选 BIN 预览中的秒值调整。APK 继续延后，没有 Android 构建、安装或发布。

## 使用方法

- 在“添加”中选择“秒数”，得到两位、补零的秒组件，显示范围为 00–59。位置、尺寸、颜色、字号、对齐、图层、复制、撤销/重做和保存沿用现有编辑流程。
- 选中时间组件，在“样式”中选择“24小时含秒”，格式为 HH:mm:ss。原来的 HH:mm 工程仍按两组动态数字处理；含秒格式使用小时、分钟、秒三个动态数字控件和两个冒号资源。
- 点“预览”进入模拟预览，可拖动“秒数”滑块。该值为模拟输入，不读取手环或手机健康信息，也不是自动走时。
- 在已开放目标上生成候选 BIN 后，结果页同样提供 0–59 秒滑块。只重绘实际 BIN 解码场景的当前预览 PNG；已生成的 BIN、文件内缩略图和报告保持生成时的值及哈希。
- 秒数组件保存为类型 seconds，时间格式保存为 HH:mm:ss。工程 JSON、带素材工程包及复制/撤销均保留这些信息；没有更改旧工程的类型名称或既有时间默认值。

12 小时格式仍只支持工程编辑和预览，候选编译明确拒绝；本批未增加 AM/PM、心率、天气、AOD、动画或点击动作。

## 数据与资源约束

新增原生来源名 second，沿用参考实现的代码 1811，输出字节顺序为 18 11；数字位数固定为 2，前导零开启，模拟值必须在 0–59，不能带电量/步数专用的单位图片。独立秒和 HH:mm:ss 中的秒都使用十张数字资源，随模拟输入更新，不是静态的“00”文字。

时间、独立秒的数字单元和分隔符由共享文本度量计算。诊断、自动修正、画布、PNG 与候选适配共用这些度量，并继续检查浮点框、量化后资源边界、最小字号与包预算。无效秒值在光栅化和解码渲染前拒绝。

来源核对：MIT 参考 [band10-toolkit 的 core/dataSources.ts 第 19 行](https://github.com/utsabfdahal/band10-toolkit/blob/015545f7cacfe8904812da438b950933e3937b9a/core/dataSources.ts#L19)，固定提交 015545f7cacfe8904812da438b950933e3937b9a，文件 blob SHA b59809f651e72ec14bd400cca7f049a863ec01e2，列出 second、1811、0–59 并标为 reverse-engineered。本轮只读复核通过 GitHub API 读取该固定文件（HTTP 200），没有运行参考 GUI。它不是小米官方格式保证；本批实际 BIN 回归属于本项目编译/检查/解码链的内部验证。历史七来源的独立参考解析结果见[历史动态证据](dynamic-evidence.md)，没有 1811，不能当作本次秒来源已经独立解析或真机验证。全部型号仍为 deviceValidated=false。

## 实现与回归入口

| 范围 | 代码和测试 |
|---|---|
| 秒组件类型、显示、工程往返、复制与历史 | [领域模型](../lib/src/features/maker/domain/maker_models.dart)、[秒数回归](../test/features/maker/maker_seconds_test.dart) |
| HH:mm:ss 与独立秒资源适配 | [共享度量](../lib/src/features/maker/presentation/maker_text_metrics.dart)、[场景适配](../lib/src/features/maker/compiler/maker_project_scene_adapter.dart)、[诊断回归](../test/features/maker/maker_diagnostics_test.dart) |
| 模拟输入、数据保留与异步画布 | [模拟数据](../lib/src/features/maker/presentation/maker_preview_data.dart)、[控件](../lib/src/features/maker/presentation/maker_preview_controls.dart)、[画布](../lib/src/features/maker/presentation/maker_canvas.dart) |
| 添加、格式选择、候选结果页 | [编辑器](../lib/src/features/maker/presentation/maker_editor_page.dart)、[候选预览](../lib/src/features/maker/presentation/maker_bin_export_page.dart)、[真实 Widget 交互](../test/features/maker/maker_ui_test.dart) |
| 来源白名单、实际字节与严格回读 | [原生输入](../lib/src/features/maker/compiler/native_scene_input.dart)、[目标配置](../lib/src/features/maker/compiler/maker_bin_target.dart)、[编译回归](../test/features/maker/maker_bin_compiler_test.dart) |

秒数回归覆盖 00、08、09、58、59、-1/60 拒绝、真实临时仓库存取、ZIP/JSON 导入、复制和撤销。三个开放目标分别检查实际 BIN 中的 18 11 字节、两位补零标志、两个秒控件、严格回读及五个模拟状态的完整 RGBA 像素。Widget 回归覆盖添加/格式/复制/历史/保存、模拟秒值保留、快速改值后画布使用最新请求、八个候选滑块及 360px 滚动布局。

## 本次实际执行结果

| 检查 | 最终结果 | 证据 |
|---|---|---|
| Maker 与安装隔离/资源 Flutter 回归 | **255 通过、4 跳过、0 失败**，最终运行 2 分 11 秒 | [完整日志](evidence/editor-0.9.5/full-tests.utf8.log) |
| Maker 源码与测试静态分析 | No issues found | [分析日志](evidence/editor-0.9.5/analyze-final.utf8.log) |
| 本批 16 个 Dart 文件格式 | 0 changed，检查通过 | [格式日志](evidence/editor-0.9.5/format-final.utf8.log) |
| Python 工具与版本身份回归 | **22 通过** | [工具日志](evidence/editor-0.9.5/python-tests-final.utf8.log) |

Flutter 范围为 Maker 测试目录与下方命令列出的 8 个安装隔离/资源测试文件，不是继承仓库的全部测试。4 项跳过分别为：1 项 Band9Pro 私有图片/帧样本未配置、2 项历史 Studio 私有安装对照未配置，以及 1 项未设置 MAKER_LAYOUT_EVIDENCE_DIR 的可选布局截图；该截图用例未在本批重新生成 0.9.4 证据。

三机型样例的 BIN 字节数和 SHA-256 均与报告相符；每个目标的 5 个秒值预览哈希互不相同，08 预览与生成时预览相同。人工查看了 8 Pro、9 Pro 的生成预览及 10 的 00/59 预览，数字和冒号没有可见裁切。这些检查覆盖候选解码生成的 PNG；Android 设备界面仍在下述验证边界内。

## 可复现样例与命令

样例由[秒数回归](../test/features/maker/maker_seconds_test.dart)生成，每个目标分别保留可编辑工程、候选 BIN、生成时预览、文件内缩略图、报告及 00/08/09/58/59 预览。生成时模拟秒为 08，切换其他预览不会改变候选哈希或内嵌缩略图。样例均为研究候选，不能据此宣称固件兼容。

交付的[三机型样例 ZIP](evidence/editor-0.9.5/seconds-candidate-samples-0.9.5.zip)包含 30 个样例文件和 1 份 [SHA-256 清单](evidence/editor-0.9.5/samples/manifest.json)。归档已解读并逐项核对哈希，31 个条目完整；归档本身 SHA-256 为 1a50667c81af943eedfbb0c817fdc6e5d12fcb41e2374c276c129f782c505b64。

| 目标 | 可编辑工程 | 候选报告 | BIN 字节数 |
|---|---|---|---|
| 8 Pro | [工程 JSON](evidence/editor-0.9.5/samples/band8pro/sample.project.json) | [报告](evidence/editor-0.9.5/samples/band8pro/212954840.band8pro.candidate.bin.report.json) | 315313 |
| 9 Pro | [工程 JSON](evidence/editor-0.9.5/samples/band9pro/sample.project.json) | [报告](evidence/editor-0.9.5/samples/band9pro/485229572.band9pro.candidate.bin.report.json) | 315313 |
| 10 | [工程 JSON](evidence/editor-0.9.5/samples/band10/sample.project.json) | [报告](evidence/editor-0.9.5/samples/band10/183628806.band10.candidate.bin.report.json) | 453711 |

在项目根目录使用现有固定 SDK 与官方 wasm hook 缓存运行；无需构建 APK：

~~~powershell
$env:Path='D:/WatchfaceTools/mingit/cmd;'+$env:Path
$env:PUB_CACHE='D:/WatchfaceTools/pub-cache'
$env:NO_PROXY='127.0.0.1,localhost'
$env:no_proxy='127.0.0.1,localhost'
$env:MAKER_SECONDS_SAMPLE_DIR=Join-Path $PWD 'docs/evidence/editor-0.9.5/samples'
& 'D:/WatchfaceTools/flutter/bin/cache/dart-sdk/bin/dart.exe' analyze lib/src/features/maker test/features/maker
$checks=@(
  'test/features/maker'
  'test/device/core/watchface_install_payload_test.dart'
  'test/device/xiaomi/xiaomi_watchface_install_system_test.dart'
  'test/device/xiaomi/xiaomi_mass_install_safety_test.dart'
  'test/device/xiaomi/xiaomi_spp_mass_install_safety_test.dart'
  'test/device/xiaomi/xiaomi_mass_packet_test.dart'
  'test/features/resources/services/research_watchface_install_guard_test.dart'
  'test/features/resources/services/watchface_queue_target_test.dart'
  'test/features/resources/services/resource_payload_analyzer_test.dart'
)
& 'D:/WatchfaceTools/flutter/bin/flutter.bat' test --no-pub --concurrency=2 --reporter expanded @checks
& 'C:/Users/Administrator/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/python.exe' -B -m unittest discover -s test/tool -p '*_test.py' -v
~~~

重复生成会采用新的候选 ID；比较内容时以本次报告和 SHA-256 为准。复现时可将 MAKER_SECONDS_SAMPLE_DIR 指向新的目录以保留旧样例。

## 验证边界

候选目标仍仅 **8 Pro、9 Pro、10**；Band 8 仅结构诊断，Band 9/11 禁用。秒来源的加入不扩大设备资格，不绕过安装隔离。Widget/像素回归不代表 Android 原生文件选择器、手机内存、真实软键盘或手环固件验收。历史 0.9.4 的结果和布局截图保留在[上一批记录](editor-0.9.4.md)。
