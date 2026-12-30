part of '../../ui.dart';

/// 统一的「可点区域」：鼠标移上去变手型 + 悬停高亮 + 键盘可聚焦（回车/空格触发）
/// + 可选提示气泡 + 禁用态（光标变禁止、可选变灰）。
///
/// 只有纯图标按钮才传 tooltip、才开 scale —— 带文字的大按钮和列表行按下时不缩放，
/// 否则整行文字会发虚；气泡延迟也拉长，避免鼠标扫过就弹一串。
class _HoverHit extends StatefulWidget {
  const _HoverHit({
    required this.builder,
    required this.onTap,
    this.tooltip,
    this.enabled = true,
    this.dim = true,
    this.focusRadius = MphRadius.lg,
    this.scaleOnPress = false,
  });

  final Widget Function(BuildContext context, bool hovered, bool pressed)
  builder;
  final VoidCallback? onTap;
  final String? tooltip;
  final bool enabled;
  final bool dim;
  final double focusRadius;
  final bool scaleOnPress;

  @override
  State<_HoverHit> createState() => _HoverHitState();
}

class _HoverHitState extends State<_HoverHit> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  bool get _active => widget.enabled && widget.onTap != null;

  void _activate() {
    if (!_active) return;
    widget.onTap!();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.space) {
      _activate();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    Widget child = widget.builder(
      context,
      _active && _hovered,
      _active && _pressed,
    );
    if (_focused && _active) {
      // 键盘焦点环：不只靠颜色，还有一圈描边
      child = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(widget.focusRadius),
          border: Border.all(color: kAccent, width: MphStroke.strong),
        ),
        child: child,
      );
    }
    if (_active) {
      child = MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: Focus(
          onFocusChange: (value) => setState(() => _focused = value),
          onKeyEvent: _onKey,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _pressed = true),
            onTapCancel: () => setState(() => _pressed = false),
            onTapUp: (_) => setState(() => _pressed = false),
            onTap: _activate,
            child: widget.scaleOnPress
                ? AnimatedScale(
                    // 按下/松开的缩放过渡拉长一点、幅度小一点：
                    // 用户 2026-12-30：90ms 缩一下太生硬
                    scale: _pressed ? 0.96 : 1.0,
                    duration: const Duration(milliseconds: 170),
                    curve: Curves.easeOutCubic,
                    child: child,
                  )
                : child,
          ),
        ),
      );
    } else {
      child = MouseRegion(
        cursor: widget.enabled
            ? SystemMouseCursors.basic
            : SystemMouseCursors.forbidden,
        child: widget.dim ? Opacity(opacity: 0.55, child: child) : child,
      );
    }
    final tip = widget.tooltip;
    child = Semantics(
      button: true,
      enabled: _active,
      label: (tip != null && tip.isNotEmpty) ? tip : null,
      child: child,
    );
    if (tip != null && tip.isNotEmpty) {
      child = Tooltip(
        message: tip,
        waitDuration: const Duration(milliseconds: 700),
        child: child,
      );
    }
    return child;
  }
}

/// 可点区域的最小高度：触屏 44，桌面 34（仍比文字行高出一截，好点）
double get kHitMinHeight =>
    (Platform.isAndroid || Platform.isIOS) ? MphSize.minTouch : 34;

