part of '../../ui.dart';

/// 下拉里的一项（值 + 显示文字 + 可选右侧小字说明）
class MphOption<T> {
  const MphOption(this.value, this.label, {this.hint});

  final T value;
  final String label;
  final String? hint;
}

/// 全应用统一的选择器。
///
/// 为什么不用 DropdownButtonFormField：它弹出的菜单宽高跟内容走、会按选中项
/// 自动上下飘、超过屏高才滚，长列表（节点/订阅/规则目标）里位置一直在跳。
/// 这里自绘一层 Overlay：
/// - 触发器外观与输入框同款（panelSoft 底 + line 描边 + field 圆角），高度固定
/// - 弹出层宽度 = 母框宽度，位置只贴母框下沿（下方放不下就翻到上方，仍贴母框）
/// - 高度上限 [maxPanelHeight]，超出内部滚动
/// - 圆角/描边/阴影/悬停/选中态全部走设计令牌，和卡片、按钮一套语言
class MphSelect<T> extends StatefulWidget {
  const MphSelect({
    super.key,
    required this.value,
    required this.options,
    required this.onChanged,
    this.placeholder,
    this.enabled = true,
    this.dense = false,
    this.icon,
    this.tooltip,
    this.minWidth = 0,
  });

  final T value;
  final List<MphOption<T>> options;
  final ValueChanged<T> onChanged;

  /// 空值提示；不给就用「未选择」（语言切换后仍跟着变）
  final String? placeholder;
  final bool enabled;
  final bool dense;
  final IconData? icon;
  final String? tooltip;
  final double minWidth;

  @override
  State<MphSelect<T>> createState() => _MphSelectState<T>();
}

class _MphSelectState<T> extends State<MphSelect<T>> {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  bool _hovered = false;
  bool _focused = false;
  double _panelWidth = 200;
  bool _above = false;
  double _panelHeight = 0;

  static const double _maxPanelHeight = 320;
  static const double _itemHeight = 34;

  /// 触发器和弹出层必须是同一个 TapRegion group：
  /// 否则点选项时，这一下会被「触发器」判成 outside → 下拉在 pointer down 就被关掉，
  /// 选中行的 onTap 永远收不到 up 事件，表现就是「点了没反应、下拉自己关了」。
  static final Object _tapGroup = Object();

  double get _triggerHeight => widget.dense ? 30 : 36;

  MphOption<T>? get _current {
    for (final option in widget.options) {
      if (option.value == widget.value) return option;
    }
    return null;
  }

  void _toggle() {
    if (!widget.enabled) return;
    if (_portal.isShowing) {
      _portal.hide();
      setState(() {});
      return;
    }
    final box = context.findRenderObject() as RenderBox?;
    final size = box?.size;
    final origin = box?.localToGlobal(Offset.zero);
    _panelWidth = size?.width ?? 200;
    final count = widget.options.length;
    _panelHeight = (count * _itemHeight + 12).clamp(0.0, _maxPanelHeight);
    if (origin != null) {
      final screen = MediaQuery.sizeOf(context);
      // 下方放不下就翻到上方：两种位置都贴母框，不做居中/偏移
      _above =
          origin.dy + _triggerHeight + 4 + _panelHeight > screen.height - 12 &&
          origin.dy - _panelHeight - 4 > 8;
    }
    _portal.show();
    setState(() {});
  }

  void _pick(MphOption<T> option) {
    _portal.hide();
    setState(() {});
    if (option.value != widget.value) widget.onChanged(option.value);
  }

