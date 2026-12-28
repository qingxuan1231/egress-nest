part of '../../ui.dart';

/// 可折叠区（带记忆）：展开状态按 [storageKey] 存进 data/ui.json，
/// 重启、切页、切深浅色都保持用户上次的选择。
///
/// 默认只展开常用项：调用方把不常用的 [initiallyOpen] 留成 false 即可。
class MphFold extends StatefulWidget {
  const MphFold({
    super.key,
    required this.storageKey,
    required this.title,
    required this.child,
    this.initiallyOpen = false,
    this.count,
    this.icon,
    this.trailing,
    this.forceOpen,
    this.onUserToggle,
    this.padding = const EdgeInsets.only(top: MphSpace.s6),
  });

  final String storageKey;
  final String title;
  final Widget child;
  final bool initiallyOpen;

  /// 一键展开/收起时由外部强制的开合状态（非空时盖过记忆值）；
  /// 用户自己点了这一组的分组头，就回调 [onUserToggle] 让外部退回按记忆走。
  final bool? forceOpen;
  final VoidCallback? onUserToggle;
  final String? count;
  final IconData? icon;
  final Widget? trailing;
  final EdgeInsets padding;

  @override
  State<MphFold> createState() => _MphFoldState();
}

class _MphFoldState extends State<MphFold> {
  late bool _memOpen = UiPrefs.instance.fold(
    widget.storageKey,
    fallback: widget.initiallyOpen,
  );

  bool get _open => widget.forceOpen ?? _memOpen;

  void _toggle() {
    final next = !_open;
    setState(() => _memOpen = next);
    UiPrefs.instance.setFold(widget.storageKey, next);
    widget.onUserToggle?.call();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _HoverHit(
          onTap: _toggle,
          dim: false,
          focusRadius: MphRadius.sm,
          builder: (context, hovered, pressed) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              children: [
                AnimatedRotation(
                  turns: _open ? 0 : -0.25,
                  duration: MphMotion.hover,
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: MphIcon.sm,
                    color: hovered ? kAccent : kTextFaint,
                  ),
                ),
                const SizedBox(width: 2),
                if (widget.icon != null) ...[
                  Icon(widget.icon, size: MphIcon.xs, color: kTextDim),
                  const SizedBox(width: MphSpace.s6),
                ],
                Text(
                  widget.title,
                  style: TextStyle(
                    color: hovered ? kText : kTextDim,
                    fontSize: MphTextSize.caption,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (widget.count != null) ...[
                  const SizedBox(width: MphSpace.s6),
                  MphNum.text(
                    widget.count!,
                    size: MphTextSize.micro,
                    color: kTextFaint,
                  ),
                ],
                const Spacer(),
                ?widget.trailing,
              ],
            ),
          ),
        ),
        ClipRect(
          child: AnimatedSize(
            duration: MphMotion.fold,
            curve: MphMotion.standard,
            alignment: Alignment.topCenter,
            child: _open
                ? Padding(padding: widget.padding, child: widget.child)
                : const SizedBox(width: double.infinity),
          ),
        ),
      ],
    );
  }
}
