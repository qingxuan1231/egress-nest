part of '../ui.dart';

/// 分流页：默认走向 + 网站规则表 + 软件规则表 + 规则模拟
///
/// 设计原则（对应用户要求）：
/// - 网站规则：域名 → 端口档案，支持后缀/精确/关键词、启停、顺序即优先级、冲突检测、死端口警告；
/// - 软件规则：PAC 看不到进程，界面上必须写明「这条靠什么生效」，不许假装 PAC 能按软件分流；
/// - 规则模拟：输入域名/进程名，直接告诉你命中哪条、走哪个端口、当前节点是什么。
class _RoutingPage extends StatelessWidget {
  const _RoutingPage({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final wide = mphContentWidth(context) >= 1080;
    // 空态不撑满：PAC 没有生效规则、软件规则一条都没有时，卡片按内容收紧，
    // 不让整列留一大片黑底（v0.4.20 实测第 3 条）。
    final pacHas = state.store.routeRules.any((r) => r.enabled && !state.routeTargetDead(r));
    // 左列：网站规则按内容高（两条规则就两张卡高，不再撑成一大片空卡），
    // 剩下的列高给「规则模拟」；右列软件规则吃满列高、卡内滚。
    final rules = _SiteRulesCard(
      key: const ValueKey('site-rules'),
      state: state,
      fill: false,
    );
    final software = _SoftwareRulesCard(
      key: const ValueKey('software-rules'),
      state: state,
      fill: wide,
    );
    const gap = SizedBox(height: MphSpace.md);

    final body = wide
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _DefaultRouteCard(state: state),
              gap,
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 左列：网站规则按内容高（两条规则就两张卡高，不撑成一大片空卡），
                    // 剩下的列高给「PAC 当前生效」（只读、真实数据，顺便当命中自查表）；
                    // 右列软件规则吃满列高、卡内滚，规则模拟贴底。
                    Expanded(
                      flex: 7,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          rules,
                          gap,
                          pacHas
                              ? Expanded(child: _PacPreviewCard(state: state))
                              : _PacPreviewCard(state: state),
                        ],
                      ),
                    ),
                    const SizedBox(width: MphSpace.md),
                    Expanded(
                      flex: 5,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          software,
                          gap,
                          _RuleSimulator(state: state),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _DefaultRouteCard(state: state),
              gap,
              rules,
              gap,
              software,
              gap,
              _RuleSimulator(state: state),
            ],
          );

    return MphPage(
      fill: wide,
      fillBody: wide ? body : null,
      header: MphPageHead(
        title: L.t('规则 / 分流', hant: '規則 / 分流', en: 'Rules / Routing'),
        tag: _Tag(
          text: state.pacRunning ? L.f('PAC 运行中 · {0}', [state.pacPort]) : L.s('PAC 未运行'),
          color: state.pacRunning ? kGreen : kRed,
          icon: state.pacRunning
              ? Icons.check_circle_outline_rounded
              : Icons.error_outline_rounded,
        ),
        actions: [
          _GhostButton(
            label: L.s('复制分流 PAC'),
            icon: Icons.copy_rounded,
            onTap: () {
              Clipboard.setData(ClipboardData(text: state.pacAllUrl));
              toast(context, L.f('已复制：{0}', [state.pacAllUrl]));
            },
          ),
        ],
      ),
      children: wide ? const [] : [body],
    );
  }
}

/// 默认走向：没命中任何规则的域名去哪里 + 失败是否拒绝连接
class _DefaultRouteCard extends StatelessWidget {
  const _DefaultRouteCard({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final dead = state.routeTargetDead(
      RouteRule(domain: '', instanceId: state.store.defaultRouteId),
    );
    return Card(
      child: Padding(
        padding: MphInset.card,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: MphSpace.md,
              runSpacing: MphSpace.sm,
              children: [
                Text(
                  L.s('默认走向'),
                  style: TextStyle(
                    color: kTextDim,
                    fontSize: MphTextSize.micro,
                  ),
                ),
                SizedBox(
                  width: 220,
                  child: MphSelect<String>(
                    value: state.store.defaultRouteId,
                    placeholder: L.s('直连（不走代理）'),
                    options: [
                      MphOption('', L.s('直连（不走代理）')),
                      for (final inst in state.store.instances)
                        MphOption(
                          inst.id,
                          state.runtimeOf(inst.id).running
                              ? '${inst.name} · ${inst.port}'
                              : L.f('{0} · {1}（未运行）', [inst.name, inst.port]),
                        ),
                    ],
                    onChanged: (value) async {
                      await state.saveRoutes(
                        state.store.routeRules,
                        value,
                        rejectFallback: state.pacRejectFallback,
                      );
                    },
                  ),
                ),
                _CheckRow(
                  checked: state.pacRejectFallback,
                  label: L.s('失败就拒绝连接'),
                  hint: L.s('勾上后默认端口挂了直接失败，不悄悄退回直连。'),
                  onChanged: (value) async {
                    await state.saveRoutes(
                      state.store.routeRules,
                      state.store.defaultRouteId,
                      rejectFallback: value,
                    );
                  },
                ),
              ],
            ),
            if (dead) ...[
              const SizedBox(height: MphSpace.xs),
              _WarnLine(text: L.s('默认走向的端口现在没在运行：没命中规则的域名会连不上。')),
            ],
          ],
        ),
      ),
    );
  }
}

