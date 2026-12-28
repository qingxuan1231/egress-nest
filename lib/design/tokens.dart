/// 设计令牌：颜色、字体、间距、圆角、阴影、描边、图标、动效。
///
/// 约定（页面里不允许再写字面色值/字面圆角/字面间距）：
/// - 颜色 → [MphPalette]（深浅两套同名令牌，按 [MphPalette.brightness] 取值）
/// - 字体 → `MphType`（lib/design/typography.dart）、动态数字 → `MphNum`
/// - 间距 → [MphSpace]，圆角 → [MphRadius]，阴影 → [MphShadow]
/// - 描边宽度 → [MphStroke]，图标尺寸 → [MphIcon]，动效 → [MphMotion]
/// - 页面留白 → [MphInset]，可点区域下限 → [MphSize.minTouch]
///
/// 名词对齐：surface = [MphPalette.panel]，surfaceAlt = [MphPalette.panelSoft]，
/// textSecondary = [MphPalette.textDim]，textDisabled = [MphPalette.textDisabled]。
library;

import 'package:material_ui/material_ui.dart';

/// 色板。深浅两套同名令牌，取值不同。
abstract final class MphPalette {
  /// 当前亮度，由 MaterialApp.builder 在主题解析后写入
  static Brightness brightness = Brightness.dark;

  /// 动态取色读到的系统强调色；为 null 时用品牌蓝。
  /// 一旦设置，全应用（含 Material 组件的 ColorScheme）都跟着它走，避免一半蓝一半紫。
  static Color? accentOverride;

  static bool get isDark => brightness == Brightness.dark;

  /// 品牌强调色
  static const Color brandDark = Color(0xFF5B8CFF);
  static const Color brandLight = Color(0xFF3B6BF0);

  static Color get bg =>
      isDark ? const Color(0xFF0E0E10) : const Color(0xFFF4F6FA);
  static Color get panel =>
      isDark ? const Color(0xFF1C1C21) : const Color(0xFFFFFFFF);
  static Color get panelSoft =>
      isDark ? const Color(0xFF24242A) : const Color(0xFFEDF1F8);
  static Color get line =>
      isDark ? const Color(0xFF2A2A31) : const Color(0xFFE0E5EF);
  static Color get text =>
      isDark ? const Color(0xFFF4F5F7) : const Color(0xFF141821);
  static Color get textDim =>
      isDark ? const Color(0xFF8B8F99) : const Color(0xFF5F6776);
  static Color get textFaint =>
      isDark ? const Color(0xFF6B7488) : const Color(0xFF8A91A0);
  static Color get textDisabled =>
      isDark ? const Color(0xFF5A6273) : const Color(0xFFA7AEBB);

  /// 强调色：动态取色开时是系统色，否则是品牌蓝（浅色模式下压暗一档保证对比度）
  static Color get accent {
    final override = accentOverride;
    if (override == null) return isDark ? brandDark : brandLight;
    if (isDark) return override;
    // 浅色底下用同一个色相稍微压暗，保证按钮白字与正文对比度
    final hsl = HSLColor.fromColor(override);
    return hsl.withLightness(hsl.lightness.clamp(0.0, 0.46)).toColor();
  }

  static Color get green =>
      isDark ? const Color(0xFF3BD48A) : const Color(0xFF0E9C58);
  static Color get warn =>
      isDark ? const Color(0xFFF0B429) : const Color(0xFFB47600);
  static Color get red =>
      isDark ? const Color(0xFFFF5C6C) : const Color(0xFFD2354A);
  static Color get info =>
      isDark ? const Color(0xFF58B7FF) : const Color(0xFF0B72C4);
  static Color get idle =>
      isDark ? const Color(0xFF6B7280) : const Color(0xFF98A0AE);

  /// 悬停底色（列表行、图标按钮）
  static Color get hover =>
      isDark ? const Color(0xFF26262E) : const Color(0xFFE7ECF6);

  /// 按下/更强一档的悬停底色
  static Color get hoverStrong =>
      isDark ? const Color(0xFF32323C) : const Color(0xFFDCE2EE);

  /// 侧栏底色
  static Color get railBg =>
      isDark ? const Color(0xFF0B0D10) : const Color(0xFFFFFFFF);

  /// 错误提示条底色
  static Color get errorBar =>
      isDark ? const Color(0xFF7A2230) : const Color(0xFFD2354A);

