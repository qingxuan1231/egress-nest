part of '../../ui.dart';

/// 一条连接的来源（多端口模式下要知道是哪一路）
typedef ConnEntry = ({String instanceId, ConnRow row});

/// 一条可筛选的连接表（域名 / 规则 / 链路 / 流量 / 时长），不自带滚动条，
/// 由外层决定高度：流量页嵌在卡片里，实例卡里开对话框也复用它。
class MphConnTable extends StatefulWidget {
  const MphConnTable({
    super.key,
    required this.rows,
    required this.onKill,
    this.onKillAll,
    this.height,
    this.autoRefresh = false,
    this.compact = false,
  });

  /// 取当前连接快照（每秒轮询由外层负责）
  final List<ConnEntry> Function() rows;
  final Future<void> Function(ConnEntry entry) onKill;
  final Future<void> Function()? onKillAll;
  final double? height;
  final bool autoRefresh;
  final bool compact;

  @override
  State<MphConnTable> createState() => _MphConnTableState();
}

class _MphConnTableState extends State<MphConnTable> {
  Timer? _timer;
  String _query = '';
  String _proto = L.s('全部');
  String _error = '';

  @override
  void initState() {
    super.initState();
    if (widget.autoRefresh) {
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  List<ConnEntry> get _visible {
    final all = widget.rows();
    final query = _query.trim().toLowerCase();
    return all
        .where((entry) {
          final row = entry.row;
          if (_proto != '全部' &&
              row.network.toLowerCase() != _proto.toLowerCase())
            return false;
          if (query.isEmpty) return true;
          return row.target.toLowerCase().contains(query) ||
              row.chains.toLowerCase().contains(query) ||
              row.process.toLowerCase().contains(query) ||
              row.rule.toLowerCase().contains(query);
        })
        .toList(growable: false);
  }

  Future<void> _kill(ConnEntry entry) async {
    try {
      await widget.onKill(entry);
      if (mounted) setState(() => _error = '');
    } catch (err) {
      if (mounted) setState(() => _error = friendlyError(err));
    }
  }

  Future<void> _killAll() async {
    final action = widget.onKillAll;
    if (action == null) return;
    try {
      await action();
      if (mounted) setState(() => _error = '');
    } catch (err) {
      if (mounted) setState(() => _error = friendlyError(err));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _visible;
    // 窄窗（如 920 宽窗口缩到最窄、或窄屏测试）少两列，别把表格挤爆
    final narrow = MediaQuery.sizeOf(context).width < 760;
    final table = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 筛选条：搜索 + 协议过滤 + 断开全部，固定在表格顶部
        Padding(
          padding: const EdgeInsets.only(bottom: MphSpace.s6),
          child: Wrap(
            spacing: MphSpace.sm,
            runSpacing: MphSpace.s6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: widget.compact ? 190 : 240,
                child: MphSearchField(
                  hint: L.s('搜域名 / 进程 / 规则'),
                  onChanged: (value) => setState(() => _query = value),
                ),
              ),
              for (final proto in const ['全部', 'tcp', 'udp'])
                _Chip(
                  label: proto == '全部' ? L.s('全部') : proto.toUpperCase(),
                  selected: _proto == proto,
                  onTap: () => setState(() => _proto = proto),
                ),
              if (_error.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 260),
                  child: Text(
                    _error,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: kRed, fontSize: MphTextSize.micro),
                  ),
                ),
              MphNum.text(
                L.f('{0} 条', [rows.length]),
                size: MphTextSize.micro,
                color: kTextDim,
              ),
              if (widget.onKillAll != null)
                _GhostButton(
                  label: L.s('断开全部'),
                  icon: Icons.power_settings_new_rounded,
                  enabled: rows.isNotEmpty,
                  onTap: _killAll,
                ),
            ],
          ),
        ),
        _ConnHeaderRow(narrow: narrow),
        const SizedBox(height: 2),
        Expanded(
          child: rows.isEmpty
              ? MphStateView(
                  kind: MphStateKind.empty,
                  compact: true,
                  title: L.s('没有匹配的连接'),
                  message: L.s('让程序走这个端口后，请求会实时出现在这里'),
                )
              : Scrollbar(
                  child: ListView.builder(
                    padding: EdgeInsets.zero,
                    itemExtent: 34,
                    itemCount: rows.length,
                    itemBuilder: (context, index) => _ConnTableRow(
                      entry: rows[index],
                      onKill: _kill,
                      narrow: narrow,
                    ),
                  ),
                ),
        ),
      ],
    );
    if (widget.height == null) return table;
    return SizedBox(height: widget.height, child: table);
  }
}

