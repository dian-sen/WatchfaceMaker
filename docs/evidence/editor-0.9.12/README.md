# 0.9.12+27 数字间距验证记录

本记录对应实际执行结果；[发布说明](<../../editor-0.9.12.md>)、[参考工具矩阵](<../../maker-reference-feature-matrix.md>)与 [机器摘要](<verification-summary.json>)互相对应。仅覆盖 Maker 和 8 个安装/资源关联测试，不代表整个继承仓库、Android 构建或真机验收。

## 结果

| 检查 | 实际结果 | 日志 |
| --- | --- | --- |
| 32 个 Maker 非 UI 文件 + 8 个关联文件 | 432 通过，3 跳过 | [非 UI](<nonui-regression-final-readable.utf8.log>) |
| 既有编辑器 UI 分片 0 / 1 | 28 通过、1 跳过 / 29 通过 | [分片 0](<ui-shard-0.utf8.log>)、[分片 1](<ui-shard-1.utf8.log>) |
| 跨机型适配 UI | 13 通过 | [适配 UI](<adaptation-ui.utf8.log>) |
| 中心吸附/中断、静态字距、动态间距 UI | 76 通过 | [手势与间距](<gesture-interaction-final.utf8.log>) |
| Flutter 合计 | **578 通过，4 跳过，0 失败** | 新增 26 模型 + 16 UI 已含在总数内 |
| Python 工具测试 | **45 通过，0 失败** | [正确 Python 路径结果](<python-tests-correct-path.utf8.log>) |
| Flutter analyze | **No issues found!** | [分析](<analyze-clean-final-readable.utf8.log>) |
| Dart 格式 | **80 files，0 changed** | [格式](<format-final-readable.utf8.log>) |

4 个跳过：私有 Band9Pro 对照目录未配置 1 个；历史 Studio 私有对照文件未配置 2 个；`MAKER_LAYOUT_EVIDENCE_DIR` 未设置的可选旧布局截图 1 个。

最终非 UI/分析/格式检查的退出码见 [命令结果](<check-results-final.json>)。原 PowerShell 保存的部分日志实际为 UTF-16LE；表中使用只做编码转换的 readable 副本，没有借此重新运行或修改测试结果。早期 tight-center 几何夹具失败、lint 和错误 `D:/Users/...` Python 路径属于诊断记录；不能用继承的 `$LASTEXITCODE` 或早期汇总宣称 Python 通过。

## 本轮新增断言

- 五种数字类型、旧 JSON 默认 0、整数范围/非数字拒绝、复制/保存/真实磁盘重开、跨机型 round/超限拒绝。
- 多来源数字组宽度、分隔符/单位规则、0/64 间距、边界位置、奇数宽居中 W+1 约束、12 小时编辑 fallback 与候选拒绝。
- 三目标实际候选 BIN 编译和解码，独立 TextPainter 字形及 Canvas 合成 oracle，完整/内嵌预览比较；模拟值变化只影响预览，BIN SHA 不变。
- UI 整数拖动、一次历史/重置、零变化自动保存恢复、A→B→A 旧回调失效、锁定/删除/撤销/面板/忙态中断以及画布 pan 选中切换仍可继续。

## 样例与校验

[样例归档](<watchface-maker-0.9.12-digit-spacing-candidates.zip>)：52 条目、6 个候选 BIN、27 个 PNG，274814 字节。SHA-256：`e5c876c4cb4db74c99c8f91ebceee3faad10623a5406b04d89522845eef97bd1`。每目标 17 文件，9 数字组件/15 数据源 widget，三个目标和一个总清单。

[样例 manifest](<digit-spacing-samples/0.9.12+27-digit-spacing-2026-12-03T15-50-35.106526Z/manifest.json>)记录实际文件 SHA，manifest SHA-256 为 `3ef59d9a1832629cd6880ff6e35c6c32d9f5af3c7fcd94f0fa7f88d1f7764831`。[归档回读摘要](<digit-spacing-archive-summary.json>)记录 ZIP CRC、条目字节/SHA、PNG CRC/解码与项目/报告基线校验；这些包装校验不代替 Flutter 的实际 BIN 结构和独立像素回归。

