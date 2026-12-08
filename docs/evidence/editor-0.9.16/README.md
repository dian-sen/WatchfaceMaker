# 0.9.16+31 图片单位：软件验证证据

日期：2026-12-05。操作与准确范围见 [本轮记录](<../../editor-0.9.16.md>)；[机器摘要](<verification-summary.json>) 从实际成功日志选择 13 个最终阶段。保留 Flutter，本轮没有 Android build、APK、安装、发布或真机验证。

## 唯一结果

| 阶段 | 通过 / 跳过 / 失败 | 日志 |
|---|---:|---|
| 既有 Maker 非 UI + 8 个关联文件 | 533 / 3 / 0 | [非 UI](<nonui-regression-current.utf8.log>) |
| 旧编辑 UI，独立两分片 | 28 / 1 / 0；29 / 0 / 0 | [分片 0](<legacy-ui-shard-0-current.utf8.log>)、[分片 1](<legacy-ui-shard-1-current.utf8.log>) |
| 适配 UI | 13 / 0 / 0 | [适配](<adaptation-ui-current.utf8.log>) |
| 5 组样式/手势 UI | 104 / 0 / 0 | [样式/手势](<style-gesture-ui-current.utf8.log>) |
| 文字旋转 UI | 20 / 0 / 0 | [旋转](<text-rotation-ui-current.utf8.log>) |
| 数字图片表 UI | 25 / 0 / 0 | [数字图片表](<digit-images-ui-current.utf8.log>) |
| 图片单位模型、像素与实际 BIN | 24 / 0 / 0 | [模型](<unit-images-completion-current.utf8.log>) |
| 图片单位真实仓库与导入导出 | 31 / 0 / 0 | [仓库](<unit-repository-completion-current.utf8.log>) |
| 图片单位 UI、事务与真实 IO | 24 / 0 / 0 | [UI](<unit-ui-completion-current.utf8.log>) |
| **Flutter 合计** | **831 / 4 / 0** | 重跑不叠加计数 |
| Python 工具 | 45 / 0 / 0 | [最终身份门槛修正后](<python-tools-identity-final.utf8.log>) |
| Maker 分析 | No issues found | [分析](<analyze-final-clean.utf8.log>) |
| Dart 格式 | 92 文件，0 变化 | [格式](<format-final-clean-check.utf8.log>) |

范围为 45 个非 UI 输入（含 8 个安装/资源关联文件）和 10 个 Maker UI 文件，共 55 个唯一测试文件。4 项跳过是 3 项未配置的私有样本和 1 项可选旧截图。环境固定 Flutter 3.47.9 / Dart 3.13.7，测试均使用 --no-pub、--concurrency=1；没有修改 SDK、依赖锁或历史归档。

## 样例与校验边界

[候选 ZIP](<watchface-maker-0.9.16-unit-images-candidates.zip>)：536,305 字节、511 成员、3 个候选 BIN、492 张 PNG；[归档读回摘要](<unit-images-archive-summary.json>) 记录 SHA、CRC、精确成员和字节读回。[样例 manifest](<unit-images-samples/unit-images-20261205T032718446614Z-9f9493a/manifest.json>) 由完整 24 项模型回归成功后唯一发布；没有重生成覆盖。

```text
ZIP SHA-256: c2d776913a548547cf871b2caf1377882a4ddfe76ddc2b00ba8f63687433cdfa
manifest SHA-256: 041a4e9653959b8c5cb021ef85ab64c687e2d44bc5596956021108536b0686a4
```

Dart 独立 oracle 与实际 BIN 回读覆盖三目标、12 组数字、内置/自定义字形、图片单位、零/中/最大模拟值。Python 对可导出的 PNG 做 54 组对照，最大通道误差 0、固定容差 2；同时检查 PNG CRC/IEND/解码/尺寸、原图 SHA、元数据、工程 JSON/ZIP 和无本地历史。Python 不解析 BIN、不重算未导出的独立数字 raw RGBA，也不独立重测 Flutter 字体度量；这些分别属于 Dart 的结构、原始资源和 Canvas 测试。

