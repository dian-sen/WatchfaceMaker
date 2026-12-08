# WatchfaceMaker 0.9.12+27 — 动态数字间距与参考工具对照

日期：2026-12-04。保留 Flutter；本轮不构建 APK、不安装、不发布，也没有真机验证。

## 本轮交付

- 完成 [参考工具功能矩阵](<maker-reference-feature-matrix.md>)：逐项列出本项目 0.9.11+26、EasyFace、Mi Create、米坛 GiveMeFive/PC 工具的状态、差异和证据，并单列 0.9.12+27 的变化。资料不足标为“待核实”，不当作外部工具“未实现”。
- 补齐动态数字间距：时间、日期、独立秒、电量、步数五类组件可以编辑、保存、撤销重做、预览，并写入三个目标的候选 BIN。
- 增加 26 个模型/存储/实际 BIN 回归和 16 个 UI 回归；完整检查为 **578 通过、4 跳过、0 失败**，Python **45 通过**，分析无问题，80 个 Dart 文件格式检查零改动。

## 怎样使用

1. 打开工程，选中未锁定的时间、日期、秒、电量或步数组件。
2. 在样式面板调整“数字间距”：范围 **0–64 个工程像素**，步进 **1**。0 保持原布局。
3. 可以点击“重置数字间距”；完整拖动只提交一次撤销记录。选中切换、锁定、删除、撤销、面板切换和预览切入会结束或作废旧事务，旧回调不能修改后来选中的组件。
4. 如果诊断提示组件框不足，请放大组件框、缩小字号或减小间距；不会截断数字或保存不完整的候选 BIN。释放控件后，仍按 800ms 防抖自动保存。

静态单行文字继续使用 **0–64、0.5 步进**的“字距”。两种属性分别是 `letterSpacing` 和 `digitSpacing`，不能互相替代。

## 布局与工程约束

- `digitSpacing` 是 0–64 的整数，旧工程缺少该字段时默认 0；非数字组件的非零值被拒绝。见 [模型](<../lib/src/features/maker/domain/maker_models.dart#L185>)。
- 间距只加在**同一个数据源中的相邻数字**之间：来源宽度为 `位数 × 字形单元宽 + (位数 − 1) × 间距`。时间/日期分隔符和单位图像不再额外加间距。见 [场景适配](<../lib/src/features/maker/compiler/maker_project_scene_adapter.dart>)。
- 编辑测量、越界诊断、画布 fallback、原生场景和候选 BIN 都遵守同一布局约束，候选使用原生数字字段 `spacing`，不是把动态内容变成静态照片。见 [数字度量](<../lib/src/features/maker/presentation/maker_text_metrics.dart>)。
- 对**单数据源、居中、实际宽度 W 为奇数**的数字，整数原生锚点要求组件框至少 W+1 像素；同时检查逻辑框和取整后的像素框，锚点限定在组件框内。该约束避免半像素越界与预览裁剪不一致。
- 跨机型独立副本按缩放比例缩放间距并四舍五入；结果大于 64 时明确拒绝，不偷偷截值。见 [工程适配](<../lib/src/features/maker/domain/watchface_project.dart>)。
- 间距事务使用独立 revision，不会使画布 pan 起始时的选中切换中断正常拖动。自动保存包含零变化事务恢复和真实磁盘重开回归。见 [编辑器](<../lib/src/features/maker/presentation/maker_editor_page.dart#L663>)。

## 实际验证

| 分组 | 通过 | 跳过 | 证据 |
| --- | ---: | ---: | --- |
| 32 个 Maker 非 UI 文件 + 8 个安装/资源关联文件 | 432 | 3 | [非 UI 回归](<evidence/editor-0.9.12/nonui-regression-final-readable.utf8.log>) |
| 既有编辑器 UI 两个独立分片 | 28 + 29 | 1 | [分片 0](<evidence/editor-0.9.12/ui-shard-0.utf8.log>)、[分片 1](<evidence/editor-0.9.12/ui-shard-1.utf8.log>) |
| 跨机型适配 UI | 13 | 0 | [适配回归](<evidence/editor-0.9.12/adaptation-ui.utf8.log>) |
| 中心吸附/中断、静态字距和动态间距 UI | 76 | 0 | [手势回归](<evidence/editor-0.9.12/gesture-interaction-final.utf8.log>) |
| 合计 | **578** | **4** | **0 失败** |

新增 26 个模型与 16 个 UI 用例已经包含在上述分组中，不重复累计。4 个跳过分别是私有 Band9Pro 夹具 1 个、历史 Studio 私有对照 2 个和可选旧编辑器布局截图 1 个；不是失败，也不是验证通过。

Python [45 个工具测试](<evidence/editor-0.9.12/python-tests-correct-path.utf8.log>)通过；[Flutter 分析](<evidence/editor-0.9.12/analyze-clean-final-readable.utf8.log>)为 No issues found；[格式检查](<evidence/editor-0.9.12/format-final-readable.utf8.log>)为 80 files、0 changed。早期错误 Python 路径、旧几何夹具失败和 lint 日志保留作诊断记录，不能代替最终结果。复现命令和完整输入在 [验证记录](<evidence/editor-0.9.12/README.md>)与 [机器摘要](<evidence/editor-0.9.12/verification-summary.json>)。

## 三目标候选样例

[样例 ZIP](<evidence/editor-0.9.12/watchface-maker-0.9.12-digit-spacing-candidates.zip>)包含 **52 个文件、6 个候选 BIN、27 个 PNG**。每个目标各 17 个文件，再加总清单：零间距基线/有间距工程、实际 BIN、SHA、完整及内嵌预览、独立 oracle、报告和模拟值预览。每个目标有 9 个数字组件、15 个数据源 widget，覆盖五种数字类型。

| 目标 | 完整预览 | 内嵌预览 | 资格 |
| --- | --- | --- | --- |
| Band 8 Pro | 336×480 | 230×328 | 仅候选 |
| Band 9 Pro | 336×480 | 230×328 | 仅候选 |
| Band 10 | 212×520 | 212×520 | 仅候选 |

归档为 **274814 字节**，SHA-256：`e5c876c4cb4db74c99c8f91ebceee3faad10623a5406b04d89522845eef97bd1`。已回读 ZIP CRC、条目字节/SHA、PNG CRC/解码、项目基线与报告元数据；实际 BIN 结构及像素由 [数字间距测试](<../test/features/maker/maker_digit_spacing_test.dart>)验证，包装校验本身不是 BIN 编译器。详见 [归档校验摘要](<evidence/editor-0.9.12/digit-spacing-archive-summary.json>)。

这些图片是桌面测试生成的内容，不是 Android 截图或真机效果。样例保留 `candidateOnly=true`、`deviceValidated=false`，**不要把它们当作可直接安装的固件**。

## 仍未完成与边界

- Band8 仍仅结构诊断，Band9/11 仍禁用候选导出；没有因尺寸相同或增加间距而放宽机型资格。
- 12 小时时间仍只供编辑/预览，候选导出继续拒绝；数字来源、固定保留位数和有限单位规则没有扩充为任意自定义数字。
- 心率/天气需先补缺失值、范围、数据源及机型语义证据；TTF 导入、旋转、自定义数字图组、AOD、动画、点击动作、Lua、云同步和批量工具仍未完成。
- Mi Create 文档明确存在 Spacing，但不据此声称其范围/计算公式与本项目一致；EasyFace Wiki 获取失败及闭源工具细节仍按矩阵标为待核实。
- 本轮没有 Android 构建、APK、安装、发布或真机验收。项目当前能力见 [功能状态](<maker-feature-status.md>)。
