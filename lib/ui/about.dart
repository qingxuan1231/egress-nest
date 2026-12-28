part of '../ui.dart';

/// 关于页：版本号 / 构建时间 / 内核与运行环境 / 关键目录 / 许可与快捷键。
///
/// 从设置页拿出来单独成一页：版本与许可是「查一次」的信息，混在设置里
/// 只会把设置页顶得很长，还容易和真正要改的设置项混在一起。
class _AboutPage extends StatelessWidget {
  const _AboutPage({required this.state});

  final AppState state;

  /// 构建时间：优先用打戳脚本写进代码里的时刻（kBuildTime），
  /// 没有才退回可执行文件的修改时间。exe 的 mtime 只在链接那一步变，
  /// 光改 Dart 代码时它不会更新，单靠它会把时间显示成旧的。
  static String _builtAt() {
    if (kBuildTime.trim().isNotEmpty) return kBuildTime.trim();
    try {
      final file = File(Platform.resolvedExecutable);
      final t = file.lastModifiedSync();
      String two(int v) => v.toString().padLeft(2, '0');
      return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
    } catch (_) {
      return L.s('未知');
    }
  }

  static String get _versionText => kBuildNumber.isEmpty
      ? 'v$kBuildVersion'
      : 'v$kBuildVersion+$kBuildNumber';

