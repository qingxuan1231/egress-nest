/// 常用规则集：不依赖 geoip/geosite 数据文件。
///
/// 为什么不用 `GEOIP,CN` / `GEOSITE,cn`：发布包 bin 目录里只有一个 mihomo.exe，
/// 没有 geoip.metadb / geosite.dat，内核会去联网补数据，离线或下载失败时整份配置加载失败，
/// 直接表现为「端口起来了但连不通」。所以这里用内置域名表 + `.cn` 后缀，
/// 宁可覆盖面小一点，也要保证任何机器上都能加载成功。
library;

/// 国内直连：常见国内站后缀（点右上「更新规则来源」可替换成自己的列表）
const List<String> kCnDomainSuffixes = [
  'cn',
  'baidu.com',
  'bdstatic.com',
  'qq.com',
  'qpic.cn',
  'qcloud.com',
  'gtimg.com',
  'weixin.qq.com',
  'wechat.com',
  'taobao.com',
  'tmall.com',
  'alicdn.com',
  'alipay.com',
  'aliyun.com',
  'aliyuncs.com',
  'jd.com',
  '360buyimg.com',
  'bilibili.com',
  'hdslb.com',
  'bilivideo.com',
  'weibo.com',
  'weibo.cn',
  'sina.com.cn',
  'sinaimg.cn',
  '163.com',
  '126.net',
  'netease.com',
  'youku.com',
  'iqiyi.com',
  'douyin.com',
  'douyinpic.com',
  'kuaishou.com',
  'xiaohongshu.com',
  'xhscdn.com',
  'zhihu.com',
  'zhimg.com',
  'douban.com',
  'meituan.com',
  'dianping.com',
  'ctrip.com',
  'pinduoduo.com',
  'yangkeduo.com',
  'tencent.com',
  'huawei.com',
  'xiaomi.com',
  'mi.com',
  'oppo.com',
  'vivo.com',
  'csdn.net',
  'cnblogs.com',
  'gitee.com',
  'jianshu.com',
  'miit.gov.cn',
  'gov.cn',
  'edu.cn',
  'org.cn',
  'com.cn',
  'net.cn',
];

/// 广告拦截：常见广告/统计/追踪域名后缀
const List<String> kAdDomainSuffixes = [
  'doubleclick.net',
  'googlesyndication.com',
  'googleadservices.com',
  'google-analytics.com',
  'googletagmanager.com',
  'googletagservices.com',
  'adservice.google.com',
  'adsystem.com',
  'amazon-adsystem.com',
  'adnxs.com',
  'adsrvr.org',
  'adcolony.com',
  'applovin.com',
  'unityads.unity3d.com',
  'chartboost.com',
  'inmobi.com',
  'mopub.com',
  'vungle.com',
  'ironsrc.com',
  'adjust.com',
  'appsflyer.com',
  'branch.io',
  'kochava.com',
  'umeng.com',
  'umengcloud.com',
  'cnzz.com',
  'talkingdata.com',
  'growingio.com',
  'hm.baidu.com',
  'pos.baidu.com',
  'cpro.baidu.com',
  'tanx.com',
  'mmstat.com',
  'scorecardresearch.com',
  'quantserve.com',
  'crashlytics.com',
  'bugly.qq.com',
  'sentry-cdn.com',
  'admaster.com.cn',
  'miaozhen.com',
  'irs01.com',
  '51.la',
  '51yes.com',
  'mediav.com',
  'allyes.com',
  'adview.cn',
  'domob.cn',
  'adchina.com',
  'chanet.com.cn',
  'advertising.com',
  'adform.net',
  'criteo.com',
  'criteo.net',
  'taboola.com',
  'outbrain.com',
  'popads.net',
  'propellerads.com',
  'revcontent.com',
  'zedo.com',
  'adroll.com',
  'smartadserver.com',
];

/// 流媒体：按平台分组，规则统一走 `STREAM` 组（该组按「指定地区」在可用节点里挑）
const Map<String, List<String>> kStreamPlatforms = {
  'netflix': [
    'netflix.com',
    'nflxvideo.net',
    'nflximg.net',
    'nflxext.com',
    'nflxso.net',
  ],
  'youtube': [
    'youtube.com',
    'googlevideo.com',
    'ytimg.com',
    'youtube-nocookie.com',
  ],
  'disney': ['disneyplus.com', 'disney-plus.net', 'dssott.com', 'bamgrid.com'],
  'hbo': ['hbomax.com', 'max.com', 'hbo.com', 'discomax.com'],
  'prime': ['primevideo.com', 'amazonvideo.com', 'aiv-cdn.net'],
  'spotify': ['spotify.com', 'scdn.co', 'spotifycdn.com'],
  'tiktok': ['tiktok.com', 'tiktokcdn.com', 'tiktokv.com'],
};

/// 把地区代码翻译成节点名里可能出现的关键词（用于 STREAM 组按地区挑节点）
List<String> regionKeywords(String region) {
  switch (region.toUpperCase()) {
    case 'HK':
      return const ['香港', 'HK', 'Hong Kong', 'HongKong'];
    case 'JP':
      return const ['日本', 'JP', 'Japan', '东京', '大阪'];
    case 'SG':
      return const ['新加坡', 'SG', 'Singapore'];
    case 'US':
      return const ['美国', 'US', 'United States', '洛杉矶', '圣何塞', '西雅图'];
    case 'TW':
      return const ['台湾', 'TW', 'Taiwan'];
    case 'KR':
      return const ['韩国', 'KR', 'Korea', '首尔'];
    case 'UK':
    case 'GB':
      return const ['英国', 'UK', 'GB', 'London', '伦敦'];
    case 'DE':
      return const ['德国', 'DE', 'Germany'];
    default:
      return region.isEmpty ? const [] : [region];
  }
}

/// 一个端口档案要用的规则集配置（由 Instance 的三个开关 + 设置里的自定义列表组成）
class RuleSetOptions {
  const RuleSetOptions({
    this.domesticDirect = false,
    this.adBlock = false,
    this.streamRegion = '',
    this.cnSuffixes = kCnDomainSuffixes,
    this.adSuffixes = kAdDomainSuffixes,
  });

  final bool domesticDirect;
  final bool adBlock;
  final String streamRegion;
  final List<String> cnSuffixes;
  final List<String> adSuffixes;

  bool get any => domesticDirect || adBlock || streamRegion.isNotEmpty;

  factory RuleSetOptions.of(
    dynamic inst, {
    List<String>? cn,
    List<String>? ad,
  }) {
    return RuleSetOptions(
      domesticDirect: inst.ruleDomesticDirect == true,
      adBlock: inst.ruleAdBlock == true,
      streamRegion: (inst.streamRegion ?? '') as String,
      cnSuffixes: cn ?? kCnDomainSuffixes,
      adSuffixes: ad ?? kAdDomainSuffixes,
    );
  }
}
