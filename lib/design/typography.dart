/// 字体层：字族、字号阶梯、等宽数字、代码字体。
///
/// - 中文：跟随系统（下方 fallback 依次为 微软雅黑 / 苹方 / 思源黑体）
/// - 拉丁与界面文字：Inter（已打包进 assets/fonts）
/// - 动态数字：Inter + tabular figures（位数变化时不抖）
/// - 代码/日志：JetBrainsMono（已打包）
library;

import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

/// 字族名，必须和 pubspec.yaml 里声明的 family 一致
abstract final class MphFont {
  static const String ui = 'Inter';
  static const String mono = 'JetBrainsMono';

  /// 中文回退链：Inter 不含汉字，命中回退后由系统字体出字
  static const List<String> fallback = <String>[
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'PingFang SC',
    'Hiragino Sans GB',
    'Noto Sans CJK SC',
    'Source Han Sans SC',
    'Segoe UI',
    'Roboto',
  ];

  static const List<String> monoFallback = <String>[
    'Cascadia Mono',
    'Consolas',
    'Menlo',
    'DejaVu Sans Mono',
  ];
}

/// 字号与字重阶梯（页面标题 / 卡片标题 / 小节 / 正文 / 辅助 / 数字 / 按钮）
abstract final class MphTextSize {
  static const double pageTitle = 26;
  static const double pageTitleSmall = 22;
  static const double cardTitle = 17;
  static const double section = 14;
  static const double body = 12.5;
  static const double bodyLarge = 14;
  static const double caption = 11.5;
  static const double micro = 10.5;
  static const double numHero = 26;
  static const double numLarge = 22;
  static const double num = 15;
  static const double numSmall = 12.5;
  static const double button = 12.5;

  static const FontWeight regular = FontWeight.w400;
  static const FontWeight medium = FontWeight.w500;
  static const FontWeight semi = FontWeight.w600;
  static const FontWeight bold = FontWeight.w700;
}

/// 由令牌生成整套 TextTheme
abstract final class MphType {
  static TextStyle get _base => TextStyle(
    fontFamily: MphFont.ui,
    fontFamilyFallback: MphFont.fallback,
    color: MphPalette.text,
    height: 1.3,
  );

  static TextStyle _s(
    double size,
    FontWeight weight,
    Color color, {
    double? height,
  }) => _base.copyWith(
    fontSize: size,
    fontWeight: weight,
    color: color,
    height: height,
  );

  static TextTheme theme() {
    final t = MphPalette.text;
    final dim = MphPalette.textDim;
    final faint = MphPalette.textFaint;
    return TextTheme(
      displayLarge: _s(32, MphTextSize.bold, t),
      displayMedium: _s(28, MphTextSize.bold, t),
      displaySmall: _s(MphTextSize.pageTitle, MphTextSize.bold, t),
      headlineLarge: _s(MphTextSize.pageTitleSmall, MphTextSize.bold, t),
      headlineMedium: _s(20, MphTextSize.bold, t),
      headlineSmall: _s(MphTextSize.pageTitleSmall, MphTextSize.bold, t),
      titleLarge: _s(MphTextSize.cardTitle, MphTextSize.semi, t),
      titleMedium: _s(MphTextSize.section, MphTextSize.semi, t),
      titleSmall: _s(12, MphTextSize.semi, t),
      bodyLarge: _s(MphTextSize.bodyLarge, MphTextSize.regular, t),
      bodyMedium: _s(MphTextSize.body, MphTextSize.regular, t),
      bodySmall: _s(MphTextSize.caption, MphTextSize.regular, dim),
      labelLarge: _s(MphTextSize.button, MphTextSize.semi, t),
      labelMedium: _s(MphTextSize.caption, MphTextSize.medium, dim),
      labelSmall: _s(MphTextSize.micro, MphTextSize.medium, faint),
    );
  }
}

/// 动态数字与代码文本
abstract final class MphNum {
  /// 等宽数字（tabular figures），数值跳变时宽度不变
  static const List<FontFeature> tabular = <FontFeature>[
    FontFeature.tabularFigures(),
  ];

  static TextStyle style({
    double size = MphTextSize.numSmall,
    FontWeight weight = MphTextSize.semi,
    Color? color,
    bool tabular = true,
  }) => TextStyle(
    fontFamily: MphFont.ui,
    fontFamilyFallback: MphFont.fallback,
    fontSize: size,
    fontWeight: weight,
    color: color ?? MphPalette.text,
    fontFeatures: tabular ? MphNum.tabular : null,
    height: 1.2,
  );

  /// 代码 / 端口 / 日志：等宽字体
  static TextStyle monos({
    double size = 12,
    Color? color,
    FontWeight weight = MphTextSize.regular,
  }) => TextStyle(
    fontFamily: MphFont.mono,
    fontFamilyFallback: MphFont.monoFallback,
    fontSize: size,
    fontWeight: weight,
    color: color ?? MphPalette.text,
    height: 1.45,
  );

  /// 常用封装：带等宽数字的文本
  static Widget text(
    String value, {
    double size = MphTextSize.numSmall,
    FontWeight weight = MphTextSize.semi,
    Color? color,
    int? maxLines,
    TextAlign? align,
  }) => Text(
    value,
    maxLines: maxLines,
    textAlign: align,
    style: style(size: size, weight: weight, color: color),
  );

  /// 常用封装：代码/端口
  static Widget mono(
    String value, {
    double size = 12,
    Color? color,
    FontWeight weight = MphTextSize.regular,
    int? maxLines,
  }) => Text(
    value,
    maxLines: maxLines,
    overflow: maxLines == null ? null : TextOverflow.ellipsis,
    style: monos(size: size, color: color, weight: weight),
  );
}
