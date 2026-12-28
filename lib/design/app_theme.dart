/// Material 3 主题：由设计令牌生成深/浅两套 ThemeData。
///
/// - 颜色方案用种子色生成，再按令牌覆盖关键色；种子色可以是品牌蓝，也可以是动态取色读到的系统色。
/// - 无论种子色是什么，按钮/图表/选中态一律使用品牌强调色（[MphPalette.accent]），保证品牌一致性。
/// - 组件主题在这里集中定义，页面里不再逐处写样式。
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'tokens.dart';
import 'typography.dart';

abstract final class MphTheme {
  /// 触屏平台：可点区域抬到 44px
  static bool get _touch => Platform.isAndroid || Platform.isIOS;

  static ThemeData dark() => build(Brightness.dark);

  static ThemeData light() => build(Brightness.light);

  static ThemeData build(Brightness brightness) {
    // 先把色板切到目标亮度，下面读到的令牌才是一致的
    MphPalette.brightness = brightness;
    final isDark = brightness == Brightness.dark;
    final brand = MphPalette.accent;

    final scheme =
        ColorScheme.fromSeed(seedColor: brand, brightness: brightness).copyWith(
          primary: brand,
          onPrimary: Colors.white,
          primaryContainer: brand.withValues(alpha: 0.16),
          onPrimaryContainer: brand,
          secondary: MphPalette.green,
          onSecondary: isDark ? const Color(0xFF06110C) : Colors.white,
          secondaryContainer: MphPalette.green.withValues(alpha: 0.16),
          onSecondaryContainer: MphPalette.green,
          tertiary: MphPalette.warn,
          error: MphPalette.red,
          onError: Colors.white,
          surface: MphPalette.panel,
          onSurface: MphPalette.text,
          onSurfaceVariant: MphPalette.textDim,
          surfaceContainerLowest: MphPalette.bg,
          surfaceContainerLow: MphPalette.panel,
          surfaceContainer: MphPalette.panel,
          surfaceContainerHigh: MphPalette.panelSoft,
          surfaceContainerHighest: MphPalette.panelSoft,
          outline: MphPalette.line,
          outlineVariant: MphPalette.line,
          shadow: Colors.black,
          scrim: Colors.black,
        );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: MphFont.ui,
      fontFamilyFallback: MphFont.fallback,
    );
    final text = MphType.theme();

