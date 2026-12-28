/// 界面偏好：折叠状态、侧栏开合、上次停留的页面、窗口位置大小。
///
/// 单独存 data/ui.json，不往 app.json 里塞界面状态，用户数据格式保持不变。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'platform/win_host.dart';

class UiPrefs {
  UiPrefs._();

  static final UiPrefs instance = UiPrefs._();

  static const String _fileName = 'ui.json';

  String _dir = '';
  Timer? _timer;
  bool _dirty = false;

  /// 折叠区开关：key → 是否展开
  final Map<String, bool> folds = {};

  bool railExpanded = true;
  int lastTab = 0;

  /// 侧栏顺序版本（2 = 连接在设置前面）；load 时迁移，save 时写回
  int navVersion = 2;

  int winX = 0;
  int winY = 0;
  int winWidth = 0;
  int winHeight = 0;

  String get _path => p.join(_dir, _fileName);

  Future<void> load(String dataDir) async {
    _dir = dataDir;
    try {
      final file = File(_path);
      if (!file.existsSync()) return;
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map<String, dynamic>) return;
      final storedFolds = raw['folds'];
      if (storedFolds is Map) {
        storedFolds.forEach((key, value) {
          if (value is bool) folds['$key'] = value;
        });
      }
      railExpanded = raw['railExpanded'] != false;
      final tab = raw['lastTab'];
      // 侧栏现在是 8 项（总览/流量/测速/订阅/规则/连接/设置/关于），
      // 上限必须跟着改，否则记住的「连接/关于」会被夹回设置页
      if (tab is num) lastTab = tab.toInt().clamp(0, 7);
      // 导航版本 2：第 6、7 项由「设置、连接」换成「连接、设置」。
      // 老 ui.json 里存的 lastTab=5/6 是按旧顺序记的，这里换回来，
      // 免得用户升级后一启动从「设置」跳到「连接」。
      final nav = raw['navVersion'];
      if (nav is! num || nav.toInt() < 2) {
        if (lastTab == 5) {
          lastTab = 6;
        } else if (lastTab == 6) {
          lastTab = 5;
        }
        navVersion = 2;
      }
      final win = raw['window'];
      if (win is Map) {
        winX = (win['x'] as num?)?.toInt() ?? 0;
        winY = (win['y'] as num?)?.toInt() ?? 0;
        winWidth = (win['w'] as num?)?.toInt() ?? 0;
        winHeight = (win['h'] as num?)?.toInt() ?? 0;
      }
    } catch (_) {
      // ui.json 坏掉就当没有，绝不阻止启动
    }
  }

  /// 读折叠状态（没存过就用调用方的默认值）
  bool fold(String key, {bool fallback = false}) => folds[key] ?? fallback;

  void setFold(String key, bool open) {
    if (folds[key] == open) return;
    folds[key] = open;
    saveSoon();
  }

  void setRailExpanded(bool value) {
    if (railExpanded == value) return;
    railExpanded = value;
    saveSoon();
  }

  void setLastTab(int value) {
    if (lastTab == value) return;
    lastTab = value;
    saveSoon();
  }

  HostRect? get windowRect => (winWidth > 0 && winHeight > 0)
      ? HostRect(winX, winY, winWidth, winHeight)
      : null;

  /// 记住当前窗口矩形（变化不频繁，1.5 秒节流）
  void rememberWindow() {
    final rect = WinHost.windowRect();
    if (rect == null || !rect.isUsable) return;
    if (rect.x == winX &&
        rect.y == winY &&
        rect.width == winWidth &&
        rect.height == winHeight) {
      return;
    }
    winX = rect.x;
    winY = rect.y;
    winWidth = rect.width;
    winHeight = rect.height;
    saveSoon();
  }

  /// 400ms 合并写盘，避免拖窗口时疯狂 IO
  void saveSoon() {
    _dirty = true;
    // 还没绑定数据目录（例如界面冒烟测试直接挂 HomePage）时不排盘，也不留悬挂定时器
    if (_dir.isEmpty) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 400), save);
  }

  Future<void> save() async {
    if (_dir.isEmpty || !_dirty) return;
    _dirty = false;
    try {
      final file = File(_path);
      file.parent.createSync(recursive: true);
      final payload = {
        'folds': folds,
        'railExpanded': railExpanded,
        'lastTab': lastTab,
        'navVersion': navVersion,
        'window': {'x': winX, 'y': winY, 'w': winWidth, 'h': winHeight},
      };
      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(payload),
      );
    } catch (_) {}
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
