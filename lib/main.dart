/// 桌面端入口：单实例检查 → 加载界面偏好与状态 → 开窗口。
///
/// 性能约定：这里只监听「外观相关」的两个值（主题模式、动态取色），
/// 指标轮询不会重建整个 MaterialApp 和两套 ThemeData。
library;

import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'app_state.dart';
import 'design/app_theme.dart';
import 'design/dynamic_color.dart';
import 'design/tokens.dart';
import 'design/window_chrome.dart';
import 'l10n.dart';
import 'platform/crash_log.dart';
import 'platform/desktop_shell.dart';
import 'platform/win_host.dart';
import 'store.dart';
import 'ui.dart';
import 'ui_prefs.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  installCrashLog();

  // 改名迁移：旧目录（旧名）里的订阅/设置/端口档案一次性复制到新目录，
  // 旧目录保留不删。必须在读 UiPrefs / AppState 之前跑，避免读到空目录。
  AppStore.migrateLegacyDataDir();

  // 单实例：重复启动已经在 C++ 的 wWinMain 里被拦下了（那时还没建窗口、没挂托盘，
  // 所以不会再留死图标）。这里只做兜底：从别的入口进来时再用 v1 互斥体判一次。
  final primaryByHost = Platform.environment['MPH_PRIMARY'] == '1';
  if (!primaryByHost && !WinHost.acquireSingleInstance()) {
    WinHost.focusExistingWindow();
    exit(0);
  }

  final state = AppState(AppStore());
  // ui.json 放数据目录，和订阅/实例数据分开，损坏也不影响启动
  await UiPrefs.instance.load(state.store.dataDir);
  await state.init();
  // 语言在 runApp 之前设好：首帧就是用户选的语言，不会先闪一下中文
  L.lang = state.store.language;
  // 托盘 / 全局热键通道：原生侧已建好，这里只挂回调
  DesktopShell.install();
  DesktopShell.onStartAll = state.startAll;
  DesktopShell.onStopAll = state.stopAll;
  // 托盘「退出」：先停内核、恢复系统代理，再真关窗口（修「退出没退掉」）
  DesktopShell.onBeforeQuit = state.shutdownForQuit;
  await DesktopShell.setCloseToTray(state.store.minimizeToTray);
  runApp(EgressNestApp(state: state));
  // 静默启动只对「开机自启」生效：自启入口带 --silent 参数。
  // 手动双击 exe 一律出窗口 —— 否则用户看到的是「启动了但什么也没有」。
  final launchedByAutostart = Platform.executableArguments.contains('--silent');
  if (state.store.silentStart && launchedByAutostart) {
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => DesktopShell.hideWindow(),
    );
  }
}

class EgressNestApp extends StatefulWidget {
  const EgressNestApp({super.key, required this.state});

  final AppState state;

  @override
  State<EgressNestApp> createState() => _EgressNestAppState();
}

class _EgressNestAppState extends State<EgressNestApp> {
  late String _themeMode = widget.state.themeModeName;
  late bool _dynamic = widget.state.dynamicColorEnabled;
  late String _lang = widget.state.store.language;
  Color? _seed;
  Timer? _windowWatch;

