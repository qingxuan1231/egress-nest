part of '../ui.dart';

/// 连接页：所有端口的活动连接汇总（域名 / 命中规则 / 端口 → 节点链路 / 速率 / 时长）。
///
/// 从流量页独立出来：流量是「看图」，连接是「查账」，混在一页里两边都变得很长。
/// 有端口在跑：表格撑满剩余高度、自己内部滚动。没有端口：卡片收成一行空态，
/// 不为了一句「没数据」留半屏空白。
class _ConnectionsPage extends StatelessWidget {
  const _ConnectionsPage({required this.state});

  final AppState state;

  List<ConnEntry> _collect() {
    final entries = <ConnEntry>[];
    for (final inst in state.scaleInstances) {
      final rt = state.runtimeOf(inst.id);
      if (!rt.running) continue;
      for (final row in rt.connRows) {
        entries.add((instanceId: inst.id, row: row));
      }
    }
    return entries;
  }

  Future<void> _killAll() async {
    for (final inst in state.scaleInstances) {
      if (!state.runtimeOf(inst.id).running) continue;
      await state.disconnect(inst.id, null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final running = state.scaleInstances
        .where((i) => state.runtimeOf(i.id).running)
        .toList();
    final hasPorts = running.isNotEmpty;

    Widget banner() => Container(
      padding: const EdgeInsets.symmetric(
        horizontal: MphSpace.md,
        vertical: MphSpace.sm,
      ),
      decoration: BoxDecoration(
        color: kPanel,
        borderRadius: BorderRadius.circular(MphRadius.lg),
        border: Border.all(color: kLine),
      ),
      child: Row(
        children: [
          // 计数必须和下面表格同一数据源（rt.connRows），否则会出现
          // 「头部 0 条、表格 2 条」：conns 是节流轮询值，会比实时快照慢一拍。
          _StatusMetric(
            icon: Icons.link_rounded,
            text: L.f('{0} 条', [_collect().length]),
          ),
          const SizedBox(width: MphSpace.lg),
          _StatusMetric(
            icon: Icons.arrow_downward_rounded,
            text: fmtSpeed(state.downTotal),
          ),
          const SizedBox(width: MphSpace.md),
          _StatusMetric(
            icon: Icons.arrow_upward_rounded,
            text: fmtSpeed(state.upTotal),
          ),
          const SizedBox(width: MphSpace.lg),
          Expanded(
            child: Text(
              hasPorts
                  ? L.f('端口：{0}', [
                      running.map((i) => '${i.port}').join(' / '),
                    ])
                  : L.s('没有端口在运行，所以没有连接'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: kTextFaint,
                fontSize: MphTextSize.micro,
                fontFeatures: MphNum.tabular,
              ),
            ),
          ),
        ],
      ),
    );

    // 恒铺满：表格卡撑到底、自己滚；没端口时空态句居中放在卡里，
    // 页面底部不留半屏裸背景。
    Widget table() => _Section(
      grow: true,
      title: L.s('活动连接'),
      icon: Icons.receipt_long_rounded,
      children: [
        if (!hasPorts)
          Expanded(
            child: Center(
              child: MphEmptyRow(
                icon: Icons.receipt_long_rounded,
                title: L.s('没有正在运行的端口'),
                message: L.s('启动端口后，这里会列出每条连接命中的规则与走的节点'),
              ),
            ),
          )
        else
          Expanded(
            child: MphConnTable(
              rows: _collect,
              autoRefresh: true,
              onKill: (entry) =>
                  state.disconnect(entry.instanceId, entry.row.id),
              onKillAll: _killAll,
            ),
          ),
      ],
    );

    final body = MphLive(
      state: state,
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          banner(),
          const SizedBox(height: MphSpace.md),
          // 卡片要吃掉剩余高度，必须显式 Expanded：Column 会把非 flex 子项放到
          // 「高度无界」的约束里，卡片内部再有 Expanded 就会直接报 RenderFlex
          Expanded(child: table()),
        ],
      ),
    );

    return MphPage(
      header: MphPageHead(
        title: L.t('连接', hant: '連線', en: 'Connections'),
        tag: _Tag(
          text: state.singleMode ? L.s('单端口') : L.s('多端口'),
          color: state.singleMode ? kGreen : kIdle,
          icon: Icons.hub_rounded,
        ),
        actions: [
          _GhostButton(
            label: L.s('断开全部'),
            icon: Icons.power_settings_new_rounded,
            enabled: state.runningCount > 0,
            onTap: _killAll,
          ),
        ],
      ),
      fill: true,
      fillBody: body,
      children: const [],
    );
  }
}
