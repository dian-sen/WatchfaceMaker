# 0.9.4 编辑功能与验证记录

日期：2026-11-30。源码版本为 **0.9.4+19**，沿用 Flutter；本次增加组件复制、图层置顶/置底、精确位置与尺寸输入。APK 继续留到后续大版本集中验收，没有新增 APK、安装或发布。

## 使用方法

- **复制组件**：选中可编辑前景组件，在“样式”或“图层”中点“复制组件”。副本自动选中并进入样式面板，位于源组件正上方；位置向右、向下各偏移 8 像素，接近边缘时限制在画布内。类型、文字/格式、样式、可见性及照片取景参数保留，生成新的组件 ID。照片副本引用原有素材，不重复写入原图；之后修改副本取景或布局不改变原组件。
- **置顶/置底**：在“图层”中选组件，可点“上移一层”“下移一层”“置顶”“置底”。这里的顶/底只包含前景组件，背景始终保留在其下；已有锁定或隐藏的相邻层仍保留相互顺序。到达边界后对应按钮禁用。
- **精确位置与尺寸**：在“样式”中点“精确位置与尺寸”，输入 X、Y、宽度、高度，单位为画布像素，支持小数。X/Y 不小于 0，宽高至少 0.01，整个矩形必须位于当前设备画布内。空值、非数字、NaN/Infinity、负位置、过小尺寸和越界会显示错误，弹窗保留输入供修改。
- **撤销与保存**：每次复制、实际层级调整、有效布局提交均作为一次编辑进入原有撤销/重做和自动保存流程。取消或错误输入不改变工程；提交相同布局不会新增历史。手动保存、可编辑 JSON 和带素材工程包继续沿用既有仓库流程。

背景不提供这些前景操作；锁定组件需先解锁，忙碌时按钮不可用。工程组件上限仍为 128（含背景），达到上限后不能继续复制。精确布局不绕过导出诊断：极小框、文字放不下或实际越界等仍由既有光栅化/编译检查拒绝。

## 实现与回归入口

