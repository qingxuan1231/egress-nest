part of '../ui.dart';

/// 「🇯🇵 日本」这种「旗帜 + 国家名」的统一出口归属地文案（单端口与多实例同一口径）。
/// 有 IP 没归属地时返回空串：让调用方只显示 IP，不假装知道国家。
String _exitPlace(InstRuntime rt) {
  final name = taiwanSafe(rt.metrics.exitCountry);
  final code = rt.metrics.exitCountryCode.trim();
  final flag = code.isEmpty ? '' : flagEmoji(code);
  if (name.isEmpty && flag.isEmpty) return '';
  return '$flag $name'.trim();
}

/// 单端口「出口 IP」格的文案：旗帜 + 国家名 + IP，再缀出口类型（机房 / 住宅 / 移动网络 / 类型未知）
String _exitWithKind(InstRuntime rt) {
  final base = '${_exitPlace(rt)} ${rt.metrics.exitIp}'.trim();
  final kind = exitKindText(rt.metrics);
  return kind.isEmpty ? base : '$base · $kind';
}
/// 单端口模式的正文：节点列表 + 连接设置 + 说明。
/// 宽屏左右两栏，窄屏单列上下排；节点搜索框在页头（吸顶），这里只负责列表本身。
class _SingleBody extends StatefulWidget {
  const _SingleBody({
    required this.state,
    required this.nodeQuery,
    this.fill = false,
  });

  final AppState state;

  /// 页头搜索框的输入（放在页头，列表往下滚时不会跟着跑）
  final ValueNotifier<String> nodeQuery;

  /// 撑满整页高度（宽屏仪表盘式）：节点卡吃掉剩余高度、列表内部滚动，
  /// 右栏设置自己滚，页面外层不再是一条长滚动条。
  final bool fill;

  @override
  State<_SingleBody> createState() => _SingleBodyState();
}

class _SingleBodyState extends State<_SingleBody> {
  late final TextEditingController _portCtl = TextEditingController(
    text: '${widget.state.store.singlePort}',
  );
  late final TextEditingController _subCtl = TextEditingController(
    text: widget.state.effectiveSingleSubscription,
  );

  bool _busy = false;
  bool _nodesLoading = false;

  /// 只有被点的那一行显示转圈，其余行保持原样（不再整列变灰闪一下）
  String? _rowBusy;
  String _error = '';
  String _node = '';

  /// 界面上「当前节点」：手动选过就用它；AUTO 模式下显示**自动选中**的那个节点
  /// （rt.pool.node 由 autoSwitchSingle 写完），AUTO 占位 / 还没选就留空。
  /// 注意：勾选状态不从这里推断，只看持久字段 store.singleAuto（用户 2026-12-28）。
  String get _currentNode {
    if (state.store.singleAuto) {
      final n = rt.pool.node;
      return n == 'AUTO' ? '' : n;
    }
    return _node.isNotEmpty ? _node : (rt.pool.node == 'AUTO' ? '' : rt.pool.node);
  }

  /// 真正用来出网的组名：本应用生成的配置是 PROXY，整包订阅里则是它自己的组
  String _group = 'PROXY';
  List<String> _nodes = const [];

  /// 上一次画页面时用的订阅：切了订阅就立刻重读节点，旧订阅节点不残留
  String _subSeen = '';

  /// 节点「一键展开 / 一键收起」：非空时压过每组的记忆值，
  /// 用户自己点某一组的分组头后清空，回到按组记忆。
  bool? _allOpen = true;

  /// 延迟表只留「当前这份订阅里真的有的节点」：
  /// 换过订阅/换过模式后旧节点还留在 map 里，就会出现「总数 64、已测 73」这种笑话。
  void _pruneDelays(List<String> names) {
    if (names.isEmpty) return;
    final keep = names.toSet();
    _delays.removeWhere((k, _) => !keep.contains(k));
  }

  /// 节点延迟统一读全局（runtimeOf(kSingleId).pool.delays）：
  /// 以前各页各存一份 _delays，总览测了、测速页仍「未测」，切页/切语言就没了
  /// （用户 2026-12-28 01:37 第 3 条）。
  Map<String, int> get _delays =>
      state.runtimeOf(AppState.kSingleId).pool.delays;

  String get _nodeQuery => widget.nodeQuery.value;

  AppState get state => widget.state;

