// 文案覆盖率体检：扫 lib/ui 下所有 L.s / L.f / L.t 的第一个参数，
// 看对照表里有没有对应译文。用法：dart run tool/l10n_probe.dart
import 'dart:io';

import '../lib/l10n_table.dart';

String _decode(String src) {
  final b = StringBuffer();
  for (var i = 0; i < src.length; i++) {
    final ch = src[i];
    if (ch != r'\') {
      b.write(ch);
      continue;
    }
    i++;
    if (i >= src.length) break;
    switch (src[i]) {
      case 'n':
        b.write('\n');
      case 'r':
        b.write('\r');
      case 't':
        b.write('\t');
      case r'\':
        b.write(r'\');
      case "'":
        b.write("'");
      case '"':
        b.write('"');
      case r'$':
        b.write(r'$');
      default:
        b.write(src[i]);
    }
  }
  return b.toString();
}

void main() {
  final re = RegExp(r"L\.(s|f|t)\(\s*'((?:[^'\\]|\\.)*)'");
  final keys = <String, String>{}; // key -> first file
  final dir = Directory('lib/ui');
  for (final f in dir.listSync(recursive: true).whereType<File>()) {
    if (!f.path.endsWith('.dart')) continue;
    final text = f.readAsStringSync();
    for (final m in re.allMatches(text)) {
      final raw = m.group(2)!;
      if (!RegExp(r'[\u4e00-\u9fff]').hasMatch(raw)) continue;
      keys.putIfAbsent(_decode(raw), () => f.path);
    }
  }
  final missEn = <String>[];
  final missHant = <String>[];
  final missJa = <String>[];
  for (final k in keys.keys) {
    if (!kL10nEn.containsKey(k) && !kL10nEnTpl.containsKey(k)) missEn.add(k);
    if (!kL10nHant.containsKey(k) && !kL10nHantTpl.containsKey(k))
      missHant.add(k);
    if (!kL10nJa.containsKey(k) && !kL10nJaTpl.containsKey(k)) missJa.add(k);
  }
  stdout.writeln(
    'keys=${keys.length} missEn=${missEn.length} missHant=${missHant.length} missJa=${missJa.length}',
  );
  for (final k in missEn) {
    stdout.writeln('EN  MISS ${keys[k]} :: $k');
  }
  for (final k in missHant) {
    if (missEn.contains(k)) continue;
    stdout.writeln('HANT MISS ${keys[k]} :: $k');
  }
  for (final k in missJa) {
    if (missEn.contains(k) || missHant.contains(k)) continue;
    stdout.writeln('JA   MISS ${keys[k]} :: $k');
  }
}
