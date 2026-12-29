part of '../../ui.dart';

/// 输入框统一装饰（错误态、辅助说明都走主题，不在页面里写死颜色）
InputDecoration _decoration(String label) {
  return InputDecoration(labelText: label, isDense: true);
}

/// 单行/多行输入框
class _Field extends StatelessWidget {
  const _Field({
    required this.controller,
    required this.label,
    this.hint,
    this.helper,
    this.error,
    this.maxLines = 1,
    this.keyboardType,
    this.enabled = true,
    this.obscure = false,
    this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final String? helper;
  final String? error;
  final int maxLines;
  final TextInputType? keyboardType;
  final bool enabled;

  /// 密码/密钥类输入：显示成圆点（局域网共享认证用）
  final bool obscure;

  /// 输入变化回调（编辑订阅时要即时提示「地址换了」）
  final ValueChanged<String>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: MphSpace.md),
      child: TextFormField(
        controller: controller,
        maxLines: obscure ? 1 : maxLines,
        obscureText: obscure,
        keyboardType: keyboardType,
        enabled: enabled,
        onChanged: onChanged,
        style: TextStyle(color: kText, fontSize: 13),
        decoration: _decoration(label).copyWith(
          hintText: hint,
          hintStyle: TextStyle(color: kTextFaint, fontSize: 12),
          helperText: helper,
          errorText: error,
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  tooltip: L.f('清空 {0}', [label]),
                  iconSize: MphIcon.sm,
                  onPressed: () {
                    controller.clear();
                  },
                  icon: const Icon(Icons.close_rounded),
                ),
          suffixIconConstraints: const BoxConstraints(
            minWidth: 36,
            minHeight: 36,
          ),
        ),
      ),
    );
  }
}

/// 搜索框：带放大镜与清空按钮，输入即过滤
class MphSearchField extends StatefulWidget {
  const MphSearchField({
    super.key,
    required this.hint,
    required this.onChanged,
    this.initial = '',
  });

  final String hint;
  final ValueChanged<String> onChanged;
  final String initial;

  @override
  State<MphSearchField> createState() => _MphSearchFieldState();
}

class _MphSearchFieldState extends State<MphSearchField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      onChanged: widget.onChanged,
      style: TextStyle(color: kText, fontSize: MphTextSize.body),
      decoration: _decoration('').copyWith(
        hintText: widget.hint,
        hintStyle: TextStyle(color: kTextFaint, fontSize: MphTextSize.body),
        prefixIcon: Icon(
          Icons.search_rounded,
          size: MphIcon.sm,
          color: kTextDim,
        ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 34,
          minHeight: 34,
        ),
        suffixIcon: _controller.text.isEmpty
            ? null
            : IconButton(
                tooltip: L.s('清空搜索'),
                iconSize: MphIcon.sm,
                onPressed: () {
                  _controller.clear();
                  widget.onChanged('');
                  setState(() {});
                },
                icon: const Icon(Icons.close_rounded),
              ),
        suffixIconConstraints: const BoxConstraints(
          minWidth: 34,
          minHeight: 34,
        ),
      ),
    );
  }
}
