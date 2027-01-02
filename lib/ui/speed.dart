part of '../ui.dart';

class _SpeedPage extends StatefulWidget {
  const _SpeedPage({required this.state});

  final AppState state;

  @override
  State<_SpeedPage> createState() => _SpeedPageState();
}

class _SpeedPageState extends State<_SpeedPage> {
  late final TextEditingController _urlCtl = TextEditingController(
    text: widget.state.store.speedTargets.firstOrNull ?? '',
  );
  String? _instanceId;
  bool _running = false;
  bool _delayRunning = false;
  SpeedResult? _result;
  String _error = '';
  int _seconds = 8;
  int _progressBytes = 0;
  int _progressMs = 0;

  /// 延迟读全局 pool.delays：各页共用同一份结果，切页/切语言不丢
  /// （用户 2026-12-28 01:37 第 3 条）
  Map<String, int>? get _delays {
    final id = _selectedId;
    if (id == null) return null;
    final map = state.runtimeOf(id).pool.delays;
    return map.isEmpty ? null : map;
  }

  AppState get state => widget.state;

  String? get _selectedId {
    // 只允许选正在跑的端口：选一个没在跑的端口测速只会得到假失败
    final alive = _runningInstances;
    if (_instanceId != null && alive.any((i) => i.id == _instanceId))
      return _instanceId;
    if (alive.isEmpty) return null;
    // 单端口模式下默认就是单端口
    if (state.singleRunning) {
      final single = alive.where((i) => i.id == AppState.kSingleId).firstOrNull;
      if (single != null) return single.id;
    }
    return alive.first.id;
  }

  List<Instance> get _runningInstances => state.scaleInstances
      .where((inst) => state.runtimeOf(inst.id).running)
      .toList(growable: false);