/// 主按钮：渐变底 + 悬停提亮 + 按下缩一下 + 可选加载态
///
/// [width] 用于页头这类「状态文字会变但不能让按钮变宽」的位置：
/// 给了宽度就定宽 + 内容居中，`启动` → `启动中…` 只换字，不推旁边的按钮。
class _PrimaryButton extends StatelessWidget {
  const _PrimaryButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.dense = false,
    this.tooltip,
    this.enabled = true,
    this.loading = false,
    this.width,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool dense;
  final String? tooltip;
  final bool enabled;
  final bool loading;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final active = enabled && !loading;
    return _HoverHit(
      onTap: onTap,
      // 按钮自带可见文字，不再弹气泡（气泡只留给看不清图标的纯图标按钮）
      enabled: active,
      dim: !loading,
      builder: (context, hovered, pressed) => AnimatedContainer(
        duration: MphMotion.hover,
        curve: MphMotion.standard,
        // [width] 是**最小宽度**，不是硬宽度：真机上「全部启动」被定宽 96 卡成了
        // 「全部启…」，用户看到的就是「只缩宽度不重排」。这里让按钮按内容撑开，
        // 定宽只负责保证「状态文字变长时按钮不会比最小宽更窄」。
        constraints: BoxConstraints(
          minWidth: width ?? 0,
          minHeight: dense ? 32 : kHitMinHeight,
          maxHeight: dense ? 32 : kHitMinHeight,
        ),
        padding: EdgeInsets.symmetric(
          horizontal: dense ? MphSpace.md : MphSpace.lg,
        ),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: hovered
                ? [MphPalette.gradientFromHover, MphPalette.gradientToHover]
                : [MphPalette.gradientFrom, MphPalette.gradientTo],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(MphRadius.button),
          boxShadow: MphShadow.glow(strong: hovered),
        ),
        child: Semantics(
          label: (tooltip != null && tooltip!.isNotEmpty) ? tooltip : label,
          button: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (loading)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: Colors.white,
                  ),
                )
              else
                Icon(icon, size: dense ? MphIcon.sm : 17, color: Colors.white),
              const SizedBox(width: MphSpace.s6),
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: dense ? 12 : 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 次级按钮：浅底 + 悬停描边（[width] 语义同主按钮）
class _GhostButton extends StatelessWidget {
  const _GhostButton({
    required this.label,
    required this.icon,
    required this.onTap,
    this.tooltip,
    this.enabled = true,
    this.loading = false,
    this.width,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;
  final bool enabled;
  final bool loading;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final active = enabled && !loading;
    return _HoverHit(
      onTap: onTap,
      enabled: active,
      dim: !loading,
      builder: (context, hovered, pressed) => AnimatedContainer(
        duration: MphMotion.hover,
        curve: MphMotion.standard,
        // 同主按钮：[width] 只作最小宽度，文字按内容撑开，绝不再出现「全部启…」
        constraints: BoxConstraints(
          minWidth: width ?? 0,
          minHeight: kHitMinHeight,
          maxHeight: kHitMinHeight,
        ),
        padding: const EdgeInsets.symmetric(horizontal: MphSpace.md),
        decoration: BoxDecoration(
          color: hovered ? kHoverStrong : kPanelSoft,
          borderRadius: BorderRadius.circular(MphRadius.button),
          border: Border.all(
            color: hovered
                ? kAccent.withValues(alpha: 0.55)
                : Colors.transparent,
          ),
        ),
        child: Semantics(
          label: (tooltip != null && tooltip!.isNotEmpty) ? tooltip : label,
          button: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (loading)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.8),
                )
              else
                Icon(
                  icon,
                  size: MphIcon.sm,
                  color: hovered ? kAccent : kTextDim,
                ),
              const SizedBox(width: MphSpace.s6),
              Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  color: kText,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 图标按钮：方形热区、悬停高亮、带 tooltip（说明这个图标是干什么的）
class _IconAction extends StatelessWidget {
  const _IconAction({
    required this.icon,
    required this.tip,
    required this.onTap,
    this.enabled = true,
  });

  final IconData icon;
  final String tip;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return _HoverHit(
      onTap: onTap,
      enabled: enabled,
      tooltip: tip,
      dim: false,
      scaleOnPress: true,
      focusRadius: MphRadius.sm,
      builder: (context, hovered, pressed) => AnimatedContainer(
        // 悬停背景/描边用 200ms 缓出：用户 2026-12-30 反馈 90ms 切换太生硬，
        // 鼠标扫过时像两种颜色在闪。图标颜色同样跟着缓变（下面 TweenAnimationBuilder）。
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        constraints: const BoxConstraints(
          minWidth: MphSize.minTouch,
          minHeight: 32,
        ),
        padding: const EdgeInsets.symmetric(
          horizontal: MphSpace.s6,
          vertical: MphSpace.s6,
        ),
        // 只用描边 + 图标变色做反馈，不再铺一层底色：
        // 这类按钮基本都长在列表行/卡片里，行本身已经有 hover 底色，
        // 再叠一层就成了用户看到的「两种底色同时出现」。
        decoration: BoxDecoration(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(MphRadius.sm),
          border: Border.all(
            color: !enabled
                ? Colors.transparent
                : (hovered
                      ? kAccent.withValues(alpha: 0.55)
                      : (pressed ? kLine : Colors.transparent)),
          ),
        ),
        child: TweenAnimationBuilder<Color?>(
          tween: ColorTween(
            end: enabled ? (hovered ? kAccent : kTextDim) : kTextOff,
          ),
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          builder: (context, color, _) =>
              Icon(icon, size: MphIcon.sm, color: color),
        ),
      ),
    );
  }
}

/// 小药丸选择器（标签式切换）
class _Chip extends StatelessWidget {
  const _Chip({
    required this.label,
    required this.selected,
    required this.onTap,
    this.enabled = true,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return _HoverHit(
      onTap: onTap,
      // 选中的 chip 仍然是可聚焦、可点击的（点一下无副作用），不用「禁用」冒充「已选中」
      enabled: enabled,
      dim: false,
      focusRadius: MphRadius.tag,
      builder: (context, hovered, pressed) => Semantics(
        selected: selected,
        button: true,
        label: label,
        child: AnimatedContainer(
          duration: MphMotion.hover,
          constraints: const BoxConstraints(minHeight: 30),
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? kAccent.withValues(alpha: 0.16)
                : (hovered ? kHoverStrong : kPanelSoft),
            borderRadius: BorderRadius.circular(MphRadius.tag),
            border: Border.all(
              color: selected
                  ? kAccent
                  : (hovered ? kAccent.withValues(alpha: 0.5) : kLine),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 对勾槽位常驻（12px）：选中只改颜色/字重，绝不给 chip 加宽度，
              // 否则一行里选中一个，其余 chip 会被挤着重新排位。
              SizedBox(
                width: 12,
                height: 12,
                child: selected
                    ? Icon(Icons.check_rounded, size: 12, color: kAccent)
                    : null,
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  color: selected ? kAccent : (hovered ? kText : kTextDim),
                  fontSize: 12,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