  /// 控制台/日志底色与文字（有意保持深色终端观感）
  static Color get logBg =>
      isDark ? const Color(0xFF0A0C0F) : const Color(0xFF1B1F27);
  static Color get logText => const Color(0xFFB9C2D6);

  /// 主按钮渐变的两个端点（由 accent 推出，跟着强调色走）
  static Color get gradientFrom => _shift(accent, isDark ? 0.06 : 0.04);
  static Color get gradientTo => _shift(accent, isDark ? -0.06 : -0.06);
  static Color get gradientFromHover => _shift(accent, isDark ? 0.14 : 0.10);
  static Color get gradientToHover => _shift(accent, isDark ? 0.02 : -0.02);

  /// 同色相上/下调明度，用于按钮渐变
  static Color _shift(Color base, double delta) {
    final hsl = HSLColor.fromColor(base);
    return hsl.withLightness((hsl.lightness + delta).clamp(0.0, 1.0)).toColor();
  }

  /// 状态色：running / starting / error / stopped
  static Color statusColor(String status) => switch (status) {
    'running' => green,
    'starting' => warn,
    'error' => red,
    _ => idle,
  };
}

// 颜色令牌的短名字（页面里直接写 kText / kPanel，可读性最好）
Color get kBg => MphPalette.bg;
Color get kPanel => MphPalette.panel;
Color get kPanelSoft => MphPalette.panelSoft;
Color get kLine => MphPalette.line;
Color get kText => MphPalette.text;
Color get kTextDim => MphPalette.textDim;
Color get kTextFaint => MphPalette.textFaint;
Color get kTextOff => MphPalette.textDisabled;
Color get kAccent => MphPalette.accent;
Color get kGreen => MphPalette.green;
Color get kWarn => MphPalette.warn;
Color get kRed => MphPalette.red;
Color get kInfo => MphPalette.info;
Color get kIdle => MphPalette.idle;
Color get kHover => MphPalette.hover;
Color get kHoverStrong => MphPalette.hoverStrong;
Color get kLogBg => MphPalette.logBg;
Color get kLogText => MphPalette.logText;
Color get kRailBg => MphPalette.railBg;
Color get kErrorBar => MphPalette.errorBar;

/// 间距刻度（4 的倍数为主，6/10 保留给紧凑排版）
abstract final class MphSpace {
  static const double xxs = 2;
  static const double xs = 4;
  static const double s6 = 6;
  static const double sm = 8;
  static const double s10 = 10;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 20;
  static const double xxl = 24;
  static const double huge = 32;
}

/// 圆角：语义名 + 数值刻度
abstract final class MphRadius {
  static const double xs = 6;
  static const double sm = 8;
  static const double md = 10;
  static const double lg = 12;
  static const double xl = 16;
  static const double xxl = 20;
  static const double dialog = 24;
  static const double sheet = 28;

  // 语义别名
  static const double tag = sm;
  static const double field = md;
  static const double button = lg;
  static const double card = xxl;

  /// 胶囊（分段控件、标签、状态徽章）
  static const double pill = 999;

  static BorderRadius get xsAll => BorderRadius.circular(xs);
  static BorderRadius get smAll => BorderRadius.circular(sm);
  static BorderRadius get mdAll => BorderRadius.circular(md);
  static BorderRadius get lgAll => BorderRadius.circular(lg);
  static BorderRadius get xlAll => BorderRadius.circular(xl);
  static BorderRadius get xxlAll => BorderRadius.circular(xxl);
  static BorderRadius get dialogAll => BorderRadius.circular(dialog);
  static BorderRadius get sheetAll =>
      BorderRadius.vertical(top: Radius.circular(sheet));
}

/// 阴影：e0 无，e1 静态卡片浮起，e2 浮层/对话框，e3 强调（主按钮光晕）
abstract final class MphShadow {
  static const List<BoxShadow> e0 = <BoxShadow>[];

  static List<BoxShadow> get e1 => [
    BoxShadow(
      color: Colors.black.withValues(alpha: MphPalette.isDark ? 0.24 : 0.06),
      blurRadius: 8,
      offset: const Offset(0, 2),
    ),
  ];

  static List<BoxShadow> get e2 => [
    BoxShadow(
      color: Colors.black.withValues(alpha: MphPalette.isDark ? 0.34 : 0.10),
      blurRadius: 20,
      offset: const Offset(0, 6),
    ),
  ];