  Future<void> _startTest() async {
    final id = _selectedId;
    if (id == null) return;
    setState(() {
      _running = true;
      _error = '';
      _result = null;
      _progressBytes = 0;
      _progressMs = 0;
    });
    try {
      final result = await state.speedTest(
        id,
        url: _urlCtl.text,
        seconds: _seconds,
        onProgress: (bytes, ms) {
          if (mounted) {
            setState(() {
              _progressBytes = bytes;
              _progressMs = ms;
            });
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _result = result;
        _error = L.err(result.error);
      });
    } catch (err) {
      if (mounted) {
        setState(
          () =>
              _error = L.err(err is StateError ? err.message : err.toString()),
        );
      }
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _startDelay() async {
    final id = _selectedId;
    if (id == null) return;
    setState(() {
      _delayRunning = true;
      _error = '';
    });
    try {
      // 结果由 testGroupDelay 写进全局 pool.delays，这里刷新一次即可
      await state.testGroupDelay(id);
      if (mounted) setState(() {});
    } catch (err) {
      if (mounted) {
        setState(
          () =>
              _error = L.err(err is StateError ? err.message : err.toString()),
        );
      }
    } finally {
      if (mounted) setState(() => _delayRunning = false);
    }
  }

  Future<void> _saveTarget() async {
    final url = _urlCtl.text.trim();
    if (url.isEmpty) return;
    if (state.store.speedTargets.contains(url)) {
      toast(context, L.s('这个地址已经在预设里了'));
      return;
    }
    await state.setSpeedTargets([...state.store.speedTargets, url]);
    if (mounted) toast(context, L.s('已存入测速预设'));
  }

  @override
  void dispose() {
    _urlCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final instances = _runningInstances;
    final selectedId = _selectedId;
    final liveMbps = _progressMs > 0
        ? _progressBytes * 8 / (_progressMs / 1000) / 1000000
        : 0.0;
    final shownMbps = _result != null
        ? _result!.mbps.toStringAsFixed(1)
        : (_running ? liveMbps.toStringAsFixed(1) : '—');

    final wide = mphContentWidth(context) >= 950;

    final downloadCard = _Section(
      title: L.s('下载测速'),
      icon: Icons.speed_rounded,
      grow: wide && instances.isNotEmpty,
      children: [
        MphRow(
          wrap: true,
          spacing: MphSpace.md,
          children: [
            SizedBox(
              width: 210,
              child: MphSelect<String>(
                value: selectedId ?? '',
                placeholder: instances.isEmpty ? L.s('无可用端口') : L.s('选择端口'),
                options: [
                  // 只列正在运行的端口，不让人选到死端口
                  for (final inst in instances)
                    MphOption(
                      inst.id,
                      inst.id == AppState.kSingleId
                          ? L.f('{0} · 单口 {1}', [inst.name, inst.port])
                          : '${inst.name} · ${inst.port}',
                    ),
                ],
                onChanged: (value) => setState(() => _instanceId = value),
              ),
            ),
            for (final second in [5, 8, 15])
              _Chip(
                label: '${second}s',
                selected: _seconds == second,
                onTap: () => setState(() => _seconds = second),
              ),
          ],
        ),
        const SizedBox(height: MphSpace.s6),
        MphRow(
          children: [
            Expanded(
              child: TextField(
                controller: _urlCtl,
                style: TextStyle(color: kText, fontSize: MphTextSize.body),
                decoration: _decoration(L.s('测速地址（任意直链）')).copyWith(
                  prefixIcon: Icon(
                    Icons.link_rounded,
                    size: MphIcon.sm,
                    color: kTextDim,
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 30,
                    minHeight: 30,
                  ),
                ),
              ),
            ),
            const SizedBox(width: MphSpace.s6),
            _GhostButton(
              label: L.s('存为预设'),
              icon: Icons.bookmark_add_outlined,
              onTap: _saveTarget,
            ),
          ],
        ),
        if (state.store.speedTargets.isNotEmpty) ...[
          const SizedBox(height: MphSpace.s6),
          Wrap(
            spacing: MphSpace.s6,
            runSpacing: MphSpace.s6,
            children: [
              for (final target in state.store.speedTargets)
                Container(
                  padding: const EdgeInsets.only(
                    left: MphSpace.s10,
                    right: MphSpace.xs,
                  ),
                  decoration: BoxDecoration(
                    color: kPanelSoft,
                    borderRadius: BorderRadius.circular(MphRadius.pill),
                    border: Border.all(
                      color: _urlCtl.text.trim() == target ? kAccent : kLine,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: _HoverHit(
                          onTap: () => setState(() => _urlCtl.text = target),
                          focusRadius: MphRadius.tag,
                          builder: (context, hovered, pressed) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Text(
                              _shortenUrl(target),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: hovered ? kText : kTextDim,
                                fontSize: MphTextSize.micro,
                              ),
                            ),
                          ),
                        ),
                      ),
                      _HoverHit(
                        onTap: () async {
                          await state.setSpeedTargets(
                            state.store.speedTargets
                                .where((item) => item != target)
                                .toList(),
                          );
                        },
                        focusRadius: MphRadius.tag,
                        builder: (context, hovered, pressed) => Padding(
                          padding: const EdgeInsets.all(5),
                          child: Icon(
                            Icons.close_rounded,
                            size: 11,
                            color: hovered ? kText : kTextFaint,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
        // 读数区：数字 + 一行状态（不放 Expanded，卡片按内容收紧，
        // 下方留出的高度全部交给节点延迟表）
        ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              MphNum.text(
                shownMbps,
                size: 42,
                weight: FontWeight.w700,
                color: kText,
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 8, left: MphSpace.s6),
                child: Text(
                  'Mbps',
                  style: TextStyle(
                    color: kTextDim,
                    fontSize: MphTextSize.caption,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            _error.isNotEmpty
                ? _error
                : (_running
                      ? L.f('已下载 {0} · {1}s', [
                          fmtBytes(_progressBytes),
                          (_progressMs / 1000).toStringAsFixed(1),
                        ])
                      : (_result != null
                            ? L.f('下载 {0} / {1}s', [
                                fmtBytes(_result!.bytes),
                                (_result!.ms / 1000).toStringAsFixed(1),
                              ])
                            : L.s('待测'))),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: _error.isNotEmpty ? kRed : kTextFaint,
              fontSize: MphTextSize.micro,
              height: 1.4,
            ),
          ),
          if (_running) ...[
            const SizedBox(height: MphSpace.s6),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: const LinearProgressIndicator(minHeight: 3),
            ),
          ],
        ],
      ],
    );

    final delays = _delays;
    // 延迟表：单列表格（节点 / 延迟），行高统一、内部滚动，不再用 Wrap 摊成两列
    final delayBody = delays == null
        ? const SizedBox.shrink()
        : Scrollbar(
            thickness: 6,
            radius: const Radius.circular(3),
            child: ListView.builder(
              padding: EdgeInsets.zero,
              itemCount: delays.length,
              itemBuilder: (context, index) {
                final entry = delays.entries.elementAt(index);
                return MphListRow(
                  key: ValueKey('delay:${entry.key}'),
                  title: taiwanSafe(entry.key),
                  dense: true,
                  trailing: _DelayBadge(ms: entry.value),
                );
              },
            ),
          );

    final delayCard = _Section(
      title: L.s('节点延迟'),
      icon: Icons.network_ping_rounded,
      count: delays == null ? L.s('未测') : '${delays.length}',
      // 宽屏恒让这张卡吃掉剩余高度：有延迟行就自己滚，没测就居中显示空态。
      // （以前「没数据就按内容收紧」会在页面下半部留下近一整屏空白，
      //   用户 v0.4.19 实测第 2 条就是这个。）
      // 有延迟行才撑满剩余高度自己滚；没测时按内容收紧（空态就是一窄条），
      // 不再把整张卡拉满一屏、空态条吊在中间（v0.4.21 实测：下半部大片空白）。
      grow: wide && delays != null,
      children: [
        if (_delayRunning) MphBusyBar(label: L.s('正在逐个节点测试')),
        if (instances.isEmpty || delays == null)
          MphEmptyRow(
            icon: Icons.network_ping_rounded,
            title: L.s('还没测过'),
            message: instances.isEmpty ? L.s('先启动端口') : '',
          )
        else ...[
          if (wide)
            Padding(
              padding: const EdgeInsets.only(
                left: MphSpace.md,
                right: MphSpace.md,
                bottom: 2,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      L.s('节点'),
                      style: TextStyle(
                        color: kTextFaint,
                        fontSize: 10,
                        letterSpacing: 0.4,
                      ),
                    ),
                  ),
                  Text(
                    L.s('延迟'),
                    style: TextStyle(
                      color: kTextFaint,
                      fontSize: 10,
                      letterSpacing: 0.4,
                    ),
                  ),
                  const SizedBox(width: MphSpace.lg),
                ],
              ),
            ),
          if (wide)
            Expanded(child: delayBody)
          else
            // 窄屏节点多时（真机 169 个）给个上限，里面自己滚，页面高度稳住。
            SizedBox(height: 260, child: delayBody),
        ],
      ],
    );

    // 九站网站连通性：与总览同款卡片、同九站清单，经当前端口真测。
    // 用户 2026-12-27 实测：测速页以前只有节点延迟和下载测速，没有网站连通。
    // 单端口模式：一个口测所有站点；多端口模式：单站点 × 全部端口
    final siteCard = state.singleMode
        ? ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 268),
            child: MphWheelScroll(
              step: 40,
              child: _SiteProbeCard(state: state),
            ),
          )
        : _PortSiteProbeCard(state: state);

    // 宽屏：下载卡按内容高，延迟卡有数据时吃满剩余高度；没测时两张都按内容高，
    // 页面下半部不再挂一张空卡。
    final body = wide
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              downloadCard,
              const SizedBox(height: MphSpace.md),
              if (delays != null) Expanded(child: delayCard) else delayCard,
              const SizedBox(height: MphSpace.md),
              siteCard,
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              downloadCard,
              const SizedBox(height: MphSpace.md),
              delayCard,
              const SizedBox(height: MphSpace.md),
              siteCard,
            ],
          );

    final expand = wide;

    return MphPage(
      // 宽屏恒铺满：延迟表自己滚，页面高度不随内容长短变
      fill: expand,
      fillBody: expand ? body : null,
      children: expand ? const [] : [body],
      header: MphPageHead(
        title: L.t('测速', hant: '測速', en: 'Speed test'),
        tag: _Tag(
          text: state.singleMode ? L.s('单端口') : L.s('多端口'),
          color: state.singleMode ? kGreen : kIdle,
          icon: Icons.route_rounded,
        ),
        actions: [
          _GhostButton(
            label: _delayRunning ? L.s('测试中…') : L.s('测延迟'),
            icon: Icons.network_ping_rounded,
            loading: _delayRunning,
            enabled: !_delayRunning && selectedId != null,
            onTap: _startDelay,
          ),
          _PrimaryButton(
            label: _running ? L.s('测速中…') : L.s('开始测速'),
            icon: Icons.play_arrow_rounded,
            loading: _running,
            enabled: !_running && selectedId != null,
            onTap: _startTest,
          ),
        ],
      ),
    );
  }

