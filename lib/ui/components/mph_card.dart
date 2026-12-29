part of '../../ui.dart';

/// 分组卡片：标题 + 可选右侧操作 + 内容；带 [foldKey] 时可折叠，展开状态会被记住。
///
/// 页面里所有成块内容都走它，圆角/描边/内边距/标题字号统一来自令牌与主题。
class _Section extends StatefulWidget {
  const _Section({
    required this.title,
    required this.children,
    this.trailing,
    this.icon,
    this.foldKey,
    this.initiallyOpen = true,
    this.count,
    this.grow = false,
    this.fillScroll = false,
  });

  final String title;
  final List<Widget> children;
  final Widget? trailing;
  final IconData? icon;

  /// 有 key 就可折叠，并把展开状态存进 data/ui.json
  final String? foldKey;
  final bool initiallyOpen;

  /// 标题旁的小数字（例如「12 个节点」），比一整句副标题省地方
  final String? count;

  /// 卡片要撑满被给到的高度（仪表盘里用）。
  /// 只有它为真时才允许 children 里出现 Expanded —— Column 必须是 max 且高度有界。
  final bool grow;

  /// 卡片被外部钉死高度时（必须同时 [grow]），把 children 整体放进**一条**卡内滚动：
  /// 内容比给到的高就滚，不裁、不溢出、卡底边照样抵到行底（同行卡片等高）。
  final bool fillScroll;

  @override
  State<_Section> createState() => _SectionState();
}

class _SectionState extends State<_Section> {
  late bool _open = widget.foldKey == null
      ? true
      : UiPrefs.instance.fold(widget.foldKey!, fallback: widget.initiallyOpen);

  void _toggle() {
    if (widget.foldKey == null) return;
    setState(() => _open = !_open);
    UiPrefs.instance.setFold(widget.foldKey!, _open);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final foldable = widget.foldKey != null;
    return Card(
      child: Padding(
        padding: MphInset.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: widget.grow ? MainAxisSize.max : MainAxisSize.min,
          children: [
            _HoverHit(
              onTap: foldable ? _toggle : null,
              dim: false,
              enabled: foldable,
              focusRadius: MphRadius.sm,
              builder: (context, hovered, pressed) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    if (foldable) ...[
                      AnimatedRotation(
                        turns: _open ? 0 : -0.25,
                        duration: MphMotion.hover,
                        child: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: MphIcon.md,
                          color: hovered ? kAccent : kTextFaint,
                        ),
                      ),
                      const SizedBox(width: 2),
                    ],
                    if (widget.icon != null) ...[
                      Icon(widget.icon, size: MphIcon.sm, color: kTextDim),
                      const SizedBox(width: MphSpace.s6),
                    ],
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              widget.title,
                              style: theme.textTheme.titleSmall,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (widget.count != null) ...[
                            const SizedBox(width: MphSpace.s6),
                            Flexible(
                              child: MphNum.text(
                                widget.count!,
                                size: MphTextSize.micro,
                                color: kTextFaint,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    ?widget.trailing,
                  ],
                ),
              ),
            ),
            // grow 时正文要吃掉剩余高度，才能让 children 里的 Expanded 拿到有界高度；
            // 否则 AnimatedSize 在 Column 里拿到的是无界高度，Expanded 会直接崩。
            if (widget.grow)
              Expanded(
                child: ClipRect(
                  child: AnimatedSize(
                    duration: MphMotion.fold,
                    curve: MphMotion.standard,
                    alignment: Alignment.topCenter,
                    child: !_open
                        ? const SizedBox(width: double.infinity)
                        : Padding(
                            padding: const EdgeInsets.only(top: MphSpace.sm),
                            child: widget.fillScroll
                                ? Scrollbar(
                                    thickness: 6,
                                    radius: const Radius.circular(3),
                                    child: MphWheelScroll(
                                      step: 40,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisSize: MainAxisSize.min,
                                        children: widget.children,
                                      ),
                                    ),
                                  )
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.max,
                                    children: widget.children,
                                  ),
                          ),
                  ),
                ),
              )
            else
              ClipRect(
                child: AnimatedSize(
                  duration: MphMotion.fold,
                  curve: MphMotion.standard,
                  alignment: Alignment.topCenter,
                  child: !_open
                      ? const SizedBox(width: double.infinity)
                      : Padding(
                          padding: const EdgeInsets.only(top: MphSpace.sm),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: widget.children,
                          ),
                        ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 同行格子（统计小卡 / 指标 / 开关旁的数字）统一槽高。
/// 内容多少不同也保持等高，同一行的格子底部才会齐（用户 2026-12-27 实测缺陷）。
const double kCellHeight = 56;

/// 统计小卡：标签在上、数值在下（数值等宽，跳变不抖）
class _StatPill extends StatelessWidget {
  const _StatPill({
    required this.label,
    required this.value,
    this.icon,
    this.color,
    this.tip,
  });

  final String label;
  final String value;
  final IconData? icon;
  final Color? color;

  /// 悬停详情（出口 IP 的 ISP / ASN / 类型说明用它）
  final String? tip;

  @override
  Widget build(BuildContext context) {
    final tone = color ?? kText;
    Widget card = Container(
      // 定高：一行里几个小卡高度一致，底部才对得齐
      height: kCellHeight,
      constraints: const BoxConstraints(minWidth: 104),
      padding: const EdgeInsets.symmetric(
        horizontal: MphSpace.md,
        vertical: MphSpace.sm,
      ),
      decoration: BoxDecoration(
        color: kPanel,
        borderRadius: BorderRadius.circular(MphRadius.lg),
        border: Border.all(color: kLine),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 11, color: kTextFaint),
                const SizedBox(width: 3),
              ],
              Text(
                label,
                style: TextStyle(color: kTextDim, fontSize: MphTextSize.micro),
              ),
            ],
          ),
          MphNum.text(
            value,
            size: MphTextSize.num,
            weight: FontWeight.w600,
            color: tone,
          ),
        ],
      ),
    );
    if (tip != null && tip!.isNotEmpty) {
      card = Tooltip(
        message: tip!,
        waitDuration: const Duration(milliseconds: 350),
        child: card,
      );
    }
    return card;
  }
}

