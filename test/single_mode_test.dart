/// 单端口模式的端到端自测：真起一个内核、真走端口取出口 IP、真选节点、真一键切回。
/// 跑法：flutter test test\single_mode_test.dart
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:egress_nest/app_state.dart';
import 'package:egress_nest/kernel.dart';
import 'package:egress_nest/store.dart';

/// 内核与测试订阅路径由环境变量提供（MPH_KERNEL / MPH_TEST_SUB），
/// 避免把个人路径写进仓库，见 README「从源码构建」。
final String kKernel =
    Platform.environment['MPH_KERNEL'] ??
    r'build\windows\x64\runner\Release\bin\mihomo.exe';
final String kSub = Platform.environment['MPH_TEST_SUB'] ?? '';
const int kPort = 18921;

/// 没配内核/私有订阅时显式 skip（这两个用例要真起内核、真取出口 IP）
final String? skipReason =
    (kSub.isEmpty || !File(kSub).existsSync() || !File(kKernel).existsSync())
    ? '需要 MPH_KERNEL 与 MPH_TEST_SUB 指向本机内核与私有订阅副本才能跑'
    : null;

void main() {
  test('单端口模式：一个端口、一份订阅、能选节点、能一键切回多实例', skip: skipReason, () async {
    expect(File(kKernel).existsSync(), isTrue, reason: '内核不存在');
    expect(File(kSub).existsSync(), isTrue, reason: '测试订阅不存在');

    final work = Directory.systemTemp.createTempSync('mph_single');
    final store = AppStore(dataDir: work.path)..kernelPath = kKernel;
    store.singleSubscription = kSub;
    store.singlePort = kPort;
    final app = AppState(store);

    try {
      await app.startSingle();
      expect(app.singleRunning, isTrue, reason: '单端口模式没起来：${app.runtimeOf(AppState.kSingleId).error}');
      expect(app.runtimeOf(AppState.kSingleId).pid, greaterThan(0));

      // 端口被自己占着 → 再 bind 一定失败
      final rebound = await ServerSocket.bind(InternetAddress.loopbackIPv4, kPort)
          .then<ServerSocket?>((s) async {
        await s.close();
        return s;
      }).catchError((Object _) => null);
      expect(rebound, isNull, reason: '$kPort 居然还能被绑定，说明单端口没在监听');

      // 控制口通、能读节点
      final inst = app.buildSingleInstance();
      final version = await KernelApi.request(inst, '/version');
      expect(version?['version'], isNotNull);

      final groups = await app.proxies(AppState.kSingleId);
      final primary = groups.where((g) => g.name == 'PROXY').firstOrNull;
      expect(primary, isNotNull, reason: '没读到 PROXY 组');
      expect(primary!.all, isNotEmpty, reason: '订阅里没有可用节点');

      final node = primary.all.firstWhere(
        (name) => name.contains('FRONT'),
        orElse: () => primary.all.first,
      );
      await app.selectSingleNode(node);
      expect(store.singleNode, node);

      // 真走端口取出口 IP（节点烂的时候可能拿不到，只记录不判失败）
      final ip = await app.checkIp(AppState.kSingleId, silent: true);
      // ignore: avoid_print
      print('[single] 节点=$node 出口=${ip.isEmpty ? '未取到' : ip}');

      // 一键切回多实例：进程要被收掉、端口要放开
      final pid = app.runtimeOf(AppState.kSingleId).pid;
      await app.leaveSingleMode();
      expect(app.singleRunning, isFalse);
      expect(store.activeMode, 'multi');
      await Future<void>.delayed(const Duration(milliseconds: 600));
      final freed = await ServerSocket.bind(InternetAddress.loopbackIPv4, kPort)
          .then((s) async {
        await s.close();
        return true;
      }).catchError((Object _) => false);
      expect(freed, isTrue, reason: '切回多实例后 $kPort 还被占着（pid $pid 没杀掉）');
    } finally {
      await app.stopSingle();
      app.dispose();
      try {
        work.deleteSync(recursive: true);
      } catch (_) {}
    }
  }, timeout: const Timeout(Duration(minutes: 4)));
}
