/// 状态持久化：%APPDATA%\egress-nest\data\app.json
/// 与 Node 版同一份文件格式，可以直接互相迁移。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'models.dart';

/// 单端口模式的默认代理端口。
///
/// **不用 7890**：那是 Clash / Clash Verge / FlClash / mihomo 的公共默认口，
/// 本机（用户 2026-12-27 实测）常常已经被别的客户端占着，撞上就起不来。
/// 选 27890 的理由：高位冷门段，避开 7890/7891/7897/1080/10808/10809/20170/
/// 20171/9090/9097/33210 这些代理与控制常用口，也避开本应用多实例的
/// 17890–17894 和 PAC 的 7788/7789。
const int kDefaultSinglePort = 27890;

/// 旧版本的默认单口端口：只用来识别「用户从没改过默认」的老配置并迁移
const int kLegacyDefaultSinglePort = 7890;

/// 兼容口：Moltskin / 其它本机代理探测工具只扫一批常见端口（7897/7890/1080…），
/// 所以**多实例的第一个端口**默认用 7897（用户 2026-12-29 定版）。
/// 新增端口一律从 [kMultiPortStart] 往后排，不再占用这个位置。
const int kCompatPort = 7897;

/// 多实例端口段起点：除兼容口外的端口都从这里往上找空闲口。
const int kMultiPortStart = 17890;

/// 测速默认目标：先给一个实测最容易被节点放行的大文件站，
/// 其余备用地址在测速页可增删，也可以自己填任意地址。
const List<String> kDefaultSpeedTargets = [
  'https://ash-speed.hetzner.com/100MB.bin',
  'https://speed.cloudflare.com/__down?bytes=20000000',
  'http://cachefly.cachefly.net/10mb.test',
];

class AppStore {
  AppStore({String? dataDir}) : dataDir = dataDir ?? _defaultDataDir();

  final String dataDir;
  final List<Instance> instances = [];

  /// 全应用统一的实例顺序：按端口升序。
  ///
  /// 以前总览用 instances（新建顺序）、流量页用 scaleInstances，两处顺序不一样，
  /// 用户看到同一个「吹雪」在总览排第一、在流量页排最后。
  /// 现在所有页面都读这一份，顺序恒等于端口号从小到大。
  List<Instance> get orderedInstances {
    final list = [...instances];
    list.sort((a, b) {
      final byPort = a.port.compareTo(b.port);
      return byPort != 0 ? byPort : a.id.compareTo(b.id);
    });
    return list;
  }

  /// PAC 分流规则（顺序即优先级）
  final List<RouteRule> routeRules = [];

  /// 软件规则：进程名 → 端口档案（PAC 管不了进程，界面会标明生效方式）
  final List<SoftwareRule> softwareRules = [];

  /// 订阅优先级顺序（池子里重复节点保留谁）：profile.id 列表，前面的优先
  final List<String> poolOrder = [];

  /// 每个端口档案的节点偏好（钉住/优先顺序/星标/拉黑/是否切回）
  final Map<String, InstPrefs> nodePrefs = {};

  /// 订阅自动更新间隔（分钟，0 = 关）
  int subUpdateMin = 0;

  /// 关窗口时最小化到托盘（默认关：先按用户习惯，需要的人自己开）
  bool minimizeToTray = false;

  /// 出口 IP 打码：开启后界面上的出口 IP 只露前两段（如 54.238.*.*）
  bool maskExitIp = false;

  /// 每个端口档案本次启动的累计运行时长（毫秒；key = instance id，停口/重开应用即归零）
  final Map<String, int> runTotalMs = {};

  /// 是否由本应用接管 Windows 系统网络代理（默认关：不碰用户的系统设置）
  bool systemTakeover = false;

  /// 接管方式：pac（自动配置脚本，按域名分流）/ port（全部流量走某个端口）
  String takeoverMode = 'pac';

  /// 接管前的系统代理原值（开接管时备份，关接管时原样还回去；null 表示该项原本不存在）
  final Map<String, String?> sysBackup = {};

  /// 地区池健康检查间隔（秒）
  int poolInterval = 60;

  /// 地区池延迟阈值（毫秒）
  int poolThreshold = 800;

  /// 地区池切换冷却（秒），防来回抖动
  int poolCooldown = 60;

  /// 订阅库：所有添加过的订阅都在这里，实例与单端口模式都从册子里挑
  final List<SubProfile> profiles = [];

  /// 规则都不命中时走谁：'' 表示直连
  String defaultRouteId = '';

  /// 测速用的目标地址（可自定义，按顺序试）
  final List<String> speedTargets = [...kDefaultSpeedTargets];

  // ---- 单端口模式（普通用法）：一份订阅、一个端口、一个节点
  /// 单端口模式用的订阅（http(s) 链接或本机文件路径）
  String singleSubscription = '';

