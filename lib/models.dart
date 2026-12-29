/// 实例与运行时状态的数据模型。
/// 字段名与 Node 版 data/app.json 保持一致，方便直接复用已有数据。
library;

class Instance {
  Instance({
    required this.id,
    required this.name,
    required this.port,
    required this.ctrlPort,
    required this.secret,
    this.subscription = '',
    this.mode = 'rule',
    this.note = '',
    List<String>? poolIds,
    this.pickKind = 'sub',
    this.pickValue = '',
    this.udp = true,
    this.autoStart = false,
    this.autoFailover = true,
    this.speedInterval = 0,
    this.delayThreshold = 800,
    this.pinned = false,
    this.allowLan = false,
    this.lanUser = '',
    this.lanPass = '',
    this.ruleDomesticDirect = false,
    this.ruleAdBlock = false,
    this.streamRegion = '',
    this.ruleSource = 'fixed',
    this.ruleProfileId = '',
    this.egressInterface = '',
    int? createdAt,
    int? updatedAt,
  }) : poolIds = poolIds ?? <String>[],
       createdAt = createdAt ?? DateTime.now().millisecondsSinceEpoch,
       updatedAt = updatedAt ?? DateTime.now().millisecondsSinceEpoch;

  final String id;
  String name;
  int port;
  int ctrlPort;
  String secret;

  /// 旧模式（整条订阅直连 provider）；节点池模式下只作为「首个订阅」记录，不再按端口重复导入
  String subscription;
  String mode;
  String note;

  /// 参与共享节点池的订阅 id 列表（空 = 旧模式，按 [subscription] 走 provider）
  List<String> poolIds;

  /// 节点选择方式：sub（旧：整条订阅）/ node（钉住单个节点）/ region（地区池）
  String pickKind;

  /// pickKind=node 时是节点名，=region 时是地区代码（HK/JP/…）
  String pickValue;

  /// mihomo 的 udp 开关
  bool udp;

  /// 应用启动后自动拉起这个端口
  bool autoStart;

  /// 地区池：当前节点不可用时自动切同地区其它节点
  bool autoFailover;

  /// 自动测速间隔（秒），0 = 关
  int speedInterval;

  /// 延迟阈值（毫秒），超过就换节点
  int delayThreshold;

  /// 手动钉住：钉住后自动切换不会动它
  bool pinned;

  /// 局域网共享（默认关）：关掉时只绑 127.0.0.1
  bool allowLan;
  String lanUser;
  String lanPass;

  /// 常用规则集开关（写进这个端口的内核配置）
  bool ruleDomesticDirect;
  bool ruleAdBlock;
  String streamRegion;

  /// 规则来源三档（用户 2026-12-27 18:42 定版）：
  /// - fixed：固定出口（默认，不跑订阅原规则，全走本口地区节点，出口可预测）
  /// - original：原规则（完整跑指定订阅的策略组与规则，出口不固定、不可绑 MuseIsle）
  /// - custom：自定义规则集（跑本应用规则集，出口组指向本口节点）
  String ruleSource;

  /// ruleSource=original 时跑哪条订阅的整包（空 = 用本口 poolIds 的第一条）
  String ruleProfileId;

  /// 出站网卡（写进内核配置顶层 interface-name，决定「从哪块网卡出去」）
  ///
  /// - 空：跟随设置页的全局默认
  /// - `auto`：这个口强制不绑，由系统路由挑（用来压过全局默认）
  /// - 其它：网卡名（Windows 适配器名，例如「以太网」「WLAN 2」）
  String egressInterface;

  bool get usesOriginalRules => ruleSource == 'original';
  bool get usesCustomRules => ruleSource == 'custom';

  int createdAt;
  int updatedAt;

  /// 没有订阅时该端口就是直连，出口 IP 等于本机公网 IP
  bool get directOnly => subscription.trim().isEmpty && poolIds.isEmpty;

  /// 是否走共享节点池（新玩法）
  bool get usesPool => poolIds.isNotEmpty;

