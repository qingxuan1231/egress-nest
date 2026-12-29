part of '../ui.dart';

class _SettingsPage extends StatefulWidget {
  const _SettingsPage({required this.state});

  final AppState state;

  @override
  State<_SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<_SettingsPage> {
  late final TextEditingController _pacCtl = TextEditingController(
    text: '${widget.state.pacPort}',
  );

  /// 地区池的三个数字放在**页面级**持有，而不是放在地区池卡片自己的 State 里。
  /// 以前卡片自己 new controller：用户改完数字直接点页面右上角「保存设置」，
  /// 只有 PAC 被保存，第二次进页面时卡片又按落盘值重建 controller，
  /// 表现就是「地区池设置保存之后，切到别的页再回来又变回 60 / 800 / 60」
  /// （用户 2026-12-29 报的就是这个）。现在由页面统一持有、统一保存。
  late final TextEditingController _poolIntervalCtl = TextEditingController(
    text: '${widget.state.store.poolInterval}',
  );
  late final TextEditingController _poolThresholdCtl = TextEditingController(
    text: '${widget.state.store.poolThreshold}',
  );
  late final TextEditingController _poolCooldownCtl = TextEditingController(
    text: '${widget.state.store.poolCooldown}',
  );
  bool _saving = false;

  /// 提权状态 / 托盘挂载 / 热键状态：以前这三块把 `FutureBuilder(future: ...)`
  /// 直接写在 build 里，页面每次随速率通知重建就重新起一次 `net session`、
  /// 重新问一次原生侧，界面上就表现成「检查权限 / 检查中」一直闪、一直获取
  /// （用户 2026-12-29 报「没有提权为什么一直在获取」）。
  /// 改成进页面**测一次**存字段，之后只读字段；只有显式 `_probeStatus` 才重问。
  bool? _elevated;
  bool? _trayReady;
  String? _hotkeyInfo;

  AppState get state => widget.state;

  @override
  void initState() {
    super.initState();
    _pacCtl.addListener(_onDraftChanged);
    // 地区池的三个数字也参与「有未保存的改动」判断，改了要让「保存设置」亮起来
    _poolIntervalCtl.addListener(_onDraftChanged);
    _poolThresholdCtl.addListener(_onDraftChanged);
    _poolCooldownCtl.addListener(_onDraftChanged);
    // 自启状态以注册表为准，进页面就对一次（可能被外部工具改过）
    widget.state.refreshAppAutoStart();
    // 网卡列表只在进页面时扫一次（60 秒内复用），不挂在每帧上
    widget.state.refreshNetworkInterfaces();
    _probeStatus();
  }

  Future<void> _probeStatus() async {
    final elevated = await _isElevated();
    final trayReady = await DesktopShell.trayReadyNow();
    final hotkeys = await DesktopShell.hotkeyInfo();
    if (!mounted) return;
    setState(() {
      _elevated = elevated;
      _trayReady = trayReady;
      _hotkeyInfo = hotkeys;
    });
  }

  void _onDraftChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _pacCtl.dispose();
    _poolIntervalCtl.dispose();
    _poolThresholdCtl.dispose();
    _poolCooldownCtl.dispose();
    super.dispose();
  }