  /// 单端口模式用过的订阅（最多 20 条，最近的在前），方便一键换
  final List<String> singleSubscriptions = [];

  /// 用户主动删掉的订阅来源（墓碑）。删除只从 [profiles] 移走时，
  /// 单端口历史 [singleSubscriptions] / 实例订阅 / 单端口当前订阅里还留着同一个
  /// 地址，启动时 adoptSource() 会把它们「收编」回订阅库，表现为「删掉的订阅
  /// 重启后又出现」（用户 2026-12-28 实机反馈）。墓碑落盘 settings.deletedSubs，
  /// adoptSource 见到墓碑直接跳过；用户重新添加同一地址时清掉墓碑。
  final List<String> deletedSubs = [];
  int singlePort = kDefaultSinglePort;

  /// 一次性端口迁移标记（落盘 settings.migrated.*）。
  ///
  /// 用户 2026-12-29 报：「改了端口设置，启动之后又改回去了」。原因是
  /// 冷启动时每次都无条件跑两件事：把第一个档案的 17890 挪去兼容口 7897、
  /// 把每个档案的控制口强行重算成「端口 + 1000」。用户手填过的值就这样被
  /// 系统按老规则覆盖。现在两项迁移各只做一次，做完打标记，
  /// 这之后用户写什么就是什么，系统只在真的撞号时才动。
  bool compatPortMigrated = false;
  bool ctrlPortAligned = false;

  /// 本次启动把「从没改过默认」的老配置从 7890 迁到了新默认口（界面提示用）
  bool singlePortMigrated = false;
  int singlePortMigrationFrom = 0;
  int singlePortMigrationTo = 0;
  String singleNode = '';

  /// 单端口 AUTO 自动选优是**持久模式**（用户 2026-12-28 要求）：
  /// 勾选只认这个字段（落盘 settings.single.auto），不由页面局部变量 / 当前节点名推断。
  /// 点 AUTO 置 true，手动点具体节点置 false，切页 / 重启 / 测延迟都不改它。
  bool singleAuto = false;
  String singleMode = 'rule';
  String singleSecret = '';

  /// 站点连通性自定义站点（空 = 用默认九站），落盘在 settings.single.sites
  final List<Map<String, String>> sites = [];

  /// 当前模式：multi（多实例）/ single（单端口）
  String activeMode = 'multi';

  /// 分流 PAC 的兜底：true 表示命中不了规则、又没有默认实例时直接拒绝，而不是悄悄直连
  bool pacRejectFallback = false;

  /// 出口 IP 互斥：开=每个运行端口的真实出口 IP 不许重复（撞了自动换同地区节点）
  bool egressMutex = false;

  /// 节点列表「隐藏超时节点」：默认关，超时的节点也列出来（用户 2026-12-29 要求），
  /// 打开后只留通的和未测的。落盘，切页/重启不会自己变回去。
  bool hideTimeoutNodes = false;

  /// 第一个端口（兼容口 7897）的卡片收起成一条：只留端口名和出口 IP。
  /// 开关放在「本地端口」卡的运行中/连接那一行，落盘，重启不会自己展开。
  /// 用户 2026-12-30：默认就是收起的，要看整张卡再点「打开」。
  bool firstPortCollapsed = true;

  /// 总览页「全局流量」卡折叠成一行（用户 2026-12-30：折叠起来占小一点空间）。
  bool trafficCollapsed = false;

  /// 「复制链接」用的协议：socks5h / socks5 / http / https。
  /// 端口档案标题行选一次，标题行的「复制链接」与每张卡上的复制都按它拼。
  String linkScheme = 'socks5h';

  /// 「站点连通性」用哪个端口测（实例 id；空 = 第一个端口）。
  /// 用户 2026-12-29 要求：默认用第一个端口的出口，也可以自己选别的口。
  String sitesPortId = '';

  /// 「站点连通性」自动检测周期（分钟；0 = 不自动）。
  /// 必须落盘：用户 2026-12-28 报「设成别的间隔，重开客户端又变回 1 分钟」，
  /// 以前这个值只挂在内存里，重启就回默认。
  int sitesIntervalMin = 1;

  /// 节点测延迟的定时任务（分钟；0 = 关，默认关）。
  /// 用户 2026-12-28：不再默认周期测延迟，只按这个用户设定的定时任务跑；
  /// 另外启动、刷新订阅时各测一次，手动切节点时按需测那一个。
  int nodeProbeIntervalMin = 0;

  /// 用户自定义规则（前置覆盖层），按订阅 id 分开存：
  /// 切到别家订阅时不会被带走，切回来（同一家）原样恢复。
  final Map<String, List<String>> profileRules = {};

