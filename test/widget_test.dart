import 'package:flutter_test/flutter_test.dart';
import 'package:egress_nest/config_gen.dart';
import 'package:egress_nest/models.dart';
import 'package:egress_nest/pac.dart';

void main() {
  final instance = Instance(
    id: 'i_test',
    name: '单元测试',
    port: 17999,
    ctrlPort: 18999,
    secret: 'abc123',
  );

  test('配置里只开一个 mixed 入站，端口取实例自己的端口', () {
    final yaml = buildConfig(instance);
    expect(yaml.contains('mixed-port: 17999'), isTrue);
    expect(yaml.contains('listeners:'), isFalse);
    expect(yaml.contains('external-controller: 127.0.0.1:18999'), isTrue);
    expect(yaml.contains('secret: "abc123"'), isTrue);
    expect(yaml.contains('MATCH,PROXY'), isTrue);
  });

  test('带订阅时生成 provider 与 PROXY/AUTO 两个组', () {
    final yaml = buildConfig(instance, const ProviderSpec.file('./providers/source.yaml'));
    expect(yaml.contains('proxy-providers:'), isTrue);
    expect(yaml.contains('path: "./providers/source.yaml"'), isTrue);
    expect(yaml.contains('- name: PROXY'), isTrue);
    expect(yaml.contains('- name: AUTO'), isTrue);
  });

  test('PAC 把流量指向该实例端口，内网直连，且失败时不回落直连', () {
    final pac = buildPac(17999);
    expect(pac.contains('PROXY 127.0.0.1:17999'), isTrue);
    // 用户明确要求：节点挂了宁可失败，也不许悄悄切直连
    expect(pac.contains('127.0.0.1:17999; DIRECT'), isFalse);
    expect(pac.contains('isInNet(host, "192.168.0.0", "255.255.0.0")'), isTrue);
    expect(pac.contains('if (isPlainHostName(host)'), isTrue);
  });
}
