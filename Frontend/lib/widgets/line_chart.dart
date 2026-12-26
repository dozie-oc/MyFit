import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;

const _ink = Color(0xFF111827);
const _mutedInk = Color(0xFF6B7280);
const _gridline = Color(0xFFE5E7EB);
const _surface = Colors.white;

class ChartSeries {
  final String name;
  final Color color;
  final List<double> values;
  const ChartSeries(this.name, this.color, this.values);
}

/// Values over time on one axis, with an optional target line.
///
/// The row above the plot shows the latest values, or those of the date being
/// touched or hovered over.
class LineChart extends StatefulWidget {
  /// Oldest first, without repeats. Each series has one value per date.
  final List<DateTime> dates;
  final List<ChartSeries> series;
  final double? target;
  final String unit;

  const LineChart({
    super.key,
    required this.dates,
    required this.series,
    this.target,
    this.unit = 'kg',
  });

  @override
  State<LineChart> createState() => _LineChartState();
}

class _LineChartState extends State<LineChart> {
  int? _touched;

  static String _number(double value) =>
      value.toStringAsFixed(1).replaceFirst('.0', '');

  void _touch(Offset position, _Layout layout) {
    var nearest = 0;
    for (var i = 1; i < widget.dates.length; i++) {
      if ((layout.x(widget.dates[i]) - position.dx).abs() <
          (layout.x(widget.dates[nearest]) - position.dx).abs()) {
        nearest = i;
      }
    }
    if (nearest != _touched) setState(() => _touched = nearest);
  }

  void _release() => setState(() => _touched = null);

  @override
  void didUpdateWidget(LineChart old) {
    super.didUpdateWidget(old);
    _touched = null;
  }

