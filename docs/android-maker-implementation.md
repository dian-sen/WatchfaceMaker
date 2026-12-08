# Android 表盘制作实施与参考工具研究

更新日期：2026-12-05；当前源码 0.9.16+31。本文区分外部参考、当前已实现代码与实际验证；逐项双方状态及差异见 [功能对照矩阵](<maker-reference-feature-matrix.md>)。

> 0.9.16+31 增加电量/步数图片单位，沿已有 NativeSceneNumber.unit 资源引用；与文字单位互斥，按数字高等比缩放并保留原色和透明度。完整聚焦 Flutter 831 项通过、4 项跳过，Python 45 项通过，Maker 分析无诊断、92 文件格式检查无变化；完整操作和证据见 [0.9.16 记录](<editor-0.9.16.md>)。候选资格与真机状态均不提升。

> 0.9.15+30 为既有时间、日期、独立秒、电量和步数组件增加自定义 0–9 图片表：十格草稿、有序原素材、同尺寸 PNG/JPEG、512 像素、每图 1 MiB/十槽 8 MiB，原 RGB/alpha 只乘组件不透明度。保存、含图工程与候选路径使用同一数字表契约；该批聚焦 Flutter 752 项通过、4 项跳过、Python 45 项通过，完整结果见 [0.9.15 记录](<editor-0.9.15.md>)。本轮提供六机型画布，启用 8 Pro、9 Pro、10 三个候选 BIN 分支；Band 8 仅保留结构诊断，Band 9/11 禁用。实际 BIN 解码预览、独立保存和安装隔离均有对应实现。0.9.13+28 补齐电量/步数的前导零与自定义文字单位，并开放文字/动态数字的不透明度；单位进入原生数字资源引用，补零进入既有 flag，固定最大位数与机型资格保留。样式滑杆的交错操作、保存与历史事务统一处理，范围和验证见 [0.9.13 记录](<editor-0.9.13.md>)。0.9.14+29 增加静态文字四向直角旋转：编辑框固定，90°/270°交换局部文字视口，先按局部方向对齐再绕框中心顺时针旋转；编辑画布、PNG 与候选静态资源共用度量和绘制路径，实际 BIN 解码预览呈现 BIN 内同一组像素资源。范围和验证见 [0.9.14 记录](<editor-0.9.14.md>)。0.9.12+27 增加五种动态数字组件的整数 0–64 工程像素间距，贯通编辑、保存、诊断、预览和实际候选 BIN；各来源组内数字增加间距，分隔符/单位旁不额外加间距。测试与边界见 [0.9.12 记录](<editor-0.9.12.md>)。静态文字的独立浮点字距保留于 [0.9.11 历史记录](<editor-0.9.11.md>)。此前 0.9.10+25 的编辑器拖动中心参考线与轻吸附按屏幕逻辑像素阈值独立吸附两轴，参考线只在交互画布显示，不进入静态预览、PNG、工程或候选 BIN；测试与边界见 [0.9.10 记录](<editor-0.9.10.md>)。0.9.9+24 增加跨机型独立适配副本：前景等比居中、背景铺满，读取最新已保存内容并在锁内验证预览未过期，副本 ID/素材独立且不提升候选资格；实际执行结果、边界与三目标源/副本对照样例见 [0.9.9 验证记录](<editor-0.9.9.md>)，剩余功能见 [完成清单](maker-feature-status.md)。最近三个本地恢复点、坏快照隔离与旧工程兼容保留在 [0.9.8 记录](editor-0.9.8.md)。十套模板、实际预览及独立工程副本保留在 [0.9.7 记录](editor-0.9.7.md)。六向画布对齐保留在 [0.9.6 记录](editor-0.9.6.md)。秒数闭环保留在 [0.9.5 记录](editor-0.9.5.md)，组件复制与精确布局保留在 [0.9.4 记录](editor-0.9.4.md)，环境修复保留在 [0.9.3 记录](editor-verification-2026-11-30.md)。按既定范围延后 APK；所有型号均未完成本轮真机验收。