  @override
  Widget build(BuildContext context) {
    final current = _current;
    final showPlaceholder = current == null;
    final borderColor = _focused
        ? kAccent
        : (_hovered && widget.enabled
              ? kAccent.withValues(alpha: 0.45)
              : kLine);
    final trigger = TapRegion(
      groupId: _tapGroup,
      onTapOutside: (_) {
        if (_portal.isShowing) {
          _portal.hide();
          setState(() {});
        }
      },
      child: MouseRegion(
        cursor: widget.enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.forbidden,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggle,
          child: Focus(
            onFocusChange: (value) => setState(() => _focused = value),
            child: AnimatedContainer(
              duration: MphMotion.hover,
              height: _triggerHeight,
              constraints: BoxConstraints(minWidth: widget.minWidth),
              padding: const EdgeInsets.symmetric(horizontal: MphSpace.md),
              decoration: BoxDecoration(
                color: widget.enabled
                    ? kPanelSoft
                    : kPanelSoft.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(MphRadius.field),
                border: Border.all(
                  color: borderColor,
                  width: _focused ? MphStroke.focus : MphStroke.hair,
                ),
              ),
              child: Row(
                children: [
                  if (widget.icon != null) ...[
                    Icon(
                      widget.icon,
                      size: MphIcon.sm,
                      color: widget.enabled ? kTextDim : kTextOff,
                    ),
                    const SizedBox(width: MphSpace.s6),
                  ],
                  Expanded(
                    child: Text(
                      showPlaceholder
                          ? (widget.placeholder ?? L.s('未选择'))
                          : current.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: !widget.enabled
                            ? kTextOff
                            : (showPlaceholder ? kTextFaint : kText),
                        fontSize: widget.dense ? 12 : 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: MphSpace.s6),
                  Icon(
                    Icons.expand_more_rounded,
                    size: MphIcon.sm,
                    color: widget.enabled ? kTextDim : kTextOff,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    // 弹出层：跟着母框走（CompositedTransformFollower），只做上下翻转，不做水平偏移
    final panel = CompositedTransformFollower(
      link: _link,
      showWhenUnlinked: false,
      // 只做上下翻转：两种位置都让弹出层的左右边与母框对齐，不做水平偏移
      offset: _above
          ? Offset(0, -_panelHeight - 4)
          : Offset(0, _triggerHeight + 4),
      child: Align(
        alignment: Alignment.topLeft,
        child: TapRegion(
          groupId: _tapGroup,
          onTapOutside: (_) {
            _portal.hide();
            setState(() {});
          },
          child: SizedBox(
            width: _panelWidth,
            child: Material(
              color: Colors.transparent,
              child: Container(
                constraints: const BoxConstraints(maxHeight: _maxPanelHeight),
                decoration: BoxDecoration(
                  color: kPanel,
                  borderRadius: BorderRadius.circular(MphRadius.lg),
                  border: Border.all(color: kLine),
                  boxShadow: MphShadow.e2,
                ),
                clipBehavior: Clip.antiAlias,
                child: widget.options.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: MphSpace.md,
                          vertical: MphSpace.sm,
                        ),
                        child: Text(
                          L.s('没有可选项'),
                          style: TextStyle(color: kTextFaint, fontSize: 12),
                        ),
                      )
                    : Scrollbar(
                        thickness: 6,
                        radius: const Radius.circular(3),
                        child: ListView.builder(
                          padding: EdgeInsets.zero,
                          shrinkWrap: true,
                          itemExtent: _itemHeight,
                          itemCount: widget.options.length,
                          itemBuilder: (context, index) {
                            final option = widget.options[index];
                            final selected = option.value == widget.value;
                            return _SelectRow(
                              label: option.label,
                              hint: option.hint,
                              selected: selected,
                              onTap: () => _pick(option),
                            );
                          },
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );

    Widget out = OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) => panel,
      child: CompositedTransformTarget(link: _link, child: trigger),
    );
    final tip = widget.tooltip;
    if (tip != null && tip.isNotEmpty) {
      out = Tooltip(
        message: tip,
        waitDuration: const Duration(milliseconds: 700),
        child: out,
      );
    }
    return out;
  }
}

/// 弹出层里的一行：整行一种悬停底色（不叠在选中底色上），选中用对勾 + 强调色
class _SelectRow extends StatefulWidget {
  const _SelectRow({
    required this.label,
    required this.hint,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String? hint;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SelectRow> createState() => _SelectRowState();
}

class _SelectRowState extends State<_SelectRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    // 选中底与悬停底二选一：悬停时也保持选中语义，但不出现两层色块叠起来
    final bg = _hovered
        ? kHover
        : (widget.selected
              ? kAccent.withValues(alpha: 0.14)
              : Colors.transparent);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          color: bg,
          padding: const EdgeInsets.symmetric(horizontal: MphSpace.md),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: widget.selected ? kAccent : kText,
                    fontSize: 12.5,
                    fontWeight: widget.selected
                        ? FontWeight.w600
                        : FontWeight.w400,
                  ),
                ),
              ),
              if (widget.hint != null) ...[
                const SizedBox(width: MphSpace.sm),
                Text(
                  widget.hint!,
                  style: TextStyle(
                    color: kTextFaint,
                    fontSize: 11,
                    fontFeatures: MphNum.tabular,
                  ),
                ),
              ],
              if (widget.selected) ...[
                const SizedBox(width: MphSpace.s6),
                Icon(Icons.check_rounded, size: 14, color: kAccent),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
