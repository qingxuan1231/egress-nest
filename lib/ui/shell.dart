part of '../ui.dart';

/// 外壳：宽屏（≥760）用自绘侧栏（可折叠成图标条），窄屏用底部 NavigationBar。
/// 内容区统一走 [MphPage]：吸顶页头 + 唯一一条滚动 + 底部状态条，页面里不再各写一套。
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.state});

  final AppState state;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late int _tab = _initialTab();

  /// 桌面侧栏是否展开；开合状态记在 data/ui.json
  late bool _expanded = UiPrefs.instance.railExpanded;

  final FocusNode _focus = FocusNode(debugLabel: 'mph-shell');

  /// 允许用环境变量指定打开哪一页（做截图验收/脚本演示用）：
  /// MPH_START_PAGE = overview | traffic | speed | subs | routing | settings | connections | about
  static int? _envTab() {
    final want = (Platform.environment['MPH_START_PAGE'] ?? '')
        .trim()
        .toLowerCase();
    return switch (want) {
      'overview' => 0,
      'traffic' => 1,
      'speed' => 2,
      'subs' => 3,
      'routing' => 4,
      'connections' => 5,
      'settings' => 6,
      'about' => 7,
      _ => null,
    };
  }

  static int _initialTab() => _envTab() ?? UiPrefs.instance.lastTab;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    // 截图/脚本演示用：MPH_AUTO_SINGLE=1 时开局自动进单端口模式
    if ((Platform.environment['MPH_AUTO_SINGLE'] ?? '') == '1') {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        try {
          await widget.state.enterSingleMode();
        } catch (_) {}
      });
    }
    // 启动时就该让用户知道的事（只提示一次，别静默换了端口不说）：
    // ① 老配置的默认端口从 7890 迁到新口；② PAC 端口被占后换了口；
    // ③ 多实例第一个端口挪到兼容口 7897（或被占后顺延）。
    final notice = state.singlePortNote.isNotEmpty
        ? state.singlePortNote
        : (state.pacPortNote.isNotEmpty
              ? state.pacPortNote
              : state.compatPortNote);
    if (notice.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) toast(context, notice);
      });
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _go(int tab) {
    if (tab == _tab) return;
    setState(() => _tab = tab);
    UiPrefs.instance.setLastTab(tab);
  }

  Widget _pageFor(int tab) => switch (tab) {
    0 => _Overview(state: state, onGoTab: _go),
    1 => _TrafficPage(state: state, onGoTab: _go),
    2 => _SpeedPage(state: state),
    3 => _SubsPage(state: state),
    4 => _RoutingPage(state: state),
    5 => _ConnectionsPage(state: state),
    6 => _SettingsPage(state: state),
    _ => _AboutPage(state: state),
  };

  /// 常用快捷键：Ctrl+1..8 切页、Ctrl+K 命令面板、F5 启停当前模式
  Map<ShortcutActivator, VoidCallback> get _shortcuts => {
    const SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
        _go(0),
    const SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
        _go(1),
    const SingleActivator(LogicalKeyboardKey.digit3, control: true): () =>
        _go(2),
    const SingleActivator(LogicalKeyboardKey.digit4, control: true): () =>
        _go(3),
    const SingleActivator(LogicalKeyboardKey.digit5, control: true): () =>
        _go(4),
    const SingleActivator(LogicalKeyboardKey.digit6, control: true): () =>
        _go(5),
    const SingleActivator(LogicalKeyboardKey.digit7, control: true): () =>
        _go(6),
    const SingleActivator(LogicalKeyboardKey.digit8, control: true): () =>
        _go(7),
    const SingleActivator(LogicalKeyboardKey.keyK, control: true): _openPalette,
    const SingleActivator(LogicalKeyboardKey.f5): _toggleRun,
  };

  void _openPalette() {
    showCommandPalette(context, state, goTab: _go);
  }

  /// F5：单端口模式启停单口，多实例模式全部启动 / 全部停止
  Future<void> _toggleRun() async {
    try {
      if (state.singleMode) {
        if (state.singleRunning) {
          await state.stopSingle();
        } else {
          await state.startSingle();
        }
      } else if (state.runningCount > 0) {
        await state.stopAll();
      } else {
        await state.startAll();
      }
    } catch (err) {
      if (mounted) toast(context, friendlyError(err), error: true);
    }
  }

  static List<_NavItem> _items = [
    _NavItem(
      icon: Icons.space_dashboard_outlined,
      selectedIcon: Icons.space_dashboard_rounded,
      label: '总览',
      labelHant: '總覽',
      labelEn: 'Overview',
      labelShortEn: 'Home',
      shortcut: 'Ctrl+1',
    ),
    _NavItem(
      icon: Icons.stacked_line_chart_outlined,
      selectedIcon: Icons.stacked_line_chart_rounded,
      label: '流量',
      labelHant: L.s('流量'),
      labelEn: 'Traffic',
      labelShortEn: 'Net',
      shortcut: 'Ctrl+2',
    ),
    _NavItem(
      icon: Icons.speed_outlined,
      selectedIcon: Icons.speed_rounded,
      label: '测速',
      labelHant: '測速',
      labelEn: 'Speed test',
      labelShortEn: 'Speed',
      shortcut: 'Ctrl+3',
    ),
    _NavItem(
      icon: Icons.inbox_outlined,
      selectedIcon: Icons.inbox_rounded,
      label: '订阅',
      labelHant: '訂閱',
      labelEn: 'Subscriptions',
      labelShortEn: 'Subs',
      shortcut: 'Ctrl+4',
    ),
    _NavItem(
      icon: Icons.alt_route_outlined,
      selectedIcon: Icons.alt_route_rounded,
      label: '规则',
      labelHant: '規則',
      labelEn: 'Rules',
      labelShortEn: 'Rules',
      shortcut: 'Ctrl+5',
    ),
    _NavItem(
      icon: Icons.hub_outlined,
      selectedIcon: Icons.hub_rounded,
      label: '连接',
      labelHant: '連線',
      labelEn: 'Connections',
      labelShortEn: 'Conns',
      shortcut: 'Ctrl+6',
    ),
    _NavItem(
      icon: Icons.tune_outlined,
      selectedIcon: Icons.tune_rounded,
      label: '设置',
      labelHant: '設定',
      labelEn: 'Settings',
      labelShortEn: 'Prefs',
      shortcut: 'Ctrl+7',
    ),
    _NavItem(
      icon: Icons.info_outline_rounded,
      selectedIcon: Icons.info_rounded,
      label: '关于',
      labelHant: '關於',
      labelEn: 'About',
      labelShortEn: 'About',
      shortcut: 'Ctrl+8',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: _shortcuts,
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        child: Scaffold(
          body: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= MphSize.breakpoint;
              // 不做切换动画：快速连点五页时，动画会和整页重建叠加，看起来就是闪一下
              final body = AnimatedBuilder(
                animation: state,
                builder: (context, _) => KeyedSubtree(
                  key: ValueKey<int>(_tab),
                  child: _pageFor(_tab),
                ),
              );
              if (wide) {
                return Row(
                  // stretch：正文必须撑满可用高度，否则内容少的页会被垂直居中到屏幕中间
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    RepaintBoundary(child: _buildRail(context)),
                    Expanded(
                      child: Column(
                        children: [
                          Expanded(child: body),
                          _StatusBar(state: state, onTap: () => _go(1)),
                        ],
                      ),
                    ),
                  ],
                );
              }
              return Column(
                children: [
                  Expanded(child: body),
                  _StatusBar(state: state, onTap: () => _go(1)),
                  _buildBottomBar(),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// 桌面侧栏：品牌标记 + 5 个目的地 + 底部内核状态与折叠按钮
  ///
  /// 不用 NavigationRail：它把选中底色只画在图标那一小块上，文字落在色块外面，
  /// 看起来「字没在按钮里」。这里自绘，选中块把图标和文字一起框住。
  Widget _buildRail(BuildContext context) {
    return Container(
      // 侧栏用极轻的竖向渐变代替纯色块，靠近 Windows 11 云母那种"有层次但不抢眼"
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            kRailBg,
            Color.alphaBlend(kPanel.withValues(alpha: 0.45), kRailBg),
          ],
        ),
        border: Border(
          right: BorderSide(color: kLine, width: MphStroke.hair),
        ),
      ),
      child: SafeArea(
        right: false,
        child: SizedBox(
          width: _expanded ? MphSize.rail : MphSize.railCollapsed,
          child: AnimatedBuilder(
            animation: state,
            builder: (context, _) {
              final kernelColor = state.kernelOk ? kGreen : kRed;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(
                      top: MphSpace.md,
                      bottom: MphSpace.s6,
                    ),
                    child: _RailBrand(expanded: _expanded),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.symmetric(
                        horizontal: MphSpace.s6,
                        vertical: MphSpace.xs,
                      ),
                      children: [
                        // 一组轨道按钮共用一个滑块：悬停/选中都由同一个背景条滑过去，
                        // 不再让每个按钮各自亮起熄灭（用户 2026-12-30 要求滑动指示器）
                        _RailTrack(
                          expanded: _expanded,
                          selectedIndex: _tab,
                          items: _items,
                          onTap: _go,
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: MphSpace.s6,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // 本应用 CPU / 内存占用（用户 2026-12-28：侧边栏加上）
                        _RailSelfStats(
                          expanded: _expanded,
                          cpu: state.selfCpuPercent,
                          memory: state.selfMemoryBytes,
                        ),
                        const SizedBox(height: MphSpace.xs),
                        Tooltip(
                          message: state.kernelOk
                              ? L.f('{0}（内核已就绪）', [state.kernelVersion])
                              : L.s('没找到内核：去设置里指定 mihomo.exe 路径'),
                          waitDuration: const Duration(milliseconds: 700),
                          child: Center(
                            child: _RailKernelPill(
                              expanded: _expanded,
                              color: kernelColor,
                              ok: state.kernelOk,
                            ),
                          ),
                        ),
                        const SizedBox(height: MphSpace.xs),
                        _RailDestination(
                          item: _NavItem(
                            icon: _expanded
                                ? Icons.keyboard_double_arrow_left_rounded
                                : Icons.keyboard_double_arrow_right_rounded,
                            selectedIcon: _expanded
                                ? Icons.keyboard_double_arrow_left_rounded
                                : Icons.keyboard_double_arrow_right_rounded,
                            // 文案写「点了会怎样」：现在是展开 → 收起；已经收起 → 展开
                            // （用户 2026-12-30：都已经收起了还写「收起」）
                            label: _expanded ? L.s('收起') : L.s('展开'),
                            labelHant: _expanded ? L.s('收合') : L.s('展開'),
                            labelEn: _expanded ? 'Collapse' : 'Expand',
                          ),
                          expanded: _expanded,
                          selected: false,
                          onTap: () {
                            setState(() => _expanded = !_expanded);
                            UiPrefs.instance.setRailExpanded(_expanded);
                          },
                        ),
                        const SizedBox(height: MphSpace.s6),
                      ],
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildBottomBar() {
    return NavigationBar(
      selectedIndex: _tab,
      onDestinationSelected: _go,
      destinations: [
        for (final item in _items)
          NavigationDestination(
            icon: Icon(item.icon),
            selectedIcon: Icon(item.selectedIcon),
            label: item.localized,
          ),
      ],
    );
  }
}

/// 侧栏/底栏导航项的定义（桌面与移动共用一份，避免两处文案不一致）
class _NavItem {
  const _NavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.labelHant,
    this.labelEn,
    this.labelShortEn,
    this.shortcut,
  });

  final IconData icon;
  final IconData selectedIcon;

  /// 简中为基准文案；繁中/英文缺省回落中文
  final String label;
  final String? labelHant;
  final String? labelEn;

  /// 收起态用的英文短词（可选；不给就用 [labelEn]）
  final String? labelShortEn;

  /// 桌面快捷键说明（只在展开态侧栏里以小字露出）
  final String? shortcut;

  /// 按当前语言取文案。以前直接把 [label] 画出去，切了 English 也只有
  /// 语言下拉自己变，导航/底栏纹丝不动——真机复测就是这么被发现的。
  String get localized => L.t(label, hant: labelHant, en: labelEn);

  /// 收起态（侧栏只剩 68 宽、图标下面一行两字）用的短文案：
  /// 英文长词会换行/截断，所以这一档单独给短写法，繁中沿用原字。
  String get localizedShort =>
      L.t(label, hant: labelHant, en: labelShortEn ?? labelEn);
}

/// 侧栏导航轨：整组按钮共用唯一一个滑动指示器（Sliding Pill）。
///
/// 结构：Stack 里先放一个绝对定位的指示器（在按钮下层），再放按钮列。
/// 悬停任一按钮 → 指示器平滑滑到它下方（灰渐变）；移出整条轨道 → 滑回当前选中项；
/// 没有选中项时淡出隐藏。按钮自身不画悬停底色。
class _RailTrack extends StatefulWidget {
  const _RailTrack({
    required this.expanded,
    required this.selectedIndex,
    required this.items,
    required this.onTap,
  });

  final bool expanded;
  final int selectedIndex;
  final List<_NavItem> items;
  final ValueChanged<int> onTap;

  @override
  State<_RailTrack> createState() => _RailTrackState();
}

class _RailTrackState extends State<_RailTrack> {
  int? _hovered;

  /// 与 web 端 cubic-bezier(0.22, 1, 0.36, 1) 一致的减速曲线
  static const Curve _curve = Cubic(0.22, 1, 0.36, 1);
  static const Duration _dur = Duration(milliseconds: 250);
  static const double _vPad = 1;

  @override
  Widget build(BuildContext context) {
    final innerH = widget.expanded ? 36.0 : 50.0;
    final block = innerH + _vPad * 2;
    final hasTarget = _hovered != null || widget.selectedIndex >= 0;
    final target = _hovered ?? widget.selectedIndex;
    final onSelected = target == widget.selectedIndex;
    return MouseRegion(
      onExit: (_) {
        if (_hovered != null) setState(() => _hovered = null);
      },
      child: SizedBox(
        height: block * widget.items.length,
        child: Stack(
          children: [
            AnimatedPositioned(
              duration: _dur,
              curve: _curve,
              left: 0,
              right: 0,
              top: hasTarget ? target * block + _vPad : 0,
              height: innerH,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  duration: _dur,
                  curve: _curve,
                  opacity: hasTarget ? 1 : 0,
                  child: AnimatedContainer(
                    duration: _dur,
                    curve: _curve,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: onSelected
                            ? [
                                kAccent.withValues(alpha: 0.18),
                                kAccent.withValues(alpha: 0.05),
                              ]
                            : [kHover, kHover.withValues(alpha: 0.0)],
                      ),
                      borderRadius: BorderRadius.circular(MphRadius.md),
                    ),
                  ),
                ),
              ),
            ),
            Column(
              // 必须撑满轨道宽度：不然按钮收缩成图标/文字那点宽，
              // 只有文字区域能触发悬停（用户 2026-12-30）
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < widget.items.length; i++)
                  MouseRegion(
                    onEnter: (_) {
                      if (_hovered != i) setState(() => _hovered = i);
                    },
                    child: _RailDestination(
                      item: widget.items[i],
                      expanded: widget.expanded,
                      selected: widget.selectedIndex == i,
                      onTap: () => widget.onTap(i),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 侧栏导航项（自绘：图标与文字都落在滑动指示器的色块范围内）
class _RailDestination extends StatelessWidget {
  const _RailDestination({
    required this.item,
    required this.expanded,
    required this.selected,
    required this.onTap,
  });

  final _NavItem item;
  final bool expanded;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: _HoverHit(
        onTap: onTap,
        dim: false,
        focusRadius: MphRadius.md,
        builder: (context, hovered, pressed) => Container(
          // 背景高亮统一由父级轨道上的滑动指示器（_RailTrack）绘制，
          // 单个按钮自己不写任何悬停/选中底色，避免各自独立闪烁。
          height: expanded ? 36 : 50,
          padding: EdgeInsets.symmetric(
            horizontal: expanded ? MphSpace.s10 : 0,
          ),
          child: expanded
              ? Row(
                  children: [
                    Icon(
                      selected ? item.selectedIcon : item.icon,
                      size: MphIcon.sm,
                      color: selected ? kAccent : (hovered ? kText : kTextDim),
                    ),
                    const SizedBox(width: MphSpace.s10),
                    Expanded(
                      child: Text(
                        item.localized,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: selected
                              ? kAccent
                              : (hovered ? kText : kTextDim),
                          fontSize: MphTextSize.bodyLarge,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                    if (item.shortcut != null && selected)
                      Text(
                        item.shortcut!,
                        style: TextStyle(color: kTextFaint, fontSize: 9),
                      ),
                  ],
                )
              // 收起后图标下面留一个两字小标签，不用靠悬停才能认出是哪一页
              : Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      selected ? item.selectedIcon : item.icon,
                      size: MphIcon.sm,
                      color: selected ? kAccent : (hovered ? kText : kTextDim),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      item.localizedShort,
                      maxLines: 1,
                      style: TextStyle(
                        color: selected ? kAccent : kTextFaint,
                        fontSize: 9.5,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

/// 侧栏顶部的品牌标记（世界树散点图标；折叠时只留图标）
class _RailBrand extends StatelessWidget {
  const _RailBrand({required this.expanded});

  final bool expanded;

  @override
  Widget build(BuildContext context) {
    const mark = SizedBox(
      width: 30,
      height: 30,
      child: Image(
        image: AssetImage('assets/app_mark.png'),
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
      ),
    );
    if (!expanded) return const Center(child: mark);
    return SizedBox(
      width: MphSize.rail - MphSpace.md,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: MphSpace.sm),
        child: Row(
          children: [
            mark,
            const SizedBox(width: MphSpace.sm),
            Expanded(
              child: Text(
                'EgressNest',
                maxLines: 1,
                overflow: TextOverflow.clip,
                style: TextStyle(
                  color: kText,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 侧栏的本应用 CPU / 内存占用（用户 2026-12-28：侧边栏加上 CPU 占用与内存占用）。
/// 数字全是实测（GetProcessTimes / GetProcessMemoryInfo），拿不到写「—」，不猜。
class _RailSelfStats extends StatelessWidget {
  const _RailSelfStats({
    required this.expanded,
    required this.cpu,
    required this.memory,
  });

  final bool expanded;
  final double? cpu;
  final int? memory;

  String get _cpuText => cpu == null ? '—' : '${cpu!.toStringAsFixed(1)}%';

  String get _memText {
    final bytes = memory;
    if (bytes == null) return '—';
    final mb = bytes / (1024 * 1024);
    // 收起时侧栏只有 68 宽：不带空格，保证「153MB」这种一行放得下
    return mb >= 1024
        ? '${(mb / 1024).toStringAsFixed(1)}GB'
        : '${mb.round()}MB';
  }

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(fontSize: 10, height: 1.5);
    final faint = style.copyWith(color: kTextFaint);
    // 展开：两行「CPU 0.0% / 内存 153MB」；收起只有 68 宽，改成
    // 「CPU」标签一行 + 数值一行，避免「内存 153 MB」被折成两行看不懂
    final content = expanded
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                L.f('CPU {0}', [_cpuText]),
                style: style.copyWith(
                  color: kTextDim,
                  fontFeatures: MphNum.tabular,
                ),
              ),
              Text(
                L.f('内存 {0}', [_memText]),
                style: style.copyWith(
                  color: kTextDim,
                  fontFeatures: MphNum.tabular,
                ),
              ),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text('CPU', style: faint),
              Text(
                _cpuText,
                style: style.copyWith(
                  color: kTextDim,
                  fontFeatures: MphNum.tabular,
                ),
              ),
              Text(L.s('内存'), style: faint),
              Text(
                _memText,
                style: style.copyWith(
                  color: kTextDim,
                  fontFeatures: MphNum.tabular,
                ),
              ),
            ],
          );
    return Tooltip(
      message: L.f('本应用占用：CPU {0} · 内存 {1}（工作集）', [_cpuText, _memText]),
      waitDuration: const Duration(milliseconds: 700),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: expanded ? MphSpace.sm : 0,
          vertical: 2,
        ),
        child: content,
      ),
    );
  }
}

/// 侧栏底部的内核状态：圆点 + 文字（状态不只靠颜色）
class _RailKernelPill extends StatelessWidget {
  const _RailKernelPill({
    required this.expanded,
    required this.color,
    required this.ok,
  });

  final bool expanded;
  final Color color;
  final bool ok;

  @override
  Widget build(BuildContext context) {
    final dot = Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
    if (!expanded) {
      return Container(
        padding: const EdgeInsets.all(MphSpace.s6),
        decoration: BoxDecoration(
          color: kPanel,
          borderRadius: MphRadius.smAll,
          border: Border.all(color: kLine),
        ),
        child: dot,
      );
    }
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: MphSpace.sm),
      padding: const EdgeInsets.symmetric(horizontal: MphSpace.sm, vertical: 4),
      decoration: BoxDecoration(
        color: kPanel,
        borderRadius: MphRadius.mdAll,
        border: Border.all(color: kLine),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          dot,
          const SizedBox(width: MphSpace.s6),
          Text(
            ok ? L.s('内核就绪') : L.s('缺内核'),
            style: TextStyle(
              color: ok ? kTextDim : kRed,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// 底部状态条：固定显示运行状态 / 端口 / 实时上下行（点一下去流量页）
class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.state, required this.onTap});

  final AppState state;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MphSize.statusBar,
      padding: const EdgeInsets.symmetric(horizontal: MphSpace.md),
      decoration: BoxDecoration(
        color: kRailBg,
        border: Border(
          top: BorderSide(color: kLine, width: MphStroke.hair),
        ),
      ),
      child: MphLive(
        state: state,
        builder: (context) {
          final running = state.runningCount;
          final total = state.scaleInstances.length;
          final portText = state.singleMode
              ? '127.0.0.1:${state.store.singlePort}'
              : (running == 0 ? L.s('无端口运行') : L.f('{0} 个端口在跑', [running]));
          return MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: running > 0 ? kGreen : kIdle,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: MphSpace.s6),
                  Text(
                    state.singleMode
                        ? L.t('单端口', hant: '單埠', en: 'Single')
                        : L.t('多实例', hant: '多實例', en: 'Multi'),
                    style: TextStyle(
                      color: kTextDim,
                      fontSize: MphTextSize.micro + 0.5,
                    ),
                  ),
                  const SizedBox(width: MphSpace.sm),
                  Text(
                    '$running/$total',
                    style: TextStyle(
                      color: kTextFaint,
                      fontSize: MphTextSize.micro,
                    ),
                  ),
                  const SizedBox(width: MphSpace.sm),
                  Expanded(
                    child: Text(
                      portText,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: kTextFaint,
                        fontSize: MphTextSize.micro,
                      ).copyWith(fontFeatures: MphNum.tabular),
                    ),
                  ),
                  _StatusMetric(
                    icon: Icons.arrow_downward_rounded,
                    text: fmtSpeed(state.downTotal),
                  ),
                  const SizedBox(width: MphSpace.md),
                  _StatusMetric(
                    icon: Icons.arrow_upward_rounded,
                    text: fmtSpeed(state.upTotal),
                  ),
                  const SizedBox(width: MphSpace.md),
                  _StatusMetric(
                    icon: Icons.link_rounded,
                    text: '${state.connsTotal}',
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _StatusMetric extends StatelessWidget {
  const _StatusMetric({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 11, color: kTextFaint),
        const SizedBox(width: 3),
        MphNum.text(
          text,
          size: MphTextSize.micro,
          weight: FontWeight.w500,
          color: kTextDim,
        ),
      ],
    );
  }
}

/// 吸顶页头容器：标题/状态/主要操作按钮固定在上面，正文只在下面滚
///
/// 高度**定死** [MphSize.header]。以前只给 minHeight，页头会被里面的
/// 两行排布或 40 高的控件顶高，切页/切状态时整条页头上下跳，下面的
/// 卡片跟着移动——用户看到的「按钮变位置」就是这个。
class MphHeaderBar extends StatelessWidget {
  const MphHeaderBar({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final win = MediaQuery.sizeOf(context).width;
    final wide = win >= MphSize.breakpoint;
    // 页头只有在「单行」时才定高：内容区不够宽时操作会换到第二行，定高会溢出。
    // 判据必须和 MphPageHead 内部一致（内容区宽度 < 880 就是两行），
    // 否则窗口 1000 宽时页头会被压成 56 高、按钮挤出 8px。
    final oneRow = mphContentWidth(context) >= 880;
    return Container(
      height: (wide && oneRow) ? MphSize.headerWide : null,
      constraints: (wide && oneRow)
          ? null
          : const BoxConstraints(minHeight: MphSize.header),
      decoration: BoxDecoration(
        color: kBg,
        border: Border(
          bottom: BorderSide(color: kLine, width: MphStroke.hair),
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: wide ? MphSize.gutter : MphSpace.md,
          ),
          child: Center(child: child),
        ),
      ),
    );
  }
}

/// 页面头：标题 + 状态标签 + 右侧主操作
///
/// 响应式重排（真机反馈「窗口窄了只是把按钮缩小」）：
/// - 宽：标题 + 搜索 + 操作同一行；
/// - 窄（页头可用宽 < 860）：操作整体换到**第二行**右对齐，按钮按内容撑开、
///   文字不截断，放不下才在第二行内部换行（Wrap），不再硬压窄按钮；
/// - 搜索框在窄窗收起（过滤不是必须常显的控件）。
/// 无论哪种形态，同一宽度下按钮位置只由状态文字决定，状态切换不会让整排跳位。
class MphPageHead extends StatelessWidget {
  const MphPageHead({
    super.key,
    required this.title,
    this.tag,
    this.actions = const [],
    this.search,
    this.leading,
  });

  final String title;
  final Widget? tag;
  final List<Widget> actions;
  final Widget? search;

  /// 页头最左侧的控件（总览页放「多实例 / 单端口」切换）。
  /// 放在这里而不是右侧操作区，是为了两个模式切换时它**位置不变**，
  /// 且不再靠标题文字表达当前模式（用户明确：标题去掉）。
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    // 判据用**内容区实际宽度**（整窗宽减侧栏与留白）：
    // 以前用窗口宽度，侧栏一开一合就换一种页头形态，看着像「按钮自己换了位置」。
    final contentW = mphContentWidth(context);
    final narrow = contentW < 880;
    final hasTitle = title.trim().isNotEmpty;
    // 搜索框只在够宽时常显
    final showSearch = search != null && contentW >= 920;
    final searchWidth = contentW >= MphBreak.l ? 240.0 : 210.0;

    final leadBlock = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ?leading,
        if (leading != null && (hasTitle || tag != null))
          const SizedBox(width: MphSpace.sm),
        if (hasTitle)
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: kText,
              fontSize: 19,
              fontWeight: FontWeight.w700,
              height: 1.1,
            ),
          ),
        if (tag != null) ...[
          if (hasTitle) const SizedBox(width: MphSpace.sm),
          tag!,
        ],
      ],
    );

    final buttons = Wrap(
      alignment: WrapAlignment.end,
      spacing: MphSpace.s6,
      runSpacing: MphSpace.s6,
      children: actions,
    );

    if (narrow && actions.isNotEmpty) {
      return ClipRect(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(child: leadBlock),
                if (search != null) ...[
                  const SizedBox(width: MphSpace.sm),
                  SizedBox(width: 168, child: search!),
                ],
              ],
            ),
            const SizedBox(height: MphSpace.sm),
            buttons,
          ],
        ),
      );
    }

    return ClipRect(
      child: Row(
        children: [
          // 左侧控件与标题按内容取宽，剩余空白留在中间；
          // 按钮组按内容取宽——**不能**给按钮组 Flexible
          // （Row 里 Flexible + Spacer 会三分天下，按钮只拿到 1/3 宽就被 Wrap
          // 折成两行，真机看到的「标题和按钮错行、按钮挤在角落」就是这么来的）
          leadBlock,
          const Spacer(),
          if (showSearch) ...[
            SizedBox(width: searchWidth, child: search!),
            const SizedBox(width: MphSpace.md),
          ],
          if (actions.isNotEmpty) buttons,
        ],
      ),
    );
  }
}

/// 页面容器：吸顶页头 + 统一外边距 + 最大宽度 + 唯一一条滚动条
///
/// [fill] 为真时内容撑满可用高度（用于仪表盘式页面：列表在自己区域里滚，
/// 页面外层不滚），此时 [scroll] 失效。
class MphPage extends StatelessWidget {
  const MphPage({
    super.key,
    this.children = const [],
    this.header,
    this.scroll = true,
    this.fill = false,
    this.fillBody,
    this.maxWidth = MphSize.contentMax,
  });

  final List<Widget> children;
  final Widget? header;
  final bool scroll;
  final bool fill;

  /// 仪表盘式页面用：直接给一个自带 Column + Expanded 的主体。
  /// Column 会把非 flex 子项放到「高度无界」的约束里，所以这种主体不能塞进
  /// [children]（里面的 Expanded 会报 unbounded height），必须单独挂这一层。
  final Widget? fillBody;

  /// 内容最大宽度（描述类页面可以更窄，比如「关于」）
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final win = MediaQuery.sizeOf(context).width;
    final wide = win >= MphSize.breakpoint;
    final padding = wide ? MphInset.page : MphInset.pageNarrow;
    // 内容区**水平居中**并统一上限：以前 ConstrainedBox 直接挂在滚动视图里，
    // 宽屏时整块内容贴着左边、右边一大片空白（「窄条挤一侧」的根因）。
    // 仪表盘页（fill）用更宽的 contentMaxWide：2560 窗口铺满，不留左右大黑边。
    // 用户 2026-12-28 01:37：2560 最大化后不能「内容限宽居中、左右大片黑空白」。
    // 窗口够宽（>=1900）时所有页面（不只是仪表盘）都铺到 contentMaxWide，
    // 窄窗口仍按各页自己的 maxWidth 收窄，保持可读宽度。
    final limit = fill
        ? MphSize.contentMaxWide
        : (win >= 1900 ? MphSize.contentMaxWide : maxWidth);
    Widget frame(Widget child) => Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: limit),
        child: child,
      ),
    );
    final content = frame(
      Column(
        // stretch：滚动页的模块一律铺满内容宽。以前是 start，Card 会按内容缩成
        // 一条窄卡贴在左边（用户投诉的「窄条大空白」就是这种）。
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
        children: children,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null) MphHeaderBar(child: header!),
        Expanded(
          child: SafeArea(
            top: false,
            bottom: !wide,
            child: fill && fillBody != null
                ? Padding(padding: padding, child: frame(fillBody!))
                : scroll
                ? Scrollbar(
                    thickness: 6,
                    radius: const Radius.circular(3),
                    child: MphWheelScroll(
                      step: 40,
                      child: Padding(padding: padding, child: content),
                    ),
                  )
                : Padding(padding: padding, child: content),
          ),
        ),
      ],
    );
  }
}

/// 内容区实际宽度：整窗宽 − 侧栏 − 页面留白，再夹到 contentMax。
///
/// 页面断点必须用它，不能再用整窗宽：侧栏展开/收起差 128px，
/// 用整窗宽判会让同一窗口在开合侧栏时重排两次。
double mphContentWidth(BuildContext context) {
  final win = MediaQuery.sizeOf(context).width;
  if (win < MphSize.breakpoint) return win - 28;
  final rail = UiPrefs.instance.railExpanded
      ? MphSize.rail
      : MphSize.railCollapsed;
  final usable = win - rail - MphSize.gutter * 2;
  return usable.clamp(320.0, MphSize.contentMax);
}

/// 自适应网格：宽屏多列、窄屏单列（页面里不用各写一份 LayoutBuilder）
///
/// 基准宽 [MphSize.cardBase]（340）+ 模块最小宽 [MphSize.moduleMin]：
/// 窗口再宽也不会把卡片排成 5 列以上，窗口一窄先减列数、不压窄每张卡。
class MphGrid extends StatelessWidget {
  const MphGrid({
    super.key,
    required this.children,
    this.base = MphSize.cardBase,
    this.maxColumns = 4,
    this.spacing = MphSpace.md,
    this.equalHeight = false,
  });

  final List<Widget> children;
  final double base;
  final int maxColumns;
  final double spacing;

  /// 同一行的卡等高、底边对齐（内容长短不同也不参差）。
  /// 默认关：只有卡片内部没有自带滚动的页面才开，IntrinsicHeight 才能算得动。
  final bool equalHeight;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        var columns = ((constraints.maxWidth + spacing) / (base + spacing))
            .floor();
        if (columns < 1) columns = 1;
        if (columns > maxColumns) columns = maxColumns;
        final width =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        if (!equalHeight) {
          return Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: [
              for (final child in children)
                SizedBox(width: width, child: child),
            ],
          );
        }
        // 按行切块：整行先量最高的一张，再把同一行都拉到这个高度，
        // 同行卡片的底边就对齐了（用户：内容多少不同也不许参差）。
        final rows = <Widget>[];
        for (var i = 0; i < children.length; i += columns) {
          final end = (i + columns) > children.length
              ? children.length
              : i + columns;
          final slice = children.sublist(i, end);
          if (rows.isNotEmpty) rows.add(SizedBox(height: spacing));
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var j = 0; j < columns; j++) ...[
                    if (j > 0) SizedBox(width: spacing),
                    SizedBox(
                      width: width,
                      child: j < slice.length
                          ? slice[j]
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: rows,
        );
      },
    );
  }
}
