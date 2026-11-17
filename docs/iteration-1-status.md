# Watchface Maker 首轮实现与验收

验收日期：2026-11-17。产品源码 edbbeea，基础 Studio 9e7b9c6；独立私有仓库 dian-sen/WatchfaceMaker。原仓库未修改。

## 成品

- 名称：Watchface Maker；包名 dev.xiaom.watchfacemaker；版本 0.9.0+15。
- 测试包：WatchfaceMaker-0.9.0-15-arm64-debug.apk，156082852 bytes。
- SHA-256：c5dac14d404a8bfc4aed3718de5d19fdcd5ec2cd41c479322d893722418c4a7e。
- debug 证书 SHA-256：d2c03dd7824d9b449d64bdc983ea081c6d160d61bcd4e16bcd4b81d82d75dc3f。
- GitHub Actions 44067710144 completed/success；产物 14322676267。
- 独立使用 Google apksig 9.0.1 验证 v2 签名成功；摘要匹配，ZIP CRC 与 13 个 ARM64 原生库 ELF 验收通过。CI 对最终 APK 包名、版本、label、minSdk26 与 ABI 校验通过。

## 已实现

Band9 192×490 / Band9Pro 336×480 机型配置；我的作品与照片/简约模板；背景、添加、样式、图层四入口；组件拖动、样式/图层、撤销/重做；800ms 自动保存及后台保存、异步保存快照保护；版本化 JSON 与含资源 .wfproject ZIP 导入/导出；模拟数据预览与原生尺寸 PNG；原子保存和上版恢复；受限 ZIP/图片验证。包名、私有目录、图标、品牌、scheme 与 CI 独立。

真实设备 BIN 编译明确 unavailable；工程 ZIP/JSON/PNG 不能安装到手环。既有 BIN 工具仍保留，不能据此推断新工程可安装。

## 验证结果

- 重点 Flutter 分析 No issues found；187 项 Flutter 测试通过，含15项maker领域/安全和5项maker UI。
- 8项ADB导出工具、3项ABI验证工具、2项新APK身份门槛测试通过。
- 窄Android API编译通过；74项独立JVM回归通过。
- ARM64 debug APK构建通过；app/XMS的Gradle单测、Lint均通过，BUILD SUCCESSFUL。
- APK下载后独立验签、SHA256与ZIP/ELF检查通过。设备安装、启动、文件选择器真实交互及手环刷入未执行。

本机 ARM64 Alpine 的 widget runner 连独立 stock counter 模板也会 stack overflow；远程 Ubuntu 使用相同固定 Flutter 版本的 UI 测试已通过，未通过忽略或跳过测试来解决。

## 本轮修复

1. 定位插件上游删除旧标签导致干净CI无法取回：封存原AGPL提交8beac631源码，保留LICENSE/UPSTREAM.md，使用本地路径依赖。
2. 图片A→B→A去重选择错误：按选中内容SHA查资产，不再用assets.last推断。
3. 图片预览内存：只加载可见引用资源、按画布目标解码并限制累计像素。
4. 自定义小尺寸画布滑块边界、通知/组件品牌修复。
5. 首页新增卡片后旧widget测试未滚动查找：补实际滚动，原断言保留。
6. Root扫描夹具pipefail泄漏及stdout限额被stderr清理错误覆盖：修正夹具并保留明确策略异常，新增确定性并发与边界测试；旧实现负向对照复现2项失败，修复后74项通过。

## 后续门槛

该产物是debug测试版，体积约149 MiB，证书不是长期发布签名策略，不承诺不同CI运行可覆盖升级。首次真机验证需检查Maker与Studio共存、编辑/后台恢复、照片/文件选择器、工程往返及PNG；不得为签名问题自动卸载或清数据。设备BIN后端须按9/9Pro具体地区/固件分别完成最小静态包构建、安装、切换、重启与卸载验证后启用。AOD/动画/交互/Lua逐项增加。当前不宣称实现真实设备表盘生成。
