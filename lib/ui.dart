/// Flutter 原生界面：外壳 + 页面 + 通用组件，深/浅两套主题。
///
/// 拆成多个 part 文件是为了读起来清楚；同一个 library 里私有成员互通。
/// - design/ 放令牌、字体、主题、动态取色
/// - ui/components/ 放可复用组件（按钮、卡片、输入框、列表行、三态视图）
/// - ui/*.dart 放页面与外壳
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart'
    show GestureBinding, PointerScrollEvent, PointerSignalEvent;
import 'package:flutter/rendering.dart' show RendererBinding;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'app_state.dart';
import 'build_info.dart';
import 'design/dynamic_color.dart';
import 'design/tokens.dart';
import 'design/typography.dart';
import 'kernel.dart';
import 'l10n.dart';
import 'models.dart';
import 'pac.dart';
import 'platform/app_update.dart';
import 'platform/desktop_shell.dart';
import 'port_row_phase.dart';
import 'platform/proc_list.dart';
import 'platform/win_host.dart';
import 'pool.dart';
import 'ui_prefs.dart';

part 'ui/about.dart';
part 'ui/charts.dart';
part 'ui/common.dart';
part 'ui/connections.dart';
part 'ui/dialogs.dart';
part 'ui/overview.dart';
part 'ui/palette.dart';
part 'ui/process_picker.dart';
part 'ui/routing.dart';
part 'ui/settings.dart';
part 'ui/shell.dart';
part 'ui/single.dart';
part 'ui/sites.dart';
part 'ui/speed.dart';
part 'ui/subs.dart';
part 'ui/traffic.dart';

part 'ui/components/mph_buttons.dart';
part 'ui/components/mph_card.dart';
part 'ui/components/mph_fields.dart';
part 'ui/components/mph_fold.dart';
part 'ui/components/mph_list.dart';
part 'ui/components/mph_select.dart';
part 'ui/components/mph_states.dart';
part 'ui/components/mph_switch.dart';
part 'ui/components/mph_table.dart';
