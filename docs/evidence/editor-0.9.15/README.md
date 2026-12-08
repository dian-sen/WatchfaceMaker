# 0.9.15+30 验证记录

日期：2026-12-05。本轮范围为时间、日期、独立秒、电量、步数的有序 0–9 自定义数字图片表。以下为实际执行结果，软件回归不等于真机或固件兼容性结论。

## 验证结果

| 分组 | 通过 | 跳过 | 失败 | 日志 |
| --- | ---: | ---: | ---: | --- |
| 既有 Maker 非 UI 与 8 个关联安装/资源文件 | 491 | 3 | 0 | [完整日志](<baseline-nonui-regression-current.utf8.log>) |
| 旧界面分片 0 | 28 | 1 | 0 | [完整日志](<baseline-legacy-ui-shard-0-current.utf8.log>) |
| 旧界面分片 1 | 29 | 0 | 0 | [完整日志](<baseline-legacy-ui-shard-1-current.utf8.log>) |
| 适配界面 | 13 | 0 | 0 | [完整日志](<baseline-adaptation-ui-current.utf8.log>) |
| 拖动、样式与数字选项界面 | 104 | 0 | 0 | [完整日志](<baseline-style-gesture-ui-current.utf8.log>) |
| 四向文字旋转界面 | 20 | 0 | 0 | [完整日志](<baseline-text-rotation-ui-current.utf8.log>) |
| 本轮数字图片模型与界面 | 67 | 0 | 0 | [最终日志](<digit-images-targeted-corrected.utf8.log>) |
| Flutter 合计 | 752 | 4 | 0 | [机器摘要](<verification-summary.json>) |
| Python 工具测试 | 45 | 0 | 0 | [完整日志](<baseline-python-tool-current.utf8.log>) |

本轮 67 项由 42 个领域/仓库/渲染/实际候选 BIN 测试与 25 个 Widget/真实磁盘用例组成。总计覆盖 35 个 Maker 非 UI、8 个关联测试文件和 9 个 Maker UI 文件，共 52 个不同输入文件。旧界面用两个独立进程分片运行。样例生成或修正后重跑均不重复累计。

跳过原因：Band 9 Pro 私有素材一项、两个私有 Studio 素材未配置；旧界面的可选 `MAKER_LAYOUT_EVIDENCE_DIR` 截图一项未启用。没有把跳过用例计为通过。

- [最终分析](<analyze-clean-final.utf8.log>)：`No issues found!`。
- [最终格式检查](<format-final.utf8.log>)：88 个 Dart 文件，0 改动。
- [基线 7 个成功阶段](<baseline-command-results.json>)和[修正后 4 个成功阶段](<corrective-command-results.json>)均记录实际退出码；[机器摘要](<verification-summary.json>)选择这 11 个成功阶段。

## 三目标样例与校验

[候选样例 ZIP](<watchface-maker-0.9.15-digit-images-candidates.zip>)包含 Band 8 Pro、Band 9 Pro、Band 10，各有 1 个实际生成的候选 BIN。总计 523 个条目、3 个 BIN、504 张 PNG；每目标包含 15 组原生数字资源、150 张输出字形、10 张原素材及工程/报告/预览。

- ZIP：466,248 字节；SHA-256 `a1f09d932842d6599799c7c57725ef1b7d20fe3932f1a57eb14a5df8d99168e8`。
- [样例 manifest](<digit-images-samples/digit-images-20261204T171004407701Z-fecfe8bf/manifest.json>)：SHA-256 `ce2598b37717bc4d887ed127aa5fc69a6695cc3d13ebe39f8c1a94041fc2460f`。
- [归档摘要](<digit-images-archive-summary.json>)和[归档校验日志](<archive-validation-final.utf8.log>)：ZIP CRC、逐条字节/SHA、PNG CRC/解码/尺寸、原素材、工程/报告语义检查通过。
- 12 组独立像素比较最大通道误差均为 0；样例素材为合成多色图片，不是 Android 截图或成品字体。
- [Flutter 模型/BIN 测试](<../../../test/features/maker/maker_digit_images_test.dart>)负责实际 BIN 编译、检查及解码；[Python 校验器](<verify_digit_images_samples.py>)负责素材、PNG、JSON、报告和 ZIP，不解析 BIN。

