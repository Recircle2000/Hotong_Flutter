import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/widgets/weather_icon.dart';

/// 생동감 있게 움직이는 날씨 아이콘.
///
/// 홈 한 줄(작은 크기)에서는 간결한 라인과 핵심 움직임만 보여주고,
/// 상세 화면(큰 크기)에서는 은은한 듀오톤 채움, 별 반짝임, 2겹 구름,
/// 원근감 있는 비·눈 연출을 더한다. [interactive]를 켜면 탭할 때 잠시
/// 더 강하게 반응한다.
///
/// 기기에서 '동작 줄이기'를 켰으면 멈춘 그림을 보여준다.
class AnimatedWeatherIcon extends StatefulWidget {
  const AnimatedWeatherIcon({
    super.key,
    required this.condition,
    this.isDay = true,
    this.size = 24,
    this.interactive = false,
  });

  final WeatherCondition condition;
  final bool isDay;
  final double size;
  final bool interactive;

  @override
  State<AnimatedWeatherIcon> createState() => _AnimatedWeatherIconState();
}

class _AnimatedWeatherIconState extends State<AnimatedWeatherIcon>
    with TickerProviderStateMixin {
  // 모든 움직임은 이 주기가 끝날 때 처음 모양으로 돌아와 끊김 없이 이어진다.
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 4800),
  );

  // 탭했을 때 0.9초 동안 잠깐 더 역동적으로 반응한다.
  late final AnimationController _burstController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  late final Listenable _repaint = Listenable.merge([
    _controller,
    _burstController,
  ]);

  bool get _isReducedMotion =>
      MediaQuery.disableAnimationsOf(context) ||
      widget.condition == WeatherCondition.unknown;

  void _sync() {
    if (_isReducedMotion) {
      _controller
        ..stop()
        ..value = 0;
      _burstController
        ..stop()
        ..value = 0;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  void _triggerBurst() {
    if (!widget.interactive || _isReducedMotion) return;
    HapticFeedback.selectionClick();
    _burstController.forward(from: 0);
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
    _burstController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.condition == WeatherCondition.unknown) {
      return WeatherIcon(condition: widget.condition, size: widget.size);
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    Widget icon = RepaintBoundary(
      child: CustomPaint(
        size: Size.square(widget.size),
        painter: _WeatherPainter(
          repaint: _repaint,
          progress: _controller,
          burst: _burstController,
          condition: widget.condition,
          isDay: widget.isDay,
          isDark: isDark,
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
    );
    if (widget.interactive) {
      icon = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _triggerBurst,
        child: icon,
      );
    }
    return Semantics(
      label: widget.condition.label,
      image: true,
      child: icon,
    );
  }
}

/// 다른 아이콘(Phosphor)과 어울리도록 256 격자에 굵기 16인 선으로 그린다.
class _WeatherPainter extends CustomPainter {
  _WeatherPainter({
    required super.repaint,
    required this.progress,
    required this.burst,
    required this.condition,
    required this.isDay,
    required this.isDark,
    required this.sky,
    required this.cloud,
    required this.water,
    required this.snow,
  });

  final Animation<double> progress;
  final Animation<double> burst;
  final WeatherCondition condition;
  final bool isDay;
  final bool isDark;
  final Color sky;
  final Color cloud;
  final Color water;
  final Color snow;

  static const _stroke = 16.0;
  static const _grid = Rect.fromLTWH(0, 0, 256, 256);

  double get _t => progress.value;
  double get _b => burst.value;

  /// 한 주기에 -1과 1 사이를 한 번 오간다.
  double get _sway => math.sin(_t * 2 * math.pi);

  /// 한 주기에 두 번 오가는 보조 파동.
  double get _sway2 => math.sin(_t * 4 * math.pi);

  /// _sway와 90도 어긋난 파동. 함께 쓰면 부드러운 타원 부유가 된다.
  double get _bob => math.cos(_t * 2 * math.pi);

  /// 탭 반응의 부드러운 강약(빠르게 올라갔다가 자연스럽게 가라앉음).
  double get _burstEnv =>
      _b <= 0 || _b >= 1 ? 0 : math.sin(math.pow(_b, 0.72) * math.pi);

  /// 탭했을 때 구름·강수에 살짝 실리는 돌풍 오프셋.
  double get _gustX => math.sin(_b * 2 * math.pi) * 14 * _burstEnv;

  double get _baseFillAlpha => isDark ? 0.16 : 0.12;

  Paint _line(Color color, {double width = _stroke}) => Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = width
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  Paint _duotoneFill(Color color, {double alphaBoost = 0}) => Paint()
    ..color = color.withValues(
      alpha: (_baseFillAlpha + alphaBoost + _burstEnv * 0.08).clamp(0.0, 0.38),
    )
    ..style = PaintingStyle.fill;

  @override
  void paint(Canvas canvas, Size size) {
    final detailed = size.width >= 48;
    canvas.save();
    canvas.scale(size.width / 256, size.height / 256);
    switch (condition) {
      case WeatherCondition.clear:
        _drawSky(canvas, const Offset(128, 128), 1, detailed: detailed);
      case WeatherCondition.partlyCloudy:
        final skyCenter = Offset(
          94 - _sway * 5 - _burstEnv * 4,
          90 + _bob * 4 - _burstEnv * 4,
        );
        final cloudOffset = Offset(
          44 + _sway * 12 + _gustX * 0.7,
          80 + _bob * 4.5,
        );
        // 해나 달이 구름 뒤로 가려지도록 구름 자리를 지우고 그린다.
        canvas.saveLayer(_grid, Paint());
        _drawSky(
          canvas,
          skyCenter,
          0.70,
          detailed: detailed,
          withStars: false,
        );
        _drawCloud(canvas, cloudOffset, 0.76, erase: true, detailed: detailed);
        canvas.restore();
        _drawCloud(canvas, cloudOffset, 0.76, detailed: detailed);
      case WeatherCondition.cloudy:
        if (detailed) {
          final frontOffset = Offset(18 + _sway * 14 + _gustX, 16 + _bob * 6);
          // 뒤쪽 보조 구름이 앞쪽 구름 안으로 비치지 않도록 자리를 지우고 그린다.
          canvas.saveLayer(_grid, Paint());
          _drawCloud(
            canvas,
            Offset(-2 - _sway * 10 + _gustX * 0.45, -14 - _bob * 4),
            0.64,
            detailed: true,
            opacity: 0.48,
          );
          _drawCloud(canvas, frontOffset, 0.88, erase: true, detailed: true);
          canvas.restore();
          _drawCloud(canvas, frontOffset, 0.88, detailed: true);
        } else {
          _drawCloud(
            canvas,
            Offset(12 + _sway * 13, 8 + _bob * 5),
            0.92,
            detailed: false,
          );
        }
      case WeatherCondition.rain:
      case WeatherCondition.shower:
      case WeatherCondition.sleet:
      case WeatherCondition.snow:
        final isShower = condition == WeatherCondition.shower;
        _drawFalling(canvas, detailed: detailed);
        _drawCloud(
          canvas,
          Offset(
            26 + _sway * 8 + _gustX * 0.6,
            -14 + _sway2 * (isShower ? 4.2 : 2.8) - _burstEnv * 7,
          ),
          0.80,
          detailed: detailed,
        );
      case WeatherCondition.unknown:
        break;
    }
    canvas.restore();
  }

  void _drawSky(
    Canvas canvas,
    Offset center,
    double scale, {
    required bool detailed,
    bool withStars = true,
  }) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    final paint = _line(sky);
    if (isDay) {
      final pulse = 1.0 + _sway2 * 0.028 + _burstEnv * 0.08;
      canvas.scale(pulse);
      final coreRadius = 50 * scale;
      if (detailed) {
        canvas.drawCircle(Offset.zero, coreRadius, _duotoneFill(sky));
      }
      canvas.drawCircle(Offset.zero, coreRadius, paint);

      // 햇살이 여덟 갈래라 한 주기에 90도만 돌아도 자연스럽게 이어진다.
      final burstSpin = Curves.easeOutCubic.transform(_b) * (math.pi / 2);
      canvas.rotate(_t * math.pi / 2 + burstSpin);
      for (var ray = 0; ray < 8; ray++) {
        final wave = math.sin(_t * 4 * math.pi + ray * math.pi / 2);
        final inner = 80 * scale;
        final outer = (102 + wave * 7 + _burstEnv * 9) * scale;
        canvas.drawLine(Offset(0, -inner), Offset(0, -outer), paint);
        canvas.rotate(math.pi / 4);
      }
    } else {
      final floatY = _bob * 6 * scale - _burstEnv * 7 * scale;
      final rock =
          _sway * 0.16 + math.sin(_b * 2 * math.pi) * 0.12 * _burstEnv;
      canvas.save();
      canvas.translate(0, floatY);
      canvas.rotate(rock);
      final moonPath = Path.combine(
        PathOperation.difference,
        Path()..addOval(
          Rect.fromCircle(center: Offset.zero, radius: 84 * scale),
        ),
        Path()..addOval(
          Rect.fromCircle(
            center: Offset(42 * scale, -38 * scale),
            radius: 72 * scale,
          ),
        ),
      );
      if (detailed) {
        canvas.drawPath(moonPath, _duotoneFill(sky, alphaBoost: 0.02));
      }
      canvas.drawPath(moonPath, paint);
      canvas.restore();

      if (detailed && withStars) {
        _drawTwinkleStar(
          canvas,
          Offset(64 * scale, -62 * scale),
          radius: 15 * scale,
          phase: 0.0,
        );
        _drawTwinkleStar(
          canvas,
          Offset(84 * scale, -18 * scale),
          radius: 10 * scale,
          phase: 0.36,
        );
        _drawTwinkleStar(
          canvas,
          Offset(-74 * scale, 56 * scale),
          radius: 11 * scale,
          phase: 0.72,
        );
      }
    }
    canvas.restore();
  }

  void _drawTwinkleStar(
    Canvas canvas,
    Offset center, {
    required double radius,
    required double phase,
  }) {
    final wave = 0.5 + 0.5 * math.sin((_t * 2 + phase) * 2 * math.pi);
    final starScale = (0.35 + 0.65 * wave + _burstEnv * 0.42).clamp(0.0, 1.35);
    final alpha = (0.35 + 0.65 * wave + _burstEnv * 0.25).clamp(0.0, 1.0);
    final r = radius * starScale;
    final inner = r * 0.28;
    final path = Path()
      ..moveTo(0, -r)
      ..quadraticBezierTo(inner * 0.4, -inner * 0.4, r, 0)
      ..quadraticBezierTo(inner * 0.4, inner * 0.4, 0, r)
      ..quadraticBezierTo(-inner * 0.4, inner * 0.4, -r, 0)
      ..quadraticBezierTo(-inner * 0.4, -inner * 0.4, 0, -r)
      ..close();

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate((wave - 0.5) * 0.35 + _burstEnv * 0.4);
    canvas.drawPath(path, Paint()..color = sky.withValues(alpha: alpha));
    canvas.restore();
  }

  void _drawCloud(
    Canvas canvas,
    Offset offset,
    double scale, {
    bool erase = false,
    bool detailed = false,
    double opacity = 1.0,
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
      if (detailed) {
        final fillColor = cloud.withValues(
          alpha: ((isDark ? 0.18 : 0.13) * opacity + _burstEnv * 0.05).clamp(
            0.0,
            0.32,
          ),
        );
        // 반투명 채움이 겹쳐 보이지 않도록 원 둘과 바닥 사각형을 하나로 합쳐 칠한다.
        final fillPath = Path.combine(
          PathOperation.union,
          Path.combine(
            PathOperation.union,
            Path()..addOval(big),
            Path()..addOval(small),
          ),
          Path()..addRect(
            Rect.fromLTRB(72 * scale, 128 * scale, 160 * scale, 208 * scale),
          ),
        );
        canvas.drawPath(fillPath, Paint()..color = fillColor);
      }
      canvas.drawPath(
        Path()
          ..arcTo(big, math.pi, math.pi * 1.5, true)
          ..lineTo(72 * scale, 208 * scale)
          ..arcTo(small, math.pi / 2, math.pi * 1.03, false),
        _line(cloud.withValues(alpha: opacity)),
      );
    }
    canvas.restore();
  }

  void _drawFalling(Canvas canvas, {required bool detailed}) {
    final isShower = condition == WeatherCondition.shower;
    final burstAdvance = Curves.easeOut.transform(_b) * 1.1;

    if (!detailed) {
      for (var i = 0; i < 3; i++) {
        final isSnow =
            condition == WeatherCondition.snow ||
            (condition == WeatherCondition.sleet && i == 1);
        final speed = isSnow ? 2 : (isShower ? 6 : 4);
        final fall = (_t * speed + const [0.55, 0.15, 0.8][i] + burstAdvance) %
            1;
        final alpha = math.min(1.0, math.min(fall, 1 - fall) * 5);
        final x = 82.0 + i * 48;
        final y = 180 + fall * 54;
        if (isSnow) {
          final drift = math.sin(fall * 2 * math.pi + i) * 10;
          canvas.drawCircle(
            Offset(x + drift, y),
            12,
            Paint()..color = snow.withValues(alpha: alpha),
          );
        } else {
          final slant = isShower ? 20.0 : 14.0;
          canvas.drawLine(
            Offset(x - fall * slant, y - 4),
            Offset(x - fall * slant - (isShower ? 9 : 7), y + 16),
            _line(water.withValues(alpha: alpha)),
          );
        }
      }
      return;
    }

    // 상세 화면에서는 앞/뒤 레이어로 나눠 원근감과 풍성한 강수감을 준다.
    const xs = [68.0, 102.0, 134.0, 166.0, 198.0];
    const phases = [0.12, 0.62, 0.34, 0.84, 0.48];
    const isFront = [true, false, true, false, true];

    for (var i = 0; i < xs.length; i++) {
      final front = isFront[i];
      final isSnow =
          condition == WeatherCondition.snow ||
          (condition == WeatherCondition.sleet && i.isOdd);
      final baseSpeed = isSnow ? (front ? 2 : 1) : (isShower ? 6 : 4);
      final speed = (!isSnow && !front) ? baseSpeed - 1 : baseSpeed;
      final fall =
          (_t * speed + phases[i] + burstAdvance * (front ? 1.0 : 0.7)) % 1;
      final fade = math.min(1.0, math.min(fall, 1 - fall) * 4.5);
      final alpha = fade * (front ? 1.0 : 0.55);
      final x = xs[i];
      final y = (front ? 172.0 : 178.0) + fall * (front ? 66.0 : 54.0);

      if (isSnow) {
        final drift =
            math.sin(fall * 2 * math.pi + i * 1.3) * (front ? 14.0 : 9.0) +
            _gustX * 0.45;
        final center = Offset(x + drift, y);
        if (front) {
          _drawSnowflake(
            canvas,
            center,
            radius: 13,
            angle: _t * 2 * math.pi * (i.isEven ? 1 : -1) + i,
            color: snow.withValues(alpha: alpha),
          );
        } else {
          canvas.drawCircle(
            center,
            8.5,
            Paint()..color = snow.withValues(alpha: alpha),
          );
        }
      } else {
        final slant = (isShower ? 24.0 : 15.0) + _burstEnv * 8.0;
        final length = front ? (isShower ? 24.0 : 20.0) : 14.0;
        final dx = slant * (length / 54.0);
        final strokeWidth = front ? _stroke * 0.88 : _stroke * 0.62;
        final start = Offset(x - fall * slant, y - length * 0.35);
        final end = Offset(start.dx - dx, start.dy + length);
        canvas.drawLine(
          start,
          end,
          _line(water.withValues(alpha: alpha), width: strokeWidth),
        );

        // 앞줄 빗방울이 바닥에 닿을 때 아주 작은 튐을 그린다.
        if (front && fall > 0.78) {
          final splashT = (fall - 0.78) / 0.22;
          final splashAlpha = (1 - splashT) * 0.55;
          final splashX = x - slant;
          const splashY = 242.0;
          final spread = 4 + splashT * 12;
          final splashPaint = Paint()
            ..color = water.withValues(alpha: splashAlpha);
          canvas.drawCircle(
            Offset(splashX - spread, splashY - math.sin(splashT * math.pi) * 6),
            3.5 * (1 - splashT * 0.4),
            splashPaint,
          );
          canvas.drawCircle(
            Offset(splashX + spread, splashY - math.sin(splashT * math.pi) * 6),
            3.5 * (1 - splashT * 0.4),
            splashPaint,
          );
        }
      }
    }
  }

  void _drawSnowflake(
    Canvas canvas,
    Offset center, {
    required double radius,
    required double angle,
    required Color color,
  }) {
    final paint = _line(color, width: 7.5);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    for (var spoke = 0; spoke < 3; spoke++) {
      canvas.drawLine(Offset(0, -radius), Offset(0, radius), paint);
      canvas.rotate(math.pi / 3);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_WeatherPainter old) =>
      old.condition != condition ||
      old.isDay != isDay ||
      old.isDark != isDark ||
      old.sky != sky ||
      old.cloud != cloud ||
      old.water != water ||
      old.snow != snow;
}
