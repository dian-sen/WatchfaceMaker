# 0.9.14+29 验证记录

日期：2026-12-04。范围为静态单行文字的顺时针四向旋转、固定框局部排版、工程持久化/交换、交互历史和三个实际候选 BIN 的资源与像素一致性。操作见[发布说明](<../../editor-0.9.14.md>)，精确测试清单见[回归范围](<regression-scope.json>)，结构化结果见[机器摘要](<verification-summary.json>)。

## 最终结果

| 分组 | 通过 | 跳过 | 失败 | 日志 |
| --- | ---: | ---: | ---: | --- |
| 34 个 Maker 非 UI + 8 个安装/资源关联文件 | 491 | 3 | 0 | [non-UI](<nonui-regression-current.utf8.log>) |
| 既有编辑器 UI，分片 0 | 28 | 1 | 0 | [UI 0](<legacy-ui-shard-0-current.utf8.log>) |
| 既有编辑器 UI，分片 1 | 29 | 0 | 0 | [UI 1](<legacy-ui-shard-1-current.utf8.log>) |
| 适配 UI | 13 | 0 | 0 | [适配](<adaptation-ui-current.utf8.log>) |
| 中心拖动、两种间距、数字选项和样式事务 UI | 104 | 0 | 0 | [样式](<style-gesture-ui-current.utf8.log>) |
| 旋转 UI | 20 | 0 | 0 | [旋转](<text-rotation-ui-current.utf8.log>) |
| **Flutter 合计** | **685** | **4** | **0** | [结构化数量](<test-suite-results.json>) |
| Python 工具 | 45 | 0 | 0 | [Python](<python-tool-current.utf8.log>) |

修正后的[Maker 分析](<analyze-corrected-current.utf8.log>)为 No issues found；[格式检查](<format-current.utf8.log>)为 84 个 Dart 文件、0 个变化。修正后的[两组专项复验](<rotation-targeted-corrected-current.utf8.log>)仍是 48 项通过（模型 28、UI 20）。

[初次专项日志](<rotation-targeted-current.utf8.log>)和[执行元数据](<targeted-command-result.json>)记录统一格式化、专项结果及启动限制。完整流水线中测试均通过，初轮分析对两个新测试报告 42 条风格提示；定向自动修正 37 处插值、花括号与冗余导入后，审查差异并重跑两组专项、分析及格式检查。保留[初轮命令结果](<regression-command-results.json>)、[初轮诊断](<analyze-current.utf8.log>)、[修正日志](<lint-fixes-current.utf8.log>)和[修正阶段结果](<corrective-command-results.json>)；最终以[九个通过阶段](<regression-command-results-final.json>)为准。专项 48 项和样例生成重跑的 28 项均不重复计入 Flutter 合计。

4 项可选跳过沿用此前范围：两个未配置的私有 Studio 历史样本、一个未配置的私有 Band9Pro 样本，以及未设置 MAKER_LAYOUT_EVIDENCE_DIR 的可选旧布局截图。旋转、候选生成和像素断言不因此跳过。该范围是全部 Maker 测试与列明的 8 个安装/资源关联文件，不代表完整继承仓库或 Android/设备验收。

## 回归内容与修复

[模型测试](<../../../test/features/maker/maker_text_rotation_test.dart>)有 28 项：严格 JSON 及旧默认值、所有非文字类型的非零角度拒绝、畸形角度诊断、历史/复制/36 对画布适配、真实磁盘保存/重开/恢复、含图 JSON 与工程 ZIP、独立 TextPainter 四向矩阵、三种对齐、裁剪/空文字/分数边界，以及三个真实候选 BIN。

[UI 测试](<../../../test/features/maker/maker_text_rotation_ui_test.dart>)有 20 项：真实角度选项与指针、同角度 no-op、先提交滑杆/画布手势、旧回调门禁、锁定/删除/撤销、离开标签再返回、预览忙状态、销毁、真实诊断修正、800 ms 磁盘保存及旧 IO 与最新编辑衔接。

审查发现无待提交手势时离开“样式”未使旧角度回调失效；已在实际标签切换时递增共享交互 revision。回归实际离开、等待、返回，再验证旧回调仍失效且新回调可用。畸形角度的 FormatException 则由编辑诊断收敛为 invalid_project，不吞掉原始工程错误。

## 唯一旋转样例与归档

[候选 ZIP](<watchface-maker-0.9.14-text-rotation-candidates.zip>)包含 **77 个文件、3 个候选 BIN、57 张 PNG**，共 304283 字节；[归档摘要](<text-rotation-archive-summary.json>)记录全部验收项。唯一生成目录的[manifest](<text-rotation-samples/text-rotation-2026-12-04T03-57-30.533920Z-61b5847baddbbce94f29e1dd5b868b6a/manifest.json>)记录实际版本 0.9.14+29、UTC 时间 2026-12-04T03:57:30.533920Z、完整 28/28 套件、75 个产物的 SHA/字节数和三个目标；另有 manifest 与候选 SHA 侧文件。只有全部断言和写入完成才发布该目录，[单次生成日志](<rotation-samples-current.utf8.log>)与[生成命令结果](<sample-command-result.json>)均保留。