  @override
  void initState() {
    super.initState();
    widget.state.addListener(_onStateChanged);
    if (_dynamic) {
      MphPalette.accentOverride = null;
      _loadSeed();
    }
    // 窗口位置/大小记忆：由 C++ 在创建窗口、出首帧之前按 ui.json 摆好（见
    // windows/runner/main.cpp 的 ReadSavedWindowRect）。这里只负责「记住」。
    // 以前在这里调 WinHost.restoreWindowRect 做 SetWindowPos 复原，实测会把
    // Flutter 交换链弄成整窗白屏，必须挪到窗口创建前做。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      DesktopShell.setTrayMode(widget.state.singleMode ? 'single' : 'multi');
      DesktopShell.setTrayState(widget.state.trayState);
      _windowWatch = Timer.periodic(const Duration(seconds: 2), (_) {
        UiPrefs.instance.rememberWindow();
        // 托盘气泡跟着速率走：鼠标悬停就能看到上下行，不用开窗口
        DesktopShell.setTooltip(
          '${widget.state.trayTooltip} · ↑${_shortSpeed(widget.state.upTotal)} '
          '↓${_shortSpeed(widget.state.downTotal)}',
        );
        // 六态换色：颜色只跟真实状态走（接管紫要求注册表真指向本应用）
        DesktopShell.setTrayState(widget.state.trayState);
        // 切了单口/多实例，托盘菜单的「启动全部 / 启动这个端口」要跟着换
        DesktopShell.setTrayMode(widget.state.singleMode ? 'single' : 'multi');
      });
    });
  }

  @override
  void dispose() {
    _windowWatch?.cancel();
    UiPrefs.instance.rememberWindow();
    UiPrefs.instance.save();
    widget.state.removeListener(_onStateChanged);
    super.dispose();
  }

  /// 只在「外观 / 语言」变化时重建；其余通知（流量、连接数）直接忽略
  void _onStateChanged() {
    // 托盘图标状态立即跟着变（不等 2 秒轮询，用户要求「状态变化立即换色」）
    DesktopShell.setTrayState(widget.state.trayState);
    final mode = widget.state.themeModeName;
    final dynamicNow = widget.state.dynamicColorEnabled;
    final langNow = widget.state.store.language;
    if (mode == _themeMode && dynamicNow == _dynamic && langNow == _lang)
      return;
    if (!dynamicNow) MphPalette.accentOverride = null;
    L.lang = langNow;
    setState(() {
      _themeMode = mode;
      _dynamic = dynamicNow;
      _lang = langNow;
    });
    if (dynamicNow) {
      _loadSeed();
    }
  }

  Future<void> _loadSeed() async {
    final seed = await MphSystemAccent.ensure();
    if (!mounted) return;
    setState(() {
      _seed = seed;
      // 强调色只有一处来源：取色结果写进色板，按钮/图表/Material 组件才不会一半蓝一半紫
      MphPalette.accentOverride = _dynamic ? seed : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_dynamic && _seed == null) {
      // 首次进来还没读到系统色：先按品牌色渲染，读到后自动替换
      MphPalette.accentOverride = null;
    }
    return MaterialApp(
      // 主题 / 动态取色 / 语言一变就整体重建：颜色令牌是静态 getter，
      // 只换 ThemeData 不会让「已经画出来的对话框、下拉、卡片」重取颜色，
      // 它们会一直停在旧色上，必须切换页面才刷新——用户看到的就是「有的白有的黑」。
      key: ValueKey<String>('mph-$_themeMode-${_seed?.toARGB32()}-$_lang'),
      title: 'EgressNest',
      debugShowCheckedModeBanner: false,
      theme: MphTheme.light(),
      darkTheme: MphTheme.dark(),
      themeMode: switch (_themeMode) {
        'light' => ThemeMode.light,
        'system' => ThemeMode.system,
        _ => ThemeMode.dark,
      },
      // 主题解析完再同步色板：页面里的令牌据此取到当前亮度的那一套颜色。
      // 字体缩放夹在 0.85–1.6，避免极端系统字号把布局挤坏。
      builder: (context, child) {
        final media = MediaQuery.of(context);
        MphPalette.brightness = Theme.of(context).brightness;
        // 系统画的那条标题栏也跟着主题走（只调 DWM 属性，不动平台通道）
        MphWindowChrome.apply();
        // 托盘右键菜单是原生 Win32 菜单，默认跟系统主题走；这里把应用亮度同步过去，
        // 免得深色界面里弹出一块纯白菜单。
        DesktopShell.setDarkMenu(
          Theme.of(context).brightness == Brightness.dark,
        );
        return MediaQuery(
          data: media.copyWith(
            textScaler: media.textScaler.clamp(
              minScaleFactor: 0.85,
              maxScaleFactor: 1.6,
            ),
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: HomePage(state: widget.state),
    );
  }
}

/// 托盘气泡用的短速率：B/s → 千/兆，只留一位小数
String _shortSpeed(double bytesPerSec) {
  if (bytesPerSec < 1024) return '${bytesPerSec.round()}B/s';
  if (bytesPerSec < 1024 * 1024)
    return '${(bytesPerSec / 1024).toStringAsFixed(0)}K/s';
  return '${(bytesPerSec / 1024 / 1024).toStringAsFixed(1)}M/s';
}