## 1. 交付范围与安全边界

当前 Android 制作流程已配置小米手环 8、8 Pro、9、9 Pro、10、11 六个独立画布，并接入按型号选择的候选二进制导出流程。其中 8 Pro、9 Pro、10 可进入候选生成；8 仅保留结构诊断，9、11 的设备 BIN 导出禁用。画布尺寸相同、扩展名相同或结构检查成功，均不等于固件已兼容。

当前代码的边界：

- `MakerBinTarget` 提供型号参数，`MakerBinCompiler` 负责候选编译及检查，`MakerBinExportService.build` 编排工程检查、光栅化、编译、解码预览与报告生成。
- 禁用分支显示具体原因，不回退到其他型号编译器；未知自定义机型只能编辑工程和预览。
- 候选文件名为 `<9位ID>.<target>.candidate.bin`，结果与报告的 `deviceValidated` 始终为 `false`。三个候选分支全部尚未真机验证。
- 3.5 MiB 编码包预算与 8 MiB 解码/光栅预算是软件的保守限制，不是已测得的设备容量上限。
- 当前子集包括背景、图片、光栅化文字及时间（含 HH:mm:ss）/独立秒/日期/电量/步数动态数字；不含 AOD、Lua、动画和应用跳转。隐藏组件、未知格式、缺失素材、越界、字形放不下等情况明确报错。
- 安装器保留既有资格与 ID 限制，并阻止严格识别的研究候选进入安装队列；生成、保存和预览均不隐式安装。

基线能力和历史记录参见 [README](../README.md)、[基础导出子集](basic-export-subset.md)、[基础功能进展](basic-editor-progress.md)。其中记录的 61/75 项等测试属于历史迭代，不是本轮测试结果。

## 2. 五个参考工具对照

“可靠”指已在作者文档、作者原帖或代码核对；不表示本轮已运行该工具或在手环验证。

