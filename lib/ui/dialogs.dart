part of '../ui.dart';

// ---------------------------------------------------------------- 滚动中的 hover

bool _hoverResyncScheduled = false;

/// 滚动更新后下一帧强制重算一次鼠标的 hover 命中。
/// MouseTracker 只在“帧结束”时按指针最后位置重算；List 快速滚动时行被复用，
/// 高亮会挂到已经跑到其它位置的行上（用户 08:14：悬浮效果跑到上面去了）。
/// 滚动时主动补一次 updateAllDevices，让高亮落在指针此刻下方的那一行。
void _scheduleHoverResync() {
  if (_hoverResyncScheduled) return;
  _hoverResyncScheduled = true;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _hoverResyncScheduled = false;
    try {
      RendererBinding.instance.mouseTracker.updateAllDevices();
    } catch (_) {
      // 窗口已销毁/无鼠标设备：忽略
    }
  });
}

Widget _hoverSyncOnScroll(Widget child) {
  return NotificationListener<ScrollNotification>(
    onNotification: (n) {
      if (n is ScrollUpdateNotification) _scheduleHoverResync();
      return false;
    },
    child: child,
  );
}

Future<void> showInstanceDialog(
  BuildContext context,
  AppState state, {
  Instance? instance,
}) async {
  // 端口预填：第一个档案用兼容口 7897（Moltskin 那类本机代理工具能直接扫到），
  // 被别的程序占着就顺延到 17890 起；之后的档案一律从 17890 往后排。
  final pick = instance == null
      ? await state.pickInstancePort()
      : (port: instance.port, note: '');
  if (!context.mounted) return;
  // 出站网卡下拉要用：60 秒内复用上次结果，不会每次点开都去跑 netsh
  await state.refreshNetworkInterfaces();
  if (!context.mounted) return;
  final nameCtl = TextEditingController(text: instance?.name ?? '');
  final portCtl = TextEditingController(text: '${pick.port}');
  final ctrlCtl = TextEditingController(
    text: '${instance?.ctrlPort ?? (pick.port + 1000)}',
  );
  final subCtl = TextEditingController(text: instance?.subscription ?? '');
  final noteCtl = TextEditingController(text: instance?.note ?? '');
  var mode = instance?.mode ?? 'rule';

  // 节点池选择：默认把所有订阅并成一个池（正好就是「一条订阅只导一次、节点共享」）
  final allIds = state.profiles.map((profile) => profile.id).toList();
  final poolIds = <String>{
    if (instance != null && instance.poolIds.isNotEmpty)
      ...instance.poolIds
    else if (instance == null)
      ...allIds,
  };
  // 选「整条订阅」就存「整条订阅」，不许再自作主张改回地区池。
  // 历史坑（真机反馈「选整条订阅会自动切成地区池」）：旧代码只要档案带 poolIds
  // 就把 sub 强制改成 region，于是每次打开对话框都显示成地区池，
  // 用户一保存「整条订阅」就被覆盖成地区池。这里只对坏数据兜底，正常存的 kind 原样尊重。
  var pickKind = instance?.pickKind ?? (allIds.isEmpty ? 'sub' : 'region');
  if (pickKind != 'region' && pickKind != 'node' && pickKind != 'sub') {
    pickKind = allIds.isEmpty ? 'sub' : 'region';
  }
  var pickValue = instance?.pickValue ?? '';
  var udp = instance?.udp ?? true;
  var autoStart = instance?.autoStart ?? false;
  var autoFailover = instance?.autoFailover ?? true;
  var pinned = instance?.pinned ?? false;
  var allowLan = instance?.allowLan ?? false;
  var ruleDomesticDirect = instance?.ruleDomesticDirect ?? false;
  var ruleAdBlock = instance?.ruleAdBlock ?? false;
  var streamRegion = instance?.streamRegion ?? '';
  // 规则来源三档 + 原规则跑哪条订阅（都随档案保存）
  var ruleSource = instance?.ruleSource ?? 'fixed';
  var ruleProfileId = instance?.ruleProfileId ?? '';
  // 出站网卡：'' = 跟随全局默认，'auto' = 这个口强制不绑，其它 = 网卡名
  var egressIface = instance?.egressInterface ?? '';
  final lanUserCtl = TextEditingController(text: instance?.lanUser ?? '');
  final lanPassCtl = TextEditingController(text: instance?.lanPass ?? '');
  final intervalCtl = TextEditingController(
    text: '${instance?.speedInterval ?? 0}',
  );
  final thresholdCtl = TextEditingController(
    text: '${instance?.delayThreshold ?? state.store.poolThreshold}',
  );

  final formKey = GlobalKey<FormState>();

  await showDialog<void>(
    context: context,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setLocal) {
          final editing = instance != null;
          final inScope = state.pool.nodes
              .where(
                (node) => poolIds.isEmpty || poolIds.contains(node.profileId),
              )
              .toList();
          final regions = <String, int>{};
          for (final node in inScope) {
            regions[node.region] = (regions[node.region] ?? 0) + 1;
          }
          final regionKeys = regions.keys.toList()
            ..sort((a, b) => (regions[b] ?? 0).compareTo(regions[a] ?? 0));
          if (pickKind == 'region' &&
              (pickValue.isEmpty || !regions.containsKey(pickValue))) {
            // 没选过地区 / 原来的地区没了：落到节点最多的地区，不让它变成空池
            pickValue = regionKeys.isEmpty ? '' : regionKeys.first;
          }
          return AlertDialog(
            title: Text(
              editing ? L.s('编辑端口档案') : L.s('新建端口档案'),
              style: TextStyle(color: kText, fontSize: 17),
            ),
            content: SizedBox(
              width: 600,
              child: Form(
                key: formKey,
                child: MphWheelScroll(
                  step: 40,
                  // 顶上留 8px 给浮动标签（否则第一行的「端口 / 控制端口」会被视口切掉半截），
                  // 右边留 14px 给滚动条——不留这两块滚动条会压在输入框和按钮上。
                  padding: const EdgeInsets.only(top: 8, right: 14),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _Field(
                              controller: nameCtl,
                              label: L.s('名称'),
                              hint: L.s('例如：云家宽-1'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            width: 128,
                            child: _Field(
                              controller: portCtl,
                              label: L.s('端口'),
                              hint: '17890',
                              keyboardType: TextInputType.number,
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            width: 128,
                            child: _Field(
                              controller: ctrlCtl,
                              label: L.s('控制端口'),
                              hint: '18890',
                              keyboardType: TextInputType.number,
                            ),
                          ),
                        ],
                      ),
                      if (pick.note.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: MphSpace.s6),
                          child: Text(
                            pick.note,
                            style: TextStyle(
                              color: kTextDim,
                              fontSize: MphTextSize.caption,
                            ),
                          ),
                        ),
                      const SizedBox(height: MphSpace.s10),
                      Text(
                        L.s('节点池（多条订阅只解析一次，各端口共用）'),
                        style: TextStyle(
                          color: kTextDim,
                          fontSize: MphTextSize.caption,
                        ),
                      ),
                      const SizedBox(height: MphSpace.s6),
                      if (state.profiles.isEmpty)
                        Text(
                          L.s('还没有订阅：先去「订阅」页添加，或留空做纯直连端口'),
                          style: TextStyle(
                            color: kTextFaint,
                            fontSize: MphTextSize.caption,
                          ),
                        )
                      else
                        Wrap(
                          spacing: MphSpace.s10,
                          runSpacing: MphSpace.xs,
                          children: [
                            for (final profile in state.profiles)
                              _PoolSourceChip(
                                label: subDisplay(profile.name),
                                count: inScope
                                    .where((n) => n.profileId == profile.id)
                                    .length,
                                selected: poolIds.contains(profile.id),
                                onTap: () {
                                  setLocal(() {
                                    if (poolIds.contains(profile.id)) {
                                      poolIds.remove(profile.id);
                                    } else {
                                      poolIds.add(profile.id);
                                    }
                                  });
                                },
                              ),
                          ],
                        ),
                      const SizedBox(height: MphSpace.s10),
                      Row(
                        children: [
                          Text(
                            L.s('选择方式'),
                            style: TextStyle(
                              color: kTextDim,
                              fontSize: MphTextSize.caption,
                            ),
                          ),
                          const SizedBox(width: MphSpace.s10),
                          _PickKindChip(
                            label: L.s('地区池'),
                            active: pickKind == 'region',
                            onTap: () => setLocal(() => pickKind = 'region'),
                          ),
                          const SizedBox(width: MphSpace.s6),
                          _PickKindChip(
                            label: L.s('单个节点'),
                            active: pickKind == 'node',
                            onTap: () => setLocal(() => pickKind = 'node'),
                          ),
                          const SizedBox(width: MphSpace.s6),
                          _PickKindChip(
                            label: L.s('整条订阅'),
                            active: pickKind == 'sub',
                            onTap: () => setLocal(() => pickKind = 'sub'),
                          ),
                        ],
                      ),
                      const SizedBox(height: MphSpace.sm),
                      if (pickKind == 'region')
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              L.s('地区（自动在同地区内选延迟最低的）'),
                              style: TextStyle(color: kTextFaint, fontSize: 11),
                            ),
                            const SizedBox(height: MphSpace.xs),
                            MphSelect<String>(
                              value: pickValue,
                              placeholder: L.s('选择一个地区池'),
                              options: [
                                for (final key in regionKeys)
                                  MphOption(
                                    key,
                                    regionLabel(key),
                                    hint: L.f('{0} 个节点', [regions[key]]),
                                  ),
                              ],
                              onChanged: (value) =>
                                  setLocal(() => pickValue = value),
                            ),
                          ],
                        )
                      else if (pickKind == 'node')
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            alignment: Alignment.centerLeft,
                            side: BorderSide(color: kLine),
                            padding: const EdgeInsets.symmetric(
                              horizontal: MphSpace.md,
                              vertical: MphSpace.md,
                            ),
                          ),
                          onPressed: () async {
                            final picked = await _pickPoolNode(
                              ctx,
                              state,
                              poolIds.toList(),
                              pickValue,
                            );
                            if (picked != null) {
                              setLocal(() => pickValue = picked);
                            }
                          },
                          icon: Icon(
                            Icons.search_rounded,
                            size: MphIcon.sm,
                            color: kTextDim,
                          ),
                          label: Text(
                            pickValue.isEmpty
                                ? L.s('选择节点（可搜索）')
                                : taiwanSafe(pickValue),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: pickValue.isEmpty ? kTextFaint : kText,
                            ),
                          ),
                        )
                      else
                        Text(
                          L.s('全部节点进 PROXY 组，默认第一个'),
                          style: TextStyle(
                            color: kTextFaint,
                            fontSize: MphTextSize.caption,
                          ),
                        ),
                      const SizedBox(height: MphSpace.s10),
                      // 规则来源三档（用户 2026-12-27 18:42 定版）：
                      // 固定出口（默认，可绑 MuseIsle）/ 原规则（跑订阅规则，出口不固定）/ 自定义规则集
                      Text(
                        L.s('规则来源'),
                        style: TextStyle(
                          color: kTextDim,
                          fontSize: MphTextSize.caption,
                        ),
                      ),
                      const SizedBox(height: MphSpace.s6),
                      Wrap(
                        spacing: MphSpace.s6,
                        runSpacing: MphSpace.xs,
                        children: [
                          _PickKindChip(
                            label: L.s('固定出口（默认）'),
                            active: ruleSource == 'fixed',
                            onTap: () => setLocal(() => ruleSource = 'fixed'),
                          ),
                          _PickKindChip(
                            label: L.s('原规则（订阅策略组）'),
                            active: ruleSource == 'original',
                            onTap: () =>
                                setLocal(() => ruleSource = 'original'),
                          ),
                          _PickKindChip(
                            label: L.s('自定义规则集'),
                            active: ruleSource == 'custom',
                            onTap: () => setLocal(() => ruleSource = 'custom'),
                          ),
                        ],
                      ),
                      const SizedBox(height: MphSpace.xs),
                      Text(
                        ruleSource == 'original'
                            ? L.s('跑订阅原规则，出口不固定')
                            : ruleSource == 'custom'
                            ? L.s('跑内置直连/拦截规则，出口同本口')
                            : L.s('只走本口地区节点，出口固定可预测'),
                        style: TextStyle(
                          color: kTextFaint,
                          fontSize: MphTextSize.caption,
                        ),
                      ),
                      if (ruleSource == 'original') ...[
                        const SizedBox(height: MphSpace.s6),
                        MphSelect<String>(
                          value: ruleProfileId,
                          placeholder: L.s('选择跑哪条订阅的整包规则'),
                          options: [
                            for (final profile in state.profiles)
                              MphOption(
                                profile.id,
                                L.f('{0} · {1} 条规则 / {2} 组', [
                                  subDisplay(profile.name),
                                  '${profile.ruleCount}',
                                  '${profile.groupCount}',
                                ]),
                              ),
                          ],
                          onChanged: (value) =>
                              setLocal(() => ruleProfileId = value),
                        ),
                        if (ruleProfileId.isNotEmpty)
                          () {
                            SubProfile? picked;
                            for (final profile in state.profiles) {
                              if (profile.id == ruleProfileId) picked = profile;
                            }
                            final pkg = state.packageOfProfile(picked);
                            if (pkg.ok && !pkg.hasRules) {
                              return Padding(
                                padding: const EdgeInsets.only(
                                  top: MphSpace.xs,
                                ),
                                child: Text(
                                  L.s('这条订阅没有 rules，原规则模式起不来'),
                                  style: TextStyle(
                                    color: kRed,
                                    fontSize: MphTextSize.caption,
                                  ),
                                ),
                              );
                            }
                            return const SizedBox.shrink();
                          }(),
                      ],
                      const SizedBox(height: MphSpace.s10),
                      MphFold(
                        storageKey: 'dlg.inst.adv',
                        title: L.s('高级（UDP / 自启 / 自动切换 / 测速）'),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: MphSpace.sm,
                              runSpacing: MphSpace.xs,
                              children: [
                                _PickKindChip(
                                  label: 'UDP',
                                  active: udp,
                                  onTap: () => setLocal(() => udp = !udp),
                                ),
                                _PickKindChip(
                                  label: L.s('开机自启'),
                                  active: autoStart,
                                  onTap: () =>
                                      setLocal(() => autoStart = !autoStart),
                                ),
                                _PickKindChip(
                                  label: L.s('断线自动切换'),
                                  active: autoFailover,
                                  onTap: () => setLocal(
                                    () => autoFailover = !autoFailover,
                                  ),
                                ),
                                _PickKindChip(
                                  label: L.s('钉住当前节点'),
                                  active: pinned,
                                  onTap: () => setLocal(() => pinned = !pinned),
                                ),
                              ],
                            ),
                            const SizedBox(height: MphSpace.sm),
                            Row(
                              children: [
                                SizedBox(
                                  width: 82,
                                  child: Text(
                                    L.s('内核模式'),
                                    style: TextStyle(
                                      color: kTextFaint,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: MphSelect<String>(
                                    value: mode,
                                    options: [
                                      MphOption('rule', L.s('规则')),
                                      MphOption('global', L.s('全局')),
                                      MphOption('direct', L.s('直连')),
                                    ],
                                    onChanged: (value) =>
                                        setLocal(() => mode = value),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: MphSpace.sm),
                            Row(
                              children: [
                                Expanded(
                                  child: _Field(
                                    controller: thresholdCtl,
                                    label: L.s('延迟阈值（毫秒）'),
                                    hint: '800',
                                    keyboardType: TextInputType.number,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: _Field(
                                    controller: intervalCtl,
                                    label: L.s('测速间隔（秒，0=关）'),
                                    hint: '0',
                                    keyboardType: TextInputType.number,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: MphSpace.xs),
                            Text(
                              L.f('留 0 用全局值（{0}s / {1}ms / {2}s）', [
                                state.store.poolInterval,
                                state.store.poolThreshold,
                                state.store.poolCooldown,
                              ]),
                              style: TextStyle(
                                color: kTextFaint,
                                fontSize: MphTextSize.micro,
                              ),
                            ),
                            const Divider(height: MphSpace.xl),
                            // 局域网共享：默认关；开了必须留认证，否则同网段谁都能用
                            Wrap(
                              spacing: MphSpace.sm,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _PickKindChip(
                                  label: L.s('局域网共享'),
                                  active: allowLan,
                                  onTap: () =>
                                      setLocal(() => allowLan = !allowLan),
                                ),
                                Text(
                                  allowLan
                                      ? L.f('已开启：同网段设备可用 本机IP:{0} 连接，请务必填账号', [
                                          portCtl.text,
                                        ])
                                      : L.s('默认关闭：只绑 127.0.0.1，别的机器连不上'),
                                  style: TextStyle(
                                    color: allowLan ? kRed : kTextFaint,
                                    fontSize: MphTextSize.micro,
                                  ),
                                ),
                              ],
                            ),
                            if (allowLan)
                              Padding(
                                padding: const EdgeInsets.only(
                                  top: MphSpace.sm,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: _Field(
                                        controller: lanUserCtl,
                                        label: L.s('认证用户名'),
                                        hint: L.s('例如 mph'),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: _Field(
                                        controller: lanPassCtl,
                                        label: L.s('认证密码'),
                                        hint: L.s('自己定一个'),
                                        obscure: true,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            const Divider(height: MphSpace.xl),
                            // 常用规则集：三个开关直接写进这个端口的内核规则
                            Wrap(
                              spacing: MphSpace.sm,
                              runSpacing: MphSpace.xs,
                              children: [
                                _PickKindChip(
                                  label: L.s('国内直连'),
                                  active: ruleDomesticDirect,
                                  onTap: () => setLocal(
                                    () => ruleDomesticDirect =
                                        !ruleDomesticDirect,
                                  ),
                                ),
                                _PickKindChip(
                                  label: L.s('广告拦截'),
                                  active: ruleAdBlock,
                                  onTap: () => setLocal(
                                    () => ruleAdBlock = !ruleAdBlock,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: MphSpace.sm),
                            Row(
                              children: [
                                SizedBox(
                                  width: 130,
                                  child: Text(
                                    L.s('流媒体地区池'),
                                    style: TextStyle(
                                      color: kTextFaint,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: MphSelect<String>(
                                    value: streamRegion,
                                    placeholder: L.s('不启用'),
                                    options: [
                                      MphOption('', L.s('不启用')),
                                      for (final key in regionKeys)
                                        MphOption(
                                          key,
                                          regionLabel(key),
                                          hint: L.f('{0} 个节点', [regions[key]]),
                                        ),
                                    ],
                                    onChanged: (value) =>
                                        setLocal(() => streamRegion = value),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: MphSpace.sm),
                            // 出站网卡：只决定这个端口从哪块网卡出去，不改分流规则
                            Row(
                              children: [
                                SizedBox(
                                  width: 130,
                                  child: Text(
                                    L.s('出站网卡'),
                                    style: TextStyle(
                                      color: kTextFaint,
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: MphSelect<String>(
                                    value: egressIface,
                                    placeholder: L.s('自动'),
                                    options: [
                                      MphOption(
                                        '',
                                        L.f('跟随全局（{0}）', [
                                          state.store.egressInterface.isEmpty
                                              ? L.s('自动')
                                              : state.store.egressInterface,
                                        ]),
                                      ),
                                      MphOption('auto', L.s('自动（系统路由）')),
                                      for (final name
                                          in state.networkInterfaces)
                                        MphOption(name, name),
                                      if (egressIface.isNotEmpty &&
                                          egressIface != 'auto' &&
                                          !state.networkInterfaces.contains(
                                            egressIface,
                                          ))
                                        MphOption(
                                          egressIface,
                                          '${egressIface}${L.s('（未连接）')}',
                                        ),
                                    ],
                                    onChanged: (value) =>
                                        setLocal(() => egressIface = value),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: MphSpace.xs),
                            Text(
                              L.s('只管出口网卡；网卡不在线会回落成自动'),
                              style: TextStyle(
                                color: kTextFaint,
                                fontSize: MphTextSize.micro,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: MphSpace.s6),
                      MphFold(
                        storageKey: 'dlg.inst.legacy',
                        title: L.s('旧模式：整条订阅直连 provider'),
                        child: _Field(
                          controller: subCtl,
                          label: L.s('订阅链接或本机 yml（节点池为空时才用它）'),
                          hint: L.s('留空 = 纯直连端口'),
                          maxLines: 2,
                        ),
                      ),
                      const SizedBox(height: MphSpace.s6),
                      _Field(
                        controller: noteCtl,
                        label: L.s('备注'),
                        hint: L.s('可选'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(L.s('取消')),
              ),
              TextButton(
                onPressed: () async {
                  if (!(formKey.currentState?.validate() ?? false)) return;
                  final port = int.tryParse(portCtl.text.trim()) ?? 0;
                  final ctrl = int.tryParse(ctrlCtl.text.trim()) ?? 0;
                  final ids = poolIds.toList();
                  final kind = ids.isEmpty ? 'sub' : pickKind;
                  final value = switch (kind) {
                    'region' => pickValue,
                    'node' => pickValue,
                    _ => '',
                  };
                  // 池子暂时没节点 / 还没选节点：只提醒，不再把整次保存放弃掉。
                  // 真机坑（2026-12-29）：原来这里直接 return，用户只是想改「规则来源」，
                  // 也被这条守卫挡住，关掉编辑卡再打开就全是旧值，看着像「改了又回去」。
                  if (ids.isNotEmpty && kind == 'region' && value.isEmpty) {
                    toast(
                      ctx,
                      L.s('这个地区池现在没有节点：设置照常保存，等订阅更新后再启动这个口'),
                      error: true,
                    );
                  }
                  if (ids.isNotEmpty && kind == 'node' && value.isEmpty) {
                    toast(ctx, L.s('还没选节点：设置照常保存，选好节点再启动这个口'), error: true);
                  }
                  try {
                    final interval = int.tryParse(intervalCtl.text.trim()) ?? 0;
                    final threshold =
                        int.tryParse(thresholdCtl.text.trim()) ?? 0;
                    if (editing) {
                      await state.updateInstance(
                        instance.id,
                        name: nameCtl.text,
                        port: port,
                        ctrlPort: ctrl,
                        subscription: subCtl.text,
                        mode: mode,
                        note: noteCtl.text,
                        poolIds: ids,
                        pickKind: kind,
                        pickValue: value,
                        udp: udp,
                        autoStart: autoStart,
                        autoFailover: autoFailover,
                        speedInterval: interval < 0 ? 0 : interval,
                        delayThreshold: threshold <= 0
                            ? state.store.poolThreshold
                            : threshold,
                        pinned: pinned,
                        allowLan: allowLan,
                        lanUser: lanUserCtl.text.trim(),
                        lanPass: lanPassCtl.text,
                        ruleDomesticDirect: ruleDomesticDirect,
                        ruleAdBlock: ruleAdBlock,
                        streamRegion: streamRegion,
                        egressInterface: egressIface,
                      );
                    } else {
                      final created = await state.createInstance(
                        name: nameCtl.text,
                        port: port,
                        ctrlPort: ctrl,
                        subscription: subCtl.text,
                        mode: mode,
                        note: noteCtl.text,
                        poolIds: ids,
                        pickKind: kind,
                        pickValue: value,
                        udp: udp,
                        autoStart: autoStart,
                        autoFailover: autoFailover,
                        speedInterval: interval < 0 ? 0 : interval,
                        delayThreshold: threshold <= 0
                            ? state.store.poolThreshold
                            : threshold,
                        pinned: pinned,
                        allowLan: allowLan,
                        lanUser: lanUserCtl.text.trim(),
                        lanPass: lanPassCtl.text,
                        ruleDomesticDirect: ruleDomesticDirect,
                        ruleAdBlock: ruleAdBlock,
                        streamRegion: streamRegion,
                        egressInterface: egressIface,
                      );
                      // 新建后把规则来源落库（固定出口是默认值，不必多写一次）
                      if (ruleSource != 'fixed' || ruleProfileId.isNotEmpty) {
                        if (ruleProfileId.isNotEmpty) {
                          await state.setRuleProfile(created.id, ruleProfileId);
                        }
                        if (ruleSource != 'fixed') {
                          await state.setRuleSource(created.id, ruleSource);
                        }
                      }
                    }
                    // 编辑已有档案：规则来源改了也当场落库并（在跑就）重启
                    if (editing &&
                        (ruleSource != instance.ruleSource ||
                            ruleProfileId != instance.ruleProfileId)) {
                      if (ruleProfileId != instance.ruleProfileId &&
                          ruleProfileId.isNotEmpty) {
                        await state.setRuleProfile(instance.id, ruleProfileId);
                      }
                      if (ruleSource != instance.ruleSource) {
                        await state.setRuleSource(instance.id, ruleSource);
                      }
                    }
                    if (ctx.mounted) Navigator.pop(ctx);
                  } catch (err) {
                    if (ctx.mounted) {
                      toast(
                        ctx,
                        L.err(err is StateError ? err.message : err.toString()),
                        error: true,
                      );
                    }
                  }
                },
                child: Text(
                  editing ? L.s('保存') : L.s('创建'),
                  style: TextStyle(color: kAccent),
                ),
              ),
            ],
          );
        },
      );
    },
  );
  nameCtl.dispose();
  portCtl.dispose();
  ctrlCtl.dispose();
  subCtl.dispose();
  noteCtl.dispose();
  intervalCtl.dispose();
  thresholdCtl.dispose();
  lanUserCtl.dispose();
  lanPassCtl.dispose();
}

/// 订阅池里的一条订阅：名字 + 节点数，点一下选中/取消
class _PoolSourceChip extends StatelessWidget {
  const _PoolSourceChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _HoverHit(
      onTap: onTap,
      dim: false,
      focusRadius: MphRadius.pill,
      builder: (context, hovered, pressed) => Container(
        padding: const EdgeInsets.symmetric(
          horizontal: MphSpace.s10,
          vertical: MphSpace.s6,
        ),
        decoration: BoxDecoration(
          color: selected ? kAccent.withValues(alpha: 0.16) : kPanelSoft,
          borderRadius: BorderRadius.circular(MphRadius.pill),
          border: Border.all(
            color: selected ? kAccent.withValues(alpha: 0.55) : kLine,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? Icons.check_circle_rounded : Icons.circle_outlined,
              size: MphIcon.xs,
              color: selected ? kAccent : kTextFaint,
            ),
            const SizedBox(width: MphSpace.s6),
            Text(
              label,
              style: TextStyle(
                color: selected ? kText : kTextDim,
                fontSize: MphTextSize.caption,
              ),
            ),
            const SizedBox(width: MphSpace.s6),
            MphNum.text('$count', size: MphTextSize.micro, color: kTextFaint),
          ],
        ),
      ),
    );
  }
}

/// 选「地区池 / 单个节点 / 整条订阅」
class _PickKindChip extends StatelessWidget {
  const _PickKindChip({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return _HoverHit(
      onTap: onTap,
      dim: false,
      focusRadius: MphRadius.pill,
      builder: (context, hovered, pressed) => Container(
        padding: const EdgeInsets.symmetric(
          horizontal: MphSpace.s10,
          vertical: 5,
        ),
        decoration: BoxDecoration(
          color: active ? kAccent.withValues(alpha: 0.18) : kPanelSoft,
          borderRadius: BorderRadius.circular(MphRadius.pill),
          border: Border.all(
            color: active ? kAccent.withValues(alpha: 0.6) : kLine,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: active ? kText : kTextDim,
            fontSize: MphTextSize.caption,
            fontWeight: active ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

/// 节点选择弹窗：可搜索，显示地区与来源订阅
Future<String?> _pickPoolNode(
  BuildContext context,
  AppState state,
  List<String> poolIds,
  String current,
) {
  final queryCtl = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (ctx, setLocal) {
          final query = queryCtl.text.trim().toLowerCase();
          final nodes = state.pool.nodes
              .where(
                (node) => poolIds.isEmpty || poolIds.contains(node.profileId),
              )
              .where(
                (node) =>
                    query.isEmpty ||
                    node.name.toLowerCase().contains(query) ||
                    node.server.toLowerCase().contains(query),
              )
              .take(300)
              .toList();
          return AlertDialog(
            title: Text(
              L.s('选择节点'),
              style: TextStyle(color: kText, fontSize: 16),
            ),
            content: SizedBox(
              width: 520,
              height: 460,
              child: Column(
                children: [
                  TextField(
                    controller: queryCtl,
                    onChanged: (_) => setLocal(() {}),
                    style: TextStyle(color: kText, fontSize: 13),
                    decoration: _decoration(L.s('搜索节点名或服务器')).copyWith(
                      hintText: L.s('例如 日本 / JP / 1.2.3.4'),
                      hintStyle: TextStyle(color: kTextFaint, fontSize: 12),
                    ),
                  ),
                  const SizedBox(height: MphSpace.s6),
                  Expanded(
                    child: nodes.isEmpty
                        ? Center(
                            child: Text(
                              L.s('没有匹配的节点'),
                              style: TextStyle(
                                color: kTextFaint,
                                fontSize: MphTextSize.caption,
                              ),
                            ),
                          )
                        : ListView.builder(
                            itemCount: nodes.length,
                            itemBuilder: (context, index) {
                              final node = nodes[index];
                              final active = node.name == current;
                              return MphListRow(
                                title: taiwanSafe(node.name),
                                subtitle:
                                    '${regionLabel(node.region)} · ${subDisplay(node.profileName)} · ${node.delay > 0 ? '${node.delay}ms' : L.s('未测速')}',
                                selected: active,
                                onTap: () => Navigator.pop(ctx, node.name),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(L.s('取消')),
              ),
            ],
          );
        },
      );
    },
  ).whenComplete(queryCtl.dispose);
}

Future<void> showNodesDialog(
  BuildContext context,
  AppState state,
  Instance inst,
) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => _NodesDialog(state: state, inst: inst),
  );
}

class _NodesDialog extends StatefulWidget {
  const _NodesDialog({required this.state, required this.inst});

  final AppState state;
  final Instance inst;

  @override
  State<_NodesDialog> createState() => _NodesDialogState();
}

class _NodesDialogState extends State<_NodesDialog> {
  late Future<List<ProxyGroup>> _future = widget.state.proxies(widget.inst.id);
  String? _switching;
  String _query = '';

  /// 正在单测的节点名（一行一个，互不影响）
  final Set<String> _measuring = {};

  /// 「自动 · AUTO」那一块的成员节点列表要不要展开（默认收起，状态记进 ui.json；
  /// 搜索时强制展开，不然搜了却看不到结果）
  bool _autoMembersOpen = UiPrefs.instance.fold(
    'dlg.nodes.autoMembers',
    fallback: false,
  );

  /// 正在批量重测全部节点
  bool _testingAll = false;

  /// 批量重测：对这份端口档案当前的候选节点全量做 TCP 敲门，
  /// 与单端口「测延迟」同一套口径（并发 6、超时 3s、失败记 -1），
  /// 结果写进 rt.pool.delays；只测不等、不改当前出口，也不动手动锁定。
  Future<void> _testAll() async {
    if (_testingAll) return;
    setState(() => _testingAll = true);
    var count = 0;
    try {
      final groups = await widget.state.proxies(
        widget.inst.id,
        includeGlobal: true,
      );
      final names = <String>[];
      for (final group in groups) {
        for (final node in group.all) {
          if (node == 'AUTO' || isFakeRow(node)) continue;
          if (!names.contains(node)) names.add(node);
        }
      }
      count = names.length;
      if (names.isEmpty) {
        if (mounted) toast(context, L.s('没有可测的节点'), error: true);
        return;
      }
      await widget.state.knockAllNodes(widget.inst.id, nodes: names);
    } catch (err) {
      if (mounted) {
        toast(
          context,
          L.err(err is StateError ? err.message : err.toString()),
          error: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _testingAll = false;
          _future = widget.state.proxies(widget.inst.id);
        });
        if (count > 0) toast(context, L.f('已重测 {0} 个节点', [count]));
      }
    }
  }

  /// 钉住/星标/拉黑是存在实例偏好里的，改完必须当场重画：
  /// 以前只在「刷新」时重读，点了图标像是没反应（用户截图指出的三个标）。
  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onStateChanged);
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.state.removeListener(_onStateChanged);
    super.dispose();
  }

  /// 三个标记共用的入口：先落盘，再重画（失败要说话，不许装作点上了）
  Future<void> _flag(Future<void> Function() action) async {
    try {
      await action();
    } catch (err) {
      if (mounted) {
        toast(
          context,
          L.err(err is StateError ? err.message : err.toString()),
          error: true,
        );
      }
    }
    if (mounted) setState(() {});
  }

  Future<void> _pick(ProxyGroup group, String node) async {
    setState(() => _switching = '${group.name}/$node');
    try {
      // 组里那一项「AUTO」不是节点，选它等于「交回自动」
      if (node == 'AUTO') {
        await widget.state.setAutoMode(widget.inst.id);
        if (mounted) {
          setState(() {
            _future = widget.state.proxies(widget.inst.id);
          });
        }
        return;
      }
      await widget.state.selectNode(widget.inst.id, group.name, node);
      if (mounted) {
        setState(() {
          _future = widget.state.proxies(widget.inst.id);
        });
      }
    } catch (err) {
      if (mounted) {
        toast(
          context,
          L.err(err is StateError ? err.message : err.toString()),
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _switching = null);
    }
  }

  /// 单个节点测速：切到它 → 经本实例端口真实请求 → 计时，结果留在 rt.pool.delays
  Future<void> _measure(String node) async {
    if (_measuring.contains(node)) return;
    setState(() => _measuring.add(node));
    try {
      await widget.state.testNodeDelays(widget.inst.id, [node]);
    } catch (err) {
      if (mounted) {
        toast(
          context,
          L.err(err is StateError ? err.message : err.toString()),
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _measuring.remove(node));
    }
  }

  /// 自动组里的一个成员：只读展示（自动组不收手动选择，内核会静默吃掉）+ 三标 + 单测
  Widget _autoMemberRow(String node) {
    final delay = widget.state.runtimeOf(widget.inst.id).pool.delays[node];
    final prefs = widget.state.prefsOf(widget.inst.id);
    void flag(void Function() run) {
      run();
      setState(() {});
    }

    return Padding(
      // 关键：每行绑定节点名。不加 key 时 ListView 复用 element，
      // 快速滚动会把 hover 高亮留在被复用的那一行（用户 08:14 截图）。
      key: ValueKey('autom:$node'),
      padding: const EdgeInsets.only(left: 20, bottom: 2),
      child: Row(
        children: [
          Icon(
            Icons.subdirectory_arrow_right_rounded,
            size: 12,
            color: kTextFaint,
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              node,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: kText, fontSize: MphTextSize.body),
            ),
          ),
          _DelayChip(ms: delay),
          const SizedBox(width: 2),
          _NodeFlagBtn(
            icon: Icons.push_pin_rounded,
            tip: prefs.pinnedNode == node
                ? L.s('取消钉住')
                : L.s('钉住这个节点（自动切换不动它）'),
            active: prefs.pinnedNode == node,
            onTap: () => flag(() => widget.state.pinNode(widget.inst.id, node)),
          ),
          _NodeFlagBtn(
            icon: Icons.star_rounded,
            tip: prefs.isStarred(node) ? L.s('取消星标') : L.s('星标（评分加权）'),
            active: prefs.isStarred(node),
            onTap: () =>
                flag(() => widget.state.toggleStar(widget.inst.id, node)),
          ),
          _NodeFlagBtn(
            icon: Icons.block_rounded,
            tip: prefs.isBlocked(node) ? L.s('取消拉黑') : L.s('拉黑（永不自动选）'),
            active: prefs.isBlocked(node),
            danger: true,
            onTap: () =>
                flag(() => widget.state.toggleBlock(widget.inst.id, node)),
          ),
          const SizedBox(width: MphSpace.s6),
          SizedBox(
            width: 26,
            height: 26,
            child: IconButton(
              tooltip: L.s('测这个节点'),
              padding: EdgeInsets.zero,
              iconSize: 14,
              onPressed: () => _measure(node),
              icon: Icon(
                Icons.bolt_rounded,
                size: 14,
                color: _measuring.contains(node) ? kTextFaint : kAccent,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rt = widget.state.runtimeOf(widget.inst.id);
    final delays = rt.pool.delays;
    final prefs = widget.state.prefsOf(widget.inst.id);
    final why = taiwanSafe(L.err(rt.pool.why));
    return AlertDialog(
      title: Text(
        L.f('{0} · 节点', [widget.inst.name]),
        style: TextStyle(color: kText, fontSize: 16),
      ),
      content: SizedBox(
        width: 580,
        height: 540,
        child: Column(
          children: [
            // 为什么是现在这个节点：优先级规则一目了然，不用猜
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(
                horizontal: MphSpace.sm,
                vertical: 6,
              ),
              decoration: BoxDecoration(
                color: kPanelSoft,
                borderRadius: BorderRadius.circular(MphRadius.sm),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 13, color: kTextDim),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      why.isEmpty ? L.s('还没选节点（启动端口后会自动选优）') : why,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: kTextDim, fontSize: 11),
                    ),
                  ),
                  Text(
                    L.s('恢复切回'),
                    style: TextStyle(color: kTextDim, fontSize: 11),
                  ),
                  MphSwitch(
                    value: prefs.switchBack,
                    tip: L.s('高优先节点恢复后自动切回去（带冷却，避免来回抖）'),
                    onChanged: (value) =>
                        widget.state.setSwitchBack(widget.inst.id, value),
                  ),
                ],
              ),
            ),
            // 优先节点列表：拖拽排序 = 自动选择的优先级
            if (prefs.preferred.isNotEmpty)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                dense: true,
                initiallyExpanded: false,
                iconColor: kTextDim,
                collapsedIconColor: kTextDim,
                title: Text(
                  L.f('优先顺序（{0}）', [prefs.preferred.length]),
                  style: TextStyle(color: kText, fontSize: MphTextSize.body),
                ),
                children: [
                  SizedBox(
                    height: 120,
                    child: ReorderableListView.builder(
                      buildDefaultDragHandles: true,
                      itemCount: prefs.preferred.length,
                      onReorderItem: (oldIndex, newIndex) {
                        final list = List<String>.from(prefs.preferred);
                        final item = list.removeAt(oldIndex);
                        list.insert(newIndex, item);
                        widget.state.setPreferred(widget.inst.id, list);
                      },
                      itemBuilder: (context, index) {
                        final name = prefs.preferred[index];
                        return ListTile(
                          key: ValueKey('pref:$name'),
                          dense: true,
                          visualDensity: VisualDensity.compact,
                          leading: Text(
                            '${index + 1}',
                            style: TextStyle(color: kTextDim, fontSize: 11),
                          ),
                          title: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: kText, fontSize: 12),
                          ),
                          trailing: Icon(
                            Icons.drag_handle_rounded,
                            size: 14,
                            color: kTextDim,
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            SizedBox(
              height: 32,
              child: MphSearchField(
                hint: L.s('搜索节点 / 地区'),
                onChanged: (value) => setState(() => _query = value.trim()),
              ),
            ),
            // 默认不隐藏：超时节点也摆出来，别让人以为订阅里只剩几个能用的
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      L.s('隐藏超时节点'),
                      style: TextStyle(color: kTextDim, fontSize: 11),
                    ),
                  ),
                  MphSwitch(
                    value: widget.state.store.hideTimeoutNodes,
                    tip: L.s('开=只留通的和未测的；关=超时节点也显示'),
                    onChanged: (value) =>
                        setState(() => widget.state.setHideTimeoutNodes(value)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: MphSpace.s6),
            Expanded(
              child: FutureBuilder<List<ProxyGroup>>(
                future: _future,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    );
                  }
                  if (snapshot.hasError) {
                    return MphStateView(
                      kind: MphStateKind.error,
                      compact: true,
                      title: L.s('读取节点失败'),
                      message: L.err('${snapshot.error}'),
                    );
                  }
                  final groups = snapshot.data ?? const <ProxyGroup>[];
                  if (groups.isEmpty) {
                    return MphStateView(
                      kind: MphStateKind.empty,
                      compact: true,
                      title: L.s('没有可切换的代理组'),
                      message: L.s('该实例可能是直连模式'),
                    );
                  }
                  final query = _query.toLowerCase();
                  // 「自动 · AUTO」组头要固定在上方（不随其它组滚走，用户 08:07），
                  // 所以把 itemBuilder 抽成 buildTile(index)，下面分「固定行 + 滚动列表」两段。
                  Widget buildTile(int index) {
                    final group = groups[index];
                    // 「隐藏超时节点」只认有结果的超时（-1 一类）；未测和无毫秒的「通」都留着，
                    // 否则一开这个开关，整个列表会空一片。
                    bool timedOut(String name) {
                      final ms = delays[name];
                      return ms != null && ms < 0 && ms != -2;
                    }

                    final hideTimeout = widget.state.store.hideTimeoutNodes;
                    // 自动组（URLTest / Fallback / LoadBalance）不接受手动选节点：
                    // 对它 PUT 时内核会「静默接受」——只改 AUTO.now，真正生效的
                    // PROXY 不动，真机上就是「点了选好了、出口一点没变」。
                    // 所以自动组只显示它现在挑了谁 + 一个「用自动」按钮。
                    final autoGroup = group.isAuto;
                    final nodes =
                        (query.isEmpty
                                ? group.all
                                : group.all
                                      .where(
                                        (node) =>
                                            node.toLowerCase().contains(query),
                                      )
                                      .toList(growable: false))
                            .where((node) => node == 'AUTO' || !isFakeRow(node))
                            .where((node) => !hideTimeout || !timedOut(node))
                            .toList(growable: false);
                    if (autoGroup) {
                      final on = widget.state
                          .prefsOf(widget.inst.id)
                          .manualNode
                          .isEmpty;
                      // 自动组里的节点也列出来（用户 2026-12-29：别只剩一个「自动」，
                      // 同地区其它节点全看不见）。这里是只读展示 + 三标 + 单测按钮，
                      // 点行不切节点——自动组不接受手动选择，内核会静默吃掉。
                      final members = group.all
                          .where((n) => n != 'AUTO' && !isFakeRow(n))
                          .where(
                            (n) =>
                                query.isEmpty ||
                                n.toLowerCase().contains(query),
                          )
                          .where((n) => !hideTimeout || !timedOut(n))
                          .toList(growable: false);
                      final autoOpen = _autoMembersOpen || query.isNotEmpty;
                      void toggleAuto() {
                        if (members.isEmpty) return;
                        setState(() {
                          _autoMembersOpen = !_autoMembersOpen;
                        });
                        UiPrefs.instance.setFold(
                          'dlg.nodes.autoMembers',
                          _autoMembersOpen,
                        );
                      }

                      Widget autoHeader = InkWell(
                        // 整行都能点（以前只有箭头和标题文字是热区，用户 07:5x 反馈）
                        onTap: members.isEmpty ? null : toggleAuto,
                        borderRadius: BorderRadius.circular(MphRadius.sm),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 2),
                          padding: const EdgeInsets.symmetric(
                            horizontal: MphSpace.sm,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: on ? kPanelSoft : Colors.transparent,
                            borderRadius: BorderRadius.circular(MphRadius.sm),
                          ),
                          child: Row(
                            children: [
                              if (members.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 2,
                                    vertical: 2,
                                  ),
                                  child: AnimatedRotation(
                                    turns: autoOpen ? 0 : -0.25,
                                    duration: MphMotion.hover,
                                    child: Icon(
                                      Icons.keyboard_arrow_down_rounded,
                                      size: MphIcon.sm,
                                      color: kTextFaint,
                                    ),
                                  ),
                                ),
                              Icon(
                                on
                                    ? Icons.radio_button_checked_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                size: 15,
                                color: on ? kGreen : kTextDim,
                              ),
                              const SizedBox(width: MphSpace.s6),
                              Expanded(
                                child: Text(
                                  L.f('自动 · {0}（{1}，内核挑延迟最低）', [
                                    group.name,
                                    group.type,
                                  ]),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: kText,
                                    fontSize: MphTextSize.body,
                                  ),
                                ),
                              ),
                              if (group.now.isNotEmpty)
                                Flexible(
                                  child: Text(
                                    group.now,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: kGreen,
                                      fontSize: MphTextSize.micro,
                                    ),
                                  ),
                                ),
                              const SizedBox(width: MphSpace.s6),
                              TextButton(
                                onPressed: on
                                    ? null
                                    : () async {
                                        try {
                                          await widget.state.setAutoMode(
                                            widget.inst.id,
                                          );
                                          if (mounted) {
                                            setState(() {
                                              _future = widget.state.proxies(
                                                widget.inst.id,
                                              );
                                            });
                                          }
                                        } catch (err) {
                                          if (mounted) {
                                            toast(
                                              this.context,
                                              friendlyError(err),
                                              error: true,
                                            );
                                          }
                                        }
                                      },
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(0, 26),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: Text(
                                  on ? L.s('使用中') : L.s('用自动'),
                                  style: TextStyle(fontSize: MphTextSize.micro),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                      if (members.isNotEmpty) {
                        autoHeader = Tooltip(
                          message: autoOpen ? L.s('收起') : L.s('展开'),
                          child: autoHeader,
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          autoHeader,
                          if (autoOpen)
                            // AUTO 行现在固定在列表上方；展开的成员太多时自己内滚、不挤死其它组
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 200),
                              child: _hoverSyncOnScroll(
                                ListView(
                                  shrinkWrap: true,
                                  padding: EdgeInsets.zero,
                                  children: [
                                    for (final node in members)
                                      _autoMemberRow(node),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      );
                    }
                    if (nodes.isEmpty) return const SizedBox.shrink();
                    return ExpansionTile(
                      // 搜索时强制重建：否则「搜了地区却还是收起的」，
                      // 用户以为搜不到节点（真机复测踩到过）
                      key: ValueKey('grp:${group.name}:${query.isNotEmpty}'),
                      tilePadding: EdgeInsets.zero,
                      childrenPadding: const EdgeInsets.only(
                        bottom: MphSpace.s6,
                      ),
                      iconColor: kTextDim,
                      collapsedIconColor: kTextDim,
                      // 打开对话框就是来选节点的：选择器组默认展开；
                      // AUTO 那行已经在上面单独显示，不受影响
                      initiallyExpanded: index <= 1 || query.isNotEmpty,
                      title: Row(
                        children: [
                          Text(
                            group.name,
                            style: TextStyle(
                              color: kText,
                              fontSize: MphTextSize.body,
                            ),
                          ),
                          const SizedBox(width: MphSpace.s6),
                          Text(
                            group.type,
                            style: TextStyle(
                              color: kTextDim,
                              fontSize: MphTextSize.micro,
                            ),
                          ),
                          const SizedBox(width: MphSpace.s6),
                          Expanded(
                            child: Text(
                              group.now,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: kGreen,
                                fontSize: MphTextSize.micro,
                              ),
                            ),
                          ),
                        ],
                      ),
                      children: [
                        for (final node in nodes)
                          InkWell(
                            // 每行的 hover/水波纹绑定到节点名：不然快速滚动时
                            // ListView 复用 element，高亮会挂在别的行上（用户 08:14）
                            key: ValueKey('node:${group.name}:$node'),
                            onTap: () => _pick(group, node),
                            // 圆角与条目一致、悬停色与选中底色同色系：
                            // 以前 InkWell 是直角整行 hover + 条目圆角选中底，
                            // 鼠标一进就出现「一块直角 + 一块圆角」的双底色。
                            borderRadius: BorderRadius.circular(MphRadius.sm),
                            hoverColor: node == group.now
                                ? kHoverStrong
                                : kHover,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: MphSpace.sm,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: node == group.now
                                    ? kPanelSoft
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(
                                  MphRadius.sm,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    node == group.now
                                        ? Icons.radio_button_checked_rounded
                                        : Icons.radio_button_unchecked_rounded,
                                    size: 15,
                                    color: node == group.now
                                        ? kGreen
                                        : kTextDim,
                                  ),
                                  const SizedBox(width: MphSpace.s6),
                                  Expanded(
                                    child: Text(
                                      node == 'AUTO'
                                          ? L.s('自动选择（组内挑延迟最低）')
                                          : node,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: kText,
                                        fontSize: MphTextSize.body,
                                      ),
                                    ),
                                  ),
                                  // 中转入口（FRONT 一类）：能出网，但落地地区由对端决定。
                                  // 不标出来的话，用户会以为「选了它却出口别处」是 bug。
                                  if (node != 'AUTO' && isRelayNode(node))
                                    Tooltip(
                                      message: L.s(
                                        '中转入口：能出网，但落地地区由对端决定，出口地区不会跟名字一致',
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 4,
                                          vertical: 1,
                                        ),
                                        decoration: BoxDecoration(
                                          color: kWarn.withValues(alpha: 0.16),
                                          borderRadius: BorderRadius.circular(
                                            MphRadius.tag,
                                          ),
                                        ),
                                        child: Text(
                                          L.s('中转'),
                                          style: TextStyle(
                                            color: kWarn,
                                            fontSize: MphTextSize.micro,
                                          ),
                                        ),
                                      ),
                                    ),
                                  // 单节点测速结果：颜色点 + 毫秒；超时/未测分开显示
                                  if (_measuring.contains(node))
                                    const SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 1.6,
                                      ),
                                    )
                                  else
                                    _DelayChip(ms: delays[node]),
                                  if (node != 'AUTO') ...[
                                    const SizedBox(width: 2),
                                    _NodeFlagBtn(
                                      icon: Icons.push_pin_rounded,
                                      tip: prefs.pinnedNode == node
                                          ? L.s('取消钉住')
                                          : L.s('钉住这个节点（自动切换不动它）'),
                                      active: prefs.pinnedNode == node,
                                      onTap: () => _flag(
                                        () => widget.state.pinNode(
                                          widget.inst.id,
                                          node,
                                        ),
                                      ),
                                    ),
                                    _NodeFlagBtn(
                                      icon: Icons.star_rounded,
                                      tip: prefs.isStarred(node)
                                          ? L.s('取消星标')
                                          : L.s('星标（评分加权）'),
                                      active: prefs.isStarred(node),
                                      onTap: () => _flag(
                                        () => widget.state.toggleStar(
                                          widget.inst.id,
                                          node,
                                        ),
                                      ),
                                    ),
                                    _NodeFlagBtn(
                                      icon: Icons.block_rounded,
                                      tip: prefs.isBlocked(node)
                                          ? L.s('取消拉黑')
                                          : L.s('拉黑（永不自动选）'),
                                      active: prefs.isBlocked(node),
                                      danger: true,
                                      onTap: () => _flag(
                                        () => widget.state.toggleBlock(
                                          widget.inst.id,
                                          node,
                                        ),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(width: MphSpace.s6),
                                  // 单个测速按钮：只影响这一行，不会整组失败
                                  SizedBox(
                                    width: 26,
                                    height: 26,
                                    child: IconButton(
                                      tooltip: L.s('测这个节点'),
                                      padding: EdgeInsets.zero,
                                      iconSize: 14,
                                      onPressed: () => _measure(node),
                                      icon: Icon(
                                        Icons.bolt_rounded,
                                        size: 14,
                                        color: _measuring.contains(node)
                                            ? kTextFaint
                                            : kAccent,
                                      ),
                                    ),
                                  ),
                                  if (_switching == '${group.name}/$node')
                                    const Padding(
                                      padding: EdgeInsets.only(left: 4),
                                      child: SizedBox(
                                        width: 12,
                                        height: 12,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 1.6,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    );
                  }

                  final autoIdx = [
                    for (var i = 0; i < groups.length; i++)
                      if (groups[i].isAuto) i,
                  ];
                  final restIdx = [
                    for (var i = 0; i < groups.length; i++)
                      if (!groups[i].isAuto) i,
                  ];
                  final restList = _hoverSyncOnScroll(
                    ListView.builder(
                      itemCount: restIdx.length,
                      itemBuilder: (context, index) =>
                          buildTile(restIdx[index]),
                    ),
                  );
                  if (autoIdx.isEmpty) return restList;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // 自动 · AUTO 行固定在这里；其它组在下面滚动
                      for (final i in autoIdx) buildTile(i),
                      Divider(height: 1, color: kLine),
                      Expanded(child: restList),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _testingAll ? null : _testAll,
          child: Text(_testingAll ? L.s('测速中…') : L.s('重测全部')),
        ),
        TextButton(
          onPressed: () =>
              setState(() => _future = widget.state.proxies(widget.inst.id)),
          child: Text(L.s('刷新')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(L.s('关闭')),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- 日志

Future<void> showLogsDialog(
  BuildContext context,
  AppState state,
  Instance inst,
) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => _LogsDialog(state: state, inst: inst),
  );
}

class _LogsDialog extends StatefulWidget {
  const _LogsDialog({required this.state, required this.inst});

  final AppState state;
  final Instance inst;

  @override
  State<_LogsDialog> createState() => _LogsDialogState();
}

class _LogsDialogState extends State<_LogsDialog> {
  Timer? _timer;
  final ScrollController _scroll = ScrollController();
  String _text = '';

  @override
  void initState() {
    super.initState();
    _refresh();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _refresh());
  }

  void _refresh() {
    final text = widget.state.readLogs(widget.inst.id, maxLines: 300);
    if (!mounted) return;
    setState(() => _text = text.isEmpty ? L.s('（暂无日志，启动实例后会写在这里）') : text);
    if (_scroll.hasClients) {
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        L.f('{0} · 内核日志', [widget.inst.name]),
        style: TextStyle(color: kText, fontSize: 16),
      ),
      content: SizedBox(
        width: 680,
        height: 420,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: kLogBg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: MphWheelScroll(
            step: 40,
            controller: _scroll,
            child: SelectableText(
              _text,
              style: TextStyle(
                color: kLogText,
                fontSize: 11.5,
                fontFamily: MphFont.mono,
                fontFamilyFallback: MphFont.monoFallback,
                height: 1.5,
              ),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            final path = p.join(
              widget.state.store.instancesDir,
              widget.inst.id,
            );
            Process.run('explorer.exe', [path]);
          },
          child: Text(L.s('打开目录')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(L.s('关闭')),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------- 设置

Future<void> showConnectionsDialog(
  BuildContext context,
  AppState state,
  Instance inst,
) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => _ConnectionsDialog(state: state, inst: inst),
  );
}

class _ConnectionsDialog extends StatefulWidget {
  const _ConnectionsDialog({required this.state, required this.inst});

  final AppState state;
  final Instance inst;

  @override
  State<_ConnectionsDialog> createState() => _ConnectionsDialogState();
}

class _ConnectionsDialogState extends State<_ConnectionsDialog> {
  Future<void> _kill(ConnEntry entry) =>
      widget.state.disconnect(entry.instanceId, entry.row.id);

  Future<void> _killAll() => widget.state.disconnect(widget.inst.id, null);

  List<ConnEntry> _rows() => [
    for (final row in widget.state.runtimeOf(widget.inst.id).connRows)
      (instanceId: widget.inst.id, row: row),
  ];

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          Text(
            L.f('{0} · 请求监控', [widget.inst.name]),
            style: TextStyle(color: kText, fontSize: 16),
          ),
          const SizedBox(width: MphSpace.sm),
          Text(
            '127.0.0.1:${widget.inst.port}',
            style: TextStyle(color: kTextFaint, fontSize: MphTextSize.micro),
          ),
        ],
      ),
      content: SizedBox(
        width: 940,
        height: 540,
        child: MphConnTable(
          rows: _rows,
          autoRefresh: true,
          onKill: _kill,
          onKillAll: _killAll,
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

// ---------------------------------------------------------------- 订阅

Future<void> showLicenseDialog(BuildContext context, AppState state) async {
  final exeDir = File(Platform.resolvedExecutable).parent.path;
  final licensePath = '$exeDir\\LICENSE';
  final noticePath = '$exeDir\\NOTICE.md';
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(L.s('关于与开源许可'), style: TextStyle(color: kText, fontSize: 16)),
      content: SizedBox(
        width: 560,
        child: MphWheelScroll(
          step: 40,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('EgressNest', style: TextStyle(color: kText, fontSize: 13)),
              const SizedBox(height: 10),
              Text(
                L.s(
                  'Copyright (C) 2026 EgressNest contributors\n本程序以 GNU General Public License v3.0 发布，不提供任何担保（GPL-3.0 第 15、16 条）。\n可自由使用、修改、再分发；再分发时须同样以 GPL-3.0 提供源码，并保留 LICENSE 与 NOTICE.md。',
                ),
                style: TextStyle(color: kTextDim, fontSize: 11, height: 1.7),
              ),
              const SizedBox(height: 12),
              Text(
                L.f('内置代理内核：mihomo {0}', [state.kernelVersion]),
                style: TextStyle(color: kText, fontSize: 12),
              ),
              Text(
                L.s(
                  'mihomo 以 GPL-3.0 发布（其二进制另链接少量 MPL-2.0 模块），本程序随包分发的是上游未修改的官方二进制。\n源码：https://github.com/MetaCubeX/mihomo（v1.19.36）',
                ),
                style: TextStyle(color: kTextDim, fontSize: 11, height: 1.7),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (File(licensePath).existsSync()) {
              Process.run('notepad.exe', [licensePath]);
            } else {
              toast(ctx, L.s('安装目录下没有 LICENSE'));
            }
          },
          child: Text(L.s('打开 LICENSE')),
        ),
        TextButton(
          onPressed: () {
            if (File(noticePath).existsSync()) {
              Process.run('notepad.exe', [noticePath]);
            } else {
              toast(ctx, L.s('安装目录下没有 NOTICE.md'));
            }
          },
          child: Text(L.s('第三方声明')),
        ),
        TextButton(onPressed: () => Navigator.pop(ctx), child: Text(L.s('关闭'))),
      ],
    ),
  );
}

// ---------------------------------------------------------------- 测速

/// 节点行上的小旗标按钮（钉住/星标/拉黑）：命中时用彩色图标，未命中用淡色
class _NodeFlagBtn extends StatelessWidget {
  const _NodeFlagBtn({
    required this.icon,
    required this.tip,
    required this.active,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String tip;
  final bool active;
  final bool danger;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active ? (danger ? kRed : kAccent) : kTextFaint;
    return SizedBox(
      width: 22,
      height: 22,
      child: IconButton(
        tooltip: tip,
        padding: EdgeInsets.zero,
        iconSize: 13,
        onPressed: onTap,
        icon: Icon(icon, size: 13, color: color),
      ),
    );
  }
}

/// 三种状态分开显示，避免「没测」被当成「很快」。
class _DelayChip extends StatelessWidget {
  const _DelayChip({this.ms});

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
    if (value == -2) {
      // 延迟接口没给数，但经端口实测能出网（个别节点就这样），别误报成超时
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: kGreen, shape: BoxShape.circle),
          ),
          const SizedBox(width: 3),
          Text(
            L.s('通'),
            style: TextStyle(color: kGreen, fontSize: MphTextSize.micro),
          ),
        ],
      );
    }
    if (value < 0) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: kRed, shape: BoxShape.circle),
          ),
          const SizedBox(width: 3),
          Text(
            L.s('超时'),
            style: TextStyle(color: kRed, fontSize: MphTextSize.micro),
          ),
        ],
      );
    }
    final color = value < 200 ? kGreen : (value < 500 ? kAccent : kRed);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 3),
        MphNum.text(
          '${value}ms',
          size: MphTextSize.micro,
          weight: FontWeight.w600,
          color: color,
        ),
      ],
    );
  }
}
