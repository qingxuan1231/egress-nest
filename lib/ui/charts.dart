part of '../ui.dart';

/// 迷你曲线。`height` 传 null 时铺满父级给的高度（仪表盘里让曲线吃掉剩余空间，
/// 避免卡片下面留一大块空白）。
class Sparkline extends StatelessWidget {
  const Sparkline({
    super.key,
    required this.up,
    required this.down,
    this.height,
  });

  final List<double> up;
  final List<double> down;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final painter = CustomPaint(painter: _SparkPainter(up, down));
    if (height == null) return SizedBox.expand(child: painter);
    return SizedBox(height: height, width: double.infinity, child: painter);
  }
}

class _SparkPainter extends CustomPainter {
  _SparkPainter(this.up, this.down);

  final List<double> up;
  final List<double> down;

  @override
  void paint(Canvas canvas, Size size) {
    final grid = Paint()
      ..color = kLine.withValues(alpha: 0.55)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      grid,
    );

    if (up.length < 2 && down.length < 2) {
      final text = TextPainter(
        text: TextSpan(
          text: L.s('等待采样…'),
          style: TextStyle(color: kTextFaint, fontSize: 9),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, Offset(2, size.height / 2 - text.height / 2));
      return;
    }

    var maxValue = 2048.0;
    for (final value in [...up, ...down]) {
      if (value > maxValue) maxValue = value;
    }

    Path build(List<double> data, double height) {
      final path = Path();
      if (data.isEmpty) return path;
      final step = data.length == 1
          ? size.width
          : size.width / (data.length - 1);
      for (var i = 0; i < data.length; i++) {
        final x = i * step;
        final ratio = (data[i] / maxValue).clamp(0.0, 1.0);
        final y = height - ratio * (height - 2);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      return path;
    }

    // 下行：填充面积 + 线
    final downPath = build(down, size.height);
    if (down.isNotEmpty) {
      final fill = Path.from(downPath)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height)
        ..close();
      canvas.drawPath(fill, Paint()..color = kGreen.withValues(alpha: 0.16));
      canvas.drawPath(
        downPath,
        Paint()
          ..color = kGreen
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 上行：细线
    final upPath = build(up, size.height);
    if (up.isNotEmpty) {
      canvas.drawPath(
        upPath,
        Paint()
          ..color = kAccent.withValues(alpha: 0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SparkPainter oldDelegate) => true;
}

/// 一条曲线

class ChartSeries {
  const ChartSeries({
    required this.label,
    required this.color,
    required this.data,
  });

  final String label;
  final Color color;
  final List<double> data;
}

/// 带网格和渐变填充的速率图（流量页 / 卡片都用它）

class SmoothChart extends StatelessWidget {
  const SmoothChart({
    super.key,
    required this.series,
    this.height = 200,
    this.showAxis = true,
    this.bottomPad = 16,
  });

  final List<ChartSeries> series;

  /// null = 铺满父级给的高度（总览卡片里让图和流量页同一个款式的坡峰图）
  final double? height;
  final bool showAxis;

  /// 0 速率基线到底边的距离：卡片里要「基线贴底边距」时传小值
  final double bottomPad;

  @override
  Widget build(BuildContext context) {
    final painter = CustomPaint(
      painter: _SmoothChartPainter(series, showAxis, bottomPad),
    );
    if (height == null) return SizedBox.expand(child: painter);
    return SizedBox(height: height, width: double.infinity, child: painter);
  }
}

class _SmoothChartPainter extends CustomPainter {
  _SmoothChartPainter(this.series, this.showAxis, this.bottomPad);

  final List<ChartSeries> series;
  final bool showAxis;
  final double bottomPad;

  @override
  void paint(Canvas canvas, Size size) {
    final leftPad = showAxis ? 54.0 : 0.0;
    final bottom = showAxis ? bottomPad : 0.0;
    final plot = Rect.fromLTWH(
      leftPad,
      6,
      size.width - leftPad,
      size.height - bottom - 6,
    );

    var maxValue = 4096.0;
    for (final item in series) {
      for (final value in item.data) {
        if (value > maxValue) maxValue = value;
      }
    }
    // 顶部留 15% 余量，曲线不顶到边框
    maxValue *= 1.15;

    // 网格与刻度
    final gridPaint = Paint()
      ..color = kLine.withValues(alpha: 0.7)
      ..strokeWidth = 1;
    for (var i = 0; i <= 3; i++) {
      final y = plot.top + plot.height * i / 3;
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), gridPaint);
      if (showAxis) {
        final value = maxValue * (1 - i / 3);
        final painter = TextPainter(
          text: TextSpan(
            text: _axisLabel(value),
            style: TextStyle(color: kTextFaint, fontSize: 9),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        painter.paint(
          canvas,
          Offset(plot.left - painter.width - 8, y - painter.height / 2),
        );
      }
    }

    for (final item in series) {
      final data = item.data;
      if (data.length < 2) continue;
      final step = plot.width / (data.length - 1);
      final points = <Offset>[
        for (var i = 0; i < data.length; i++)
          Offset(
            plot.left + i * step,
            plot.bottom - (data[i] / maxValue).clamp(0.0, 1.0) * plot.height,
          ),
      ];

      // 平滑路径
      final path = Path()..moveTo(points.first.dx, points.first.dy);
      for (var i = 1; i < points.length; i++) {
        final prev = points[i - 1];
        final cur = points[i];
        final midX = (prev.dx + cur.dx) / 2;
        path.cubicTo(midX, prev.dy, midX, cur.dy, cur.dx, cur.dy);
      }

      // 面积渐变
      final fill = Path.from(path)
        ..lineTo(points.last.dx, plot.bottom)
        ..lineTo(points.first.dx, plot.bottom)
        ..close();
      canvas.drawPath(
        fill,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              item.color.withValues(alpha: 0.28),
              item.color.withValues(alpha: 0.02),
            ],
          ).createShader(plot),
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = item.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round,
      );

      // 末端光点
      final last = points.last;
      canvas.drawCircle(last, 3.2, Paint()..color = item.color);
      canvas.drawCircle(
        last,
        6.4,
        Paint()..color = item.color.withValues(alpha: 0.18),
      );
    }
  }

  /// 纵轴刻度统一用 KB/s：以前小于 1024 打「0B」、中间打「5K」、再大打「2.0M」，
  /// 一根轴上三种单位，用户读不出量级。
  String _axisLabel(double bytesPerSecond) {
    final kb = bytesPerSecond / 1024;
    if (kb < 1000) {
      if (kb <= 0.001) return '0';
      return kb < 10
          ? '${kb.toStringAsFixed(1)}K'
          : '${kb.toStringAsFixed(0)}K';
    }
    final mb = kb / 1024;
    return mb < 10 ? '${mb.toStringAsFixed(1)}M' : '${mb.toStringAsFixed(0)}M';
  }

  @override
  bool shouldRepaint(covariant _SmoothChartPainter oldDelegate) => true;
}