/// 网站规则表（编辑草稿 → 保存落盘；保存时去重）
class _SiteRulesCard extends StatefulWidget {
  const _SiteRulesCard({super.key, required this.state, this.fill = false});

  final AppState state;

  /// 仪表盘里撑满左列，规则多时在卡内滚动，不把整页拉长
  final bool fill;

  @override
  State<_SiteRulesCard> createState() => _SiteRulesCardState();
}

class _SiteRulesCardState extends State<_SiteRulesCard> {
  late List<RouteRule> _rules = widget.state.store.routeRules
      .map(
        (rule) => RouteRule(
          domain: rule.domain,
          instanceId: rule.instanceId,
          match: rule.match,
          enabled: rule.enabled,
        ),
      )
      .toList();
  String _query = '';
  bool _dirty = false;
  bool _saving = false;
  // dup rows found by the last _conflicts() run (text compare would break after switching language)
  final Set<int> _dupIdx = <int>{};
  AppState get state => widget.state;

  void _touch() => setState(() => _dirty = true);

  List<int> get _visible {
    final result = <int>[];
    for (var i = 0; i < _rules.length; i++) {
      final rule = _rules[i];
      if (_query.isEmpty) {
        result.add(i);
        continue;
      }
      final target =
          state.store.find(rule.instanceId)?.name.toLowerCase() ?? '';
      if (rule.domain.toLowerCase().contains(_query) ||
          target.contains(_query)) {
        result.add(i);
      }
    }
    return result;
  }

  /// 冲突检测：完全重复 / 被上面的规则先命中（顺序即优先级）
  Map<int, String> _conflicts() {
    _dupIdx.clear();
    final result = <int, String>{};
    for (var i = 0; i < _rules.length; i++) {
      final rule = _rules[i];
      if (!rule.enabled) continue;
      final domain = _normalized(rule);
      if (domain.isEmpty) continue;
      for (var j = 0; j < i; j++) {
        final prev = _rules[j];
        if (!prev.enabled) continue;
        final prevDomain = _normalized(prev);
        if (prevDomain.isEmpty) continue;
        if (prev.match == rule.match && prevDomain == domain) {
          _dupIdx.add(i);
          result[i] = L.f('与第 {0} 条完全重复，保存后只留上面那条', [j + 1]);
          break;
        }
        final shadowed = switch (prev.match) {
          kMatchKeyword => domain.contains(prevDomain),
          kMatchExact => prevDomain == domain,
          _ => domain == prevDomain || domain.endsWith('.$prevDomain'),
        };
        if (shadowed) {
          result[i] = L.f('会先被第 {0} 条（{1}）命中', [j + 1, matchKindLabel(prev.match)]);
          break;
        }
      }
    }
    return result;
  }

