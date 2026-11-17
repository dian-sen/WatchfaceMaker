# 第二阶段小步迭代验收：0.9.1+16

产品提交f650d52，CI44086743515 completed/success，artifact14331675325。新增隔离的纯Dart最小native参考编译核心与严格检查器；动态hour/minute源0811/1011、未压缩BGRA资源，未接入IR光栅化或编辑器导出。仅格式研究，不是9/9Pro可安装功能。详见phase-2-evidence.md。

修复照片改纯色后撤销/重做缓存未恢复问题，新增UI回归。版本、CI产物和APK身份门槛同步0.9.1+16。

验证：重点静态分析无问题；193 Flutter测试通过（含新增5编译核心测试、1照片历史UI）；8ADB+3ABI+2身份工具测试通过；74JVM；Android debug APK构建、app/XMS单测与Lint均通过。独立上游TypeScript解析器读取候选包，无警告并识别动态源。真实九系列Lua样本结构对照已记录，不能代替静态widget兼容性验证。

APK：WatchfaceMaker-0.9.1-16-arm64-debug.apk；156083008 bytes。
SHA256：061ba8528a39e7bf1dd49d7a7e165474c0aee332dc12ba99781806703ce81ea0。
Google官方apksig9.0.1独立v2验签通过；ZIP CRC与13个ARM64库通过。
证书SHA256：0d662acf3c12b09fb75453e259f50aff0257dae3000325f3c8bfadd9b45efc4c。

注意：此debug证书与0.9.0测试版d2c03d…不同，不能覆盖安装。不得自动卸载或清数据；稳定更新需要另设长期签名。用户如需迁移先导出.wfproject工程，账号/密钥不纳入工程。当前没有执行安装、启动、清数据或手环刷写。

阶段2只完成编译核心与证据研究的一步，尚未完成9/9Pro固件验证、IR子集转编译输入、实验UI和真机闭环。后续先补独立像素decoder/golden及静态样本，再逐项开启能力；新机型不凭分辨率直接视为支持。
