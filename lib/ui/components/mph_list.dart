part of '../../ui.dart';

/// 统一列表行：前置图标 + 标题 + 副标题 + 尾部操作。
///
/// 悬停/按下/焦点交给 Material 的 [InkWell]（框架自己维护 hover 状态）；
/// 尾部操作默认只在悬停/选中时出现，避免和整行的高亮、提示叠在一起闪。
/// 选中用左侧色条 + 对勾图标 + 文字加粗三重提示，且仍然可聚焦（不当禁用态处理）。
class MphListRow extends StatefulWidget {
  const MphListRow({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.trailing,
    this.onTap,
    this.selected = false,
    this.enabled = true,
    this.dense = false,
    this.busy = false,
    this.revealTrailing = false,
    this.leadingGap = false,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool selected;
  final bool enabled;
  final bool dense;

  /// 这一行正在处理（显示小转圈，其它行不受影响）
  final bool busy;

  /// 尾部操作是否等悬停才出现
  final bool revealTrailing;

  /// 没有前置图标时也留出对勾的位置，避免选中后文字左右跳
  final bool leadingGap;

  @override
  State<MphListRow> createState() => _MphListRowState();
}

class _MphListRowState extends State<MphListRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final clickable = widget.enabled && widget.onTap != null;
    final radius = BorderRadius.circular(MphRadius.lg);
    final showTrailing =
        widget.trailing != null &&
        (!widget.revealTrailing || _hovered || widget.selected);

    final row = InkWell(
      onTap: clickable ? widget.onTap : null,
      borderRadius: radius,
      // 选中行本身已有一层 accent 底色，悬停只在这个色系上加深一点；
      // 用中性 kHover 叠在 accent 上会显成两块不同颜色（用户报的「双底色」）
      hoverColor: widget.selected ? kAccent.withValues(alpha: 0.16) : kHover,
      splashColor: kAccent.withValues(alpha: 0.12),
      highlightColor: kAccent.withValues(alpha: 0.10),
      focusColor: kAccent.withValues(alpha: 0.16),
      canRequestFocus: clickable,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: MphSpace.md,
          // 用户 2026-12-28 00:31：订阅这类密集列表要更紧凑，行高不再顶掉半栏
          vertical: widget.dense ? 4 : MphSpace.s10,
        ),
        child: Row(
          children: [
            if (widget.busy)
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 1.6),
              )
            else if (widget.icon != null)
              Icon(
                widget.icon,
                size: MphIcon.sm,
                color: widget.selected
                    ? kAccent
                    : (widget.enabled ? kTextDim : kTextOff),
              )
            else if (widget.leadingGap)
              SizedBox(
                width: MphIcon.sm,
                child: widget.selected
                    ? Icon(
                        Icons.check_rounded,
                        size: MphIcon.sm,
                        color: kAccent,
                      )
                    : null,
              ),
            if (widget.busy || widget.icon != null || widget.leadingGap)
              const SizedBox(width: MphSpace.s10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: widget.enabled ? kText : kTextOff,
                      fontSize: MphTextSize.bodyLarge,
                      fontWeight: widget.selected
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                  if (widget.subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      widget.subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: widget.enabled ? kTextFaint : kTextOff,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (widget.trailing != null) ...[
              const SizedBox(width: MphSpace.sm),
              AnimatedOpacity(
                duration: MphMotion.hover,
                opacity: showTrailing ? 1 : 0,
                child: IgnorePointer(
                  ignoring: !showTrailing,
                  child: widget.trailing,
                ),
              ),
            ],
          ],
        ),
      ),
    );

    Widget body = MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      cursor: clickable
          ? SystemMouseCursors.click
          : (widget.enabled
                ? SystemMouseCursors.basic
                : SystemMouseCursors.forbidden),
      child: Container(
        constraints: BoxConstraints(
          minHeight: widget.dense ? 38 : kHitMinHeight,
        ),
        decoration: BoxDecoration(
          color: widget.selected
              ? kAccent.withValues(alpha: 0.10)
              : Colors.transparent,
          borderRadius: radius,
          border: Border(
            left: BorderSide(
              color: widget.selected ? kAccent : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: ClipRRect(borderRadius: radius, child: row),
      ),
    );

    if (!widget.enabled) body = Opacity(opacity: 0.55, child: body);

    body = Semantics(
      button: clickable,
      enabled: clickable,
      selected: widget.selected,
      label: widget.title,
      child: body,
    );
    // 行本身不依赖外层是否有 Material（卡片里有，裸容器里没有）
    return Material(type: MaterialType.transparency, child: body);
  }
}
