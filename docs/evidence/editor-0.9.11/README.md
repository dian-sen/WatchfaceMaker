# 0.9.11 字距验证证据

本目录保存 0.9.11+26 的桌面 Flutter 逻辑、像素和交互回归。验证范围为全部 Maker 测试及八个关联安装隔离/资源文件；没有运行继承仓库全部宿主测试。操作与限制见 [本轮说明](<../../editor-0.9.11.md>)。

## 最终结果

| 检查 | 结果 | 证据 |
|---|---|---|
| 31 个 Maker 非 UI + 8 个关联文件 | 406 通过、3 跳过、0 失败 | [nonui-regression-final](<nonui-regression-final.utf8.log>) |
| 原编辑器 UI 分片 0 | 28 通过、1 跳过、0 失败 | [ui-shard-0-final](<ui-shard-0-final.utf8.log>) |
| 原编辑器 UI 分片 1 | 29 通过、0 跳过、0 失败 | [ui-shard-1-final](<ui-shard-1-final.utf8.log>) |
| 跨机型适配 UI | 13 通过、0 跳过、0 失败 | [adaptation-ui-final](<adaptation-ui-final.utf8.log>) |
| 中心吸附 31 + 指针中断 9 + 字距 UI 20 | 60 通过、0 跳过、0 失败 | [gesture-interaction-final](<gesture-interaction-final.utf8.log>) |
| Flutter 合计 | **536 通过、4 跳过、0 失败** | [机器摘要](<verification-summary.json>) |
| Python 工具 | **45 通过、0 失败** | [python-tests-final](<python-tests-final.utf8.log>) |
| Dart 分析（fatal infos） | **No issues found** | [analyze-clean-final](<analyze-clean-final.utf8.log>) |
| Dart 格式门禁 | **78 个文件、0 个变化** | [format-final](<format-final.utf8.log>) |

新增的 20 项字距模型/存储/BIN 像素测试已包含在 406 项非 UI 结果中，112 项既有适配矩阵也已包含，不能重复相加。最终两项测试风格 lint 修正后，又执行了字距模型、字距 UI、中心吸附与指针中断的 [80 项重跑](<targeted-regression-final.utf8.log>)，全部通过；这 80 项与上表重叠，不额外计入总数。

完整回归任务在所有功能测试和 Python 通过后，被两项测试文件中的 analyzer info 阻止。补齐 if 花括号、改用字符串插值后，最终静态分析和格式门禁均退出 0。较早的失败日志保留为排查记录，不作为最终结果。Python unittest 正常把详细结果写到标准错误，日志保留 PowerShell 包装，末尾为 Ran 45 tests 和 OK，真实退出码为 0。

## 跳过项

- 私有 Band 9 Pro 样本未配置：1 项。
- 两个私有 Studio 历史样本未配置：2 项。
- 旧编辑器可选截图未设置 MAKER_LAYOUT_EVIDENCE_DIR：1 项。

## 复现命令

在项目根目录执行以下 PowerShell 命令。环境为固定 Flutter 3.47.9 / Dart 3.13.7、已验证的 wasm hook 缓存和现有依赖缓存；串行运行以控制本机内存占用。机器摘要列出全部 39 个非 UI 输入文件。

