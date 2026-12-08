// Model facts independently transcribed from public format research, not source
// copied from an unlicensed parser. See MakerBinCompiler for MIT attribution.
// https://github.com/ooflet/Mi-Create/blob/main/src/utils/data.py
// https://github.com/ooflet/Mi-Create/blob/main/src/data/preview_sizes.json

/// A bounded experimental static-BIN target, never a hardware certification.
final class MakerBinTarget {
  const MakerBinTarget._({
    required this.id,
    required this.title,
    required this.width,
    required this.height,
    required this.previewWidth,
    required this.previewHeight,
    required this.canExport,
    required this.canSerialize,
    required this.canRecognize,
    required this.limitation,
    required this.deviceType,
    required this.headerFlag,
    required this.styleCount,
    this.compressedImages = true,
    this.listLengthExcludesTable = false,
  });

  final String id, title, limitation;
  final int width, height, previewWidth, previewHeight;
  final bool canExport, canSerialize, canRecognize;

  /// FPRJ authoring enum. This is NOT the BIN header flag.
  final int deviceType;
  final int headerFlag, styleCount;
  final bool compressedImages, listLengthExcludesTable;

  /// Application safety budgets, not published firmware limits.
  static const maxPackageBytes = 3584 * 1024;
  static const maxDecodedBytes = 8 * 1024 * 1024;
  static const supportedSources = <String>{
    'hour',
    'minute',
    'second',
    'year',
    'month',
    'day',
    'battery',
    'steps',
  };

  static const _experimental =
      '实验性静态 BIN；仅图片及时间（含秒）、日期、电量、步数数字控件；'
      '不含 AOD、Lua、动画和应用跳转。尚未真机验证。'
      '3.5MiB 是本软件安全预算，不是设备容量上限。';

  static const all = <MakerBinTarget>[
    MakerBinTarget._(
      id: 'band8',
      title: '小米手环 8',
      width: 192,
      height: 490,
      previewWidth: 122,
      previewHeight: 310,
      deviceType: 9,
      headerFlag: 0x701,
      styleCount: 0,
      compressedImages: false,
      canExport: false,
      canSerialize: true,
      canRecognize: true,
      limitation:
          '暂不导出：Mi Create 的 Band 8 作者文档要求时间每位数字单独作为数字组件/图片列表，'
          '与本工具共享的 HH:mm 两位数字布局不兼容。结构序列化与识别仅供诊断和回归验证；'
          '此分支也未经过真机验证。',
    ),
    MakerBinTarget._(
      id: 'band8pro',
      title: '小米手环 8 Pro',
      width: 336,
      height: 480,
      previewWidth: 230,
      previewHeight: 328,
      deviceType: 11,
      headerFlag: 0x800,
      styleCount: 1,
      canExport: true,
      canSerialize: true,
      canRecognize: true,
      limitation: _experimental,
    ),
    MakerBinTarget._(
      id: 'band9',
      title: '小米手环 9',
      width: 192,
      height: 490,
      previewWidth: 122,
      previewHeight: 310,
      deviceType: 366,
      headerFlag: 0x800,
      styleCount: 1,
      canExport: false,
      canSerialize: false,
      canRecognize: false,
      limitation:
          '暂不导出：N66 的高色数图片使用专有 sign=6 三字节编码，'
          '现有编码器未实现经可信样本验证的该分支；不能用通用 BGRA 冒充。',
    ),
    MakerBinTarget._(
      id: 'band9pro',
      title: '小米手环 9 Pro',
      width: 336,
      height: 480,
      previewWidth: 230,
      previewHeight: 328,
      deviceType: 367,
      headerFlag: 0x800,
      styleCount: 1,
      listLengthExcludesTable: true,
      canExport: true,
      canSerialize: true,
      canRecognize: true,
      limitation: _experimental,
    ),
    MakerBinTarget._(
      id: 'band10',
      title: '小米手环 10',
      width: 212,
      height: 520,
      previewWidth: 212,
      previewHeight: 520,
      deviceType: 466,
      headerFlag: 0x800,
      styleCount: 1,
      canExport: true,
      canSerialize: true,
      canRecognize: true,
      limitation: _experimental,
    ),
    MakerBinTarget._(
      id: 'band11',
      title: '小米手环 11',
      width: 212,
      height: 520,
      previewWidth: 212,
      previewHeight: 520,
      deviceType: 466,
      headerFlag: 0x800,
      styleCount: 1,
      canExport: false,
      canSerialize: false,
      canRecognize: false,
      limitation:
          '暂不导出：公开 Band 11 项目验证的是 Lua 文件容器；'
          '不能据此确认本原生静态控件 BIN 子集兼容。',
    ),
  ];

  static MakerBinTarget byId(String id) {
    for (final target in all) {
      if (target.id == id) return target;
    }
    throw FormatException('Unknown maker BIN target: $id');
  }
}
