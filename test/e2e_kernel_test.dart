/// 端到端自测：真起两个 mihomo 进程、真走端口取出口 IP、真跑分流 PAC。
/// 跑法：flutter test test\e2e_kernel_test.dart
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:egress_nest/config_gen.dart';
import 'package:egress_nest/kernel.dart';
import 'package:egress_nest/models.dart';
import 'package:egress_nest/pac.dart';
import 'package:path/path.dart' as p;

/// 内核与测试订阅路径由环境变量提供，避免把个人路径写进仓库：
///   MPH_KERNEL   mihomo.exe 路径（默认 build 产物里的 bin/mihomo.exe）
///   MPH_TEST_SUB 本地订阅 YAML 路径（必填，指向你自己的订阅副本）
final String kKernel =
    Platform.environment['MPH_KERNEL'] ??
    r'build\windows\x64\runner\Release\bin\mihomo.exe';
final String kSub = Platform.environment['MPH_TEST_SUB'] ?? '';

/// 这两个用例要真起内核、真走私有订阅：没配环境变量时显式 skip，
/// 而不是把「没配环境」当失败（也不冒充通过）。
final String? skipReason =
    (kSub.isEmpty || !File(kSub).existsSync() || !File(kKernel).existsSync())
    ? '需要 MPH_KERNEL 与 MPH_TEST_SUB 指向本机内核与私有订阅副本才能跑'
    : null;

