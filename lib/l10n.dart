/// 极简四语（简中 / 繁中 / 英 / 日）文案层。
///
/// 为什么不用 intl/.arb：本项目文案九成是中文，做全量 i18n 会引入大量机器
/// key 和 .arb 文件，改一处文案要动三个文件。这里以中文为基准：
/// - [s] 用生成的对照表（`l10n_table.dart`）把页面里的中文原句翻掉；
/// - [f] 同上，但支持 `{0}` 占位符（值要插进句子的情况）；
/// - [t] 显式给 hant/en（导航这类高价值文案）。
/// 查不到就原样回落中文——漏翻不会崩，也不会出现 key 找不到的方块。
library;

import 'l10n_err.dart';
import 'l10n_table.dart';

class L {
  L._();

  static String lang = 'zh';

  static bool get isEn => lang == 'en';
  static bool get isHant => lang == 'zh-hant';
  static bool get isJa => lang == 'ja';

  static String get label => switch (lang) {
    'en' => 'English',
    'zh-hant' => '繁體中文',
    'ja' => '日本語',
    _ => '简体中文',
  };

  /// [zh] 必填（基准），[hant]/[en]/[ja] 缺省回落中文
  static String t(String zh, {String? hant, String? en, String? ja}) {
    return switch (lang) {
      'en' => en ?? kL10nEn[zh] ?? zh,
      'zh-hant' => hant ?? kL10nHant[zh] ?? zh,
      'ja' => ja ?? kL10nJa[zh] ?? en ?? zh,
      _ => zh,
    };
  }

  /// 页面文案：走对照表，查不到原样返回中文
  static String s(String zh) {
    return switch (lang) {
      'en' => kL10nEn[zh] ?? zh,
      'zh-hant' => kL10nHant[zh] ?? zh,
      'ja' => kL10nJa[zh] ?? zh,
      _ => zh,
    };
  }

  /// 运行期动态报错（端口 / 节点池 / 出口检测）本地化：目前只有日语有专门规则，
  /// 其他语言保持原文，避免把中文节点名/技术信息误翻。
  static String err(String raw) {
    if (raw.isEmpty || lang != 'ja') return raw;
    return localizeJaError(raw);
  }

  /// 带占位符的文案：模板里写 `{0}` `{1}`，按顺序替换。
  ///
  /// 为什么需要：像「注册表：{0}」这种句子值要插进去，只翻静态半句会错位；
  /// 用模板键就能整句翻，语序不同的英文也不会串位。
  static String f(String zh, List<Object?> args) {
    var text = switch (lang) {
      'en' => kL10nEnTpl[zh] ?? zh,
      'zh-hant' => kL10nHantTpl[zh] ?? zh,
      'ja' => kL10nJaTpl[zh] ?? zh,
      _ => zh,
    };
    for (var i = 0; i < args.length; i++) {
      text = text.replaceAll('{$i}', '${args[i]}');
    }
    return text;
  }
}
