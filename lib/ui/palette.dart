part of '../ui.dart';

/// Ctrl+K 命令面板：切页、启停端口、打开设置。
/// 键盘：↑↓ 选择、回车执行、Esc 关闭；鼠标点也行。
Future<void> showCommandPalette(
  BuildContext context,
  AppState state, {
  required void Function(int tab) goTab,
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.45),
    builder: (ctx) => _CommandPalette(state: state, goTab: goTab),
  );
}

class _CommandItem {
  const _CommandItem(this.label, this.hint, this.icon, this.run);

  final String label;
  final String hint;
  final IconData icon;
  final Future<void> Function() run;
}

class _CommandPalette extends StatefulWidget {
  const _CommandPalette({required this.state, required this.goTab});

  final AppState state;
  final void Function(int tab) goTab;

  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  final TextEditingController _query = TextEditingController();
  final FocusNode _focus = FocusNode(debugLabel: 'palette');
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _query.addListener(() => setState(() => _index = 0));
  }

  @override
  void dispose() {
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  List<_CommandItem> get _all {
    final state = widget.state;
    final items = <_CommandItem>[
      _CommandItem(
        L.s('总览'),
        L.s('页面 · Ctrl+1'),
        Icons.space_dashboard_rounded,
        () async => widget.goTab(0),
      ),
      _CommandItem(
        L.s('流量'),
        L.s('页面 · Ctrl+2'),
        Icons.stacked_line_chart_rounded,
        () async => widget.goTab(1),
      ),
      _CommandItem(
        L.s('测速'),
        L.s('页面 · Ctrl+3'),
        Icons.speed_rounded,
        () async => widget.goTab(2),
      ),
      _CommandItem(
        L.s('订阅'),
        L.s('页面 · Ctrl+4'),
        Icons.inbox_rounded,
        () async => widget.goTab(3),
      ),
      _CommandItem(
        L.s('规则 / 分流'),
        L.s('页面 · Ctrl+5'),
        Icons.alt_route_rounded,
        () async => widget.goTab(4),
      ),
      _CommandItem(
        L.s('连接'),
        L.s('页面 · Ctrl+6'),
        Icons.hub_rounded,
        () async => widget.goTab(5),
      ),
      _CommandItem(
        L.s('设置'),
        L.s('页面 · Ctrl+7'),
        Icons.tune_rounded,
        () async => widget.goTab(6),
      ),
      _CommandItem(
        L.s('关于'),
        L.s('页面 · Ctrl+8'),
        Icons.info_rounded,
        () async => widget.goTab(7),
      ),
    ];
    if (state.singleMode) {
      items.add(
        state.singleRunning
            ? _CommandItem(
                L.s('停止单端口'),
                'F5',
                Icons.stop_rounded,
                state.stopSingle,
              )
            : _CommandItem(
                L.s('启动单端口'),
                'F5',
                Icons.play_arrow_rounded,
                state.startSingle,
              ),
      );
    } else {
      items
        ..add(
          _CommandItem(
            L.s('全部启动'),
            'F5',
            Icons.play_arrow_rounded,
            state.startAll,
          ),
        )
        ..add(
          _CommandItem(L.s('全部停止'), 'F5', Icons.stop_rounded, state.stopAll),
        );
    }
    for (final inst in state.store.instances) {
      final running = state.runtimeOf(inst.id).running;
      items.add(
        running
            ? _CommandItem(
                L.f('停止 {0}', [inst.name]),
                L.f('端口 {0}', [inst.port]),
                Icons.stop_rounded,
                () => state.stopInstance(inst.id),
              )
            : _CommandItem(
                L.f('启动 {0}', [inst.name]),
                L.f('端口 {0}', [inst.port]),
                Icons.play_arrow_rounded,
                () => state.startInstance(inst.id),
              ),
      );
    }
    return items;
  }

  List<_CommandItem> get _filtered {
    final q = _query.text.trim().toLowerCase();
    if (q.isEmpty) return _all;
    return _all
        .where(
          (item) =>
              item.label.toLowerCase().contains(q) ||
              item.hint.toLowerCase().contains(q),
        )
        .toList(growable: false);
  }

  Future<void> _run(_CommandItem item) async {
    Navigator.of(context).pop();
    try {
      await item.run();
    } catch (err) {
      if (mounted) toast(context, friendlyError(err), error: true);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final items = _filtered;
    if (items.isEmpty) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(() => _index = (_index + 1) % items.length);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(() => _index = (_index - 1 + items.length) % items.length);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      _run(items[_index.clamp(0, items.length - 1)]);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final items = _filtered;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 460),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                MphSpace.md,
                MphSpace.sm,
                MphSpace.md,
                0,
              ),
              child: TextField(
                controller: _query,
                focusNode: _focus,
                autofocus: true,
                onSubmitted: (_) {
                  if (items.isNotEmpty)
                    _run(items[_index.clamp(0, items.length - 1)]);
                },
                style: TextStyle(color: kText, fontSize: 13),
                decoration: _decoration('').copyWith(
                  filled: false,
                  border: InputBorder.none,
                  hintText: L.s('搜索页面、端口或操作…'),
                  hintStyle: TextStyle(color: kTextFaint, fontSize: 13),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    size: MphIcon.sm,
                    color: kTextDim,
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 30,
                    minHeight: 30,
                  ),
                  suffixIcon: Text(
                    'Esc',
                    style: TextStyle(color: kTextFaint, fontSize: 9.5),
                  ),
                  suffixIconConstraints: const BoxConstraints(minWidth: 30),
                ),
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: Focus(
                onKeyEvent: _onKey,
                child: items.isEmpty
                    ? MphStateView(
                        kind: MphStateKind.empty,
                        compact: true,
                        title: L.s('没有匹配的命令'),
                        message: L.s('换个关键词，或按 Esc 关掉'),
                      )
                    : ListView.builder(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(
                          vertical: MphSpace.xs,
                        ),
                        itemExtent: 38,
                        itemCount: items.length,
                        itemBuilder: (context, index) {
                          final item = items[index];
                          final active = index == _index;
                          return MouseRegion(
                            onEnter: (_) => setState(() => _index = index),
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => _run(item),
                              child: Container(
                                margin: const EdgeInsets.symmetric(
                                  horizontal: MphSpace.s6,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: MphSpace.sm,
                                ),
                                decoration: BoxDecoration(
                                  color: active
                                      ? kAccent.withValues(alpha: 0.14)
                                      : null,
                                  borderRadius: BorderRadius.circular(
                                    MphRadius.md,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      item.icon,
                                      size: MphIcon.sm,
                                      color: active ? kAccent : kTextDim,
                                    ),
                                    const SizedBox(width: MphSpace.s10),
                                    Expanded(
                                      child: Text(
                                        item.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: kText,
                                          fontSize: MphTextSize.bodyLarge,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      item.hint,
                                      style: TextStyle(
                                        color: kTextFaint,
                                        fontSize: MphTextSize.micro,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