| 范围 | 代码与回归 |
|---|---|
| 不可变组件复制、稳定前景顺序与边界保护 | [工程模型](../lib/src/features/maker/domain/watchface_project.dart)、[图层模型测试](../test/features/maker/maker_layer_operations_test.dart) |
| 小数输入、验证、取消与弹窗生命周期 | [布局弹窗](../lib/src/features/maker/presentation/maker_layout_dialog.dart)、[编辑器交互测试](../test/features/maker/maker_ui_test.dart) |
| 按钮状态、自动选择、历史与保存接入 | [编辑器](../lib/src/features/maker/presentation/maker_editor_page.dart)、[交互测试](../test/features/maker/maker_ui_test.dart) |
| 编译前的浮点框与像素几何 | [场景适配](../lib/src/features/maker/compiler/maker_project_scene_adapter.dart)、[几何回归](../test/features/maker/maker_scene_geometry_test.dart) |
| 工程与候选的设备资格 | [机型矩阵](android-maker-implementation.md#3-兼容矩阵参考声明与本轮实测分开) |

模型回归包含重复 layer 值、所有已配置画布贴边复制、背景/锁定/数量/ID 保护、单步撤销和真实临时仓库的保存、重开、ZIP/内嵌 JSON 往返。交互回归覆盖 360 像素宽屏幕、键盘占位、取消与错误输入、小数布局提交、真实 PNG 照片副本、独立编辑、撤销重做和保存。

## 本次实际执行结果

2026-11-30 在本机执行，全部命令退出码为 0：

| 检查 | 结果 | 范围与限制 |
|---|---|---|
| Flutter Maker 与安装隔离回归 | **246 通过、3 跳过、0 失败** | Maker 全目录及下方八个安装/资源测试文件；不是继承仓库全部测试 |
| 三项跳过 | 未配置私有样本 | 一项 Band9Pro 图片/帧哈希样本，两项 Studio 历史安装对照；没有把跳过计为通过 |
| 新增交互与模型/渲染覆盖 | 16 项包含在 246 项内 | 复制/排序模型 6 项，三候选目标渲染 6 项，编辑交互 3 项，本次启用的可选截图 1 项 |
| Maker 静态分析 | **No issues found** | 生产代码与 Maker 测试两个目录，29.3 秒；不代表整个继承仓库分析 |
| Dart 格式 | 6 个变更 Dart 文件、0 个变化 | 工程模型、编辑页面、布局弹窗与三个相关测试文件 |
| Python 工具回归 | **22 通过** | N67 审计 5、原生时钟审计 4、ABI 工具 3、Maker 身份 5、签名工具 5；全部使用单元测试输入，没有检验新 APK |

完整 Flutter 日志末行为 ` 03:15 +246 ~3: All tests passed! `。相较上一轮 230 项通过，本次增加的 16 项已包含在总数内，不与单独跑过的 39 项 UI 或 6 项渲染结果重复累计。

## 验证范围与设备边界

验证使用固定 Flutter 3.47.9 / Dart 3.13.7，本机 SDK 和已恢复的 wasm 原生 hook 缓存沿用 [上一轮验证记录](editor-verification-2026-11-30.md)。没有清理缓存、改锁文件或引入闭源编译器。

候选分支仍为 **8 Pro、9 Pro、10**；Band 8 仅结构诊断，Band 9/11 禁用。本轮没有增加秒、心率、12 小时原生时间、任意数据源、AOD、动画和点击动作。12 小时时间仍仅工程编辑/预览；全部型号仍为 deviceValidated=false。Widget 和像素回归不能替代 Android 原生文件选择器或具体固件验收。

上一轮 0.9.3+18 的 230 项通过和三机型样例保留在 [历史验证记录](editor-verification-2026-11-30.md)，与本页本次执行结果分开计数。

## 复现命令与证据

在项目根目录使用固定 SDK 运行。保留官方 wasm hook 缓存，并绕过本地 loopback 代理；无需执行 APK 构建。

~~~powershell
$env:Path='D:/WatchfaceTools/mingit/cmd;'+$env:Path
$env:PUB_CACHE='D:/WatchfaceTools/pub-cache'
$env:NO_PROXY='127.0.0.1,localhost'
$env:no_proxy='127.0.0.1,localhost'
$env:MAKER_LAYOUT_EVIDENCE_DIR=Join-Path $PWD 'docs/evidence/editor-0.9.4/screenshots'
& 'D:/WatchfaceTools/flutter/bin/flutter.bat' analyze --no-pub lib/src/features/maker test/features/maker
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

图层/BIN 回归为三个已开放目标各两项，逐阶段比较编辑 PNG、光栅预览与实际 BIN 回读的全部 RGBA 像素，并检查资源位置、尺寸和顺序；隐藏层保留检查单独进行，不绕过候选导出诊断。截图来自实际 Widget 的 RenderRepaintBoundary；键盘测试施加 280px viewInsets，不代表已经操作 Android 原生软键盘。

- [完整 Flutter 回归日志](evidence/editor-0.9.4/full-tests.utf8.log)
- [静态分析日志](evidence/editor-0.9.4/analysis-final.utf8.log)
- [Python 工具回归日志](evidence/editor-0.9.4/python-tests-final.utf8.log)
- [三机型图层与布局的 BIN 回读回归](../test/features/maker/maker_layer_rendering_test.dart)

## 窄屏布局证据

本次设置 MAKER_LAYOUT_EVIDENCE_DIR 后，截图用例实际执行并写出以下两张 360×900 PNG。已检查层级按钮区域和弹窗在 280px 键盘安全占位下的可见布局；字段内容、按钮状态与提交/取消行为由交互断言验证。

- [图层操作区域](evidence/editor-0.9.4/screenshots/maker-layer-actions-360px.png)
- [带键盘安全占位的精确布局弹窗](evidence/editor-0.9.4/screenshots/maker-layout-dialog-keyboard-insets-360px.png)

Widget 测试使用默认占位字体，文字和图标在截图中可能显示为方框；这些图片只用作布局证据，不代表 Android 字体显示或真机视觉验收。实际软键盘、文件选择器与设备固件仍须在后续大版本验收。