```powershell
$ErrorActionPreference = "Continue"
$env:Path = "D:/WatchfaceTools/mingit/cmd;" + $env:Path
$env:PUB_CACHE = "D:/WatchfaceTools/pub-cache"
$env:NO_PROXY = "127.0.0.1,localhost"
$env:no_proxy = $env:NO_PROXY
$makerFlutter = "D:/WatchfaceTools/flutter/bin/flutter.bat"
$makerDart = "D:/WatchfaceTools/flutter/bin/cache/dart-sdk/bin/dart.exe"
$makerPython = "C:/Users/Administrator/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/python.exe"

# 常规回归不重写历史截图或样例
foreach ($makerOptionalVariable in @("MAKER_LAYOUT_EVIDENCE_DIR", "MAKER_ADAPTATION_SAMPLE_DIR", "MAKER_SNAP_EVIDENCE_DIR", "MAKER_LETTER_SPACING_EVIDENCE_DIR")) {
  Remove-Item -LiteralPath ("Env:" + $makerOptionalVariable) -ErrorAction SilentlyContinue
}

$makerVerification = Get-Content -Raw -Encoding utf8 "docs/evidence/editor-0.9.11/verification-summary.json" | ConvertFrom-Json
$makerChecks = @($makerVerification.scope.nonUiInputs)
& $makerFlutter test --no-pub --concurrency=1 --reporter=expanded @makerChecks

# 原编辑器 UI 分别启动两个进程
& $makerFlutter test --no-pub --concurrency=1 --reporter=expanded --total-shards=2 --shard-index=0 test/features/maker/maker_ui_test.dart
& $makerFlutter test --no-pub --concurrency=1 --reporter=expanded --total-shards=2 --shard-index=1 test/features/maker/maker_ui_test.dart

& $makerFlutter test --no-pub --concurrency=1 --reporter=expanded test/features/maker/maker_adaptation_ui_test.dart
& $makerFlutter test --no-pub --concurrency=1 --reporter=expanded test/features/maker/maker_snap_ui_test.dart test/features/maker/maker_snap_interruption_ui_test.dart test/features/maker/maker_letter_spacing_ui_test.dart

& $makerPython -B -m unittest discover -s test/tool -p "*_test.py" -v
& $makerDart analyze --fatal-infos lib/src/features/maker test/features/maker
& $makerDart format --output=none --set-exit-if-changed lib/src/features/maker test/features/maker
```

每条命令执行后检查 $LASTEXITCODE。这里不执行 Android 构建，也不连接设备。

如需重新生成字距样例，给出另一个输出根目录后，只运行生成用例所在文件：

```powershell
$env:MAKER_LETTER_SPACING_EVIDENCE_DIR = "docs/evidence/editor-0.9.11/reproduced-spacing-samples"
& $makerFlutter test --no-pub --concurrency=1 --reporter=expanded test/features/maker/maker_letter_spacing_test.dart
Remove-Item Env:MAKER_LETTER_SPACING_EVIDENCE_DIR -ErrorAction SilentlyContinue
```

测试在时间戳子目录内写入新证据，拒绝覆盖同名目录；当前样例由 [20 项通过的生成运行](<spacing-model-final.utf8.log>) 产生，完整回归及最后重跑关闭了样例输出。重新运行的图像受当前桌面字体回退和引擎环境影响。

## 三机型样例与边界

[三机型对照包](<letter-spacing-three-target-samples.zip>) 为 Band 8 Pro、Band 9 Pro、Band 10 各保留零字距基线和字距 2.5/6/64 三个静态标签。每个机型有 19 个产物，加上 [生成清单](<spacing-samples/0.9.11-letter-spacing-2026-12-02T18-22-28.407781Z/manifest.json>) 共 58 项、6 个候选 BIN。逐文件 SHA-256、完整与内嵌预览、真实 BIN 解出的文字资源及独立 TextPainter 对照均保留。

- [零字距预览](<spacing-samples/0.9.11-letter-spacing-2026-12-02T18-22-28.407781Z/band8pro/zero-spacing.preview.png>)
- [非零字距预览](<spacing-samples/0.9.11-letter-spacing-2026-12-02T18-22-28.407781Z/band8pro/candidate.preview.png>)

归档为 213326 字节，SHA-256 为 09c764e55b8ba973b5a7ac4b307eb8b925970b6c2cc6bd778b96e5381a2c19e5；已读回校验 CRC、条目数、每项字节和清单摘要。生成与比较均由桌面 Flutter 执行，不是 Android 截图或真机照片。独立 oracle 仍使用同一桌面字体环境，不代表不同手机的中文回退字形相同。

候选仍仅开放 Band 8 Pro、9 Pro、10；六个型号均为 deviceValidated=false。本轮没有 Android build、APK、安装、发布或固件测试。动态数字字距、心率/天气、自定义字体、旋转、AOD 和动画仍未实现。