## 复现

工作目录为项目根目录。环境：Flutter 3.47.9、Dart 3.13.7、Windows；`PUB_CACHE=D:/WatchfaceTools/pub-cache`，MinGit 位于 `D:/WatchfaceTools/mingit/cmd`。完整输入与原始命令见[机器摘要](<verification-summary.json>)，完整复跑脚本为 [run_verification.ps1](<run_verification.ps1>)。脚本使用 `--no-pub --concurrency=1`，清空 `MAKER_*` 证据变量，避免重写历史样例；输出目录默认 `recheck`，遇已有同名日志即拒绝。

如本机执行策略不允许直接启动 PS1，可在项目根目录执行以下脚本体，不更改系统执行策略：

```powershell
$body = Get-Content -Raw -LiteralPath 'docs/evidence/editor-0.9.15/run_verification.ps1'
& ([scriptblock]::Create($body)) -EvidenceDirectory 'docs/evidence/editor-0.9.15/recheck'
```

仅复核已生成样例时，不带 `--archive`，不会创建或覆盖归档：

```powershell
& 'C:/Users/Administrator/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/python.exe' -B `
  'docs/evidence/editor-0.9.15/verify_digit_images_samples.py' `
  'docs/evidence/editor-0.9.15/digit-images-samples/digit-images-20261204T171004407701Z-fecfe8bf'
```

另行生成新证据时，给 `MAKER_DIGIT_IMAGES_EVIDENCE_DIR` 一个全新目录后运行模型测试。生成器只在全部 42 项通过后发布唯一目录；不要重用本页已经归档的目录。校验器的 `--archive` 仅用于创建新的排他输出，拒绝已存在的 ZIP。

## 修正与限制

初次 XFile 导入编译错误、源码/测试分析提示及 UI 夹具失败日志均保留。最终夹具增加真实背景、CRC 正确的 PNG 附属块和 IO 清理等待；像素、预算、真实磁盘、历史和异步取消断言仍保留。模型测试独立处理逻辑坐标裁剪和更新时间字段，最终 8 个分析提示仅作导入/大括号修正。

直接启动 PS1 曾被执行策略拒绝，未改变策略；随后内联执行脚本体。Python unittest 的正常输出写到 stderr，记录以实际退出码和 `Ran 45 tests / OK` 判断，没有把终端包装文字误当失败或把旧退出码当成功。

两次只读审查确认：预算统一、超尺寸图片先拒绝、接纳前回滚、接纳后卸载保存，以及锁关闭异常时队列释放均已闭合。没有注入文件锁关闭失败；接受后此异常可能不在界面显示提示，但仓库仍传播异常，已接纳文档保留，队列继续。

[发布审计](<release-audit.json>)核对 8 份当前文档、本地链接/锚点、88 个 Dart 文件指纹、依赖锁、Dart SDK 版本文件，以及 0.9.13/0.9.14 已交付归档。旧版发布说明和归档保留。

仅 Band 8 Pro、9 Pro、10 可生成候选；Band 8 仅诊断，Band 9/11 禁用，所有 `deviceValidated=false`。本轮没有 Android 构建、APK、安装、发布或真机验证；注入的桌面文件选择器与像素测试不证明 Android 选择器、手机性能或固件行为。图片规划 8,000,000 像素也不是总内存保证。

相关入口：[本轮发布说明](<../../editor-0.9.15.md>)、[当前功能清单](<../../maker-feature-status.md>)、[参考工具比较矩阵](<../../maker-reference-feature-matrix.md>)。
