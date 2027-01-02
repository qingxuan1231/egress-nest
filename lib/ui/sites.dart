part of '../ui.dart';

/// 仪表盘「站点连通性」：经**当前运行中的那个端口**逐个测常用站点。
///
/// 三条硬规矩（用户真机复测提的）：
/// 1. 一定要经端口真实请求，不能拿「界面在运行」冒充通；
/// 2. 必须标明走的是哪个端口、哪个节点，否则用户没法判断是不是走错了实例；
/// 3. 不通就写原因，不假绿；没测就是「未测」，不许默认当成通。
class _SiteProbeCard extends StatefulWidget {
  const _SiteProbeCard({
    required this.state,
    this.foldKey = 'overview.sites',
    this.grow = false,
  });

  final AppState state;

  /// 卡片要铺满被外部给到的高度（卡内滚动）。仪表盘里跟别的卡同一行时用。
  final bool grow;

  /// 折叠记忆的键：单端口页单独一个键，免得被总览的折叠状态带跑
  /// （用户 2026-12-27：单口页「站点连通性」只剩个标题条）
  final String foldKey;

  @override
  State<_SiteProbeCard> createState() => _SiteProbeCardState();
}

class _SiteProbeCardState extends State<_SiteProbeCard> {
  // 结果挂在 AppState 上：切页/切回来都还在（旧版放在 State 里，切页就重置成「未测」）
  Map<String, SiteProbeResult> get _results => widget.state.siteResults;

  /// 周期、到期时间、正在测全部挂在 AppState 上：卡片随页面销毁重建，
  /// 放在这里会被重建重置成「刚起来，立刻重测一遍」——
  /// 用户 2026-12-28 报的就是这个：切回总览，几分钟的检测周期被重置、马上重测。
  int get _intervalMin => widget.state.sitesIntervalMin;
  bool get _busy => widget.state.sitesProbing;
  int get _lastAt => widget.state.siteResultsAt;
  int get _nextAt => widget.state.sitesNextAt;

  /// 只用来刷「下次还剩几秒」这一行字，不探任何端口
  Timer? _redraw;
  ({int port, String node, String label})? get _target =>
      widget.state.siteProbeTarget;

  /// 当前正在测的那个端口对应哪个实例（下拉的选中值）
  String _portIdOf(int port) {
    final running = widget.state.store.orderedInstances
        .where((i) => widget.state.runtimeOf(i.id).running)
        .toList();
    for (final inst in running) {
      if (inst.port == port) return inst.id;
    }
    return running.isEmpty ? '' : running.first.id;
  }

