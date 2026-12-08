# 2026-11-30 编辑器修复与验证记录

本轮接手基础制作链路：照片、文字、动态数字 → 编辑画布 → PNG → 实际候选 BIN 解码预览。保留 Flutter；源码版本为 `0.9.3+18`，按既定安排延后 APK 打包。

## 修复范围

- 照片缓存依据原图中的实际取景范围与组件尺寸解码；改变取景、拖动结束、调整图片框或提交保存时刷新。整份可见工程先规划需求，在分配前检查 8,000,000 像素预算，串行执行并先缩后扩。此预算针对常驻照片缓存，不是引擎峰值内存的保证。
- 数字诊断、自动缩小字号与候选光栅化共用十张数字资源的整数单元度量，覆盖时分、三种日期、电量和步数；分隔符与单位计入宽高。静态文字按实际逻辑框判断容纳。
- 静态和数字组件按左、上、右、下四个边界量化，修复浮点框贴右/下边时凭空多出一像素的问题；真实越界仍拒绝。
- 测试里的模拟安装消费者现在显式释放暂存文件租约，再删除临时目录；保留选中设备固定与无目标拒绝的全部断言。

源码和回归入口见 [编辑器对照与修复](editor-comparison-and-repairs.md)。

## 实际执行环境与结果

最终结果：**Flutter 230 项通过、3 项因缺少私有样本跳过、0 项失败**（非 UI 194 + UI 36）；Python 工具测试 7 项通过。源码与测试的两组静态分析均无诊断，13 个变更文件格式检查通过。

在 Windows 上调用 `D:/WatchfaceTools/flutter/bin/flutter.bat`。实际 SDK：Flutter **3.47.9 stable**，提交 `c197ca5199e9ee5661e865596c9c07294dfab51c`；Dart **3.13.7**。该目录来自归档解压，没有 Git 元数据。没有切换框架、修改依赖源代码或锁文件。

| 检查 | 结果 | 范围与证据 |
|---|---|---|
| 首轮非 UI 回归 | 192 通过、3 跳过、2 失败 | 两个失败均为 Windows 临时目录删除时 errno=32；原因是模拟消费者未释放文件租约。见 [首轮日志](evidence/editor-2026-11-30/non-ui-tests.utf8.log) |
| 队列修复后单文件回归 | 3 通过，退出码 0 | [队列测试](../test/features/resources/services/watchface_queue_target_test.dart)；两种异步读入时固定目标，以及无选中目标不能回退到已配对设备 |
| 最终非 UI 回归 | **194 通过、3 跳过、0 失败；退出码 0** | Maker 非 UI 与安装隔离共 29 个测试文件；[最终日志](evidence/editor-2026-11-30/non-ui-tests-final.utf8.log) |
| 最终 UI 回归 | **36 通过、0 失败；退出码 0** | 三机型候选生成/保存、七个模拟控件、真实 PNG 缓存/取景/像素与缓存预算；[UI 日志](evidence/editor-2026-11-30/ui-tests-final.utf8.log) |
| 最终源码静态分析 | 12 个目标无诊断，退出码 0 | Maker 源码目录、安装隔离相关源码及队列测试；[分析日志](evidence/editor-2026-11-30/source-analysis-final.utf8.log) |
| 最终测试静态分析 | 9 个目标无诊断，退出码 0 | 全部 Maker 测试和安装隔离测试；[测试分析日志](evidence/editor-2026-11-30/test-analysis-final.utf8.log) |
| 本轮变更文件格式检查 | 13 个文件、0 处变化，退出码 0 | 使用 `dart format --output=none --set-exit-if-changed`；[格式日志](evidence/editor-2026-11-30/format-final.utf8.log) |
| Python 工具测试 | 7 通过 | `audit_n67_runtime_test.py` 5 项，`verify_maker_identity_test.py` 2 项；后者是身份工具单元测试，不是对新 APK 的检验 |
| 三机型样例 | 已生成并核对 | BIN 的 SHA-256/长度与报告一致；PNG 尺寸正确；工程照片内嵌数据的长度与 SHA-256 一致 |
| APK / Android 原生选择器 / 手环固件 | 本轮未执行 | 未构建、安装或发布；所有目标 `deviceValidated=false` |

新增的三项照片交互使用真实 2000×2000 PNG：宽高滑块缩小再放大时，缓存分辨率在进入预览前依次为 480²→24²→336²→480²；将高倍取景从 A 转移到 C 时，总缓存像素为 7,603,200→4,147,200→7,603,200；第三张直接放大到超预算时，显示拒绝提示，原缓存保持不变且仓库读取次数不增加。原有 1600×1600 条纹图经 4 倍取景导出 BIN 的像素一致性用例也通过。

三个跳过项需要私有 Band 9 Pro 真机文件（1 项）和私有 Studio 控制样本（2 项）。公开合成样例、独立字节检查和像素往返不能替代这三项，也不能推导手环安装成功。没有运行外部闭源工具或对本轮产物做额外的第三方 GUI 验证。

### Windows 测试依赖恢复

原先 `wasm_run` 的官方预编译 DLL 未完整下载。本轮只恢复官方 hook 生成缓存，由 hook 按清单验证 tag、源码指纹、字节长度、SHA-256 和 PE/x64；没有绕过校验，没有改包源码。官方 hook 无外部 DLL 路径覆盖参数，缓存目录由实际 hook 输入决定。