class _ConnHeaderRow extends StatelessWidget {
  const _ConnHeaderRow({required this.narrow});

  final bool narrow;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(color: kTextFaint, fontSize: MphTextSize.micro);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: MphSpace.s6, vertical: 3),
      decoration: BoxDecoration(
        color: kPanelSoft,
        borderRadius: BorderRadius.circular(MphRadius.xs),
      ),
      child: Row(
        children: [
          SizedBox(
            width: narrow ? 40 : 56,
            child: Text(L.s('时间'), style: style),
          ),
          Expanded(flex: 5, child: Text(L.s('目标 / 进程'), style: style)),
          if (!narrow) ...[
            Expanded(flex: 4, child: Text(L.s('规则'), style: style)),
            Expanded(flex: 4, child: Text(L.s('链路（端口 → 节点）'), style: style)),
          ],
          SizedBox(
            width: narrow ? 62 : 84,
            child: Text(L.s('下行/上行'), style: style),
          ),
          SizedBox(
            width: narrow ? 34 : 44,
            child: Text(L.s('时长'), style: style),
          ),
          const SizedBox(width: 24),
        ],
      ),
    );
  }
}

class _ConnTableRow extends StatefulWidget {
  const _ConnTableRow({
    required this.entry,
    required this.onKill,
    required this.narrow,
  });

  final ConnEntry entry;
  final Future<void> Function(ConnEntry entry) onKill;
  final bool narrow;

  @override
  State<_ConnTableRow> createState() => _ConnTableRowState();
}

class _ConnTableRowState extends State<_ConnTableRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final row = widget.entry.row;
    final narrow = widget.narrow;
    final duration = row.start == 0
        ? '—'
        : '${((DateTime.now().millisecondsSinceEpoch - row.start) / 1000).round()}s';
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: MphSpace.s6),
        decoration: BoxDecoration(
          color: _hovered ? kHover : Colors.transparent,
          border: Border(
            bottom: BorderSide(color: kLine.withValues(alpha: 0.5)),
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: narrow ? 40 : 56,
              child: MphNum.text(
                fmtClock(row.start),
                size: MphTextSize.micro,
                weight: FontWeight.w400,
                color: kTextFaint,
              ),
            ),
            Expanded(
              flex: 5,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    row.target,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: kText,
                      fontSize: MphTextSize.micro + 0.5,
                    ),
                  ),
                  if (row.process.isNotEmpty)
                    Text(
                      row.process.split(RegExp(r'[\\/]')).last,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: kTextFaint,
                        fontSize: 9,
                        height: 1.1,
                      ),
                    ),
                ],
              ),
            ),
            if (!narrow) ...[
              Expanded(
                flex: 4,
                child: Text(
                  row.rule,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: kTextDim,
                    fontSize: MphTextSize.micro,
                  ),
                ),
              ),
              Expanded(
                flex: 4,
                child: Text(
                  row.port > 0 ? '${row.port} → ${row.chains}' : row.chains,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: kAccent, fontSize: MphTextSize.micro),
                ),
              ),
            ],
            SizedBox(
              width: narrow ? 62 : 84,
              child: MphNum.text(
                '${fmtBytes(row.down)} / ${fmtBytes(row.up)}',
                size: MphTextSize.micro,
                weight: FontWeight.w400,
                color: kTextDim,
              ),
            ),
            SizedBox(
              width: narrow ? 34 : 44,
              child: MphNum.text(
                duration,
                size: MphTextSize.micro,
                weight: FontWeight.w400,
                color: kTextFaint,
              ),
            ),
            SizedBox(
              width: 24,
              child: _hovered
                  ? _HoverHit(
                      onTap: () => widget.onKill(widget.entry),
                      dim: false,
                      focusRadius: MphRadius.xs,
                      builder: (context, hovered, pressed) => Icon(
                        Icons.close_rounded,
                        size: 13,
                        color: hovered ? kRed : kTextDim,
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}
