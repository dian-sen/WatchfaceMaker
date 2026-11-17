# 阶段2：最小编译链路证据与门槛

产品迭代版本0.9.1+16；延续独立Maker仓库，不改Studio。当前目标是验证可在Android执行的纯Dart格式编译核心，未宣称完成9/9Pro可安装表盘。

## 已实现候选核心

compiler/MakerNativeCompiler使用明确RGBA输入（背景包含冒号、预览、0–9十张等大数字图），生成单normal face的背景及两个真实动态小时/分钟数字组件，数据源0811/1011。保留MIT来源与完整许可。不把时间截图冒充动态时间。未接通UI/安装队列，实验文件名为 *.experimental.face。支持严格字段、资源限额、元数据、坐标、引用和保留字节校验；未知参数/脚本拒绝。输入画布尺寸仅为资源尺寸，不能证明设备适配。

参考：utsabfdahal/band10-toolkit，固定015545f7cacfe8904812da438b950933e3937b9a，MIT。其README宣称Band10 native已通过Notify真机渲染，但docs/limitations.md仍写未真机，文档冲突保留；9/9Pro没有充分实测证据，不能外推。来源源码的header固定0x800/单style，需按目标固件继续验证。

## 独立交叉检查

本地严格reader按不同代码路径验证每个区段与保留字段。另在固定上游源码下独立运行inspectWatchFace读取Maker输出：magic5aa53412、single face/style、preview offset456，识别background+hour/minute两数字组件，无warnings。输出尺寸192×490候选762732 bytes。图像未压缩BGRA；尚需独立图像像素解码与更完整golden对照。TypeScript解析成功不等同固件接受。

## 九系列公开样本

来源：https://github.com/hassan-xsf/band-face-pack，研究提交9a61d99d76dffb78145c61864ce53aa40013de79；v1.0.0 Calculator发布资产，代码MIT，字体/示例素材分别见THIRD_PARTY_NOTICES。样本仅在研究目录保存，不随产品重分发。

- calculator_band9.face：53172 bytes，SHA256 d431899c6d25872ccbd0d622c5e923246f8a4ac9550479ca605b043f7fffdf2a。
- calculator_band9pro.face：65620 bytes，SHA256 88ee5ee544c5a4fe66141ce81b6ae490f10c7645ec7b1fd1c8f35a48bcd74692。

两样本magic5aa53412、flags0x800、faceCount1、styleCount0。与候选styleCount1不同；这些是Lua包，因此不能只按该差异修成0并宣称静态widget正确。需要许可清晰的同机型静态数字样本或官方格式证据，继续比较数据源、部件flag、图片编码/透明语义、styleCount及保留字段。

## UI回归修复

照片变为纯色后，缓存按可见引用释放；撤销/重做曾未重新加载恢复的照片。本轮在修改与历史切换时同步资源，新增照片改色→撤销的UI回归。保留工程BIN unavailable提示。

## 下一门槛

1. 独立上游像素decoder与golden全字节比较，补充损坏和资源预算测试。
2. 已知9/9Pro静态样本语义检查，明确哪些字段来自证据、哪些仍假设。
3. 把IR仅支持子集光栅化为编译输入，任何不支持组件阻断导出；不静默丢弃。
4. 最后才接实验UI并申请具体机型真机验证，记录地区/NFC/固件/安装器版本，先最小包再图像。

本轮不安装APK、不刷写手环；版本递增不代表兼容性认证。原0.9.0+15的成功CI不能替代本轮新CI，待本轮通过后单列交付摘要与证书。