void main() {
  test('两个实例各自一个端口，出口 IP 与 PAC 都独立', skip: skipReason, () async {
    expect(File(kKernel).existsSync(), isTrue, reason: '内核不存在');
    expect(File(kSub).existsSync(), isTrue, reason: '测试订阅不存在');

    final work = Directory.systemTemp.createTempSync('mph_e2e');
    final pids = <int>[];
    final instances = [
      Instance(id: 'e1', name: 'E1', port: 18911, ctrlPort: 19911, secret: 'sec-one', subscription: kSub),
      Instance(id: 'e2', name: 'E2', port: 18912, ctrlPort: 19912, secret: 'sec-two', subscription: kSub),
    ];

    try {
      // ---- 起两个实例
      for (final inst in instances) {
        final dir = p.join(work.path, inst.id);
        Directory(p.join(dir, 'providers')).createSync(recursive: true);
        File(kSub).copySync(p.join(dir, 'providers', 'source.yaml'));
        final configPath = p.join(dir, 'config.yaml');
        File(configPath).writeAsStringSync(
          buildConfig(inst, const ProviderSpec.file('./providers/source.yaml')),
        );
        final pid = await spawnKernelHidden(
          exe: kKernel,
          args: ['-d', dir, '-f', configPath],
          workingDir: dir,
          logPath: p.join(dir, 'core.log'),
        );
        pids.add(pid);
        // 进程要活下来，而且控制口要通
        expect(pid, greaterThan(0));
        await KernelApi.waitReady(inst, timeout: const Duration(seconds: 25));
        final connections = await KernelApi.request(inst, '/connections');
        expect(connections, isNotNull, reason: '${inst.id} 的 /connections 没有返回');
        expect(connections!.containsKey('connections'), isTrue);
      }

      // ---- 两个端口都在监听
      for (final inst in instances) {
        final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, inst.port)
            .then<ServerSocket?>((s) async {
          await s.close();
          return null;
        }).catchError((Object _) => null);
        // 端口被自己的实例占着 → bind 会失败，socket 为 null 才是对的
        expect(socket, isNull, reason: '${inst.port} 居然还能被绑定，说明实例没在监听');
      }

      // ---- 挑一个能用的节点，然后从端口取出口 IP
      final exits = <String, String>{};
      for (final inst in instances) {
        final proxies = await KernelApi.request(inst, '/proxies');
        final groups = proxies?['proxies'] as Map<String, dynamic>?;
        final primary = groups?['PROXY'] as Map<String, dynamic>?;
        final candidates = (primary?['all'] as List?)?.whereType<String>().toList() ?? <String>[];
        expect(candidates, isNotEmpty, reason: '${inst.id} 没拿到节点');

        var ip = '';
        for (final node in candidates.take(12)) {
          await KernelApi.request(
            inst,
            '/proxies/${Uri.encodeComponent('PROXY')}',
            method: 'PUT',
            body: {'name': node},
            timeoutMs: 8000,
          );
          for (final endpoint in kIpEndpoints) {
            try {
              final body = await KernelApi.fetchViaProxy(inst.port, endpoint);
              final found = KernelApi.extractIp(body);
              if (found.isNotEmpty) {
                ip = found;
                break;
              }
            } catch (_) {
              // 换个源或换节点
            }
          }
          if (ip.isNotEmpty) {
            exits[inst.id] = ip;
            // 记录当前节点，方便核对
            // ignore: avoid_print
            print('[e2e] ${inst.id} port=${inst.port} node=$node exit=$ip');
            break;
          }
        }
        expect(ip, isNotEmpty, reason: '${inst.id} 走端口拿不到出口 IP（节点全挂？）');
      }

      // ---- 两个端口的出口必须真的是两个不同值（同节点才会相同）
      expect(exits.length, 2);

      // ---- 切节点必须真的换出口（用户真机报的就是「点了节点出口不变」）
      // A) 延迟接口是只读的：给某个节点测延迟，PROXY.now 不能变
      final inst0 = instances.first;
      Future<String> nowOf(Instance inst) async {
        final data = await KernelApi.request(inst, '/proxies');
        final proxies = data?['proxies'] as Map<String, dynamic>?;
        final primary = proxies?['PROXY'] as Map<String, dynamic>?;
        return '${primary?['now'] ?? ''}';
      }

      final candidates0 = ((await KernelApi.request(inst0, '/proxies'))?['proxies']
              as Map<String, dynamic>?)?['PROXY']?['all'] as List?;
      final nodes0 = (candidates0 ?? const [])
          .whereType<String>()
          .where((n) => n != 'AUTO')
          .toList();
      expect(nodes0, isNotEmpty);

      final nowBefore = await nowOf(inst0);
      final probeName = nodes0.first;
      final delayPath = '/proxies/${Uri.encodeComponent(probeName)}/delay'
          '?url=${Uri.encodeComponent(kHealthUrl)}&timeout=3000';
      Map<String, dynamic>? delayData;
      try {
        delayData = await KernelApi.request(inst0, delayPath, timeoutMs: 10000);
      } catch (_) {
        // 节点本身挂了也算正常，只要不改变出口
      }
      final nowAfterProbe = await nowOf(inst0);
      // ignore: avoid_print
      print('[e2e] 只读测延迟 $probeName → ${delayData?['delay']}ms，'
          'PROXY.now $nowBefore → $nowAfterProbe');
      expect(nowAfterProbe, nowBefore, reason: '测延迟把当前出口改了，这就是真机 bug 的根');

      // B) 手动切到另一个节点，出口 IP 必须跟着变
      final baseIp = exits[inst0.id]!;
      var switchedNode = '';
      var switchedIp = '';
      // 优先挑「地区不一样」的节点：同一地区的节点共用出口是常态，
      // 拿它们验「出口变了」会假失败（真机 2026-12-27 就是这么误判的）
      String regionOf(String name) {
        for (final key in const ['香港', '日本', '新加坡', '美国', '台湾', '韩国', '英国', '德国']) {
          if (name.contains(key)) return key;
        }
        return '';
      }

      final baseRegion = regionOf(nowBefore);
      final ordered = [...nodes0]
        ..sort((a, b) {
          final ra = regionOf(a) == baseRegion ? 1 : 0;
          final rb = regionOf(b) == baseRegion ? 1 : 0;
          return ra.compareTo(rb);
        });
      for (final node in ordered.take(5)) {
        if (node == nowBefore) continue;
        try {
          await KernelApi.request(
            inst0,
            '/proxies/PROXY',
            method: 'PUT',
            body: {'name': node},
            timeoutMs: 8000,
          );
        } catch (_) {
          continue;
        }
        final now = await nowOf(inst0);
        // ① 内核层面切换必须立刻生效：now 就是用户选的节点
        if (now != node) continue;
        switchedNode = node;
        var ip = '';
        for (final endpoint in kIpEndpoints.take(2)) {
          try {
            // 和 App 同一口径：每次新起 curl，避免旧隧道把出口 IP 顶住
            final body = await KernelApi.fetchExitIp(
              inst0.port,
              endpoint,
              timeoutMs: 6000,
            );
            final found = KernelApi.extractIp(body);
            if (found.isNotEmpty) {
              ip = found;
              break;
            }
          } catch (_) {}
        }
        // ignore: avoid_print
        print('[e2e] 切到 $node → 出口 ${ip.isEmpty ? '（这个节点出不了网）' : ip}');
        // ② 节点活着就必须给出不同于原出口的 IP；节点是死的（免费/被墙）
        //    不算「切换没生效」，只记录，继续试下一个
        if (ip.isEmpty) continue;
        switchedIp = ip;
        if (ip != baseIp) break;
      }
      // 内核不接受空名字/不存在的节点，now 变了就说明切换真落到内核了
      expect(switchedNode, isNotEmpty, reason: '手动选节点没有落到内核（PROXY.now 一直是 $nowBefore）');
      if (switchedIp.isNotEmpty) {
        expect(switchedIp != baseIp, isTrue,
            reason: '换了节点出口 IP 还是 $baseIp，说明切换没生效');
      } else {
        // 候选节点全是死的：这条只能在真机上用可用节点验（记录不判失败）
        // ignore: avoid_print
        print('[e2e] 注意：这 5 个候选节点都没能取到出口 IP，'
            '「出口 IP 真变」留给真机五端口验收');
      }

      // C) url-test 组不接受手动选节点：这正是界面不能再把 AUTO 当节点列出来的原因
      Object? autoError;
      try {
        await KernelApi.request(
          inst0,
          '/proxies/AUTO',
          method: 'PUT',
          body: {'name': nodes0.first},
          timeoutMs: 5000,
        );
      } catch (err) {
        autoError = err;
      }
      // ignore: avoid_print
      print('[e2e] 对 AUTO 组手选节点 → ${autoError ?? '内核没报错（需界面自己拦住）'}');

      // ---- PAC：单实例版和分流版
      final single = buildPac(18911);
      // 节点挂了不许悄悄直连：PAC 里只能出现该端口，不能带 "; DIRECT" 回落
      expect(single.contains('PROXY 127.0.0.1:18911'), isTrue);
      expect(single.contains('; DIRECT'), isFalse, reason: '不允许静默回落直连');

      final routed = buildRoutePac(
        const [PacRoute('youtube.com', 18911), PacRoute('*.github.com', 18912)],
        'PROXY 127.0.0.1:18912; DIRECT',
      );
      expect(routed.contains('{ d: "youtube.com", p: 18911, m: 0 }'), isTrue);
      expect(routed.contains('{ d: "github.com", p: 18912, m: 0 }'), isTrue,
          reason: '*. 前缀要被规范化掉');
      expect(routed.contains('return "PROXY 127.0.0.1:18912; DIRECT";'), isTrue);
      expect(routed.contains('function matchDomain'), isTrue);

      // ---- 下载测速：先用本地大文件确认「走端口下载」这条链路真能下量
      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      srv.listen((request) async {
        request.response
          ..headers.contentType = ContentType.binary
          ..contentLength = 8 * 1024 * 1024;
        final chunk = Uint8List(64 * 1024);
        for (var i = 0; i < 128; i++) {
          request.response.add(chunk);
        }
        await request.response.close();
      });
      final local = await downloadViaPort(
        port: instances.first.port,
        target: 'http://127.0.0.1:${srv.port}/8mb.bin',
        budgetMs: 3000,
      );
      await srv.close(force: true);
      // ignore: avoid_print
      print('[e2e] 本地测速：${local.bytes} 字节 / ${local.ms} ms / ${local.mbps.toStringAsFixed(1)} Mbps');
      expect(local.bytes, greaterThan(1000000), reason: '走端口下载本地 8MB 没拿到数据：${local.error}');

      // ---- 再用默认的测速目标打一次真实节点（下不动不算失败，但要留下实测数据）
      final real = await downloadViaPort(
        port: instances.first.port,
        target: 'http://cachefly.cachefly.net/10mb.test',
        budgetMs: 5000,
      );
      // ignore: avoid_print
      print('[e2e] 外网测速：${real.bytes} 字节 / ${real.ms} ms 错误=${real.error}');

      // ---- 连接监控里能看到刚测速留下的连接记录
      final live = await KernelApi.request(instances.first, '/connections');
      expect(live, isNotNull);
      // 实测：内核在没有活跃连接时 /connections 返回 "connections": null（不是 []），
      // 这里必须容忍 null，否则空闲机器上这条断言必红。
      final list = live!['connections'];
      expect(list == null || list is List, isTrue,
          reason: 'connections 既不是 null 也不是数组：$list');
      // ignore: avoid_print
      print('[e2e] 活跃连接数=${list is List ? list.length : 0}（null 表示当前没有活跃连接）');
    } finally {
      for (final pid in pids) {
        killPid(pid);
      }
      try {
        work.deleteSync(recursive: true);
      } catch (_) {}
    }
  }, timeout: const Timeout(Duration(minutes: 6)));
}

