part of '../ui.dart';

/// 流量页：一行指标条 + 曲线（吃掉剩余高度）+ 端口表（表头 + 等宽行，内部滚动）。
///
/// 排版口径（对齐用户给的参考：Moltskin Browser 主列表）：
/// 工具栏一条、表格行对齐、状态徽标统一、少说明文字、留白克制。
/// 说明句只在「真的没数据」时出现一句，不再在每块下面挂解释。
class _TrafficPage extends StatelessWidget {
  const _TrafficPage({required this.state, this.onGoTab});

  final AppState state;

  /// 跳到连接页（0..7 的页索引）
  final ValueChanged<int>? onGoTab;

  Future<void> _killAll() async {
    for (final inst in state.scaleInstances) {
      if (!state.runtimeOf(inst.id).running) continue;
      await state.disconnect(inst.id, null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final instances = state.scaleInstances;

    Widget metricsBar() => MphLive(
      state: state,
      builder: (context) => Container(
        height: 58,
        padding: const EdgeInsets.symmetric(horizontal: MphSpace.lg),
        decoration: BoxDecoration(
          color: kPanel,
          borderRadius: BorderRadius.circular(MphRadius.lg),
          border: Border.all(color: kLine),
        ),
        child: LayoutBuilder(
          builder: (context, box) {
            // 窄窗口只留「当前上下行 + 端口数」，累计值让位，绝不横向溢出
            final wide = box.maxWidth >= 1020;
            final mid = box.maxWidth >= 720;
            return MphRow(
              children: [
                _BigMetric(
                  label: L.s('当前下行'),
                  value: fmtSpeed(state.downTotal),
                  color: kGreen,
                  icon: Icons.arrow_downward_rounded,
                  width: mid ? 172 : 140,
                ),
                _BarDivider(),
                _BigMetric(
                  label: L.s('当前上行'),
                  value: fmtSpeed(state.upTotal),
                  color: kInfo,
                  icon: Icons.arrow_upward_rounded,
                  width: mid ? 172 : 140,
                ),
                if (wide) ...[
                  _BarDivider(),
                  _MiniStat(
                    label: L.s('累计下行'),
                    value: fmtBytes(state.totalDownAll),
                  ),
                  const SizedBox(width: MphSpace.xxl),
                  _MiniStat(
                    label: L.s('累计上行'),
                    value: fmtBytes(state.totalUpAll),
                  ),
                  const SizedBox(width: MphSpace.xxl),
                  _MiniStat(label: L.s('连接'), value: '${state.connsTotal}'),
                ],
                const Spacer(),
                if (mid)
                  _Tag(
                    text: L.f('{0}/{1} 端口在跑', [
                      state.runningCount,
                      instances.length,
                    ]),
                    color: state.runningCount > 0 ? kGreen : kIdle,
                    icon: Icons.dns_rounded,
                  )
                else
                  MphNum.text(
                    '${state.runningCount}/${instances.length}',
                    size: MphTextSize.micro,
                    weight: FontWeight.w500,
                    color: state.runningCount > 0 ? kGreen : kIdle,
                  ),
              ],
            );
          },
        ),
      ),
    );

    // 曲线卡：grow=true 时吃掉剩余高度（有端口在跑，图要看得清）；
    // grow=false 时按内容收紧——没数据就一行空态，绝不拿 200 像素的框去套一句话。
    Widget chartCard({bool grow = true}) => MphLive(
      state: state,
      builder: (context) {
        final hasData =
            state.globalDownHist.any((v) => v > 0) ||
            state.globalUpHist.any((v) => v > 0);

        Widget plot() => LayoutBuilder(
          builder: (context, box) => SmoothChart(
            height: box.maxHeight.isFinite && box.maxHeight > 120
                ? box.maxHeight
                : 150,
            series: [
              ChartSeries(
                label: L.s('下行'),
                color: kGreen,
                data: state.globalDownHist,
              ),
              ChartSeries(
                label: L.s('上行'),
                color: kAccent,
                data: state.globalUpHist,
              ),
            ],
          ),
        );

        final empty = MphEmptyRow(
          title: state.runningCount == 0
              ? L.s('端口都没在跑，没有流量')
              : L.s('已连上，还没有流量经过端口'),
          icon: Icons.show_chart_rounded,
        );

        return Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              MphSpace.lg,
              MphSpace.md,
              MphSpace.lg,
              MphSpace.md,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: grow ? MainAxisSize.max : MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Text(
                      L.s('实时速率'),
                      style: TextStyle(
                        color: kText,
                        fontSize: MphTextSize.caption,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: MphSpace.md),
                    _Legend(color: kGreen, label: L.s('下行')),
                    const SizedBox(width: MphSpace.sm),
                    _Legend(color: kAccent, label: L.s('上行')),
                    const Spacer(),
                    Text(
                      L.s('近 90 秒'),
                      style: TextStyle(
                        color: kTextFaint,
                        fontSize: MphTextSize.micro,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: MphSpace.s6),
                if (grow)
                  Expanded(
                    child: hasData
                        ? plot()
                        : Align(alignment: Alignment.topCenter, child: empty),
                  )
                else if (hasData)
                  SizedBox(height: 150, child: plot())
                else
                  empty,
              ],
            ),
          ),
        );
      },
    );
    // 有档案就铺满：端口表撑到底、自己内部滚动；曲线卡只有真有端口在跑时才吃
    // 剩余高度，全停时收成一行空态，不再拉一块空框。
    final running = state.runningCount > 0;
    final showTable = instances.isNotEmpty;

    // 端口行列表：表内滚动，两种容器（Expanded / 固定高度）共用
    Widget portsList() => MphLive(
      state: state,
      builder: (context) => Scrollbar(
        thickness: 6,
        radius: const Radius.circular(3),
        child: ListView.builder(
          padding: const EdgeInsets.symmetric(
            horizontal: MphSpace.md,
            vertical: 2,
          ),
          itemCount: instances.length,
          itemBuilder: (context, index) => _PortTrafficRow(
            key: ValueKey(instances[index].id),
            state: state,
            inst: instances[index],
          ),
        ),
      ),
    );

    Widget portsTable({required bool grow}) => _Section(
      title: L.s('按端口'),
      icon: Icons.dns_outlined,
      count: '${instances.length}',
      grow: grow,
      children: [
        if (instances.isEmpty)
          MphEmptyRow(title: L.s('还没有端口档案'), icon: Icons.dns_outlined)
        else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(MphSpace.md, 0, MphSpace.md, 2),
            child: LayoutBuilder(
              builder: (context, box) {
                final narrow = box.maxWidth < 760;
                return Row(
                  children: [
                    const SizedBox(width: 22),
                    const SizedBox(width: MphSpace.s6),
                    SizedBox(
                      width: narrow ? 160 : 210,
                      child: Text(L.s('端口'), style: _thStyle),
                    ),
                    Expanded(child: Text(L.s('下行 / 上行'), style: _thStyle)),
                    if (!narrow) ...[
                      SizedBox(
                        width: 150,
                        child: Text(
                          L.s('累计下行'),
                          style: _thStyle,
                          textAlign: TextAlign.right,
                        ),
                      ),
                      const SizedBox(width: MphSpace.lg),
                    ],
                  ],
                );
              },
            ),
          ),
          if (grow)
            Expanded(child: portsList())
          else
            // 没有档案时才走这条：按行数给高度，别拉一块几百像素的空卡
            SizedBox(
              height: (instances.length * 46 + 8).clamp(60, 360).toDouble(),
              child: portsList(),
            ),
        ],
      ],
    );

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        metricsBar(),
        const SizedBox(height: MphSpace.md),
        if (running) Expanded(child: chartCard()) else chartCard(grow: false),
        const SizedBox(height: MphSpace.md),
        // 用户 2026-12-28 01:37：端口卡下半不能再留大片空白。
        // 端口行不多时按行数给高度（卡内仍有滚动），剩余高度全交给上面的曲线；
        // 以前这里用 Expanded，只有一行数据时整卡几百像素空着。
        portsTable(grow: false),
      ],
    );

    return MphPage(
      header: MphPageHead(
        title: L.t('流量', hant: '流量', en: 'Traffic'),
        tag: _Tag(
          text: state.singleMode ? L.s('单端口') : L.s('多端口'),
          color: state.singleMode ? kGreen : kIdle,
          icon: Icons.timeline_rounded,
        ),
        actions: [
          if (onGoTab != null)
            _GhostButton(
              label: L.s('看连接'),
              icon: Icons.receipt_long_rounded,
              onTap: () => onGoTab!(5),
            ),
          _GhostButton(
            label: L.s('断开全部'),
            icon: Icons.power_settings_new_rounded,
            enabled: state.runningCount > 0,
            onTap: _killAll,
          ),
        ],
      ),
      // 只要还有端口档案就恒铺满：曲线卡在有端口跑时吃掉剩余高度，端口表撑到底、
      // 自己内部滚动。没有档案才退化成按内容排的一列。这样页面底部不留半屏背景。
      fill: showTable,
      fillBody: showTable ? body : null,
      children: showTable ? const [] : [body],
    );
  }
}

