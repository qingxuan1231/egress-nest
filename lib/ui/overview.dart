part of '../ui.dart';

/// 系统代理那一排小按钮统一样式：紧凑、不抢视觉
final ButtonStyle _miniBtn = TextButton.styleFrom(
  minimumSize: const Size(0, 26),
  padding: const EdgeInsets.symmetric(horizontal: 6),
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
  visualDensity: VisualDensity.compact,
  textStyle: TextStyle(fontSize: MphTextSize.micro),
);

/// 实例卡固定高度：卡里每一行都是固定槽位，运行/停止/报错都等高，
/// 网格里不再出现「有内容的卡高、没内容的卡矮」（用户反馈的「每个实例高度不统一」）。
const double _kInstanceCardHeight = 298;

/// 端口速览列表右侧给滚动条留的空槽宽度：滚动条压在空槽上，不压最后一列的字
const double kSpeedGutter = 10;

/// 总览页：模式切换 + 全局指标 + 实例卡片网格（单端口模式下换成单端口工作台）
///
/// 页头（模式切换/标题/状态/主操作）吸顶，正文只在下面滚；
/// 单端口模式的节点搜索也放在页头，列表往下滚时搜索框不会跑掉。
class _Overview extends StatefulWidget {
  const _Overview({required this.state, required this.onGoTab});

  final AppState state;
  final void Function(int tab) onGoTab;

  @override
  State<_Overview> createState() => _OverviewState();
}

class _OverviewState extends State<_Overview> {
  final ValueNotifier<String> _nodeQuery = ValueNotifier<String>('');

  AppState get state => widget.state;

  @override
  void dispose() {
    _nodeQuery.dispose();
    super.dispose();
  }