  /// 安装与系统代理残留：先只读检查，列出问题；用户点「执行修复」才真的写。
  /// 用户 2026-12-29 明确：不许一键就改系统设置。
  Future<void> _repair({bool fix = false}) async {
    List<String> lines;
    try {
      lines = await state.repairInstallAndProxy(fix: fix);
    } catch (e) {
      // 读注册表/系统代理任何一步失败都要说出来，不能点了没反应
      lines = <String>['检查时出错：$e'];
    }
    if (!mounted) return;
    final actionable = lines.any(
      (line) =>
          line.startsWith('将修') ||
          line.startsWith('将删') ||
          line.startsWith('将清'),
    );
    final run = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(fix ? L.s('已执行修复') : L.s('检查结果（还没改任何东西）')),
        content: SizedBox(
          width: 620,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final line in lines)
                    Padding(
                      padding: const EdgeInsets.only(bottom: MphSpace.xs),
                      child: SelectableText(
                        line,
                        style: TextStyle(
                          color:
                              line.startsWith('已修') ||
                                  line.startsWith('已删') ||
                                  line.startsWith('已清')
                              ? kGreen
                              : line.startsWith('将修') ||
                                    line.startsWith('将删') ||
                                    line.startsWith('将清')
                              ? kWarn
                              : kTextDim,
                          fontSize: MphTextSize.micro,
                          height: 1.6,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(L.s('关闭')),
          ),
          if (!fix && actionable)
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(L.s('执行修复')),
            ),
        ],
      ),
    );
    if (run == true && mounted) await _repair(fix: true);
  }

  /// 只比 UI 能改的那几项，判断「有没有没保存的改动」
  ///
  /// 地区池那三个数字也算：以前这里只比 PAC 端口，用户只改了间隔 / 阈值 / 冷却时
  /// `_dirty` 一直是 false → 右上角「保存设置」始终是**禁用**状态，点下去没有任何反应，
  /// 也不会有 toast，切页回来自然就看见默认值（用户 2026-12-29 报的 bug）。
  bool get _dirty {
    if ((int.tryParse(_pacCtl.text.trim()) ?? state.pacPort) != state.pacPort) {
      return true;
    }
    if ((int.tryParse(_poolIntervalCtl.text.trim()) ??
            state.store.poolInterval) !=
        state.store.poolInterval) {
      return true;
    }
    if ((int.tryParse(_poolThresholdCtl.text.trim()) ??
            state.store.poolThreshold) !=
        state.store.poolThreshold) {
      return true;
    }
    if ((int.tryParse(_poolCooldownCtl.text.trim()) ??
            state.store.poolCooldown) !=
        state.store.poolCooldown) {
      return true;
    }
    return false;
  }

  /// 检测 TUN 冲突来源（只读查询，绝不结束别人的进程）：
  /// Clash Verge 的 verge-mihomo、FlClash 都会自己建 TUN 网卡，
  /// 同一时刻只能有一个生效，所以开启前必须先告诉用户。
  Future<String?> _detectTunConflict() async {
    try {
      final out = await Process.run('tasklist', ['/FO', 'CSV', '/NH']);
      final text = '${out.stdout}'.toLowerCase();
      if (text.contains('verge-mihomo') || text.contains('clash verge')) {
        return 'Clash Verge（verge-mihomo）';
      }
      if (text.contains('flclash')) return 'FlClash';
      return null;
    } catch (_) {
      return null;
    }
  }

  /// 当前进程是否提权（管理员）：`net session` 只有管理员能成功，
  /// 比读令牌快，也不写任何东西。服务模式要靠它判断「提权了没」。
  Future<bool> _isElevated() async {
    try {
      final out = await Process.run('net', ['session']);
      return out.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// 以管理员身份重启自己：服务模式下内核对 TUN / 系统代理要 SYSTEM 级权限，
  /// 不假装装了 Windows 服务，就是把本进程提权重启。
  Future<void> _restartElevated() async {
    final exe = Platform.resolvedExecutable.replaceAll("'", "''");
    try {
      await Process.start('powershell.exe', [
        '-NoProfile',
        '-WindowStyle',
        'Hidden',
        '-Command',
        "Start-Process -FilePath '$exe' -Verb RunAs",
      ]);
      exit(0);
    } catch (err) {
      if (mounted) toast(context, L.f('提权失败：{0}', [err]), error: true);
    }
  }

  /// 用系统原生文件对话框选一个新内核（不引入第三方选择器插件）
  Future<String?> _pickKernelExe() async {
    const script = r'''
Add-Type -AssemblyName System.Windows.Forms
$d = New-Object System.Windows.Forms.OpenFileDialog
$d.Filter = L.s('mihomo 内核 (*.exe)|*.exe|所有文件 (*.*)|*.*')
$d.Title = L.s('选择新的 mihomo 内核')
if ($d.ShowDialog() -eq 'OK') { Write-Output $d.FileName }
''';
    try {
      final result = await Process.run('powershell.exe', [
        '-STA',
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        script,
      ]).timeout(const Duration(minutes: 2));
      final path = (result.stdout as String).trim();
      return path.isEmpty ? null : path;
    } catch (_) {
      return null;
    }
  }

  /// 更换内核：选文件 → 校验（-v / -t / external-controller）→ 备份替换 → 失败回滚
  Future<void> _installKernel(BuildContext context) async {
    final picked = await _pickKernelExe();
    if (picked == null || !context.mounted) return;
    if (state.kernelPath.isEmpty) {
      toast(context, L.s('当前没有可用内核路径，先用安装包恢复内置内核'), error: true);
      return;
    }
    // 拿一份真实配置去跑 -t：优先用第一个有 config.yaml 的实例
    String? sample;
    for (final inst in state.store.instances) {
      final candidate = p.join(
        state.store.instancesDir,
        inst.id,
        'config.yaml',
      );
      if (File(candidate).existsSync()) {
        sample = candidate;
        break;
      }
    }
    try {
      final message = await KernelUpdate.install(
        picked,
        kernelPath: state.kernelPath,
        configToValidate: sample,
      );
      await state.refreshKernel();
      if (context.mounted) {
        toast(context, L.f('{0}；已在运行的端口需要重启才会用上新内核', [message]));
      }
    } catch (err) {
      if (context.mounted) {
        toast(context, err is StateError ? err.message : '$err', error: true);
      }
    }
  }

  /// PAC 端口（分流规则在「规则」页自己保存；内核路径不再由用户填）
  ///
  /// 顺带把本页地区池的三个数字一起落盘：页面顶部只有一个「保存设置」，
  /// 用户改完数字点它、切页再回来却变回默认值，就是这么来的。
  Future<void> _saveAll() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      // 先存地区池，再动 PAC：PAC 起停出问题（端口被占、权限不足）不该连带
      // 让地区池的数字存不下去
      await state.savePoolSettings(
        interval: int.tryParse(_poolIntervalCtl.text.trim()),
        threshold: int.tryParse(_poolThresholdCtl.text.trim()),
        cooldown: int.tryParse(_poolCooldownCtl.text.trim()),
        // 不动订阅优先级；池子内容没变，不必重建（健康检查心跳下一轮就用新间隔）
        rebuild: false,
      );
      final port = int.tryParse(_pacCtl.text.trim());
      await state.saveSettings(
        kernelPath: state.store.kernelPath,
        pacPort: port != null && port != state.pacPort ? port : state.pacPort,
      );
      // 回写被 clamp / 被回填后的真实值，界面上不会留下一个「看着存了其实没存」的数字
      _poolIntervalCtl.text = '${state.store.poolInterval}';
      _poolThresholdCtl.text = '${state.store.poolThreshold}';
      _poolCooldownCtl.text = '${state.store.poolCooldown}';
      if (mounted) {
        toast(
          context,
          L.f('已保存：PAC {0} · 地区池 {1}s / {2}ms / {3}s', [
            state.pacPort,
            state.store.poolInterval,
            state.store.poolThreshold,
            state.store.poolCooldown,
          ]),
        );
      }
    } catch (err) {
      if (mounted) {
        toast(
          context,
          err is StateError ? err.message : err.toString(),
          error: true,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  /// 托盘/热键说明：按当前模式换措辞（单端口模式下「全部」其实只有那一个端口）
  Widget _hotkeyText() {
    final raw = _hotkeyInfo ?? '';
    final map = <String, String>{};
    for (final part in raw.split(';')) {
      final i = part.indexOf('=');
      if (i > 0) map[part.substring(0, i)] = part.substring(i + 1);
    }
    final waiting = _hotkeyInfo == null;
    String mark(String key) => map[key] == 'ok'
        ? L.s('可用')
        : (waiting ? L.s('检查中') : L.s('未注册'));
    final combo = map['combo'] ?? 'Ctrl+Alt+M';
    final note = map['note'] ?? '';
    final single = state.singleMode;
    // 两套措辞都写全（单口模式说「这个端口」），翻译表里各有一份
    const tplMulti =
        '托盘：图标悬停显示上下行速率，右键菜单可「启动全部 / 停止全部 / 显示窗口 / 退出」，单击或双击图标同样能把窗口叫回来。\n全局快捷键：Ctrl+Alt+S 启动全部（{0}）、Ctrl+Alt+X 停止全部（{1}）、{2} 显示窗口（{3}）。\n{4}Mica / Acrylic 材质：需要 Win11 DWM 接口，本轮先保留现成自绘标题栏，后续单独接入，不迁移整套 fluent_ui。';
    const tplSingle =
        '托盘：图标悬停显示上下行速率，右键菜单可「启动这个端口 / 停止这个端口 / 显示窗口 / 退出」，单击或双击图标同样能把窗口叫回来。\n全局快捷键：Ctrl+Alt+S 启动这个端口（{0}）、Ctrl+Alt+X 停止这个端口（{1}）、{2} 显示窗口（{3}）。\n{4}Mica / Acrylic 材质：需要 Win11 DWM 接口，本轮先保留现成自绘标题栏，后续单独接入，不迁移整套 fluent_ui。';
    return Text(
      L.f(
        single ? tplSingle : tplMulti,
        [
          mark('start'),
          mark('stop'),
          combo,
          mark('show'),
          note.isEmpty ? '' : '$note。\n',
        ],
      ),
      style: TextStyle(
        color: kTextFaint,
        fontSize: MphTextSize.micro,
        height: 1.7,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final appearance = _AppearanceCard(state: state);

    final pacCard = _Section(
      title: L.s('PAC 服务'),
      icon: Icons.settings_ethernet_rounded,
      foldKey: 'settings.pac',
      trailing: _Tag(
        text: state.pacRunning ? L.s('运行中') : L.s('未运行'),
        color: state.pacRunning ? kGreen : kRed,
        icon: state.pacRunning
            ? Icons.check_circle_outline_rounded
            : Icons.error_outline_rounded,
      ),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 160,
              child: _Field(
                controller: _pacCtl,
                label: L.s('PAC 端口'),
                hint: '7788',
                keyboardType: TextInputType.number,
              ),
            ),
            const SizedBox(width: MphSpace.md),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: MphSpace.s10),
                child: _CopyRow(
                  label: L.s('分流 PAC'),
                  value: state.pacAllUrl,
                  onCopy: () async {
                    await Clipboard.setData(
                      ClipboardData(text: state.pacAllUrl),
                    );
                    if (context.mounted) toast(context, L.s('已复制 PAC 地址'));
                  },
                ),
              ),
            ),
          ],
        ),
        MphFold(
          storageKey: 'settings.pacHelp',
          title: L.s('PAC 地址规则'),
          child: Text(
            L.s('单个实例是 /pac/<实例ID>.pac，整体分流用 /pac/all.pac；只监听 127.0.0.1。'),
            style: TextStyle(
              color: kTextFaint,
              fontSize: MphTextSize.micro,
              height: 1.6,
            ),
          ),
        ),
      ],
    );

    final poolCard = _Section(
      title: L.s('地区池'),
      icon: Icons.hub_rounded,
      foldKey: 'settings.pool',
      // 默认收起：展开时这张卡原本要占掉设置页一半高度（用户反馈「地区池高度太高」）
      initiallyOpen: false,
      trailing: _Tag(
        text: L.f('{0} 个节点', [state.pool.nodes.length]),
        color: state.pool.nodes.isEmpty ? kWarn : kGreen,
        icon: Icons.account_tree_outlined,
      ),
      children: [
        _PoolSettings(
          state: state,
          intervalCtl: _poolIntervalCtl,
          thresholdCtl: _poolThresholdCtl,
          cooldownCtl: _poolCooldownCtl,
        ),
      ],
    );

    final kernelCard = _Section(
      title: L.s('内核'),
      icon: Icons.memory_rounded,
      foldKey: 'settings.kernel',
      trailing: _Tag(
        text: state.kernelOk ? L.s('已就绪') : L.s('缺内核'),
        color: state.kernelOk ? kGreen : kRed,
        icon: state.kernelOk
            ? Icons.check_circle_outline_rounded
            : Icons.error_outline_rounded,
      ),
      children: [
        // 内置内核自动定位（程序目录 bin\），界面只显示版本和状态，不让用户去找路径
        MphRow(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    state.kernelOk
                        ? state.kernelVersion
                        : L.s('未找到内置内核（bin\\mihomo.exe）'),
                    // 允许两行：内核版本串本来就长，单行截断会变成「windows amd64 wi…」
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: kText,
                      fontSize: MphTextSize.bodyLarge,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    L.s('内置内核随安装包分发，自动定位，不需要手动指定路径'),
                    style: TextStyle(
                      color: kTextFaint,
                      fontSize: MphTextSize.micro,
                    ),
                  ),
                ],
              ),
            ),
            _GhostButton(
              label: L.s('重新检测'),
              icon: Icons.refresh_rounded,
              onTap: () => state.refreshKernel(),
            ),
          ],
        ),
        const SizedBox(height: MphSpace.sm),
        Wrap(
          spacing: MphSpace.sm,
          runSpacing: MphSpace.xs,
          children: [
            _GhostButton(
              label: L.s('检查更新'),
              icon: Icons.cloud_download_outlined,
              onTap: () async {
                final (ok, message) = await KernelUpdate.checkLatest(
                  state.kernelVersion,
                );
                if (context.mounted) toast(context, message, error: !ok);
              },
            ),
            _GhostButton(
              label: L.s('更换内核…'),
              icon: Icons.system_update_alt_rounded,
              onTap: () => _installKernel(context),
            ),
            _GhostButton(
              label: L.s('回滚内核'),
              icon: Icons.undo_rounded,
              enabled: File(
                KernelUpdate.backupPathFor(
                  state.kernelPath.isEmpty
                      ? p.join(
                          File(Platform.resolvedExecutable).parent.path,
                          'bin',
                          'mihomo.exe',
                        )
                      : state.kernelPath,
                ),
              ).existsSync(),
              onTap: () async {
                try {
                  final message = await KernelUpdate.rollback(state.kernelPath);
                  await state.refreshKernel();
                  if (context.mounted) toast(context, message);
                } catch (err) {
                  if (context.mounted) {
                    toast(
                      context,
                      err is StateError ? err.message : '$err',
                      error: true,
                    );
                  }
                }
              },
            ),
          ],
        ),
        MphFold(
          storageKey: 'settings.kernelCompat',
          title: L.s('更新内核前校验什么 / 兼容策略'),
          child: Text(
            L.f('① 新内核 `-v` 能跑出版本号；② 用它 `-t` 加载当前实例的 config.yaml，配置语法（mixed-port、external-controller、dns、rules）必须全部通过；③ 配置里必须有 external-controller，否则换完节点选择和出口检测会全部失效。\n任一步失败都不会替换，旧内核原样保留；替换成功时旧内核备份成 bin\\{0}，可随时「回滚内核」。\n影响面：内核大版本变更常见坑是 mixed-port/listeners 字段改名、url-test 组类型大小写、以及 fake-ip 与 TUN 的配合方式，本应用在切换节点时已按大小写不敏感解析组类型，所以换内核后先看「连接」页有没有出网即可。', [KernelUpdate.backupName]),
            style: TextStyle(
              color: kTextFaint,
              fontSize: MphTextSize.micro,
              height: 1.75,
            ),
          ),
        ),
      ],
    );

    final dataCard = _Section(
      title: L.s('数据与限制'),
      icon: Icons.folder_outlined,
      foldKey: 'settings.data',
      initiallyOpen: false,
      children: [
        Row(
          children: [
            Icon(Icons.folder_open_rounded, size: MphIcon.xs, color: kTextDim),
            const SizedBox(width: MphSpace.s6),
            Expanded(
              child: Text(
                state.store.dataDir,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: kTextDim, fontSize: MphTextSize.micro),
              ),
            ),
            _GhostButton(
              label: L.s('打开目录'),
              icon: Icons.open_in_new_rounded,
              onTap: () => Process.run('explorer.exe', [state.store.dataDir]),
            ),
          ],
        ),
        MphFold(
          storageKey: 'settings.dataNote',
          title: L.s('系统代理 / TUN 与多端口的区别'),
          child: Text(
            L.s('系统代理 / TUN 是全局资源，同一时刻只能一个实例接管；多端口用于不同程序走不同出口。端口只监听 127.0.0.1，不对外网开放。'),
            style: TextStyle(
              color: kTextFaint,
              fontSize: MphTextSize.micro,
              height: 1.7,
            ),
          ),
        ),
      ],
    );

    final repairCard = _Section(
      title: L.s('安装与系统代理残留'),
      icon: Icons.health_and_safety_outlined,
      foldKey: 'settings.repair',
      initiallyOpen: false,
      children: [
        Text(
          L.s('检查安装位置、卸载项、开机自启、改名前的旧键与旧快捷方式，以及系统代理/PAC 是否还指向本应用已经不在的端口；发现问题就地修正或清掉。只动注册表与旧快捷方式，删不动程序目录，也不碰订阅与配置。'),
          style: TextStyle(
            color: kTextFaint,
            fontSize: MphTextSize.micro,
            height: 1.7,
          ),
        ),
        const SizedBox(height: MphSpace.s6),
        Align(
          alignment: Alignment.centerLeft,
          child: _GhostButton(
            label: L.s('检查'),
            icon: Icons.search_rounded,
            onTap: () => _repair(),
          ),
        ),
      ],
    );

    final desktopCard = _Section(
      title: L.s('桌面'),
      icon: Icons.desktop_windows_rounded,
      foldKey: 'settings.desktop',
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                L.s('开机自启（用户级 Run 键，不写系统级）'),
                style: TextStyle(color: kText, fontSize: MphTextSize.body),
              ),
            ),
            Switch(
              value: state.appAutoStart,
              onChanged: (value) async {
                final on = await state.toggleAppAutoStart(value);
                if (context.mounted) {
                  toast(context, on ? L.s('已开启开机自启') : L.s('已关闭开机自启'));
                }
              },
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                L.s('关窗口时最小化到托盘'),
                style: TextStyle(color: kText, fontSize: MphTextSize.body),
              ),
            ),
            Switch(
              value: state.store.minimizeToTray,
              onChanged: (value) => state.setMinimizeToTray(value),
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: Text(
                L.s('托盘图标（悬停看速率，右键启停）'),
                style: TextStyle(color: kText, fontSize: MphTextSize.body),
              ),
            ),
            // 直接问原生侧挂上没有：不猜、不假装（UIA 也读不到隐藏图标区）。
            // 结果只在进页面时问一次，别跟着重建不停问。
            _Tag(
              text: _trayReady == null
                  ? L.s('检查中')
                  : (_trayReady! ? L.s('已挂载') : L.s('未挂载')),
              color: _trayReady == null
                  ? kIdle
                  : (_trayReady! ? kGreen : kWarn),
              icon: _trayReady == null
                  ? Icons.hourglass_top_rounded
                  : (_trayReady!
                        ? Icons.check_circle_outline
                        : Icons.error_outline_rounded),
            ),
          ],
        ),
        MphFold(
          storageKey: 'settings.hotkeys',
          title: L.s('托盘与全局快捷键'),
          child: _hotkeyText(),
        ),
      ],
    );

    // 网络与内核模式：TUN / IPv6 / DNS 覆写 / 节点自动刷新 / 静默启动。
    // 这些都会写进每个实例生成的配置，改完要重启实例才生效（界面明说）。
    final networkCard = _Section(
      title: L.s('网络与实例默认'),
      icon: Icons.settings_input_antenna_rounded,
      foldKey: 'settings.network',
      trailing: _Tag(
        text: L.f('{0} · {1}', [
          state.store.runMode == 'service' ? L.s('服务') : L.s('用户'),
          state.store.tunMode ? L.s('TUN 开') : L.s('TUN 关'),
        ]),
        color: state.store.tunMode ? kWarn : kIdle,
      ),
      children: [
        // 运行模式：对齐 Clash Verge 的「用户模式 / 服务模式」
        Padding(
          padding: const EdgeInsets.only(bottom: MphSpace.s6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    L.s('运行模式'),
                    style: TextStyle(
                      color: kText,
                      fontSize: MphTextSize.bodyLarge,
                    ),
                  ),
                  const SizedBox(width: MphSpace.md),
                  _Chip(
                    label: L.s('用户模式'),
                    selected: state.store.runMode == 'user',
                    onTap: () async {
                      await state.saveNetOptions(runMode: 'user');
                      if (context.mounted) {
                        toast(context, L.s('已切换到用户模式：内核以当前用户权限运行'));
                      }
                    },
                  ),
                  const SizedBox(width: MphSpace.s6),
                  _Chip(
                    label: L.s('服务模式'),
                    selected: state.store.runMode == 'service',
                    onTap: () async {
                      await state.saveNetOptions(runMode: 'service');
                      if (context.mounted) {
                        toast(context, L.s('已切换到服务模式：需要管理员权限才能建 TUN'));
                      }
                    },
                  ),
                  const Spacer(),
                  // 只在进页面时测一次（存 _elevated），别在 build 里再起 net session
                  _Tag(
                    text: _elevated == null
                        ? L.s('检查权限')
                        : (_elevated! ? L.s('已提权') : L.s('未提权')),
                    color: _elevated == null
                        ? kIdle
                        : (_elevated! ? kGreen : kWarn),
                    icon: _elevated == null
                        ? Icons.hourglass_top_rounded
                        : (_elevated!
                              ? Icons.verified_user_outlined
                              : Icons.gpp_maybe_outlined),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                state.store.runMode == 'service'
                    ? L.s('服务模式：内核用管理员权限运行，TUN 与系统代理不再受普通权限限制。本工具不安装常驻 Windows 服务（Clash Verge 装的是 clash-verge-service），等价做法是让整个应用提权——点「以管理员身份重启」，UAC 确认一次即可。')
                    : L.s('用户模式：内核以当前用户权限运行，不弹 UAC；开 TUN 需要管理员，起不来时会如实报错。'),
                style: TextStyle(
                  color: kTextFaint,
                  fontSize: MphTextSize.micro,
                  height: 1.55,
                ),
              ),
              if (state.store.runMode == 'service' && _elevated != true)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: _GhostButton(
                    label: L.s('以管理员身份重启'),
                    icon: Icons.admin_panel_settings_outlined,
                    onTap: _restartElevated,
                  ),
                ),
            ],
          ),
        ),
        _SwitchRow(
          label: L.s('虚拟网卡（TUN）'),
          hint:
              L.s('默认关。开启后本机全部流量进内核，但会和 Clash Verge / FlClash 抢 TUN 网卡，同一时刻只能有一个生效。用户模式下建 TUN 需要管理员权限，起不来会在实例卡片上写明原因；服务模式（提权）不受这条限制。'),
          value: state.store.tunMode,
          onChanged: (value) async {
            if (value) {
              final conflict = await _detectTunConflict();
              if (!context.mounted) return;
              if (conflict != null) {
                toast(
                  context,
                  L.f('检测到 {0} 正在运行，TUN 可能起不来；已按你的选择继续', [conflict]),
                  error: true,
                );
              }
            }
            await state.saveNetOptions(tun: value);
            if (context.mounted)
              toast(context, L.f('已{0} TUN，重启实例后生效', [value ? L.s('开启') : L.s('关闭')]));
          },
        ),
        _SwitchRow(
          label: L.s('DNS 覆写'),
          hint: L.s('关掉就用内置的阿里/腾讯 DoH；打开后用下面这串自定义解析器（每行一个）。'),
          value: state.store.dnsOverride,
          onChanged: (value) async {
            await state.saveNetOptions(dnsOverride: value);
          },
        ),
        if (state.store.dnsOverride)
          Padding(
            padding: const EdgeInsets.only(bottom: MphSpace.s6),
            child: TextFormField(
              initialValue: state.store.dnsServers.join('\n'),
              maxLines: 3,
              style: TextStyle(color: kText, fontSize: MphTextSize.micro),
              decoration: InputDecoration(
                hintText:
                    'https://1.1.1.1/dns-query\nhttps://dns.google/dns-query',
                hintStyle: TextStyle(
                  color: kTextFaint,
                  fontSize: MphTextSize.micro,
                ),
              ),
              onFieldSubmitted: (value) => state.saveNetOptions(
                dnsServers: value.split(RegExp(r'[\r\n,]+')),
              ),
            ),
          ),
        MphRow(
          children: [
            SizedBox(
              width: 84,
              child: Text(
                'IPv6',
                style: TextStyle(color: kText, fontSize: MphTextSize.body),
              ),
            ),
            SizedBox(
              width: 190,
              child: MphSelect<String>(
                value: state.store.ipv6Mode,
                dense: true,
                options: [
                  MphOption('off', L.s('关闭')),
                  MphOption('on', L.s('开启')),
                  MphOption('dns', L.s('仅 DNS')),
                ],
                onChanged: (value) async {
                  await state.saveNetOptions(ipv6Mode: value);
                  if (context.mounted)
                    toast(context, L.f('IPv6 已设为「{0}」，重启实例后生效', [value]));
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: MphSpace.s6),
        // 出站网卡（全局默认）：只决定「从哪块网卡出去」，不改分流规则。
        // 端口档案里可以另设网卡压过这里（见编辑端口档案对话框）。
        MphRow(
          children: [
            SizedBox(
              width: 84,
              child: Text(
                L.s('出站网卡'),
                style: TextStyle(color: kText, fontSize: MphTextSize.body),
              ),
            ),
            SizedBox(
              width: 190,
              child: MphSelect<String>(
                value: state.store.egressInterface,
                dense: true,
                options: [
                  MphOption('', L.s('自动（系统路由）')),
                  for (final name in state.networkInterfaces)
                    MphOption(name, name),
                  if (state.store.egressInterface.isNotEmpty &&
                      !state.networkInterfaces.contains(
                        state.store.egressInterface,
                      ))
                    MphOption(
                      state.store.egressInterface,
                      '${state.store.egressInterface}${L.s('（未连接）')}',
                    ),
                ],
                onChanged: (value) async {
                  await state.saveEgressInterface(value);
                  if (context.mounted) {
                    toast(
                      context,
                      value.isEmpty
                          ? L.s('出站网卡已设为自动（系统路由）')
                          : L.f('出站网卡已设为「{0}」，重启端口后生效', [value]),
                    );
                  }
                },
              ),
            ),
            const SizedBox(width: MphSpace.s6),
            TextButton(
              onPressed: () async {
                await state.refreshNetworkInterfaces(force: true);
                if (context.mounted) toast(context, L.s('网卡列表已刷新'));
              },
              child: Text(
                L.s('刷新'),
                style: TextStyle(color: kTextDim, fontSize: MphTextSize.micro),
              ),
            ),
          ],
        ),
        const SizedBox(height: MphSpace.xs),
        Text(
          L.s('只影响「从哪块网卡出去」，不改分流规则、不影响 PAC / 系统代理；端口档案里另设的网卡优先于这里的默认。'),
          style: TextStyle(color: kTextFaint, fontSize: MphTextSize.micro),
        ),
        const SizedBox(height: MphSpace.s6),
        MphRow(
          children: [
            Expanded(
              child: Text(
                L.s('节点自动刷新（分钟，0=关；刷新不会改手动选的节点）'),
                style: TextStyle(color: kText, fontSize: MphTextSize.body),
              ),
            ),
            SizedBox(
              width: 96,
              child: TextFormField(
                initialValue: '${state.store.autoRefreshMin}',
                textAlign: TextAlign.right,
                keyboardType: TextInputType.number,
                style: TextStyle(
                  color: kText,
                  fontSize: MphTextSize.body,
                  fontFeatures: MphNum.tabular,
                ),
                decoration: const InputDecoration(isDense: true),
                onFieldSubmitted: (value) async {
                  final minutes = int.tryParse(value.trim()) ?? 0;
                  await state.setAutoRefreshMin(minutes);
                  if (context.mounted) {
                    toast(
                      context,
                      minutes == 0 ? L.s('已关闭节点自动刷新') : L.f('每 {0} 分钟刷新一次节点池', [minutes]),
                    );
                  }
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: MphSpace.s6),
        MphRow(
          children: [
            Expanded(
              child: Text(
                L.s('节点测延迟定时任务（分钟，0=关；另外启动、刷新订阅各测一次，手动切节点按需测）'),
                style: TextStyle(color: kText, fontSize: MphTextSize.body),
              ),
            ),
            SizedBox(
              width: 96,
              child: TextFormField(
                initialValue: '${state.store.nodeProbeIntervalMin}',
                textAlign: TextAlign.right,
                keyboardType: TextInputType.number,
                style: TextStyle(
                  color: kText,
                  fontSize: MphTextSize.body,
                  fontFeatures: MphNum.tabular,
                ),
                decoration: const InputDecoration(isDense: true),
                onFieldSubmitted: (value) async {
                  final minutes = int.tryParse(value.trim()) ?? 0;
                  await state.setNodeProbeIntervalMin(minutes);
                  if (context.mounted) {
                    toast(
                      context,
                      minutes == 0
                          ? L.s('已关闭周期测延迟（启动/刷新订阅仍各测一次）')
                          : L.f('每 {0} 分钟自动测一次节点延迟', [minutes]),
                    );
                  }
                },
              ),
            ),
          ],
        ),
        _SwitchRow(
          label: L.s('静默启动'),
          hint: L.s('开机自启时不弹主窗口，直接住在托盘里（托盘图标双击可打开）。'),
          value: state.store.silentStart,
          onChanged: (value) async {
            await state.setSilentStart(value);
            if (context.mounted) toast(context, value ? L.s('已开启静默启动') : L.s('已关闭静默启动'));
          },
        ),
        Text(
          L.s('上面几项都会写进每个实例的配置，改完需要重启对应端口才生效；不会动你已有的订阅与节点选择。'),
          style: TextStyle(
            color: kTextFaint,
            fontSize: MphTextSize.micro,
            height: 1.6,
          ),
        ),
      ],
    );

    final backupCard = _Section(
      title: L.s('配置备份'),
      icon: Icons.backup_outlined,
      foldKey: 'settings.backup',
      initiallyOpen: false,
      children: [
        Wrap(
          spacing: MphSpace.sm,
          runSpacing: MphSpace.xs,
          children: [
            _GhostButton(
              label: L.s('导出完整'),
              icon: Icons.save_alt_rounded,
              onTap: () async {
                try {
                  final path = await state.exportConfig();
                  if (context.mounted) toast(context, L.f('已导出到 {0}', [path]));
                } catch (err) {
                  if (context.mounted) {
                    toast(
                      context,
                      err is StateError ? err.message : '$err',
                      error: true,
                    );
                  }
                }
              },
            ),
            _GhostButton(
              label: L.s('导出脱敏'),
              icon: Icons.shield_outlined,
              onTap: () async {
                try {
                  final path = await state.exportConfig(redact: true);
                  if (context.mounted) toast(context, L.f('已导出脱敏版（不含订阅链接）到 {0}', [path]));
                } catch (err) {
                  if (context.mounted) {
                    toast(
                      context,
                      err is StateError ? err.message : '$err',
                      error: true,
                    );
                  }
                }
              },
            ),
            _GhostButton(
              label: L.s('导入…'),
              icon: Icons.file_open_rounded,
              onTap: () async {
                final files = state.listExports();
                final picked = await showDialog<String>(
                  context: context,
                  builder: (ctx) => _ImportDialog(state: state, files: files),
                );
                if (picked != null && context.mounted) {
                  toast(context, picked, error: false);
                }
              },
            ),
            _GhostButton(
              label: L.s('回滚上一版'),
              icon: Icons.undo_rounded,
              enabled: state.hasBackup,
              onTap: () async {
                try {
                  final message = await state.rollbackConfig();
                  if (context.mounted) toast(context, message);
                } catch (err) {
                  if (context.mounted) {
                    toast(
                      context,
                      err is StateError ? err.message : '$err',
                      error: true,
                    );
                  }
                }
              },
            ),
            _GhostButton(
              label: L.s('重启应用'),
              icon: Icons.restart_alt_rounded,
              onTap: () => state.restartApp(),
            ),
          ],
        ),
        MphFold(
          storageKey: 'settings.backupNote',
          title: L.s('备份规则'),
          child: Text(
            L.s('导出落在数据目录的 export\\ 下；导入前会自动把当前 app.json 备份成 app.backup.json，所以随时能回滚。脱敏版把订阅链接、实例密钥、局域网密码替换成「（已脱敏）」。'),
            style: TextStyle(
              color: kTextFaint,
              fontSize: MphTextSize.micro,
              height: 1.7,
            ),
          ),
        ),
      ],
    );

    final columnGap = const SizedBox(height: MphSpace.md);
    // 两列 masonry（不是等高双列）：
    // - 每列自己按内容往下排，收起哪张，下面那张自动补上来，**没有列内空白**；
    // - 不用 IntrinsicHeight 硬拉等高，模块高度只由内容决定；
    // - 窄了就退回单列，顺序仍是「外观 → PAC → 地区池 → 内核 → 网络 → 桌面 → 备份 → 数据」。
    final leftCol = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        appearance,
        columnGap,
        pacCard,
        columnGap,
        poolCard,
        columnGap,
        kernelCard,
      ],
    );
    final rightCol = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        networkCard,
        columnGap,
        desktopCard,
        columnGap,
        backupCard,
        columnGap,
        dataCard,
        columnGap,
        repairCard,
      ],
    );
    final body = LayoutBuilder(
      builder: (context, box) {
        if (box.maxWidth < MphBreak.m) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              appearance,
              columnGap,
              pacCard,
              columnGap,
              poolCard,
              columnGap,
              kernelCard,
              columnGap,
              networkCard,
              columnGap,
              desktopCard,
              columnGap,
              backupCard,
              columnGap,
              dataCard,
              columnGap,
              repairCard,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: leftCol),
            const SizedBox(width: MphSpace.md),
            Expanded(child: rightCol),
          ],
        );
      },
    );
    return MphPage(
      header: MphPageHead(
        title: L.t('设置', hant: '設定', en: 'Settings'),
        tag: _dirty
            ? _Tag(text: L.s('有未保存的改动'), color: kWarn, icon: Icons.edit_note_rounded)
            : _Tag(
                text: L.s('已落盘'),
                color: kGreen,
                icon: Icons.check_circle_outline_rounded,
              ),
        actions: [
          _PrimaryButton(
            label: L.t('保存设置', hant: '儲存設定', en: 'Save settings'),
            icon: Icons.save_rounded,
            loading: _saving,
            enabled: _dirty && !_saving,
            onTap: _saveAll,
          ),
        ],
      ),
      children: [body],
    );
  }
}

