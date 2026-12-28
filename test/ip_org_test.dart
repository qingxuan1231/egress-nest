import 'package:flutter_test/flutter_test.dart';
import 'package:egress_nest/kernel.dart';

/// 用户 2026-12-28：出口 IP 要带「机房 / 住宅 / 移动网络」类型。
/// 判定只照 ip-api 字段（hosting / mobile / isp），字段缺失就是「类型未知」，不猜。
void main() {
  test('hosting=true 判机房', () {
    final org = IpOrgInfo.fromJson({
      'isp': 'DigitalOcean, LLC',
      'org': 'DigitalOcean, LLC',
      'as': 'AS14061 DigitalOcean, LLC',
      'hosting': true,
      'proxy': false,
      'mobile': false,
    });
    expect(org, isNotNull);
    expect(org!.kind, '机房');
    expect(org.asn, 'AS14061 DigitalOcean, LLC');
    expect(org.operator, 'DigitalOcean, LLC');
  });

  test('mobile=true 判移动网络', () {
    final org = IpOrgInfo.fromJson({
      'isp': 'China Mobile',
      'as': 'AS9808 China Mobile',
      'hosting': false,
      'mobile': true,
    });
    expect(org!.kind, '移动网络');
  });

  test('宽带运营商判住宅，proxy 标记原样带出', () {
    final org = IpOrgInfo.fromJson({
      'isp': 'Chinanet',
      'as': 'AS4134 Chinanet',
      'hosting': false,
      'mobile': false,
      'proxy': true,
    });
    expect(org!.kind, '住宅');
    expect(org.proxy, isTrue);
  });

  test('字段全缺就算查不到，不猜类型', () {
    expect(IpOrgInfo.fromJson({}), isNull);
    expect(IpOrgInfo.fromJson({'status': 'fail'}), isNull);
  });

  test('ip-api json 探针解析出 IP、国家、两位码与类型字段', () {
    final probe = IpProbe.parse(
      '{"status":"success","query":"203.0.113.7","country":"中国香港",'
      '"countryCode":"HK","isp":"China Mobile Hong Kong",'
      '"as":"AS58453 China Mobile",'
      '"hosting":false,"proxy":false,"mobile":true}',
    );
    expect(probe.ip, '203.0.113.7');
    expect(probe.country, '中国香港');
    expect(probe.countryCode, 'HK');
    expect(probe.org?.kind, '移动网络');
  });

  test('status=fail 时不当成 IP，退回裸文本解析', () {
    final probe = IpProbe.parse('{"status":"fail","message":"private range"}');
    expect(probe.ip, isEmpty);
    expect(probe.org, isNull);
  });

  test('兜底裸 IP 源照旧能解析（没有类型字段）', () {
    final probe = IpProbe.parse('203.0.113.9\n');
    expect(probe.ip, '203.0.113.9');
    expect(probe.org, isNull);
  });
}