    OutlineInputBorder fieldBorder(
      Color color, [
      double width = MphStroke.hair,
    ]) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(MphRadius.field),
      borderSide: BorderSide(color: color, width: width),
    );

    final buttonMin = Size(0, _touch ? MphSize.minTouch : 36);

    return base.copyWith(
      textTheme: text,
      primaryTextTheme: text.apply(
        bodyColor: Colors.white,
        displayColor: Colors.white,
      ),
      scaffoldBackgroundColor: MphPalette.bg,
      canvasColor: MphPalette.panel,
      dividerColor: MphPalette.line,
      // 桌面端不要水波纹/高光飞溅：Material 的 splash + 我们自绘的悬停底叠在一起，
      // 用户看到的就是「一块区域两种底色」。统一成：悬停 hover、按下 hoverStrong，
      // 且 overlay 一律圆角，不露出任何直角方形默认形态。
      splashFactory: NoSplash.splashFactory,
      visualDensity: VisualDensity.standard,
      focusColor: brand.withValues(alpha: 0.18),
      hoverColor: MphPalette.hover,
      highlightColor: MphPalette.hoverStrong,
      cardTheme: CardThemeData(
        color: MphPalette.panel,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MphRadius.card),
          side: BorderSide(color: MphPalette.line),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: MphPalette.textDim,
        textColor: MphPalette.text,
        dense: true,
        minVerticalPadding: MphSpace.sm,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: MphSpace.md,
          vertical: 2,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MphRadius.lg),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: MphPalette.line,
        thickness: MphStroke.hair,
        space: MphStroke.hair,
      ),
      iconTheme: IconThemeData(color: MphPalette.textDim, size: MphIcon.md),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: brand,
          foregroundColor: Colors.white,
          disabledBackgroundColor: MphPalette.panelSoft,
          disabledForegroundColor: MphPalette.textDisabled,
          minimumSize: buttonMin,
          textStyle: const TextStyle(
            fontSize: MphTextSize.button,
            fontWeight: FontWeight.w600,
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: MphSpace.lg,
            vertical: MphSpace.md,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MphRadius.button),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: MphPalette.text,
          disabledForegroundColor: MphPalette.textDisabled,
          minimumSize: buttonMin,
          side: BorderSide(color: MphPalette.line),
          textStyle: const TextStyle(
            fontSize: MphTextSize.button,
            fontWeight: FontWeight.w500,
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: 14,
            vertical: MphSpace.s10,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MphRadius.button),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: brand,
          disabledForegroundColor: MphPalette.textDisabled,
          minimumSize: Size(0, _touch ? MphSize.minTouch : 32),
          textStyle: const TextStyle(
            fontSize: MphTextSize.button,
            fontWeight: FontWeight.w600,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MphRadius.field),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: MphPalette.textDim,
          disabledForegroundColor: MphPalette.textDisabled,
          highlightColor: MphPalette.hoverStrong,
          minimumSize: const Size(MphSize.minTouch, MphSize.minTouch),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MphRadius.sm),
          ),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: Colors.transparent,
          foregroundColor: MphPalette.textDim,
          selectedBackgroundColor: brand.withValues(alpha: 0.16),
          selectedForegroundColor: brand,
          disabledForegroundColor: MphPalette.textDisabled,
          side: BorderSide(color: MphPalette.line),
          minimumSize: Size(0, _touch ? MphSize.minTouch : 36),
          textStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          padding: const EdgeInsets.symmetric(
            horizontal: MphSpace.md,
            vertical: MphSpace.sm,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MphRadius.button),
          ),
        ),
      ),
      switchTheme: SwitchThemeData(
        // 悬停/按下的水波一律透明：这些开关几乎都放在「整行可点」的行里，
        // 行自己已经画了一层悬停底色，Material 再叠一层就是用户看到的「双底色」。
        overlayColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return MphPalette.textDisabled;
          }
          return states.contains(WidgetState.selected)
              ? Colors.white
              : MphPalette.textDim;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return MphPalette.panelSoft;
          }
          return states.contains(WidgetState.selected)
              ? brand
              : MphPalette.panelSoft;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? brand : MphPalette.line,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        overlayColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? brand
              : Colors.transparent,
        ),
        checkColor: const WidgetStatePropertyAll<Color>(Colors.white),
        side: BorderSide(color: MphPalette.line, width: MphStroke.focus),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MphRadius.xs),
        ),
      ),
      radioTheme: RadioThemeData(
        overlayColor: const WidgetStatePropertyAll<Color>(Colors.transparent),
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? brand
              : MphPalette.textDim,
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: brand,
        inactiveTrackColor: MphPalette.panelSoft,
        thumbColor: brand,
        overlayColor: brand.withValues(alpha: 0.16),
        valueIndicatorColor: brand,
        trackHeight: 3,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: brand,
        linearTrackColor: MphPalette.panelSoft,
        circularTrackColor: MphPalette.panelSoft,
        linearMinHeight: 4,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF2E2E38) : const Color(0xFF23272F),
          borderRadius: BorderRadius.circular(MphRadius.sm),
          border: Border.all(
            color: isDark ? const Color(0xFF3C3C46) : const Color(0xFF3A3F49),
          ),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: MphSpace.s10,
          vertical: 7,
        ),
        textStyle: const TextStyle(
          fontFamily: MphFont.ui,
          fontFamilyFallback: MphFont.fallback,
          color: Color(0xFFF4F5F7),
          fontSize: 12,
          height: 1.35,
        ),
        waitDuration: const Duration(milliseconds: 320),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: MphPalette.panelSoft,
        isDense: true,
        labelStyle: TextStyle(color: MphPalette.textDim, fontSize: 12),
        hintStyle: TextStyle(color: MphPalette.textFaint, fontSize: 12),
        helperStyle: TextStyle(color: MphPalette.textFaint, fontSize: 11),
        errorStyle: TextStyle(color: MphPalette.red, fontSize: 11),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: MphSpace.md,
          vertical: MphSpace.md,
        ),
        border: fieldBorder(MphPalette.line),
        enabledBorder: fieldBorder(MphPalette.line),
        disabledBorder: fieldBorder(MphPalette.line),
        focusedBorder: fieldBorder(brand, MphStroke.focus),
        errorBorder: fieldBorder(MphPalette.red),
        focusedErrorBorder: fieldBorder(MphPalette.red, MphStroke.focus),
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        menuStyle: MenuStyle(
          backgroundColor: WidgetStatePropertyAll<Color>(MphPalette.panel),
          surfaceTintColor: const WidgetStatePropertyAll<Color>(
            Colors.transparent,
          ),
          // 高度有上限、超了内部滚
          maximumSize: const WidgetStatePropertyAll<Size>(Size.fromHeight(320)),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(MphRadius.lg),
              side: BorderSide(color: MphPalette.line),
            ),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: MphPalette.panelSoft,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: MphSpace.md,
            vertical: MphSpace.md,
          ),
          border: fieldBorder(MphPalette.line),
          enabledBorder: fieldBorder(MphPalette.line),
          focusedBorder: fieldBorder(brand, MphStroke.focus),
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll<Color>(MphPalette.panel),
          surfaceTintColor: const WidgetStatePropertyAll<Color>(
            Colors.transparent,
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(MphRadius.lg),
            ),
          ),
        ),
      ),
      searchBarTheme: SearchBarThemeData(
        backgroundColor: WidgetStatePropertyAll<Color>(MphPalette.panelSoft),
        surfaceTintColor: const WidgetStatePropertyAll<Color>(
          Colors.transparent,
        ),
        elevation: const WidgetStatePropertyAll<double>(0),
        textStyle: WidgetStatePropertyAll<TextStyle>(
          TextStyle(
            fontFamily: MphFont.ui,
            fontFamilyFallback: MphFont.fallback,
            fontSize: MphTextSize.body,
            color: MphPalette.text,
          ),
        ),
        hintStyle: WidgetStatePropertyAll<TextStyle>(
          TextStyle(fontSize: MphTextSize.body, color: MphPalette.textFaint),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MphRadius.field),
          ),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: MphSpace.md, vertical: MphSpace.sm),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: MphPalette.panelSoft,
        selectedColor: brand.withValues(alpha: 0.16),
        disabledColor: MphPalette.panelSoft,
        labelStyle: TextStyle(
          color: MphPalette.textDim,
          fontSize: MphTextSize.caption,
        ),
        secondaryLabelStyle: TextStyle(
          color: brand,
          fontSize: MphTextSize.caption,
        ),
        side: BorderSide(color: MphPalette.line),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MphRadius.tag),
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: MphSpace.sm,
          vertical: 2,
        ),
      ),
      badgeTheme: BadgeThemeData(
        backgroundColor: brand,
        textColor: Colors.white,
        textStyle: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: MphPalette.panel,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MphRadius.dialog),
          side: BorderSide(color: MphPalette.line),
        ),
        titleTextStyle: TextStyle(
          fontFamily: MphFont.ui,
          fontFamilyFallback: MphFont.fallback,
          color: MphPalette.text,
          fontSize: MphTextSize.cardTitle,
          fontWeight: FontWeight.w600,
        ),
        contentTextStyle: TextStyle(
          fontFamily: MphFont.ui,
          fontFamilyFallback: MphFont.fallback,
          color: MphPalette.textDim,
          fontSize: 13,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: MphPalette.panel,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: MphPalette.panel,
        modalBarrierColor: Colors.black.withValues(alpha: 0.5),
        elevation: 0,
        showDragHandle: true,
        dragHandleColor: MphPalette.line,
        shape: RoundedRectangleBorder(borderRadius: MphRadius.sheetAll),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: MphPalette.panel,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        textStyle: TextStyle(
          fontSize: MphTextSize.body,
          color: MphPalette.text,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MphRadius.lg),
          side: BorderSide(color: MphPalette.line),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: MphPalette.panelSoft,
        contentTextStyle: TextStyle(
          color: MphPalette.text,
          fontSize: MphTextSize.body,
        ),
        actionTextColor: brand,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MphRadius.lg),
        ),
        elevation: 0,
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: MphPalette.railBg,
        elevation: 0,
        indicatorColor: brand.withValues(alpha: 0.14),
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
        selectedIconTheme: IconThemeData(color: brand, size: MphIcon.lg),
        unselectedIconTheme: IconThemeData(
          color: MphPalette.textDim,
          size: MphIcon.lg,
        ),
        selectedLabelTextStyle: TextStyle(
          fontFamily: MphFont.ui,
          fontFamilyFallback: MphFont.fallback,
          color: brand,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelTextStyle: TextStyle(
          fontFamily: MphFont.ui,
          fontFamilyFallback: MphFont.fallback,
          color: MphPalette.textDim,
          fontSize: 11,
        ),
        labelType: NavigationRailLabelType.all,
        minWidth: 84,
        groupAlignment: -0.9,
        useIndicator: true,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: MphPalette.railBg,
        surfaceTintColor: Colors.transparent,
        indicatorColor: brand.withValues(alpha: 0.16),
        elevation: 0,
        height: 62,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: MphIcon.lg,
            color: states.contains(WidgetState.selected)
                ? brand
                : MphPalette.textDim,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontFamily: MphFont.ui,
            fontFamilyFallback: MphFont.fallback,
            fontSize: 11,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w400,
            color: states.contains(WidgetState.selected)
                ? brand
                : MphPalette.textDim,
          ),
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: brand,
        unselectedLabelColor: MphPalette.textDim,
        indicatorColor: brand,
        dividerColor: MphPalette.line,
        labelStyle: const TextStyle(
          fontSize: MphTextSize.button,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelStyle: const TextStyle(fontSize: MphTextSize.button),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStateProperty.all(MphPalette.line),
        radius: const Radius.circular(4),
        thickness: const WidgetStatePropertyAll<double>(6),
      ),
    );
  }
}