  String get _summary {
    final day = DateFormat('d MMM yyyy');
    return [
      for (final s in widget.series)
        '${s.name} went from ${_number(s.values.first)} ${widget.unit} on '
            '${day.format(widget.dates.first)} to ${_number(s.values.last)} '
            '${widget.unit} on ${day.format(widget.dates.last)}.',
      if (widget.target != null)
        'Target ${_number(widget.target!)} ${widget.unit}.',
    ].join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final shown = _touched ?? widget.dates.length - 1;
    return Semantics(
      container: true,
      label: _summary,
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(DateFormat('d MMM yyyy').format(widget.dates[shown]),
                style: const TextStyle(fontSize: 12, color: _mutedInk)),
            const SizedBox(height: 2),
            Wrap(
              spacing: 14,
              runSpacing: 2,
              children: [
                for (final s in widget.series)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.series.length > 1) ...[
                        Container(width: 12, height: 3, color: s.color),
                        const SizedBox(width: 5),
                        Text('${s.name} ',
                            style: const TextStyle(
                                fontSize: 12, color: _mutedInk)),
                      ],
                      Text('${_number(s.values[shown])} ${widget.unit}',
                          style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: _ink)),
                    ],
                  ),
              ],
            ),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, constraints) {
                final layout = _Layout(widget, Size(constraints.maxWidth, 170));
                return MouseRegion(
                  onHover: (e) => _touch(e.localPosition, layout),
                  onExit: (_) => _release(),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (e) => _touch(e.localPosition, layout),
                    onHorizontalDragUpdate: (e) =>
                        _touch(e.localPosition, layout),
                    onHorizontalDragEnd: (_) => _release(),
                    child: CustomPaint(
                      size: layout.size,
                      painter: _ChartPainter(widget, layout, _touched),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// Where dates and values land in a plot of a given size.
class _Layout {
  final Size size;
  late final Rect plot;
  late final List<double> ticks;
  late final int _decimals;
  late final DateTime _first;
  late final int _span;

  _Layout(LineChart chart, this.size) {
    final values = [
      for (final s in chart.series) ...s.values,
      if (chart.target != null) chart.target!,
    ];
    final low = values.reduce(math.min), high = values.reduce(math.max);
    // Room for the target's label between its line and the edge.
    final margin = math.max((high - low) * 0.15, 0.5);
    final step = _niceStep((high - low + 2 * margin) / 4);
    final bottom = math.max(0, ((low - margin) / step).floor());
    final top = ((high + margin) / step).ceil();
    ticks = [for (var i = bottom; i <= top; i++) i * step];
    _decimals = step < 1 ? 1 : 0;

    final gutter =
        ticks.map((t) => _text(tickLabel(t)).width).reduce(math.max) + 8;
    plot = Rect.fromLTRB(gutter, 6, size.width - 8, size.height - 20);
    _first = chart.dates.first;
    _span = math.max(1, chart.dates.last.difference(_first).inHours);
  }

  static double _niceStep(double rough) {
    final power = math.pow(10, (math.log(rough) / math.ln10).floor());
    for (final factor in const [1, 2, 5]) {
      if (rough <= factor * power) return (factor * power).toDouble();
    }
    return (10 * power).toDouble();
  }

  String tickLabel(double value) => value.toStringAsFixed(_decimals);

  double x(DateTime date) =>
      plot.left + plot.width * date.difference(_first).inHours / _span;

  double y(double value) =>
      plot.bottom -
      plot.height * (value - ticks.first) / (ticks.last - ticks.first);
}

TextPainter _text(String text, {Color color = _mutedInk}) => TextPainter(
      text: TextSpan(text: text, style: TextStyle(fontSize: 11, color: color)),
      textDirection: TextDirection.ltr,
    )..layout();

class _ChartPainter extends CustomPainter {
  final LineChart chart;
  final _Layout layout;
  final int? touched;
  _ChartPainter(this.chart, this.layout, this.touched);

  @override
  void paint(Canvas canvas, Size size) {
    final plot = layout.plot;
    final hairline = Paint()
      ..color = _gridline
      ..strokeWidth = 1;

    for (final tick in layout.ticks) {
      final y = layout.y(tick);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), hairline);
      final label = _text(layout.tickLabel(tick));
      label.paint(canvas,
          Offset(plot.left - 8 - label.width, y - label.height / 2));
    }
    _paintDates(canvas);
    if (chart.target != null) _paintTarget(canvas, chart.target!);

    if (touched != null) {
      final x = layout.x(chart.dates[touched!]);
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom),
          Paint()..color = const Color(0xFF9CA3AF));
    }
    for (final s in chart.series) {
      _paintSeries(canvas, s);
    }
  }

  void _paintDates(Canvas canvas) {
    final first = chart.dates.first, last = chart.dates.last;
    final format =
        DateFormat(first.year == last.year ? 'd MMM' : 'd MMM yyyy');
    final y = layout.plot.bottom + 5;
    final start = _text(format.format(first)), end = _text(format.format(last));
    start.paint(canvas, Offset(layout.plot.left, y));
    end.paint(canvas, Offset(layout.plot.right - end.width, y));
  }

  void _paintTarget(Canvas canvas, double target) {
    final y = layout.y(target);
    final line = Paint()
      ..color = _mutedInk
      ..strokeWidth = 1.5;
    for (var x = layout.plot.left; x < layout.plot.right; x += 10) {
      canvas.drawLine(
          Offset(x, y), Offset(math.min(x + 6, layout.plot.right), y), line);
    }
    // On the side of the line that the values are not on.
    final values = chart.series.first.values;
    final below = values.first >= target;
    final label =
        _text('Target ${_LineChartState._number(target)} ${chart.unit}');
    label.paint(canvas,
        Offset(layout.plot.left + 4, below ? y + 2 : y - label.height - 2));
  }

  void _paintSeries(Canvas canvas, ChartSeries series) {
    final points = [
      for (var i = 0; i < series.values.length; i++)
        Offset(layout.x(chart.dates[i]), layout.y(series.values[i])),
    ];
    canvas.drawPath(
      Path()..addPolygon(points, false),
      Paint()
        ..color = series.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    // Dots closer together than this would hide the line.
    final roomy = layout.plot.width / points.length > 14;
    for (var i = 0; i < points.length; i++) {
      if (!roomy && i != points.length - 1 && i != touched) continue;
      canvas.drawCircle(points[i], i == touched ? 7 : 6, Paint()..color = _surface);
      canvas.drawCircle(
          points[i], i == touched ? 5 : 4, Paint()..color = series.color);
    }
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.chart != chart || old.touched != touched || old.layout.size != layout.size;
}