| 工具 | 编辑 → 预览 → 导出 | 设备、工程与产物 | 关键限制/依赖 | 可借鉴交互与证据等级 |
|---|---|---|---|---|
| EasyFace | 编辑组件和图片；主屏与 AOD 子工程分开；由独立 Gen2 编译器生成二进制；作者还提供编译后推送 Watch S3 系统模拟器的链路 | 当前作者 README 明列 Band 8/9/10/11 及若干 Pro/手表；工程为 `.fprj`。设备清单不是统一格式证明 | Windows 安装器、VC++ 2015 x86 运行库、替换编译器；图片须放 images 根目录，同组图片尺寸一致；RGB/RGBA与点击等扩展语义部分藏于组件名称 | 借鉴主屏/AOD、组件数据源、构建后测试；避免隐藏命名规则。支持声明和依赖可靠，跨型号二进制兼容未实测。见 R1–R3 |
| Mi Create | 选设备建工程 → 素材拖到画布 → 组件树/属性调整 → 实时预览 → Build 对话框 → output 目录 | `.fprj`；`wfDef.json` 为实验支持；输出 `.face`。读取的 main 设备表明确列出 Band 8/8 Pro/9/9 Pro/10，未见 Band 11 项 | Python/PyQt6；第三方编译器不开源，仓库含 compile.exe/unpack.exe；Linux构建通过Wine调用Windows编译器。不能把UI开源等同于编译器开源 | 借鉴可搜索素材、多工程标签、可编辑画布、组件树、属性面板、快速AOD和构建结果。流程/依赖有文档与源码证据。见 R4–R7 |
| 米坛社区表盘自定义工具（GiveMeFive） | Android整合设备、底包、制作、资源浏览和安装；另有早期Band 8 PC网页制作器：选底包→改JSON/图片→预览→独立打包 | Android更新帖分别记录Band 8～11等设备的新增制作/安装能力；PC版输入 `wfDef.json`、images、images_aod，输出 `wf_pack.bin` | PC打包器要求Java1.8、固定目录名、32/64位版本匹配；旧网页刷新不保存配置，需手动回写JSON。Android内部打包实现、完整格式与源码许可未核实 | 借鉴“设备→模板→制作→安装”、制作完成后直达安装、资源预览；避免刷新丢修改。“支持上传/安装”不能概括为支持所有组件制作。见 R8–R10 |
| 小米手环11制作工具（AIR-pixel） | 视频/GIF/图片 → 212:520锁比裁剪 → 调时段、帧率、帧数、色深和编码 → 体积/时长预估 → 主屏/AOD/点击/多壁纸 → .face | 专门定位Band 11、212×520、Vela OS；Windows/Android/Web各有实现；公开的纯代码打包子集以Lua动态壁纸为主 | 作者称已移除官方x86 Windows编译器依赖；Windows视频仍需ffmpeg，Android核心Java可脱离Android运行。3.5MB为经验提醒而非硬限制；格式规范只保证作者对应工具链/固件场景 | 借鉴手机裁剪、参数联动体积估算、AOD预览、固定底部生成按钮和进度。源码/规范公开；作者的样本对拍与真机声明未由本轮独立复跑。不能当Band 8+通用编译器。见 R11–R13 |
| MiBand 5/6 Editor（Johnson070） | 新建或打开JSON/BIN → 分类组件编辑 → 静态/动画预览 → 保存JSON或调用型号对应WatchFace.exe打包BIN | 明确面向Band 5/6；JSON为工程，BIN为设备产物；Band 5与6调用不同目录的外部程序 | Windows Forms/.NET Framework4.6；发布仓库已归档；不提供Band 8之后格式兼容证据 | 借鉴时间/天气/电量等分类表单、模拟状态驱动预览、GIF拆帧；不能复用为新代后端。目标、调用方式和依赖有源码证据。见 R14–R16 |

### 容易误读的格式信息

1. `.fprj` 与 `wfDef.json` 是工程描述，不是手环直接执行的文件。Mi Create代码明确区分m0tral XML与GiveMeFive JSON及各自编译器。
2. Mi Create测试文档说明某些服务要求将 `.FACE` 改名为 `.bin`；改名仅适配服务的文件名约定，不证明二进制已转码或跨代兼容。
3. 米坛工具的 `.mwz` 支持记录涉及解压、元数据与安装体验。本仓库已处理根目录含 `description.xml`、`capability.json`、`resource.bin` 的特定 MWZ 封装；这是本地分析器支持的形态，不是完整格式规范，也不是统一的新设备二进制格式。
4. AIR-pixel规范是逆向所得，不是小米官方规范。无AOD与有AOD会改变元数据和索引布局；不能只复制固定偏移常量。
5. Band 11参考项目文档把 `DeviceType=466` 与Mi Create的Band 10数据源关联使用，这是一条需要额外核查的实现细节，不能据此声明Band 10/11相互兼容。

照片、文字与动态数字的具体属性、未知项、当前取舍与直接修复，另见[编辑器细项对照](editor-comparison-and-repairs.md)。

## 3. 兼容矩阵：参考声明与本轮实测分开

下表已与 [MakerBinTarget](../lib/src/features/maker/compiler/maker_bin_target.dart) 和 [MakerDeviceProfiles](../lib/src/features/maker/domain/maker_models.dart) 回读核对。“启用”表示允许进入候选生成路径；本轮软件检查见验证记录，固件兼容仍须按独立型号、NFC/地区变体与固件分别验收。