  Future<void> _guard(Future<void> Function() action) async {
    try {
      await action();
    } catch (err) {
      if (mounted) {
        toast(
          context,
          L.err(err is StateError ? err.message : err.toString()),
          error: true,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final single = state.singleMode;
    final rt = state.runtimeOf(AppState.kSingleId);
    final statusText = single
        ? (state.singleRunning
              ? L.s('正在运行')
              : (rt.status == InstStatus.error ? L.s('异常') : L.s('已停止')))
        : L.f('{0} 个实例', [state.scaleInstances.length]);
    final statusColor = single
        ? (state.singleRunning
              ? kGreen
              : (rt.status == InstStatus.error ? kRed : kIdle))
        : kIdle;

    final actions = single
        ? <Widget>[
            _PrimaryButton(
              label: state.singleStarting
                  ? L.s('启动中…')
                  : (state.singleRunning ? L.s('停止') : L.s('启动')),
              icon: state.singleRunning
                  ? Icons.stop_rounded
                  : Icons.play_arrow_rounded,
              enabled: !state.singleStarting,
              loading: state.singleStarting,
              tooltip: null,
              // 顶栏按钮定宽：文字从「启动」变「启动中…」时按钮不变宽，
              // 否则整排按钮会被推着左右移动。这里给的是**最小宽度**，
              // 要能容下最长的「启动中…」，短态由内容居中，长态不再被截断。
              width: 120,
              onTap: () => _guard(() async {
                if (state.singleRunning) {
                  await state.stopSingle();
                } else {
                  await state.startSingle();
                }
              }),
            ),
          ]
        : <Widget>[
            _GhostButton(
              label: L.t('全部启动', hant: '全部啟動', en: 'Start all'),
              icon: Icons.play_arrow_rounded,
              tooltip: null,
              width: 96,
              onTap: () => _guard(state.startAll),
            ),
            _GhostButton(
              label: L.t('全部停止', hant: '全部停止', en: 'Stop all'),
              icon: Icons.stop_rounded,
              tooltip: null,
              width: 96,
              onTap: () => _guard(state.stopAll),
            ),
            _PrimaryButton(
              label: L.t('新建', hant: '新增', en: 'New'),
              icon: Icons.add_rounded,
              tooltip: null,
              width: 78,
              onTap: () => showInstanceDialog(context, state),
            ),
          ];

    // 宽屏一律仪表盘式固定高度：模块自适应窗口，列表在自己区域里滚，
    // 页面外层不出大滚动条（单端口也一样——以前单端口是整页长滚动）。
    // 断点按内容区实际宽度取（侧栏开合不再改变布局）
    // 单端口没启动时没有节点可排：整页定高只会把空态卡拉成满屏（用户投诉过），
    // 这种时候按内容高度排，页面高度 = 卡片高度之和。
    // 用户 2026-12-28 01:37 第 1 条：1100×700 这种中等窗口也要「关键模块同页可见」，
    // 不能把右栏挤到下面去让整页滚。内容宽 ≥780 就走固定高度仪表盘（单口两栏骨架），
    // 再窄（<780）才退回按内容排的单列 + 页面滚动。
    // 用户 2026-12-28 03:0x：单端口宽屏必须是原本的两栏骨架（并排、不整页滚），
    // 只有窄窗才单列。多端口仍按内容高排（本地端口｜端口速览 并排，全局流量在下）。
    final mq = MediaQuery.sizeOf(context);
    // 用户 2026-12-28 04:29 第 5 条：多实例也要「端口档案内嵌滚动、上面各行固定」——
    // 之前只有单端口走 fill，多实例整页跟着滚，档案区永远做不到固定表头。
    // 多实例给更宽的断点（三卡并排各要 ~380），窗口不够就退回窄窗单列整页滚。
    // 多实例按「内容宽」判：用户 2026-12-30 要求鼠标放哪就滚哪块，页面本身不
    // 再整屏滚（以前断点 1200 窗宽，1083 窗就退回整页滚，表现成「同一页有的地方
    // 局部滚、有的地方整屏滚」）。内容宽 ≥950 就给仪表盘形态。
    final fill =
        (single ? mq.width >= 1000 : mphContentWidth(context) >= 950) &&
        mq.height >= (single ? 860 : 900);
    return MphPage(
      fill: fill,
      fillBody: fill
          ? (single
                ? _SingleBody(state: state, nodeQuery: _nodeQuery, fill: true)
                : _MultiBody(state: state, onGuard: _guard, fill: true))
          : null,
      header: MphPageHead(
        // 标题留空：当前模式由最左侧的分段控件本身表达（用户明确要求去掉「多端口/单端口」标题）
        title: '',
        leading: _ModeSwitch(
          single: single,
          busy: state.singleStarting,
          onMulti: () => _guard(() async {
            final ctx = context;
            await state.leaveSingleMode();
            if (ctx.mounted) toast(ctx, L.s('已切回多实例模式，单端口已停止'));
          }),
          onSingle: () => _guard(() async {
            final ctx = context;
            await state.enterSingleMode();
            if (ctx.mounted) toast(ctx, L.s('已切到单端口模式，只留一个端口在跑'));
          }),
        ),
        tag: _Tag(
          text: statusText,
          color: statusColor,
          icon: single
              ? (state.singleRunning
                    ? Icons.play_circle_outline_rounded
                    : Icons.pause_circle_outline_rounded)
              : Icons.dns_outlined,
        ),
        search: single
            ? MphSearchField(
                hint: L.s('搜索节点 / 地区'),
                onChanged: (value) => _nodeQuery.value = value,
              )
            : null,
        actions: actions,
      ),
      children: fill
          ? const []
          : [
              if (single)
                _SingleBody(state: state, nodeQuery: _nodeQuery)
              else
                _MultiBody(state: state, onGuard: _guard),
            ],
    );
  }
}

/// 多实例主体：指标条 +（全局流量｜本地端口）+ 实例网格
///
/// [fill] 为真时按仪表盘排：整块撑满窗口高度，实例列表在自己的区域里滚，
/// 页面外层不再出现「被 5 张卡拉成一屏半」的长滚动条。
class _MultiBody extends StatelessWidget {
  const _MultiBody({
    required this.state,
    required this.onGuard,
    this.fill = false,
  });

  final AppState state;
  final Future<void> Function(Future<void> Function()) onGuard;
  final bool fill;

  @override
  Widget build(BuildContext context) {
    // 用户 2026-12-28 04:29 第 6 条：全局流量关/停时高度与启动时一致，
    // 坡峰图区域同高（118），空态也占同样高度、诚实写「没在跑」。
    // 用户 2026-12-28 04:29 第 6 条 + 05:52 第 3 条：全局流量关/停时高度与启动时一致，
    // 卡内曲线铺满剩余高度，0 速率基线压到贴着卡的下边距（不再在半空悬着），
    // 停/启都是同一块高度。
    Widget trafficCardOf({bool grow = false}) {
      final collapsed = state.store.trafficCollapsed;
      Widget area() => state.runningCount > 0
          ? MphLive(
              state: state,
              builder: (context) => SmoothChart(
                bottomPad: 8,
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
            )
          : Center(
              child: MphEmptyRow(
                icon: Icons.show_chart_rounded,
                title: L.s('端口没跑，暂无流量'),
              ),
            );
      return Card(
        child: Padding(
          padding: MphInset.card,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: grow ? MainAxisSize.max : MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    L.s('全局流量'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(width: MphSpace.sm),
                  Expanded(
                    child: MphLive(
                      state: state,
                      builder: (context) => MphNum.text(
                        '↓ ${fmtSpeed(state.downTotal)}   ↑ ${fmtSpeed(state.upTotal)}',
                        size: MphTextSize.numSmall,
                        weight: FontWeight.w600,
                      ),
                    ),
                  ),
                  MphLive(
                    state: state,
                    builder: (context) => MphNum.text(
                      L.f('累计 ↓ {0}  ↑ {1}', [
                        fmtBytes(state.totalDownAll),
                        fmtBytes(state.totalUpAll),
                      ]),
                      size: MphTextSize.micro,
                      weight: FontWeight.w400,
                      color: kTextFaint,
                    ),
                  ),
                  const SizedBox(width: MphSpace.sm),
                  _FoldToggle(
                    collapsed: collapsed,
                    tooltip: '全局流量',
                    onTap: () => state.toggleTrafficCollapsed(),
                  ),
                ],
              ),
              const SizedBox(height: MphSpace.s6),
              // 折叠时只留这一行，坡峰图区整体收起，高度让给下面的端口档案
              if (!collapsed) ...[
                // 这一块每秒重画，给它自己的边界，不牵动整页
                if (grow)
                  Expanded(child: area())
                else
                  SizedBox(height: 78, child: area()),
              ],
            ],
          ),
        ),
      );
    }

    final trafficCard = trafficCardOf();

    // 卡内正文（标题固定、正文卡内滚）：三卡等高时也不溢出、不留半行
    // 用户 2026-12-30 00:14：这张卡下半截是空的，把空白收挤。
    // 上半组（PAC + 端口指标）贴顶，下半组（接管 + 注册表 + 按钮）贴底，
    // 中间的空白由 spaceBetween 吸收，卡内不再留一坨空底。
    Widget localBody() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _CopyRow(
              label: 'PAC',
              value: '127.0.0.1:${state.pacPort}',
              trailing: state.pacRunning ? L.s('运行中') : L.s('未运行'),
              onCopy: () {
                Clipboard.setData(
                  ClipboardData(text: 'http://127.0.0.1:${state.pacPort}'),
                );
                toast(context, L.s('已复制 PAC 地址'));
              },
            ),
            const SizedBox(height: MphSpace.s6),
            // 第一个端口卡片的收起/展开就在这一块（用户 2026-12-29 23:07）：
            // 绿框 = 第一个端口在跑，灰框 = 已停止；收起时名字和出口 IP 并到同一行。
            MphLive(
              state: state,
              builder: (context) {
                final ordered = state.store.orderedInstances;
                if (ordered.isEmpty) return const SizedBox.shrink();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 收起/展开按钮就贴在这一行右端，不再单占一行留白
                    Row(
                      children: [
                        // 窄卡时两个指标自己换行，不把右边按钮挤出去
                        Expanded(
                          child: Wrap(
                            spacing: MphSpace.s6,
                            runSpacing: MphSpace.xs,
                            children: [
                              _StatPill(
                                label: L.s('运行中'),
                                value:
                                    '${state.runningCount} / ${state.scaleInstances.length}',
                                icon: Icons.play_circle_outline_rounded,
                              ),
                              _StatPill(
                                label: L.s('连接'),
                                value: '${state.connsTotal}',
                                icon: Icons.link_rounded,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: MphSpace.s6),
                        _FirstPortToggle(state: state),
                      ],
                    ),
                    // 收起时名字和出口 IP 铺满一行，紧贴在按钮下面
                    if (state.store.firstPortCollapsed) ...[
                      const SizedBox(height: MphSpace.xs),
                      _FirstPortInline(state: state, inst: ordered.first),
                    ],
                  ],
                );
              },
            ),
            const SizedBox(height: MphSpace.sm),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 系统层：PAC 只是「接口」，不等于接管系统网络。这里把两件事分开说清楚，
            // 默认谁都不写注册表；只有打开「接管」才动系统设置，关掉还原原值。
            const Divider(height: 1),
            const SizedBox(height: MphSpace.s6),
            MphLive(
              state: state,
              builder: (context) {
                final sys = state.systemProxy;
                final dead = state.pacDeadPorts;
                final hijacked = state.systemHijacked;
                final on = state.store.systemTakeover;
                final points = state.systemPointsToUs;
                final hasPorts = state.alivePorts.isNotEmpty;
                // 「已生效」只有三件事同时成立才算：开关开着、注册表真指向本应用、
                // 至少一个端口在跑。只看其中一个就会出现「0/5 全停还写已生效」的假状态。
                final effective = on && points && hasPorts;
                // 红字只允许一条：以前这里同时输出「接管没生效…」和
                // systemProxyWarning 的同一句话，屏幕上就是两行一样的红字。
                final red = hijacked
                    ? L.f('接管被{0}改回', [state.systemOwnerHint])
                    : null;
                final String note;
                if (hijacked) {
                  note = L.s('被守护进程改回，点「重新接管」');
                } else if (on && !hasPorts) {
                  note = L.s('没有端口在跑：PAC 不指出口');
                } else if (effective) {
                  note = '';
                } else {
                  note = '';
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          L.s('接管系统网络代理'),
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        const SizedBox(width: MphSpace.s6),
                        _Tag(
                          text: effective
                              ? L.s('已生效')
                              : (on ? L.s('未生效') : L.s('未接管')),
                          color: effective ? kGreen : (on ? kRed : kIdle),
                          icon: effective
                              ? Icons.verified_rounded
                              : (on
                                    ? Icons.report_gmailerrorred_rounded
                                    : Icons.remove_circle_outline_rounded),
                        ),
                        const Spacer(),
                        MphSwitch(
                          // 用户 2026-12-28 报：端口没启用时点了开关，提示「已开启」但
                          // 开关不动、也关不掉。原因是这里显示的是「是否已生效」，
                          // 没有端口在跑就恒为 false —— 点下去永远是「开」，关不掉。
                          // 开关必须只表示「接管开着没有」（store.systemTakeover），
                          // 生效与否交给左边「已生效/未生效」标签和红字说明。
                          value: on,
                          tip: L.s('开才写系统代理/PAC，关掉恢复原值'),
                          onChanged: (want) async {
                            final msg = want
                                ? await state.takeoverSystem()
                                : await state.releaseSystem();
                            if (context.mounted) toast(context, msg);
                          },
                        ),
                      ],
                    ),
                    if (red != null)
                      Text(
                        red,
                        maxLines: 3,
                        style: TextStyle(
                          color: kRed,
                          fontSize: MphTextSize.micro,
                        ),
                      ),
                    // 空说明不占一行：卡片本来就紧，别留空行
                    if (note.isNotEmpty)
                      Text(
                        note,
                        maxLines: 2,
                        style: TextStyle(
                          color: hijacked
                              ? kRed
                              : (on && !hasPorts ? kWarn : kTextFaint),
                          fontSize: MphTextSize.micro,
                        ),
                      ),
                    // 端口全停时接管被自动关掉的那一句：必须写在界面上，
                    // 不能让用户以为开关自己坏了
                    if (state.takeoverNote.isNotEmpty)
                      Text(
                        state.takeoverNote == 'stopped'
                            ? L.s('端口全停，已自动恢复接管前设置')
                            : L.f('接管已停，恢复原设置失败：{0}', [
                                state.takeoverNoteDetail,
                              ]),
                        maxLines: 2,
                        style: TextStyle(
                          color: state.takeoverNote == 'stopped' ? kWarn : kRed,
                          fontSize: MphTextSize.micro,
                        ),
                      ),
                    // 注册表原文：状态条的「证据」，不用用户去 regedit 里猜
                    Text(
                      L.f('注册表：{0}', [sys.summary]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: kTextDim,
                        fontSize: MphTextSize.micro,
                      ),
                    ),
                    if (hijacked)
                      Wrap(
                        spacing: 2,
                        children: [
                          TextButton(
                            onPressed: () async {
                              final msg = await state.takeoverSystem(
                                port: state.store.takeoverMode == 'port'
                                    ? (state.scaleInstances.isEmpty
                                          ? state.store.singlePort
                                          : state.scaleInstances.first.port)
                                    : null,
                              );
                              if (context.mounted) toast(context, msg);
                            },
                            style: _miniBtn,
                            child: Text(L.s('重新接管')),
                          ),
                          TextButton(
                            onPressed: () async {
                              final msg = await state.releaseSystem();
                              if (context.mounted) toast(context, msg);
                            },
                            style: _miniBtn,
                            child: Text(L.s('还原并关闭接管')),
                          ),
                        ],
                      ),
                    // 规则指向的端口停了：PAC 已经把这条剔除（不会指死端口、也不会直连），
                    // 这里只说清「这些域名现在被拒绝」，不再吓人说浏览器连不上
                    if (dead.isNotEmpty)
                      Text(
                        L.f('{0} 未运行，域名被拒', [dead.join('、')]),
                        maxLines: 2,
                        style: TextStyle(
                          color: kWarn,
                          fontSize: MphTextSize.micro,
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 2,
              children: [
                TextButton(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: state.pacAllUrl));
                    toast(context, L.f('已复制 PAC 地址：{0}', [state.pacAllUrl]));
                  },
                  style: _miniBtn,
                  child: Text(L.s('复制 PAC 地址')),
                ),
                TextButton(
                  onPressed: () {
                    final port = state.singleMode
                        ? state.store.singlePort
                        : (state.scaleInstances.isEmpty
                              ? state.store.singlePort
                              : state.scaleInstances.first.port);
                    Clipboard.setData(ClipboardData(text: '127.0.0.1:$port'));
                    toast(context, L.f('已复制代理地址 127.0.0.1:{0}', [port]));
                  },
                  style: _miniBtn,
                  child: Text(L.s('复制代理地址')),
                ),
                TextButton(
                  onPressed: () async {
                    final msg = await state.takeoverSystem(
                      port: state.singleMode
                          ? state.store.singlePort
                          : (state.scaleInstances.isEmpty
                                ? state.store.singlePort
                                : state.scaleInstances.first.port),
                    );
                    if (context.mounted) toast(context, msg);
                  },
                  style: _miniBtn,
                  child: Text(L.s('接管为固定端口')),
                ),
              ],
            ),
          ],
        ),
      ],
    );
    // 等高形态（多实例仪表盘三卡并列）：标题固定，正文卡内滚，卡底边永远抵到行底
    Widget localCardOf({required bool fill}) => Card(
      child: Padding(
        padding: MphInset.card,
        child: fill
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    L.s('本地端口'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: MphSpace.s6),
                  Expanded(
                    child: Scrollbar(
                      thickness: 6,
                      radius: const Radius.circular(3),
                      // 底线拉到可用高度：两组内容一贴顶一贴底，中间空白收掉
                      child: LayoutBuilder(
                        builder: (context, box) => MphWheelScroll(
                          step: 40,
                          child: Padding(
                            // 右侧留滚动条空槽：不然滚动条压在「展开」按钮和开关上
                            padding: const EdgeInsets.only(right: kSpeedGutter),
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                minHeight: box.maxHeight,
                              ),
                              child: localBody(),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    L.s('本地端口'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: MphSpace.s6),
                  localBody(),
                ],
              ),
      ),
    );
    final localCard = localCardOf(fill: false);

    // 端口速览（用户 2026-12-28 04:29 第 4 条）：
    // 一行写「端口名 · 代理端口 · 出口 IP · 地区 · 延迟」，行高统一 30、最多显示 8 行，
    // 超过 8 行在卡内滚；三卡等高时正文卡内滚，卡底边永远齐平。
    Widget portsCardOf({required bool fill}) {
      const rowH = 30.0;
      const gap = 4.0;
      Widget rowOf(Instance inst) {
        final rt = state.runtimeOf(inst.id);
        final m = rt.metrics;
        final code = m.exitCountryCode;
        final region = code.isEmpty ? L.s('未检测') : code;
        // 状态源唯一：这一行只认 metrics（与端口档案卡、出口类型小标同一份数据），
        // 出口 IP / 地区 / 类型 / 延迟直接取 metrics。
        // 批量重测的逐口快照只在「正在测这一口」时提示进度；它记的旧 success/fail
        // 绝不能覆盖后来的新出口（用户 2026-12-28 实测：换了地区池后速览还红着「不通」）。
        final retest = state.portRetest[inst.id];
        final retestBusy = retest != null && retest.status == 'probing';
        // 只读 metrics 决定这一行显示什么（见 lib/port_row_phase.dart：
        // 批量重测快照只能表达「正在测」，旧成功/失败结论不参与显示）。
        final phase = portRowPhase(
          retestBusy: retestBusy,
          running: rt.running,
          checking: m.exitChecking,
          ip: m.exitIp,
          error: m.exitIpError,
        );
        final hasIp = phase == PortRowPhase.hasIp;
        final ipFail = phase == PortRowPhase.failed;
        // 延迟与档案卡同源：有出口就用 metrics.latencyMs（也就是卡上那个 1950ms），
        // 没有出口才退回地区池最近一次的敲门延迟。
        final delay = hasIp ? m.latencyMs : rt.pool.delays[rt.pool.node];
        final dotColor = retestBusy
            ? kAccent
            : (ipFail
                  ? kRed
                  : (phase == PortRowPhase.checking
                        ? kAccent
                        : (!rt.running
                              ? kIdle
                              : (hasIp ? kGreen : kTextFaint))));
        return Row(
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: dotColor,
              ),
            ),
            const SizedBox(width: MphSpace.xs),
            Expanded(
              child: Text(
                inst.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: MphTextSize.micro, color: kTextDim),
              ),
            ),
            MphNum.text(
              ':${inst.port}',
              size: MphTextSize.micro,
              weight: FontWeight.w400,
              color: kTextFaint,
            ),
            const SizedBox(width: MphSpace.s6),
            SizedBox(
              width: 90,
              child: Tooltip(
                message: switch (phase) {
                  PortRowPhase.retestBusy => L.s('正在经本端口实测出口 IP'),
                  PortRowPhase.checking => L.s('正在检测出口 IP'),
                  PortRowPhase.hasIp => exitOrgTip(m),
                  PortRowPhase.failed => L.err(m.exitIpError),
                  _ => L.s('还没检测出口 IP'),
                },
                child: Text(
                  switch (phase) {
                    PortRowPhase.retestBusy => L.s('重测中…'),
                    PortRowPhase.checking => L.s('检测中…'),
                    PortRowPhase.hasIp => ipDisplay(m.exitIp),
                    PortRowPhase.failed => L.s('不通'),
                    _ => '—',
                  },
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: MphTextSize.micro,
                    color: switch (phase) {
                      PortRowPhase.failed => kRed,
                      PortRowPhase.checking => kAccent,
                      PortRowPhase.hasIp => kTextDim,
                      _ => kTextFaint,
                    },
                  ),
                ),
              ),
            ),
            const SizedBox(width: MphSpace.s6),
            // 地区 + 出口类型（用户 2026-12-28）：上面两位码、下面机房/住宅/移动网络，
            // 悬停看 ISP、ASN 与「IP 数据库标注、仅参考」的说明。
            // 竖排两行是为了不把行宽撑爆（三卡并排时每张卡只有三百来像素）。
            SizedBox(
              width: 40,
              child: Tooltip(
                message: exitOrgTip(m),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      region,
                      maxLines: 1,
                      style: TextStyle(
                        fontSize: MphTextSize.micro,
                        height: 1.15,
                        color: code.isEmpty ? kTextFaint : kGreen,
                      ),
                    ),
                    if (m.exitIp.isNotEmpty)
                      Text(
                        exitKindText(m),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 9,
                          height: 1.15,
                          color: kTextFaint,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: MphSpace.s6),
            // 延迟：没跑 / 没测都写明，不拿空格冒充 0 ms；与档案卡同一个数字
            SizedBox(
              width: 42,
              child: Tooltip(
                message: hasIp ? L.f('{0}ms', ['${m.latencyMs}']) : '',
                child: Text(
                  switch (phase) {
                    PortRowPhase.retestBusy => L.s('实测中'),
                    PortRowPhase.stopped => L.s('已停止'),
                    PortRowPhase.hasIp => '${m.latencyMs}ms',
                    PortRowPhase.failed => L.s('不通'),
                    _ =>
                      delay == null
                          ? L.s('未测')
                          : (delay <= 0 ? L.s('超时') : '${delay}ms'),
                  },
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: MphTextSize.micro,
                    color: switch (phase) {
                      PortRowPhase.failed => kRed,
                      PortRowPhase.hasIp => kGreen,
                      PortRowPhase.stopped => kTextFaint,
                      _ => (delay == null || delay <= 0) ? kTextFaint : kGreen,
                    },
                  ),
                ),
              ),
            ),
          ],
        );
      }

      Widget body(double h) => MphLive(
        state: state,
        builder: (context) {
          final list = state.scaleInstances;
          if (list.isEmpty) {
            return Center(
              child: Text(
                L.s('还没有端口档案'),
                style: TextStyle(
                  color: kTextFaint,
                  fontSize: MphTextSize.micro,
                ),
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < list.length; i++) ...[
                if (i > 0) const SizedBox(height: gap),
                SizedBox(height: h, child: rowOf(list[i])),
              ],
            ],
          );
        },
      );

      return Card(
        child: Padding(
          padding: MphInset.card,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      L.s('端口速览'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                  ),
                  const SizedBox(width: MphSpace.s6),
                  Flexible(
                    child: Text(
                      L.f('{0} 个端口', [state.scaleInstances.length]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: kTextFaint,
                        fontSize: MphTextSize.micro,
                      ),
                    ),
                  ),
                  // 三列各 1/3 时卡片只有约 300 宽，这一行原来定宽 188 会顶出右边 14px；
                  // 改成占满剩余宽度 + 右对齐 + 省略，行宽不再被它撑破（宽卡靠右显示不变）
                  Expanded(
                    child: Text(
                      L.s('出口 IP · 地区 · 类型 · 延迟'),
                      textAlign: TextAlign.right,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: kTextFaint,
                        fontSize: MphTextSize.micro,
                      ),
                    ),
                  ),
                  // 与列表右侧空槽对齐，标题最后一列不压在滚动条下面
                  const SizedBox(width: kSpeedGutter),
                ],
              ),
              // 类型口径说明已删（2026-12-29 用户：卡片不写说明文字，只有标签与状态）
              // 需要完整口径时看 onHover 的详情，不再占一行
              const SizedBox(height: MphSpace.s6),
              // 用户 2026-12-28 04:29 第 4 条：端口速览最多 8 行，第 9 个起卡内滚；
              // 撑满形态下行高按可用高度均分，8 行正好铺满卡，不在卡里留一大片空。
              if (fill)
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      const maxRows = 8;
                      const minRowH = 26.0;
                      final n = state.scaleInstances.length;
                      final total = n == 0 ? 1 : n;
                      final cap = total > maxRows ? maxRows : total;
                      // 用户 2026-12-28 05:52 第 1 条：可见行数按**整行**取，
                      // 行高均分到刚好填满可见区 —— 底线不会切出半行。
                      final fit = box.maxHeight.isFinite
                          ? ((box.maxHeight + gap) / (minRowH + gap)).floor()
                          : cap;
                      final rows = fit < 1 ? 1 : (fit > cap ? cap : fit);
                      final h = ((box.maxHeight - gap * (rows - 1)) / rows)
                          .clamp(minRowH, 40.0);
                      final viewport = rows * h + gap * (rows - 1);
                      return SizedBox(
                        height:
                            box.maxHeight.isFinite && viewport > box.maxHeight
                            ? box.maxHeight
                            : viewport,
                        child: Scrollbar(
                          thickness: 6,
                          radius: const Radius.circular(3),
                          // 滚动条画在滚动区右边缘上，会盖住最后一列（延迟/状态）。
                          // 给滚动内容留出同宽的空槽，滚动条只压空白，不压字。
                          child: MphWheelScroll(
                            // 一格滚轮 = 一行端口
                            step: h + gap,
                            child: Padding(
                              padding: const EdgeInsets.only(
                                right: kSpeedGutter,
                              ),
                              child: body(h),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                )
              else
                // 按内容收高，但封顶 8 行；第 9 个起在卡内滚
                ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxHeight: rowH * 8 + gap * 7 + 2,
                  ),
                  child: Scrollbar(
                    thickness: 6,
                    radius: const Radius.circular(3),
                    child: MphWheelScroll(
                      step: rowH + gap,
                      child: Padding(
                        padding: const EdgeInsets.only(right: kSpeedGutter),
                        child: body(rowH),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }

    final portsCard = portsCardOf(fill: false);

    // 第一个端口（兼容口 7897）可以收起：名字和出口 IP 并进「本地端口」那一行，
    // 卡片从档案网格里摘掉，不占位。
    final firstInst = state.store.orderedInstances.isNotEmpty
        ? state.store.orderedInstances.first
        : null;
    final firstCollapsed = firstInst != null && state.store.firstPortCollapsed;
    final cards = firstCollapsed
        ? state.scaleInstances.where((i) => i.id != firstInst.id).toList()
        : state.scaleInstances;

    // 端口档案标题行：宽屏撑满形态与窄屏形态共用这一份。
    // 用户 2026-12-28 实测：1920 宽窗口下「批量重测」不见了 —— 因为那份标题行是
    // 另一处单独写的，只加了按钮到窄屏那份。现在两边都调这里，不再各写一遍。
    Widget archiveHeaderOf(BuildContext ctx) => LayoutBuilder(
      builder: (_, box) {
        // 窄窗（<860）先省掉「出口 IP 互斥」文字与协议下拉的宽边，只留图标与开关，
        // 避免这一行被撑出横向溢出（测试 760×820 会撞到）。
        final compact = box.maxWidth < 860;
        return Row(
          children: [
            Text(L.s('端口档案'), style: Theme.of(ctx).textTheme.titleSmall),
            const SizedBox(width: MphSpace.s6),
            Text(
              // 计数跟「档案里真正有卡」的数量一致：第一个端口收起时它不算在内
              L.f('{0} 个', [cards.length]),
              style: TextStyle(color: kTextFaint, fontSize: MphTextSize.micro),
            ),
            if (state.portRetestRunning) ...[
              const SizedBox(width: MphSpace.s6),
              Text(
                L.f('批量重测 {0}/{1}', [
                  state.portRetestDone,
                  state.portRetestTotal,
                ]),
                style: TextStyle(color: kAccent, fontSize: MphTextSize.micro),
              ),
            ],
            const Spacer(),
            // 复制链接用哪个协议：选一次，下面每张卡的复制也跟着走
            SizedBox(
              width: compact ? 100 : 124,
              child: MphSelect<String>(
                value: state.store.linkScheme,
                dense: true,
                icon: compact ? null : Icons.link_rounded,
                tooltip: L.s('复制链接用哪个协议'),
                options: const [
                  MphOption('socks5h', 'socks5h'),
                  MphOption('socks5', 'socks5'),
                  MphOption('http', 'http'),
                  MphOption('https', 'https'),
                ],
                onChanged: (v) => onGuard(() => state.setLinkScheme(v)),
              ),
            ),
            const SizedBox(width: MphSpace.s6),
            // 一键复制：按上面选的协议，把本档案里所有端口拼成链接，一行一个
            _GhostButton(
              label: L.s('复制链接'),
              icon: Icons.copy_all_rounded,
              tooltip: L.s('按上面协议复制全部端口'),
              width: compact ? 84 : 96,
              onTap: () => onGuard(() async {
                final scheme = state.store.linkScheme;
                final ports = state.store.orderedInstances
                    .map((i) => i.port)
                    .toList();
                if (ports.isEmpty) return;
                await Clipboard.setData(
                  ClipboardData(
                    text: ports.map((p) => '$scheme://127.0.0.1:$p').join('\n'),
                  ),
                );
                if (!ctx.mounted) return;
                toast(ctx, L.f('已复制 {0} 行', [ports.length]));
              }),
            ),
            const SizedBox(width: MphSpace.md),
            // 批量重测：一键逐口实测出口 IP 与连通性，失败标红、可中途取消
            _GhostButton(
              label: state.portRetestRunning ? L.s('取消重测') : L.s('批量重测'),
              icon: state.portRetestRunning
                  ? Icons.cancel_outlined
                  : Icons.refresh_rounded,
              tooltip: L.s('逐口实测出口与连通性，可取消'),
              width: compact ? 96 : 104,
              onTap: () => onGuard(() async {
                if (state.portRetestRunning) {
                  state.cancelPortRetest();
                } else {
                  await state.retestAllPorts();
                }
              }),
            ),
            const SizedBox(width: MphSpace.md),
            Tooltip(
              message: L.s('运行端口出口 IP 不重复，撞了自动换节点'),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!compact)
                    Text(
                      L.s('出口 IP 互斥'),
                      style: TextStyle(
                        color: state.egressMutex ? kText : kTextDim,
                        fontSize: MphTextSize.micro,
                      ),
                    ),
                  if (!compact) const SizedBox(width: MphSpace.s6),
                  MphSwitch(
                    value: state.egressMutex,
                    tip: L.s('运行端口出口 IP 不重复，撞了自动换节点'),
                    onChanged: (on) => onGuard(() => state.setEgressMutex(on)),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );

    final grid = state.scaleInstances.isEmpty
        ? _EmptyHint(onCreate: () => showInstanceDialog(context, state))
        : cards.isEmpty
        ? const SizedBox.shrink()
        : MphGrid(
            // 基准宽改回统一的 340：以前 fill 时压到 290 求「塞两列」，
            // 结果每张实例卡都是窄条（用户原话：只是缩小宽度）。
            base: MphSize.cardBase,
            // 撑满形态下也按基准宽自动分列（2560 能排 4 列；以前 fill 死压 2 列，
            // 档案卡被拉成两条超宽横条）
            maxColumns: 4,
            children: [
              for (final inst in cards)
                _PortDropZone(
                  key: ValueKey('drop:${inst.id}'),
                  state: state,
                  inst: inst,
                  child: _InstanceCard(
                    key: ValueKey(inst.id),
                    state: state,
                    inst: inst,
                  ),
                ),
            ],
          );

    // 收起后的第一个端口不再占「端口档案」的位置：名字和出口 IP 直接并到
    // 「本地端口」卡的运行中/连接那一行（见 _FirstPortInline）。
    final pills = MphLive(
      state: state,
      builder: (context) {
        final items = <Widget>[
          _StatPill(
            label: L.s('运行中'),
            value: '${state.runningCount} / ${state.scaleInstances.length}',
            icon: Icons.play_circle_outline_rounded,
          ),
          _StatPill(
            label: L.s('活跃连接'),
            value: '${state.connsTotal}',
            icon: Icons.link_rounded,
          ),
          _StatPill(
            label: L.s('总下行'),
            value: fmtSpeed(state.downTotal),
            icon: Icons.arrow_downward_rounded,
            color: kGreen,
          ),
          _StatPill(
            label: L.s('总上行'),
            value: fmtSpeed(state.upTotal),
            icon: Icons.arrow_upward_rounded,
            color: kInfo,
          ),
          _StatPill(
            label: L.s('PAC 端口'),
            value: '${state.pacPort}',
            icon: Icons.settings_ethernet_rounded,
          ),
        ];
        return LayoutBuilder(
          builder: (context, box) {
            final cols = box.maxWidth >= MphBreak.m
                ? items.length
                : (box.maxWidth >= 520 ? 3 : 2);
            final rows = <Widget>[];
            for (var i = 0; i < items.length; i += cols) {
              final end = (i + cols) > items.length ? items.length : i + cols;
              final slice = items.sublist(i, end);
              rows.add(
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var j = 0; j < cols; j++) ...[
                      if (j > 0) const SizedBox(width: MphSpace.md),
                      Expanded(
                        child: j < slice.length
                            ? slice[j]
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              );
              if (end < items.length) {
                rows.add(const SizedBox(height: MphSpace.md));
              }
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            );
          },
        );
      },
    );

    // 宽屏：仪表盘式固定高度——指标条、流量、实例区各自占一列，
    // 实例列表在自己那块里滚，整页不再被 5 张卡拉成一根长条。
    if (fill) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.max,
        children: [
          pills,
          const SizedBox(height: MphSpace.md),
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                // 用户 2026-12-28 04:29 第 4/5/6 条：
                // 三卡（本地端口｜端口速览｜站点连通性）等高、底边齐平，各按固定高度；
                // 全局流量单独一行固定高度（启停同高）；端口档案标题固定，
                // 只有档案卡片区在自己那块里滚，整页不跟着滚。
                // cardH：三卡等高、底边齐平。定在「端口速览 8 行 + 标题」刚够的高度，
                // 再高就只是给本地端口/站点留白（用户 2026-12-28：不许卡内一大片空）。
                // 用户 2026-12-28 05:52 第 1 条：三卡统一矮 1/5（= 原高度的 4/5），
                // 三卡仍等高、底边齐平；腾出来的高度全补给「全局流量」，整列不留空。
                final baseH = (box.maxHeight * 0.30).clamp(330.0, 370.0);
                final cardH = baseH * 0.8;
                final trafficH = 146 + baseH * 0.2;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(
                      height: cardH,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: localCardOf(fill: true)),
                          const SizedBox(width: MphSpace.md),
                          Expanded(child: portsCardOf(fill: true)),
                          const SizedBox(width: MphSpace.md),
                          Expanded(
                            child: _PortSiteProbeCard(state: state, grow: true),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: MphSpace.md),
                    // 全局流量：卡片与坡峰图区都定高，停了也不塌下去；
                    // 05:52 第 1/3 条：高度 = 146 + 三卡让出的 1/5，曲线铺满、基线贴底边距
                    // 折叠时只留标题那行，让出来的高度自动给下面的端口档案
                    if (state.store.trafficCollapsed)
                      trafficCardOf()
                    else
                      SizedBox(
                        height: trafficH,
                        child: trafficCardOf(grow: true),
                      ),
                    const SizedBox(height: MphSpace.md),
                    archiveHeaderOf(context),
                    const SizedBox(height: MphSpace.s6),
                    // 只有这一块滚：上面的指标行/三卡/全局流量都固定
                    Expanded(
                      child: Scrollbar(
                        thickness: 6,
                        radius: const Radius.circular(3),
                        child: MphWheelScroll(
                          // 一格滚轮 = 一行卡片（两张并排算一行）
                          step: 150,
                          // 右侧留滚动条空槽：不然滚动条压在右列档案卡的右边（按钮/文字）
                          child: Padding(
                            padding: const EdgeInsets.only(right: kSpeedGutter),
                            child: grid,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      );
    }

    // 用户 2026-12-28 03:31 第 6/7 条：
    // 「本地端口」「端口速览」「站点连通性」并列三排各占 1/3；「全局流量」单独一行放下面。
    Widget siteCard() => _PortSiteProbeCard(state: state);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 指标条：一行铺开，每秒刷新只走 MphLive
        pills,
        const SizedBox(height: MphSpace.md),
        LayoutBuilder(
          builder: (context, box) {
            if (box.maxWidth < 900) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  localCard,
                  const SizedBox(height: MphSpace.md),
                  portsCard,
                  const SizedBox(height: MphSpace.md),
                  siteCard(),
                ],
              );
            }
            final avail = box.maxWidth - MphSpace.md * 2;
            final one = avail / 3;
            // 三卡等高、底边齐平：给同一个高度，正文各自卡内滚；
            // 05:52 第 1 条：这档也同样矮 1/5，和宽屏保持一个高度口径
            final cardH =
                (MediaQuery.sizeOf(context).height * 0.30).clamp(300.0, 360.0) *
                0.8;
            return SizedBox(
              height: cardH,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(width: one, child: localCardOf(fill: true)),
                  const SizedBox(width: MphSpace.md),
                  SizedBox(width: one, child: portsCardOf(fill: true)),
                  const SizedBox(width: MphSpace.md),
                  SizedBox(
                    width: one,
                    child: _PortSiteProbeCard(state: state, grow: true),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: MphSpace.md),
        // 全局流量单独一行，压在三条并排卡的下面
        trafficCard,
        const SizedBox(height: MphSpace.md),
        archiveHeaderOf(context),
        const SizedBox(height: MphSpace.s6),
        grid,
      ],
    );
  }
}

/// 单个实例卡：状态 + 端口 + 出口 IP + 节点 + 实时速度 + 操作
///
/// 卡面上只留最常用的三个动作，其余（测速/连接/复制 PAC/编辑/删除）进右键菜单和「更多」。
class _PortDropZone extends StatefulWidget {
  const _PortDropZone({
    super.key,
    required this.state,
    required this.inst,
    required this.child,
  });

  final AppState state;
  final Instance inst;
  final Widget child;

  @override
  State<_PortDropZone> createState() => _PortDropZoneState();
}

class _PortDropZoneState extends State<_PortDropZone> {
  bool _busy = false;

  /// 落卡 = 插到这个位置 → 按新顺序重排端口号（第一位固定兼容口 7897）
  Future<void> _drop(String draggedId) async {
    if (_busy || draggedId == widget.inst.id) return;
    final ids = widget.state.store.orderedInstances
        .map((item) => item.id)
        .toList();
    final from = ids.indexOf(draggedId);
    final to = ids.indexOf(widget.inst.id);
    if (from < 0 || to < 0 || from == to) return;
    ids.removeAt(from);
    ids.insert(to, draggedId);
    setState(() => _busy = true);
    try {
      final msg = await widget.state.reorderInstances(ids);
      if (mounted) toast(context, msg);
    } catch (err) {
      if (mounted) {
        toast(
          context,
          L.err(err is StateError ? err.message : '$err'),
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // 第一个端口置顶不可移动：它既不是拖源，也不接受别人落到它头上
    final pinned =
        widget.state.store.orderedInstances.isNotEmpty &&
        widget.state.store.orderedInstances.first.id == widget.inst.id;
    return DragTarget<String>(
      onWillAcceptWithDetails: (details) =>
          !pinned && details.data != widget.inst.id,
      onAcceptWithDetails: (details) => _drop(details.data),
      builder: (context, candidates, rejected) {
        final hot = candidates.isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(MphRadius.card),
            border: Border.all(
              color: hot ? kAccent : Colors.transparent,
              width: hot ? MphStroke.focus : 0,
            ),
          ),
          child: widget.child,
        );
      },
    );
  }
}

class _InstanceCard extends StatelessWidget {
  const _InstanceCard({super.key, required this.state, required this.inst});

  final AppState state;
  final Instance inst;

  /// 「出口IP互斥」只是撞 IP 的提示、「检测受限」只是探针地址被限频：
  /// 这两种都不能说明端口没节点可用，不能把状态徽章写成「无可用节点」。
  bool get _softNoteOnly {
    final msg = state.runtimeOf(inst.id).pool.error;
    return msg.startsWith('出口IP互斥') ||
        msg.startsWith('出口 IP 互斥') ||
        msg.startsWith('检测受限');
  }

  Color get _statusColor {
    final rt = state.runtimeOf(inst.id);
    // 进程活着但一个节点都出不去：不许显示绿色「运行中」，那是骗人
    if (rt.status == InstStatus.running &&
        rt.pool.error.isNotEmpty &&
        !_softNoteOnly) {
      return kRed;
    }
    return MphPalette.statusColor(switch (rt.status) {
      InstStatus.running => 'running',
      InstStatus.starting => 'starting',
      InstStatus.error => 'error',
      InstStatus.stopped => 'stopped',
    });
  }

  /// 状态标签文案：无可用节点时直接写「无可用节点」
  String get _statusLabel {
    final rt = state.runtimeOf(inst.id);
    if (rt.status == InstStatus.running &&
        rt.pool.error.isNotEmpty &&
        !_softNoteOnly) {
      return L.s('无可用节点');
    }
    return rt.status.label;
  }

  Future<void> _guard(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    try {
      await action();
    } catch (err) {
      if (context.mounted) {
        toast(
          context,
          L.err(err is StateError ? err.message : err.toString()),
          error: true,
        );
      }
    }
  }

  Future<void> _delete(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L.f('删除「{0}」？', [inst.name])),
        content: Text(L.s('会同时停止进程并删掉该实例的配置目录。')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(L.s('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(L.s('删除'), style: TextStyle(color: kRed)),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      await _guard(context, () => state.removeInstance(inst.id));
    }
  }

  /// 卡片副标题：池模式显示「地区池 · 香港 / 单节点 / 整条订阅」，旧模式显示订阅名
  String get _pickLabel {
    if (inst.usesOriginalRules) {
      // 原规则口：出口由订阅策略组决定，不许标地区、不许绑 MuseIsle（用户定版口径）
      final name = state.store.profiles
          .where((profile) => profile.id == inst.ruleProfileId)
          .map((profile) => subDisplay(profile.name))
          .join();
      return L.f('原规则 · 出口不固定{0}', [name.isEmpty ? '' : ' · $name']);
    }
    if (inst.usesCustomRules) return L.s('自定义规则集 · 固定出口');
    if (!inst.usesPool) {
      return inst.directOnly
          ? L.s('直连')
          : (state.store.findProfile(inst.subscription)?.name != null
                ? subDisplay(state.store.findProfile(inst.subscription)!.name)
                : shortenUrl(inst.subscription));
    }
    switch (inst.pickKind) {
      case 'region':
        return L.f('地区池 · {0}', [regionLabel(inst.pickValue)]);
      case 'node':
        return L.f('单节点 · {0}', [taiwanSafe(inst.pickValue)]);
      default:
        final names = state.store.profiles
            .where((profile) => inst.poolIds.contains(profile.id))
            .map((profile) => subDisplay(profile.name))
            .join(' + ');
        return names.isEmpty ? L.s('整条订阅') : names;
    }
  }

  /// 换地区 / 换节点：池模式的直接入口
  Future<void> _pickTarget(BuildContext context) async {
    final regions = <String, int>{};
    for (final node in state.pool.nodes.where(
      (n) => inst.poolIds.contains(n.profileId),
    )) {
      regions[node.region] = (regions[node.region] ?? 0) + 1;
    }
    final keys = regions.keys.toList()
      ..sort((a, b) => (regions[b] ?? 0).compareTo(regions[a] ?? 0));
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          L.s('这个端口走哪条线路'),
          style: TextStyle(color: kText, fontSize: 16),
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final key in keys)
                MphListRow(
                  title: L.f('{0}池', [regionLabel(key)]),
                  subtitle: L.f('{0} 节点 · 自动挑最快', [regions[key]]),
                  selected: inst.pickKind == 'region' && inst.pickValue == key,
                  onTap: () => Navigator.pop(ctx, 'region:$key'),
                ),
              MphListRow(
                title: L.s('指定单个节点'),
                subtitle: inst.pickKind == 'node'
                    ? taiwanSafe(inst.pickValue)
                    : L.s('从池子里搜一个钉住'),
                selected: inst.pickKind == 'node',
                onTap: () => Navigator.pop(ctx, 'node:'),
              ),
              // 「整条订阅」也是可选的一档：档案里选的就是它，卡片上也要能切回它，
              // 否则改过地区池之后再也回不到整条订阅（只能去编辑对话框）。
              MphListRow(
                title: L.s('整条订阅'),
                subtitle: L.s('全部节点进 PROXY'),
                selected: inst.pickKind == 'sub',
                onTap: () => Navigator.pop(ctx, 'sub:'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(L.s('取消')),
          ),
        ],
      ),
    );
    if (choice == null) return;
    if (!context.mounted) return;
    if (choice.startsWith('region:')) {
      await _guard(
        context,
        () => state.setInstancePick(inst.id, 'region', choice.substring(7)),
      );
      return;
    }
    if (choice.startsWith('sub:')) {
      await _guard(context, () => state.setInstancePick(inst.id, 'sub', ''));
      return;
    }
    final node = await _pickPoolNode(
      context,
      state,
      inst.poolIds,
      inst.pickValue,
    );
    if (node != null && context.mounted) {
      await _guard(context, () => state.setInstancePick(inst.id, 'node', node));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rt = state.runtimeOf(inst.id);
    final metrics = rt.metrics;
    final running = rt.running;
    final busy = rt.status == InstStatus.starting;
    // 名称与副标题是同一句话时就不再写第二遍
    final pick = _pickLabel;
    final showPick = pick.isNotEmpty && pick != inst.name;
    final hasHist =
        metrics.upHist.any((v) => v > 0) || metrics.downHist.any((v) => v > 0);

    // 第一个端口是兼容口 7897（Moltskin 等只扫常见口），必须是常驻的那个，
    // 删掉就再也没法被扫到——菜单里直接灰掉，服务层再兜一次。
    // 认「显示顺序的第一个」而不是 instances 列表第一个：列表是插入顺序，
    // 改过端口的老实例会被排到后面（真机踩到：列出 香港2 导致锁错了卡）。
    final firstLocked =
        state.store.orderedInstances.isNotEmpty &&
        state.store.orderedInstances.first.id == inst.id;

    final menu = <MphMenuAction>[
      if (!running)
        MphMenuAction(
          L.s('启动'),
          Icons.play_arrow_rounded,
          () => _guard(context, () => state.startInstance(inst.id)),
        )
      else
        MphMenuAction(
          L.s('停止'),
          Icons.stop_rounded,
          () => _guard(context, () => state.stopInstance(inst.id)),
        ),
      MphMenuAction(
        L.s('线路（地区/节点）'),
        Icons.hub_rounded,
        () => _pickTarget(context),
      ),
      MphMenuAction(
        L.s('切换节点'),
        Icons.list_alt_rounded,
        () => showNodesDialog(context, state, inst),
      ),
      MphMenuAction(
        L.s('请求监控'),
        Icons.receipt_long_rounded,
        () => showConnectionsDialog(context, state, inst),
      ),
      MphMenuAction(
        L.s('下载测速'),
        Icons.speed_rounded,
        () => showSpeedTestDialog(context, state, inst),
      ),
      MphMenuAction(
        L.s('日志'),
        Icons.article_outlined,
        () => showLogsDialog(context, state, inst),
      ),
      MphMenuAction(L.s('DNS 泄漏自检'), Icons.dns_rounded, () async {
        try {
          final result = await state.checkDnsLeak(inst.id);
          if (!context.mounted) return;
          final text = result.error.isNotEmpty
              ? L.f('自检失败：{0}', [L.err(result.error)])
              : L.f('DNS 解析器 {0}（{1}）{2}', [
                  result.resolverIp,
                  result.resolverGeo,
                  result.mismatch ? L.s(' · 出口不一致，可能泄漏') : L.s(' · 与出口地区一致'),
                ]);
          toast(
            context,
            text,
            error: result.mismatch || result.error.isNotEmpty,
          );
        } catch (err) {
          if (context.mounted) {
            toast(
              context,
              L.err(err is StateError ? err.message : '$err'),
              error: true,
            );
          }
        }
      }),
      MphMenuAction(L.s('复制代理地址'), Icons.copy_rounded, () {
        final url = '${state.store.linkScheme}://127.0.0.1:${inst.port}';
        Clipboard.setData(ClipboardData(text: url));
        toast(context, L.f('已复制 {0}', [url]));
      }),
      MphMenuAction(L.s('复制 PAC'), Icons.settings_ethernet_rounded, () {
        final url = state.pacUrl(inst.id);
        Clipboard.setData(ClipboardData(text: url));
        toast(context, L.s('已复制 PAC 地址'));
      }),
      MphMenuAction(
        L.s('编辑'),
        Icons.edit_outlined,
        () => showInstanceDialog(context, state, instance: inst),
      ),
      MphMenuAction(
        firstLocked ? L.s('删除（第一个端口不可删除）') : L.s('删除'),
        Icons.delete_outline_rounded,
        () => _delete(context),
        danger: !firstLocked,
        enabled: !firstLocked,
      ),
    ];

    // 卡面上只留一条「备注」：错误 > 自动切换原因 > 选中原因 > 局域网提示。
    // 不论哪种状态都只占一行——卡片高度不随内容长短变化（用户反馈「每个实例高度不统一」）。
    var note = '';
    var noteColor = kTextFaint;
    if (rt.error.isNotEmpty) {
      note = L.err(rt.error);
      noteColor = kRed;
    } else if (rt.pool.error.isNotEmpty) {
      note = L.err(rt.pool.error);
      noteColor = rt.pool.error.startsWith('检测受限') ? kWarn : kRed;
    } else if (busy) {
      note = L.s('内核启动中…');
    } else if (running && rt.pool.autoUnlockFrom.isNotEmpty) {
      // 自动解锁必须明写：原节点、连续失败次数、当前节点（用户 2026-12-27 要求），
      // 不能让用户以为自己钉的节点被偷偷换掉
      final cur = rt.pool.autoUnlockTo.isNotEmpty
          ? rt.pool.autoUnlockTo
          : rt.pool.node;
      note = cur.isEmpty || cur == rt.pool.autoUnlockFrom
          ? L.f('原「{0}」不通 {1} 次，换同地区', [
              rt.pool.autoUnlockFrom,
              '${rt.pool.autoUnlockMiss}',
            ])
          : L.f('原「{0}」不通 {1} 次，已换「{2}」', [
              rt.pool.autoUnlockFrom,
              '${rt.pool.autoUnlockMiss}',
              cur,
            ]);
      noteColor = kWarn;
    } else if (inst.usesPool && rt.pool.switchedAt > 0) {
      note = L.f('{0} 自动切换：{1}', [
        _clockText(rt.pool.switchedAt),
        taiwanSafe(L.err(rt.pool.switchReason)),
      ]);
    } else if (inst.allowLan) {
      note = inst.lanUser.trim().isEmpty
          ? L.s('共享未设账号，同网段可直连')
          : L.f('共享 {0} · 账号 {1}', [inst.port, inst.lanUser.trim()]);
      noteColor = inst.lanUser.trim().isEmpty ? kRed : kIdle;
    }

    return MphContextArea(
      actions: menu,
      child: SizedBox(
        // 卡片等高：所有卡的行高都是固定槽位，网格里不再参差不齐
        height: _kInstanceCardHeight,
        child: Card(
          // 运行中的实例：描边转绿，一眼看出哪些在跑
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MphRadius.card),
            side: BorderSide(
              color: running ? kGreen.withValues(alpha: 0.45) : kLine,
              width: running ? MphStroke.focus : MphStroke.hair,
            ),
          ),
          child: Padding(
            padding: MphInset.card,
            child: Column(
              mainAxisSize: MainAxisSize.max,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ① 名称 + 状态（固定 24）
                SizedBox(
                  height: 24,
                  child: Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                inst.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                            if (showPick) ...[
                              const SizedBox(width: MphSpace.s6),
                              Flexible(
                                child: Text(
                                  pick,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: kTextFaint,
                                    fontSize: MphTextSize.micro,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: MphSpace.sm),
                      _Tag(
                        text: _statusLabel,
                        color: _statusColor,
                        icon: busy
                            ? Icons.hourglass_top_rounded
                            : (running
                                  ? (rt.pool.error.isNotEmpty && !_softNoteOnly
                                        ? Icons.error_outline_rounded
                                        : Icons.play_circle_outline_rounded)
                                  : (rt.status == InstStatus.error
                                        ? Icons.error_outline_rounded
                                        : Icons.pause_circle_outline_rounded)),
                      ),
                      // 拖这张卡去别的卡上 = 换位置 + 按新顺序重排端口号；
                      // 第一个端口（兼容口）置顶不可移动，只画一把锁
                      const SizedBox(width: 4),
                      if (firstLocked)
                        Tooltip(
                          message: L.f('兼容口 {0} · 已置顶，不可移动也不可删除', [inst.port]),
                          child: Icon(
                            Icons.lock_outline_rounded,
                            size: MphIcon.sm,
                            color: kTextFaint,
                          ),
                        )
                      else
                        Draggable<String>(
                          data: inst.id,
                          dragAnchorStrategy: pointerDragAnchorStrategy,
                          feedback: Material(
                            color: Colors.transparent,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: kPanel,
                                borderRadius: BorderRadius.circular(
                                  MphRadius.md,
                                ),
                                border: Border.all(color: kAccent),
                              ),
                              child: Text(
                                L.f('{0} → 拖到这里换位置', [inst.name]),
                                style: TextStyle(
                                  color: kText,
                                  fontSize: MphTextSize.body,
                                ),
                              ),
                            ),
                          ),
                          child: Tooltip(
                            message: L.s('拖动换位置并重排端口号（首位固定 7897）'),
                            child: MouseRegion(
                              cursor: SystemMouseCursors.grab,
                              child: Icon(
                                Icons.drag_indicator_rounded,
                                size: MphIcon.sm,
                                color: kTextFaint,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                // ② 端口 + 复制（固定 30）
                SizedBox(
                  height: 30,
                  child: _CopyRow(
                    label: L.s('端口'),
                    value: '127.0.0.1:${inst.port}',
                    trailing: L.f('控制 {0}', [inst.ctrlPort]),
                    onCopy: () {
                      final url =
                          '${state.store.linkScheme}://127.0.0.1:${inst.port}';
                      Clipboard.setData(ClipboardData(text: url));
                      toast(context, L.f('已复制 {0}', [url]));
                    },
                  ),
                ),
                // ③~⑧ 每秒都在动的部分只在这里重建
                Expanded(
                  child: MphLive(
                    state: state,
                    builder: (context) => Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 出口 IP / 地区（固定 26）
                        SizedBox(
                          height: 26,
                          child: _HoverHit(
                            onTap: () =>
                                _guard(context, () => state.checkIp(inst.id)),
                            enabled: running,
                            dim: false,
                            builder: (context, hovered, pressed) => Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: MphSpace.s6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: hovered ? kHover : Colors.transparent,
                                borderRadius: BorderRadius.circular(
                                  MphRadius.md,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.public_rounded,
                                    size: MphIcon.xs,
                                    color: kTextDim,
                                  ),
                                  const SizedBox(width: MphSpace.s6),
                                  if (metrics.exitCountryCode.isNotEmpty ||
                                      metrics.exitCountry.isNotEmpty) ...[
                                    _CountryBadge(
                                      code: metrics.exitCountryCode,
                                      name: metrics.exitCountry,
                                      plain: true,
                                    ),
                                    const SizedBox(width: MphSpace.s6),
                                  ],
                                  MphNum.text(
                                    metrics.exitChecking
                                        ? L.s('检测中…')
                                        : (metrics.exitIp.isNotEmpty
                                              ? ipDisplay(metrics.exitIp)
                                              : (metrics.exitIpError.isNotEmpty
                                                    ? L.s('未测出')
                                                    : L.s('未检测'))),
                                    size: MphTextSize.numSmall,
                                    weight: metrics.exitIp.isNotEmpty
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: metrics.exitChecking
                                        ? kAccent
                                        : (metrics.exitIp.isNotEmpty
                                              ? kGreen
                                              : kTextDim),
                                  ),
                                  if (!metrics.exitChecking &&
                                      metrics.exitIp.isNotEmpty) ...[
                                    const SizedBox(width: MphSpace.xs),
                                    _ExitKindChip(metrics: metrics),
                                  ],
                                  if (!metrics.exitChecking &&
                                      metrics.exitIp.isNotEmpty &&
                                      _exitRegionMismatch(
                                        metrics,
                                        originalRules: inst.usesOriginalRules,
                                      )) ...[
                                    const SizedBox(width: MphSpace.s6),
                                    Tooltip(
                                      message: _exitRegionMismatchWhy(metrics),
                                      child: Row(
                                        children: [
                                          Icon(
                                            Icons.error_outline_rounded,
                                            size: MphIcon.xs,
                                            color: kRed,
                                          ),
                                          const SizedBox(width: 2),
                                          Text(
                                            L.s('出口待复核'),
                                            style: TextStyle(
                                              color: kRed,
                                              fontSize: MphTextSize.micro,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                  if (metrics.exitIp.isNotEmpty) ...[
                                    const SizedBox(width: MphSpace.s6),
                                    MphNum.text(
                                      '${metrics.latencyMs}ms · ${fmtAgo(metrics.exitIpAt)}',
                                      size: MphTextSize.micro,
                                      weight: FontWeight.w400,
                                      color: kTextDim,
                                    ),
                                  ],
                                  if (metrics.exitIpError.isNotEmpty &&
                                      metrics.exitIp.isEmpty) ...[
                                    const SizedBox(width: MphSpace.s6),
                                    Expanded(
                                      child: Text(
                                        L.err(metrics.exitIpError),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: kRed,
                                          fontSize: MphTextSize.micro,
                                        ),
                                      ),
                                    ),
                                  ],
                                  const Spacer(),
                                  if (running)
                                    Text(
                                      L.s('重测'),
                                      style: TextStyle(
                                        color: hovered
                                            ? kAccent
                                            : kAccent.withValues(alpha: 0.75),
                                        fontSize: MphTextSize.micro,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        // 当前节点 + 手动/自动（固定 26）
                        // 原规则口的出口由订阅规则决定，这行「当前节点/切换」对它没意义，
                        // 第一张卡上不再画（用户 2026-12-29 23:07）。
                        if (!inst.usesOriginalRules)
                          SizedBox(
                            height: 26,
                            child: _HoverHit(
                              onTap: () =>
                                  showNodesDialog(context, state, inst),
                              enabled: running,
                              dim: false,
                              builder: (context, hovered, pressed) => Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: MphSpace.s6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: hovered ? kHover : Colors.transparent,
                                  borderRadius: BorderRadius.circular(
                                    MphRadius.md,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.route_rounded,
                                      size: MphIcon.xs,
                                      color: kTextDim,
                                    ),
                                    const SizedBox(width: MphSpace.s6),
                                    if (running) ...[
                                      _Tag(
                                        text: inst.usesOriginalRules
                                            ? L.s('订阅')
                                            : state.prefsOf(inst.id).isManual
                                            ? L.s('手动')
                                            : L.s('自动'),
                                        color: inst.usesOriginalRules
                                            ? kTextDim
                                            : state.prefsOf(inst.id).isManual
                                            ? kAccent
                                            : kGreen,
                                        icon: inst.usesOriginalRules
                                            ? Icons.account_tree_rounded
                                            : state.prefsOf(inst.id).isManual
                                            ? Icons.push_pin_rounded
                                            : Icons.auto_awesome_rounded,
                                      ),
                                      const SizedBox(width: MphSpace.s6),
                                    ],
                                    Expanded(
                                      child: Text(
                                        metrics.node.isEmpty
                                            ? L.s('节点：还没起来')
                                            : metrics.node,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: running ? kText : kTextDim,
                                          fontSize: MphTextSize.body,
                                        ),
                                      ),
                                    ),
                                    if (running &&
                                        state.prefsOf(inst.id).isManual &&
                                        !inst.usesOriginalRules)
                                      // 真机 2026-12-27：「恢复自动」点不动 —— 原来只是一个
                                      // 裹着 2px Padding 的小 InkWell，命中区只有十几个像素，
                                      // 外面还套着整行的手势。改成带边框的紧凑按钮 + 明确 tooltip，
                                      // 高度 22，点哪里都算。
                                      Tooltip(
                                        message: L.s('取消手动锁定，让内核按延迟自动挑节点'),
                                        child: InkWell(
                                          borderRadius: BorderRadius.circular(
                                            MphRadius.sm,
                                          ),
                                          onTap: () async {
                                            try {
                                              await state.setAutoMode(inst.id);
                                              if (context.mounted) {
                                                toast(context, L.s('已恢复自动选节点'));
                                              }
                                            } catch (err) {
                                              if (context.mounted) {
                                                toast(
                                                  context,
                                                  friendlyError(err),
                                                  error: true,
                                                );
                                              }
                                            }
                                          },
                                          child: Container(
                                            height: 22,
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: MphSpace.s6,
                                            ),
                                            alignment: Alignment.center,
                                            decoration: BoxDecoration(
                                              borderRadius:
                                                  BorderRadius.circular(
                                                    MphRadius.sm,
                                                  ),
                                              border: Border.all(
                                                color: kAccent.withValues(
                                                  alpha: 0.45,
                                                ),
                                              ),
                                            ),
                                            child: Text(
                                              L.s('恢复自动'),
                                              style: TextStyle(
                                                color: kAccent,
                                                fontSize: MphTextSize.micro,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    Text(
                                      running && !inst.usesOriginalRules
                                          ? L.s('切换 ›')
                                          : '',
                                      style: TextStyle(
                                        color: hovered
                                            ? kAccent
                                            : kAccent.withValues(alpha: 0.75),
                                        fontSize: MphTextSize.micro,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        // 池状态 / 换线路（固定 18）
                        if (!inst.usesOriginalRules)
                          SizedBox(
                            height: 18,
                            child: inst.usesPool
                                ? _HoverHit(
                                    onTap: () => _pickTarget(context),
                                    dim: false,
                                    builder: (context, hovered, pressed) =>
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: MphSpace.s6,
                                          ),
                                          decoration: BoxDecoration(
                                            color: hovered
                                                ? kHover
                                                : Colors.transparent,
                                            borderRadius: BorderRadius.circular(
                                              MphRadius.md,
                                            ),
                                          ),
                                          child: Row(
                                            children: [
                                              Icon(
                                                Icons.hub_rounded,
                                                size: MphIcon.xs,
                                                color: kTextDim,
                                              ),
                                              const SizedBox(
                                                width: MphSpace.s6,
                                              ),
                                              Expanded(
                                                child: Text(
                                                  _poolLineText(inst, rt),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    color:
                                                        rt.pool.error.isNotEmpty
                                                        ? (rt.pool.error
                                                                  .startsWith(
                                                                    '检测受限',
                                                                  )
                                                              ? kWarn
                                                              : kRed)
                                                        : kTextDim,
                                                    fontSize: MphTextSize.micro,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(
                                                width: MphSpace.s6,
                                              ),
                                              Text(
                                                L.s('换线路'),
                                                style: TextStyle(
                                                  color: hovered
                                                      ? kAccent
                                                      : kAccent.withValues(
                                                          alpha: 0.75,
                                                        ),
                                                  fontSize: MphTextSize.micro,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                  )
                                : null,
                          ),
                        // 备注：错误 / 为什么是这个节点 / 自动切换 / 局域网（固定 18，全文进气泡）
                        SizedBox(
                          height: 18,
                          child: note.isEmpty
                              ? null
                              : Padding(
                                  padding: const EdgeInsets.only(
                                    left: MphSpace.s6,
                                  ),
                                  child: Tooltip(
                                    message: note,
                                    child: Row(
                                      children: [
                                        if (noteColor == kRed) ...[
                                          Icon(
                                            Icons.error_outline_rounded,
                                            size: MphIcon.xs,
                                            color: kRed,
                                          ),
                                          const SizedBox(width: MphSpace.s6),
                                        ],
                                        Expanded(
                                          child: Text(
                                            note,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: noteColor,
                                              fontSize: MphTextSize.micro,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                        ),
                        // 实时指标（固定 22）
                        SizedBox(
                          height: 22,
                          child: Row(
                            children: [
                              _MiniMetric(
                                icon: Icons.arrow_upward_rounded,
                                value: fmtSpeed(metrics.up),
                                label: L.s('上行'),
                              ),
                              const SizedBox(width: MphSpace.md),
                              _MiniMetric(
                                icon: Icons.arrow_downward_rounded,
                                value: fmtSpeed(metrics.down),
                                label: L.s('下行'),
                              ),
                              const SizedBox(width: MphSpace.md),
                              _MiniMetric(
                                icon: Icons.link_rounded,
                                value: '${metrics.conns}',
                                label: L.s('连接'),
                              ),
                            ],
                          ),
                        ),
                        // 曲线（固定 44；与流量页同一个 SmoothChart 坡峰组件，
                        // 不再用旧的 Sparkline 小折线——全应用所有速率图统一一款）
                        SizedBox(
                          height: 44,
                          child: running && hasHist
                              ? MphLive(
                                  state: state,
                                  builder: (context) => SmoothChart(
                                    height: 44,
                                    showAxis: false,
                                    series: [
                                      ChartSeries(
                                        label: L.s('下行'),
                                        color: kGreen,
                                        data: metrics.downHist,
                                      ),
                                      ChartSeries(
                                        label: L.s('上行'),
                                        color: kAccent,
                                        data: metrics.upHist,
                                      ),
                                    ],
                                  ),
                                )
                              : Center(
                                  child: running
                                      ? Text(
                                          L.s('还没有采样'),
                                          style: TextStyle(
                                            color: kTextFaint,
                                            fontSize: 9,
                                          ),
                                        )
                                      : const SizedBox.shrink(),
                                ),
                        ),
                        // 累计流量 + 累计启动时长（固定 16）
                        SizedBox(
                          height: 16,
                          child: Row(
                            children: [
                              Expanded(
                                child: MphNum.text(
                                  L.f('累计 ↑ {0}   ↓ {1}', [
                                    fmtBytes(metrics.totalUp),
                                    fmtBytes(metrics.totalDown),
                                  ]),
                                  maxLines: 1,
                                  size: MphTextSize.micro,
                                  weight: FontWeight.w400,
                                  color: kTextFaint,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Text(
                                L.f('累计启动 {0}', [
                                  fmtUptime(state.runTotalMsOf(inst.id)),
                                ]),
                                maxLines: 1,
                                style: TextStyle(
                                  color: kTextFaint,
                                  fontSize: MphTextSize.micro,
                                ),
                              ),
                              if (running && hasHist) ...[
                                const SizedBox(width: 6),
                                Text(
                                  L.s('近 90s'),
                                  style: TextStyle(
                                    color: kTextFaint,
                                    fontSize: 9,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const Spacer(),
                      ],
                    ),
                  ),
                ),
                // ⑨ 操作（固定 34）：图标按钮必须有字，不靠悬停猜
                SizedBox(
                  height: 34,
                  child: Row(
                    children: [
                      if (busy)
                        _GhostButton(
                          label: L.s('启动中…'),
                          icon: Icons.hourglass_top_rounded,
                          enabled: false,
                          loading: true,
                          tooltip: null,
                          onTap: () {},
                        )
                      else if (running)
                        _GhostButton(
                          label: L.s('停止'),
                          icon: Icons.stop_rounded,
                          tooltip: null,
                          onTap: () => _guard(
                            context,
                            () => state.stopInstance(inst.id),
                          ),
                        )
                      else
                        _PrimaryButton(
                          label: L.s('启动'),
                          icon: Icons.play_arrow_rounded,
                          dense: true,
                          tooltip: null,
                          onTap: () => _guard(
                            context,
                            () => state.startInstance(inst.id),
                          ),
                        ),
                      const SizedBox(width: MphSpace.xs),
                      // 原规则口不给「节点」入口：手动切节点改不了它的出口
                      if (!inst.usesOriginalRules)
                        _GhostButton(
                          label: L.s('节点'),
                          icon: Icons.list_alt_rounded,
                          width: 66,
                          enabled: running,
                          onTap: () => showNodesDialog(context, state, inst),
                        ),
                      const Spacer(),
                      _MoreMenu(actions: menu),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 卡片里那行池状态：当前节点 · 延迟 · 来源订阅。
/// 注意：池的错误**不在这里**再显示一遍——卡片底部那行备注已经把
/// `pool.error` 用红字写全了，两边都写会出现「同一段红字重复两行」
/// （v0.4.3 妈妈实测第 4 条，0.4.10 又在手动钉住死节点的卡上复现过）。
String _poolLineText(Instance inst, InstRuntime rt) {
  // 内核当前实际占位（/proxies 里 PROXY 组的 now）比池子的缓存更新：
  // 点「恢复自动」后池子要等下一轮巡检才改写，两行会同时出现「自动 香港HKBN」
  // 和「当前 香港家宽专线」——用户 v0.4.19 实测就是这个滞后。所以这行以内核为准。
  final kernel = rt.metrics.node;
  final kernelReal =
      kernel.isNotEmpty &&
      kernel != 'AUTO' &&
      kernel != 'PROXY' &&
      kernel != 'DIRECT' &&
      kernel != 'REJECT';
  final node = kernelReal
      ? kernel
      : (rt.pool.node.isNotEmpty ? rt.pool.node : '');
  if (node.isEmpty) {
    return inst.pickKind == 'region'
        ? L.f('{0}池 · 等首次健康检查', [regionLabel(inst.pickValue)])
        : L.s('还没选到节点');
  }
  final delay = rt.pool.delays[node];
  final buffer = StringBuffer(L.f('当前 {0}', [node]));
  if (delay != null && delay > 0) buffer.write(' · ${delay}ms');
  if (rt.pool.source.isNotEmpty)
    buffer.write(L.f(' · 来自 {0}', [subDisplay(rt.pool.source)]));
  return buffer.toString();
}

String _clockText(int millis) {
  final time = DateTime.fromMillisecondsSinceEpoch(millis);
  return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
}

/// 卡片里的小指标（图标 + 数值 + 单位说明）
class _MiniMetric extends StatelessWidget {
  const _MiniMetric({
    required this.icon,
    required this.value,
    required this.label,
  });

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: MphIcon.xs, color: kTextDim),
        const SizedBox(width: 3),
        MphNum.text(
          value,
          size: MphTextSize.micro + 0.5,
          weight: FontWeight.w500,
          color: kTextDim,
        ),
        const SizedBox(width: 3),
        Text(label, style: TextStyle(color: kTextFaint, fontSize: 9)),
      ],
    );
  }
}

/// 「更多」按钮：把不常用的动作收进一个弹出菜单，卡片上不再摆一排图标
class _MoreMenu extends StatelessWidget {
  const _MoreMenu({required this.actions});

  final List<MphMenuAction> actions;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<int>(
      tooltip: '',
      padding: EdgeInsets.zero,
      position: PopupMenuPosition.under,
      onSelected: (index) => actions[index].onSelect(),
      itemBuilder: (context) => [
        for (var i = 0; i < actions.length; i++)
          PopupMenuItem<int>(
            value: i,
            height: 34,
            child: Row(
              children: [
                Icon(
                  actions[i].icon,
                  size: MphIcon.sm,
                  color: actions[i].danger ? kRed : kTextDim,
                ),
                const SizedBox(width: MphSpace.sm),
                Text(
                  actions[i].label,
                  style: TextStyle(
                    color: actions[i].danger ? kRed : kText,
                    fontSize: MphTextSize.body,
                  ),
                ),
              ],
            ),
          ),
      ],
      child: SizedBox(
        height: 32,
        width: 32,
        child: Icon(
          Icons.more_horiz_rounded,
          size: MphIcon.sm,
          color: kTextDim,
        ),
      ),
    );
  }
}

/// 出口与「当前选中节点」对不上：换过节点还没重测（exitNode 不同），
/// 或者测出来的国家与节点名里的地区不一致（relay/无地区语义的节点不算）。
/// 真机证据：吹雪口选中 HK 香港·移联01，卡片出口却是 JP 35.75.* —— 就是这条没判。
bool _exitRegionMismatch(InstMetrics m, {bool originalRules = false}) {
  // 原规则口：出口由订阅自己的规则/策略组决定，跟「我们选的节点」天生对不上，
  // 这里再判「出口和节点不一致」只会一直挂红字「出口待复核」。
  if (originalRules) return false;
  if (m.exitIp.isEmpty || m.exitChecking) return false;
  if (m.exitNode.isEmpty || m.node.isEmpty) return false;
  if (m.exitNode != m.node) return true;
  if (isRelayNode(m.node)) return false;
  final want = regionOf(m.node);
  final code = m.exitCountryCode.toUpperCase();
  if (want == kRegionOther || code.isEmpty) return false;
  return code != want;
}

String _exitRegionMismatchWhy(InstMetrics m) {
  if (m.exitNode != m.node) {
    return L.f('正在按「{1}」重测', [m.exitNode, taiwanSafe(m.node)]);
  }
  return L.f('选「{0}」却在 {2}，重测或换节点', [
    taiwanSafe(m.node),
    regionLabel(regionOf(m.node)),
    m.exitCountryCode,
  ]);
}

/// 卡片标题行右侧的折叠小按钮：文字与图标都写「现在的状态」，
/// 和「本地端口」那个收起/展开按钮同一口径（展开态写展开、折叠态写隐藏）。
class _FoldToggle extends StatelessWidget {
  const _FoldToggle({
    required this.collapsed,
    required this.tooltip,
    required this.onTap,
  });

  final bool collapsed;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _HoverHit(
      tooltip: tooltip,
      focusRadius: MphRadius.lg,
      onTap: onTap,
      builder: (context, hovered, pressed) => Container(
        height: 26,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: hovered ? kHoverStrong : kPanelSoft,
          borderRadius: BorderRadius.circular(MphRadius.lg),
          border: Border.all(color: kLine, width: MphStroke.hair),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              collapsed
                  ? Icons.visibility_off_rounded
                  : Icons.visibility_rounded,
              size: MphIcon.xs,
              color: kTextDim,
            ),
            const SizedBox(width: 4),
            Text(
              collapsed ? L.s('隐藏') : L.s('展开'),
              style: TextStyle(
                color: kTextDim,
                fontSize: MphTextSize.micro,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 「本地端口」卡运行中/连接那一行里的小按钮：收起或展开第一个端口卡片。
/// 框色跟着第一个端口的状态走：在跑 = 绿框，已停止 = 灰框。
class _FirstPortToggle extends StatelessWidget {
  const _FirstPortToggle({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final ordered = state.store.orderedInstances;
    if (ordered.isEmpty) return const SizedBox.shrink();
    final running = state.runtimeOf(ordered.first.id).running;
    final collapsed = state.store.firstPortCollapsed;
    final tone = running ? kGreen : kIdle;
    return _HoverHit(
      tooltip: collapsed ? L.s('隐藏第一个端口卡片') : L.s('展开第一个端口卡片'),
      focusRadius: MphRadius.lg,
      onTap: () => state.toggleFirstPortCollapsed(),
      builder: (context, hovered, pressed) => AnimatedContainer(
        duration: MphMotion.press,
        height: kCellHeight,
        constraints: const BoxConstraints(minWidth: 76),
        padding: const EdgeInsets.symmetric(horizontal: MphSpace.md),
        decoration: BoxDecoration(
          color: hovered ? kHoverStrong : kPanel,
          borderRadius: BorderRadius.circular(MphRadius.lg),
          border: Border.all(
            color: tone,
            width: running ? MphStroke.focus : MphStroke.hair,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              // 图标和文字都写「现在的状态」：收起=隐藏态，展开=展开态
              collapsed
                  ? Icons.visibility_off_rounded
                  : Icons.visibility_rounded,
              size: MphIcon.xs,
              color: tone,
            ),
            const SizedBox(width: 4),
            Text(
              collapsed ? L.s('隐藏') : L.s('展开'),
              style: TextStyle(
                color: tone,
                fontSize: MphTextSize.micro,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 第一个端口收进「本地端口」那一行后的摘要：名字 · 地区 · 出口 IP · 类型。
/// 收起时整张卡从「端口档案」里摘掉，只剩这一行字，不额外占一行卡位。
class _FirstPortInline extends StatelessWidget {
  const _FirstPortInline({required this.state, required this.inst});

  final AppState state;
  final Instance inst;

  @override
  Widget build(BuildContext context) {
    return MphLive(
      state: state,
      builder: (context) {
        final m = state.runtimeOf(inst.id).metrics;
        final ip = m.exitChecking
            ? L.s('检测中…')
            : (m.exitIp.isNotEmpty
                  ? ipDisplay(m.exitIp)
                  : (m.exitIpError.isNotEmpty ? L.s('未测出') : L.s('未检测')));
        final geo = [
          m.exitCountryCode,
          m.exitCountry,
        ].where((e) => e.isNotEmpty).join(' ');
        final kind = exitKindText(m);
        final text = [
          inst.name,
          if (geo.isNotEmpty) geo,
          ip,
          if (kind.isNotEmpty) kind,
        ].join(' · ');
        return Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: m.exitIp.isNotEmpty ? kGreen : kTextFaint,
            fontSize: MphTextSize.micro,
            fontWeight: m.exitIp.isNotEmpty ? FontWeight.w600 : FontWeight.w400,
          ),
        );
      },
    );
  }
}
