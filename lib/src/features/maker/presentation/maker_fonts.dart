import 'package:flutter/services.dart';

/// Sans digits use packaged font bytes in editor, diagnostics and raster export.
/// Legacy serif/monospace and CJK glyphs retain platform fallback; no bundled
/// CJK font or cross-platform identity is claimed for those glyphs.
abstract final class MakerFonts {
  static String resolve(String family) =>
      family == 'sans' ? 'MakerSans' : family;

  /// Widget tests do not automatically load fonts from pubspec.yaml.
  static Future<void> loadForTests() async {
    final loader = FontLoader('MakerSans')
      ..addFont(rootBundle.load('assets/fonts/maker/Roboto-Regular.ttf'))
      ..addFont(rootBundle.load('assets/fonts/maker/Roboto-Bold.ttf'));
    await loader.load();
  }
}
