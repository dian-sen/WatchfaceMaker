# 0.9.13+28 验证记录

日期：2026-12-04。本轮范围为电量/步数前导零和文字单位、文字/动态数字不透明度，以及统一样式滑杆事务。操作和剩余缺口见[发布说明](../../editor-0.9.13.md)，完整文件范围见[回归范围](regression-scope.json)，可解析结果见[机器摘要](verification-summary.json)。

## 最终结果

| 分组 | 通过 | 跳过 | 失败 | 日志 |
| --- | ---: | ---: | ---: | --- |
| 33 个 Maker 非 UI 文件 + 8 个安装/资源关联文件 | 463 | 3 | 0 | [non-UI](nonui-regression-final.utf8.log) |
| 既有编辑器 UI，分片 0（修正滚动后） | 28 | 1 | 0 | [UI 0](ui-shard-0-corrected.utf8.log) |
| 既有编辑器 UI，分片 1 | 29 | 0 | 0 | [UI 1](ui-shard-1-final.utf8.log) |
| 跨机型适配 UI | 13 | 0 | 0 | [适配](adaptation-ui-final.utf8.log) |
| 中心拖动、两种间距、新数字选项与样式事务 UI | 104 | 0 | 0 | [交互](style-interactions-final.utf8.log) |
| **Flutter 合计** | **637** | **4** | **0** | |
| Python 工具回归 | 45 | 0 | 0 | [Python](python-tests-final.utf8.log) |

[静态分析](analyze-corrected.utf8.log)为 No issues found；[格式检查](format-corrected.utf8.log)为 82 个 Dart 文件、0 个变化。上述 Flutter 合计已经包含新模型/仓库/实际 BIN/像素 31 例和新 UI 28 例，不再另加。测试范围聚焦 Maker 与列明的 8 个关联文件，不代表完整继承仓库、Android 构建或设备验收。

4 项跳过分别是：两个未配置的私有 Studio 历史样本、一个未配置的私有 Band9Pro 样本，以及未设置 MAKER_LAYOUT_EVIDENCE_DIR 的可选旧布局截图。候选生成和像素测试没有因此跳过。

初轮完整命令只有既有 UI 分片 0 失败：新增样式控件后，“12小时”选项处于滚动区域下方，测试直接点击落到了底部导航。修复在点击两种格式选项前滚动并检查 hitTestable，保留原有格式、撤销、保存断言；只重跑受影响分片，随后重做分析和格式检查。原[批次结果](check-results-final.json)及[失败日志](ui-shard-0-final.utf8.log)保留，最终以[修正后的结果](check-results-corrected.json)和上表为准。

## 实际候选样例

[样例 ZIP](watchface-maker-0.9.13-number-options-candidates.zip)有 43 条目、3 个候选 BIN 和 30 张 PNG；对应 Band 8 Pro、9 Pro、10。每目标 14 个文件，另有总 manifest，内容包括工程/报告/候选 SHA、全画布与内嵌预览、零/中间/最大值模拟预览和独立绘制对照。

- [manifest](number-options-samples/0.9.13+28-number-options-2026-12-03T17-56-48.145149Z/manifest.json)：全部 31 例模型测试完成后生成。
- [归档摘要](number-options-archive-summary.json)：ZIP 263717 字节；SHA-256 为下值。
- [只读校验脚本](verify_number_options_samples.py)：检查文件 SHA、PNG CRC/真实解码/尺寸、逐像素对照、工程/报告语义、精确文件集合和无本地历史；可选新建 ZIP 后再逐字节读回。

```text
0a6d99cb271102e615f12d23ced720f8241c0ec64f181abdfae92e4db2ca0a28
```

样例中 mAh、km、µA、中文和 emoji 只是任意文字后缀测试。数值来源不换算，中文/emoji 的桌面字体回退可能显示占位字形。alpha 回归覆盖颜色自身 alpha=128 与组件不透明度 0、0.01、0.5、1；不是每种组合都有独立输出文件。Python 校验不解析 BIN 格式，实际格式、字段和解码像素由 Flutter 回归验证。

## 复现命令

在工程根目录使用 PowerShell。以下命令读取与本轮相同的输入清单；遇到非零退出码应停止检查并处理。保持既有依赖缓存，不更改 SDK、锁文件或系统执行策略。

```powershell
$env:Path = 'D:/WatchfaceTools/mingit/cmd;' + $env:Path
$env:PUB_CACHE = 'D:/WatchfaceTools/pub-cache'
$env:NO_PROXY = '127.0.0.1,localhost'
$env:no_proxy = $env:NO_PROXY
$flutter = 'D:/WatchfaceTools/flutter/bin/flutter.bat'
$dart = 'D:/WatchfaceTools/flutter/bin/cache/dart-sdk/bin/dart.exe'
$python = 'C:/Users/Administrator/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/python.exe'
$scope = Get-Content docs/evidence/editor-0.9.13/regression-scope.json -Raw | ConvertFrom-Json
$env:MAKER_ADAPTATION_SAMPLE_DIR = ''
$env:MAKER_LETTER_SPACING_EVIDENCE_DIR = ''
$env:MAKER_DIGIT_SPACING_EVIDENCE_DIR = ''
$env:MAKER_NUMBER_OPTIONS_EVIDENCE_DIR = ''
$env:MAKER_SNAP_EVIDENCE_DIR = ''

& $flutter test --no-pub --concurrency=1 --reporter=expanded @($scope.nonUiInputs)
foreach ($shard in @(0,1)) {
    & $flutter test --no-pub --concurrency=1 --reporter=expanded --total-shards=2 --shard-index=$shard test/features/maker/maker_ui_test.dart
}
& $flutter test --no-pub --concurrency=1 --reporter=expanded test/features/maker/maker_adaptation_ui_test.dart
$gestures = @($scope.makerUiFiles | Where-Object { $_ -ne 'test/features/maker/maker_ui_test.dart' -and $_ -ne 'test/features/maker/maker_adaptation_ui_test.dart' })
& $flutter test --no-pub --concurrency=1 --reporter=expanded @gestures
& $python -B -m unittest discover -s test/tool -p '*_test.py' -v
& $flutter analyze --no-pub lib/src/features/maker test/features/maker
& $dart format --output=none --set-exit-if-changed lib/src/features/maker test/features/maker
```

本轮使用 Flutter 3.47.9 / Dart 3.13.7。仅新增样例需要设置 MAKER_NUMBER_OPTIONS_EVIDENCE_DIR，再单独运行新模型测试；生成器会创建带 UTC 时间的独立目录，只有全部 31 例完成才写 manifest。完整回归清空相关环境变量，避免改写历史样例。

只读重验已交付样例：

```powershell
& $python -B docs/evidence/editor-0.9.13/verify_number_options_samples.py 'docs/evidence/editor-0.9.13/number-options-samples/0.9.13+28-number-options-2026-12-03T17-56-48.145149Z'
```

新建归档可增加 --archive 并提供一个不存在的文件名。校验工具采用独占创建，不覆盖既有归档。

Band 8 Pro/9 Pro/10 仍仅为候选，Band8 只诊断，Band9/11 禁用；六机型均 deviceValidated=false。本轮没有 Android 构建、APK、安装、发布或真机测试。