  InstRuntime get rt => state.runtimeOf(AppState.kSingleId);

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await action();
    } catch (err) {
      final message = friendlyError(err);
      if (mounted) {
        setState(() => _error = message);
        toast(context, message, error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _saveSettings() async {
    await state.saveSingleSettings(
      port: int.tryParse(_portCtl.text.trim()),
      mode: state.store.singleMode,
    );
    if (mounted) toast(context, L.s('单端口设置已保存'));
  }

  /// 添加订阅只留一个入口（用户 2026-12-28 00:49：总览单端口别再放「添加订阅」，
  /// 订阅页已经有了）。这里不再弹添加框，指引到「订阅」页。

  Future<void> _loadNodes() async {
    try {
      // 组名先解析：整包订阅里没有 PROXY，写死找 PROXY 就会一直空着
      final group = await state.primaryGroupOf(AppState.kSingleId);
      final groups = await state.proxies(
        AppState.kSingleId,
        includeGlobal: true,
      );
      final primary = groups.where((g) => g.name == group).firstOrNull;
      if (primary == null) return;
      // 机场会往节点列表里塞「剩余流量 / 套餐到期」这类信息条目，不能当节点用
      final names = primary.all
          .where((n) => !isInfoNode(n))
          .toList(growable: false);
      _pruneDelays(names);
      if (mounted) {
        setState(() {
          _group = group;
          _nodes = names;
          _node = primary.now;
        });
      }
    } catch (_) {}
  }

  Future<void> _testDelays() async {
    await _run(() async {
      // 用户 2026-12-28 04:04 第 2 条：测延迟 = 整份订阅逐节点敲门，
      // 不再只测当前选中那个（组延迟接口在 GLOBAL/自动组上只返回选中项）
      await state.testSingleAllDelays(nodes: _nodes.isEmpty ? null : _nodes);
      if (mounted) setState(() {});
    });
  }

  /// 换节点：只在那一行转圈，失败也只还原那一行
  Future<void> _pickNode(String name) async {
    if (_rowBusy != null) return;
    final wasAuto = state.store.singleAuto;
    // 停止态先记下来当预选（用户 03:31 第 3 条），启动时直接用
    if (!state.singleRunning) {
      setState(() => _node = name);
      await state.preselectSingleNode(name);
      if (mounted) {
        toast(
          context,
          wasAuto
              ? L.s('已预选，启动后直接用这个节点（手动选择，AUTO 已退出）')
              : L.s('已预选，启动后直接用这个节点'),
        );
      }
      return;
    }
    setState(() => _rowBusy = name);
    try {
      await state.selectSingleNode(name, group: _group);
      if (mounted) {
        setState(() => _node = name);
        if (wasAuto) toast(context, L.s('手动选择，AUTO 已退出（点 AUTO 恢复自动选优）'));
      }
      // 换节点后出口一定变了：顺手重测一次，别让「出口 IP」一直停在上一跳
      unawaited(state.checkIp(AppState.kSingleId));
    } catch (err) {
      if (mounted) toast(context, friendlyError(err), error: true);
    } finally {
      if (mounted) setState(() => _rowBusy = null);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.nodeQuery.addListener(_onQueryChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (state.singleRunning) {
        _loadNodes();
      } else {
        _loadOfflineNodes();
      }
    });
  }

  /// 用户 2026-12-28 03:31 第 3 条：没启动也要把节点列出来（能预选、能看上次延迟），
  /// 不许大片空白只写「还没启动」。直接读订阅本地副本，不依赖内核。
  Future<void> _loadOfflineNodes() async {
    final names = await state.singleNodeNamesOffline();
    if (!mounted || names.isEmpty) return;
    _pruneDelays(names);
    setState(() {
      _nodes = names;
      _node = state.store.singleNode;
    });
  }

  /// 页头搜索框打字 → 只重建列表部分
  void _onQueryChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.nodeQuery.removeListener(_onQueryChanged);
    _portCtl.dispose();
    _subCtl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final running = rt.running;
    final address = 'http://127.0.0.1:${state.store.singlePort}';
    final exitIp = rt.metrics.exitIp;

    // 单列/整页滚动的形态里，节点卡也不再按内容长：给个固定高度、卡内滚
    final nodesH = (MediaQuery.sizeOf(context).height * 0.52).clamp(320.0, 640.0);

    // 用户 2026-12-28 04:04 第 5 条：切了订阅就立刻按新订阅重读节点，
    // 计数、分组、当前节点一起换，旧订阅节点不许残留
    final subNow = state.effectiveSingleSubscription;
    if (_subSeen != subNow) {
      final changed = _subSeen.isNotEmpty;
      _subSeen = subNow;
      if (changed) {
        _nodes = const [];
        _node = '';
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (state.singleRunning) {
            _loadNodes();
          } else {
            _loadOfflineNodes();
          }
        });
      }
    }

    // 内核起来了但节点还没拉过（比如自动进入单口模式）→ 补一次
    if (running && _nodes.isEmpty && !_nodesLoading) {
      _nodesLoading = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _loadNodes();
        if (mounted) setState(() => _nodesLoading = false);
      });
    }

    // 右栏可用高度会变（窗口缩放）：订阅列表高度由外部算好传进来，
    // 这样整列永远能在自己的高度里排完，不需要再套一层外层滚动条。
    Widget settingsCard(double subMax, {bool grow = false}) => _Section(
      title: L.s('连接设置'),
      icon: Icons.tune_rounded,
      trailing: _busy
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 1.8),
            )
          : null,
      // grow + 卡内滚动：这张卡与同行的站点卡/区别卡等高，高度被钉死；
      // 内容比给到的高时只在卡里滚，不裁掉半行，底边也永远到行底。
      // 单列（整页滚动）形态不 grow，按内容高排。
      grow: grow,
      fillScroll: grow,
      children: [
        // 用户 2026-12-28 02:37：同一行里的输入框和分流按钮底边不齐（输入框高、按钮矮）。
        // 这里统一：整行底对齐，分流那列补一个和 _Field 相同的底边距，
        // 端口锁定时不再把「运行中锁定」塞进输入框下方（那会把整格再撑高一行）。
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            SizedBox(
              width: 140,
              child: _Field(
                controller: _portCtl,
                label: L.s('代理端口'),
                enabled: !running,
                keyboardType: TextInputType.number,
                helper: null,
              ),
            ),
            const SizedBox(width: MphSpace.md),
            Expanded(
              child: Padding(
                // 和 _Field 的底部内边距对齐（_Field 内部 bottom = MphSpace.md）
                padding: const EdgeInsets.only(bottom: MphSpace.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      L.s('分流模式'),
                      style: TextStyle(color: kTextDim, fontSize: 11),
                    ),
                    const SizedBox(height: MphSpace.xs),
                    SizedBox(
                      height: 36,
                      child: Row(
                        children: [
                          _Chip(
                            label: L.s('规则'),
                            selected: state.store.singleMode == 'rule',
                            enabled: !_busy,
                            onTap: () =>
                                _run(() => state.saveSingleSettings(mode: 'rule')),
                          ),
                          const SizedBox(width: MphSpace.s6),
                          _Chip(
                            label: L.s('全局'),
                            selected: state.store.singleMode == 'global',
                            enabled: !_busy,
                            onTap: () => _run(
                              () => state.saveSingleSettings(mode: 'global'),
                            ),
                          ),
                          if (running) ...[
                            const SizedBox(width: MphSpace.sm),
                            Flexible(
                              child: Text(
                                L.s('运行中锁定'),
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
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: MphSpace.s6),
        Row(
          children: [
            Icon(Icons.inbox_rounded, size: MphIcon.xs, color: kTextDim),
            const SizedBox(width: MphSpace.s6),
            Expanded(
              child: Text(
                state.store.findProfile(state.store.singleSubscription)?.name ??
                    (state.store.singleSubscription.isEmpty
                        ? L.s('还没添加订阅')
                        : shortenUrl(state.store.singleSubscription)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: kTextDim, fontSize: 11),
              ),
            ),
            // 「添加订阅」只在订阅页做（用户 2026-12-28 00:49 指出这里重复），
            // 总览单端口只保留选哪个订阅跑。
            Text(
              L.s('在「订阅」页添加'),
              style: TextStyle(color: kTextFaint, fontSize: MphTextSize.micro),
            ),
          ],
        ),
        const SizedBox(height: MphSpace.sm),
        // 规则来源（整包保真）：跑的是订阅整包还是回退了全局规则，运行时写明
        if (state.singleRuleNote.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: MphSpace.sm),
            child: Row(
              children: [
                Icon(
                  Icons.rule_folder_outlined,
                  size: MphIcon.xs,
                  color: kTextDim,
                ),
                const SizedBox(width: MphSpace.s6),
                Expanded(
                  child: Text(
                    state.singleRuleNote,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: state.singleRuleNote.contains('回退')
                          ? kWarn
                          : kTextDim,
                      fontSize: 11,
                    ),
                  ),
                ),
              ],
            ),
          ),
        _SubList(
          state: state,
          current: state.store.singleSubscription,
          listMaxHeight: subMax,
          onPick: (source) async {
            await state.switchSingleSubscription(source);
            if (context.mounted) {
              toast(context, running ? L.s('已换订阅并重启内核') : L.s('订阅已切换'));
            }
          },
          onRemove: (id) async {
            await state.removeProfile(id);
            if (context.mounted) toast(context, L.s('已删除，重启后不会再出现'));
          },
        ),
        const SizedBox(height: MphSpace.md),
        Row(
          children: [
            _GhostButton(
              label: _busy ? L.s('处理中…') : L.s('保存端口'),
              icon: Icons.save_rounded,
              enabled: !_busy && !running,
              onTap: () => _run(_saveSettings),
            ),
            const SizedBox(width: MphSpace.sm),
            if (running)
              Text(
                L.s('停止后可改端口'),
                style: TextStyle(
                  color: kTextFaint,
                  fontSize: MphTextSize.micro,
                ),
              ),
          ],
        ),
        if (_error.isNotEmpty) ...[
          const SizedBox(height: MphSpace.sm),
          _InlineError(text: _error),
        ],
        if (rt.error.isNotEmpty) ...[
          const SizedBox(height: MphSpace.sm),
          _InlineError(text: rt.error),
        ],
        const SizedBox(height: MphSpace.md),
        _CopyRow(
          label: L.s('代理地址'),
          value: address,
          large: true,
          onCopy: () async {
            await Clipboard.setData(ClipboardData(text: address));
            if (context.mounted) toast(context, L.f('已复制 {0}', [address]));
          },
        ),
        const SizedBox(height: MphSpace.sm),
        Row(
          children: [
            Text(
              L.s('出口 IP'),
              style: TextStyle(
                color: kTextDim,
                fontSize: MphTextSize.caption,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: MphSpace.s10),
            if (running &&
                (rt.metrics.exitCountryCode.isNotEmpty ||
                    rt.metrics.exitCountry.isNotEmpty)) ...[
              _CountryBadge(
                code: rt.metrics.exitCountryCode,
                name: rt.metrics.exitCountry,
              ),
              const SizedBox(width: MphSpace.sm),
            ],
            // 停止后不再显示上一次的出口，否则看着像「停了还在跑」
            MphNum.text(
              !running || exitIp.isEmpty ? '—' : exitIp,
              size: MphTextSize.num,
              weight: FontWeight.w700,
              color: kText,
            ),
            const Spacer(),
            _GhostButton(
              label: L.s('检测'),
              icon: Icons.wifi_tethering_rounded,
              enabled: running && !_busy,
              onTap: () => _run(() => state.checkIp(AppState.kSingleId)),
            ),
          ],
        ),
      ],
    );

    final visibleNodes = _nodeQuery.trim().isEmpty
        ? _nodes
        : _nodes
              .where(
                (n) =>
                    n.toLowerCase().contains(_nodeQuery.trim().toLowerCase()),
              )
              .toList(growable: false);
    final groups = groupByRegion(visibleNodes);

    // 当前节点常显在列表上方，往下翻分组也不会找不到自己在用哪条
    final currentRow = Row(
      children: [
        Icon(
          Icons.play_circle_outline_rounded,
          size: MphIcon.xs,
          color: kAccent,
        ),
        const SizedBox(width: MphSpace.s6),
        Expanded(
          child: Text(
            _currentNode.isEmpty ? L.s('还没选中节点') : taiwanSafe(_currentNode),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: kText,
              fontSize: MphTextSize.body,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );

    // 分组列表本体（可折叠，展开状态记在 data/ui.json）
    // 用户 2026-12-28：勾选只看持久模式字段 store.singleAuto，
    // 不拿页面局部 _node / 当前节点名 / 运行时 pool.node 推断（那样一点 AUTO 就「消失」）
    final autoActive = state.store.singleAuto;
    final autoNode = _currentNode;
    final List<Widget> groupWidgets = [
      // 用户 2026-12-28 03:31 第 2 条：AUTO 自动选项，与手动锁定并存，当前模式明示
      if (_nodes.isNotEmpty)
        MphListRow(
          title: L.s('AUTO 自动选优（混合探针选快慢 + 204 确认）'),
          icon: autoActive
              ? Icons.check_circle_rounded
              : Icons.auto_awesome_rounded,
          selected: autoActive,
          enabled: true,
          dense: true,
          trailing: Text(
            autoActive
                ? (autoNode.isEmpty
                      ? L.s('自动中')
                      : L.f('自动中 · {0}', [taiwanSafe(autoNode)]))
                : L.s('开启自动选优'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: autoActive ? kAccent : kTextFaint,
              fontSize: MphTextSize.micro,
            ),
          ),
          onTap: () => _run(state.pickAutoSingle),
        ),
      if (!running && _nodes.isEmpty)
        MphStateView(
          kind: MphStateKind.empty,
          compact: true,
          title: L.s('这个端口还没启动'),
          message: L.s('点右上角「启动」，起来后这里会列出全部节点'),
        )
      else if (_nodes.isEmpty)
        MphStateView(
          kind: MphStateKind.loading,
          compact: true,
          title: L.s('正在读取节点…'),
          message: L.s('订阅解析完会自动出现，稍等两三秒'),
        )
      else if (visibleNodes.isEmpty)
        MphStateView(
          kind: MphStateKind.empty,
          compact: true,
          title: L.s('没有匹配的节点'),
          message: L.s('换个关键词，或清空搜索框'),
        )
      else
        // 按地区/线路分组，每组可折叠（标题行的按钮改成一键全展开/全收起）
        for (final entry in groups.entries)
          MphFold(
            storageKey: 'single.region.${entry.key}',
            title: entry.key,
            count: '${entry.value.length}',
            initiallyOpen: true,
            forceOpen: _allOpen,
            onUserToggle: () {
              if (_allOpen != null) setState(() => _allOpen = null);
            },
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final name in entry.value)
                  MphContextArea(
                    actions: [
                      MphMenuAction(
                        L.s('使用这个节点'),
                        Icons.check_circle_outline_rounded,
                        () => _pickNode(name),
                      ),
                      MphMenuAction(L.s('复制节点名'), Icons.copy_rounded, () {
                        Clipboard.setData(ClipboardData(text: name));
                        toast(context, L.s('已复制节点名'));
                      }),
                    ],
                    child: MphListRow(
                      key: ValueKey('node:$name'),
                      title: taiwanSafe(name),
                      icon: _currentNode == name
                          ? Icons.check_circle_rounded
                          : Icons.circle_outlined,
                      selected: _currentNode == name,
                      enabled: true,
                      busy: _rowBusy == name,
                      dense: true,
                      trailing: _DelayBadge(ms: _delays[name]),
                      onTap: () => _pickNode(name),
                    ),
                  ),
              ],
            ),
          ),
    ];

    final showCurrent = running && _nodes.isNotEmpty;
    // 停止态也把格子留在原位（用户 2026-12-27 20:06 要求）：启停只变内容和状态色，
    // 格子数量、位置、尺寸都不变，不出现整块消失、不留大空白、不跳布局。
    final nodeDelay = _delays[_currentNode];
    final statsStrip = MphRow(
      wrap: true,
      spacing: MphSpace.s6,
      children: [
        _StatPill(
          label: L.s('当前节点'),
          value: _currentNode.isEmpty ? '—' : taiwanSafe(_currentNode),
          icon: Icons.route_rounded,
        ),
        _StatPill(
          label: L.s('出口 IP'),
          // 用户 2026-12-27 23:50：单端口也要和多实例一样「IP + 旗帜 + 国家名」，
          // 不能只有一个光秃秃的 IP；归属地未知就明说，不装懂。
          // 用户 2026-12-28：后面再缀「机房 / 住宅 / 移动网络 / 类型未知」，
          // 悬停看 ISP、ASN 与「IP 数据库标注、仅参考」的说明。
          value: !running
              ? '—'
              : exitIp.isEmpty
              ? (rt.metrics.exitChecking ? L.s('检测中…') : '—')
              : _exitWithKind(rt),
          icon: Icons.public_rounded,
          tip: running && exitIp.isNotEmpty ? exitOrgTip(rt.metrics) : null,
        ),
        _StatPill(
          // 用户 2026-12-28 00:11：这一格是「到节点服务器的 TCP 敲门延迟」，
          // 不打站点、与路由器后台量级可比；站点全程耗时在「站点连通性」里单独显示。
          label: L.s('节点延迟'),
          value: nodeDelay == null || nodeDelay <= 0 ? '—' : '${nodeDelay}ms',
          icon: Icons.speed_rounded,
        ),
        _StatPill(
          label: L.s('下行'),
          value: running ? fmtSpeed(rt.metrics.down) : '—',
          icon: Icons.download_rounded,
          color: kGreen,
        ),
        _StatPill(
          label: L.s('连接数'),
          value: running ? '${rt.metrics.conns}' : '—',
          icon: Icons.link_rounded,
        ),
        _StatPill(
          label: L.s('测速'),
          value: running ? L.s('待测') : L.s('已停止'),
          icon: Icons.speed_rounded,
        ),
      ],
    );
    // 用户 2026-12-28 04:29 第 1 条：节点模块固定高度、卡内滚动，启动/停止同高，
    // 不许「没启动就一条无限长列表把整页撑长」。
    // 计数口径：已测只数**当前这份订阅、当前列表里**的节点，绝不超过总数。
    final measured = _nodes.where((n) => _delays[n] != null).length;
    final emptyHint = MphStateView(
      kind: MphStateKind.empty,
      title: L.s('这个端口还没启动'),
      message: L.s('点右上「启动」，起来后这里会列出全部节点'),
      compact: true,
    );
    final nodesCard = _Section(
      title: L.s('节点'),
      icon: Icons.route_rounded,
      count: _nodes.isEmpty
          ? null
          : L.f('{0}/{1} 个节点 · 已测 {2}/{1}', [
              visibleNodes.length,
              _nodes.length,
              measured,
            ]),
      grow: true,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 用户 2026-12-28 04:29 第 2 条：一键展开/收起全部地区分组，状态明示
          if (_nodes.isNotEmpty)
            _GhostButton(
              label: _allOpen == false ? L.s('展开全部') : L.s('收起全部'),
              icon: _allOpen == false
                  ? Icons.unfold_more_rounded
                  : Icons.unfold_less_rounded,
              enabled: true,
              width: 92,
              onTap: () {
                final next = _allOpen != true;
                setState(() => _allOpen = next);
                // 记忆也一并写进去：下次进来、重启之后还是这个开合
                for (final key in groups.keys) {
                  UiPrefs.instance.setFold('single.region.$key', next);
                }
              },
            ),
          if (_nodes.isNotEmpty) const SizedBox(width: MphSpace.s6),
          _GhostButton(
            label: _busy ? L.s('测速中…') : L.s('测延迟'),
            icon: Icons.speed_rounded,
            enabled: running && !_busy,
            loading: _busy,
            width: 92,
            onTap: _testDelays,
          ),
          const SizedBox(width: MphSpace.s6),
          _IconAction(
            icon: Icons.refresh_rounded,
            tip: L.s('重新读取节点列表'),
            enabled: running,
            onTap: _loadNodes,
          ),
        ],
      ),
      children: [
        // 整个正文（当前节点行 + 指标格 + 节点列表）放进**一个**卡内滚动区：
        // 卡被钉成多矮都不溢出，也不会出现两条竖滚动条。
        Expanded(
          child: Scrollbar(
            thickness: 6,
            radius: const Radius.circular(3),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showCurrent) currentRow,
                  if (showCurrent) const SizedBox(height: 2),
                  statsStrip,
                  // 用户 2026-12-28：出口类型必须就地注明来历与局限，不许当结论
                  const SizedBox(height: 2),
                  Tooltip(
                    message: L.s(
                      '出口类型（机房 / 住宅 / 移动网络）来自 IP 数据库标注（ip-api），仅供参考，可能误判：广播 IP、住宅转售、数据库滞后。',
                    ),
                    child: Text(
                      L.s('出口类型为 IP 数据库标注，仅供参考，可能误判'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: kTextFaint,
                        fontSize: MphTextSize.micro,
                      ),
                    ),
                  ),
                  const SizedBox(height: MphSpace.s6),
                  if (_nodes.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Center(child: emptyHint),
                    )
                  else
                    ...groupWidgets,
                ],
              ),
            ),
          ),
        ),
      ],
    );

    // 区别卡的正文（两种形态共用，别再抄两遍）
    // 用户 2026-12-28 02:37：卡被同行卡片拉高时，说明文字顶在上面、下面一大片空。
    // 撑满形态把指标格压到卡底（说明在上、数字在下），中间的空白由 Spacer 吃掉，
    // 看上去是「一张排满的卡」，不是「一张只写了三行的卡」。
    Widget aboutBodyOf({required bool grow}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: grow ? MainAxisSize.max : MainAxisSize.min,
      children: [
        Text(
          L.s(
            '单端口只跑一个进程一个端口，日常上网就用它；多实例每个端口一个进程，用来分工。两者互斥：切到单端口会把多实例全停掉，切回来需要重新启动。',
          ),
          style: TextStyle(
            color: kTextDim,
            fontSize: MphTextSize.body,
            height: 1.6,
          ),
        ),
        if (grow) const Spacer() else const SizedBox(height: MphSpace.sm),
        MphRow(
          wrap: true,
          spacing: MphSpace.sm,
          children: [
            _StatPill(label: L.s('代理端口'), value: '${state.store.singlePort}'),
            _StatPill(
              label: L.s('控制端口'),
              value: '${state.store.singleCtrlPort}',
            ),
            _StatPill(
              label: L.s('当前节点'),
              value: _currentNode.isEmpty ? '—' : taiwanSafe(_currentNode),
            ),
            _StatPill(label: L.s('连接数'), value: '${rt.metrics.conns}'),
            // 下行不再单独占一格：右栏矮的时候这卡会被切掉半格，
            // 网速在节点卡「下行」格与流量页都有，这里只留端口/节点/连接数。
          ],
        ),
      ],
    );

    // 右栏「区别」卡有两种形态：被 Expanded 撑满时用 grow（卡片铺满、下面不留黑），
    // 高度不够时用普通形态塞进卡内滚动。
    Widget aboutCard({bool grow = false}) => _Section(
      title: L.s('单端口与多实例的区别'),
      icon: Icons.help_outline_rounded,
      foldKey: 'single.about',
      initiallyOpen: false,
      grow: grow,
      children: [
        if (grow)
          // 撑满形态：够高时「说明在上、指标在底」排满；太矮（<210）时退回卡内滚动，
          // 否则指标格会被卡底切掉半行（1100×700 真机就是这样）。
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) {
                if (box.maxHeight < 210) {
                  return Scrollbar(
                    thickness: 6,
                    radius: const Radius.circular(3),
                    child: SingleChildScrollView(
                      child: aboutBodyOf(grow: false),
                    ),
                  );
                }
                return aboutBodyOf(grow: true);
              },
            ),
          )
        else
          aboutBodyOf(grow: false),
      ],
    );

    // 停止态左栏下半不能用「一张被拉高的空节点卡」占位（用户 2026-12-28 01:37 第 9 条）。
    // 节点卡收到内容高（空态说明），剩下的高度给这张「启动前清单」：
    // 订阅 / 端口 / 分流 / 池内节点数 / 上次出口，都是启动前真正要确认的信息。
    final startGuideCard = _Section(
      // 运行中不能还挂「启动前清单 / 这个端口还没启动」（真机 0.4.50 截图自相矛盾）
      title: L.s(running ? '运行配置' : '启动前清单'),
      icon: Icons.checklist_rounded,
      // 用户 2026-12-28 02:47：这张卡的用量是固定的（一段说明 + 四格 + 三步），
      // 按内容高就好，不再拉满、也不再套卡内滚动。
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
                  Text(
                    L.s(
                      running
                          ? '这个端口正在运行。下面是当前生效的配置；改订阅要先停止再启动。'
                          : '这个端口还没启动。下面是启动后会用的配置，确认无误后点右上「启动」。',
                    ),
                    style: TextStyle(
                      color: kTextDim,
                      fontSize: MphTextSize.body,
                      height: 1.6,
                    ),
                  ),
                  const SizedBox(height: MphSpace.md),
                  MphRow(
                    wrap: true,
                    spacing: MphSpace.sm,
                    children: [
                      _StatPill(
                        label: L.s('订阅'),
                        value:
                            state.store
                                .findProfile(state.store.singleSubscription)
                                ?.name ??
                            (state.store.singleSubscription.isEmpty
                                ? L.s('未选择')
                                : L.s('已选择')),
                      ),
                      _StatPill(
                        label: L.s('代理端口'),
                        value: '${state.store.singlePort}',
                      ),
                      _StatPill(
                        label: L.s('分流模式'),
                        value: state.store.singleMode == 'global'
                            ? L.s('全局')
                            : L.s('规则'),
                      ),
                      _StatPill(label: L.s('池内节点'), value: '${_nodes.length}'),
                    ],
                  ),
                  if (state.singleRuleNote.isNotEmpty) ...[
                    const SizedBox(height: MphSpace.md),
                    Text(
                      state.singleRuleNote,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: kTextFaint,
                        fontSize: MphTextSize.micro,
                      ),
                    ),
                  ],
                  // 大窗口（2560×1392）下这张卡会拿到七八百像素高：只放四格会留一片空卡，
                  // 所以把「启动后这里会发生什么」摊成三步写清楚，既填空也回答真问题。
                  const SizedBox(height: MphSpace.lg),
                  _GuideStep(
                    index: 1,
                    text: L.s(
                      '点右上「启动」后，会用上面这个订阅建池；全局/规则按「分流模式」走，端口固定在 127.0.0.1。',
                    ),
                  ),
                  _GuideStep(
                    index: 2,
                    text: L.s(
                      '起来后这里列出全部节点，点一行即切过去；「节点延迟」是到节点服务器的 TCP 敲门，和路由器后台量级可比。',
                    ),
                  ),
                  _GuideStep(
                    index: 3,
                    text: L.s(
                      '站点耗时在「站点连通性」里，每站热连接两枪取中位数；出口 IP 启动后自动显示，切节点会跟着刷新。',
                    ),
                  ),
                  const SizedBox(height: MphSpace.sm),
                  // 用户 2026-12-28：类型标注必须写明来历与局限，不许当结论
                  Text(
                    L.s(
                      '出口类型（机房 / 住宅 / 移动网络）来自 IP 数据库标注（ip-api），仅供参考，可能误判：广播 IP、住宅转售、数据库滞后。',
                    ),
                    style: TextStyle(
                      color: kTextFaint,
                      fontSize: MphTextSize.micro,
                      height: 1.5,
                    ),
                  ),
          ],
        ),
      ],
    );

    // 用户 2026-12-28 00:31 定版：**未启动与启动同一套骨架**，只换内容和状态，
    // 模块位置、宽度、顺序都不许换一套（以前停态是全宽竖排、启动后变右栏，就是跳版）。
    // 骨架（宽屏两栏）：
    //   左栏 = 站点连通性（内容高、上限 260）→ 节点（吃满剩余、列表内滚）
    //   右栏 = 连接设置（订阅列表固定上限、卡内滚）→ 与多实例的区别
    // 窄屏单列同序：站点 → 节点 → 连接设置 → 区别，各卡限高内滚。
    return LayoutBuilder(
      builder: (context, constraints) {
        final twoCol =
            constraints.maxWidth >= 800 &&
            constraints.hasBoundedHeight &&
            constraints.maxHeight >= 480;
        // 两栏形态里站点卡被钉死高度 → grow（卡内滚动、底边跟同行齐）；
        // 单列形态按内容高 → 不 grow（否则 Expanded 在无界高度里会炸）。
        Widget siteCardOf({required bool grow}) =>
            _SiteProbeCard(state: state, foldKey: 'single.sites', grow: grow);
        if (twoCol) {
          // 断点按内容区真实宽度取（侧栏开合不换排版）；中等窗口给右栏更多比例，
          // 免得端口输入框 + 分流按钮被挤成两行。
          final leftFlex = constraints.maxWidth >= 1300 ? 8 : 7;
          final rightFlex = constraints.maxWidth >= 1300 ? 4 : 5;
          // 用户 2026-12-28 03:0x：单端口宽屏还是**并排两栏**（不许改成单列整页滚）。
          // 左栏 = 站点 → 节点（吃满剩余、列表卡内滚）；右栏 = 连接设置 → 区别（铺满）。
          if (widget.fill) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  flex: leftFlex,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      siteCardOf(grow: false),
                      const SizedBox(height: MphSpace.md),
                      // 左栏节点卡恒吃满剩余高度（启动/停止同高，列表卡内滚）；
                      // 停止态也列出订阅全部节点，不再是「一条无限长的列表」。
                      Expanded(child: nodesCard),
                    ],
                  ),
                ),
                const SizedBox(width: MphSpace.md),
                Expanded(
                  flex: rightFlex,
                  // 右栏三框按内容给高；窗口不够高时**只在右栏内滚**，
                  // 不再把「区别」卡裁掉（真机 1100×900：区别卡被切在视口外）
                  child: Scrollbar(
                    thickness: 6,
                    radius: const Radius.circular(3),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // 用户 2026-12-28 04:04 第 4 条：右栏三框并列，
                          // 连接设置 → 启动前清单 → 与多实例的区别，各按内容给高。
                          settingsCard(170, grow: false),
                          const SizedBox(height: MphSpace.md),
                          startGuideCard,
                          const SizedBox(height: MphSpace.md),
                          aboutCard(grow: false),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          }
          final leftCol = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              siteCardOf(grow: false),
              const SizedBox(height: MphSpace.md),
              // 节点卡固定高度、卡内滚动（启动/停止同高）：
              // 以前按内容长，停止时一条列表就把整页拉成两屏。
              SizedBox(height: nodesH, child: nodesCard),
            ],
          );
          final rightCol = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              settingsCard(170, grow: false),
              const SizedBox(height: MphSpace.md),
              startGuideCard,
              const SizedBox(height: MphSpace.md),
              aboutCard(grow: false),
            ],
          );
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: leftFlex, child: leftCol),
              const SizedBox(width: MphSpace.md),
              Expanded(flex: rightFlex, child: rightCol),
            ],
          );
        }
        // 窄窗/矮窗：同一骨架的单列版（顺序与两栏一致，不跳版）
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 单列同样按内容高：站点九宫格按内容、节点卡固定高度卡内滚
            siteCardOf(grow: false),
            const SizedBox(height: MphSpace.md),
            SizedBox(height: nodesH, child: nodesCard),
            const SizedBox(height: MphSpace.md),
            settingsCard(state.store.profiles.length * 40.0, grow: false),
            const SizedBox(height: MphSpace.md),
            startGuideCard,
            const SizedBox(height: MphSpace.md),
            aboutCard(),
          ],
        );
      },
    );
  }
}