/// 外观卡：深浅色 + 动态取色（即时生效，不参与保存）
class _AppearanceCard extends StatefulWidget {
  const _AppearanceCard({required this.state});

  final AppState state;

  @override
  State<_AppearanceCard> createState() => _AppearanceCardState();
}

class _AppearanceCardState extends State<_AppearanceCard> {
  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final supported = MphSystemAccent.supported;
    return _Section(
      title: L.s('外观'),
      icon: Icons.palette_outlined,
      foldKey: 'settings.appearance',
      children: [
        // 自绘胶囊分段：选中块包住图标和文字，不用系统 SegmentedButton 的窄几何
        Wrap(
          spacing: MphSpace.s6,
          runSpacing: MphSpace.s6,
          children: [
            _Chip(
              label: L.s('深色'),
              selected: state.themeModeName == 'dark',
              onTap: () => state.setThemeMode('dark'),
            ),
            _Chip(
              label: L.s('浅色'),
              selected: state.themeModeName == 'light',
              onTap: () => state.setThemeMode('light'),
            ),
            _Chip(
              label: L.s('跟随系统'),
              selected: state.themeModeName == 'system',
              onTap: () => state.setThemeMode('system'),
            ),
          ],
        ),
        const Divider(height: MphSpace.xl),
        // 语言：切换立即生效（main.dart 会重建整棵树，包括弹窗与下拉）
        MphRow(
          children: [
            SizedBox(
              width: 84,
              child: Text(
                L.s('语言'),
                style: TextStyle(color: kText, fontSize: MphTextSize.bodyLarge),
              ),
            ),
            SizedBox(
              width: 190,
              child: MphSelect<String>(
                value: state.store.language,
                dense: true,
                options: const [
                  MphOption('zh', '简体中文'),
                  MphOption('zh-hant', '繁體中文'),
                  MphOption('en', 'English'),
                ],
                onChanged: (value) => state.setLanguage(value),
              ),
            ),
            const SizedBox(width: MphSpace.sm),
            // 说明文字必须能吃剩余宽度：之前是裸 Text，右列一窄就整行溢出
            Expanded(
              child: Text(
                L.s('切换后全界面立即生效（导航、页内说明、提示与对话框）'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: kTextFaint,
                  fontSize: MphTextSize.micro,
                ),
              ),
            ),
          ],
        ),
        const Divider(height: MphSpace.xl),
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    L.s('动态取色'),
                    style: TextStyle(
                      color: supported ? kText : kTextDim,
                      fontSize: MphTextSize.bodyLarge,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    supported
                        ? (MphSystemAccent.cached == null
                              ? L.s('读取系统强调色')
                              : L.f('系统强调色 {0}', [MphSystemAccent.hex]))
                        : L.s('当前平台读不到系统强调色'),
                    style: TextStyle(
                      color: kTextFaint,
                      fontSize: MphTextSize.micro,
                    ),
                  ),
                ],
              ),
            ),
            Switch(
              value: state.dynamicColorEnabled,
              onChanged: supported
                  ? (value) => state.setDynamicColor(value)
                  : null,
            ),
          ],
        ),
      ],
    );
  }
}