TextStyle get _thStyle =>
    TextStyle(color: kTextFaint, fontSize: 10, letterSpacing: 0.4);

/// 单个端口的流量行：固定高度、列对齐（状态 / 名称+端口 / 实时上下行 / 累计）
class _PortTrafficRow extends StatelessWidget {
  const _PortTrafficRow({super.key, required this.state, required this.inst});

  final AppState state;
  final Instance inst;

  @override
  Widget build(BuildContext context) {
    final rt = state.runtimeOf(inst.id);
    final single = inst.id == AppState.kSingleId;
    return LayoutBuilder(
      builder: (context, box) {
        // 窄窗口：丢掉「累计」和迷你曲线，只留 状态 / 名称端口 / 实时上下行
        final narrow = box.maxWidth < 760;
        final tiny = box.maxWidth < 560;
        final nameWidth = tiny ? 120.0 : (narrow ? 160.0 : 210.0);
        return Container(
          height: 42,
          margin: const EdgeInsets.only(bottom: 4),
          padding: const EdgeInsets.symmetric(horizontal: MphSpace.sm),
          decoration: BoxDecoration(
            color: kPanelSoft,
            borderRadius: BorderRadius.circular(MphRadius.md),
            border: Border.all(color: kLine.withValues(alpha: 0.6)),
          ),
          child: Row(
            children: [
              Icon(
                rt.running
                    ? Icons.play_circle_outline_rounded
                    : Icons.pause_circle_outline_rounded,
                size: MphIcon.xs,
                color: rt.running ? kGreen : kTextFaint,
              ),
              const SizedBox(width: MphSpace.s6),
              SizedBox(
                width: nameWidth,
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        single ? L.f('{0} · 单口', [inst.name]) : inst.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: kText,
                          fontSize: MphTextSize.caption,
                        ),
                      ),
                    ),
                    const SizedBox(width: MphSpace.xs),
                    MphNum.text(
                      '${inst.port}',
                      size: MphTextSize.micro,
                      weight: FontWeight.w400,
                      color: kTextDim,
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Row(
                  children: [
                    SizedBox(
                      width: narrow ? 78 : 96,
                      child: MphNum.text(
                        '↓ ${fmtSpeed(rt.metrics.down)}',
                        size: MphTextSize.micro + 0.5,
                        color: kGreen,
                      ),
                    ),
                    SizedBox(
                      width: narrow ? 78 : 96,
                      child: MphNum.text(
                        '↑ ${fmtSpeed(rt.metrics.up)}',
                        size: MphTextSize.micro + 0.5,
                        color: kInfo,
                      ),
                    ),
                    if (!narrow && rt.running)
                      Expanded(
                        child: SmoothChart(
                          height: 28,
                          showAxis: false,
                          series: [
                            ChartSeries(
                              label: L.s('下行'),
                              color: kGreen,
                              data: rt.metrics.downHist,
                            ),
                            ChartSeries(
                              label: L.s('上行'),
                              color: kAccent,
                              data: rt.metrics.upHist,
                            ),
                          ],
                        ),
                      )
                    else if (!narrow)
                      Expanded(
                        child: Text(
                          L.s('未运行'),
                          style: TextStyle(
                            color: kTextOff,
                            fontSize: MphTextSize.micro,
                          ),
                        ),
                      )
                    else
                      const Spacer(),
                  ],
                ),
              ),
              if (!narrow) ...[
                SizedBox(
                  width: 150,
                  child: MphNum.text(
                    fmtBytes(rt.metrics.totalDown),
                    size: MphTextSize.micro,
                    weight: FontWeight.w400,
                    color: kTextDim,
                    align: TextAlign.right,
                  ),
                ),
                const SizedBox(width: MphSpace.lg),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _BarDivider extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 24,
    margin: const EdgeInsets.symmetric(horizontal: MphSpace.lg),
    color: kLine,
  );
}

class _BigMetric extends StatelessWidget {
  const _BigMetric({
    required this.label,
    required this.value,
    required this.color,
    required this.icon,
    this.width,
  });

  final String label;
  final String value;
  final Color color;
  final IconData icon;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final body = Row(
      children: [
        Icon(icon, size: MphIcon.xs, color: color),
        const SizedBox(width: MphSpace.s6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(color: kTextDim, fontSize: MphTextSize.micro),
            ),
            MphNum.text(
              value,
              size: MphTextSize.numLarge,
              weight: FontWeight.w600,
              color: color,
            ),
          ],
        ),
      ],
    );
    if (width == null) return body;
    return SizedBox(width: width, child: body);
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(color: kTextFaint, fontSize: MphTextSize.micro),
        ),
        MphNum.text(
          value,
          size: MphTextSize.caption,
          weight: FontWeight.w500,
          color: kTextDim,
        ),
      ],
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 3,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(color: kTextDim, fontSize: MphTextSize.micro),
        ),
      ],
    );
  }
}
