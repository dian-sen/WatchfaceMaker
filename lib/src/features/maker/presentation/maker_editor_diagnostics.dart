import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../domain/maker_domain.dart';
import 'maker_fonts.dart';

/// Layout checks use the same font and single-line rendering as MakerCanvas.
/// They describe an editable project, not device firmware compatibility.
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
    MakerComponentType.battery => ['0%', '88%', '100%'],
    MakerComponentType.steps => ['0', '888888', '999999'],
    MakerComponentType.text => [c.text],
    _ => [],
  };
  static Size measure(MakerComponent c) {
    double width = 0, height = 0;
    for (final value in samples(c)) {
      final painter = TextPainter(
        text: TextSpan(
          text: value,
          style: TextStyle(
            fontSize: c.style.fontSize,
            fontFamily: MakerFonts.resolve(c.style.fontFamily),
            height: 1,
            fontWeight: c.style.bold ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      width = math.max(width, painter.width);
      height = math.max(height, painter.height);
      painter.dispose();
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
        final size = measure(c);
        if (size.width > c.rect.width + .5 ||
            size.height > c.rect.height + .5) {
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
      final size = measure(c);
      final scale = math.min(
        c.rect.width / math.max(1, size.width),
        c.rect.height / math.max(1, size.height),
      );
      final fontSize = math.min(
        c.style.fontSize,
        (c.style.fontSize * scale * .98).floorToDouble(),
      );
      if (fontSize < 8 || fontSize == c.style.fontSize) return null;
      return c.copyWith(style: c.style.copyWith(fontSize: fontSize));
    }
    return null;
  }
}
