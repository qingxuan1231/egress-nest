part of '../ui.dart';

/// 进程枚举的取数函数（可注入，测试不真的去跑 PowerShell）
typedef ProcLoader = Future<List<ProcEntry>> Function();

/// 打开进程选择器，返回选中的进程名（如 `chrome.exe`）；取消返回 null。
///
/// 为什么要这个：软件规则的 `PROCESS-NAME` 只认可执行文件名，
/// 手抄 exe 名十有八九抄错（Chrome 是 chrome.exe、Edge 是 msedge.exe、
/// Electron 应用一堆 xxx Helper.exe），抄错就等于这条规则永远不命中。
Future<List<String>?> showProcessPicker(
  BuildContext context, {
  List<String> initial = const <String>[],
  ProcLoader? loader,
}) {
  return showDialog<List<String>>(
    context: context,
    barrierDismissible: true,
    builder: (_) => _ProcessPickerDialog(initial: initial, loader: loader),
  );
}

class _ProcessPickerDialog extends StatefulWidget {
  const _ProcessPickerDialog({required this.initial, this.loader});

  final List<String> initial;
  final ProcLoader? loader;

  @override
  State<_ProcessPickerDialog> createState() => _ProcessPickerDialogState();
}

class _ProcessPickerDialogState extends State<_ProcessPickerDialog> {
  final TextEditingController _search = TextEditingController();
  late final Set<String> _picked = widget.initial
      .map((name) => name.trim())
      .where((name) => name.isNotEmpty)
      .toSet();
  final Set<String> _open = <String>{};