  Instance copyWith({
    String? name,
    int? port,
    int? ctrlPort,
    String? subscription,
    String? mode,
    String? note,
    List<String>? poolIds,
    String? pickKind,
    String? pickValue,
    bool? udp,
    bool? autoStart,
    bool? autoFailover,
    int? speedInterval,
    int? delayThreshold,
    bool? pinned,
    bool? allowLan,
    String? lanUser,
    String? lanPass,
    bool? ruleDomesticDirect,
    bool? ruleAdBlock,
    String? streamRegion,
    String? ruleSource,
    String? ruleProfileId,
    String? egressInterface,
  }) {
    return Instance(
      id: id,
      name: name ?? this.name,
      port: port ?? this.port,
      ctrlPort: ctrlPort ?? this.ctrlPort,
      secret: secret,
      subscription: subscription ?? this.subscription,
      mode: mode ?? this.mode,
      note: note ?? this.note,
      poolIds: poolIds ?? List<String>.from(this.poolIds),
      pickKind: pickKind ?? this.pickKind,
      pickValue: pickValue ?? this.pickValue,
      udp: udp ?? this.udp,
      autoStart: autoStart ?? this.autoStart,
      autoFailover: autoFailover ?? this.autoFailover,
      speedInterval: speedInterval ?? this.speedInterval,
      delayThreshold: delayThreshold ?? this.delayThreshold,
      pinned: pinned ?? this.pinned,
      allowLan: allowLan ?? this.allowLan,
      lanUser: lanUser ?? this.lanUser,
      lanPass: lanPass ?? this.lanPass,
      ruleDomesticDirect: ruleDomesticDirect ?? this.ruleDomesticDirect,
      ruleAdBlock: ruleAdBlock ?? this.ruleAdBlock,
      streamRegion: streamRegion ?? this.streamRegion,
      ruleSource: ruleSource ?? this.ruleSource,
      ruleProfileId: ruleProfileId ?? this.ruleProfileId,
      egressInterface: egressInterface ?? this.egressInterface,
      createdAt: createdAt,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'port': port,
    'ctrlPort': ctrlPort,
    'secret': secret,
    'subscription': subscription,
    'mode': mode,
    'note': note,
    'poolIds': poolIds,
    'pickKind': pickKind,
    'pickValue': pickValue,
    'udp': udp,
    'autoStart': autoStart,
    'autoFailover': autoFailover,
    'speedInterval': speedInterval,
    'delayThreshold': delayThreshold,
    'pinned': pinned,
    'allowLan': allowLan,
    'lanUser': lanUser,
    'lanPass': lanPass,
    'ruleDomesticDirect': ruleDomesticDirect,
    'ruleAdBlock': ruleAdBlock,
    'streamRegion': streamRegion,
    'ruleSource': ruleSource,
    'ruleProfileId': ruleProfileId,
    'egressInterface': egressInterface,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  factory Instance.fromJson(Map<String, dynamic> json) => Instance(
    id: json['id'] as String,
    name: (json['name'] ?? '') as String,
    port: (json['port'] as num).toInt(),
    ctrlPort: (json['ctrlPort'] as num).toInt(),
    secret: (json['secret'] ?? '') as String,
    subscription: (json['subscription'] ?? '') as String,
    mode: (json['mode'] ?? 'rule') as String,
    note: (json['note'] ?? '') as String,
    poolIds: (json['poolIds'] is List)
        ? (json['poolIds'] as List).whereType<String>().toList()
        : <String>[],
    pickKind: (json['pickKind'] ?? 'sub') as String,
    pickValue: (json['pickValue'] ?? '') as String,
    udp: json['udp'] != false,
    autoStart: json['autoStart'] == true,
    autoFailover: json['autoFailover'] != false,
    speedInterval: (json['speedInterval'] as num?)?.toInt() ?? 0,
    delayThreshold: (json['delayThreshold'] as num?)?.toInt() ?? 800,
    pinned: json['pinned'] == true,
    allowLan: json['allowLan'] == true,
    lanUser: (json['lanUser'] ?? '') as String,
    lanPass: (json['lanPass'] ?? '') as String,
    ruleDomesticDirect: json['ruleDomesticDirect'] == true,
    ruleAdBlock: json['ruleAdBlock'] == true,
    streamRegion: (json['streamRegion'] ?? '') as String,
    ruleSource: (json['ruleSource'] ?? 'fixed') as String,
    ruleProfileId: (json['ruleProfileId'] ?? '') as String,
    egressInterface: (json['egressInterface'] ?? '') as String,
    createdAt: (json['createdAt'] as num?)?.toInt(),
    updatedAt: (json['updatedAt'] as num?)?.toInt(),
  );
}

/// 域名规则的匹配方式：后缀（含子域）/ 精确 / 关键词
const String kMatchSuffix = 'suffix';
const String kMatchExact = 'exact';
const String kMatchKeyword = 'keyword';

String matchKindLabel(String kind) => switch (kind) {
  kMatchExact => '精确',
  kMatchKeyword => '关键词',
  _ => '后缀',
};

/// PAC 分流规则：某个域名走某个端口档案（instanceId 为空表示直连）
class RouteRule {
  RouteRule({
    required this.domain,
    required this.instanceId,
    this.match = kMatchSuffix,
    this.enabled = true,
  });

  String domain;
  String instanceId;

  /// suffix / exact / keyword
  String match;
  bool enabled;

  Map<String, dynamic> toJson() => {
    'domain': domain,
    'instanceId': instanceId,
    'match': match,
    'enabled': enabled,
  };

  factory RouteRule.fromJson(Map<String, dynamic> json) => RouteRule(
    domain: (json['domain'] ?? '') as String,
    instanceId: (json['instanceId'] ?? '') as String,
    match: (json['match'] ?? kMatchSuffix) as String,
    enabled: json['enabled'] != false,
  );
}

/// 软件规则：进程名 → 目标端口档案。
///
/// 诚实前提：PAC 只看得到域名，看不到进程，所以这条规则**不由 PAC 生效**；
/// 它只是「告诉你去哪个软件里填哪个端口」，可选把 PROCESS-NAME 写进目标端口的内核配置，
/// 但那只在该进程流量真的进了内核/TUN 时才有意义。
class SoftwareRule {
  SoftwareRule({
    required this.process,
    required this.instanceId,
    this.enabled = true,
  });

  String process;
  String instanceId;
  bool enabled;

  Map<String, dynamic> toJson() => {
    'process': process,
    'instanceId': instanceId,
    'enabled': enabled,
  };

  factory SoftwareRule.fromJson(Map<String, dynamic> json) => SoftwareRule(
    process: (json['process'] ?? '') as String,
    instanceId: (json['instanceId'] ?? '') as String,
    enabled: json['enabled'] != false,
  );
}

/// 每个端口档案的节点偏好：优先级只看这里，不塞进内核配置。
///
/// 优先级：手动钉住 > 优先节点列表（可拖拽排序）> 订阅顺序 > 地区池自动选优。
class InstPrefs {
  InstPrefs({
    this.pinnedNode = '',
    this.manualNode = '',
    List<String>? preferred,
    Set<String>? starred,
    Set<String>? blocked,
    this.switchBack = false,
    this.switchBackCooldown = 180,
  }) : preferred = preferred ?? <String>[],
       starred = starred ?? <String>{},
       blocked = blocked ?? <String>{};

  /// 手动钉住的节点名（空 = 没钉）
  String pinnedNode;

  /// 用户在节点列表里手动选的节点（空 = 自动）。
  /// 非空时自动逻辑（地区池选优/接管切回/健康检查）一律不许改 PROXY 组，
  /// 只有用户自己点回 AUTO 才恢复自动——这是「选了节点出口却不变」的根治点。
  String manualNode;

  bool get isManual => manualNode.isNotEmpty;

  /// 优先节点列表：顺序就是优先级，界面上可拖拽排序
  final List<String> preferred;

  /// 星标（加分）/ 拉黑（永不自动选）
  final Set<String> starred;
  final Set<String> blocked;

  /// 高优先节点恢复后是否切回去
  bool switchBack;

  /// 切回冷却（秒），防来回抖动
  int switchBackCooldown;

  bool isBlocked(String name) => blocked.contains(name);
  bool isStarred(String name) => starred.contains(name);

  /// 这个节点在优先列表里的位置，-1 表示不在列表里
  int rankOf(String name) => preferred.indexOf(name);

  Map<String, dynamic> toJson() => {
    'pinnedNode': pinnedNode,
    'manualNode': manualNode,
    'preferred': preferred,
    'starred': starred.toList(),
    'blocked': blocked.toList(),
    'switchBack': switchBack,
    'switchBackCooldown': switchBackCooldown,
  };

  factory InstPrefs.fromJson(Map<String, dynamic> json) => InstPrefs(
    pinnedNode: (json['pinnedNode'] ?? '') as String,
    manualNode: (json['manualNode'] ?? '') as String,
    preferred: (json['preferred'] is List)
        ? (json['preferred'] as List).whereType<String>().toList()
        : <String>[],
    starred: (json['starred'] is List)
        ? (json['starred'] as List).whereType<String>().toSet()
        : <String>{},
    blocked: (json['blocked'] is List)
        ? (json['blocked'] as List).whereType<String>().toSet()
        : <String>{},
    switchBack: json['switchBack'] == true,
    switchBackCooldown: (json['switchBackCooldown'] as num?)?.toInt() ?? 180,
  );
}

/// 订阅库里的一个订阅：http(s) 链接或本机 YAML 路径
class SubProfile {
  SubProfile({
    required this.id,
    required this.name,
    required this.source,
    this.updatedAt = 0,
    this.localFile = '',
    this.size = 0,
    this.usedBytes = 0,
    this.totalBytes = 0,
    this.expireAt = 0,
    this.autoUpdateMin = 0,
    this.lastError = '',
    this.lastTryAt = 0,
    this.ruleCount = 0,
    this.groupCount = 0,
    this.providerCount = 0,
    this.hasDns = false,
    this.pkgError = '',
  });

  final String id;
  String name;
  String source;
  int updatedAt;

  /// 最近一次「更新订阅」下载到本地的相对路径（相对 data 目录），空表示还没下过
  String localFile;

  /// 最近一次下载的字节数
  int size;

  /// 订阅流量：已用 / 总量（0 表示订阅没给），到期时间（毫秒，0 表示不给）
  int usedBytes;
  int totalBytes;
  int expireAt;

  /// 自动更新间隔（分钟），0 = 关
  int autoUpdateMin;

  /// 最近一次更新失败的原因（非空 = 标红；旧节点一律保留）
  String lastError;
  int lastTryAt;

  /// 本地副本这一整包里有什么（用户要求：界面标明规则条数/组数，切换前可预览）
  int ruleCount;
  int groupCount;
  int providerCount;
  bool hasDns;

  /// 整包解析本身的问题（不是 YAML、没有 proxies…）
  String pkgError;

  int get leftBytes =>
      totalBytes <= 0 ? 0 : (totalBytes - usedBytes).clamp(0, totalBytes);

  /// 剩余天数：到期时间为空返回 null
  int? get daysLeft {
    if (expireAt <= 0) return null;
    final left = expireAt - DateTime.now().millisecondsSinceEpoch;
    return (left / 86400000).ceil();
  }

  /// 来源是不是网络订阅（否则当本地文件）
  bool get isRemote =>
      source.startsWith('http://') || source.startsWith('https://');

  /// 列表里显示的简短来源：远程取主机名，本地取文件名
  String get short {
    if (isRemote) {
      final host = Uri.tryParse(source)?.host ?? '';
      return host.isEmpty ? source : host;
    }
    return source.split(RegExp(r'[\\/]')).last;
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'source': source,
    'updatedAt': updatedAt,
    'localFile': localFile,
    'size': size,
    'usedBytes': usedBytes,
    'totalBytes': totalBytes,
    'expireAt': expireAt,
    'autoUpdateMin': autoUpdateMin,
    'lastError': lastError,
    'lastTryAt': lastTryAt,
    'ruleCount': ruleCount,
    'groupCount': groupCount,
    'providerCount': providerCount,
    'hasDns': hasDns,
    'pkgError': pkgError,
  };

  factory SubProfile.fromJson(Map<String, dynamic> json) => SubProfile(
    id: (json['id'] ?? '') as String,
    name: (json['name'] ?? '') as String,
    source: (json['source'] ?? '') as String,
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    localFile: (json['localFile'] ?? '') as String,
    size: (json['size'] as num?)?.toInt() ?? 0,
    usedBytes: (json['usedBytes'] as num?)?.toInt() ?? 0,
    totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
    expireAt: (json['expireAt'] as num?)?.toInt() ?? 0,
    autoUpdateMin: (json['autoUpdateMin'] as num?)?.toInt() ?? 0,
    lastError: (json['lastError'] ?? '') as String,
    lastTryAt: (json['lastTryAt'] as num?)?.toInt() ?? 0,
    ruleCount: (json['ruleCount'] as num?)?.toInt() ?? 0,
    groupCount: (json['groupCount'] as num?)?.toInt() ?? 0,
    providerCount: (json['providerCount'] as num?)?.toInt() ?? 0,
    hasDns: json['hasDns'] == true,
    pkgError: (json['pkgError'] ?? '') as String,
  );
}

enum InstStatus { stopped, starting, running, error }

extension InstStatusText on InstStatus {
  String get label => switch (this) {
    InstStatus.stopped => '已停止',
    InstStatus.starting => '启动中',
    InstStatus.running => '运行中',
    InstStatus.error => '异常',
  };
}

class InstMetrics {
  double up = 0;
  double down = 0;
  int conns = 0;
  String node = '';
  String nodeType = '';
  String exitIp = '';
  String exitCountry = '';
  String exitCountryCode = '';
  int exitIpAt = 0;
  String exitIpError = '';

  /// 正在经端口测出口（切换节点/刚启动时为 true，界面显示「检测中」而不是旧值）
  bool exitChecking = false;

  /// 这次出口是在哪个节点上测出来的（用来判断「选中节点与出口是否一致」）
  String exitNode = '';

  int latencyMs = 0;
  int totalUp = 0;
  int totalDown = 0;

  /// 出口 IP 的归属类型（用户 2026-12-28）：机房 / 住宅 / 移动网络 / 类型未知。
  /// 来源是 ip-api 数据库标注，**只作参考**，可能误判（广播 IP、住宅转售、库滞后）。
  String exitKind = '';

  /// 运营商名（ISP，缺失回落 org）
  String exitIsp = '';

  /// `as` 原文，形如 `AS13335 Cloudflare, Inc.`
  String exitAsn = '';

  /// ip-api 的 proxy 标记（有就显示，仅供提示）
  bool exitProxy = false;

  /// 归属信息是不是查过了（查到 / 查不到都算查过，界面据此区分「未知」与「还没查」）
  bool exitOrgDone = false;

  /// 最近 90 秒的速率采样（字节/秒），用于画曲线
  final List<double> upHist = [];
  final List<double> downHist = [];

  void pushHistory(double upRate, double downRate) {
    upHist.add(upRate);
    downHist.add(downRate);
    if (upHist.length > 90) upHist.removeAt(0);
    if (downHist.length > 90) downHist.removeAt(0);
  }

  void resetCounters() {
    up = 0;
    down = 0;
    conns = 0;
    totalUp = 0;
    totalDown = 0;
    upHist.clear();
    downHist.clear();
  }
}

/// 一条实时请求（mihomo /connections 里的一项）
class ConnRow {
  ConnRow({
    required this.id,
    required this.host,
    required this.dest,
    required this.network,
    required this.rule,
    required this.chains,
    required this.up,
    required this.down,
    required this.start,
    required this.process,
    this.port = 0,
  });

  final String id;
  final String host;
  final String dest;
  final String network;
  final String rule;
  final String chains;
  final int up;
  final int down;
  final int start;
  final String process;

  /// 这条连接是哪个端口档案收的（连接日志里要能看出走的是哪个端口）
  final int port;

  String get target => host.isNotEmpty ? host : dest;

  factory ConnRow.fromJson(Map<String, dynamic> json, {int port = 0}) {
    final meta = (json['metadata'] as Map?) ?? const {};
    final host = (meta['host'] ?? '') as String;
    final destIp = (meta['destinationIP'] ?? '') as String;
    final destPort = (meta['destinationPort'] ?? '') as String;
    final chains = json['chains'];
    return ConnRow(
      id: (json['id'] ?? '') as String,
      host: host,
      dest: destIp.isEmpty
          ? ''
          : '$destIp${destPort.isEmpty ? '' : ':$destPort'}',
      network: (meta['network'] ?? '') as String,
      rule:
          '${meta['type'] ?? ''} ${json['rule'] ?? ''}${(json['rulePayload'] ?? '') == '' ? '' : '(${json['rulePayload']})'}'
              .trim(),
      chains: chains is List ? chains.whereType<String>().join(' → ') : '',
      up: (json['upload'] as num?)?.toInt() ?? 0,
      down: (json['download'] as num?)?.toInt() ?? 0,
      start:
          DateTime.tryParse('${json['start'] ?? ''}')?.millisecondsSinceEpoch ??
          0,
      process: (meta['process'] ?? '') as String,
      port: port,
    );
  }
}

class InstRuntime {
  InstStatus status = InstStatus.stopped;
  int pid = 0;
  int startedAt = 0;
  String error = '';
  final InstMetrics metrics = InstMetrics();

  /// 最近一次拉到的连接明细，供「请求监控」实时显示
  final List<ConnRow> connRows = [];

  /// 节点池/地区池的实时状态
  final PoolRuntime pool = PoolRuntime();

  /// 控制口连续失败次数：连续 3 次不通就认定内核已退出，把状态改成错误
  int ctrlMiss = 0;

  /// 这一轮内核启动时用的 TUN 开关（null＝还没起来过）。
  /// 设置页拿它跟当前 store.tunMode 比，标「已生效 / 待重启」。
  bool? tunAtStart;

  bool get running => status == InstStatus.running;
}

/// 手动锁定/钉住的节点最多容忍几次「经本端口真不通」。
/// 用户 2026-12-27 定版：死钉着导致端口不出网，比「尊重手动选择」更糟，
/// 连续到这个次数就自动解锁、回同地区自动选优；活节点的手动锁定不受影响。
const int kLockFailLimit = 3;

/// 一个端口档案的节点池运行状态（界面上要显示当前节点、来源订阅、最近切换原因）
class PoolRuntime {
  /// 当前实际在用的节点名
  String node = '';

  /// 这个节点来自哪条订阅
  String source = '';

  /// 地区代码（HK/JP/…），单节点模式下也按节点名识别
  String region = '';

  /// 最近一次切换的时间与原因
  int switchedAt = 0;
  String switchReason = '';

  /// 全部节点不可用时留原因，界面必须明确显示「已拒绝连接」而不是假装正常
  String error = '';

  /// 最近一次延迟结果（节点名 → 毫秒，-1 表示超时）
  final Map<String, int> delays = {};

  /// 上面这份延迟是什么时候测的（毫秒时间戳）。界面按它标「几点测的 / 已过期」，
  /// 切页、切语言、重新进页面都不许把结果弄丢（用户 2026-12-28 01:37 第 3 条）。
  int delaysAt = 0;

  /// 最近一次真实出网成功的节点：巡检/兜底时优先试它，
  /// 免费节点池里同一个节点几小时后可能就死了，但「刚验证过能通」的命中率远高于按名字顺扫
  String lastGood = '';

  /// 本次运行中经端口实测连不通的节点：兜底时排到最后，避免反复往死节点上撞
  final Set<String> dead = {};

  /// 为什么选中当前节点：界面直接把这句话显示出来，不用用户猜
  String why = '';

  /// 手动锁定/钉住的节点连续「经本端口不通」的次数，到 kLockFailLimit 自动解锁
  int lockMiss = 0;

  /// 自动解锁记录：原节点、连续失败次数、解锁时间、解锁后实际用的节点。
  /// 界面必须把这四项写出来（用户要求），不能悄悄换掉用户钉的节点。
  String autoUnlockFrom = '';
  int autoUnlockMiss = 0;
  int autoUnlockAt = 0;
  String autoUnlockTo = '';

  /// 近期成功率窗口：节点名 → [成功次数, 失败次数]（用来算评分与切回）
  final Map<String, List<int>> recent = {};

  void record(String name, bool ok) {
    if (name.isEmpty) return;
    final row = recent.putIfAbsent(name, () => [0, 0]);
    if (ok) {
      row[0] = row[0] + 1;
      if (row[0] > 20) row[0] = 20;
    } else {
      row[1] = row[1] + 1;
      if (row[1] > 20) row[1] = 20;
    }
  }

  /// 近期失败率 0..1（没数据按 0）
  double failRate(String name) {
    final row = recent[name];
    if (row == null) return 0;
    final total = row[0] + row[1];
    if (total == 0) return 0;
    return row[1] / total;
  }

  /// 冷却到什么时候（毫秒时间戳）
  int cooldownUntil = 0;

  void reset() {
    region = '';
    switchedAt = 0;
    switchReason = '';
    error = '';
    why = '';
    lockMiss = 0;
    delays.clear();
    delaysAt = 0;
    cooldownUntil = 0;
  }
}

/// 地区命名口径（2026-12-27 定版）：台湾统一写「台湾」/ Taiwan。
/// 订阅原始节点名里若带「中华民国」/「Republic of China」，只在显示层替换，
/// 不改订阅原始数据，也不影响节点匹配与锁定（匹配用原名）。
String taiwanSafe(String raw) => raw
    .replaceAll('中华民国', '台湾')
    .replaceAll('中華民國', '台湾')
    .replaceAll('台灣', '台湾')
    .replaceAll('臺灣', '台湾')
    .replaceAll('Taiwan, China', 'Taiwan')
    .replaceAll('Taiwan Province of China', 'Taiwan')
    .replaceAll('Republic of China', 'Taiwan')
    .replaceAll('REPUBLIC OF CHINA', 'Taiwan')
    .replaceAll('republic of china', 'Taiwan');
