/// 端口速览一行显示什么——**纯函数，单一状态源**。
///
/// 用户实测的 bug：日本2 :17892 换地区池后，端口档案已经有出口
/// 203.0.113.42（实测 1950ms），端口速览还红着「不通」、tooltip 写着 curl 退出码 7。
/// 根因是速览读的是「批量重测」那份一次性的逐口快照，而不是档案卡用的 metrics。
///
/// 所以这里只接受 metrics（running / checking / exitIp / exitIpError）这一个来源；
/// 批量重测快照只允许表达「这一口正在测」，它的旧成功/失败结论一律不参与显示。
library;

enum PortRowPhase {
  /// 这一口正被批量重测实测（进度提示，不代表结果）
  retestBusy,

  /// 停止中：不显示任何出口结论
  stopped,

  /// 正在经本端口检测出口
  checking,

  /// 有出口 IP（地区 / 类型 / 延迟都取它）
  hasIp,

  /// 没出口且带失败原因：红字「不通」，原因来自 metrics.exitIpError
  failed,

  /// 在跑但还没检测过
  untested,
}

PortRowPhase portRowPhase({
  required bool retestBusy,
  required bool running,
  required bool checking,
  required String ip,
  required String error,
}) {
  if (retestBusy) return PortRowPhase.retestBusy;
  if (!running) return PortRowPhase.stopped;
  if (checking) return PortRowPhase.checking;
  if (ip.isNotEmpty) return PortRowPhase.hasIp;
  if (error.isNotEmpty) return PortRowPhase.failed;
  return PortRowPhase.untested;
}