  /// 各策略组选过的节点，按「订阅 id → 组名 → 节点名」记：
  /// 订阅更新后组名还在就沿用，组名没了就当没选过（界面会提示组名对不上）。
  final Map<String, Map<String, String>> profilePicks = {};

  /// 外观：dark / light / system（默认深色）
  String themeMode = 'dark';

  /// 动态取色：跟随系统强调色给容器上色（品牌蓝仍用于按钮/图表）
  bool dynamicColor = false;

  String kernelPath = '';
  int pacPort = 7788;

  /// 全局网络选项：写进每个实例生成的配置（改完重启实例生效）
  ///
  /// - [tunMode]：虚拟网卡。默认关：本机同时有 Clash Verge / FlClash，
  ///   谁先抢到 TUN 网卡谁生效，第二个必然起不来，所以只能由用户显式开并自己确认。
  /// - [ipv6Mode]：关 / 开 / 仅 DNS（'off' | 'on' | 'dns'）
  /// - [dnsOverride]：用下面这串自定义 nameserver 覆盖内置 DNS
  bool tunMode = false;
  String ipv6Mode = 'off';
  bool dnsOverride = false;
  List<String> dnsServers = [];

  /// 出站网卡（全局默认）：写进每份生成配置的顶层 `interface-name`，
  /// 内核因此只从这块网卡出网。空 = 不写这一行，交给系统路由挑。
  /// 端口档案里可以另设网卡压过这个默认（见 [Instance.egressInterface]）。
  String egressInterface = '';

  /// 运行模式（对齐 Clash Verge 的「用户模式 / 服务模式」）
  ///
  /// - `user`：内核以当前用户权限运行，TUN / 系统代理在普通权限下可能建不起来；
  /// - `service`：内核以管理员权限运行（点「以管理员身份重启」后生效），TUN 不再受权限限制。
  ///
  /// 本工具没有安装常驻 Windows 服务，服务模式等价于「整个应用提权运行」，
  /// 界面里写清这一点，不假装装了系统服务。
  String runMode = 'user';

  /// 节点自动刷新间隔（分钟，0 = 关）。刷新只更新节点列表，不动手动选的节点。
  int autoRefreshMin = 0;

  /// 静默启动：开机/自启时不弹主窗口，直接缩到托盘
  bool silentStart = false;

  /// 界面语言：zh（简中）/ zh-hant（繁中）/ en（English）/ ja（日本語）
  String language = 'zh';

  String get stateFile => p.join(dataDir, 'app.json');
  String get instancesDir => p.join(dataDir, 'instances');

  /// 数据目录的目录名（改名后）。旧版目录名见 [kLegacyDataSlug]，只用于一次性迁移。
  static const String dataSlug = 'egress-nest';

  /// 改名前的数据目录名：旧版本的订阅、设置、端口档案都在这个目录里。
  /// 首次启动时 migrateLegacyDataDir() 会把它复制进新目录，旧目录原样保留（不删、不覆盖）。
  static const String kLegacyDataSlug = 'mihomo-port-hub';

  static String? _appDataRoot() {
    final appData = Platform.environment['APPDATA'];
    return (appData != null && appData.isNotEmpty) ? appData : null;
  }

  /// 老版本数据迁移：只在「旧目录有 app.json、新目录没有 app.json」时把整棵树复制过去。
  /// 复制不覆盖已有文件；任何异常都吞掉，退回旧目录也能用（不静默丢配置）。
  static void migrateLegacyDataDir() {
    final root = _appDataRoot();
    if (root == null) return;
    try {
      final legacy = Directory(p.join(root, kLegacyDataSlug, 'data'));
      final target = Directory(p.join(root, dataSlug, 'data'));
      if (!File(p.join(legacy.path, 'app.json')).existsSync()) return;
      if (File(p.join(target.path, 'app.json')).existsSync()) return;
      _copyTree(legacy, target);
    } catch (_) {
      // 迁移失败不阻断启动：_defaultDataDir 仍指向新目录，用户可在设置里看到路径
    }
  }

  /// 递归复制，已存在的目标文件不覆盖（宁可保留新目录里更新的副本）
  static void _copyTree(Directory src, Directory dst) {
    dst.createSync(recursive: true);
    for (final entity in src.listSync(followLinks: false)) {
      final name = p.basename(entity.path);
      final dest = p.join(dst.path, name);
      if (entity is Directory) {
        _copyTree(entity, Directory(dest));
      } else if (entity is File) {
        if (File(dest).existsSync()) continue;
        try {
          entity.copySync(dest);
        } catch (_) {}
      }
    }
  }

  static String _defaultDataDir() {
    final appData = _appDataRoot();
    if (appData != null) {
      return p.join(appData, dataSlug, 'data');
    }
    return p.join(Directory.current.path, 'data');
  }

