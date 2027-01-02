part of '../ui.dart';

// ---------------------------------------------------------------- 格式化

String fmtSpeed(double bytes) {
  if (bytes <= 0) return '0 B/s';
  if (bytes < 1024) return '${bytes.toStringAsFixed(0)} B/s';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB/s';
  final mb = kb / 1024;
  return '${mb.toStringAsFixed(2)} MB/s';
}

String fmtBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  if (bytes < 1024) return '$bytes B';
  final kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} KB';
  final mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} MB';
  return '${(mb / 1024).toStringAsFixed(2)} GB';
}

String fmtClock(int millis) {
  if (millis <= 0) return '—';
  final t = DateTime.fromMillisecondsSinceEpoch(millis);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

String fmtAgo(int millis) {
  if (millis <= 0) return L.s('未测');
  final seconds = DateTime.now()
      .difference(DateTime.fromMillisecondsSinceEpoch(millis))
      .inSeconds;
  if (seconds < 60) return L.f('{0}s 前', [seconds]);
  if (seconds < 3600) return L.f('{0}m 前', [seconds ~/ 60]);
  return L.f('{0}h 前', [seconds ~/ 3600]);
}

/// 累计运行时长：天/小时/分/秒按最大两项显示，避免卡片里文字过长。
String fmtUptime(int ms) {
  final total = ms <= 0 ? 0 : ms ~/ 1000;
  final days = total ~/ 86400;
  final hours = (total % 86400) ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = total % 60;
  if (days > 0) return L.f('{0}天{1}小时', [days, hours]);
  if (hours > 0) return L.f('{0}小时{1}分', [hours, minutes]);
  if (minutes > 0) return L.f('{0}分{1}秒', [minutes, seconds]);
  return L.f('{0}秒', [seconds]);
}

String shortenUrl(String url) {
  final text = url.replaceFirst(RegExp(r'^https?://'), '');
  return text.length > 44 ? '${text.substring(0, 44)}…' : text;
}

/// 从节点名里猜地区/线路前缀，用来给长列表分组。
/// 「🇭🇰 香港 01」→「香港」，「新加坡-02」→「新加坡」，「US-01」→「US」，
/// 认不出来的一律归到「其他」，不猜不编。
String regionOfNode(String name) {
  // 去掉国旗 emoji、旗帜符号和空白
  var text = name.replaceAll(
    RegExp(r'[\u{1F1E6}-\u{1F1FF}\u{1F300}-\u{1FAFF}]', unicode: true),
    '',
  );
  text = text.trim();
  if (text.isEmpty) return L.s('其他');
  // 开头的连续中文（最多 4 个字）当地区名
  final cjk = RegExp(r'^[\u4e00-\u9fa5]{1,4}').firstMatch(text);
  if (cjk != null) return cjk.group(0)!;
  // 否则取第一个分隔符之前的英文/数字串
  final token = text
      .split(RegExp(r'[\s\-_|·]+'))
      .firstWhere((t) => t.isNotEmpty, orElse: () => '');
  if (token.isEmpty) return L.s('其他');
  return token.length > 6 ? token.substring(0, 6) : token;
}

/// 按地区分组并保持原顺序（LinkedHashMap）
Map<String, List<String>> groupByRegion(List<String> names) {
  final out = <String, List<String>>{};
  for (final name in names) {
    out.putIfAbsent(regionOfNode(name), () => <String>[]).add(name);
  }
  return out;
}

// ---------------------------------------------------------------- 出口类型

/// 出口类型文案（用户 2026-12-28）：机房 / 住宅 / 移动网络 / 类型未知。
/// 判定完全照 ip-api 的 hosting / mobile / isp 字段，字段缺失就是「类型未知」，不猜。
/// 还没查（出口刚从兜底裸 IP 源拿到）显示「查询中」，与「未知」分开。
String exitKindText(InstMetrics m) {
  if (m.exitIp.isEmpty) return '';
  switch (m.exitKind) {
    case '机房':
      return L.s('机房');
    case '移动网络':
      return L.s('移动网络');
    case '住宅':
      return L.s('住宅');
    default:
      return m.exitOrgDone ? L.s('类型未知') : L.s('类型查询中');
  }
}

/// 出口归属的完整信息（悬停详情用）：ISP / ASN / 类型 / proxy 标记 / 参考说明
String exitOrgTip(InstMetrics m) {
  final lines = <String>[];
  if (m.exitIp.isNotEmpty) lines.add('${L.s('出口 IP')}：${ipDisplay(m.exitIp)}');
  if (m.exitIsp.isNotEmpty) lines.add('ISP：${m.exitIsp}');
  if (m.exitAsn.isNotEmpty) lines.add('ASN：${m.exitAsn}');
  if (m.exitIp.isNotEmpty) {
    lines.add('${L.s('类型')}：${exitKindText(m)}');
  }
  if (m.exitProxy) lines.add(L.s('IP 库标记为代理（proxy）'));
  lines.add(
    L.s('出口类型（机房 / 住宅 / 移动网络）来自 IP 数据库标注（ip-api），仅供参考，可能误判：广播 IP、住宅转售、数据库滞后。'),
  );
  return lines.join('\n');
}

// ---------------------------------------------------------------- 反馈

OverlayEntry? _toastEntry;
Timer? _toastTimer;

/// 轻提示：成功是浅底，失败是红底并带图标（错误不只靠颜色，还有图标 + 文案）
///
/// 以前用 ScaffoldMessenger.showSnackBar：SnackBar 画在 Scaffold 层，
/// 上面一盖对话框（编辑端口档案等）就只在对话框底部露一小条红边，
/// 等于被压在弹窗下面（用户 2026-12-30 07:44 截图）。
/// 现在直接挂到 root Overlay：不管开没开对话框都在最上层。
void toast(BuildContext context, String message, {bool error = false}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  try {
    _toastEntry?.remove();
  } catch (_) {}
  _toastEntry = null;
  _toastTimer?.cancel();
  final entry = OverlayEntry(
    builder: (ctx) {
      final bottom = MediaQuery.of(ctx).padding.bottom + 28;
      return Positioned(
        left: 0,
        right: 0,
        bottom: bottom,
        child: IgnorePointer(
          child: Center(
            child: Container(
              width: 460,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: error ? kErrorBar : kPanelSoft,
                borderRadius: BorderRadius.circular(MphRadius.lg),
              ),
              // 必须套一层 Material：root Overlay 下面没有 Material 祖先，
              // Text 会落到 MaterialApp 的兜底样式（_errorTextStyle：48px 等宽红字 +
              // 黄色双下划线），就是用户 08:2x 截图里 warning 底下那条黄线。
              child: Material(
                color: Colors.transparent,
                child: Row(
                  children: [
                    Icon(
                      error
                          ? Icons.error_outline_rounded
                          : Icons.check_circle_outline_rounded,
                      size: MphIcon.sm,
                      color: error ? Colors.white : kGreen,
                    ),
                    const SizedBox(width: MphSpace.sm),
                    Expanded(
                      child: Text(
                        message,
                        style: TextStyle(
                          color: error ? Colors.white : kText,
                          fontSize: MphTextSize.body,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
  overlay.insert(entry);
  _toastEntry = entry;
  _toastTimer = Timer(const Duration(seconds: 3), () {
    if (identical(_toastEntry, entry)) {
      _toastEntry = null;
      try {
        entry.remove();
      } catch (_) {
        // Overlay 已经随页面销毁：忽略
      }
    }
  });
}

/// 把异常翻成人话：去掉 Exception / 类名前缀，常见的网络、端口错误给出可操作的提示
String friendlyError(Object err) {
  var text = err is StateError ? err.message : err.toString();
  text = text.replaceFirst(
    RegExp(
      r'^(Exception|Error|Bad state|SocketException|HandshakeException|TimeoutException)[: ]+',
    ),
    '',
  );
  final lower = text.toLowerCase();
  if (lower.contains('address already in use') ||
      lower.contains('bind failed')) {
    return L.s('端口被别的程序占用了（可能是 Clash Verge 或其他代理），换一个端口再试');
  }
  if (lower.contains('nosuchfile') || lower.contains('no such file')) {
    return L.s('找不到文件，检查路径是否还存在');
  }
  if (lower.contains('timed out') || lower.contains('timeout')) {
    return L.s('连接超时：订阅地址或节点网络不通，稍后重试');
  }
  return text.isEmpty ? L.s('操作没成功，原因未知') : L.err(text);
}

/// 订阅信息条目（机场塞进节点列表的「剩余流量/套餐到期」这类伪节点）不是真节点
bool isInfoNode(String name) {
  final markers = [
    L.s('剩余流量'),
    L.s('套餐到期'),
    L.s('距离下次重置'),
    L.s('过期时间'),
    L.s('官网'),
    L.s('重置剩余'),
    'Traffic',
    'Expire',
  ];
  return markers.any(name.contains);
}

// ---------------------------------------------------------------- 右键菜单

/// 右键菜单里的一项
class MphMenuAction {
  const MphMenuAction(
    this.label,
    this.icon,
    this.onSelect, {
    this.danger = false,
    this.enabled = true,
  });

  final String label;
  final IconData icon;
  final VoidCallback onSelect;
  final bool danger;

  /// false = 只展示、点不动（灰掉）。第一个端口是兼容口，删除项要走这个。
  final bool enabled;
}

/// 在鼠标位置弹出一个统一风格的右键菜单（按回车/空格也能用，键盘可导航）
Future<void> showActionMenu(
  BuildContext context,
  Offset globalPosition,
  List<MphMenuAction> actions,
) async {
  if (actions.isEmpty) return;
  final overlay = Overlay.of(context).context.findRenderObject();
  final size = overlay is RenderBox ? overlay.size : const Size(1200, 800);
  final index = await showMenu<int>(
    context: context,
    color: kPanel,
    surfaceTintColor: Colors.transparent,
    elevation: 6,
    position: RelativeRect.fromRect(
      globalPosition & const Size(1, 1),
      Offset.zero & size,
    ),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(MphRadius.lg),
      side: BorderSide(color: kLine),
    ),
    items: [
      for (var i = 0; i < actions.length; i++)
        PopupMenuItem<int>(
          value: i,
          height: 34,
          enabled: actions[i].enabled,
          child: Row(
            children: [
              Icon(
                actions[i].icon,
                size: MphIcon.sm,
                color: !actions[i].enabled
                    ? kTextFaint
                    : (actions[i].danger ? kRed : kTextDim),
              ),
              const SizedBox(width: MphSpace.sm),
              Text(
                actions[i].label,
                style: TextStyle(
                  color: !actions[i].enabled
                      ? kTextFaint
                      : (actions[i].danger ? kRed : kText),
                  fontSize: MphTextSize.body,
                ),
              ),
            ],
          ),
        ),
    ],
  );
  if (index == null || index < 0 || index >= actions.length) return;
  if (!actions[index].enabled) return;
  actions[index].onSelect();
}

/// 给任意卡片/行套上右键菜单
class MphContextArea extends StatelessWidget {
  const MphContextArea({super.key, required this.actions, required this.child});

  final List<MphMenuAction> actions;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onSecondaryTapDown: (details) =>
          showActionMenu(context, details.globalPosition, actions),
      child: child,
    );
  }
}

// ---------------------------------------------------------------- 模式切换
class _ModeSwitch extends StatefulWidget {
  const _ModeSwitch({
    required this.single,
    required this.busy,
    required this.onMulti,
    required this.onSingle,
  });

  final bool single;
  final bool busy;
  final VoidCallback onMulti;
  final VoidCallback onSingle;

  @override
  State<_ModeSwitch> createState() => _ModeSwitchState();
}

/// 整组共用一个滑动指示器（Sliding Pill）：
/// 轨道里只有一个绝对定位的胶囊色块垫在按钮下层，悬停/选中时平滑滑到目标段，
/// 移出整条轨道滑回当前选中项；每段自己不再画悬停/选中底色。
class _ModeSwitchState extends State<_ModeSwitch> {
  int? _hovered;

  /// 与 web 端 cubic-bezier(0.22, 1, 0.36, 1) 一致的减速曲线
  static const Curve _curve = Cubic(0.22, 1, 0.36, 1);
  static const Duration _dur = Duration(milliseconds: 250);
  static const double _segW = 96;
  static const double _gap = 2;

  /// 按文字实际宽度撑开：日语「マルチインスタンス」「シングルポート」比中文长，
  /// 固定 96 会让两段文字互相叠在一起（用户 2027-01-02 实测）。
  double _segWidth(BuildContext context, String label) {
    final tp = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          fontSize: MphTextSize.button,
          fontWeight: FontWeight.w600,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final need = tp.width + 15 + MphSpace.s6 + 28;
    return need > _segW ? need.ceilToDouble() : _segW;
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.single ? 1 : 0;
    final target = _hovered ?? selected;
    final onSelected = target == selected;
    final enabled = !widget.busy;
    final multiLabel = L.t('多实例', hant: '多實例', en: 'Multi');
    final singleLabel = L.t('单端口', hant: '單埠', en: 'Single');
    final multiW = _segWidth(context, multiLabel);
    final singleW = _segWidth(context, singleLabel);
    return MouseRegion(
      onExit: (_) {
        if (_hovered != null) setState(() => _hovered = null);
      },
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: kPanelSoft,
          borderRadius: BorderRadius.circular(MphRadius.pill),
          border: Border.all(color: kLine),
        ),
        child: Stack(
          children: [
            AnimatedPositioned(
              duration: _dur,
              curve: _curve,
              left: target == 0 ? 0 : multiW + _gap,
              top: 0,
              bottom: 0,
              width: target == 0 ? multiW : singleW,
              child: IgnorePointer(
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
                              kAccent.withValues(alpha: 0.08),
                            ]
                          : [kHover, kHover.withValues(alpha: 0.45)],
                    ),
                    borderRadius: BorderRadius.circular(MphRadius.pill),
                  ),
                ),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                MouseRegion(
                  onEnter: (_) {
                    if (_hovered != 0) setState(() => _hovered = 0);
                  },
                  child: _ModeSegment(
                    width: multiW,
                    label: multiLabel,
                    icon: Icons.grid_view_rounded,
                    selected: selected == 0,
                    enabled: enabled,
                    onTap: widget.onMulti,
                  ),
                ),
                const SizedBox(width: _gap),
                MouseRegion(
                  onEnter: (_) {
                    if (_hovered != 1) setState(() => _hovered = 1);
                  },
                  child: _ModeSegment(
                    width: singleW,
                    label: singleLabel,
                    icon: Icons.lens_blur_rounded,
                    selected: selected == 1,
                    enabled: enabled,
                    onTap: widget.onSingle,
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

/// 胶囊里的一段：自身不画任何背景，图标/文字颜色随选中与悬停变化
class _ModeSegment extends StatelessWidget {
  const _ModeSegment({
    required this.width,
    required this.label,
    required this.icon,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final double width;
  final String label;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _HoverHit(
      onTap: onTap,
      enabled: enabled && !selected,
      dim: false,
      focusRadius: MphRadius.pill,
      builder: (context, hovered, pressed) {
        final fg = selected ? kAccent : (hovered ? kText : kTextDim);
        return SizedBox(
          width: width,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: fg),
                const SizedBox(width: MphSpace.s6),
                Text(
                  label,
                  style: TextStyle(
                    color: fg,
                    fontSize: MphTextSize.button,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------- 出口国家

/// 出口国家：国旗徽章 + 国家名（只有代码时退化成代码文字）
class _CountryBadge extends StatelessWidget {
  const _CountryBadge({required this.code, this.name = '', this.plain = false});

  final String code;
  final String name;
  final bool plain;

  @override
  Widget build(BuildContext context) {
    final cc = code.trim().toUpperCase();
    if (cc.isEmpty && name.isEmpty) return const SizedBox.shrink();
    final flag = flagEmoji(cc);
    final mark = flag.isNotEmpty ? flag : cc;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (mark.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
            decoration: BoxDecoration(
              color: plain ? Colors.transparent : kPanelSoft,
              borderRadius: BorderRadius.circular(MphRadius.xs),
              border: plain ? null : Border.all(color: kLine),
            ),
            child: Text(
              mark,
              style: TextStyle(
                color: kText,
                fontSize: flag.isNotEmpty ? 12 : 10,
                height: 1.15,
                fontWeight: FontWeight.w700,
                letterSpacing: flag.isNotEmpty ? 0 : 0.4,
              ),
            ),
          ),
        if (name.isNotEmpty) ...[
          const SizedBox(width: MphSpace.s6),
          Text(name, style: TextStyle(color: kTextDim, fontSize: 12)),
        ],
      ],
    );
  }
}

// ---------------------------------------------------------------- 滚轮

/// 一格滚轮 = 一行（[step] 逻辑像素），连续滚动时按帧平滑跟随。
///
/// Flutter 桌面默认把一格滚轮直接换算成 144 逻辑像素、瞬移到位（40 高的列表
/// 一格就飞过三行多）。这里接管滚轮：
/// - 一格滚轮（|delta| >= 100）固定推进 [step] 一行，不看系统「每次滚几行」；
/// - 触摸板那种小增量按比例折算（40 逻辑像素 ≈ 一行），不会一点就跳一整行；
/// - 目标偏移累加到一个数上，由 Ticker 每帧向它靠拢 —— 连续滚动时不会像
///   animateTo 那样每来一个事件就重启一次缓动（重启的曲线一顿一顿、不丝滑）。
class MphWheelScroll extends StatefulWidget {
  const MphWheelScroll({
    super.key,
    required this.child,
    this.step = 40,
    this.controller,
    this.padding,
  });

  final Widget child;

  /// 一格滚轮推进的高度。列表传行高，卡片网格传卡片行高。
  final double step;

  final ScrollController? controller;

  /// 等同 SingleChildScrollView 的 padding。
  final EdgeInsetsGeometry? padding;

  @override
  State<MphWheelScroll> createState() => _MphWheelScrollState();
}

class _MphWheelScrollState extends State<MphWheelScroll>
    with SingleTickerProviderStateMixin {
  ScrollController? _own;
  ScrollController get _c => widget.controller ?? (_own ??= ScrollController());

  late final Ticker _ticker = createTicker(_onTick);

  /// 目标偏移：滚轮事件只改这个数，位移由 [_onTick] 逐步追上去。
  double _target = 0;

  @override
  void dispose() {
    _ticker.dispose();
    _own?.dispose();
    super.dispose();
  }

  void _onTick(Duration _) {
    if (!_c.hasClients) {
      _ticker.stop();
      return;
    }
    final pos = _c.position;
    final diff = _target - pos.pixels;
    if (diff.abs() < 0.5) {
      if (diff != 0) pos.jumpTo(_target);
      _ticker.stop();
      return;
    }
    // 指数跟随：每帧走剩余距离的 32%，但单帧不超过 200px（不跳），
    // 也不小于 0.5px（不然尾巴拖很久）。
    var step = diff * 0.32;
    if (step.abs() > 200) step = step.isNegative ? -200 : 200;
    if (step.abs() < 0.5) step = step.isNegative ? -0.5 : 0.5;
    final next = (pos.pixels + step).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    if ((next - pos.pixels).abs() < 0.1) {
      _ticker.stop();
      return;
    }
    pos.jumpTo(next);
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final dy = event.scrollDelta.dy;
    if (dy == 0 || !_c.hasClients) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      final pos = _c.position;
      if (!_ticker.isActive) _target = pos.pixels;
      // 一格滚轮（120 或系统设成 3 行时的 360）都只算一行；
      // 触摸板的小增量按 40 像素一行折算。
      final lines = dy.abs() >= 100 ? dy.sign : dy / 40.0;
      _target = (_target + lines * widget.step).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      if (!_ticker.isActive) _ticker.start();
    });
  }

  @override
  Widget build(BuildContext context) {
    // 内容至少撑满视口：Listener 的命中范围跟着到整个可视区，
    // 光标落在卡片留白/滚动条空槽上也不会把滚轮漏给外层页面。
    return LayoutBuilder(
      builder: (context, cons) => SingleChildScrollView(
        controller: _c,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerSignal: _onPointerSignal,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: cons.maxWidth.isFinite ? cons.maxWidth : 0,
              minHeight: cons.maxHeight.isFinite ? cons.maxHeight : 0,
            ),
            child: widget.padding == null
                ? widget.child
                : Padding(padding: widget.padding!, child: widget.child),
          ),
        ),
      ),
    );
  }
}