/// 启动前清单里的一步：圆形序号 + 一行说明（大窗口下把卡的空白填成有用的说明）
class _GuideStep extends StatelessWidget {
  const _GuideStep({required this.index, required this.text});

  final int index;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: MphSpace.sm),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 18,
            height: 18,
            margin: const EdgeInsets.only(top: 2),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: kAccent.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: Text(
              '$index',
              style: TextStyle(
                color: kAccent,
                fontSize: MphTextSize.micro,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: MphSpace.s6),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: kTextDim,
                fontSize: MphTextSize.body,
                height: 1.55,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 延迟徽标：色点 + 毫秒（状态不只靠颜色，还带文字；没测过就写「未测」）
class _DelayBadge extends StatelessWidget {
  const _DelayBadge({required this.ms});

  final int? ms;

  @override
  Widget build(BuildContext context) {
    final value = ms;
    if (value == null) {
      return Text(
        L.s('未测'),
        style: TextStyle(color: kTextFaint, fontSize: MphTextSize.micro),
      );
    }
    if (value <= 0) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline_rounded, size: 11, color: kRed),
          const SizedBox(width: 3),
          Text(
            L.s('超时'),
            style: TextStyle(color: kRed, fontSize: MphTextSize.micro),
          ),
        ],
      );
    }
    final tone = value < 150 ? kGreen : (value < 300 ? kWarn : kRed);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        MphNum.text(
          '$value',
          size: MphTextSize.micro,
          weight: FontWeight.w600,
          color: tone,
        ),
        Text(
          ' ms',
          style: TextStyle(color: kTextFaint, fontSize: MphTextSize.micro),
        ),
      ],
    );
  }
}

/// 行内错误：图标 + 人话，避免只有一行红字
class _InlineError extends StatelessWidget {
  const _InlineError({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: MphSpace.md,
        vertical: MphSpace.sm,
      ),
      decoration: BoxDecoration(
        color: kRed.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(MphRadius.md),
        border: Border.all(color: kRed.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: MphIcon.sm, color: kRed),
          const SizedBox(width: MphSpace.s6),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: kRed, fontSize: 11.5, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}