| 校验项 | 值 |
|---|---|
| 发布 tag | `wasm_run-v0.2.0-ob-patch.1` |
| DLL 大小 | 10,148,352 字节 |
| DLL SHA-256 | `649221375f61ec464ac3510d6afc65b9a52877e98f024baa6d83991f8296f8b0` |
| 发布清单 SHA-256 | `8cd669ca54c358113e72660c6de371457a5741408c466ee8f9e804cf1fd95bd9` |
| sourceFingerprint | `ce0591df52da10fdba2683f05510ee5e8a221681311edfcf374fd31a78119b5f` |

保留 `NO_PROXY` / `no_proxy=127.0.0.1,localhost`。首次 hook 通过后仍出现 `HttpException: Connection closed before full header was received`，目标是 Flutter tester 的 loopback 地址；排除本地代理后最小取景测试 2 项通过。不要在复现前清理已核实的生成缓存，也不要设置 `WASM_RUN_BUILD_FROM_SOURCE=1`。

## 复现步骤

从项目根目录运行，下列路径对应本机 SDK。其他机器应使用同一 Flutter 版本/提交，安装锁定依赖后使用自己的绝对路径。没有 Git 元数据的归档副本不能直接运行子模块命令；Android 构建和子模块验收另行进行。

~~~powershell
$env:Path='D:/WatchfaceTools/flutter/bin;D:/WatchfaceTools/mingit/cmd;'+$env:Path
$env:PUB_CACHE='D:/WatchfaceTools/pub-cache'
$env:NO_PROXY='127.0.0.1,localhost'
$env:no_proxy='127.0.0.1,localhost'
flutter --version

# 逐个测试文件验证 Maker（含 UI）
flutter test --no-pub --concurrency=2 --reporter expanded test/features/maker

# 相关安装隔离回归，使用模拟传输，不连接蓝牙
$installTests=@(
  'test/device/core/watchface_install_payload_test.dart'
  'test/device/xiaomi/xiaomi_watchface_install_system_test.dart'
  'test/device/xiaomi/xiaomi_mass_install_safety_test.dart'
  'test/device/xiaomi/xiaomi_spp_mass_install_safety_test.dart'
  'test/device/xiaomi/xiaomi_mass_packet_test.dart'
  'test/features/resources/services/research_watchface_install_guard_test.dart'
  'test/features/resources/services/watchface_queue_target_test.dart'
  'test/features/resources/services/resource_payload_analyzer_test.dart'
)
flutter test --no-pub --concurrency=2 --reporter expanded @installTests
~~~

生成样例只需运行渲染一致性文件，并显式给出输出目录：

~~~powershell
$env:MAKER_RENDER_SAMPLE_DIR=Join-Path $PWD 'docs/evidence/editor-2026-11-30/samples'
flutter test --no-pub --reporter expanded test/features/maker/maker_render_consistency_test.dart
Remove-Item Env:MAKER_RENDER_SAMPLE_DIR
~~~

该测试对三个目标分别生成工程、候选、完整画布 PNG、文件内缩略图 PNG 和报告；导入便携工程到新临时仓库，重读照片，再渲染比对像素。样例使用测试图案及内置 Roboto，意在暴露取景、透明度、整数边界和数值位数问题。

## 可重开的样例与候选文件

[完整样例压缩包](evidence/editor-2026-11-30/editor-samples-2026-11-30.zip) 含 16 个文件，已检查目录完整性；压缩包 SHA-256：`6bcb03dd637960c6edc77d01b1eed75fb986293d0d751efcf5aedd4b66802c7b`。

工程中的 `embeddedAssets` 已包含照片，可通过作品导入重新打开；无需访问生成时的临时目录。每份含背景、同一照片的多个取景、左/中/右文字、时分、年-月-日、电量与步数。初始模拟值为 09:09、2024-02-28、电量 9%、步数 9。

| 目标 | 工程 | 候选 BIN | 字节 | 完整画布 / 内嵌预览 |
|---|---|---|---:|---|
| Band 8 Pro | [工程](evidence/editor-2026-11-30/samples/band8pro/sample.project.json) | [候选](evidence/editor-2026-11-30/samples/band8pro/133395244.band8pro.candidate.bin) | 324858 | 336×480 / 230×328 |
| Band 9 Pro | [工程](evidence/editor-2026-11-30/samples/band9pro/sample.project.json) | [候选](evidence/editor-2026-11-30/samples/band9pro/453665640.band9pro.candidate.bin) | 324858 | 336×480 / 230×328 |
| Band 10 | [工程](evidence/editor-2026-11-30/samples/band10/sample.project.json) | [候选](evidence/editor-2026-11-30/samples/band10/173156943.band10.candidate.bin) | 463105 | 212×520 / 212×520 |

| 目标 | BIN SHA-256 |
|---|---|
| Band 8 Pro | `782ded3fd39e43576c2b011f316eb5ac675a7f3300008b6b14fb4e63d03214de` |
| Band 9 Pro | `223916436858c6cbdb657cf19cb8e5e9b2a06684cc0d0f27d8d8e4c582da0df4` |
| Band 10 | `2c0adf83a57998160b662d8dfdf78418b86d8208aa312463941e49db1e889e48` |

![Band 9 Pro 实际候选解码预览](evidence/editor-2026-11-30/samples/band9pro/453665640.band9pro.candidate.bin.preview.png)

候选资格只开启 **8 Pro、9 Pro、10**。Band 8 保留结构诊断，9/11 禁用；完整原因见 [机型矩阵](android-maker-implementation.md#3-兼容矩阵参考声明与本轮实测分开)。12 小时时间仅能编辑和预览；秒、任意数据源、TTF 导入、自定义数字图片表、AOD、动画和点击动作留在后续范围。中文及 legacy 字体由平台回退，尚无跨手机字形一致性结论。
