# 0.9.6 六向画布对齐与候选验证记录

日期：2026-11-30。源码版本 **0.9.6+21**，沿用 Flutter。本批补齐组件框的六向画布对齐，接入现有历史与工程保存流程。APK 按既定安排延后；本批没有 Android 构建、安装或发布。

## 使用方法

选中一个未锁定的前景组件，在“样式”面板找到“对齐到画布（组件框）”。六个按钮为“贴左边、水平居中、贴右边、贴上边、垂直居中、贴下边”，360px 窄屏中会自动换行，并可在样式面板内滚动操作。

- 横向对齐只改变 X，纵向对齐只改变 Y；尺寸、小数精度、照片取景、透明度、文字样式、内容和图层顺序均保留。
- 这里对齐的是组件框。既有文字“左/中/右”选项仍控制框内文字排版；“置顶/置底”仍控制图层先后顺序。
- 每次有效对齐占一个撤销步骤，可重做、手动保存或自动保存。重复点击已到达的位置不产生新步骤，也不清除已有重做记录。
- 若尺寸滑块或画布拖动尚有临时状态，先提交这次拖动，再执行对齐。撤销先返回拖动后的未对齐状态，再撤销可返回拖动前，保存不会被旧拖动态覆盖。
- 背景和锁定组件不提供对齐入口；模型层同样拒绝这些操作。编辑器忙状态下按钮禁用。

## 几何与导出规则

横向位置分别为 0、(画布宽−组件宽)/2、画布宽−组件宽；纵向同理。使用原始浮点尺寸计算，不先取整，不为了贴边缩放组件，也不移动另一轴。

非有限坐标、宽高小于 0.01 或超过画布的框会报错。有限越界可通过对齐修复目标轴，但若未操作的另一轴仍越界，则拒绝并提示先修正位置与尺寸，不会悄悄夹紧另一轴。

编辑工程沿用最小 0.01 的精确布局规则；原生候选编译仍要求宽高至少 1，不能因为对齐而绕过尺寸、字形、素材、可见性或包预算检查。工程结构没有增加序列化字段，也没有更改旧组件类型名称。

候选沿用既有四边量化：先对左/上/右/下分别 round，再用两边之差计算整数资源尺寸。例如 Band 10 的 width=201.5、x=10.5 对应 201 像素资源，贴左后 x=0 对应 202 像素资源；逻辑宽度仍为 201.5。这一像素差来自边界量化，不能以移动前后图片资源哈希必须相同来判断尺寸是否被修改。

## 实现与测试入口

| 范围 | 代码与测试 |
|---|---|
| 六向枚举、单轴定位、保护和无操作语义 | [模型类型](../lib/src/features/maker/domain/maker_models.dart)、[工程操作](../lib/src/features/maker/domain/watchface_project.dart)、[模型回归](../test/features/maker/maker_alignment_test.dart) |
| 六个按钮、窄屏、撤销保存与临时拖动提交 | [编辑器](../lib/src/features/maker/presentation/maker_editor_page.dart)、[Widget 回归](../test/features/maker/maker_ui_test.dart) |
| 三目标实际 BIN、照片取景、静态框及动态锚点 | [候选对齐回归](../test/features/maker/maker_alignment_bin_test.dart)、[既有四边量化](../lib/src/features/maker/compiler/maker_project_scene_adapter.dart) |

本批新增 13 项测试：6 项模型、3 项真实 Widget 交互、3 项候选机型矩阵以及 1 项小于 1 的尺寸仍拒绝原生导出的检查。模型覆盖所有组件类型、已知及奇数尺寸自定义画布、有限越界修复、无效数值、保护、无操作历史和真实仓库/ZIP/JSON 往返。Widget 覆盖 360px 六按钮、单步撤销重做、保存、锁定/背景、超大框拒绝，以及未结束尺寸拖动后对齐和保存。

每个候选机型分别生成六个方向的实际 BIN，检查图片/文字资源的整数位置和尺寸、电量来源及锚点，并比较源场景与实际 BIN 解码预览的完整合成 RGBA。照片使用非默认取景，工程 JSON 内嵌原 PNG，导入后组件属性和图片字节均一致。这里是内部编译/检查/解码往返，不是独立第三方解析或固件验证；整屏像素相符也不等于逐个检查所有未显示数字帧和被遮挡资源。

