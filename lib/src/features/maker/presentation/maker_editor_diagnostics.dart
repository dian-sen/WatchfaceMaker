import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../domain/maker_domain.dart';
import 'maker_text_metrics.dart';

/// Layout checks share text and native digit-cell geometry with raster export.
/// Unsupported formats retain editable string checks, not firmware eligibility.
abstract final class MakerEditorDiagnostics {
  static List<String> samples(MakerComponent c) => switch (c.type) {
    MakerComponentType.time => [
      for (var h = 0; h < 24; h++)
        c.displayText(now: DateTime(2026, 12, 31, h, 58, 58)),
      c.displayText(now: DateTime(2026, 12, 31, 23, 59, 59)),
    ],
    MakerComponentType.date => [
      for (var m = 1; m <= 12; m++) c.displayText(now: DateTime(2026, m, 28)),
    ],
    MakerComponentType.seconds => ['00', '08', '58', '59'],
    MakerComponentType.battery => ['0%', '88%', '100%'],
    MakerComponentType.steps => ['0', '888888', '999999'],
    MakerComponentType.text => [c.text],
    _ => [],
  };
  static Size measure(MakerComponent c) {
    final number = MakerTextMetrics.numberLayout(c, editingOnly: true);
    if (number != null) {
      try {
        return number.size;
      } finally {
        number.dispose();
      }
    }
    double width = 0, height = 0;
    for (final value in samples(c)) {
      final painter = MakerTextMetrics.text(c, value);
      try {
        final size = MakerTextMetrics.textSize(c, painter);
        width = math.max(width, size.width);
        height = math.max(height, size.height);
      } finally {
        painter.dispose();
      }
    }
    return Size(width, height);
  }

  static List<MakerDiagnostic> inspect(WatchfaceProject project) {
    final issues = MakerDiagnostics.inspect(project).toList();
    final assets = {for (final a in project.assets) a.id: a};
    for (final c in project.components.where((c) => c.visible)) {
      if (!c.style.fontSize.isFinite ||
          !c.rect.width.isFinite ||
          !c.rect.height.isFinite ||
          c.rect.width <= 0 ||
          c.rect.height <= 0) {
        continue;
      }
      final sample = samples(c);
      if (sample.isNotEmpty) {
        try {
          final size = measure(c);
          if (size.width > c.rect.width || size.height > c.rect.height) {
            issues.add(
              MakerDiagnostic(
                code: 'text_overflow',
                severity: MakerDiagnosticSeverity.warning,
                componentId: c.id,
                message:
                    '文字可能被裁切：内容约 ${size.width.ceil()}×${size.height.ceil()}，组件框 ${c.rect.width.round()}×${c.rect.height.round()}。',
              ),
            );
          }
        } on FormatException {
          // MakerDiagnostics already reports malformed rotation values.
        }
      }
      if (c.type == MakerComponentType.text && c.text.trim().isEmpty) {
        issues.add(
          MakerDiagnostic(
            code: 'empty_text',
            severity: MakerDiagnosticSeverity.warning,
            componentId: c.id,
            message: '文字内容为空，点击后可填写。',
          ),
        );
      }
      final asset = assets[c.assetId];
      if (asset != null &&
          (c.type == MakerComponentType.background ||
              c.type == MakerComponentType.image)) {
        try {
          final source = c.crop.sourceRect(
            sourceWidth: asset.width.toDouble(),
            sourceHeight: asset.height.toDouble(),
            targetWidth: c.rect.width,
            targetHeight: c.rect.height,
          );
          if (source.width < c.rect.width || source.height < c.rect.height) {
            issues.add(
              MakerDiagnostic(
                code: 'image_upscaled',
                severity: MakerDiagnosticSeverity.warning,
                componentId: c.id,
                message: '取景区域像素偏少，放大后可能模糊；可减小缩放或换清晰图片。',
              ),
            );
          }
        } on FormatException {
          /* Core validation reports the malformed crop. */
        }
      }
    }
    return List.unmodifiable(issues);
  }

  static MakerComponent? repair(WatchfaceProject p, MakerDiagnostic issue) {
    final c = p.components.where((c) => c.id == issue.componentId).firstOrNull;
    if (c == null || c.locked) return null;
    if (issue.code == 'out_of_bounds') {
      final w = c.rect.width.clamp(.01, p.profile.width.toDouble()).toDouble();
      final h = c.rect.height
          .clamp(.01, p.profile.height.toDouble())
          .toDouble();
      return c.copyWith(
        rect: MakerRect(
          x: c.rect.x.clamp(0, p.profile.width - w).toDouble(),
          y: c.rect.y.clamp(0, p.profile.height - h).toDouble(),
          width: w,
          height: h,
        ),
      );
    }
    if (issue.code == 'text_overflow') {
      if (!c.style.fontSize.isFinite || c.style.fontSize <= 8) return null;
      // Native cells are rounded per glyph. A proportional estimate can still
      // overflow at the next rounding boundary, so test each readable size.
      // The candidate font range bounds this search to at most 113 sizes.
      for (
        var fontSize = math.min(120, c.style.fontSize.ceil() - 1);
        fontSize >= 8;
        fontSize--
      ) {
        final candidate = c.copyWith(
          style: c.style.copyWith(fontSize: fontSize.toDouble()),
        );
        final size = measure(candidate);
        if (size.width <= c.rect.width && size.height <= c.rect.height) {
          return candidate;
        }
      }
      return null;
    }
    return null;
  }
}