| 目标分支 | 编辑画布 | 文件内预览配置 | 当前候选 BIN 分支 | 本轮真机验证 |
|---|---:|---:|---|---|
| band8 | 192×490 | 122×310 | 仅诊断：头部 `0x701`、styleCount=0、原始 BGRA；候选服务禁用。Mi Create 作者要求时间逐位数字组件和独立图片列表，当前共享两位数字布局不满足（R20） | 未验证；结构可读写不能替代时间控件兼容 |
| band8pro | 336×480 | 230×328 | 启用；头部 `0x800`、styleCount=1、调色板/BGRA RLE | 未验证 |
| band9 | 192×490 | 122×310 | 禁用；N66 高色数 `sign=6` 三字节编码尚无经可信样本验证的编码实现 | 未验证 |
| band9pro | 336×480 | 230×328 | 启用；头部 `0x800`、styleCount=1、调色板/BGRA RLE；列表长度不含帧偏移表 | 未验证 |
| band10 | 212×520 | 212×520 | 启用；头部 `0x800`、styleCount=1、调色板/BGRA RLE | 未验证 |
| band11 | 212×520 | 212×520 | 禁用；公开参考验证的是 Lua 容器，不能证明当前原生静态控件子集兼容 | 未验证 |

预览配置独立于全尺寸画布；启用分支的内嵌预览以原始 BGRA 保存。`deviceType` 是 FPRJ 工程枚举，与 BIN 的 `headerFlag` 是不同字段。8 与 9、8 Pro 与 9 Pro、10 与 11 均不因尺寸相同而共用导出资格；9 Pro 的列表长度约定也单独保留。

不在表内的Band 7/7 Pro、10 Pro、其他手表、未来型号不自动继承任一分支。本文不对它们宣布新增支持。

### 能力应至少拆成四层

| 层级 | 可以说明什么 | 不能说明什么 |
|---|---|---|
| 画布/工程配置 | 能按该型号尺寸编辑、保存、做模拟数据预览 | 已有该型号的打包器 |
| 编译器能力 | 所选组件子集能映射为明确格式，未知项被拒绝 | 对应固件必然接受 |
| 结构/像素验证 | 头部、索引、资源、数据源、图层/字形等符合当前检查规则 | 手环安装、运行、续航和异常恢复已通过 |
| 真实设备验收 | 仅证明记录的具体型号、地区/NFC变体、固件与样本范围 | 相邻代、Pro版、未来固件均兼容 |

## 4. Android 使用工作流

以下流程已接入源码。Widget 回归使用模拟仓库和文件选择器；Android 原生文件选择器及实体手机交互仍需单独验收。

1. **选择明确型号**：新建时选择六个画布之一，按第3节显示尺寸及候选资格，不根据屏幕尺寸猜型号。
2. **选模板或照片并编辑**：沿用“背景、添加、样式、图层”入口；PNG/JPEG 可调整取景。文字和图片生成静态资源；时间、独立秒、日期、电量、步数保留动态数字数据源。
3. **修复导出诊断并保存工程**：处理缺图、隐藏层、越界和字形尺寸问题，按需保存可编辑 JSON/ZIP；工程与 PNG 不具备安装资格。
4. **选择“候选 BIN · 生成并预览”**：仅三个启用型号、工程能力检查通过且当前不忙时可点。8/9/11 显示禁用状态与对应原因。
5. **生成候选**：`MakerBinExportService.build` 检查工程机型与目标完全一致，检查素材，生成随机9位ID，按原生画布光栅化资源，并生成机型独立尺寸的内嵌预览，再调用 `MakerBinCompiler.compile`。编译、资源预算或严格检查失败会显示原因，不进入成功预览页。
6. **查看实际 BIN 预览**：结果页使用 `MakerBinInspection.decodedScene`，从生成文件的资源、数字控件和绘制顺序重建画面；不重新用原工程 JSON 假装解码成功。页面展示型号、候选状态、结构检查摘要、限制与该 BIN 的 SHA-256。
7. **调整八个模拟值**：可调小时、分钟、秒、年份、月份、日期、电量、步数；日期随年月限制到有效天数。滑杆通过 `renderPreview` 重绘已解码场景，只更新当前全尺寸预览；候选 BIN、文件内缩略图、校验报告及 BIN 哈希仍对应生成时的结果。需要更新内嵌缩略图和报告样例时，应返回重新生成候选。
8. **分别保存产物**：页面提供“保存候选 BIN”“保存当前预览 PNG”“保存校验报告”“保存文件内缩略图”，均通过原生文件选择器保存；取消与失败会提示。保存 BIN 写出的就是预览所依据的不可变候选字节。
9. **保留独立设备验收门槛**：候选结果页不提供安装入口，研究候选仍由安装策略阻止。后续验收需单独记录型号、NFC/地区、固件、样本哈希与结果，不能把结构检查当作真机通过。