## 本次实际执行结果

| 检查 | 最终结果 | 证据 |
|---|---|---|
| Maker 与安装隔离/资源 Flutter 回归 | **268 通过、4 跳过、0 失败**，最终运行 3 分 23 秒 | [完整日志](evidence/editor-0.9.6/full-tests.utf8.log) |
| Maker 源码与测试静态分析 | No issues found | [分析日志](evidence/editor-0.9.6/analyze-final.utf8.log) |
| 本批 6 个 Dart 文件格式 | 0 changed，检查通过 | [格式日志](evidence/editor-0.9.6/format-final.utf8.log) |
| Python 工具与版本身份回归 | **22 通过** | [工具日志](evidence/editor-0.9.6/python-tests-final.utf8.log) |

Flutter 范围为 Maker 测试目录及下方命令列出的 8 个安装隔离/资源文件，不是继承仓库的全部测试。4 项跳过为 1 项 Band9Pro 私有图片/帧样本、2 项历史 Studio 私有安装对照，以及 1 项未设置 MAKER_LAYOUT_EVIDENCE_DIR 的可选布局截图。本批没有重新生成旧 0.9.4 布局截图；360px 新功能通过 Widget 几何和交互断言验证，没有 Android 界面截图验收。

三目标共 18 份候选的字节数与 SHA-256 均与报告相符，预览和内嵌缩略图尺寸与对应目标一致。人工查看了 Band 10 贴左/贴右与 9 Pro 贴下的实际候选预览，框到达相应边界，文字和电量没有可见裁切；贴下样例有意让多个组件重叠，用来检查层序，不是成品表盘布局。

## 可复现样例

[三机型六向对齐样例 ZIP](evidence/editor-0.9.6/alignment-candidate-samples-0.9.6.zip)内含 18 组样例；每组有内嵌照片的可编辑工程 JSON、候选 BIN、实际解码预览、内嵌缩略图及报告，共 90 个文件，另附 1 份 [SHA-256 清单](evidence/editor-0.9.6/samples/manifest.json)。归档 91 个条目已解读并逐项校验；ZIP 为 1,789,717 字节，SHA-256 为 e4e10ff64a2b4ae020a92331b5dac0a31103a2db06715491f399474a38ccbe5f。

清单按 target/alignment 列出全部六方向及候选文件名。以下为贴右的可编辑工程入口；JSON 内含照片，导入无需另找素材。

| 目标 | 画布 | 贴右工程 |
|---|---|---|
| 8 Pro | 336×480 | [工程 JSON](evidence/editor-0.9.6/samples/band8pro/right/sample.project.json) |
| 9 Pro | 336×480 | [工程 JSON](evidence/editor-0.9.6/samples/band9pro/right/sample.project.json) |
| 10 | 212×520 | [工程 JSON](evidence/editor-0.9.6/samples/band10/right/sample.project.json) |

## 复现命令

在项目根目录使用已有固定 Flutter 3.47.9 / Dart 3.13.7 与 wasm hook 缓存执行，无需构建 APK。生成样例时建议使用新目录，随机候选 ID 会改变文件名和哈希。

~~~powershell
$env:Path='D:/WatchfaceTools/mingit/cmd;'+$env:Path
$env:PUB_CACHE='D:/WatchfaceTools/pub-cache'
$env:NO_PROXY='127.0.0.1,localhost'
$env:no_proxy='127.0.0.1,localhost'
$env:MAKER_ALIGNMENT_SAMPLE_DIR=Join-Path $PWD 'docs/evidence/editor-0.9.6/reproduced-samples'
& 'D:/WatchfaceTools/flutter/bin/flutter.bat' test --no-pub --concurrency=2 --reporter expanded test/features/maker/maker_alignment_bin_test.dart
$env:MAKER_ALIGNMENT_SAMPLE_DIR=$null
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

## 验证边界

本批补齐单选组件框相对画布的对齐，没有加入多选、组件间分布、吸附线、旋转或新的数据来源。候选目标仍仅 **8 Pro、9 Pro、10**；Band 8 仅结构诊断，Band 9/11 禁用，所有机型 deviceValidated=false。Android 原生文件选择器、真实软键盘、手机内存及手环固件行为仍待单独验收。上一批秒数与 HH:mm:ss 记录保留在 [0.9.5 文档](editor-0.9.5.md)。
