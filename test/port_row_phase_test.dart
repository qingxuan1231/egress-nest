// 端口速览与端口档案必须同源（用户 2026-12-28 实测：换地区池后速览仍红「不通」）。
//
// 回归点：速览的行显示只允许由 metrics 决定；批量重测旧快照（fail + curl 退出码）
// 不能覆盖后来的新出口，也不能把有出口的口画成失败。

import 'package:flutter_test/flutter_test.dart';
import 'package:egress_nest/port_row_phase.dart';

void main() {
  test('有出口时就是 hasIp，旧失败快照不参与（速览不再红「不通」）', () {
    final phase = portRowPhase(
      retestBusy: false,
      running: true,
      checking: false,
      ip: '203.0.113.42',
      error: '',
    );
    expect(phase, PortRowPhase.hasIp);
  });

  test('metrics 有出口、旧快照是 fail：照样 hasIp，延迟取 metrics', () {
    // 复现路径：17892 曾 curl 退出码 7 失败（快照 fail），换地区池后拿到新出口。
    const oldRetestStatus = 'fail';
    final phase = portRowPhase(
      // 旧快照只允许用「正在测」这一种表达；fail 不传进来，传进来也没用
      retestBusy: oldRetestStatus == 'probing',
      running: true,
      checking: false,
      ip: '203.0.113.42',
      error: '',
    );
    expect(phase, PortRowPhase.hasIp);
    expect(phase, isNot(PortRowPhase.failed));
  });

  test('没出口且 exitIpError 非空才是 failed（与档案卡同一判断）', () {
    expect(
      portRowPhase(
        retestBusy: false,
        running: true,
        checking: false,
        ip: '',
        error: 'curl 退出码 7',
      ),
      PortRowPhase.failed,
    );
  });

  test('正在重测优先显示进度，但不改结论', () {
    expect(
      portRowPhase(
        retestBusy: true,
        running: true,
        checking: false,
        ip: '203.0.113.42',
        error: '',
      ),
      PortRowPhase.retestBusy,
    );
    // 实测结束后同一份 metrics 立刻回到 hasIp
    expect(
      portRowPhase(
        retestBusy: false,
        running: true,
        checking: false,
        ip: '203.0.113.42',
        error: '',
      ),
      PortRowPhase.hasIp,
    );
  });

  test('检测中优先于旧错误文本（换池重测时先显示检测中）', () {
    expect(
      portRowPhase(
        retestBusy: false,
        running: true,
        checking: true,
        ip: '',
        error: 'curl 退出码 7',
      ),
      PortRowPhase.checking,
    );
  });

  test('停止的口不显示出口结论', () {
    expect(
      portRowPhase(
        retestBusy: false,
        running: false,
        checking: false,
        ip: '',
        error: 'curl 退出码 7',
      ),
      PortRowPhase.stopped,
    );
  });

  test('在跑但没检测过是 untested，不拿 0ms 冒充', () {
    expect(
      portRowPhase(
        retestBusy: false,
        running: true,
        checking: false,
        ip: '',
        error: '',
      ),
      PortRowPhase.untested,
    );
  });
}