/// 导入配置：从导出目录里挑一个文件，也可以手填任意路径
class _ImportDialog extends StatefulWidget {
  const _ImportDialog({required this.state, required this.files});

  final AppState state;
  final List<String> files;

  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  final TextEditingController _path = TextEditingController();
  String _error = '';
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.files.isNotEmpty) _path.text = widget.files.first;
  }

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    setState(() {
      _busy = true;
      _error = '';
    });
    try {
      final message = await widget.state.importConfig(_path.text);
      if (mounted) Navigator.pop(context, message);
    } catch (err) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = err is StateError ? err.message : '$err';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(L.s('导入配置')),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.files.isNotEmpty) ...[
              Text(
                L.s('导出目录里的备份'),
                style: TextStyle(color: kTextFaint, fontSize: 11),
              ),
              const SizedBox(height: MphSpace.xs),
              MphSelect<String>(
                value: _path.text,
                placeholder: L.s('选择一个备份文件'),
                options: [
                  for (final file in widget.files.take(20))
                    MphOption(file, file.split(RegExp(r'[\\/]')).last),
                ],
                onChanged: (value) => setState(() => _path.text = value),
              ),
            ],
            const SizedBox(height: MphSpace.sm),
            _Field(
              controller: _path,
              label: L.s('配置文件完整路径'),
              hint: r'E:\backup\config.json',
              error: _error.isEmpty ? null : _error,
            ),
            Text(
              L.s('导入会先把当前配置备份成 app.backup.json，随时可回滚'),
              style: TextStyle(color: kTextFaint, fontSize: MphTextSize.micro),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(L.s('取消')),
        ),
        FilledButton(
          onPressed: _busy ? null : _run,
          child: Text(_busy ? L.s('导入中…') : L.s('导入')),
        ),
      ],
    );
  }
}

/// 一行警告：图标 + 文字（不靠颜色单独表达）
class _WarnLine extends StatelessWidget {
  const _WarnLine({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 2, left: 2),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, size: 11, color: kWarn),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: kWarn,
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

/// 复选行
class _CheckRow extends StatelessWidget {
  const _CheckRow({
    required this.checked,
    required this.label,
    required this.hint,
    required this.onChanged,
  });

  final bool checked;
  final String label;
  final String hint;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () => onChanged(!checked),
      borderRadius: BorderRadius.circular(MphRadius.sm),
      hoverColor: kHover,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: Checkbox(
                value: checked,
                onChanged: (value) => onChanged(value ?? false),
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(width: MphSpace.s6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(color: kText, fontSize: MphTextSize.body),
                  ),
                  Text(
                    hint,
                    style: TextStyle(
                      color: kTextFaint,
                      fontSize: MphTextSize.micro,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}