  /// 检查本应用自己的新版本：直连不行就借用正在跑的本机端口重试一次。
  /// 只做提示，不自动下载、不自动安装。
  Future<void> _checkUpdate(BuildContext context) async {
    final ports = state.alivePorts.toList()..sort();
    AppRelease? rel;
    List<String> lines;
    var newer = false;
    try {
      rel = await fetchLatestRelease(proxyPorts: ports.take(3).toList());
      newer = isNewerVersion(rel.version, kBuildVersion);
      lines = <String>[
        L.f('当前版本：{0}', [_versionText]),
        L.f('最新版本：{0}', [rel.tag]),
        if (newer)
          L.f('有新版本 {0}：可以去发版页下载安装包，覆盖安装即可（配置与订阅沿用）。', [rel.tag])
        else
          L.s('已经是最新版本。'),
        L.s('版本来自本仓库的 GitHub Releases，只作提示。'),
      ];
    } catch (e) {
      lines = <String>[
        L.f('检查失败：{0}', ['$e']),
        L.s('可以手动到仓库发版页查看。'),
      ];
    }
    if (!context.mounted) return;
    final open = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(L.s('检查更新')),
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: MphSpace.xs),
                  child: SelectableText(
                    line,
                    style: TextStyle(
                      color: newer ? kGreen : kTextDim,
                      fontSize: MphTextSize.micro,
                      height: 1.6,
                    ),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(L.s('关闭')),
          ),
          if (rel != null && rel.pageUrl.isNotEmpty)
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(L.s('打开发版页')),
            ),
        ],
      ),
    );
    if (open == true && rel != null) {
      await _openUrl(rel.pageUrl);
    }
  }

  /// 用系统默认浏览器打开链接（rundll32 注册的 URL 协议处理，不依赖额外插件）
  static Future<void> _openUrl(String url) async {
    try {
      await Process.run('rundll32', <String>['url.dll,FileProtocolHandler', url]);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final dirs = <(String, String)>[
      (L.s('数据目录'), state.store.dataDir),
      (L.s('安装位置'), _installDir()),
      (L.s('导出目录'), state.exportDir),
      (L.s('配置备份'), state.backupFile),
    ];
    return MphPage(
      // 纯信息页：内容宽封在 1040，再宽就是一行字拉太长的阅读负担
      maxWidth: 1040,
      header: MphPageHead(
        title: L.t('关于', hant: '關於', en: 'About'),
        tag: _Tag(
          text: _versionText,
          color: kAccent,
          icon: Icons.info_outline_rounded,
        ),
      ),
      children: [
        Card(
          child: Padding(
            padding: MphInset.card,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(
                  width: 44,
                  height: 44,
                  child: Image(
                    image: AssetImage('assets/app_mark.png'),
                    fit: BoxFit.contain,
                    filterQuality: FilterQuality.high,
                  ),
                ),
                const SizedBox(width: MphSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        L.s('EgressNest · 多端口代理控制台'),
                        style: TextStyle(
                          color: kText,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        L.s('一个订阅的节点池，切给多个本地端口，各自独立出网。'),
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
                          _Tag(text: L.f('版本 {0}', [_versionText]), color: kAccent),
                          _Tag(text: L.f('构建 {0}', [_builtAt()]), color: kIdle),
                          _Tag(
                            text: state.kernelOk
                                ? L.f('内核 {0}', [state.kernelVersion])
                                : L.s('内核未就绪'),
                            color: state.kernelOk ? kGreen : kRed,
                          ),
                          _Tag(
                            text: state.singleMode ? L.s('单端口模式') : L.s('多实例模式'),
                            color: kIdle,
                          ),
                        ],
                      ),
                      const SizedBox(height: MphSpace.s6),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: _GhostButton(
                          label: L.s('检查更新'),
                          icon: Icons.system_update_alt_rounded,
                          onTap: () => _checkUpdate(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: MphSpace.md),
        _Section(
          title: L.s('关键目录'),
          icon: Icons.folder_outlined,
          foldKey: 'about.dirs',
          children: [
            for (final (label, path) in dirs)
              Padding(
                padding: const EdgeInsets.only(bottom: MphSpace.s6),
                child: _CopyRow(
                  label: label,
                  value: path,
                  onCopy: () {
                    Clipboard.setData(ClipboardData(text: path));
                    toast(context, L.f('已复制{0}', [label]));
                  },
                ),
              ),
            Text(
              L.s('数据目录里含订阅与节点配置，别整包外发。'),
              style: TextStyle(color: kTextFaint, fontSize: MphTextSize.micro),
            ),
          ],
        ),
        const SizedBox(height: MphSpace.md),
        _Section(
          title: L.s('运行环境'),
          icon: Icons.memory_rounded,
          foldKey: 'about.env',
          initiallyOpen: false,
          children: [
            _KvRow(
              label: L.s('内核版本'),
              value: state.kernelOk ? state.kernelVersion : L.s('未检测到'),
            ),
            _KvRow(
              label: L.s('内核位置'),
              value: state.kernelPath.isEmpty
                  ? L.s('自动定位（同目录 bin\\mihomo.exe）')
                  : state.kernelPath,
            ),
            _KvRow(
              label: L.s('应用进程'),
              value: 'PID $pid',
            ),
            // 系统版本必须来自真实来源（RtlGetVersion + 注册表 CurrentVersion），
            // 不能拿 Dart/Flutter 运行时版本、兼容模式里的旧版本号或内核版本冒充。
            _KvRow(
              label: L.s('系统'),
              value: WinHost.systemVersion().isEmpty
                  ? L.s('未知')
                  : WinHost.systemVersion(),
            ),
            // 安装包声明的目标系统与架构写在这里：不支持的（32 位 / ARM / Win7、8）明说不支持。
            _KvRow(
              label: L.s('支持的系统'),
              value: L.s('Windows 10 1809 及以上 / Windows 11，仅 x64；不支持 32 位、ARM64、Windows 7 / 8'),
            ),
          ],
        ),
        const SizedBox(height: MphSpace.md),
        _Section(
          title: L.s('快捷键'),
          icon: Icons.keyboard_outlined,
          foldKey: 'about.keys',
          initiallyOpen: false,
          children: [
            _KvRow(label: 'Ctrl+1 … Ctrl+8', value: L.s('切换左侧八个页面')),
            _KvRow(label: 'Ctrl+K', value: L.s('命令面板')),
            _KvRow(label: 'F5', value: L.s('当前模式 启动 / 停止')),
          ],
        ),
        const SizedBox(height: MphSpace.md),
        _Section(
          title: L.s('许可'),
          icon: Icons.gavel_rounded,
          foldKey: 'about.license',
          initiallyOpen: false,
          children: [
            _KvRow(label: L.s('本应用'), value: L.s('闭源使用；不放订阅链接、不上传配置')),
            _KvRow(
              label: 'mihomo',
              value: L.s('GPL-3.0（随包分发 bin\\mihomo.exe，许可见 NOTICE.md）'),
            ),
            _KvRow(
              label: 'Flutter / Dart',
              value: L.s('BSD-3-Clause（Flutter 官方许可）'),
            ),
          ],
        ),
        const SizedBox(height: MphSpace.s6),
      ],
    );
  }
}

/// 应用版本号由 build_info.dart 在构建时写入（见 tool/stamp_build.ps1）

/// 当前可执行文件所在目录 = 实际「安装入口」指向的位置
String _installDir() {
  try {
    return p.dirname(Platform.resolvedExecutable);
  } catch (_) {
    return L.s('未知');
  }
}

/// 键值行：左侧固定宽度标签，右侧可换行（长路径不撑破卡片）
class _KvRow extends StatelessWidget {
  const _KvRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: MphSpace.s6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 148,
            child: Text(
              label,
              style: TextStyle(color: kTextFaint, fontSize: MphTextSize.micro),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                color: kTextDim,
                fontSize: MphTextSize.micro,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

