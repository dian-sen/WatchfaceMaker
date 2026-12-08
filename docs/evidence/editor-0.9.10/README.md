# 0.9.10 验证证据

本目录保存 0.9.10+25 的桌面 Flutter 手势、像素和相关回归结果。验证已完成；范围是全部 Maker 测试及八个安装隔离/资源关联文件，未运行上游仓库全部宿主测试。操作与限制见 [本轮说明](<../../editor-0.9.10.md>)。

## 最终结果

| 检查 | 结果 | 证据 |
|---|---|---|
| 30 个 Maker 非 UI + 8 个关联文件 | 386 通过、3 跳过、0 失败 | [nonui-regression](<nonui-regression.utf8.log>) |
| 原编辑器 UI 分片 0 | 28 通过、1 跳过、0 失败 | [ui-shard-0](<ui-shard-0.utf8.log>) |
| 原编辑器 UI 分片 1 | 29 通过、0 跳过、0 失败 | [ui-shard-1](<ui-shard-1.utf8.log>) |
| 跨机型适配 UI | 13 通过、0 跳过、0 失败 | [adaptation-ui](<adaptation-ui.utf8.log>) |
| 中心吸附、预览隔离、指针中断、历史和自动保存 | 40 通过、0 跳过、0 失败 | [snap-gestures-final](<snap-gestures-final.utf8.log>) |
| Flutter 合计 | **496 通过、4 跳过、0 失败** | [机器摘要](<verification-summary.json>) |
| Python 工具 | **45 通过、0 失败** | [python-tests](<python-tests.utf8.log>) |
| Dart 分析（fatal infos） | **No issues found** | [analyze-clean-final](<analyze-clean-final.utf8.log>) |
| Dart 格式门禁 | **76 个文件、0 个变化** | [format-final](<format-final.utf8.log>) |

112 项适配模型/仓库/BIN 矩阵已包含在 386 项非 UI 结果中。Python 包装夹具是合成验证数据，不是固件样本。组合任务在 Python 阶段因 PowerShell 把标准错误当成终止错误而停止；Python 单独重跑退出码为 0。日志保留了 PowerShell 标准错误包装，末尾为 `Ran 45 tests` 和 `OK`。

## 跳过项

- 私有 Band 9 Pro 样本未配置。
- 两个私有 Studio 历史样本未配置。
- 旧编辑器可选截图未设置 `MAKER_LAYOUT_EVIDENCE_DIR`。新中心吸附截图设置了 `MAKER_SNAP_EVIDENCE_DIR`，没有跳过。

## 复现命令

在项目根目录执行以下 PowerShell 命令。使用固定 Flutter 3.47.9 / Dart 3.13.7、已验证的 wasm hook 缓存和现有依赖缓存；串行执行以控制本机内存占用。机器摘要中的 38 个非 UI 输入文件与本次实际执行范围相同。

```powershell
$env:Path = "D:/WatchfaceTools/mingit/cmd;" + $env:Path
$env:PUB_CACHE = "D:/WatchfaceTools/pub-cache"
$env:NO_PROXY = "127.0.0.1,localhost"
$env:no_proxy = $env:NO_PROXY
$env:MAKER_ADAPTATION_SAMPLE_DIR = ""
$env:MAKER_SNAP_EVIDENCE_DIR = "docs/evidence/editor-0.9.10"
$flutter = "D:/WatchfaceTools/flutter/bin/flutter.bat"
$dart = "D:/WatchfaceTools/flutter/bin/cache/dart-sdk/bin/dart.exe"
$python = "C:/Users/Administrator/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/python.exe"

# 38 个非 UI 文件
$verification = Get-Content -Raw -Encoding utf8 "docs/evidence/editor-0.9.10/verification-summary.json" | ConvertFrom-Json
$checks = @($verification.scope.nonUiInputs)
& $flutter test --no-pub --concurrency=1 --reporter=expanded @checks

# 原编辑器 UI 分别启动两个进程
& $flutter test --no-pub --concurrency=1 --reporter=expanded --total-shards=2 --shard-index=0 test/features/maker/maker_ui_test.dart
& $flutter test --no-pub --concurrency=1 --reporter=expanded --total-shards=2 --shard-index=1 test/features/maker/maker_ui_test.dart

# 跨机型适配 UI、新中心吸附与中断回归
& $flutter test --no-pub --concurrency=1 --reporter=expanded test/features/maker/maker_adaptation_ui_test.dart
& $flutter test --no-pub --concurrency=1 --reporter=expanded test/features/maker/maker_snap_ui_test.dart test/features/maker/maker_snap_interruption_ui_test.dart

# Python unittest 正常把详细结果写到标准错误
$ErrorActionPreference = "Continue"
& $python -B -m unittest discover -s test/tool -p "*_test.py" -v

# 静态分析与格式门禁
& $dart analyze --fatal-infos lib/src/features/maker test/features/maker
& $dart format --output=none --set-exit-if-changed lib/src/features/maker test/features/maker
```

每条命令执行后检查 `$LASTEXITCODE`；这些复现命令不执行 Android 构建。历史 0.9.9 三机型候选样例不在本轮重建，见 [0.9.9 说明](<../../editor-0.9.9.md>)。

## 视觉证据与边界

- [active-guides.png](<active-guides.png>)：拖动接近中心时，横纵参考线交叉于组件中心。
- [released.png](<released.png>)：释放后参考线消失，仅保留组件选择框。

两张图是桌面 RepaintBoundary 截图，不是 Android 截图。参考线不进入 PNG、工程 JSON、共享光栅化或候选 BIN；截图尺寸及 SHA-256 见 [机器摘要](<verification-summary.json>)。

候选仍仅开放 Band 8 Pro、9 Pro、10；六个型号均为 `deviceValidated=false`。本轮没有 Android build、APK、安装、发布或真机测试，也不据此宣称手机性能与固件兼容。