## 保留的失败与修正

- [早期阶段记录](<last-command-results.json>) 的模型预算用例没有真正到达限制；后来以独立公式构造 17/18 组件场景预算和 18/19 组件光栅预算，生产限制未放宽。
- 最终只剩一条集合字面量 analyzer info，以等价 set literal 清理，最终分析和格式成功。
- [早期样例校验结果](<sample-validation-corrected.json>) 对 Windows lstat/fstat 的 ctime 语义及内置字体的字号/像素高度有错误假设；修正跨 API 身份比较后仍保留同 API ctime、无链接、原字节和哈希复查，字体度量交给独立 Dart oracle；[最终只读校验](<sample-validation-final.json>) 成功。
- APK 身份脚本曾仍要求 0.9.15+30，现与源码同步为 0.9.16+31；45 项 Python 已重跑。本轮没有 APK，脚本通过不表示 APK 已校验。

## 复现现有检查

在项目根目录将以下代码直接粘贴到 PowerShell，避免受本机 .ps1 执行策略影响；不改变执行策略。日志写入全新目录，既有证据不会覆盖。

```powershell
$ErrorActionPreference = 'Stop'
$env:PATH = 'D:/WatchfaceTools/mingit/cmd;' + $env:PATH
$env:PUB_CACHE = 'D:/WatchfaceTools/pub-cache'
$env:NO_PROXY = '127.0.0.1,localhost'
$env:no_proxy = $env:NO_PROXY
Get-ChildItem Env: | Where-Object { $_.Name -like 'MAKER_*' } | ForEach-Object { Remove-Item ('Env:' + $_.Name) }
$summary = Get-Content -Raw -Encoding UTF8 'docs/evidence/editor-0.9.16/verification-summary.json' | ConvertFrom-Json
$run = Join-Path 'docs/evidence/editor-0.9.16' ('recheck-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $run | Out-Null
foreach ($stage in $summary.commandResults) {
  $exe = $stage.executable
  $arguments = @($stage.arguments)
  $log = Join-Path $run ($stage.name + '.utf8.log')
  $ErrorActionPreference = 'Continue'
  & $exe @arguments 2>&1 | ForEach-Object { $_.ToString() } | Set-Content -Encoding UTF8 -LiteralPath $log
  $code = $LASTEXITCODE
  $ErrorActionPreference = 'Stop'
  if ($code -ne 0) { throw ($stage.name + ": exit " + $code) }
}
```

现有样例及归档可只读校验：

```powershell
& 'C:/Users/Administrator/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/python.exe' -B `
  'docs/evidence/editor-0.9.16/verify_unit_images_samples.py' `
  --samples 'docs/evidence/editor-0.9.16/unit-images-samples/unit-images-20261205T032718446614Z-9f9493a' `
  --archive 'docs/evidence/editor-0.9.16/watchface-maker-0.9.16-unit-images-candidates.zip'
```

生成另一批样例时，只给完整模型套件设置 MAKER_UNIT_IMAGE_SAMPLE_DIR 到全新的目录；测试成功后发布唯一子目录。不要对现有 ZIP 再次使用 --create-archive。

## 尚未验收

EXIF 6/8 的非方形 JPEG 尺寸交换被一致拒绝，未自动归一化。未直接补测按住 opacity 指针打开单位面板，以及恰为 8,000,000/8,000,001 像素及编辑器 readAsset 计数用例；30/31 张 512² 和共享去重预算已有测试。Android 选择器、字体、性能和设备固件验收均延后。六机型 deviceValidated=false；只有 band8pro/band9pro/band10 候选，Band8 仅诊断，Band9/11 禁用。

最终链接、55 个测试输入、92 个 Maker 文件及 904 项基线保护由 [交付审计脚本](<audit_release.py>) 只读核对；结果保存在机器摘要所列的审计产物中。