  static List<BoxShadow> glow({bool strong = false}) => [
    BoxShadow(
      color: MphPalette.accent.withValues(alpha: strong ? 0.45 : 0.28),
      blurRadius: strong ? 20 : 14,
      offset: Offset(0, strong ? 6 : 4),
    ),
  ];
}

/// 描边宽度
abstract final class MphStroke {
  static const double hair = 1;
  static const double focus = 1.4;
  static const double strong = 2;
}

/// 图标尺寸（统一线宽，避免各处 12/13/14/16 混用）
abstract final class MphIcon {
  static const double xs = 13;
  static const double sm = 16;
  static const double md = 18;
  static const double lg = 21;
  static const double xl = 26;
  static const double hero = 54;
}

/// 尺寸下限
abstract final class MphSize {
  /// 触控/点击区域下限（移动端 44，桌面也不低于它）
  static const double minTouch = 44;

  /// 桌面侧栏展开/收起宽度（收起后接近 Fluent NavigationView 的 compact 宽度）
  static const double rail = 196;
  static const double railCollapsed = 68;

  /// 吸顶页头 / 底部状态条高度
  ///
  /// 页头在宽屏是**定高** [headerWide]：按钮永远在同一基线上，
  /// 状态文字从「启动」变「启动中…」不会把整排顶高。
  static const double header = 52;
  static const double headerWide = 56;
  static const double statusBar = 28;

  /// 卡片网格基准宽（低于它就减少列数，绝不把模块压成窄条）
  static const double cardBase = 340;

  /// 模块最小宽：任何栅格在算列数时都不许低于它
  static const double moduleMin = 320;

  /// 内容最大宽度（超宽屏两侧对称留白，不再贴左）
  static const double contentMax = 1560;

  /// 仪表盘页（总览/流量/测速/订阅/规则/连接）的内容上限：这些页是自适应卡片，
  /// 2560 宽屏也必须铺满，否则左右各 500px 黑（用户 2026-12-28 01:37 第 1 条）
  static const double contentMaxWide = 2280;

  /// 页面左右外边距（宽屏 24 / 窄屏 14）
  static const double gutter = 24;

  /// 模块之间的统一间距
  static const double gap = 12;

  /// 窄屏阈值（侧栏 vs 底栏）
  static const double breakpoint = 760;
}

/// 断点：**按内容区实际宽度**取（不是整窗宽）。
///
/// 以前五个页面各写一套（900/980/1080/1100/1000）且都拿窗口宽度判，
/// 侧栏一开一合差 128px，同一窗口会把页面重排两次 —— 用户看到「位置乱跳」。
abstract final class MphBreak {
  static const double s = 600;
  static const double m = 900;
  static const double l = 1200;
  static const double xl = 1440;

  /// 栅格列数：1 / 2 / 3 / 4
  static int columns(double contentWidth) => contentWidth >= xl
      ? 4
      : contentWidth >= l
      ? 3
      : contentWidth >= m
      ? 2
      : 1;

  /// 一个 12 栅格里 span 份在 cols 列下占几列（至少 1 列）
  static int cellsFor(int span, int cols) {
    final cells = (span * cols / 12).round();
    return cells < 1 ? 1 : (cells > cols ? cols : cells);
  }
}

/// 动效时长与曲线
abstract final class MphMotion {
  static const Duration press = Duration(milliseconds: 90);
  static const Duration hover = Duration(milliseconds: 130);
  static const Duration page = Duration(milliseconds: 180);
  static const Duration fold = Duration(milliseconds: 240);

  static const Curve standard = Curves.easeOutCubic;
  static const Curve emphasized = Curves.easeOutQuart;
  static const Curve exit = Curves.easeInCubic;
}

/// 页面四周留白
abstract final class MphInset {
  static const EdgeInsets page = EdgeInsets.fromLTRB(
    MphSize.gutter,
    14,
    MphSize.gutter,
    12,
  );
  static const EdgeInsets pageNarrow = EdgeInsets.fromLTRB(14, 10, 14, 10);
  static const EdgeInsets card = EdgeInsets.fromLTRB(14, 12, 14, 12);

  /// 折叠区/紧凑列表的内边距
  static const EdgeInsets cardDense = EdgeInsets.fromLTRB(12, 10, 12, 10);
}