  String _normalized(RouteRule rule) => rule.match == kMatchKeyword
      ? rule.domain.trim().toLowerCase()
      : normalizeRouteDomain(rule.domain);

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await state.saveRoutes(
        _rules,
        state.store.defaultRouteId,
        rejectFallback: state.pacRejectFallback,
      );
      if (!mounted) return;
      setState(() {
        _rules = state.store.routeRules
            .map(
              (rule) => RouteRule(
                domain: rule.domain,
                instanceId: rule.instanceId,
                match: rule.match,
                enabled: rule.enabled,
              ),
            )
            .toList();
        _dirty = false;
      });
      toast(context, L.f('已保存 {0} 条网站规则（重复项已合并）', [_rules.length]));
    } catch (err) {
      if (mounted) toast(context, err.toString(), error: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _move(int index, int delta) {
    final next = index + delta;
    if (next < 0 || next >= _rules.length) return;
    final rule = _rules.removeAt(index);
    _rules.insert(next, rule);
    _touch();
  }

  @override
  Widget build(BuildContext context) {
    final conflicts = _conflicts();
    final duplicates = _dupIdx.length;
    // 规则行先攒成一个列表：fill 时要塞进 Expanded 里自己滚
    final ruleRows = <Widget>[
      if (_rules.isEmpty)
        MphStateView(
          kind: MphStateKind.empty,
          compact: true,
          title: L.s('还没有规则'),
          message: L.s('加一条「youtube.com → 某个端口档案」，走这个 PAC 的浏览器就只把该站交给那个端口'),
        )
      else
        for (final i in _visible)
          _SiteRuleRow(
            // key 必须绑「对象身份」，不能绑 domain/instanceId：
            // 以前是 ValueKey('site-rule-${domain}-${instanceId}-$i')，
            // 用户在输入框里打一个字 → key 跟着变 → 这一行被当成新 widget 重建，
            // 新 State 的 controller 重新取初值、焦点丢失，于是「打一个字就断一次」。
            key: ObjectKey(_rules[i]),
            rule: _rules[i],
            index: i,
            total: _rules.length,
            state: state,
            conflict: conflicts[i] ?? '',
            dead: _rules[i].enabled && state.routeTargetDead(_rules[i]),
            onChanged: () => setState(() => _dirty = true),
            onMove: (delta) => _move(i, delta),
            onDelete: () {
              setState(() {
                _rules.removeAt(i);
                _dirty = true;
              });
            },
          ),
    ];
    return _Section(
      title: L.s('网站规则'),
      icon: Icons.alt_route_rounded,
      foldKey: 'routing.site',
      initiallyOpen: true,
      grow: widget.fill,
      trailing: _Tag(
        text: _dirty ? L.s('有未保存的改动') : L.f('{0} 条', [_rules.length]),
        color: _dirty ? kWarn : kIdle,
        icon: _dirty ? Icons.edit_note_rounded : Icons.list_alt_rounded,
      ),
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: MphSpace.sm,
          runSpacing: MphSpace.xs,
          children: [
            _GhostButton(
              label: L.t('添加', hant: '新增', en: 'Add'),
              icon: Icons.add_rounded,
              onTap: () {
                final instances = state.store.instances;
                setState(() {
                  _rules.add(
                    RouteRule(
                      domain: '',
                      instanceId: state.store.defaultRouteId.isNotEmpty
                          ? state.store.defaultRouteId
                          : (instances.isEmpty ? '' : instances.first.id),
                    ),
                  );
                  _dirty = true;
                });
              },
            ),
            _PrimaryButton(
              label: L.s('保存规则'),
              icon: Icons.save_rounded,
              dense: true,
              loading: _saving,
              enabled: _dirty && !_saving,
              onTap: _save,
            ),
            if (_rules.length > 4)
              SizedBox(
                width: 190,
                height: 32,
                child: MphSearchField(
                  hint: L.s('搜域名 / 目标端口'),
                  onChanged: (value) =>
                      setState(() => _query = value.trim().toLowerCase()),
                ),
              ),
          ],
        ),
        if (duplicates > 0)
          _WarnLine(text: L.f('有 {0} 条与上面的规则完全重复，保存后只保留第一条。', [duplicates])),
        // 死端口不能悄悄失效：PAC 里这些规则会被临时跳过，这里必须说清楚
        Builder(
          builder: (context) {
            final deadCount = state.store.routeRules
                .where((r) => r.enabled && state.routeTargetDead(r))
                .length;
            if (deadCount == 0) return const SizedBox.shrink();
            return _WarnLine(
              text:
                  L.s(L.f('有 {0} 条规则的目标端口没在运行：PAC 里已临时跳过，命中这些域名会走默认走向。启动对应端口后自动恢复，不用改规则。', [deadCount])),
            );
          },
        ),
        const SizedBox(height: MphSpace.s6),
        if (widget.fill)
          Expanded(
            child: Scrollbar(
              thickness: 6,
              radius: const Radius.circular(3),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: ruleRows,
                ),
              ),
            ),
          )
        else
          ...ruleRows,
        const SizedBox(height: 2),
        MphFold(
          storageKey: 'routing.siteHelp',
          title: L.s('匹配方式与优先级说明'),
          child: Text(
            L.s('后缀：youtube.com 同时命中 www.youtube.com 等子域；精确：只命中完全相同的域名；关键词：域名里含这个词就命中（如 goog）。顺序从上到下就是优先级，先命中先用；停用的规则不写进 PAC。保存时按「匹配方式 + 域名」去重。'),
            style: TextStyle(
              color: kTextFaint,
              fontSize: MphTextSize.micro,
              height: 1.6,
            ),
          ),
        ),
      ],
    );
  }
}

/// 一条网站规则：序号 + 域名 + 匹配方式 + 目标端口 + 启停 + 排序 + 删除
class _SiteRuleRow extends StatefulWidget {
  const _SiteRuleRow({
    super.key,
    required this.rule,
    required this.index,
    required this.total,
    required this.state,
    required this.conflict,
    required this.dead,
    required this.onChanged,
    required this.onMove,
    required this.onDelete,
  });

  final RouteRule rule;
  final int index;
  final int total;
  final AppState state;
  final String conflict;
  final bool dead;
  final VoidCallback onChanged;
  final void Function(int delta) onMove;
  final VoidCallback onDelete;

  @override
  State<_SiteRuleRow> createState() => _SiteRuleRowState();
}

class _SiteRuleRowState extends State<_SiteRuleRow> {
  late final TextEditingController _domain = TextEditingController(
    text: widget.rule.domain,
  );