  List<ProcEntry>? _all;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await (widget.loader ?? ProcList.load)();
      if (!mounted) return;
      setState(() {
        _all = list;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  void _toggle(String name) {
    setState(() {
      if (_picked.contains(name)) {
        _picked.remove(name);
      } else {
        _picked.add(name);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final groups = _all == null
        ? const <ProcGroup>[]
        : ProcList.group(_all!, query: _search.text);
    final totalProcs = _all?.length ?? 0;
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
      contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
      actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
      title: Row(
        children: [
          Icon(Icons.apps_rounded, size: 18, color: kAccent),
          const SizedBox(width: MphSpace.sm),
          Text(L.s('选择进程'), style: TextStyle(color: kText, fontSize: 16.5)),
          const SizedBox(width: MphSpace.sm),
          _Tag(
            text: _picked.isEmpty
                ? L.s('未选择')
                : L.f('已选 {0} 个', [_picked.length]),
            color: _picked.isEmpty ? kIdle : kAccent,
            icon: Icons.check_circle_outline_rounded,
          ),
          const Spacer(),
          Text(
            totalProcs == 0 ? '' : L.f('{0} 个进程', [totalProcs]),
            style: TextStyle(color: kTextFaint, fontSize: MphTextSize.micro),
          ),
        ],
      ),
      content: SizedBox(
        // 固定长宽：选择器不随内容长短跳动（和下拉/母框的规矩一致）
        width: 720,
        height: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _search,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    style: TextStyle(color: kText, fontSize: MphTextSize.body),
                    decoration: InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(
                        Icons.search_rounded,
                        size: 17,
                        color: kTextFaint,
                      ),
                      prefixIconConstraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                      hintText: L.s('搜索进程名 / 窗口标题 / 路径 / PID'),
                      hintStyle: TextStyle(
                        color: kTextFaint,
                        fontSize: MphTextSize.caption,
                      ),
                      filled: true,
                      fillColor: kPanelSoft,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: MphSpace.s10,
                        vertical: 11,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(MphRadius.field),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(MphRadius.field),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(MphRadius.field),
                        borderSide: BorderSide(
                          color: kAccent.withValues(alpha: 0.6),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: MphSpace.s6),
                _GhostButton(
                  label: L.s('刷新'),
                  icon: Icons.refresh_rounded,
                  loading: _loading,
                  onTap: _reload,
                ),
              ],
            ),
            const SizedBox(height: MphSpace.s6),
            Expanded(child: _body(groups)),
            const SizedBox(height: MphSpace.s6),
            Row(
              children: [
                Icon(Icons.info_outline_rounded, size: 13, color: kTextFaint),
                const SizedBox(width: MphSpace.xs),
                Expanded(
                  child: Text(
                    L.s('生成 PROCESS-NAME 规则；PAC 不按进程分流'),
                    style: TextStyle(
                      color: kTextFaint,
                      fontSize: MphTextSize.micro,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        _GhostButton(
          label: L.s('取消'),
          icon: Icons.close_rounded,
          onTap: () => Navigator.of(context).pop(),
        ),
        _PrimaryButton(
          label: _picked.isEmpty
              ? L.s('确定')
              : L.f('填入 {0} 个', [_picked.length]),
          icon: Icons.check_rounded,
          enabled: _picked.isNotEmpty,
          onTap: () => Navigator.of(context).pop(_picked.toList()),
        ),
      ],
    );
  }

  Widget _body(List<ProcGroup> groups) {
    if (_loading) {
      return MphStateView(
        kind: MphStateKind.loading,
        compact: true,
        title: L.s('正在枚举进程…'),
        message: L.s('第一次会顺带抽取应用图标，可能要一两秒'),
      );
    }
    if (_error != null) {
      return MphStateView(
        kind: MphStateKind.error,
        compact: true,
        title: L.s('枚举进程失败'),
        message: _error,
        actionLabel: L.s('重试'),
        onAction: _reload,
      );
    }
    if (groups.isEmpty) {
      return MphStateView(
        kind: MphStateKind.empty,
        compact: true,
        title: L.s('没有匹配的进程'),
        message: _search.text.trim().isEmpty
            ? L.s('系统里一个进程都没读到，点刷新再试')
            : L.s('换个关键字：进程名、窗口标题、路径或 PID 都能搜'),
      );
    }
    return Scrollbar(
      thickness: 6,
      radius: const Radius.circular(3),
      child: ListView.builder(
        padding: const EdgeInsets.only(right: MphSpace.s6),
        itemCount: groups.length,
        itemBuilder: (context, index) {
          final group = groups[index];
          final opened = _open.contains(group.key);
          final checked = _picked.contains(group.name);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _groupRow(group, opened: opened, checked: checked),
              if (opened)
                for (final proc in group.procs)
                  _procRow(proc, checked: checked),
            ],
          );
        },
      ),
    );
  }

  /// 组行：图标 + 应用名 + 进程数 + 路径；点行选中，点箭头展开子进程
  Widget _groupRow(
    ProcGroup group, {
    required bool opened,
    required bool checked,
  }) {
    final multi = group.procs.length > 1;
    return InkWell(
      onTap: () => _toggle(group.name),
      borderRadius: BorderRadius.circular(MphRadius.sm),
      hoverColor: kHover,
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: MphSpace.s6),
        decoration: BoxDecoration(
          color: checked ? kAccent.withValues(alpha: 0.10) : Colors.transparent,
          borderRadius: BorderRadius.circular(MphRadius.sm),
        ),
        child: Row(
          children: [
            _ProcIcon(path: group.icon, label: group.label),
            const SizedBox(width: MphSpace.s10),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          group.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: kText,
                            fontSize: MphTextSize.body,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: MphSpace.s6),
                      Text(
                        group.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: kTextDim,
                          fontSize: MphTextSize.micro,
                          fontFamily: MphFont.mono,
                        ),
                      ),
                      if (multi) ...[
                        const SizedBox(width: MphSpace.s6),
                        _Tag(
                          text: L.f('{0} 个进程', [group.procs.length]),
                          color: kIdle,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 1),
                  Text(
                    group.path.isEmpty ? L.s('路径不可读（可能是提权进程）') : group.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: kTextFaint,
                      fontSize: MphTextSize.micro,
                    ),
                  ),
                ],
              ),
            ),
            if (multi)
              _IconAction(
                icon: opened
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                tip: opened ? L.s('收起这个应用的具体进程') : L.s('展开看具体进程（PID/窗口标题）'),
                onTap: () {
                  setState(() {
                    if (opened) {
                      _open.remove(group.key);
                    } else {
                      _open.add(group.key);
                    }
                  });
                },
              )
            else
              const SizedBox(width: MphSpace.s6),
            SizedBox(
              width: 26,
              height: 26,
              child: Checkbox(
                value: checked,
                onChanged: (_) => _toggle(group.name),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ),
            const SizedBox(width: MphSpace.xs),
          ],
        ),
      ),
    );
  }

  /// 子进程行：PID + 窗口标题 + 路径。PROCESS-NAME 按名字命中，
  /// 所以子进程勾选和组勾选是同一个名字（界面上如实说明）。
  Widget _procRow(ProcEntry proc, {required bool checked}) {
    return Padding(
      padding: const EdgeInsets.only(left: 34, bottom: 1),
      child: InkWell(
        onTap: () => _toggle(proc.name),
        borderRadius: BorderRadius.circular(MphRadius.sm),
        hoverColor: kHover,
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: MphSpace.s6),
          child: Row(
            children: [
              Icon(
                Icons.subdirectory_arrow_right_rounded,
                size: 13,
                color: kTextFaint,
              ),
              const SizedBox(width: MphSpace.s6),
              Text(
                'PID ${proc.pid}',
                style: TextStyle(
                  color: kTextDim,
                  fontSize: MphTextSize.micro,
                  fontFamily: MphFont.mono,
                ),
              ),
              const SizedBox(width: MphSpace.sm),
              Expanded(
                child: Text(
                  proc.title.isEmpty ? L.s('（无窗口）') : proc.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: proc.title.isEmpty ? kTextFaint : kText,
                    fontSize: MphTextSize.micro,
                  ),
                ),
              ),
              const SizedBox(width: MphSpace.s6),
              SizedBox(
                width: 22,
                height: 22,
                child: Checkbox(
                  value: checked,
                  onChanged: (_) => _toggle(proc.name),
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 应用图标：拿到 exe 图标就显示，拿不到回落成首字母方块（不假装有图标）
class _ProcIcon extends StatelessWidget {
  const _ProcIcon({required this.path, required this.label});

  final String path;
  final String label;

  /// 固定 26：选择器行高固定 52，图标不跟着内容浮动
  static const double size = 26;

  @override
  Widget build(BuildContext context) {
    final letter = _fallback();
    if (path.isEmpty) return letter;
    final file = File(path);
    if (!file.existsSync()) return letter;
    return ClipRRect(
      borderRadius: BorderRadius.circular(MphRadius.xs),
      child: Image.file(
        file,
        width: size,
        height: size,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, _, _) => letter,
      ),
    );
  }

  Widget _fallback() {
    final runes = label.runes;
    final text = runes.isEmpty
        ? '?'
        : String.fromCharCode(runes.first).toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: kAccent.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(MphRadius.xs),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: kAccent,
          fontSize: size * 0.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
