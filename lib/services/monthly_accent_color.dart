import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// 月度洞察页面的动态点缀色与习惯可读前景色工具。
///
/// 无照片或极端低饱和照片统一回退至荔枝暖桃棕；任意派生色均强制通过
/// WCAG 4.5:1 对比度校准，确保副题、引语、章节符号与习惯标签清晰可读。
class MonthlyAccentColor {
  MonthlyAccentColor._();

  static const Color fallbackLight = Color(0xFF935A50);
  static const Color fallbackDark = Color(0xFFE5A99F);

  static Color fallbackFor(Brightness brightness) =>
      brightness == Brightness.dark ? fallbackDark : fallbackLight;

  /// 计算 WCAG 2.1 相对对比度。
  static double contrastRatio(Color foreground, Color background) {
    final a = foreground.computeLuminance();
    final b = background.computeLuminance();
    final lighter = a > b ? a : b;
    final darker = a > b ? b : a;
    return (lighter + 0.05) / (darker + 0.05);
  }

  /// 在保持原色相与温和饱和度的前提下，校准亮度使对比度达到 [minRatio]。
  static Color ensureContrast(
    Color baseColor, {
    required Color background,
    required Brightness brightness,
    double minRatio = 4.5,
  }) {
    if (contrastRatio(baseColor, background) >= minRatio) {
      return baseColor;
    }
    final hsl = HSLColor.fromColor(baseColor);
    final isDark = brightness == Brightness.dark;
    final startLightness = isDark
        ? hsl.lightness.clamp(0.68, 0.84).toDouble()
        : hsl.lightness.clamp(0.32, 0.44).toDouble();
    final stepDir = isDark ? 1 : -1;

    var best = hsl.withLightness(startLightness).toColor();
    var bestRatio = contrastRatio(best, background);
    if (bestRatio >= minRatio) return best;

    for (var step = 1; step <= 70; step++) {
      final nextL = (startLightness + stepDir * step * 0.01)
          .clamp(0.05, 0.96)
          .toDouble();
      final candidate = hsl.withLightness(nextL).toColor();
      final ratio = contrastRatio(candidate, background);
      if (ratio > bestRatio) {
        best = candidate;
        bestRatio = ratio;
      }
      if (ratio >= minRatio) return candidate;
    }

    return best;
  }

  /// 为习惯配置色派生适合在纸面背景显示的同色系可读前景色（图标与名称共用）。
  static Color habitForeground(
    Color configuredColor, {
    required Color background,
    required Brightness brightness,
  }) {
    return ensureContrast(
      configuredColor,
      background: background,
      brightness: brightness,
    );
  }

  /// 从主图字节中提取低饱和、可读的月度点缀色；失败或近灰图像回退荔枝暖桃棕。
  static Future<Color> extractFromImageBytes(
    Uint8List bytes, {
    required Brightness brightness,
    required Color background,
  }) async {
    try {
      final codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 24,
        targetHeight: 24,
      );
      try {
        final frame = await codec.getNextFrame();
        try {
          final byteData = await frame.image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          if (byteData == null) return fallbackFor(brightness);
          final color = _sampleDominantColor(byteData.buffer.asUint8List());
          if (color == null) return fallbackFor(brightness);
          return normalizeExtractedAccent(
            color,
            brightness: brightness,
            background: background,
          );
        } finally {
          frame.image.dispose();
        }
      } finally {
        codec.dispose();
      }
    } catch (_) {
      return fallbackFor(brightness);
    }
  }

  /// 将原始采样色收敛为低饱和温和色调并完成对比度校准（同步函数便于单元测试）。
  static Color normalizeExtractedAccent(
    Color sampled, {
    required Brightness brightness,
    required Color background,
  }) {
    final hsl = HSLColor.fromColor(sampled);
    if (hsl.saturation < 0.08) {
      return ensureContrast(
        fallbackFor(brightness),
        background: background,
        brightness: brightness,
      );
    }
    final isDark = brightness == Brightness.dark;
    final mutedSat = hsl.saturation.clamp(0.24, isDark ? 0.46 : 0.40).toDouble();
    final muted = hsl.withSaturation(mutedSat).toColor();
    return ensureContrast(
      muted,
      background: background,
      brightness: brightness,
    );
  }

  static Color? _sampleDominantColor(Uint8List rgba) {
    if (rgba.length < 4) return null;
    double rSum = 0;
    double gSum = 0;
    double bSum = 0;
    double weightSum = 0;

    for (var i = 0; i + 3 < rgba.length; i += 4) {
      final a = rgba[i + 3];
      if (a < 128) continue;
      final r = rgba[i].toDouble();
      final g = rgba[i + 1].toDouble();
      final b = rgba[i + 2].toDouble();

      final maxC = r > g ? (r > b ? r : b) : (g > b ? g : b);
      final minC = r < g ? (r < b ? r : b) : (g < b ? g : b);
      final luma = (0.299 * r + 0.587 * g + 0.114 * b) / 255.0;
      // 跳过纯黑阴影与过曝高光，避免采样偏灰或过曝
      if (luma < 0.10 || luma > 0.92) continue;

      final sat = maxC <= 0 ? 0.0 : (maxC - minC) / maxC;
      final weight = 0.2 + sat * 1.8;
      rSum += r * weight;
      gSum += g * weight;
      bSum += b * weight;
      weightSum += weight;
    }

    if (weightSum <= 0) return null;
    return Color.fromARGB(
      255,
      (rSum / weightSum).round().clamp(0, 255),
      (gSum / weightSum).round().clamp(0, 255),
      (bSum / weightSum).round().clamp(0, 255),
    );
  }
}
