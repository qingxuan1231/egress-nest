/// 界面崩溃日志：桌面端出白屏时，把第一条异常写到数据目录，便于定位，
/// 也避免用户只看到一片空白。不引入任何插件，路径直接取环境变量。
library;

import 'dart:io';
import 'dart:ui' show PlatformDispatcher;

import 'package:material_ui/material_ui.dart';

File? _logFile() {
  final base =
      Platform.environment['APPDATA'] ??
      Platform.environment['HOME'] ??
      Directory.systemTemp.path;
  final dir = Directory(
    base.endsWith('egress-nest')
        ? '$base${Platform.pathSeparator}data'
        : '$base${Platform.pathSeparator}egress-nest${Platform.pathSeparator}data',
  );
  try {
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}ui_error.log');
  } catch (_) {
    return null;
  }
}

void _dump(String title, Object error, StackTrace? stack) {
  try {
    final file = _logFile();
    if (file == null) return;
    final when = DateTime.now().toIso8601String();
    file.writeAsStringSync(
      '[$when] $title\n$error\n${stack ?? ''}\n\n',
      mode: FileMode.append,
      flush: true,
    );
  } catch (_) {}
}

/// 装全局异常钩子：构建/布局异常、未捕获的异步异常都会落盘
void installCrashLog() {
  FlutterError.onError = (details) {
    _dump('FlutterError', details.exceptionAsString(), details.stack);
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    _dump('Uncaught', error, stack);
    return true;
  };
}