  @override
  void dispose() {
    _domain.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rule = widget.rule;
    final instances = widget.state.store.instances;

    // 域名输入框在两种排布里都在，只是占的弹性不同
    final domainField = TextField(
      controller: _domain,
      onChanged: (value) {
        rule.domain = value;
        widget.onChanged();
      },
      style: TextStyle(
        color: rule.enabled ? kText : kTextDim,
        fontSize: MphTextSize.body,
      ),
      decoration: _decoration('').copyWith(
        isDense: true,
        hintText: rule.match == kMatchKeyword
            ? L.s('关键词，如 goog')
            : L.s('域名，如 youtube.com'),
        hintStyle: TextStyle(color: kTextFaint, fontSize: 12),
        contentPadding: EdgeInsets.symmetric(
          horizontal: MphSpace.s10,
          vertical: 9,
        ),
      ),
    );
    // 匹配方式：固定 84 宽，窄窗也不抢地方
    final matchSelect = MphSelect<String>(
      value: rule.match,
      dense: true,
      minWidth: 84,
      options: [
        MphOption(kMatchSuffix, L.s('后缀')),
        MphOption(kMatchExact, L.s('精确')),
        MphOption(kMatchKeyword, L.s('关键词')),
      ],
      onChanged: (value) {
        setState(() => rule.match = value);
        widget.onChanged();
      },
    );
    // 目标端口：给一个最小宽度，文字超长省略，绝不把行撑破
    final targetSelect = MphSelect<String>(
      value: rule.instanceId,
      dense: true,
      minWidth: 132,
      options: [
        MphOption('', L.s('直连')),
        for (final inst in instances)
          MphOption(
            inst.id,
            widget.state.runtimeOf(inst.id).running
                ? '${inst.name} · ${inst.port}'
                : L.f('{0} · {1}（未运行）', [inst.name, inst.port]),
          ),
      ],
      onChanged: (value) {
        setState(() => rule.instanceId = value);
        widget.onChanged();
      },
    );
    final toggle = MphSwitch(
      value: rule.enabled,
      tip: rule.enabled ? L.s('停用这条规则（保留但不生效）') : L.s('启用这条规则'),
      onChanged: (value) {
        setState(() => rule.enabled = value);
        widget.onChanged();
      },
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _IconAction(
          icon: Icons.arrow_upward_rounded,
          tip: L.s('上移（优先级更高）'),
          enabled: widget.index > 0,
          onTap: () => widget.onMove(-1),
        ),
        _IconAction(
          icon: Icons.arrow_downward_rounded,
          tip: L.s('下移'),
          enabled: widget.index < widget.total - 1,
          onTap: () => widget.onMove(1),
        ),
        _IconAction(
          icon: Icons.delete_outline_rounded,
          tip: L.s('删掉这条规则'),
          onTap: widget.onDelete,
        ),
      ],
    );
    final indexLabel = SizedBox(
      width: 18,
      child: MphNum.text(
        '${widget.index + 1}',
        size: MphTextSize.micro,
        color: kTextFaint,
      ),
    );

    // 一行放不下时（窄窗 / 侧栏展开 + 双列）就折成两行：不重叠、不横向溢出。
    // 列宽规则：序号 18 固定 / 域名弹性（最少 160）/ 匹配 84 / 目标最少 132 / 开关 34 / 操作 3×32。
    return Padding(
      padding: const EdgeInsets.only(bottom: MphSpace.s6),
      child: LayoutBuilder(
        builder: (context, box) {
          final oneLine = box.maxWidth >= 640;
          if (oneLine) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    indexLabel,
                    Expanded(flex: 5, child: domainField),
                    const SizedBox(width: MphSpace.s6),
                    SizedBox(width: 84, child: matchSelect),
                    const SizedBox(width: MphSpace.s6),
                    Expanded(flex: 4, child: targetSelect),
                    const SizedBox(width: 2),
                    toggle,
                    actions,
                  ],
                ),
                if (widget.conflict.isNotEmpty)
                  _WarnLine(text: widget.conflict),
                if (widget.dead) _WarnLine(text: L.s('这条规则指向的端口没在运行，命中后会连不上。')),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  indexLabel,
                  Expanded(child: domainField),
                  const SizedBox(width: MphSpace.s6),
                  SizedBox(width: 84, child: matchSelect),
                ],
              ),
              const SizedBox(height: MphSpace.s6),
              Row(
                children: [
                  const SizedBox(width: 18),
                  Expanded(child: targetSelect),
                  const SizedBox(width: 2),
                  toggle,
                  actions,
                ],
              ),
              if (widget.conflict.isNotEmpty) _WarnLine(text: widget.conflict),
              if (widget.dead) _WarnLine(text: L.s('这条规则指向的端口没在运行，命中后会连不上。')),
            ],
          );
        },
      ),
    );
  }
}

/// 软件规则：进程名 → 端口档案（PAC 管不了进程，界面必须标明生效方式）
class _SoftwareRulesCard extends StatefulWidget {
  const _SoftwareRulesCard({super.key, required this.state, this.fill = false});

  final AppState state;

  /// 仪表盘里撑满右列，规则多时卡内滚动
  final bool fill;

  @override
  State<_SoftwareRulesCard> createState() => _SoftwareRulesCardState();
}

class _SoftwareRulesCardState extends State<_SoftwareRulesCard> {
  late List<SoftwareRule> _rules = widget.state.store.softwareRules
      .map(
        (rule) => SoftwareRule(
          process: rule.process,
          instanceId: rule.instanceId,
          enabled: rule.enabled,
        ),
      )
      .toList();
  bool _dirty = false;
  bool _saving = false;