### 数字显示选项与不透明度

文字与五种数字的样式面板提供不透明度，原颜色 alpha 与不透明度相乘。电量/步数还可开关补前导零、编辑文字单位；默认分别为 `%` 和空单位，空字符串明确隐藏，恢复默认清除覆盖。最大位数固定为电量 3、步数 6；这不是任意位数或隐藏零值功能。文字单位与数字使用相同字体、颜色和不透明度；0.9.16 的图片单位保留源 RGB 和 alpha，只乘组件不透明度，输出高度等于数字高、宽度向上取整保持源比例。两种单位互斥，单位前不加数字间距；最大布局预算均包含单位资源宽度。

### 从已保存作品另存适配副本

“我的作品”菜单的“适配到其他机型”提供预设目标、真实照片/组件预览和独立创建。前景等比居中、背景铺满，保持归一化取景、层序与锁定/隐藏；源框越界、非法缩放、缺图或预览超预算拒绝。预览只作检查，不保证布局自动适合；创建后在编辑器继续修正。仓库锁内重新读取并比对预览快照，复制到新 ID/素材目录，不带本地恢复历史；原件不变，候选资格仍按目标单独判断。使用、实际回归与样例见 [0.9.9 记录](<editor-0.9.9.md>)。

### 导出物不能互换

| 导出物 | 用途 | 能否据此宣布可安装 |
|---|---|---|
| 工程JSON/ZIP | 可编辑模型与素材交换、恢复工程 | 不能 |
| PNG | 当前模拟数据下的静态预览 | 不能 |
| `.experimental.face` | 既有实验研究导出路径，具体范围见基线文档 | 不能 |
| `.candidate.bin` | 本轮按设备分支生成的候选二进制 | 不能；仍需型号/固件验收并满足安装器门槛 |
| `.candidate.bin.preview.png` | 实际 BIN 解码场景在当前八个模拟值下的全尺寸 PNG | 不能 |
| `.candidate.bin.embedded.png` | 从候选 BIN 读取的生成时内嵌预览 | 不能 |
| `.candidate.bin.report.json` | 型号/格式参数、BIN 字节数及 SHA-256、资源与数字控件信息、生成时模拟值、预算和限制 | 不能；报告固定 `candidateOnly=true`、`deviceValidated=false` |

## 5. 已实现接口与安装隔离

以下为本轮回读确认的源码接口；实际执行范围见验证记录。

