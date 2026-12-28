import 'package:flutter_test/flutter_test.dart';
import 'package:egress_nest/kernel.dart';

void main() {
  test('ip-api 行模式：字段顺序乱序也能拿到 IP、国家、国家码', () {
    final probe = IpProbe.parse('success\n香港\nHK\n203.0.113.56');
    expect(probe.ip, '203.0.113.56');
    expect(probe.country, '香港');
    expect(probe.countryCode, 'HK');
  });

  test('ip-api 行模式：标准顺序（ip 在前）', () {
    final probe = IpProbe.parse('success\n203.0.113.56\n日本\nJP');
    expect(probe.ip, '203.0.113.56');
    expect(probe.country, '日本');
    expect(probe.countryCode, 'JP');
  });

  test('不是行模式时回退到纯文本里找 IP', () {
    final probe = IpProbe.parse('当前 IP：203.0.113.27\n');
    expect(probe.ip, '203.0.113.27');
    expect(probe.countryCode, '');
  });

  test('两位国家码转成区域指示符（国旗）', () {
    final flag = flagEmoji('hk');
    expect(flag.runes.length, 2);
    expect(flag.runes.first, 0x1F1ED);
    expect(flagEmoji('HKG'), '');
    expect(flagEmoji(''), '');
  });
}