Band 8 Pro/9 Pro 完整 336×480、内嵌 230×328；Band 10 完整/内嵌 212×520。下列图片是桌面测试生成的预览，不是 Android 或真机截图。

| 零间距基线 | 有间距 |
| --- | --- |
| ![零间距](<digit-spacing-samples/0.9.12+27-digit-spacing-2026-12-03T15-50-35.106526Z/band10/source-zero-gap.preview.png>) | ![数字间距](<digit-spacing-samples/0.9.12+27-digit-spacing-2026-12-03T15-50-35.106526Z/band10/spaced.preview.png>) |

## 测试复现

在项目根目录运行以下 PowerShell。需现有 Flutter 3.47.9、Dart 3.13.7、pub 缓存和有效的 wasm 原生 hook；不下载或修改 SDK/依赖。使用单并发与 UI 分片，避免历史内存峰值。

```powershell
$ErrorActionPreference = 'Continue'
$env:Path = 'D:/WatchfaceTools/mingit/cmd;' + $env:Path
$env:PUB_CACHE = 'D:/WatchfaceTools/pub-cache'
$env:NO_PROXY = '127.0.0.1,localhost'
$env:no_proxy = $env:NO_PROXY
$env:MAKER_ADAPTATION_SAMPLE_DIR = ''
$env:MAKER_LETTER_SPACING_EVIDENCE_DIR = ''
$env:MAKER_DIGIT_SPACING_EVIDENCE_DIR = ''
$env:MAKER_SNAP_EVIDENCE_DIR = ''
$env:MAKER_LAYOUT_EVIDENCE_DIR = ''
$flutter = 'D:/WatchfaceTools/flutter/bin/flutter.bat'
$dart = 'D:/WatchfaceTools/flutter/bin/cache/dart-sdk/bin/dart.exe'
$python = 'C:/Users/Administrator/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/python.exe'
$s = Get-Content -Raw 'docs/evidence/editor-0.9.12/verification-summary.json' | ConvertFrom-Json
function Run-Checked([string]$exe, [string[]]$arguments) {
  & $exe @arguments
  if ($LASTEXITCODE -ne 0) { throw "Command failed: $exe (exit $LASTEXITCODE)" }
}
$testArgs = @('test', '--no-pub', '--concurrency=1', '--reporter=expanded')
Run-Checked $flutter ($testArgs + @($s.scope.nonUiInputs))
foreach ($shard in 0, 1) {
  Run-Checked $flutter ($testArgs + @('test/features/maker/maker_ui_test.dart', '--total-shards=2', "--shard-index=$shard"))
}
Run-Checked $flutter ($testArgs + @('test/features/maker/maker_adaptation_ui_test.dart'))
Run-Checked $flutter ($testArgs + @(
  'test/features/maker/maker_snap_ui_test.dart',
  'test/features/maker/maker_snap_interruption_ui_test.dart',
  'test/features/maker/maker_letter_spacing_ui_test.dart',
  'test/features/maker/maker_digit_spacing_ui_test.dart'
))
Run-Checked $python @('-B', '-m', 'unittest', 'discover', '-s', 'test/tool', '-p', '*_test.py', '-v')
Run-Checked $flutter @('analyze', '--no-pub', 'lib/src/features/maker', 'test/features/maker')
Run-Checked $dart @('format', '--output=none', '--set-exit-if-changed', 'lib/src/features/maker', 'test/features/maker')
```

若要重新生成数字间距样例，另设一个**新的父目录**作为 `MAKER_DIGIT_SPACING_EVIDENCE_DIR`，再单跑 [数字间距模型测试](<../../../test/features/maker/maker_digit_spacing_test.dart>)。测试会创建带 UTC 时间的新目录；不要覆盖或重新打包本轮固定归档。其他历史样例环境变量保持空。

## 能力边界

三个目标始终是 `candidateOnly=true`、`deviceValidated=false`；Band8 仅诊断，Band9/11 禁用。全部测试属于桌面逻辑与像素检查；本轮不构建 APK、不安装、不发布、没有真机结果，样例不应直接安装。12 小时、心率/天气语义、TTF、自定义数字、AOD/动画/点击/Lua 等缺口仍见 [功能状态](<../../maker-feature-status.md>)。
