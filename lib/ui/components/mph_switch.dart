part of '../../ui.dart';

/// 紧凑开关：**固定 40×22 的占位**，内部按比例缩放标准 Material Switch。
///
/// 以前这里各写各的：`SizedBox(width: 34, height: 30, child: Switch(...))`。
/// Switch 本身画 52×32，被 34 宽硬夹住后不会缩小、只会**溢出绘制**，
/// 于是开关会压到左边那个下拉框上 —— 用户看到的就是「开关和前一个格子重叠」。
///
/// 统一收敛到这一个组件：占位 40×22（缩放 0.69），行内宽度可预期，
/// 且全应用开关尺寸一致；需要提示气泡时传 [tip]。
class MphSwitch extends StatelessWidget {
  const MphSwitch({
    super.key,
    required this.value,
    this.onChanged,
    this.tip,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? tip;
  final String? semanticLabel;

  static const double width = 40;
  static const double height = 22;

  @override
  Widget build(BuildContext context) {
    Widget sw = SizedBox(
      width: width,
      height: height,
      child: FittedBox(
        fit: BoxFit.contain,
        alignment: Alignment.center,
        child: Switch(
          value: value,
          onChanged: onChanged,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
    if (tip != null) sw = Tooltip(message: tip!, child: sw);
    if (semanticLabel != null) {
      sw = Semantics(label: semanticLabel, toggled: value, child: sw);
    }
    return sw;
  }
}