| 接口/代码 | 当前职责 |
|---|---|
| [MakerBinTarget](../lib/src/features/maker/compiler/maker_bin_target.dart) | `all` / `byId` 提供六个目标的画布、预览、`canExport`、限制、头部及压缩参数；集中保存八个数据源与安全预算 |
| [MakerDeviceProfile](../lib/src/features/maker/domain/maker_models.dart) | `binExportCapability` 映射为 `candidate` 或 `unavailable`，`binExportReason` 给出原因；未知自定义机型不获得候选资格 |
| [MakerBinCompiler / MakerBinInspector](../lib/src/features/maker/compiler/maker_bin_compiler.dart) | `compile(NativeSceneInput scene, {required String targetId})` 生成后检查；`inspect(List<int> input, {required String targetId})` 独立解析文件头、表、属性、图片/列表、偏移/长度、保留位、数据源及边界；编译结果含不可变 BIN、文件名、SHA-256 和检查结果 |
| `MakerBinInspection.decodedScene` | 从已校验 BIN 重建 `NativeSceneInput`，包括真实预览、RGBA/透明度、十张数字字形、单位、对齐/间距、数据源及实际绘制顺序；保留原 `scene` 结构报告 |
| [MakerBinExportService.build](../lib/src/features/maker/compiler/maker_bin_export_service.dart) | 接收 `WatchfaceProject`、必填 `targetId` / `Map<String, ui.Image> images` 和可选 `MakerPreviewData`，返回 `Future<MakerBinExportResult>`；完成资格检查、光栅化、编译、解码后全尺寸 PNG、内嵌 PNG 和 JSON 报告 |
| `MakerBinExportResult` | 保存 `binary`、生成时 `previewData`、`previewPng`、`embeddedPreviewPng`、`reportJson`；`renderPreview(data)` 校验模拟值后只渲染 `decodedScene` |
| [MakerBinExportPage](../lib/src/features/maker/presentation/maker_bin_export_page.dart) | 显示实际 BIN 预览、八个模拟滑杆、BIN 哈希和限制；四类产物分别保存，避免快速修改滑杆后使用过期预览 |
| [编辑器导出入口](../lib/src/features/maker/presentation/maker_editor_page.dart) | 以工程快照检查和加载素材，调用服务并进入结果页；忙碌或不满足型号/工程能力时禁用，显示失败原因 |

### 研究候选不能通过改名或 MWZ 包装获得安装资格

[研究表盘策略](../lib/src/device/core/research_watchface_policy.dart) 保留扩展名拦截，并对原始字节运行旧研究子集，以及 8/8 Pro/9 Pro/10 四个可识别结构分支的严格检查。Band 8 的负向识别不授予导出或安装资格。对格式良好的9/12位数字ID，仅用临时副本归一化后作负向识别，不改原始文件、版本字段或传输内容。

对本仓库支持的根目录 MWZ 三文件形态，先用现有归档校验器检查路径、重复项、CRC、文件数及压缩/解压预算，再检查内部运行时；外层不超过128 MiB/4096项，内部运行时不超过16 MiB，只展开这一层。普通 RPK 中恰好存在同名资源，不会触发递归资产扫描。

检查位于普通导入分析、解包后、最终安装服务实际 payload 和协议准备等路径；改名、替换ID、强制资源类型或手工分析对象不会替代最终内容检查。未知或不匹配的格式交给原有分析/安装规则，未匹配不等于允许安装。既有受限ID规则与其他安装逻辑保持不变。

## 6. Android 构建流程与本机状态

### 仓库要求（来自README，不代表本机已安装）

- Flutter **3.47.9**，提交 `c197ca5199e9ee5661e865596c9c07294dfab51c`。
- Java **17**。
- Android SDK **35/36**，Build Tools **36.0.0**。
- NDK **28.2.13676358**，CMake **3.22.1**。
- XMS库固定 `6483f939785e9c1dd011465d573931f669a6adab`。

仓库声明的准备与验证入口：

```sh
git submodule update --init --recursive
flutter pub get --enforce-lockfile
bash tool/ci_verify.sh
# 完整 Android 宿主验证
bash tool/ci_verify.sh --android
```

本机已核对 Flutter 3.47.9 固定提交与 Dart 3.13.7，完成 Maker 和安装隔离的聚焦检查。上述完整宿主脚本没有在本轮运行；Java、Android 组件和 XMS 子模块仍属于后续 APK 验收范围，不能用本轮逻辑测试代替。