  @override
  void initState() {
    super.initState();
    _redraw = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _redraw?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final target = _target;
    final okCount = _results.values.where((r) => r.ok).length;

    // 右侧一行写清「上次结果什么时候测的 + 下次什么时候测」：
    // 用户 2026-12-28 要求切页回来能看到上次结果与下次检测倒计时/时间，
    // 而不是一回来就被重置、立刻重测一遍。
    String scheduleText() {
      if (_busy) return L.s('检测中…');
      final next = _nextAt;
      if (_intervalMin <= 0) {
        return _lastAt > 0 ? L.s('手动检测') : L.s('未测');
      }
      if (target == null) return '';
      if (next <= 0) return L.s('待排程');
      final left = ((next - DateTime.now().millisecondsSinceEpoch) / 1000)
          .ceil();
      // 到期那一刻还没测完就写「即将检测」，不显示负数
      return left <= 0 ? L.s('即将检测') : L.f('{0} 秒后', ['$left']);
    }

    // 页头三行（端口/节点、口径说明）不参与拉伸，九宫格负责吃掉剩余高度
    final header = <Widget>[
      // 走哪个端口、哪个节点，一定要写出来，否则用户无法判断是不是串了口
      Row(
        children: [
          Icon(
            target == null
                ? Icons.pause_circle_outline_rounded
                : Icons.hub_rounded,
            size: MphIcon.xs,
            color: target == null ? kTextFaint : kAccent,
          ),
          const SizedBox(width: MphSpace.s6),
          Expanded(
            child: target == null
                ? Text(
                    L.s('先启动一个端口'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: kTextFaint,
                      fontSize: MphTextSize.micro,
                    ),
                  )
                : LayoutBuilder(
                    builder: (context, box) {
                      // 够宽才把节点名一起显示；窄卡只留端口下拉，避免挤爆
                      final showNode = box.maxWidth >= 250;
                      return Row(
                        children: [
                          // 默认用第一个端口（兼容口 7897）测；这里可以自己换成别的口
                          Flexible(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 158),
                              child: MphSelect<String>(
                                value: _portIdOf(target.port),
                                dense: true,
                                icon: Icons.hub_rounded,
                                tooltip: L.s('站点连通性用哪个端口测'),
                                options: [
                                  for (final inst
                                      in widget.state.store.orderedInstances)
                                    if (widget.state.runtimeOf(inst.id).running)
                                      MphOption(
                                        inst.id,
                                        '${inst.name} :${inst.port}',
                                      ),
                                ],
                                onChanged: (id) async {
                                  await widget.state.setSitesPortId(id);
                                  await widget.state.probeSites();
                                },
                              ),
                            ),
                          ),
                          if (showNode && target.node.isNotEmpty) ...[
                            const SizedBox(width: MphSpace.s6),
                            Flexible(
                              child: Text(
                                target.node,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: kTextDim,
                                  fontSize: MphTextSize.micro,
                                ),
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
          ),
          // 上次结果 + 下次检测写在同一行右侧，窄窗自动省略，不跟端口那行抢宽度
          Flexible(
            child: Text(
              [
                if (_lastAt > 0)
                  (DateTime.now().millisecondsSinceEpoch - _lastAt > 600000
                      ? L.f('更新于 {0}（旧）', [_hhmm(_lastAt)])
                      : L.f('更新于 {0}', [_hhmm(_lastAt)])),
                scheduleText(),
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: _busy ? kWarn : kTextFaint,
                fontSize: MphTextSize.micro,
              ),
            ),
          ),
        ],
      ),
      // 口径段（2026-12-29 按用户要求删除说明性文字，只留标签与状态）
      const SizedBox(height: MphSpace.s6),
    ];

    // 用户 2026-12-28 03:31 第 5 条 + 05:52 第 1/2 条：站点可自定义；
    // 行高有下限（44，两行字放得下），可见行数按**整行**取，
    // 多出来的行在卡里滚 —— 任何窗口都不出现「被切一半的格子」，
    // 也不给不存在的列画空框（缺的格子直接不存在）。
    Widget grid({required bool fill}) => LayoutBuilder(
      builder: (context, box) {
        const gap = MphSpace.s6;
        // 两行字（站名 + 状态）+ 上下内边距实测要 46：给 44 时测试文本缩放下
        // 格子会溢出 1px（RenderFlex overflowed by 1.00 pixels），所以下限取 46。
        const minRowH = 46.0;
        final sites = widget.state.sites;
        final cols = box.maxWidth >= 330 ? 3 : (box.maxWidth >= 220 ? 2 : 1);
        final totalRows = (sites.length + cols - 1) ~/ cols;
        if (totalRows == 0) return const SizedBox.shrink();

        // fill：可见行数 = 可用高度能放下的整行数（下限 1 行）；
        // 非 fill：最多 3 行（窄卡 1 行），按内容高。
        final fitRows = box.maxHeight.isFinite && box.maxHeight > 0
            ? ((box.maxHeight + gap) / (minRowH + gap)).floor()
            : 99;
        final maxRows = fill
            ? (fitRows < 1 ? 1 : fitRows)
            : (box.maxWidth >= 520 ? 3 : 1);
        final rows = totalRows < maxRows ? totalRows : maxRows;

        final avail = fill && box.maxHeight.isFinite
            ? box.maxHeight
            : rows * minRowH + (rows - 1) * gap;
        // 整行取高：行高被均分到「刚好填满可见区」，不会在底线切出半行
        final rowH = (fill ? (avail - gap * (rows - 1)) / rows : minRowH).clamp(
          minRowH,
          avail,
        );
        final viewport = rows * rowH + (rows - 1) * gap;

        return SizedBox(
          height: viewport,
          child: Scrollbar(
            thickness: 6,
            radius: const Radius.circular(3),
            child: MphWheelScroll(
              // 一格滚轮 = 一行站点格子
              step: rowH + gap,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var r = 0; r < totalRows; r++) ...[
                    if (r > 0) const SizedBox(height: gap),
                    SizedBox(
                      height: rowH,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var c = 0; c < cols; c++) ...[
                            if (c > 0) const SizedBox(width: gap),
                            Expanded(
                              child: (r * cols + c) < sites.length
                                  ? _tile(
                                      sites[r * cols + c],
                                      stretch: rowH > 60,
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );

    // grow：卡片被外部钉死高度时（单端口仪表盘里和「连接设置」同一行），
    // 正文放进卡内滚动，卡本身铺满 —— 这样同行卡片底边才永远齐平。
    // 不 grow：按内容高（总览、测速页、窄窗单列都走这条）。
    return _Section(
      title: L.s('站点连通性'),
      icon: Icons.language_rounded,
      // 用户 2026-12-28 05:52 第 2 条：站点卡不再可折叠（去掉箭头与收起状态）。
      count: _results.isEmpty
          ? null
          : widget.state.siteResultsStopped
          ? L.f('{0}/{1} 通（停止前）', [okCount, widget.state.sites.length])
          : L.f('{0}/{1} 通', [okCount, widget.state.sites.length]),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 用户 2026-12-28 03:31 第 5 条：站点可增删改、可恢复默认九站
          _IconAction(
            icon: Icons.tune_rounded,
            tip: L.s('可增删改站点'),
            enabled: true,
            onTap: () => showSitesDialog(context, widget.state),
          ),
          const SizedBox(width: MphSpace.s6),
          SizedBox(
            width: 96,
            child: MphSelect<int>(
              value: _intervalMin,
              dense: true,
              tooltip: L.s('自动刷新间隔'),
              options: [
                MphOption(0, L.s('不自动')),
                MphOption(1, L.s('1 分钟')),
                MphOption(5, L.s('5 分钟')),
                MphOption(15, L.s('15 分钟')),
              ],
              onChanged: (v) => widget.state.setSitesInterval(v),
            ),
          ),
          const SizedBox(width: MphSpace.s6),
          _GhostButton(
            label: _busy ? L.s('检测中…') : L.s('检测'),
            icon: Icons.wifi_tethering_rounded,
            width: 84,
            enabled: target != null && !_busy,
            loading: _busy,
            onTap: () => widget.state.probeSites(),
          ),
        ],
      ),
      grow: widget.grow,
      // 撑满形态：页头照排，九宫格吃满剩余高度（按行均分），格子内部垂直居中。
      // 不在卡内再套一层滚动条 —— 用户 2026-12-28 02:37：卡被拉高时里面跟着排满，
      // 不许上面三行、下面一大片空。
      children: widget.grow
          ? [...header, Expanded(child: grid(fill: true))]
          : [...header, grid(fill: false)],
    );
  }

  Widget _tile(SiteProbe site, {bool stretch = false}) {
    final result = _results[site.name];
    final state = widget.state;
    final targetPort = _target?.port ?? 0;
    // 端口已经停了：这些数只是「停止前」的证据，停口之后的失败不许算成站点不通
    final stopped = state.siteResultsStopped;
    // 结果是别的端口测的（换模式/换端口）：标成旧结果，不许冒充当前口
    final otherPort =
        state.siteResultsPort != 0 &&
        targetPort != 0 &&
        state.siteResultsPort != targetPort;
    final Color tone;
    final String value;
    if (stopped || otherPort) {
      tone = kTextFaint;
      value = result == null
          ? (stopped ? L.s('已停止') : L.s('未测'))
          : (result.ok
                ? L.f('停止前 {0} ms', [result.ms])
                : (stopped ? L.s('已停止') : L.s('旧结果')));
    } else if (_busy && !_results.containsKey(site.name)) {
      tone = kWarn;
      value = L.s('检测中');
    } else if (result == null) {
      tone = kTextFaint;
      value = L.s('未测');
    } else if (result.ok) {
      tone = kGreen;
      value = '${result.ms} ms';
    } else {
      tone = kRed;
      value = result.ms > 0 ? L.f('不通 · {0} ms', [result.ms]) : L.s('不通');
    }
    // 用户 2026-12-28 00:11：站点这一格是「站点耗时」= 经本端口 DNS+TLS+首字节全程，
    // 热连接两枪取中位数；冷启那一枪只作参考，单独写在下面一行，不和热值混成一个数。
    final detailBase = result == null || result.ok
        ? (result?.status != null && result != null && result.status > 0
              ? 'HTTP ${result.status}'
              : '')
        : L.err(result.error);
    final detail = stopped
        ? L.s('端口已停止 · 不算站点不通')
        : otherPort
        ? L.f('旧结果来自端口 {0}', [state.siteResultsPort])
        : (result != null && result.coldMs > 0 && result.coldMs != result.ms)
        ? (detailBase.isEmpty
              ? L.f('冷启 {0} ms', [result.coldMs])
              : '${detailBase} · ${L.f('冷启 {0} ms', [result.coldMs])}')
        : detailBase;

    final tile = Container(
      // 宽度由外层 LayoutBuilder 按列等分给出，这里铺满即可
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: MphSpace.sm,
        vertical: MphSpace.s6,
      ),
      decoration: BoxDecoration(
        color: kPanel,
        borderRadius: BorderRadius.circular(MphRadius.md),
        border: Border.all(
          color: tone == kTextFaint ? kLine : tone.withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        // 撑满形态（单端口仪表盘里被同行卡片拉到几百高）时，格子里只有两行字，
        // 顶对齐会剩下一大片空 —— 这里垂直居中，格子跟着行高长高也不显空。
        mainAxisAlignment: stretch
            ? MainAxisAlignment.center
            : MainAxisAlignment.start,
        mainAxisSize: stretch ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Text(
            site.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: kText,
              fontSize: MphTextSize.caption,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 3),
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: MphNum.text(
                  value,
                  size: MphTextSize.micro,
                  weight: FontWeight.w600,
                  color: tone,
                ),
              ),
            ],
          ),
        ],
      ),
    );
    // 失败原因放在气泡里，tile 本身保持定宽，网格不会因为长错误串变形
    return detail.isEmpty ? tile : Tooltip(message: detail, child: tile);
  }

  static String _hhmm(int millis) {
    final t = DateTime.fromMillisecondsSinceEpoch(millis);
    String two(int v) => v < 10 ? '0$v' : '$v';
    return '${two(t.hour)}:${two(t.minute)}';
  }
}

/// 站点自定义对话框：增删改站点名与地址，或一键恢复默认九站
/// （用户 2026-12-28 03:31 第 5 条）。
Future<void> showSitesDialog(BuildContext context, AppState state) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => _SitesDialog(state: state),
  );
}

class _SitesDialog extends StatefulWidget {
  const _SitesDialog({required this.state});

  final AppState state;

  @override
  State<_SitesDialog> createState() => _SitesDialogState();
}

class _SitesDialogState extends State<_SitesDialog> {
  late final List<MapEntry<TextEditingController, TextEditingController>>
  _rows = [
    for (final s in widget.state.sites)
      MapEntry(
        TextEditingController(text: s.name),
        TextEditingController(text: s.url),
      ),
  ];
  String _error = '';

  @override
  void dispose() {
    for (final r in _rows) {
      r.key.dispose();
      r.value.dispose();
    }
    super.dispose();
  }

  void _add() {
    setState(() {
      _rows.add(MapEntry(TextEditingController(), TextEditingController()));
    });
  }

  void _remove(int i) {
    final r = _rows.removeAt(i);
    r.key.dispose();
    r.value.dispose();
    setState(() {});
  }

  void _restore() {
    setState(() {
      for (final r in _rows) {
        r.key.dispose();
        r.value.dispose();
      }
      _rows
        ..clear()
        ..addAll([
          for (final s in kSiteProbes)
            MapEntry(
              TextEditingController(text: s.name),
              TextEditingController(text: s.url),
            ),
        ]);
    });
  }

  Future<void> _save() async {
    final list = <SiteProbe>[];
    for (final r in _rows) {
      final name = r.key.text.trim();
      final url = r.value.text.trim();
      if (name.isEmpty && url.isEmpty) continue;
      if (name.isEmpty || url.isEmpty) {
        setState(() => _error = L.s('站点名和地址都要填'));
        return;
      }
      if (!url.startsWith('http://') && !url.startsWith('https://')) {
        setState(() => _error = L.s('地址要以 http:// 或 https:// 开头'));
        return;
      }
      list.add(SiteProbe(name, url));
    }
    await widget.state.saveSites(list);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(L.s('自定义站点')),
      content: SizedBox(
        width: 620,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              L.s('默认九站，可增删改；多了卡内滚'),
              style: TextStyle(color: kTextDim, fontSize: MphTextSize.micro),
            ),
            const SizedBox(height: MphSpace.sm),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 340),
                child: MphWheelScroll(
                  step: 40,
                  // 顶部留 8px：第一行是 isDense 浮动标签，贴着视口边会被切掉半截；
                  // 右侧留 14px 给滚动条，不压住输入框和删除按钮。
                  padding: const EdgeInsets.only(top: 8, right: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < _rows.length; i++) ...[
                        if (i > 0) const SizedBox(height: MphSpace.s6),
                        Row(
                          children: [
                            SizedBox(
                              width: 130,
                              child: _Field(
                                controller: _rows[i].key,
                                label: L.s('站点名'),
                              ),
                            ),
                            const SizedBox(width: MphSpace.s6),
                            Expanded(
                              child: _Field(
                                controller: _rows[i].value,
                                label: L.s('地址'),
                              ),
                            ),
                            const SizedBox(width: MphSpace.s6),
                            _IconAction(
                              icon: Icons.delete_outline_rounded,
                              tip: L.s('删除这一站'),
                              enabled: true,
                              onTap: () => _remove(i),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: MphSpace.sm),
            Row(
              children: [
                _GhostButton(
                  label: L.s('新增站点'),
                  icon: Icons.add_rounded,
                  width: 108,
                  enabled: true,
                  onTap: _add,
                ),
                const SizedBox(width: MphSpace.s6),
                _GhostButton(
                  label: L.s('恢复默认九站'),
                  icon: Icons.restart_alt_rounded,
                  width: 130,
                  enabled: true,
                  onTap: _restore,
                ),
                const Spacer(),
                if (_error.isNotEmpty)
                  Text(
                    _error,
                    style: TextStyle(color: kRed, fontSize: MphTextSize.micro),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(L.s('取消')),
        ),
        FilledButton(onPressed: _save, child: Text(L.s('保存'))),
      ],
    );
  }
}

/// 多端口模式的「站点连通性」：挑一个站点，经每个正在运行的端口各测一次，
/// 一眼看出这个站点在哪个口通、哪个口不通（总览与测速页共用）。
/// 站点清单与单端口模式的「所有站点」卡共用，可增删改（自定义站点）。
class _PortSiteProbeCard extends StatefulWidget {
  const _PortSiteProbeCard({required this.state, this.grow = false});

  final AppState state;

  /// 卡片铺满外部给到的高度、列表吃满剩余高度（总览三卡同高时用）
  final bool grow;

  @override
  State<_PortSiteProbeCard> createState() => _PortSiteProbeCardState();
}

class _PortSiteProbeCardState extends State<_PortSiteProbeCard> {
  AppState get state => widget.state;

  String get _selected {
    final list = state.sites;
    if (list.isEmpty) return '';
    if (list.any((s) => s.name == state.portSiteName)) {
      return state.portSiteName;
    }
    return list.first.name;
  }

  @override
  Widget build(BuildContext context) {
    final sites = state.sites;
    final selected = _selected;
    final running = state.scaleInstances
        .where((inst) => state.runtimeOf(inst.id).running)
        .toList(growable: false);
    final busy = state.portSiteProbing;
    final results = state.portSiteResults;
    final okCount = results.values.where((r) => r.ok).length;

    Widget rowOf(Instance inst) {
      final r = results[inst.port];
      final Color tone;
      final String value;
      if (r == null) {
        tone = busy ? kWarn : kTextFaint;
        value = busy ? L.s('检测中') : L.s('未测');
      } else if (r.ok) {
        tone = kGreen;
        value = '${r.ms} ms';
      } else {
        tone = kRed;
        value = L.s('不通');
      }
      // 紧凑行：不用 MphListRow（它标题字号大、行高下限 38），
      // 用户 2026-12-30：端口名/延迟字太大、行距太松
      final row = SizedBox(
        height: 28,
        child: Row(
          children: [
            Expanded(
              child: Text(
                '${inst.name} :${inst.port}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: kText,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            const SizedBox(width: MphSpace.sm),
            MphNum.text(
              value,
              size: MphTextSize.micro,
              weight: FontWeight.w600,
              color: tone,
            ),
          ],
        ),
      );
      return (r != null && !r.ok && r.error.isNotEmpty)
          ? Tooltip(message: L.err(r.error), child: row)
          : row;
    }

    // 固定 28 行高 + 外层限高取整行：卡片底部不会切出半行
    Widget buildList({required bool fill}) {
      if (running.isEmpty) {
        return MphEmptyRow(icon: Icons.hub_rounded, title: L.s('先启动端口'));
      }
      final body = Scrollbar(
        thickness: 6,
        radius: const Radius.circular(3),
        child: MphWheelScroll(
          step: 28,
          // 右侧留出滚动条空槽（条宽 6 + 间距 4）：不然滚动条会压在延迟数字上
          child: Padding(
            padding: const EdgeInsets.only(right: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final inst in running) rowOf(inst)],
            ),
          ),
        ),
      );
      return fill
          ? body
          : ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 140),
              child: body,
            );
    }

    final headerRow = Row(
      children: [
        Expanded(
          child: MphSelect<String>(
            value: selected,
            dense: true,
            placeholder: L.s('选择站点'),
            options: [
              for (final site in sites) MphOption(site.name, site.name),
            ],
            onChanged: (name) {
              state.portSiteName = name;
              setState(() {});
            },
          ),
        ),
        const SizedBox(width: MphSpace.s6),
        _GhostButton(
          label: busy ? L.s('检测中…') : L.s('测全部端口'),
          icon: Icons.wifi_tethering_rounded,
          width: 116,
          enabled: running.isNotEmpty && selected.isNotEmpty && !busy,
          loading: busy,
          onTap: () => state.probeSiteOnAllPorts(selected),
        ),
      ],
    );

    return _Section(
      title: L.s('站点连通性'),
      icon: Icons.language_rounded,
      count: results.isEmpty
          ? null
          : L.f('{0}/{1} 通', [okCount, running.length]),
      trailing: _IconAction(
        icon: Icons.tune_rounded,
        tip: L.s('可增删改站点'),
        enabled: true,
        onTap: () => showSitesDialog(context, state),
      ),
      grow: widget.grow,
      children: widget.grow
          ? [
              headerRow,
              const SizedBox(height: MphSpace.s6),
              Expanded(child: buildList(fill: true)),
            ]
          : [
              headerRow,
              const SizedBox(height: MphSpace.s6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 160),
                child: buildList(fill: false),
              ),
            ],
    );
  }
}
