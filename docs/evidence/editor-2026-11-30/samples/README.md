# Watchface Maker 编辑器验证样例 · 2026-11-30

源码版本 0.9.3+18，Flutter 3.47.9 / Dart 3.13.7。三份样例验证照片取景、透明度、文字对齐、浮点边界及动态时分/日期/电量/步数。它们是合成测试工程，未经过手环安装和固件运行验证。

| 目标 | 可导入工程 | 实际 BIN 解码预览 | 校验报告 |
|---|---|---|---|
| Band 8 Pro | [工程](band8pro/sample.project.json) | [PNG](band8pro/133395244.band8pro.candidate.bin.preview.png) | [报告](band8pro/133395244.band8pro.candidate.bin.report.json) |
| Band 9 Pro | [工程](band9pro/sample.project.json) | [PNG](band9pro/453665640.band9pro.candidate.bin.preview.png) | [报告](band9pro/453665640.band9pro.candidate.bin.report.json) |
| Band 10 | [工程](band10/sample.project.json) | [PNG](band10/173156943.band10.candidate.bin.preview.png) | [报告](band10/173156943.band10.candidate.bin.report.json) |

每个目录包含工程 JSON、候选 BIN、完整画布 PNG、BIN 内嵌预览 PNG 与报告。工程中的 embeddedAssets 已包含照片，可通过 Maker 的“导入作品”重新打开。生成测试实际导入新仓库、重读素材并渲染比对像素，不依赖生成时临时目录。

初始模拟值：09:09、2024-02-28、电量 9%、步数 9。调整模拟数据只改变当前渲染的 PNG，不会修改已经生成的 BIN、内嵌预览、报告或哈希。

| 目标 | BIN 文件 | 字节数 | SHA-256 |
|---|---|---:|---|
| Band 8 Pro | [候选](band8pro/133395244.band8pro.candidate.bin) | 324858 | 782ded3fd39e43576c2b011f316eb5ac675a7f3300008b6b14fb4e63d03214de |
| Band 9 Pro | [候选](band9pro/453665640.band9pro.candidate.bin) | 324858 | 223916436858c6cbdb657cf19cb8e5e9b2a06684cc0d0f27d8d8e4c582da0df4 |
| Band 10 | [候选](band10/173156943.band10.candidate.bin) | 463105 | 2c0adf83a57998160b662d8dfdf78418b86d8208aa312463941e49db1e889e48 |

候选报告均为 candidateOnly=true、deviceValidated=false。Maker 保留安装隔离；Band 8 仅诊断，Band 9/11 不生成候选。此压缩包不含 APK。

如需从源码再生成，在项目根目录设置 MAKER_RENDER_SAMPLE_DIR 为输出目录，运行：

```text
flutter test --no-pub --reporter expanded test/features/maker/maker_render_consistency_test.dart
```

Windows 开启代理时保留 NO_PROXY/no_proxy=127.0.0.1,localhost。其他复现环境及软件测试限制见项目 docs/editor-verification-2026-11-30.md。