README 明确 APK 工作流仅手动触发；本次按既定安排延后打包，源码递增至 0.9.16+30。新增电量/步数图片单位，操作、实现和实际验证结果见 [0.9.16 记录](<editor-0.9.16.md>)；静态字距、中心参考线和适配副本保留各版历史记录。没有新 APK、发布或安装记录。正式打包须按既有版本与签名规则执行；原项目与 Maker 的独立包名、私有目录边界继续有效。

### 上一轮 0.9.3+18 实际验证记录

完整命令、环境恢复、失败修复与日志见 [2026-11-30 验证记录](editor-verification-2026-11-30.md)。

| 检查 | 上一轮状态 | 证据/限制 |
|---|---|---|
| 外部五工具文档、作者原帖、相关源码核对 | 已执行，只读 | 见本文 R1–R20 与编辑器对照；未运行其桌面/Android应用 |
| 机型、编译器、服务、页面及安装策略源码回读 | 已执行 | 六画布、三个候选、实际 BIN 解码预览、四类保存与隔离检查；Band 8 仅诊断 |
| 制作与安装隔离非 UI 回归 | 194 通过、3 跳过、0 失败 | 共 29 个文件，退出码 0；缺少私有样本的三项明确跳过 |
| Widget UI 与静态检查 | UI 36 项通过；源码/测试分析无诊断；13 文件格式检查通过 | Flutter 合计 230 通过、3 跳过；使用模拟仓库/选择器，不等同 Android 原生操作 |
| 候选回读、像素往返与损坏输入检查 | 已在非 UI 回归中通过 | 已生成并核对三机型工程、BIN、PNG 和报告；公开合成数据不替代真机文件 |
| Python 工具测试 | 7 通过 | N67 审计工具 5 项、身份工具 2 项；没有检验新 APK |
| Android APK 构建 | 按用户要求延后 | 源码版本不递增，未构建、安装或发布 |
| 手环安装、显示、交互、续航、异常恢复 | 尚未执行 | 六个目标均无本轮真机通过结论 |

## 7. 原始来源与核实范围

R1–R16 保留初稿的2026-11-30来源记录；本轮新增实现状态以本地源码回读为准。上游页面可能继续更新，复现时须固定提交和样本哈希。