归档 SHA-256：

    9b0bb34aac1964ef3dada3e2109e85a068eacc6c674bdfcb989d934a3b60fc80

[Band10 对照 PNG](<text-rotation-samples/text-rotation-2026-12-04T03-57-30.533920Z-61b5847baddbbce94f29e1dd5b868b6a/band10/comparison.oracle-left.actual-right.png>)左边是独立 oracle，右边是实际 BIN 解码预览。27 组产物对照的实际最大通道误差全部为 0；每通道最多 2/255 的允许值未被用于掩盖差异。

初次 Python 验收遇到 Windows 的 261 字符路径限制，比较图确实存在；校验器增加扩展路径读取后对同一批样例完成全部校验并独占创建 ZIP，没有重新生成或改写样例。保留[初次读取日志](<archive-validation-initial.utf8.log>)与[成功验收日志](<archive-validation-final.utf8.log>)。

每个目标包含四角 0°/90°/180°/270° 非对称文字、字距/粗体/alpha/不透明度、非破坏照片取景和独立秒数动态间距。实际/独立 oracle 各有完整、内嵌和静态资源 PNG，另含直接画布对照、编辑 PNG、原始资产、含图 JSON、可编辑工程 ZIP、报告及候选 SHA。直接画布按逻辑分数坐标绘制；候选资源按成对像素边界量化，两条路径分别比较适合自身几何的独立 oracle。

[样例验收脚本](<verify_text_rotation_samples.py>)检查精确文件集合、SHA/字节数、PNG CRC/真实解码/尺寸、四角工程语义、透明度/裁剪资产往返、报告机型/数字字段、manifest 与候选侧文件、独立像素及 ZIP CRC/逐字节读回。像素比较允许每通道最多 2/255 的量化误差，实际观测值会写入归档摘要。Python 不解析 BIN 格式，BIN 格式和实际资源读回由 Flutter 测试检查。

## 复现命令

在工程根目录使用既有 Flutter 3.47.9、Dart 3.13.7、Python 运行时与依赖缓存。完整命令正文见[回归命令记录](<run_verification.ps1>)；逐阶段的真实可执行路径、参数、UTC 起止时间、日志和退出码见[最终命令结果](<regression-command-results-final.json>)。日志显式 UTF-8，原生命令的普通 stderr 不会被误当作退出失败；非零退出码仍停止流水线。

本机禁止从未签名 ps1 加载脚本，第一次加载在任何测试前退出 1。实际执行使用已审查的相同命令正文，经命令工具直接运行；未改系统执行策略。复现时可把命令正文复制到获准的 PowerShell 会话。脚本拒绝覆盖既有日志，重复验证须使用新的日志目录/名称。

命令正文先清空所有 MAKER_* 样例环境变量，依次运行：

1. 34 个 Maker 非 UI 文件和 8 个安装/资源关联文件。
2. 既有编辑器 UI 的两个分片、适配 UI、中心拖动/两种间距/数字选项 UI、旋转 UI。
3. Python 工具回归、Maker 分析和 84 个 Dart 文件的无修改格式检查。

新样例的实际命令正文见[单次生成命令](<run_samples.ps1>)；只有该进程设置 MAKER_TEXT_ROTATION_EVIDENCE_DIR。该命令拒绝复用已存在的样例父目录或日志。已有样例应使用 Python 脚本只读验收，不再次运行生成器。

```powershell
$python = 'C:/Users/Administrator/.dsh/dsh-runtimes/dsh-primary-runtime/dependencies/python/python.exe'
& $python -B docs/evidence/editor-0.9.14/verify_text_rotation_samples.py 'docs/evidence/editor-0.9.14/text-rotation-samples/text-rotation-2026-12-04T03-57-30.533920Z-61b5847baddbbce94f29e1dd5b868b6a' --check-archive 'docs/evidence/editor-0.9.14/watchface-maker-0.9.14-text-rotation-candidates.zip'
```

## 保全与限制

[最终发布审计](<release-audit.json>)核对当前文档的本地链接/锚点、84 个 Maker Dart 文件的 SHA、锁文件/SDK 版本指纹、0.9.13 历史归档及其 manifest 指纹、UTF-8 日志与新归档哈希。审计方法见[检查脚本](<audit_release.py>)；<=0.9.13 的历史样例未重新生成。

六画布仍全部 deviceValidated=false；候选仅 Band8Pro/Band9Pro/Band10，Band8 只诊断，Band9/11 禁用。本轮无 Android 构建、APK、安装、发布或真机测试。桌面像素与 Widget 回归不替代 Android 字体、文件选择器、内存峰值或具体固件验收。