  AppState get state => widget.state;

  /// 从运行中的进程里挑（用户原话：进程名不该手填）
  Future<void> _pickForNew() async {
    final instances = state.store.instances;
    final picked = await showProcessPicker(context);
    if (!mounted || picked == null || picked.isEmpty) return;
    // 目标端口沿用当前选择：没规则就跟第一条档案，有规则就跟最后一条
    final fallback = _rules.isNotEmpty
        ? _rules.last.instanceId
        : (instances.isEmpty ? '' : instances.first.id);
    setState(() {
      for (final name in picked) {
        _rules.add(SoftwareRule(process: name, instanceId: fallback));
      }
      _dirty = true;
    });
    toast(context, L.f('已加入 {0} 条软件规则，记得点「保存」', [picked.length]));
  }

  /// 某一行换进程：第一个填进这一行，其余的按同一个目标端口追加
  Future<void> _pickForRow(int index) async {
    final current = _rules[index];
    final picked = await showProcessPicker(
      context,
      initial: [current.process],
    );
    if (!mounted || picked == null || picked.isEmpty) return;
    final port = current.instanceId;
    setState(() {
      current.process = picked.first;
      for (final name in picked.skip(1)) {
        _rules.add(SoftwareRule(process: name, instanceId: port));
      }
      _dirty = true;
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await state.saveSoftwareRules(_rules);
      if (!mounted) return;
      setState(() {
        _rules = state.store.softwareRules
            .map(
              (rule) => SoftwareRule(
                process: rule.process,
                instanceId: rule.instanceId,
                enabled: rule.enabled,
              ),
            )
            .toList();
        _dirty = false;
      });
      toast(context, L.f('已保存 {0} 条软件规则', [_rules.length]));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final instances = state.store.instances;
    final rows = <Widget>[
      if (_rules.isEmpty)
        MphStateView(
          kind: MphStateKind.empty,
          compact: true,
          title: L.s('还没有软件规则'),
          message:
              L.s('点「选择进程」从正在运行的应用里挑（Chrome、Muse、Steam…），不用手抄 exe 名；选中后自动生成 PROCESS-NAME 规则'),
        )
      else
        for (var i = 0; i < _rules.length; i++) _softwareRow(i, instances),
    ];
    return _Section(
      title: L.s('软件规则'),
      icon: Icons.apps_rounded,
      foldKey: 'routing.software',
      initiallyOpen: true,
      grow: widget.fill && _rules.isNotEmpty,
      trailing: _Tag(
        text: _dirty ? L.s('有未保存的改动') : L.f('{0} 条', [_rules.length]),
        color: _dirty ? kWarn : kIdle,
        icon: _dirty ? Icons.edit_note_rounded : Icons.apps_rounded,
      ),
      children: [
        _WarnLine(
          text:
              L.s('PAC 只看得到域名、看不到进程：软件规则不会由 PAC 生效。要让 PROCESS-NAME 真正按进程分流，得开 TUN 让该进程流量先进内核；不开 TUN 时，唯一办法是在这个软件自己的代理设置里填它的目标端口。'),
        ),
        const SizedBox(height: MphSpace.s6),
        Wrap(
          spacing: MphSpace.sm,
          runSpacing: MphSpace.xs,
          children: [
            _PrimaryButton(
              label: L.s('选择进程'),
              icon: Icons.apps_rounded,
              dense: true,
              tooltip: L.s('列出正在运行的进程，按应用分组多选'),
              onTap: _pickForNew,
            ),
            _GhostButton(
              label: L.t('添加', hant: '新增', en: 'Add'),
              icon: Icons.add_rounded,
              tooltip: L.s('手动加一行，进程名自己填'),
              onTap: () {
                setState(() {
                  _rules.add(
                    SoftwareRule(
                      process: '',
                      instanceId: instances.isEmpty ? '' : instances.first.id,
                    ),
                  );
                  _dirty = true;
                });
              },
            ),
            _GhostButton(
              label: L.s('保存'),
              icon: Icons.save_rounded,
              loading: _saving,
              enabled: _dirty && !_saving,
              onTap: _save,
            ),
          ],
        ),
        const SizedBox(height: MphSpace.s6),
        if (widget.fill && _rules.isNotEmpty)
          Expanded(
            child: Scrollbar(
              thickness: 6,
              radius: const Radius.circular(3),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: rows,
                ),
              ),
            ),
          )
        else
          ...rows,
        const SizedBox(height: 2),
        MphFold(
          storageKey: 'routing.softwareHelp',
          title: L.s('为什么软件规则不经过 PAC'),
          child: Text(
            L.s('PAC 是浏览器/系统按域名来问「这个域名走哪个代理」，协议里没有进程信息。要按进程分流只有两条路：① 每个软件自己填端口（本页给的就是这个指引）；② 进程流量先进内核（TUN 模式）再用 PROCESS-NAME 匹配——当前版本没有开 TUN，所以 PROCESS-NAME 只在目标端口的内核配置里预置，等你自己把该进程的流量导进来才生效。'),
            style: TextStyle(
              color: kTextFaint,
              fontSize: MphTextSize.micro,
              height: 1.7,
            ),
          ),
        ),
      ],
    );
  }