/// 出口类型小标（用户 2026-12-28）：机房 / 住宅 / 移动网络 / 类型未知。
/// 悬停显示 ISP、ASN 与「仅作参考」的说明；查不到类型时也照实写「类型未知」。
class _ExitKindChip extends StatelessWidget {
  const _ExitKindChip({required this.metrics});

  final InstMetrics metrics;

  @override
  Widget build(BuildContext context) {
    final text = exitKindText(metrics);
    if (text.isEmpty) return const SizedBox.shrink();
    return Tooltip(
      message: exitOrgTip(metrics),
      waitDuration: const Duration(milliseconds: 350),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(MphRadius.sm),
          border: Border.all(color: kLine),
        ),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: kTextDim,
            fontSize: MphTextSize.micro,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

/// 同行混排控件/指标的统一容器：**底部对齐**。
///
/// 同一行里下拉框（36）、按钮（34）、输入框（约 44）、数字（字号不同）天然不等高，
/// 用默认的居中排就会出现「格子底部参差」（用户 2026-12-27 实测）。
/// 所有「一行里混排多种控件」的地方都用它，不要再各页自己写 Row/Wrap。
class MphRow extends StatelessWidget {
  const MphRow({
    super.key,
    required this.children,
    this.spacing = 0,
    this.runSpacing = MphSpace.sm,
    this.wrap = false,
  });

  final List<Widget> children;

  /// 只在 [wrap] 为真时用来插间距；不换行的行由调用方自己放 SizedBox/Spacer，
  /// 免得多插一层把原有的百分比宽度挤坏
  final double spacing;
  final double runSpacing;
  final bool wrap;

  @override
  Widget build(BuildContext context) {
    if (wrap) {
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.end,
        spacing: spacing,
        runSpacing: runSpacing,
        children: children,
      );
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.end, children: children);
  }
}

/// 设置项行：左文右开关，说明文字在下面一行小字
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
    this.hint,
    this.trailing,
  });

  final String label;
  final String? hint;
  final bool value;

  /// 传 null 就是禁用（灰掉、点不动）：例如没提权时的 TUN 开关
  final ValueChanged<bool>? onChanged;

  /// 开关左边的附加标记（例如「已生效 / 待重启」）
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: MphSpace.s6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: kText,
                    fontSize: MphTextSize.bodyLarge,
                  ),
                ),
              ),
              if (trailing != null) ...[
                trailing!,
                const SizedBox(width: MphSpace.s6),
              ],
              MphSwitch(value: value, onChanged: onChanged),
            ],
          ),
          if (hint != null)
            Padding(
              padding: const EdgeInsets.only(top: 2, right: MphSpace.xl),
              child: Text(
                hint!,
                style: TextStyle(
                  color: kTextFaint,
                  fontSize: MphTextSize.micro,
                  height: 1.5,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 端口 / 地址行：等宽显示 + 一键复制
class _CopyRow extends StatelessWidget {
  const _CopyRow({
    required this.label,
    required this.value,
    required this.onCopy,
    this.trailing,
    this.large = false,
  });

  final String label;
  final String value;
  final String? trailing;
  final VoidCallback onCopy;
  final bool large;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          label,
          style: TextStyle(
            color: kTextDim,
            fontSize: large ? 12 : 11,
            fontWeight: large ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
        SizedBox(width: large ? MphSpace.s10 : MphSpace.sm),
        // 地址可能很长：宽度不够时等比缩一点，绝不撑破卡片
        Flexible(
          child: Container(
            padding: EdgeInsets.symmetric(
              horizontal: large ? MphSpace.md : MphSpace.sm,
              vertical: large ? MphSpace.s6 : 3,
            ),
            decoration: BoxDecoration(
              color: kPanelSoft,
              borderRadius: BorderRadius.circular(
                large ? MphRadius.field : MphRadius.xs,
              ),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: MphNum.mono(
                value,
                size: large ? 18 : 12,
                weight: large ? FontWeight.w700 : FontWeight.w400,
                color: kText,
              ),
            ),
          ),
        ),
        SizedBox(width: large ? MphSpace.s6 : MphSpace.xs),
        _HoverHit(
          onTap: onCopy,
          tooltip: L.f('复制 {0} 到剪贴板', [value]),
          focusRadius: MphRadius.sm,
          builder: (context, hovered, pressed) => AnimatedContainer(
            duration: MphMotion.press,
            constraints: const BoxConstraints(
              minWidth: MphSize.minTouch,
              minHeight: 30,
            ),
            padding: EdgeInsets.all(large ? MphSpace.s6 : 3),
            decoration: BoxDecoration(
              color: hovered ? kHoverStrong : Colors.transparent,
              borderRadius: BorderRadius.circular(MphRadius.sm),
            ),
            child: Icon(
              Icons.copy_rounded,
              size: large ? MphIcon.sm : MphIcon.xs,
              color: hovered ? kText : kTextDim,
            ),
          ),
        ),
        if (trailing != null) ...[
          // 状态紧跟地址，不要被 Spacer 推到卡片右边缘：那样看着像走丢的孤立文字
          const SizedBox(width: MphSpace.sm),
          MphNum.text(
            trailing!,
            size: 10,
            weight: FontWeight.w400,
            color: kTextFaint,
          ),
        ],
      ],
    );
  }
}

/// 空态：图标 + 一句说明 + 一个明确的下一步按钮
class _EmptyHint extends StatelessWidget {
  const _EmptyHint({required this.onCreate});

  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.dns_outlined,
            size: MphIcon.hero,
            color: kTextDim.withValues(alpha: 0.5),
          ),
          const SizedBox(height: 14),
          Text(L.s('还没有实例'), style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: MphSpace.s6),
          Text(
            L.s('一个端口一个实例'),
            style: TextStyle(color: kTextDim, fontSize: MphTextSize.body),
          ),
          const SizedBox(height: 18),
          _PrimaryButton(
            label: L.s('新建第一个实例'),
            icon: Icons.add_rounded,
            onTap: onCreate,
          ),
        ],
      ),
    );
  }
}

/// 状态标签：颜色 + 图标/圆点 + 文字三重编码，不只靠颜色区分
class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.color, this.icon});

  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: color),
            const SizedBox(width: 3),
          ],
          Text(
            text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