本仓库的原生编译/图像实现参考 MIT 项目 [band10-toolkit 固定提交](https://github.com/utsabfdahal/band10-toolkit/tree/015545f7cacfe8904812da438b950933e3937b9a) `015545f7cacfe8904812da438b950933e3937b9a`，版权与 MIT 条款保留于 [NOTICE](../lib/src/features/maker/compiler/NOTICE) 和 [LICENSE.band10-toolkit](../lib/src/features/maker/compiler/LICENSE.band10-toolkit)。型号头部/分支参数独立实现；未纳入闭源编译器或无许可解析器代码。项目整体 AGPL 与既有上游附加条款继续有效，见 [README 来源与许可](../README.md#来源与许可)。

| 编号 | 原始URL | 本次核实内容与限制 |
|---|---|---|
| R1 | https://github.com/m0tral/EasyFace | 作者支持设备清单、Windows/VC++依赖、模拟器推送和独立编译器；未真机复测 |
| R2 | https://raw.githubusercontent.com/wiki/m0tral/EasyFace/FastFAQCN.md | images目录、同组图尺寸、AOD组织、解包检查等作者约束 |
| R3 | https://raw.githubusercontent.com/wiki/m0tral/EasyFace/ImageFormatEN.md | _RGB/_RGBA语义，以及作者对不同设备压缩能力的区分 |
| R4 | https://github.com/ooflet/Mi-Create | 功能、工程格式、PyQt/Python环境、GPL和闭源第三方编译器声明 |
| R5 | https://ooflet.github.io/docs/quickstart/intro/ | 选设备、资源/画布/组件树/属性与实时预览工作流；文档中的泛化设备建议不当硬限制 |
| R6 | https://ooflet.github.io/docs/quickstart/testing/ | 构建使用已保存文件、输出.face、某些服务改名.bin；不将文档里的设备恢复评价当本项目真机证据 |
| R7 | https://raw.githubusercontent.com/ooflet/Mi-Create/main/src/utils/project.py | Fprj/GMF工程分工、Linux通过Wine调用编译器；设备表另见 https://raw.githubusercontent.com/ooflet/Mi-Create/main/src/data/devices.json |
| R8 | https://www.bandbbs.cn/threads/9797/ | GiveMeFive Android作者更新帖；按版本新增制作/安装、资源包和文件关联。闭源内部算法未核实 |
| R9 | https://www.bandbbs.cn/threads/6884/ | 作者PC Band 8网页制作流程、JSON/图片/AOD目录、预览和刷新配置丢失问题 |
| R10 | https://www.bandbbs.cn/threads/6819/ | 作者Band 8打包器、Java1.8、固定输入目录、pack.log和wf_pack.bin |
| R11 | https://github.com/AIR-pixel/miband11-watchface-maker | Band 11专用三端工具、裁剪/体积/AOD/点击流程、MIT声明；其中Android截图被作者注明为离线重绘，不是真机截图 |
| R12 | https://github.com/AIR-pixel/miband11-watchface-maker/blob/main/docs/face格式规范.md | 作者逆向格式、对齐、AOD布局与工具链边界；不是官方规范，未独立重跑 |
| R13 | https://www.bandbbs.cn/threads/30011/ | AIR-pixel作者发布帖及三端入口；未将作者性能/兼容声明扩展到Band 8–10 |
| R14 | https://github.com/Johnson070/MiBand-5-watchface-editor | Band 5/6定位、发布与归档状态；不是新代支持依据 |
| R15 | https://github.com/Johnson070/Mi-Band-5-watchface-editor/blob/master/MiBand5WatchFaces/MainForm.cs | JSON/BIN打开保存与按Band 5/6分开调用WatchFace.exe |
| R16 | https://github.com/Johnson070/Mi-Band-5-watchface-editor/blob/master/MiBand5WatchFaces/MiBandWatchFaces.csproj | .NET Framework4.6/Windows Forms与发布x86配置；GUI源码仓库与发布仓库名称不同 |
| R17 | https://github.com/utsabfdahal/band10-toolkit/tree/015545f7cacfe8904812da438b950933e3937b9a | 已固定的 MIT 编译/解析/图像参考；仓库内保留许可。外部 Band 10 安装声明不等于本 Dart 实现已真机验证 |
| R18 | https://github.com/zhy8388608/Mi8WfBinTool/blob/main/Mi8WfBinTool.java | 头部、型号与图像分支的公开代码证据；未确认可复用许可，仅核对格式事实，未复制该解析器源码 |
| R19 | https://github.com/ooflet/Mi-Create/blob/main/src/data/preview_sizes.json | 型号独立预览尺寸参考；FPRJ枚举与BIN头部标志不可混为一谈 |
| R20 | https://ooflet.github.io/docs/widgets/number/ | 2026-11-30 回读：Band 7 Pro/8 的时分秒须逐位组件与独立图片列表；数字位数、间距、对齐和隐藏前导零属性；不据此宣称当前编译器兼容 |

### 仍未核实的事项

- EasyFace和Mi Create列出的每个机型在当前固件是否覆盖全部组件，及闭源编译器的再分发许可。
- GiveMeFive Android打包器的源码、完整格式规范和内部依赖。
- AIR-pixel作者报告的官方编译器五样本逐字节一致、真机帧率和耗电结果；本轮未复跑，不能当独立验收。
- Band 8/9/10/11及各Pro、NFC、地区变体之间的二进制和数据源兼容性。
- 本轮新增候选BIN在任何具体手环固件的安装与运行结果。

当前实现复用交互思路与经许可的格式证据，为每个目标保留独立能力和验证门槛；缺少对应编码实现或兼容证据的型号继续禁用。
