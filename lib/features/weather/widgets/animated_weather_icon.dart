import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/widgets/weather_icon.dart';

/// 천천히 움직이는 날씨 아이콘. 해는 돌고, 달은 흔들리고, 구름은 떠다니고,
/// 비와 눈은 내린다. 홈 한 줄과 상세 화면 맨 위에만 쓴다.
///
/// 기기에서 '동작 줄이기'를 켰으면 멈춘 그림을 보여준다.
class AnimatedWeatherIcon extends StatefulWidget {
  const AnimatedWeatherIcon({
    super.key,
    required this.condition,
    this.isDay = true,
    this.size = 24,
  });

  final WeatherCondition condition;
  final bool isDay;
  final double size;

  @override
  State<AnimatedWeatherIcon> createState() => _AnimatedWeatherIconState();
}

class _AnimatedWeatherIconState extends State<AnimatedWeatherIcon>
    with SingleTickerProviderStateMixin {
  // 모든 움직임은 이 주기가 끝날 때 처음 모양으로 돌아와 끊김 없이 이어진다.
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 6),
  );

  void _sync() {
    if (MediaQuery.disableAnimationsOf(context) ||
        widget.condition == WeatherCondition.unknown) {
      _controller
        ..stop()
        ..value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(AnimatedWeatherIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.condition == WeatherCondition.unknown) {
      return WeatherIcon(condition: widget.condition, size: widget.size);
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      label: widget.condition.label,
      image: true,
      // 아이콘만 다시 그리고 주변 글자는 다시 그리지 않는다.
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: _WeatherPainter(
            progress: _controller,
            condition: widget.condition,
            isDay: widget.isDay,
            sky: WeatherIcon.colorOf(
              context,
              WeatherCondition.clear,
              isDay: widget.isDay,
            ),
            cloud: UpcomingDepartureColors.muted(context),
            water: WeatherIcon.colorOf(context, WeatherCondition.rain),
            snow: isDark ? const Color(0xFFB9DCFF) : const Color(0xFF5AA9EC),
          ),
        ),
      ),
    );
  }
}

/// 다른 아이콘(Phosphor)과 어울리도록 256 격자에 굵기 16인 선으로 그린다.
class _WeatherPainter extends CustomPainter {
  _WeatherPainter({
    required this.progress,
    required this.condition,
    required this.isDay,
    required this.sky,
    required this.cloud,
    required this.water,
    required this.snow,
  }) : super(repaint: progress);

  final Animation<double> progress;
  final WeatherCondition condition;
  final bool isDay;
  final Color sky;
  final Color cloud;
  final Color water;
  final Color snow;

  static const _stroke = 16.0;
  static const _grid = Rect.fromLTWH(0, 0, 256, 256);

  double get _t => progress.value;

  /// 한 주기에 -1과 1 사이를 한 번 오간다.
  double get _sway => math.sin(_t * 2 * math.pi);

  Paint _line(Color color) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = _stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 256, size.height / 256);
    switch (condition) {
      case WeatherCondition.clear:
        _drawSky(canvas, const Offset(128, 128), 1);
      case WeatherCondition.partlyCloudy:
        // 해나 달이 구름 뒤로 가려지도록 구름 자리를 지우고 그린다.
        canvas.saveLayer(_grid, Paint());
        _drawSky(canvas, const Offset(98, 94), 0.72);
        _drawCloud(canvas, Offset(44 + _sway * 6, 78), 0.8, erase: true);
        canvas.restore();
        _drawCloud(canvas, Offset(44 + _sway * 6, 78), 0.8);
      case WeatherCondition.cloudy:
        _drawCloud(canvas, Offset(_sway * 8, 0), 1);
      case WeatherCondition.rain:
      case WeatherCondition.shower:
      case WeatherCondition.sleet:
      case WeatherCondition.snow:
        _drawFalling(canvas);
        _drawCloud(canvas, Offset(22 + _sway * 3, -14), 0.82);
      case WeatherCondition.unknown:
        break;
    }
    canvas.restore();
  }

  void _drawSky(Canvas canvas, Offset center, double scale) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    // 굵기는 크기를 줄여도 그대로 두어 구름과 맞춘다.
    final paint = _line(sky);
    if (isDay) {
      canvas.drawCircle(Offset.zero, 52 * scale, paint);
      // 햇살이 여덟 갈래라 한 주기에 90도만 돌아도 자연스럽게 이어진다.
      canvas.rotate(_t * math.pi / 2);
      for (var ray = 0; ray < 8; ray++) {
        canvas.drawLine(
          Offset(0, -86 * scale),
          Offset(0, -108 * scale),
          paint,
        );
        canvas.rotate(math.pi / 4);
      }
    } else {
      canvas.rotate(_sway * 0.14);
      canvas.drawPath(
        Path.combine(
          PathOperation.difference,
          Path()..addOval(
            Rect.fromCircle(center: Offset.zero, radius: 92 * scale),
          ),
          Path()..addOval(
            Rect.fromCircle(
              center: Offset(46 * scale, -42 * scale),
              radius: 80 * scale,
            ),
          ),
        ),
        paint,
      );
    }
    canvas.restore();
  }

  void _drawCloud(
    Canvas canvas,
    Offset offset,
    double scale, {
    bool erase = false,
  }) {
    final big = Rect.fromCircle(
      center: Offset(160 * scale, 128 * scale),
      radius: 80 * scale,
    );
    final small = Rect.fromCircle(
      center: Offset(72 * scale, 152 * scale),
      radius: 56 * scale,
    );
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    if (erase) {
      // 선 바깥으로 조금 더 지워 해와 구름 사이에 틈을 둔다.
      final clear = Paint()..blendMode = BlendMode.clear;
      canvas.drawOval(big.inflate(22), clear);
      canvas.drawOval(small.inflate(22), clear);
      canvas.drawRect(
        Rect.fromLTRB(72 * scale, 128 * scale, 160 * scale, 208 * scale + 22),
        clear,
      );
    } else {
      canvas.drawPath(
        Path()
          ..arcTo(big, math.pi, math.pi * 1.5, true)
          ..lineTo(72 * scale, 208 * scale)
          ..arcTo(small, math.pi / 2, math.pi * 1.03, false),
        _line(cloud),
      );
    }
    canvas.restore();
  }

  void _drawFalling(Canvas canvas) {
    for (var i = 0; i < 3; i++) {
      final isSnow =
          condition == WeatherCondition.snow ||
          (condition == WeatherCondition.sleet && i == 1);
      // 비는 빠르게, 눈은 천천히. 한 주기에 정수 번 떨어져야 이어진다.
      final speed = isSnow ? 2 : (condition == WeatherCondition.shower ? 7 : 5);
      final fall = (_t * speed + const [0.55, 0.15, 0.8][i]) % 1;
      // 구름 아래에서 나타나고 바닥에서 사라진다.
      final alpha = math.min(1.0, math.min(fall, 1 - fall) * 5);
      final x = 82.0 + i * 50;
      final y = 184 + fall * 52;
      if (isSnow) {
        final drift = math.sin(fall * 2 * math.pi) * 6;
        canvas.drawCircle(
          Offset(x + drift, y),
          12,
          Paint()..color = snow.withValues(alpha: alpha),
        );
      } else {
        canvas.drawLine(
          Offset(x - fall * 14, y - 4),
          Offset(x - fall * 14 - 7, y + 16),
          _line(water.withValues(alpha: alpha)),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_WeatherPainter old) =>
      old.condition != condition ||
      old.isDay != isDay ||
      old.sky != sky ||
      old.cloud != cloud ||
      old.water != water ||
      old.snow != snow;
}