  Widget _softwareRow(int index, List<Instance> instances) {
    final rule = _rules[index];
    final inst = state.store.find(rule.instanceId);
    final effect = inst == null
        ? L.s('目标端口档案不存在')
        : rule.enabled
        ? L.f('在软件里把代理填 127.0.0.1:{0}（PAC 不生效；TUN 下可用 PROCESS-NAME）', [inst.port])
        : L.s('已停用');
    return Padding(
      padding: const EdgeInsets.only(bottom: MphSpace.s6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                flex: 4,
                child: _LabeledField(
                  initial: rule.process,
                  external: rule.process,
                  hint: L.s('如 chrome.exe'),
                  onChanged: (value) {
                    rule.process = value;
                    setState(() => _dirty = true);
                  },
                ),
              ),
              _IconAction(
                icon: Icons.apps_rounded,
                tip: L.s('从运行中的进程里选（不用手抄 exe 名）'),
                onTap: () => _pickForRow(index),
              ),
              const SizedBox(width: MphSpace.s6),
              Expanded(
                flex: 3,
                child: MphSelect<String>(
                  value: rule.instanceId,
                  dense: true,
                  options: [
                    for (final item in instances)
                      MphOption(item.id, '${item.name} · ${item.port}'),
                  ],
                  onChanged: (value) {
                    setState(() {
                      rule.instanceId = value;
                      _dirty = true;
                    });
                  },
                ),
              ),
              const SizedBox(width: 2),
              MphSwitch(
                value: rule.enabled,
                tip: rule.enabled ? L.s('停用这条规则') : L.s('启用这条规则'),
                onChanged: (value) {
                  setState(() {
                    rule.enabled = value;
                    _dirty = true;
                  });
                },
              ),
              _IconAction(
                icon: Icons.delete_outline_rounded,
                tip: L.s('删掉这条软件规则'),
                onTap: () {
                  setState(() {
                    _rules.removeAt(index);
                    _dirty = true;
                  });
                },
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 2, top: 2),
            child: Text(
              effect,
              style: TextStyle(
                color: kTextFaint,
                fontSize: MphTextSize.micro,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 规则模拟：域名/进程名 → 命中哪条、走哪个端口、当前节点
class _RuleSimulator extends StatefulWidget {
  const _RuleSimulator({required this.state});

  final AppState state;

  @override
  State<_RuleSimulator> createState() => _RuleSimulatorState();
}

class _RuleSimulatorState extends State<_RuleSimulator> {
  final TextEditingController _ctl = TextEditingController();
  RouteSimulation? _result;

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  void _run() {
    setState(() => _result = widget.state.simulateRoute(_ctl.text));
  }

  @override
  Widget build(BuildContext context) {
    return _Section(
      title: L.s('规则模拟'),
      icon: Icons.play_circle_outline_rounded,
      foldKey: 'routing.sim',
      initiallyOpen: true,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _ctl,
                onSubmitted: (_) => _run(),
                style: TextStyle(color: kText, fontSize: MphTextSize.body),
                decoration: _decoration('').copyWith(
                  hintText: 'youtube.com / chrome.exe',
                  hintStyle: TextStyle(color: kTextFaint, fontSize: 12),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: MphSpace.s10,
                    vertical: 10,
                  ),
                ),
              ),
            ),
            const SizedBox(width: MphSpace.s6),
            _GhostButton(
              label: L.s('模拟'),
              icon: Icons.play_arrow_rounded,
              onTap: _run,
            ),
          ],
        ),
        if (_result != null) ...[
          const SizedBox(height: MphSpace.s6),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(MphSpace.s10),
            decoration: BoxDecoration(
              color: kPanelSoft,
              borderRadius: BorderRadius.circular(MphRadius.md),
              border: Border.all(color: kLine),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _result!.title,
                  style: TextStyle(
                    color: kText,
                    fontSize: MphTextSize.body,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _result!.detail,
                  style: TextStyle(
                    color: kTextDim,
                    fontSize: MphTextSize.micro,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

/// 设置页里的「地区池」：健康检查间隔 / 延迟阈值 / 切换冷却 / 订阅优先级
class _PoolSettings extends StatefulWidget {
  const _PoolSettings({
    required this.state,
    required this.intervalCtl,
    required this.thresholdCtl,
    required this.cooldownCtl,
  });

  final AppState state;

  /// 三个数字的输入框由设置页统一持有：这样页面右上角「保存设置」也能一起存，
  /// 卡片自己 new 的话，改完数字只点页面的保存、切页回来就退回默认值了。
  final TextEditingController intervalCtl;
  final TextEditingController thresholdCtl;
  final TextEditingController cooldownCtl;

  @override
  State<_PoolSettings> createState() => _PoolSettingsState();
}

class _PoolSettingsState extends State<_PoolSettings> {
  bool _busy = false;

  AppState get state => widget.state;

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      await state.savePoolSettings(
        interval: int.tryParse(widget.intervalCtl.text.trim()),
        threshold: int.tryParse(widget.thresholdCtl.text.trim()),
        cooldown: int.tryParse(widget.cooldownCtl.text.trim()),
        order: state.store.poolOrder,
      );
      // 回写 clamp 后的真实值，输入框不会停在越界数字上
      widget.intervalCtl.text = '${state.store.poolInterval}';
      widget.thresholdCtl.text = '${state.store.poolThreshold}';
      widget.cooldownCtl.text = '${state.store.poolCooldown}';
      if (mounted) toast(context, L.s('地区池设置已保存'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _moveProfile(int index, int delta) {
    final order = <String>[
      for (final profile in state.store.profiles) profile.id,
    ];
    // 现有顺序：store.poolOrder 里有的先用它的顺序
    final current = <String>[
      ...state.store.poolOrder.where((id) => order.contains(id)),
      ...order.where((id) => !state.store.poolOrder.contains(id)),
    ];
    final next = index + delta;
    if (next < 0 || next >= current.length) return;
    final id = current.removeAt(index);
    current.insert(next, id);
    state.savePoolSettings(order: current);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final order = <String>[
      ...state.store.poolOrder.where(
        (id) => state.store.profiles.any((p) => p.id == id),
      ),
      ...state.store.profiles
          .map((profile) => profile.id)
          .where((id) => !state.store.poolOrder.contains(id)),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MphRow(
          children: [
            Expanded(
              child: _Field(
                controller: widget.intervalCtl,
                label: L.s('健康检查（秒）'),
                hint: '60',
                keyboardType: TextInputType.number,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Field(
                controller: widget.thresholdCtl,
                label: L.s('延迟阈值（毫秒）'),
                hint: '800',
                keyboardType: TextInputType.number,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _Field(
                controller: widget.cooldownCtl,
                label: L.s('切换冷却（秒）'),
                hint: '60',
                keyboardType: TextInputType.number,
              ),
            ),
          ],
        ),
        Wrap(
          spacing: MphSpace.sm,
          runSpacing: MphSpace.xs,
          children: [
            _GhostButton(
              label: L.s('保存并重建池'),
              icon: Icons.refresh_rounded,
              enabled: !_busy,
              loading: _busy,
              onTap: _save,
            ),
            _GhostButton(
              label: L.s('立即重建'),
              icon: Icons.hub_rounded,
              onTap: () async {
                await state.refreshPool();
                if (context.mounted) {
                  toast(context, L.f('节点池已重建：{0} 个节点', [state.pool.nodes.length]));
                }
              },
            ),
          ],
        ),
        const SizedBox(height: MphSpace.s6),
        MphRow(
          children: [
            Text(
              L.s('订阅优先级（重复节点保留靠前的订阅）'),
              style: TextStyle(color: kTextDim, fontSize: MphTextSize.micro),
            ),
            const Spacer(),
            Text(
              L.f('共 {0} 条 · 列表内滚动', [order.length]),
              style: TextStyle(color: kTextFaint, fontSize: MphTextSize.micro),
            ),
          ],
        ),
        const SizedBox(height: 2),
        // 地区池卡不再被 9 条订阅优先级一路撑高：列表封顶 4 行高，超出的在里面滚
        ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 176),
          child: Scrollbar(
            thickness: 5,
            radius: const Radius.circular(3),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < order.length; i++)
                    Builder(
                      builder: (context) {
                        final profile = state.store.profiles.firstWhere(
                          (p) => p.id == order[i],
                        );
                        final info = state.pool.sources
                            .where((s) => s.profileId == profile.id)
                            .toList();
                        final nodes = info.isEmpty ? 0 : info.first.nodes;
                        final dups = info.isEmpty ? 0 : info.first.duplicates;
                        final error = info.isEmpty ? '' : info.first.error;
                        return MphListRow(
                          dense: true,
                          leadingGap: true,
                          title: '${i + 1}. ${profile.name}',
                          subtitle: error.isNotEmpty
                              ? error
                              : L.f('{0} 个节点{1}', [nodes, dups > 0 ? ' · ' + L.s('去重丢') + ' $dups' : '']),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _IconAction(
                                icon: Icons.arrow_upward_rounded,
                                tip: L.s('提高优先级'),
                                enabled: i > 0,
                                onTap: () => _moveProfile(i, -1),
                              ),
                              _IconAction(
                                icon: Icons.arrow_downward_rounded,
                                tip: L.s('降低优先级'),
                                enabled: i < order.length - 1,
                                onTap: () => _moveProfile(i, 1),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
        if (state.pool.errors.isNotEmpty) ...[
          const SizedBox(height: MphSpace.xs),
          // 每条订阅的原因已经写在它自己那一行的副标题里了，这里只留一句汇总，
          // 不再把同样的话再红着重复一遍（用户投诉的「红字错误重复两行」）。
          _WarnLine(
            text: L.f('{0} 条订阅现在没有可用节点，原因见各自那一行', [
              state.pool.errors.length,
            ]),
          ),
        ],
      ],
    );
  }
}

/// 简单输入框（带 label 的那套 _Field 要 controller，这里给草稿行用）
class _LabeledField extends StatefulWidget {
  const _LabeledField({
    required this.initial,
    required this.onChanged,
    this.hint,
    this.external,
  });

  final String initial;
  final ValueChanged<String> onChanged;
  final String? hint;

  /// 外部写入的值（进程选择器选完回填）：跟上次不同就覆盖输入框。
  /// 用户自己打字时这个值跟着一起变、和输入框内容相同，所以不会打断光标。
  final String? external;

  @override
  State<_LabeledField> createState() => _LabeledFieldState();
}

class _LabeledFieldState extends State<_LabeledField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void didUpdateWidget(covariant _LabeledField oldWidget) {
    super.didUpdateWidget(oldWidget);
    final text = widget.external;
    if (text == null) return;
    if (text == oldWidget.external || text == _controller.text) return;
    _controller.text = text;
    _controller.selection = TextSelection.collapsed(offset: text.length);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 不能走 _decoration('')：labelText 传空串时 InputDecorator 认为「有浮标」，
    // 空输入框的 hintText 就永远不显示，用户看到的是一个没有任何提示的空白框。
    return TextField(
      controller: _controller,
      onChanged: widget.onChanged,
      style: TextStyle(color: kText, fontSize: MphTextSize.body),
      decoration: InputDecoration(
        isDense: true,
        hintText: widget.hint,
        hintStyle: TextStyle(color: kTextFaint, fontSize: 12),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: MphSpace.s10,
          vertical: 9,
        ),
      ),
    );
  }
}




/// 「PAC 当前生效」只读预览（用户 2026-12-27 要求「PAC 命中可查」，
/// 同时把规则页左列下半部的空白换成真实数据，而不是一张撑空的卡）：
/// 列出此刻 PAC 正文里真的会返回的 域名 → 端口，以及兜底指向哪一个端口。
/// 全部字段来自 state.livePacRoutes / pacFallbackPort，不另算一套。
class _PacPreviewCard extends StatelessWidget {
  const _PacPreviewCard({required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    final routes = state.livePacRoutes;
    final fallback = state.pacFallbackPort;
    String nameOf(int port) {
      for (final inst in state.store.instances) {
        if (inst.port == port) {
          return state.runtimeOf(inst.id).running ? inst.name : L.f('{0}（已停）', [inst.name]);
        }
      }
      if (port == state.store.singlePort) return L.s('单端口');
      return '';
    }

    final rows = <Widget>[
      for (final route in routes)
        MphListRow(
          key: ValueKey('pac:${route.match}|${route.domain}'),
          title: route.domain,
          subtitle: L.f('{0} · 127.0.0.1:{1}{2}', [
            matchKindLabel(route.match),
            '${route.port}',
            nameOf(route.port).isEmpty ? '' : ' · ${nameOf(route.port)}',
          ]),
          icon: Icons.alt_route_rounded,
          dense: true,
          trailing: _Tag(
            text: '127.0.0.1:${route.port}',
            color: kGreen,
            icon: Icons.check_circle_outline_rounded,
          ),
        ),
    ];

    return _Section(
      title: L.s('PAC 当前生效'),
      icon: Icons.verified_rounded,
      count: L.f('{0} 条域名规则', ['${routes.length}']),
      grow: routes.isNotEmpty,
      children: [
        if (routes.isEmpty)
          MphEmptyRow(
            icon: Icons.rule_rounded,
            title: L.s('还没有生效的域名规则'),
            message: L.s('没有命中的域名按下面「兜底」走；端口全停时一律拒绝，不会直连'),
          )
        else
          Expanded(
            child: Scrollbar(
              thickness: 6,
              radius: const Radius.circular(3),
              child: ListView(
                padding: EdgeInsets.zero,
                children: rows,
              ),
            ),
          ),
        const SizedBox(height: MphSpace.s6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: MphSpace.md,
            vertical: MphSpace.sm,
          ),
          decoration: BoxDecoration(
            color: kPanelSoft,
            borderRadius: BorderRadius.circular(MphRadius.md),
            border: Border.all(color: kLine),
          ),
          child: Row(
            children: [
              Icon(Icons.call_split_rounded, size: MphIcon.xs, color: kTextDim),
              const SizedBox(width: MphSpace.s6),
              Text(
                L.s('兜底'),
                style: TextStyle(color: kTextDim, fontSize: MphTextSize.micro),
              ),
              const SizedBox(width: MphSpace.sm),
              Expanded(
                child: Text(
                  fallback == null
                      ? L.s('拒绝连接（没有在跑的端口，绝不直连）')
                      : L.f('全部其余流量 → 127.0.0.1:{0}{1}', [
                          '$fallback',
                          nameOf(fallback).isEmpty ? '' : ' · ${nameOf(fallback)}',
                        ]),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fallback == null ? kRed : kText,
                    fontSize: MphTextSize.caption,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
