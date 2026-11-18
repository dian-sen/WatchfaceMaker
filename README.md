# Watchface Maker

基于 [Watchface Studio / XiaomiWatchfaceInstaller](https://github.com/dian-sen/XiaomiWatchfaceInstaller) `9e7b9c6` 的独立 Flutter 表盘制作项目，继承 OronBox 及其他上游贡献与许可。面向小米手环 9、9 Pro 和后续机型，以小白友好的照片/模板编辑为主线。

## 与 Watchface Studio 共存

| 项目 | Watchface Studio | Watchface Maker |
|---|---|---|
| 仓库 | dian-sen/XiaomiWatchfaceInstaller | dian-sen/WatchfaceMaker |
| Android 包名 | dev.xiaom.watchfaceinstaller | dev.xiaom.watchfacemaker |
| 应用名称 | Watchface Studio | Watchface Maker |
| 最近测试 APK | 原项目独立维护 | 0.9.1+16；当前源码尚未重新打包 |
| 数据 | 原项目私有目录 | 新包私有目录，作品位于 support/projects |
| 构建 | 原项目签名发布链 | 独立验证工作流与明确标注的 debug 测试 APK |

两个应用可同时安装；此项目不修改原仓库，不自动迁移账号/密钥、不读取原 App 私有作品。源代码 namespace 保留 org.zxor.oronbox 以沿用原生类，安装身份由独立 applicationId 决定。系统 Provider authority 使用 applicationId。新私有链接使用 watchfacemaker scheme；原 OronBox verified web link 过滤器不注册。

## 首轮制作流程

选设备 → 选模板/照片 → 编辑 → 预览 → 保存/导出。编辑器默认背景、添加、样式、图层四个入口。支持Band9 192×490 / Band9Pro 336×480配置，模拟数据预览、工程保存和安全工程包导入导出。

**当前迭代的工程包和 PNG 不能安装到手环。** 新生成 BIN 的编译/真机能力通过独立门槛后才启用；旧有 BIN 工作台与设备安装工具保留，但不代表能安装编辑器工程。不能将源码中存在机型标识视为真机兼容保证。

现已加入图片选图/换图、拖动缩放取景、可修复编辑诊断，以及时间/日期/电量/步数/文字/图片的实验研究包导出。`.experimental.face`明确标注研究用途，目标固件未验证，请勿安装。61项Maker聚焦测试和固定参考解析/图像解码交叉验证通过，详见[基础功能完成记录](docs/basic-editor-progress.md)、[编译子集](docs/basic-export-subset.md)和[独立验证证据](docs/dynamic-evidence.md)。原始[迭代计划](docs/maker-iteration-plan.md)与[产品计划](docs/watchface-maker-product-plan.md)继续保留。

## 构建验证

固定 Flutter 3.47.9 / c197ca5199e9ee5661e865596c9c07294dfab51c、Java17、Android 35/36、BuildTools36.0.0、NDK28.2.13676358与CMake3.22.1。XMS库固定6483f939785e9c1dd011465d573931f669a6adab。

```sh
git submodule update --init --recursive
flutter pub get --enforce-lockfile
bash tool/ci_verify.sh
# 完整 Android 宿主
bash tool/ci_verify.sh --android
```

按用户要求，APK工作流已改为仅手动触发；日常采用本地逻辑/像素测试及必要的`maker-tests.yml`轻量静态/UI验证，不执行Android构建。基本功能与设备门槛完成后集中打包，打包前递增版本。手动完整工作流会运行继承回归/JVM/Lint并核验最终APK的包名、版本、标签、minSdk、ABI与签名，再上传artifact。新仓库不借用原项目签名Secrets；debug证书不作为长期稳定更新证书，不承诺不同CI运行间可覆盖升级。正式签名需另行持久配置，release构建仍要求显式提供签名，禁止默默使用debug key。

## 来源与许可

原项目的完整功能说明保存在 [Studio 基线文档](docs/studio-baseline-readme.md)。OronBox 来源、署名和附加条款见 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)、[ADDITIONAL-TERMS.md](ADDITIONAL-TERMS.md) 和 docs/oronbox-source.txt；既有许可证不因仓库拆分而改变。

本项目遵循 AGPL-3.0；完整文本见 [LICENSE](LICENSE)。保留所有上游署名和通知。未获授权的解析器源码与闭源编译器不纳入项目。