  String _shortenUrl(String url) => shortenUrl(url);
}

/// 从实例卡直接打开的测速对话框
Future<void> showSpeedTestDialog(
  BuildContext context,
  AppState state,
  Instance inst,
) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => _SpeedTestDialog(state: state, inst: inst),
  );
}

class _SpeedTestDialog extends StatefulWidget {
  const _SpeedTestDialog({required this.state, required this.inst});

  final AppState state;
  final Instance inst;

  @override
  State<_SpeedTestDialog> createState() => _SpeedTestDialogState();
}

class _SpeedTestDialogState extends State<_SpeedTestDialog> {
  bool _downloading = false;
  SpeedResult? _result;
  String _error = '';
  bool _delayRunning = false;

  /// 同上：弹窗也读全局那一份，不另存
  Map<String, int>? get _delays {
    final map = widget.state.runtimeOf(widget.inst.id).pool.delays;
    return map.isEmpty ? null : map;
  }

  Future<void> _runDownload() async {
    setState(() {
      _downloading = true;
      _error = '';
      _result = null;
    });
    try {
      final result = await widget.state.speedTest(widget.inst.id);
      if (!mounted) return;
      setState(() {
        _result = result;
        _error = L.err(result.error);
      });
    } catch (err) {
      if (mounted) {
        setState(
          () =>
              _error = L.err(err is StateError ? err.message : err.toString()),
        );
      }
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _runDelay() async {
    setState(() {
      _delayRunning = true;
      _error = '';
    });
    try {
      await widget.state.testGroupDelay(widget.inst.id);
      if (mounted) setState(() {});
    } catch (err) {
      if (mounted) {
        setState(
          () =>
              _error = L.err(err is StateError ? err.message : err.toString()),
        );
      }
    } finally {
      if (mounted) setState(() => _delayRunning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final delays = _delays;
    return AlertDialog(
      title: Text(L.f('{0} · 测速', [widget.inst.name])),
      content: SizedBox(
        width: 620,
        height: 470,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _PrimaryButton(
                  label: _downloading ? L.s('测速中…') : L.s('下载测速（8 秒）'),
                  icon: Icons.download_rounded,
                  loading: _downloading,
                  enabled: !_downloading,
                  onTap: _runDownload,
                ),
                const SizedBox(width: MphSpace.s10),
                _GhostButton(
                  label: _delayRunning ? L.s('测试中…') : L.s('节点延迟测试'),
                  icon: Icons.network_ping_rounded,
                  loading: _delayRunning,
                  enabled: !_delayRunning,
                  tooltip: _delayRunning ? L.s('正在挨个连节点，稍等') : L.s('逐节点标毫秒数'),
                  onTap: _runDelay,
                ),
              ],
            ),
            const SizedBox(height: MphSpace.md),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: kPanelSoft,
                borderRadius: BorderRadius.circular(MphRadius.lg),
                border: Border.all(color: kLine),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  MphNum.text(
                    _result != null ? _result!.mbps.toStringAsFixed(1) : '—',
                    size: 40,
                    weight: FontWeight.w600,
                    color: kText,
                  ),
                  const SizedBox(width: MphSpace.s6),
                  Padding(
                    padding: const EdgeInsets.only(bottom: MphSpace.sm),
                    child: Text(
                      'Mbps',
                      style: TextStyle(color: kTextDim, fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: MphSpace.lg),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: MphSpace.sm),
                      child: Text(
                        _error.isNotEmpty
                            ? _error
                            : (_result != null
                                  ? L.f('{0} · {1}s · 端口 {2}', [
                                      fmtBytes(_result!.bytes),
                                      (_result!.ms / 1000).toStringAsFixed(1),
                                      widget.inst.port,
                                    ])
                                  : ''),
                        style: TextStyle(
                          color: _error.isNotEmpty ? kRed : kTextDim,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: MphSpace.md),
            Text(
              L.s('敲门延迟 ms'),
              style: TextStyle(color: kTextDim, fontSize: 11),
            ),
            const SizedBox(height: MphSpace.s6),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: kPanelSoft,
                  borderRadius: BorderRadius.circular(MphRadius.field),
                  border: Border.all(color: kLine),
                ),
                child: delays == null
                    ? MphStateView(
                        kind: MphStateKind.empty,
                        compact: true,
                        title: L.s('还没测过'),
                        message: L.s('点上面的「节点延迟测试」'),
                      )
                    : Scrollbar(
                        child: ListView.builder(
                          padding: const EdgeInsets.symmetric(
                            vertical: MphSpace.xs,
                            horizontal: MphSpace.sm,
                          ),
                          itemCount: delays.length,
                          itemBuilder: (context, index) {
                            final entry = delays.entries.elementAt(index);
                            final delay = entry.value;
                            return MphListRow(
                              title: taiwanSafe(entry.key),
                              dense: true,
                              trailing: _DelayBadge(ms: delay),
                            );
                          },
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(L.s('关闭')),
        ),
      ],
    );
  }
}
