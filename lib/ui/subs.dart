part of '../ui.dart';

class _SubsPage extends StatefulWidget {
  const _SubsPage({required this.state});

  final AppState state;

  @override
  State<_SubsPage> createState() => _SubsPageState();
}

class _SubsPageState extends State<_SubsPage> {
  String _busy = '';
  String _error = '';
  String _query = '';

  AppState get state => widget.state;

  Future<void> _add() async {
    final profile = await showDialog<SubProfile>(
      context: context,
      builder: (ctx) => _AddSubDialog(state: state),
    );
    if (profile != null && mounted) setState(() => _error = '');
  }

  /// 删除后的提示：点明哪些端口还绑着这个地址（绑定不会被静默改掉，
  /// 免得端口在用户不知情时换了出口），也点明重启后不会再回来。
  String _deletedNote(SubProfile item) {
    final bound = state.store.instances
        .where((inst) => inst.subscription == item.source)
        .map((inst) => inst.name)
        .toList();
    if (bound.isEmpty) return L.f('已删除「{0}」，重启后不会再出现', [item.name]);
    return L.f('已删除「{0}」，重启后不会再出现；{1} 仍绑着这个地址，要换订阅去端口档案', [
      item.name,
      bound.join('、'),
    ]);
  }

  /// 编辑订阅：改名字 / 换地址（id 不变，端口绑定不丢）
  Future<void> _edit(SubProfile item) async {
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => _EditSubDialog(state: state, item: item),
    );
    if (saved != null && mounted) {
      setState(() => _error = '');
      toast(context, L.f('「{0}」已保存', [saved]));
    }
  }

  Future<void> _run(
    String id,
    Future<void> Function() action,
    String okText,
  ) async {
    setState(() {
      _busy = id;
      _error = '';
    });
    try {
      await action();
      if (mounted) toast(context, okText);
    } catch (err) {
      final message = friendlyError(err);
      if (mounted) {
        setState(() => _error = message);
        toast(context, message, error: true);
      }
    } finally {
      if (mounted) setState(() => _busy = '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = state.profiles;
    final query = _query.trim().toLowerCase();
    final items = query.isEmpty
        ? all
        : all
              .where(
                (item) =>
                    item.name.toLowerCase().contains(query) ||
                    item.short.toLowerCase().contains(query),
              )
              .toList();

    // 宽屏撑满：列表在卡区内部滚动，页面外层不被内容拉长、下面不留大片空白
    final wide = mphContentWidth(context) >= 950;
    final listBody = all.isEmpty
        ? MphStateView(
            kind: MphStateKind.empty,
            title: L.s('还没有订阅'),
            message: L.s('粘贴订阅链接或本地 YAML 路径'),
            actionLabel: L.s('添加订阅'),
            onAction: _add,
          )
        : (items.isEmpty
              ? MphStateView(
                  kind: MphStateKind.empty,
                  compact: true,
                  title: L.f('没有匹配「{0}」的订阅', [_query]),
                  message: L.s('换个关键词，或清空搜索框看全部'),
                  actionLabel: L.s('清空搜索'),
                  onAction: () => setState(() => _query = ''),
                )
              : MphGrid(
                  // 宽屏不再卡死 3 列把卡片拉成超宽：列数随内容区宽度增加，
                  // 每张卡保持在 ~340–420 宽（用户 2027-01-02 超宽屏实测）。
                  maxColumns: 8,
                  equalHeight: true,
                  children: [
                    for (final item in items)
                      MphContextArea(
                        key: ValueKey('menu:${item.id}'),
                        actions: [
                          MphMenuAction(
                            L.s('更新'),
                            Icons.refresh_rounded,
                            () => _run(
                              item.id,
                              () => state.refreshProfile(item.id),
                              L.f('「{0}」已更新', [item.name]),
                            ),
                          ),
                          MphMenuAction(
                            L.s('单口使用'),
                            Icons.bolt_rounded,
                            () => _run(
                              item.id,
                              () => state.switchSingleSubscription(item.source),
                              L.f('单端口模式已切到「{0}」', [item.name]),
                            ),
                          ),
                          MphMenuAction(
                            L.s('编辑'),
                            Icons.edit_outlined,
                            () => _edit(item),
                          ),
                          MphMenuAction(
                            L.s('删除'),
                            Icons.delete_outline_rounded,
                            () => _run(
                              item.id,
                              () => state.removeProfile(item.id),
                              _deletedNote(item),
                            ),
                            danger: true,
                          ),
                        ],
                        child: _SubCard(
                          key: ValueKey(item.id),
                          state: state,
                          item: item,
                          busy: _busy == item.id,
                          usingSingle:
                              state.store.singleSubscription == item.source,
                          usedByInstances: state.store.instances
                              .where((inst) => inst.subscription == item.source)
                              .map((inst) => inst.name)
                              .toList(),
                          onRefresh: () => _run(
                            item.id,
                            () => state.refreshProfile(item.id),
                            L.f('「{0}」已更新', [item.name]),
                          ),
                          onUseSingle: () => _run(
                            item.id,
                            () => state.switchSingleSubscription(item.source),
                            L.f('单端口模式已切到「{0}」', [item.name]),
                          ),
                          onRemove: () => _run(
                            item.id,
                            () => state.removeProfile(item.id),
                            _deletedNote(item),
                          ),
                          onEdit: () => _edit(item),
                        ),
                      ),
                  ],
                ));

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_error.isNotEmpty) ...[
          _InlineError(text: _error),
          const SizedBox(height: MphSpace.md),
        ],
        if (wide)
          Expanded(
            child: Scrollbar(
              thickness: 6,
              radius: const Radius.circular(3),
              child: MphWheelScroll(
                step: 40,
                // 右侧留滚动条空槽：不压卡片右边
                child: Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: listBody,
                ),
              ),
            ),
          )
        else
          listBody,
        const SizedBox(height: MphSpace.s6),
      ],
    );

    return MphPage(
      fill: wide,
      fillBody: wide ? body : null,
      header: MphPageHead(
        title: L.t('订阅', hant: '訂閱', en: 'Subscriptions'),
        tag: _Tag(
          text: L.f('{0} 条', [all.length]),
          color: kIdle,
          icon: Icons.inbox_rounded,
        ),
        search: MphSearchField(
          hint: L.s('搜订阅名或域名'),
          onChanged: (value) => setState(() => _query = value),
        ),
        actions: [
          _PrimaryButton(
            label: L.t('添加', hant: '新增', en: 'Add'),
            icon: Icons.add_rounded,
            tooltip: null,
            onTap: _add,
          ),
        ],
      ),
      children: wide ? const [] : [body],
    );
  }
}