  Future<void> load() async {
    final dir = Directory(dataDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final file = File(stateFile);
    if (!file.existsSync()) return;
    try {
      final raw = jsonDecode(await file.readAsString());
      if (raw is! Map<String, dynamic>) return;
      final settings = raw['settings'];
      if (settings is Map<String, dynamic>) {
        kernelPath = (settings['kernelPath'] ?? '') as String;
        themeMode = (settings['themeMode'] ?? 'dark') as String;
        dynamicColor = (settings['dynamicColor'] ?? false) == true;
        final port = settings['port'];
        if (port is num && port >= 1024 && port <= 65535) {
          pacPort = port.toInt();
        }
      }
      final list = raw['instances'];
      if (list is List) {
        instances
          ..clear()
          ..addAll(
            list.whereType<Map<String, dynamic>>().map(Instance.fromJson),
          );
      }
      final routes = raw['routes'];
      if (routes is List) {
        // 老数据里可能出现完全重复的规则（同域名同匹配方式）：读进来就去重，
        // 只留第一条（顺序即优先级），其它规则不受影响，也不丢任何一条不同的规则。
        final seen = <String>{};
        final parsed = <RouteRule>[];
        for (final item in routes.whereType<Map<String, dynamic>>()) {
          final rule = RouteRule.fromJson(item);
          if (rule.domain.isEmpty) continue;
          if (!seen.add('${rule.match}|${rule.domain}')) continue;
          parsed.add(rule);
        }
        routeRules
          ..clear()
          ..addAll(parsed);
      }
      final pRules = raw['profileRules'];
      if (pRules is Map) {
        profileRules.clear();
        for (final entry in pRules.entries) {
          final value = entry.value;
          if (value is List) {
            profileRules['${entry.key}'] = value
                .whereType<String>()
                .map((item) => item.trim())
                .where((item) => item.isNotEmpty)
                .toList();
          }
        }
      }
      final pPicks = raw['profilePicks'];
      if (pPicks is Map) {
        profilePicks.clear();
        for (final entry in pPicks.entries) {
          final value = entry.value;
          if (value is Map) {
            profilePicks['${entry.key}'] = {
              for (final item in value.entries)
                if (item.value is String && '${item.value}'.trim().isNotEmpty)
                  '${item.key}': '${item.value}'.trim(),
            };
          }
        }
      }
      final prefs = raw['nodePrefs'];
      if (prefs is Map) {
        nodePrefs.clear();
        for (final entry in prefs.entries) {
          if (entry.value is Map<String, dynamic>) {
            nodePrefs['${entry.key}'] = InstPrefs.fromJson(
              entry.value as Map<String, dynamic>,
            );
          }
        }
      }
      final subAuto = raw['subUpdateMin'];
      if (subAuto is num && subAuto >= 0 && subAuto <= 24 * 60) {
        subUpdateMin = subAuto.toInt();
      }
      minimizeToTray = raw['minimizeToTray'] == true;
      maskExitIp = raw['maskExitIp'] == true;
      final runTotals = raw['runTotalMs'];
      if (runTotals is Map) {
        runTotalMs.clear();
        for (final entry in runTotals.entries) {
          final value = entry.value;
          if (value is num && value >= 0) {
            runTotalMs['${entry.key}'] = value.toInt();
          }
        }
      }
      systemTakeover = raw['systemTakeover'] == true;
      takeoverMode = (raw['takeoverMode'] ?? 'pac') == 'port' ? 'port' : 'pac';
      final backup = raw['sysBackup'];
      if (backup is Map) {
        sysBackup.clear();
        for (final entry in backup.entries) {
          final value = entry.value;
          sysBackup['${entry.key}'] = value is String ? value : null;
        }
      }
      final software = raw['softwareRules'];
      if (software is List) {
        softwareRules
          ..clear()
          ..addAll(
            software
                .whereType<Map<String, dynamic>>()
                .map(SoftwareRule.fromJson)
                .where((rule) => rule.process.isNotEmpty),
          );
      }
      final pool = raw['pool'];
      if (pool is Map) {
        final interval = pool['interval'];
        if (interval is num && interval >= 10 && interval <= 3600) {
          poolInterval = interval.toInt();
        }
        final threshold = pool['threshold'];
        if (threshold is num && threshold >= 100 && threshold <= 20000) {
          poolThreshold = threshold.toInt();
        }
        final cooldown = pool['cooldown'];
        if (cooldown is num && cooldown >= 0 && cooldown <= 3600) {
          poolCooldown = cooldown.toInt();
        }
        final order = pool['order'];
        if (order is List) {
          poolOrder
            ..clear()
            ..addAll(order.whereType<String>());
        }
      }
      final migrated = raw['migrated'];
      if (migrated is Map) {
        compatPortMigrated = migrated['compatPort'] == true;
        ctrlPortAligned = migrated['ctrlPort'] == true;
      }
      defaultRouteId = (raw['defaultRoute'] ?? '') as String;
      final net = raw['net'];
      if (net is Map) {
        tunMode = net['tun'] == true;
        final v6 = net['ipv6'];
        ipv6Mode = (v6 == 'on' || v6 == 'dns') ? v6 as String : 'off';
        dnsOverride = net['dnsOverride'] == true;
        runMode = net['runMode'] == 'service' ? 'service' : 'user';
        egressInterface = ((net['interface'] ?? '') as String).trim();
        final servers = net['dnsServers'];
        if (servers is List) {
          dnsServers
            ..clear()
            ..addAll(
              servers
                  .whereType<String>()
                  .map((item) => item.trim())
                  .where((item) => item.isNotEmpty),
            );
        }
      }
      final autoRefresh = raw['autoRefreshMin'];
      if (autoRefresh is num && autoRefresh >= 0 && autoRefresh <= 24 * 60) {
        autoRefreshMin = autoRefresh.toInt();
      }
      silentStart = raw['silentStart'] == true;
      final lang = raw['language'];
      language = (lang == 'en' || lang == 'zh-hant' || lang == 'ja')
          ? lang as String
          : 'zh';
      final single = raw['single'];
      if (single is Map<String, dynamic>) {
        singleSubscription = (single['subscription'] ?? '') as String;
        final port = single['port'];
        if (port is num && port >= 1024 && port <= 65535)
          singlePort = port.toInt();
        singleNode = (single['node'] ?? '') as String;
        singleAuto = single['auto'] == true;
        singleMode = (single['mode'] ?? 'rule') as String;
        final sitesRaw = single['sites'];
        if (sitesRaw is List) {
          sites.clear();
          for (final item in sitesRaw.whereType<Map>()) {
            final name = '${item['name'] ?? ''}'.trim();
            final url = '${item['url'] ?? ''}'.trim();
            if (name.isNotEmpty && url.isNotEmpty) {
              sites.add({'name': name, 'url': url});
            }
          }
        }
        singleSecret = (single['secret'] ?? '') as String;
        final subs = single['subs'];
        if (subs is List) {
          singleSubscriptions
            ..clear()
            ..addAll(
              subs
                  .whereType<String>()
                  .map((item) => item.trim())
                  .where((item) => item.isNotEmpty)
                  .toSet(),
            );
        }
        if (singleSubscription.isNotEmpty &&
            !singleSubscriptions.contains(singleSubscription)) {
          singleSubscriptions.insert(0, singleSubscription);
        }
      }
      activeMode = (raw['activeMode'] ?? 'multi') == 'single'
          ? 'single'
          : 'multi';
      pacRejectFallback = raw['pacRejectFallback'] == true;
      egressMutex = raw['egressMutex'] == true;
      hideTimeoutNodes = raw['hideTimeoutNodes'] == true;
      firstPortCollapsed = raw['firstPortCollapsed'] != false;
      trafficCollapsed = raw['trafficCollapsed'] == true;
      final scheme = raw['linkScheme'];
      linkScheme = const ['socks5h', 'socks5', 'http', 'https'].contains(scheme)
          ? scheme as String
          : 'socks5h';
      sitesPortId = '${raw['sitesPortId'] ?? ''}';
      final sitesMin = raw['sitesIntervalMin'];
      if (sitesMin is num && sitesMin >= 0 && sitesMin <= 24 * 60) {
        sitesIntervalMin = sitesMin.toInt();
      }
      final nodeMin = raw['nodeProbeIntervalMin'];
      if (nodeMin is num && nodeMin >= 0 && nodeMin <= 24 * 60) {
        nodeProbeIntervalMin = nodeMin.toInt();
      }
      // 必须先于下面的 adoptSource 解析：墓碑决定哪些来源不再收编回订阅库
      final tombstones = raw['deletedSubs'];
      if (tombstones is List) {
        deletedSubs
          ..clear()
          ..addAll(
            tombstones
                .whereType<String>()
                .map((item) => item.trim())
                .where((item) => item.isNotEmpty),
          );
      }
      final profs = raw['profiles'];
      if (profs is List) {
        profiles
          ..clear()
          ..addAll(
            profs
                .whereType<Map<String, dynamic>>()
                .map(SubProfile.fromJson)
                .where((item) => item.source.isNotEmpty),
          );
      }
      // 老数据迁移：只在订阅库还是空的时候，才把实例/单口里用过的订阅收编回来
      // （升级前的老配置没有订阅库，靠这个兜底）。订阅库已经有内容时，库就是唯一
      // 事实来源：单端口历史里那些已经不在库里的地址不许再被收编，否则「删掉的
      // 订阅重启后又出现」（用户 2026-12-28 实机反馈）。
      final libraryEmpty = profiles.isEmpty;
      for (final inst in instances) {
        adoptSource(inst.subscription);
      }
      adoptSource(singleSubscription);
      if (libraryEmpty) {
        for (final sub in singleSubscriptions) {
          adoptSource(sub);
        }
      }
      // 历史里指向「库里没有、也没被重新添加」的地址：清掉，别留着一条死快捷项。
      // 上面已按需收编过，所以老配置里合法的历史项此刻都能查到 profile。
      singleSubscriptions.removeWhere((sub) => findProfile(sub) == null);
      // 单端口当前订阅指向一个库里没有的地址：清空（界面明说没选订阅），
      // 不要拿着已删订阅的地址继续跑。老配置在 libraryEmpty 时已被上面收编，不受影响。
      if (singleSubscription.isNotEmpty &&
          findProfile(singleSubscription) == null) {
        singleSubscription = '';
      }
      if (singleSecret.isEmpty) singleSecret = _makeSecret();
      // 老配置迁移：从没改过默认（仍是 7890）的跟着换到新默认口，
      // 用户自己改过的端口一律保留（那是他的选择，不能替人换）。
      if (singlePort == kLegacyDefaultSinglePort) {
        var target = kDefaultSinglePort;
        for (var i = 0; i < 200; i++) {
          final ctrl = ctrlPortFor(target);
          final clash = instances.any(
            (inst) =>
                inst.port == target ||
                inst.ctrlPort == target ||
                inst.port == ctrl ||
                inst.ctrlPort == ctrl,
          );
          if (!clash && await portFree(target) && await portFree(ctrl)) break;
          target += 1;
        }
        singlePort = target;
        singlePortMigrated = true;
        singlePortMigrationFrom = kLegacyDefaultSinglePort;
        singlePortMigrationTo = target;
      }
      final targets = raw['speedTargets'];
      if (targets is List) {
        final parsed = targets
            .whereType<String>()
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (parsed.isNotEmpty) {
          speedTargets
            ..clear()
            ..addAll(parsed);
        }
      }
    } on FormatException {
      // 文件损坏时先备份再从空状态启动，绝不清空用户数据
      final backup =
          '$stateFile.broken-${DateTime.now().millisecondsSinceEpoch}';
      try {
        await file.rename(backup);
      } catch (_) {}
    }
  }

  Future<void> _saveChain = Future<void>.value();
  int _saveSeq = 0;

  /// 所有落盘串行执行：后台累计时长、切模式、各页保存可能同时调用 save()，
  /// 以前都抢同一个 app.json.tmp，rename 时找不到文件直接抛
  /// PathNotFoundException（用户 2027-01-02 切模式实测）。
  Future<void> save() {
    final next = _saveChain.then((_) => _writeState());
    _saveChain = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  Future<void> _writeState() async {
    final dir = Directory(dataDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final payload = {
      'version': 1,
      'settings': {
        'kernelPath': kernelPath,
        'port': pacPort,
        'themeMode': themeMode,
        'dynamicColor': dynamicColor,
      },
      'instances': instances.map((item) => item.toJson()).toList(),
      'profiles': profiles.map((item) => item.toJson()).toList(),
      'deletedSubs': deletedSubs,
      'routes': routeRules.map((rule) => rule.toJson()).toList(),
      'profileRules': profileRules,
      'profilePicks': profilePicks,
      'softwareRules': softwareRules.map((rule) => rule.toJson()).toList(),
      'nodePrefs': {
        for (final entry in nodePrefs.entries) entry.key: entry.value.toJson(),
      },
      'subUpdateMin': subUpdateMin,
      'minimizeToTray': minimizeToTray,
      'maskExitIp': maskExitIp,
      'runTotalMs': runTotalMs,
      'systemTakeover': systemTakeover,
      'takeoverMode': takeoverMode,
      'sysBackup': sysBackup,
      'pool': {
        'interval': poolInterval,
        'threshold': poolThreshold,
        'cooldown': poolCooldown,
        'order': poolOrder,
      },
      'migrated': {
        'compatPort': compatPortMigrated,
        'ctrlPort': ctrlPortAligned,
      },
      'defaultRoute': defaultRouteId,
      'net': {
        'tun': tunMode,
        'ipv6': ipv6Mode,
        'dnsOverride': dnsOverride,
        'dnsServers': dnsServers,
        'runMode': runMode,
        'interface': egressInterface,
      },
      'autoRefreshMin': autoRefreshMin,
      'silentStart': silentStart,
      'language': language,
      'speedTargets': speedTargets,
      'activeMode': activeMode,
      'pacRejectFallback': pacRejectFallback,
      'egressMutex': egressMutex,
      'hideTimeoutNodes': hideTimeoutNodes,
      'firstPortCollapsed': firstPortCollapsed,
      'trafficCollapsed': trafficCollapsed,
      'linkScheme': linkScheme,
      'sitesPortId': sitesPortId,
      'sitesIntervalMin': sitesIntervalMin,
      'nodeProbeIntervalMin': nodeProbeIntervalMin,
      'single': {
        'subscription': singleSubscription,
        'subs': singleSubscriptions,
        'port': singlePort,
        'node': singleNode,
        'auto': singleAuto,
        'mode': singleMode,
        'secret': singleSecret,
        'sites': sites,
      },
    };
    // 每次用独立临时名，即使有残留/并发也不会互相覆盖；成功后原子替换。
    final tmp = File('$stateFile.tmp.$pid.${_saveSeq++}');
    await tmp.writeAsString(
      const JsonEncoder.withIndent('  ').convert(payload),
    );
    try {
      await tmp.rename(stateFile);
    } catch (_) {
      try {
        if (tmp.existsSync()) tmp.deleteSync();
      } catch (_) {}
      rethrow;
    }
  }

  Instance? find(String id) {
    for (final item in instances) {
      if (item.id == id) return item;
    }
    return null;
  }

  /// 单端口模式的内核控制口：跟着代理端口走，避开已占用的端口
  int get singleCtrlPort => ctrlPortFor(singlePort);

  /// 给定代理端口时它的控制口（也让「改端口前先试算」的校验用同一套规则）
  int ctrlPortFor(int port) {
    var candidate = port + 1000;
    if (candidate > 65535) candidate = port - 1000;
    for (var i = 0; i < 50; i++) {
      final used = instances.any(
        (item) => item.ctrlPort == candidate || item.port == candidate,
      );
      if (!used && candidate != port) break;
      candidate += 1;
      if (candidate > 65535) candidate = port - 1000 + i + 1;
    }
    return candidate;
  }

  static String _makeSecret() {
    const chars =
        'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final rnd = Random();
    return List.generate(24, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  /// 首次使用单端口模式时补一个控制口密钥
  String ensureSingleSecret() {
    if (singleSecret.isEmpty) singleSecret = _makeSecret();
    return singleSecret;
  }

  /// 记住一个用过的单口订阅（去重、最近的在最前、最多 20 条）
  void rememberSingleSubscription(String value) {
    final item = value.trim();
    if (item.isEmpty) return;
    singleSubscriptions.removeWhere((old) => old == item);
    singleSubscriptions.insert(0, item);
    while (singleSubscriptions.length > 20) {
      singleSubscriptions.removeLast();
    }
  }

  // ------------------------------------------------------------ 订阅库

  /// 把一个来源收编进订阅库（已存在则直接返回），名称自动取主机名/文件名
  SubProfile? adoptSource(String source) {
    final src = source.trim();
    if (src.isEmpty) return null;
    // 用户删过的来源不再收编回订阅库，否则「删掉的订阅重启后又出现」
    if (deletedSubs.contains(src)) return null;
    for (final item in profiles) {
      if (item.source == src) return item;
    }
    final profile = SubProfile(
      id: _makeProfileId(),
      name: _autoName(src),
      source: src,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    profiles.add(profile);
    return profile;
  }

  /// 添加一条订阅；同一来源重复添加时只更新名称
  SubProfile addProfile(String name, String source) {
    final src = source.trim();
    if (src.isEmpty) throw StateError('订阅地址不能为空');
    // 用户主动重新加回同一地址：撤掉墓碑，别让「加回来的」下次启动又被吞掉
    deletedSubs.remove(src);
    final existing = findProfile(src);
    if (existing != null) {
      if (name.trim().isNotEmpty) existing.name = name.trim();
      return existing;
    }
    final profile = SubProfile(
      id: _makeProfileId(),
      name: name.trim().isEmpty ? _autoName(src) : name.trim(),
      source: src,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
    profiles.add(profile);
    return profile;
  }

  void removeProfile(String id) {
    final hit = profiles.where((item) => item.id == id).toList();
    if (hit.isEmpty) return;
    for (final item in hit) {
      // 记墓碑：单端口历史 / 单端口当前 / 实例订阅里残留的同一地址，
      // 下次启动不许再被 adoptSource 收编回来
      if (!deletedSubs.contains(item.source)) deletedSubs.add(item.source);
      while (deletedSubs.length > 50) {
        deletedSubs.removeAt(0);
      }
      // 同一份地址从单端口历史里顺手清掉，别留着一条指向已删订阅的快捷项
      singleSubscriptions.removeWhere((old) => old == item.source);
      // 单端口当前跑的就是它：清空让界面明说「还没选订阅」，不要继续指向已删订阅
      if (singleSubscription == item.source) singleSubscription = '';
    }
    profiles.removeWhere((item) => item.id == id);
  }

  SubProfile? findProfile(String source) {
    final src = source.trim();
    for (final item in profiles) {
      if (item.source == src) return item;
    }
    return null;
  }

  String _makeProfileId() {
    final rand = Random.secure();
    return 's_${List.generate(4, (_) => rand.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  }

  static String _autoName(String source) {
    if (source.startsWith('http://') || source.startsWith('https://')) {
      final host = Uri.tryParse(source)?.host ?? '';
      return host.isEmpty ? '订阅' : host;
    }
    final last = source.split(RegExp(r'[\\/]')).last;
    final name = last.replaceAll(
      RegExp(r'\.(ya?ml|txt)$', caseSensitive: false),
      '',
    );
    return name.isEmpty ? '订阅' : name;
  }

  /// 取某个端口档案的节点偏好（没有就建一份空的）
  InstPrefs prefsFor(String instanceId) =>
      nodePrefs.putIfAbsent(instanceId, () => InstPrefs());

  /// 端口是否真的空着：先看实例表，再真去 bind 一次（能捕获 Clash Verge 等外部占用）
  Future<bool> portFree(int port, {String? ignoreId}) async {
    for (final inst in instances) {
      if (inst.id == ignoreId) continue;
      if (inst.port == port || inst.ctrlPort == port) return false;
    }
    ServerSocket? probe;
    try {
      probe = await ServerSocket.bind(
        InternetAddress.loopbackIPv4,
        port,
        shared: false,
      );
      return true;
    } on SocketException {
      return false;
    } finally {
      try {
        await probe?.close();
      } catch (_) {}
    }
  }

  /// 推荐一个空闲端口：从 [from] 起往上找，跳过实例表里已用的
  Future<int> suggestFreePort({
    int from = kMultiPortStart,
    String? ignoreId,
  }) async {
    var candidate = from < 1024 ? kMultiPortStart : from;
    for (var i = 0; i < 400; i++) {
      final used = instances.any(
        (inst) =>
            inst.id != ignoreId &&
            (inst.port == candidate || inst.ctrlPort == candidate),
      );
      // 控制口是「端口 + 1000」：这个位置的控制口被别人占了，就整格跳过，
      // 否则会出现 17890 配 18891 这种对不上的情况。
      final paired = candidate + 1000 <= 65535
          ? candidate + 1000
          : candidate - 1000;
      final ctrlTaken = instances.any(
        (inst) =>
            inst.id != ignoreId &&
            (inst.port == paired || inst.ctrlPort == paired),
      );
      if (!used &&
          !ctrlTaken &&
          await portFree(candidate, ignoreId: ignoreId)) {
        return candidate;
      }
      candidate += 1;
      if (candidate > 65535) candidate = kMultiPortStart + i;
    }
    return from;
  }

  /// 端口冲突检查：实例表冲突 + 系统占用，冲突时把推荐端口一起带回去
  Future<String?> checkPortConflict(
    int port,
    int ctrlPort, {
    String? ignoreId,
  }) async {
    final basic = validatePorts(port, ctrlPort, ignoreId: ignoreId);
    if (basic != null) return basic;
    if (port == ctrlPort) return '代理端口与控制端口不能相同';
    if (!await portFree(port, ignoreId: ignoreId)) {
      // 兼容口被占时不要建议 7898——多实例往后排从 kMultiPortStart 起
      final free = await suggestFreePort(
        from: port == kCompatPort ? kMultiPortStart : port + 1,
        ignoreId: ignoreId,
      );
      return '端口 $port 已被其它程序占用（常见是 Clash Verge / 旧内核），建议改用 $free';
    }
    if (!await portFree(ctrlPort, ignoreId: ignoreId)) {
      final free = await suggestFreePort(
        from: ctrlPort + 1,
        ignoreId: ignoreId,
      );
      return '控制端口 $ctrlPort 已被其它程序占用，建议改用 $free';
    }
    return null;
  }

  /// 端口规则：1024–65535、互不相同、代理端口不能等于控制端口
  String? validatePorts(int port, int ctrlPort, {String? ignoreId}) {
    if (port < 1024 || port > 65535) return '代理端口需在 1024–65535 之间';
    if (ctrlPort < 1024 || ctrlPort > 65535) return '控制端口需在 1024–65535 之间';
    if (port == ctrlPort) return '代理端口与控制端口不能相同';
    for (final inst in instances) {
      if (inst.id == ignoreId) continue;
      if (inst.port == port) return '代理端口 $port 已被实例「${inst.name}」占用';
      if (inst.ctrlPort == ctrlPort)
        return '控制端口 $ctrlPort 已被实例「${inst.name}」占用';
    }
    return null;
  }
}
