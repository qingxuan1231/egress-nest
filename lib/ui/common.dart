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
  if (m.exitIp.isNotEmpty) lines.add('${L.s('出口 IP')}：${m.exitIp}');
  if (m.exitIsp.isNotEmpty) lines.add('ISP：${m.exitIsp}');
  if (m.exitAsn.isNotEmpty) lines.add('ASN：${m.exitAsn}');
  if (m.exitIp.isNotEmpty) {
    lines.add('${L.s('类型')}：${exitKindText(m)}');
  }
  if (m.exitProxy) lines.add(L.s('IP 库标记为代理（proxy）'));
  lines.add(
    L.s(
      '出口类型（机房 / 住宅 / 移动网络）来自 IP 数据库标注（ip-api），仅供参考，可能误判：广播 IP、住宅转售、数据库滞后。',
    ),
  );
  return lines.join('\n');
}

// ---------------------------------------------------------------- 反馈

/// 轻提示：成功是浅底，失败是红底并带图标（错误不只靠颜色，还有图标 + 文案）
void toast(BuildContext context, String message, {bool error = false}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Row(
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
                ),
              ),
            ),
          ],
        ),
        backgroundColor: error ? kErrorBar : kPanelSoft,
        behavior: SnackBarBehavior.floating,
        width: 460,
        duration: const Duration(seconds: 3),
      ),
    );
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
  return text.isEmpty ? L.s('操作没成功，原因未知') : text;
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
class _ModeSwitch extends StatelessWidget {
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
  Widget build(BuildContext context) {
    // 自己画胶囊：选中块和文字用同一份内边距算出来，文字永远在块里
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: kPanelSoft,
        borderRadius: BorderRadius.circular(MphRadius.pill),
        border: Border.all(color: kLine),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ModeSegment(
            label: L.t('多实例', hant: '多實例', en: 'Multi'),
            icon: Icons.grid_view_rounded,
            selected: !single,
            enabled: !busy,
            onTap: onMulti,
          ),
          const SizedBox(width: 2),
          _ModeSegment(
            label: L.t('单端口', hant: '單埠', en: 'Single'),
            icon: Icons.lens_blur_rounded,
            selected: single,
            enabled: !busy,
            onTap: onSingle,
          ),
        ],
      ),
    );
  }
}

/// 胶囊里的一段：选中填色 + 文字同色，悬停有底色
class _ModeSegment extends StatelessWidget {
  const _ModeSegment({
    required this.label,
    required this.icon,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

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
        final bg = selected
            ? kAccent.withValues(alpha: 0.16)
            : (hovered ? kHover : Colors.transparent);
        final fg = selected ? kAccent : (hovered ? kText : kTextDim);
        return AnimatedContainer(
          duration: MphMotion.hover,
          padding: const EdgeInsets.symmetric(
            horizontal: MphSpace.md,
            vertical: 7,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(MphRadius.pill),
          ),
          child: Row(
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