class _SubCard extends StatefulWidget {
  const _SubCard({
    super.key,
    required this.state,
    required this.item,
    required this.busy,
    required this.usingSingle,
    required this.usedByInstances,
    required this.onRefresh,
    required this.onUseSingle,
    required this.onRemove,
    required this.onEdit,
  });

  final SubProfile item;
  final AppState state;
  final bool busy;
  final bool usingSingle;
  final List<String> usedByInstances;
  final Future<void> Function() onRefresh;
  final Future<void> Function() onUseSingle;
  final Future<void> Function() onRemove;
  final Future<void> Function() onEdit;

  @override
  State<_SubCard> createState() => _SubCardState();
}

class _SubCardState extends State<_SubCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final busy = widget.busy;
    final usingSingle = widget.usingSingle;
    final usedByInstances = widget.usedByInstances;
    final onRefresh = widget.onRefresh;
    final onUseSingle = widget.onUseSingle;
    final onRemove = widget.onRemove;
    final onEdit = widget.onEdit;
    // 「上次更新 Xs 前」用 MphLive 包起来：tick 每秒推进一次，\n    // 否则页面只在其他状态变化时才重建，计时会停住然后一下跳好几秒。\n
    // 节点池那边为什么用不上这条订阅（没本地副本 / 去重后 0 节点 / 解析失败）：
    // 更新失败时不能用「旧文件还在」糊过去，必须在卡片上写明原因。
    final poolError = widget.state.pool.sources
        .where((s) => s.profileId == item.id && s.error.isNotEmpty)
        .map((s) => s.error)
        .firstOrNull;
    final rawReason = item.lastError.isNotEmpty
        ? item.lastError
        : (poolError ?? '');
    // 原因走 l10n：库里的已知文案在英文/繁中界面能翻出来，未知的照原样显示
    final reason = rawReason.isEmpty ? '' : L.err(L.s(rawReason));
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Card(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(MphRadius.card),
          side: BorderSide(
            color: usingSingle ? kGreen.withValues(alpha: 0.45) : kLine,
            width: usingSingle ? MphStroke.focus : MphStroke.hair,
          ),
        ),
        child: Padding(
          padding: MphInset.card,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 60,
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: kPanelSoft,
                        borderRadius: BorderRadius.circular(MphRadius.lg),
                      ),
                      child: Icon(
                        item.isRemote
                            ? Icons.cloud_download_rounded
                            : Icons.description_rounded,
                        size: MphIcon.md,
                        color: kAccent,
                      ),
                    ),
                    const SizedBox(width: MphSpace.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: MphSpace.xs),
                          Wrap(
                            spacing: MphSpace.s6,
                            runSpacing: MphSpace.xs,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (usingSingle)
                                _Tag(
                                  text: L.s('单口使用中'),
                                  color: kGreen,
                                  icon: Icons.bolt_rounded,
                                ),
                              if (usedByInstances.isNotEmpty)
                                _Tag(
                                  text: L.f('{0} 个实例', [
                                    usedByInstances.length,
                                  ]),
                                  color: kAccent,
                                  icon: Icons.dns_outlined,
                                ),
                              Text(
                                item.short,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: kTextFaint,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    // 删除只在鼠标扫到这张卡时才出现，平时不跟卡片标题抢视线，
                    // 也不会和整卡悬停反馈叠在一起闪
                    AnimatedOpacity(
                      duration: MphMotion.hover,
                      opacity: _hovered ? 1 : 0,
                      child: IgnorePointer(
                        ignoring: !_hovered,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _IconAction(
                              icon: Icons.edit_outlined,
                              tip: L.s('编辑'),
                              enabled: !busy,
                              onTap: onEdit,
                            ),
                            const SizedBox(width: MphSpace.xs),
                            _IconAction(
                              icon: Icons.delete_outline_rounded,
                              tip: L.s('删除'),
                              enabled: !busy,
                              onTap: onRemove,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (busy) ...[
                const SizedBox(height: MphSpace.md),
                MphBusyBar(label: L.s('正在下载订阅…')),
              ],
              // 订阅健康：剩余流量 / 到期天数 / 自动更新；失败过的订阅标红但节点照旧可用
              // 这一槽固定占位（有没有内容都占同高）：同行卡片才能底边对齐、不参差。
              const SizedBox(height: MphSpace.s6),
              SizedBox(
                height: 24,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Wrap(
                    spacing: MphSpace.sm,
                    runSpacing: MphSpace.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (item.totalBytes > 0)
                        _Tag(
                          text: L.f('剩余 {0} / {1}', [
                            fmtBytes(item.leftBytes),
                            fmtBytes(item.totalBytes),
                          ]),
                          color: item.leftBytes < 1024 * 1024 * 1024
                              ? kRed
                              : kIdle,
                          icon: Icons.data_usage_rounded,
                        ),
                      if (item.daysLeft != null)
                        _Tag(
                          text: item.daysLeft! <= 0
                              ? L.s('已到期')
                              : L.f('还剩 {0} 天', [item.daysLeft]),
                          color: item.daysLeft! <= 3 ? kRed : kIdle,
                          icon: Icons.event_rounded,
                        ),
                    ],
                  ),
                ),
              ),
              // 失败原因单独占一行、两行截断带省略号：塞进 Wrap 的 Tag 里会被卡宽直接切字，
              // 用户看不到「到底哪一步失败了」。完整原因走 tooltip。
              // 同样固定两行高：没原因的卡不会比有原因的卡矮一截。
              SizedBox(
                height: 30,
                child: reason.isEmpty
                    ? const SizedBox.shrink()
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.error_outline_rounded,
                            size: 13,
                            color: kRed,
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: Tooltip(
                              message: reason,
                              child: Text(
                                reason,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: kRed,
                                  fontSize: MphTextSize.micro,
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
              const Spacer(),
              const SizedBox(height: MphSpace.sm),
              Builder(
                builder: (context) {
                  final meta = Wrap(
                    spacing: MphSpace.md,
                    runSpacing: MphSpace.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ValueListenableBuilder<int>(
                        valueListenable: widget.state.clock,
                        builder: (context, _, _) => MphNum.text(
                          item.updatedAt == 0
                              ? L.s('还没更新过')
                              : L.f('上次更新 {0}', [fmtAgo(item.updatedAt)]),
                          size: 10,
                          weight: FontWeight.w400,
                          color: kTextFaint,
                        ),
                      ),
                      MphNum.text(
                        item.size > 0 ? fmtBytes(item.size) : '—',
                        size: 10,
                        weight: FontWeight.w400,
                        color: kTextFaint,
                      ),
                      _Tag(
                        text: item.isRemote ? L.s('远程订阅') : L.s('本地文件'),
                        color: kIdle,
                        icon: item.isRemote
                            ? Icons.cloud_outlined
                            : Icons.insert_drive_file_outlined,
                      ),
                    ],
                  );
                  final buttons = Wrap(
                    spacing: MphSpace.sm,
                    runSpacing: MphSpace.xs,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _GhostButton(
                        label: busy ? L.s('处理中…') : L.s('更新'),
                        icon: Icons.refresh_rounded,
                        loading: busy,
                        enabled: !busy,
                        onTap: onRefresh,
                      ),
                      _GhostButton(
                        label: usingSingle ? L.s('单口已用') : L.s('单口使用'),
                        icon: Icons.bolt_rounded,
                        enabled: !busy && !usingSingle,
                        onTap: onUseSingle,
                      ),
                    ],
                  );
                  // 自动更新间隔：单条订阅自己的设置，失败不影响已有节点。
                  // 单独占一行，所有卡片结构一致，按钮/文字才能横向对齐。
                  final autoUpdate = PopupMenuButton<int>(
                    tooltip: L.s('自动更新间隔'),
                    padding: EdgeInsets.zero,
                    position: PopupMenuPosition.under,
                    onSelected: (mins) =>
                        widget.state.setProfileAutoUpdate(item.id, mins),
                    itemBuilder: (context) => [
                      PopupMenuItem(value: 0, child: Text(L.s('自动更新：关'))),
                      PopupMenuItem(value: 60, child: Text(L.s('每 1 小时'))),
                      PopupMenuItem(value: 360, child: Text(L.s('每 6 小时'))),
                      PopupMenuItem(value: 1440, child: Text(L.s('每 24 小时'))),
                    ],
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.schedule_rounded, size: 12, color: kTextDim),
                        const SizedBox(width: 3),
                        Text(
                          item.autoUpdateMin <= 0
                              ? L.s('自动更新：关')
                              : L.f('每 {0} 分', [item.autoUpdateMin]),
                          style: TextStyle(color: kTextDim, fontSize: 11),
                        ),
                      ],
                    ),
                  );
                  // 统一上下排布：卡片宽度随网格变化，固定上下排才能让
                  // MphGrid.equalHeight 的 IntrinsicHeight 算出同行等高；
                  // 这里不能用 LayoutBuilder（不支持 intrinsic，会直接报错）。
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      meta,
                      const SizedBox(height: MphSpace.sm),
                      buttons,
                      const SizedBox(height: 6),
                      autoUpdate,
                    ],
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 单端口页面里的订阅选择器（内嵌在卡片里，紧凑版列表）
/// 自己的忙碌状态由自己管：点哪一行只有那一行转圈。
class _SubList extends StatefulWidget {
  const _SubList({
    required this.state,
    required this.current,
    required this.onPick,
    required this.onRemove,
    this.listMaxHeight = 204,
  });

  final AppState state;
  final String current;
  final Future<void> Function(String source) onPick;
  final Future<void> Function(String id) onRemove;

  /// 列表盒子的最大高度。宿主按自己那块可用高度算好传进来（始终是 40 的整数倍 - 2，
  /// 保证不切半行）；单端口右栏矮的时候自动收成 2/3/4 行，免得再叠一层外层滚动条。
  final double listMaxHeight;

  @override
  State<_SubList> createState() => _SubListState();
}

class _SubListState extends State<_SubList> {
  String _busyId = '';

  Future<void> _do(String id, Future<void> Function() action) async {
    if (_busyId.isNotEmpty) return;
    setState(() => _busyId = id);
    try {
      await action();
    } catch (err) {
      if (mounted) toast(context, friendlyError(err), error: true);
    } finally {
      if (mounted) setState(() => _busyId = '');
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.state.profiles;
    final current = widget.current;
    if (items.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: MphSpace.xl),
        decoration: BoxDecoration(
          color: kPanelSoft,
          borderRadius: BorderRadius.circular(MphRadius.lg),
          border: Border.all(color: kLine),
        ),
        child: Center(
          child: Text(
            L.s('还没有订阅，去「订阅」页添加'),
            style: TextStyle(color: kTextDim, fontSize: 11),
          ),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: kPanelSoft,
        borderRadius: BorderRadius.circular(MphRadius.lg),
        border: Border.all(color: kLine),
      ),
      // 订阅条数不固定（真机 7 条就把整页撑长）：固定同页最大高度，
      // 超出的在框内自己滚，选中行始终能滚到可见，页面高度不再跟着条数涨。
      child: ConstrainedBox(
        // 用户 2026-12-28 00:31：固定同页最大显示，且必须是**整行**显示，
        // 不能出现被切一半的行。每行固定 40（1px 上下留缝 → 38 内容），5 行 = 200。
        constraints: BoxConstraints(maxHeight: widget.listMaxHeight),
        child: Scrollbar(
          thickness: 6,
          radius: const Radius.circular(3),
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            children: [
              for (final item in items)
                Padding(
                  key: ValueKey('sub:${item.id}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: MphSpace.xs,
                    vertical: 1,
                  ),
                  child: SizedBox(
                    height: 38,
                    child: MphListRow(
                      title: subDisplay(item.name),
                      // 「使用中」写进副标题：不靠置灰/悬停，任何时候都能看出来
                      subtitle: item.source == current
                          ? L.f('单端口使用中 · {0}', [item.short])
                          : item.short,
                      icon: item.source == current
                          ? Icons.check_circle_rounded
                          : (item.isRemote
                                ? Icons.cloud_download_rounded
                                : Icons.description_rounded),
                      selected: item.source == current,
                      enabled: true,
                      busy: _busyId == item.id,
                      dense: true,
                      // 删除叉只在鼠标扫到这行时才出现，平时不跟标题抢视线
                      revealTrailing: true,
                      trailing: _IconAction(
                        icon: Icons.close_rounded,
                        tip: L.s('从订阅列表里删掉'),
                        enabled: _busyId.isEmpty,
                        onTap: () =>
                            _do(item.id, () => widget.onRemove(item.id)),
                      ),
                      onTap: () =>
                          _do(item.id, () => widget.onPick(item.source)),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 添加订阅对话框：名称 + 链接/本地路径
/// 编辑订阅：改名字 / 换地址。id 不变，所以端口绑定、各组选过的节点都还在。
/// 地址换了会当场按新地址重下一次（失败只标红，旧节点保留）。
class _EditSubDialog extends StatefulWidget {
  const _EditSubDialog({required this.state, required this.item});

  final AppState state;
  final SubProfile item;

  @override
  State<_EditSubDialog> createState() => _EditSubDialogState();
}

class _EditSubDialogState extends State<_EditSubDialog> {
  late final TextEditingController _name = TextEditingController(
    text: widget.item.name,
  );
  late final TextEditingController _source = TextEditingController(
    text: widget.item.source,
  );
  String _error = '';
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _source.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final src = _source.text.trim();
    if (src.isEmpty) {
      setState(() => _error = L.s('订阅地址不能为空'));
      return;
    }
    if (_name.text.trim().isEmpty) {
      setState(() => _error = L.s('订阅名不能为空'));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      await widget.state.updateProfile(
        widget.item.id,
        name: _name.text,
        source: src,
      );
      if (mounted) Navigator.pop(context, _name.text.trim());
    } catch (err) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = L.err(err is StateError ? err.message : err.toString());
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final changed = _source.text.trim() != widget.item.source;
    return AlertDialog(
      title: Text(L.s('编辑订阅')),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Field(controller: _name, label: L.s('名称'), hint: L.s('例如 机场A')),
            const SizedBox(height: MphSpace.md),
            _Field(
              controller: _source,
              label: L.s('订阅链接或本机 YAML 路径'),
              hint: 'https://… 或 E:\\subs\\a.yaml',
              error: _error.isEmpty ? null : _error,
              onChanged: (_) => setState(() {}),
            ),
            if (changed) ...[
              const SizedBox(height: MphSpace.sm),
              Text(
                L.s('换地址会重下；绑定的端口不受影响'),
                style: TextStyle(
                  color: kTextFaint,
                  fontSize: MphTextSize.micro,
                ),
              ),
            ],
            if (_busy) ...[
              const SizedBox(height: MphSpace.sm),
              MphBusyBar(label: L.s('正在保存并重新下载…')),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(L.s('取消')),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? L.s('保存中…') : L.s('保存')),
        ),
      ],
    );
  }
}

class _AddSubDialog extends StatefulWidget {
  const _AddSubDialog({required this.state});

  final AppState state;

  @override
  State<_AddSubDialog> createState() => _AddSubDialogState();
}

class _AddSubDialogState extends State<_AddSubDialog> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _source = TextEditingController();
  String _error = '';
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _source.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final src = _source.text.trim();
    if (src.isEmpty) {
      setState(() => _error = L.s('粘贴订阅链接或 YAML 路径'));
      return;
    }
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final profile = await widget.state.addProfile(_name.text, src);
      if (mounted) Navigator.pop(context, profile);
    } catch (err) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = L.err(err is StateError ? err.message : err.toString());
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(L.s('添加订阅')),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Field(
              controller: _name,
              label: L.s('名称（留空自动取域名/文件名）'),
              hint: L.s('例如 机场A'),
            ),
            const SizedBox(height: MphSpace.md),
            _Field(
              controller: _source,
              label: L.s('订阅链接或本机 YAML 路径'),
              hint: 'https://… 或 E:\\subs\\a.yaml',
              error: _error.isEmpty ? null : _error,
            ),
            if (_busy) MphBusyBar(label: L.s('正在添加并解析订阅…')),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(L.s('取消')),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? L.s('添加中…') : L.s('添加并使用')),
        ),
      ],
    );
  }
}
