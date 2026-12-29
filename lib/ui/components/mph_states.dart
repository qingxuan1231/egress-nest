part of '../../ui.dart';

/// 三态视图的语义类型：空 / 加载 / 出错
enum MphStateKind { empty, loading, error }

/// 空态 / 加载态 / 错误态统一外观：
/// 图标 + 一句人话标题 + 一句解释 + 一个下一步按钮（错误态还能直接重试）。
class MphStateView extends StatelessWidget {
  const MphStateView({
    super.key,
    required this.kind,
    required this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.compact = false,
  });

  final MphStateKind kind;
  final String title;
  final String? message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool compact;

  IconData get _icon => switch (kind) {
    MphStateKind.empty => Icons.inbox_outlined,
    MphStateKind.loading => Icons.hourglass_top_rounded,
    MphStateKind.error => Icons.error_outline_rounded,
  };

  Color get _color => switch (kind) {
    MphStateKind.empty => kTextDim,
    MphStateKind.loading => kAccent,
    MphStateKind.error => kRed,
  };

  @override
  Widget build(BuildContext context) {
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (kind == MphStateKind.loading)
          SizedBox(
            width: compact ? 22 : 30,
            height: compact ? 22 : 30,
            child: CircularProgressIndicator(strokeWidth: 2.2, color: _color),
          )
        else
          // 图标套圆形底徽章：46px 裸灰图标在深色底上会被看成一块灰方块，
          // 徽章把「图标」和「占位方块」区分开。
          Container(
            width: compact ? 44 : 62,
            height: compact ? 44 : 62,
            decoration: BoxDecoration(
              color: kPanelSoft,
              shape: BoxShape.circle,
              border: Border.all(color: kLine),
            ),
            child: Icon(
              _icon,
              size: compact ? 20 : 27,
              color: _color.withValues(alpha: 0.9),
            ),
          ),
        const SizedBox(height: MphSpace.md),
        Text(
          title,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium
              ?.copyWith(color: kText),
        ),
        if (message != null) ...[
          const SizedBox(height: MphSpace.s6),
          Text(
            message!,
            textAlign: TextAlign.center,
            style: TextStyle(color: kTextDim, fontSize: MphTextSize.body),
          ),
        ],
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(height: MphSpace.lg),
          kind == MphStateKind.error
              ? _GhostButton(
                  label: actionLabel!,
                  icon: Icons.refresh_rounded,
                  onTap: onAction!,
                  tooltip: L.f('{0}：重新试一次', [actionLabel]),
                )
              : _PrimaryButton(
                  label: actionLabel!,
                  icon: Icons.arrow_forward_rounded,
                  dense: true,
                  onTap: onAction!,
                ),
        ],
      ],
    );
    return Center(
      child: Padding(
        padding: EdgeInsets.all(compact ? MphSpace.md : MphSpace.xxl),
        child: body,
      ),
    );
  }
}

/// 只跟「每秒指标」绑定的局部刷新壳：
/// 里面的数字/曲线自己重建，页面其它部分（悬停态、气泡、列表结构）不跟着重画。
class MphLive extends StatelessWidget {
  const MphLive({super.key, required this.state, required this.builder});

  final AppState state;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ValueListenableBuilder<int>(
        valueListenable: state.tick,
        builder: (context, _, _) => builder(context),
      ),
    );
  }
}

/// 加载条：用于「启动中 / 更新中」这类有明确进度或至少要知道“在动”的地方
class MphBusyBar extends StatelessWidget {
  const MphBusyBar({super.key, required this.label, this.value});

  final String label;
  final double? value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(strokeWidth: 1.8),
            ),
            const SizedBox(width: MphSpace.sm),
            Text(
              label,
              style: TextStyle(color: kTextDim, fontSize: MphTextSize.caption),
            ),
          ],
        ),
        const SizedBox(height: MphSpace.s6),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(value: value, minHeight: 4),
        ),
      ],
    );
  }
}

/// 表格/图表区的空态：**一行**，贴在表头下面，不占整块空白。
///
/// 为什么不用 [MphStateView]：它是「整块区域居中」的视觉，放进撑满的卡片里
/// 就会变成一块几十像素文字 + 几百像素空白的巨卡（实测被用户点过名）。
/// 需要「这块没数据」时一律用本控件，让页面高度 = 内容高度。
class MphEmptyRow extends StatelessWidget {
  const MphEmptyRow({
    super.key,
    required this.title,
    this.message,
    this.icon = Icons.inbox_outlined,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final String? message;
  final IconData icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      margin: const EdgeInsets.only(top: 2),
      padding: const EdgeInsets.symmetric(horizontal: MphSpace.md),
      decoration: BoxDecoration(
        color: kPanelSoft.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(MphRadius.md),
        border: Border.all(color: kLine.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Icon(icon, size: MphIcon.xs, color: kTextFaint),
          const SizedBox(width: MphSpace.sm),
          Text(
            title,
            style: TextStyle(
              color: kTextDim,
              fontSize: MphTextSize.caption,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (message != null) ...[
            const SizedBox(width: MphSpace.sm),
            Expanded(
              child: Text(
                message!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: kTextFaint,
                  fontSize: MphTextSize.micro,
                ),
              ),
            ),
          ] else
            const Spacer(),
          if (actionLabel != null && onAction != null)
            _GhostButton(
              label: actionLabel!,
              icon: Icons.arrow_forward_rounded,
              onTap: onAction!,
            ),
        ],
      ),
    );
  }
}
