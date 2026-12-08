# Watchface Maker

当前源码 **0.9.16+31**：增加电量/步数的单张图片单位，与既有数字图片表、原素材保存和共享数字绘制贯通；保留静态文字四向旋转、数字显示选项、不透明度和统一样式滑杆事务。本轮完整聚焦回归、单位图片候选与验证见 [0.9.16 记录](<docs/editor-0.9.16.md>)；与 EasyFace、Mi Create、米坛工具的逐项状态及差异见 [功能对照矩阵](<docs/maker-reference-feature-matrix.md>)。产品尚未全部完成，见 [功能清单](<docs/maker-feature-status.md>)；APK 与真机验收延后。

基于 [Watchface Studio / XiaomiWatchfaceInstaller](https://github.com/dian-sen/XiaomiWatchfaceInstaller) `9e7b9c6` 的独立 Flutter 表盘制作项目，继承 OronBox 及其他上游贡献与许可。以照片/模板编辑为主线，提供小米手环 8、8 Pro、9、9 Pro、10、11 六个独立画布，按型号区分候选 BIN 能力与真机验证状态。

## 与 Watchface Studio 共存

| 项目 | Watchface Studio | Watchface Maker |
|---|---|---|
| 仓库 | dian-sen/XiaomiWatchfaceInstaller | dian-sen/WatchfaceMaker |
| Android 包名 | dev.xiaom.watchfaceinstaller | dev.xiaom.watchfacemaker |
| 应用名称 | Watchface Studio | Watchface Maker |
| 最近测试 APK | 原项目独立维护 | 0.9.1+16；当前源码尚未重新打包 |
| 数据 | 原项目私有目录 | 新包私有目录，作品位于 support/projects |
| 构建 | 原项目签名发布链 | 独立验证工作流与明确标注的 debug 测试 APK |

两个应用可同时安装；此项目不修改原仓库，不自动迁移账号/密钥、不读取原 App 私有作品。源代码 namespace 保留 org.zxor.oronbox 以沿用原生类，安装身份由独立 applicationId 决定。系统 Provider authority 使用 applicationId。新私有链接使用 watchfacemaker scheme；原 OronBox verified web link 过滤器不注册。

## 首轮制作流程

选设备 → 选模板/照片 → 编辑 → 预览 → 保存/导出。编辑器提供背景、添加、样式、图层四个入口，保留选图/换图、拖动缩放取景、可修复诊断、模拟数据、工程保存和安全工程包导入导出。“我的作品”可从最新已保存内容另存目标机型的适配副本，原工程和素材保留。

| 机型 | 画布 | 当前候选 BIN 状态 |
|---|---:|---|
| 小米手环 8 | 192×490 | 仅结构诊断；候选导出禁用，尚缺逐位时间组件布局 |
| 小米手环 8 Pro | 336×480 | 已实现并启用；未真机验证 |
| 小米手环 9 | 192×490 | 禁用；N66 高色数 `sign=6` 编码尚无经可信样本验证的实现 |
| 小米手环 9 Pro | 336×480 | 已实现并启用；未真机验证 |
| 小米手环 10 | 212×520 | 已实现并启用；未真机验证 |
| 小米手环 11 | 212×520 | 禁用；公开 Lua 容器参考不足以确认当前原生静态控件子集兼容 |

8 Pro、9 Pro、10 三个型号可通过“候选 BIN · 生成并预览”进入导出流程；还需工程能力检查通过。当前子集包含背景、图片、光栅化文字，以及时间（含 HH:mm:ss）、独立秒、日期、电量、步数动态数字；不含 AOD、Lua、动画和应用跳转。手环8仅保留 `0x701` 结构序列化/识别，作者文档要求时间逐位使用独立数字组件及图片列表，当前共享的两位数字布局不能据此启用。3.5 MiB 编码包与 8 MiB 解码/光栅预算是软件限制，不是设备容量结论。

`MakerBinExportService.build` 已接入资格检查、光栅化、候选编译与严格检查。结果页用 `MakerBinInspection.decodedScene` 从实际 BIN 重建预览，可调小时、分钟、秒、年、月、日、电量、步数八个模拟值；滑杆只重绘当前 PNG，不改变已生成 BIN、内嵌缩略图、报告或 BIN 哈希。页面分别提供保存候选 BIN、当前预览 PNG、校验报告和文件内缩略图，并展示/记录 BIN 的 SHA-256。接口与流程详见 [Android 制作实施与参考研究](docs/android-maker-implementation.md)。 照片、文字与动态组件的细项对照和本轮修复见[编辑器对照与修复](docs/editor-comparison-and-repairs.md)。

**六个型号均尚未做本轮真机验证。** `.candidate.bin` 与既有 `.experimental.face` 均为研究产物，工程包和 PNG 也不能安装。安装策略对严格识别的候选执行内容检查，包括改名、9/12位ID替换和本仓库支持的根目录 MWZ 封装；保存/预览不会隐式安装，旧有工作台和第三方安装规则保留。

上一轮 0.9.3+18 的 Flutter 回归 **230 项通过、3 项因缺少私有样本跳过、0 项失败**（制作/安装隔离非 UI 194 项，编辑与导出交互 36 项）；覆盖实际 BIN 回读、像素往返、照片缩放与缓存预算、错误输入和模拟安装传输。源码/测试静态分析无诊断，13 个变更文件格式检查及 7 项 Python 工具测试通过。环境恢复、完整执行范围和三机型可重开样例见[本轮验证记录](docs/editor-verification-2026-11-30.md)。历史61/75项记录仍保留于[基础功能记录](docs/basic-editor-progress.md)、[编译子集](docs/basic-export-subset.md)和[独立验证证据](docs/dynamic-evidence.md)，不计入本轮数量。原始[迭代计划](docs/maker-iteration-plan.md)与[产品计划](docs/watchface-maker-product-plan.md)继续保留。

0.9.4+19 批次增加组件复制、图层置顶/置底和支持小数的精确位置与尺寸输入，接入既有撤销、重做与保存流程。完整聚焦回归 **246 项通过、3 项缺少私有样本跳过、0 项失败**，Maker 静态分析无诊断，22 项 Python 工具测试通过。操作说明、复现命令和窄屏布局证据（Widget 占位字体）见 [0.9.4 编辑功能与验证记录](docs/editor-0.9.4.md)。

0.9.5+20 批次增加独立秒数组件、HH:mm:ss 和编辑/候选预览的秒值滑块；秒来源使用两位补零的动态数字资源，接入已有复制、历史、工程保存和实际 BIN 解码预览。本批聚焦 Flutter 回归 **255 项通过、4 项跳过、0 项失败**，Maker 分析无诊断，Python 工具 22 项通过；跳过原因包含 3 项私有样本和 1 项可选截图。操作、验证结果和三机型可重开样例见 [0.9.5 秒数记录](docs/editor-0.9.5.md)。

0.9.6+21 批次补齐组件框的六向画布对齐：贴左/水平居中/贴右、贴上/垂直居中/贴下。只改变目标轴，保留小数尺寸、取景、样式和层序；支持无操作历史、撤销重做与保存，并处理未结束拖动的提交。聚焦 Flutter 回归 **268 项通过、4 项跳过、0 项失败**，Maker 分析无诊断，Python 工具 22 项通过。操作、准确范围和三机型 18 组可重开样例见 [0.9.6 对齐记录](docs/editor-0.9.6.md)。

0.9.7+22 批次增加十套模板及按设备比例绘制的实际预览，支持读取最新已保存工程、复制独立素材并创建工程副本；首页打开、创建、导入、复制、删除期间互斥，失败与取消后可重试。聚焦 Flutter 回归 **296 项通过、4 项跳过、0 项失败**，Maker 分析无诊断，七个 Dart 文件格式检查与 22 项 Python 工具测试通过。操作、准确范围及三机型 30 组可重开样例见 [0.9.7 模板与副本记录](docs/editor-0.9.7.md)。产品整体仍有待完成功能，见 [当前功能完成清单](docs/maker-feature-status.md)。

上一轮 **0.9.8+23** 增加最近三个已保存版本的本地恢复历史：首页查看并确认恢复，恢复前的版本仍可再次找回；仅更新时间不占用新位置。当前工程与历史快照原子提交，兼容旧工程与备用文件，损坏历史独立过滤；本地历史不进入导出或独立副本。实际测试范围、结果、限制与三机型九组恢复对照样例见 [0.9.8 恢复记录](docs/editor-0.9.8.md)。产品整体仍未全部完成，剩余工作见 [功能完成清单](docs/maker-feature-status.md)。

0.9.9+24 批次增加“适配到其他机型”：前景等比居中、背景铺满；新 ID 和独立素材，预览过期时拒绝复制。候选资格仍仅 8 Pro/9 Pro/10，六机型均未真机验证。完整聚焦 Flutter **456 项通过、4 项跳过、0 项失败**，Python **45 项通过**，Maker 分析无诊断、74 个 Dart 文件格式检查无变化。操作、明确范围与三个源/副本候选对照包见 [0.9.9 记录](<docs/editor-0.9.9.md>)。这不是产品全部完成或固件发布验收。

0.9.10+25 增加拖动中心参考线与轻吸附，修复拖动中断、图层操作、撤销重做和自动保存衔接；参考线仅存在编辑 overlay，不进入 PNG 或候选 BIN。聚焦 Flutter **496 项通过、4 项跳过、0 项失败**，Python **45 项通过**，Maker 分析无诊断、76 个 Dart 文件格式检查无变化。范围、复现命令、桌面截图与完整限制见 [0.9.10 记录](<docs/editor-0.9.10.md>) 和 [验证证据索引](<docs/evidence/editor-0.9.10/README.md>)。这仍不是 APK、真机或固件验收。

0.9.11+26 增加静态单行文字字距（0–64 像素、0.5 步进），贯通工程保存、编辑预览、PNG 与候选 BIN，并修复字距事务、自动保存与画布连续拖动的交互衔接。聚焦 Flutter **536 项通过、4 项跳过、0 项失败**，Python **45 项通过**，Maker 分析无诊断、78 个 Dart 文件格式检查无变化。三机型零字距/非零字距样例共 58 项文件、6 个候选 BIN；完整回归、独立 TextPainter 对照和限制见 [0.9.11 记录](<docs/editor-0.9.11.md>)、[验证证据索引](<docs/evidence/editor-0.9.11/README.md>) 和 [机器摘要](<docs/evidence/editor-0.9.11/verification-summary.json>)。仍未构建 APK、安装或验证真机。

0.9.12+27 增加五种动态数字组件的整数间距，保留来源位数预算并处理奇数宽单源居中的组件边界。聚焦 Flutter **578 项通过、4 项跳过、0 项失败**（含本轮 26 项模型/仓库/像素/BIN 和 16 项交互测试），Python **45 项通过**，Maker 分析无诊断、80 个 Dart 文件格式检查无变化。三个机型零间距/非零间距对照共有 **52 项文件、6 个候选 BIN**；操作、独立 oracle 和限制见 [0.9.12 记录](<docs/editor-0.9.12.md>)、[证据索引](<docs/evidence/editor-0.9.12/README.md>) 和 [机器摘要](<docs/evidence/editor-0.9.12/verification-summary.json>)。未构建 APK、安装或验证真机。

0.9.13+28 增加电量/步数的前导零与自定义文字单位、静态文字与五类动态数字的不透明度，并统一样式滑杆的撤销、保存和中断处理。聚焦 Flutter **637 项通过、4 项跳过、0 项失败**（含本轮 31 项模型/仓库/实际 BIN/像素和 28 项 UI），Python **45 项通过**，Maker 分析无诊断、82 个 Dart 文件格式检查无变化。三目标样例共 **43 个文件、3 个候选 BIN、30 张 PNG**；操作和边界见 [0.9.13 记录](<docs/editor-0.9.13.md>)、[证据索引](<docs/evidence/editor-0.9.13/README.md>) 和 [机器摘要](<docs/evidence/editor-0.9.13/verification-summary.json>)。文字单位仅为后缀，不换算来源数值；未构建 APK、安装或验证真机。

0.9.14+29 增加静态单行文字 0°/90°/180°/270° 顺时针旋转，固定组件框；编辑画布、诊断、PNG 与候选光栅共用文字度量和绘制路径，实际 BIN 解码预览显示 BIN 内的同一组像素资源。旋转角度进入工程 JSON，选项切换只产生一次历史事务并沿用自动保存与旧回调失效门禁；聚焦 Flutter **685 项通过、4 项跳过、0 项失败**，Python **45 项通过**，Maker 分析无诊断、84 个 Dart 文件格式检查无变化；三目标归档 **77 个文件、3 个候选 BIN、57 张 PNG**。完整数量、样例哈希与证据边界见 [0.9.14 记录](<docs/editor-0.9.14.md>)、[验证证据索引](<docs/evidence/editor-0.9.14/README.md>) 和 [机器摘要](<docs/evidence/editor-0.9.14/verification-summary.json>)。本轮仍不构建 APK、不安装、不宣称真机验收。

0.9.15+30 增加自定义数字图片表：十张同尺寸静态 PNG/JPEG 按 0–9 有序关联，保留原色与 alpha，只乘组件不透明度；每图最多 1 MiB、1–512 像素，十槽合计最多 8 MiB。旧工程继续使用内置数字，位数、数据来源和候选机型资格不变。本轮 Flutter **752 项通过、4 项跳过、0 项失败**（新增 42 项模型/仓库/像素/实际 BIN 与 25 项 UI 已计入），Python **45 项通过**，Maker 分析无诊断、88 个 Dart 文件格式检查无变化。三目标归档 **523 个文件、3 个候选 BIN、504 张 PNG**，含原图、可编辑工程、450 张输出字形及动态回读对照；范围和限制见 [0.9.15 记录](<docs/editor-0.9.15.md>)、[证据索引](<docs/evidence/editor-0.9.15/README.md>) 和 [机器摘要](<docs/evidence/editor-0.9.15/verification-summary.json>)。

0.9.16+31 增加电量/步数的单张图片单位：与文字单位互斥，保持原图 RGB 和 alpha，只乘组件不透明度，并沿用固定来源、补零与间距。聚焦 Flutter **831 项通过、4 项跳过、0 项失败**，Python **45 项通过**，Maker 分析无诊断、92 个 Dart 文件格式检查无变化；本轮新增 24 项模型/像素/实际 BIN、31 项真实仓库及 24 项 UI 回归均已计入。操作、独立对照、样例与限制见 [0.9.16 记录](<docs/editor-0.9.16.md>)、[证据索引](<docs/evidence/editor-0.9.16/README.md>) 和 [机器摘要](<docs/evidence/editor-0.9.16/verification-summary.json>)。

## 构建验证

固定 Flutter 3.47.9 / c197ca5199e9ee5661e865596c9c07294dfab51c、Java17、Android 35/36、BuildTools36.0.0、NDK28.2.13676358与CMake3.22.1。XMS库固定6483f939785e9c1dd011465d573931f669a6adab。

本机使用固定 Flutter 3.47.9 / Dart 3.13.7 执行逻辑、像素和 Widget 回归；本次执行结果见 [0.9.16 验证记录](<docs/editor-0.9.16.md>)，之前的结果、命令与样例保留在各版发布记录中。源码已递增至 0.9.16+31；APK 按用户要求延后，Android 原生文件选择器、设备安装和固件行为尚待单独验收。

```sh
git submodule update --init --recursive
flutter pub get --enforce-lockfile
bash tool/ci_verify.sh
# 完整 Android 宿主
bash tool/ci_verify.sh --android
```

按用户要求，APK工作流已改为仅手动触发；日常采用本地逻辑/像素测试及必要的`maker-tests.yml`轻量静态/UI验证，不执行Android构建。基本功能与设备门槛完成后集中打包，打包前递增版本。手动完整工作流会运行继承回归/JVM/Lint并核验最终APK的包名、版本、标签、minSdk、ABI与签名，再上传artifact。新仓库不借用原项目签名Secrets；debug证书不作为长期稳定更新证书，不承诺不同CI运行间可覆盖升级。正式签名需另行持久配置，release构建仍要求显式提供签名，禁止默默使用debug key。

## 来源与许可

原项目的完整功能说明保存在 [Studio 基线文档](docs/studio-baseline-readme.md)。OronBox 来源、署名和附加条款见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)、[ADDITIONAL-TERMS.md](ADDITIONAL-TERMS.md) 和 [OronBox 来源记录](docs/oronbox-source.txt)；既有许可证不因仓库拆分而改变。

本项目遵循 AGPL-3.0；完整文本见 [LICENSE](LICENSE)。保留所有上游署名和通知。未获授权的解析器源码与闭源编译器不纳入项目。

原生编译/图像实现参考 MIT 项目 [band10-toolkit 固定提交](https://github.com/utsabfdahal/band10-toolkit/tree/015545f7cacfe8904812da438b950933e3937b9a) `015545f7cacfe8904812da438b950933e3937b9a`，署名与条款保留于 [NOTICE](lib/src/features/maker/compiler/NOTICE) 和 [LICENSE.band10-toolkit](lib/src/features/maker/compiler/LICENSE.band10-toolkit)。本轮型号头部与分支参数独立实现；上游安装声明不等于本 Dart 实现已真机验证。其他参考工具、原始链接与许可边界见[实施文档](docs/android-maker-implementation.md#7-原始来源与核实范围)。
