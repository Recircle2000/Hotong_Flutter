import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 버스 앞모습과 말풍선을 합친 호통 AI 로고. 인사 화면과 홈 버튼에서 함께 쓴다.
class HotongAiLogo extends StatefulWidget {
  const HotongAiLogo({
    super.key,
    required this.size,
    this.animated = true,
    this.onDark,
  });

  final double size;

  /// 색이 천천히 돌고 숨 쉬듯 커졌다 작아지는 움직임.
  final bool animated;

  /// 로고가 놓인 바탕이 어두운지 여부. 비우면 화면 테마를 따른다.
  final bool? onDark;

  @override
  State<HotongAiLogo> createState() => _HotongAiLogoState();
}

class _HotongAiLogoState extends State<HotongAiLogo>
    with SingleTickerProviderStateMixin {
  static final bool _isWidgetTest = WidgetsBinding.instance.runtimeType
      .toString()
      .contains('TestWidgetsFlutterBinding');

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 5200),
  );

  bool get _reduced =>
      !widget.animated ||
      _isWidgetTest ||
      MediaQuery.disableAnimationsOf(context);

  void _sync() {
    if (_reduced) {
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
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark =
        widget.onDark ?? Theme.of(context).brightness == Brightness.dark;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = _controller.value * math.pi * 2;
        final scale = 1.0 + 0.045 * math.sin(t);
        return Transform.scale(
          scale: scale,
          child: SizedBox(
            width: widget.size * 40 / 42,
            height: widget.size,
            child: CustomPaint(
              painter: _HotongAiLogoPainter(isDark: isDark, angle: t),
            ),
          ),
        );
      },
    );
  }
}

class _HotongAiLogoPainter extends CustomPainter {
  const _HotongAiLogoPainter({required this.isDark, required this.angle});

  final bool isDark;
  final double angle;

  static const _designWidth = 40.0;
  static const _designHeight = 42.0;

  /// 버스 앞모습에 말풍선 꼬리를 단 모양. 앞유리와 전조등은 뚫려 있다.
  static final Path _path = _buildPath();

  static Path _buildPath() {
    const corner = Radius.circular(11);
    const windshield = Radius.circular(5);
    return Path()
      ..fillType = PathFillType.evenOdd
      ..moveTo(11, 0)
      ..lineTo(29, 0)
      ..arcToPoint(const Offset(40, 11), radius: corner)
      ..lineTo(40, 22)
      ..arcToPoint(const Offset(29, 33), radius: corner)
      ..lineTo(21, 33)
      ..lineTo(11.6, 41.2)
      ..quadraticBezierTo(9.5, 42.8, 9.5, 40.2)
      ..lineTo(9.5, 32.9)
      ..arcToPoint(const Offset(0, 22), radius: corner)
      ..lineTo(0, 11)
      ..arcToPoint(const Offset(11, 0), radius: corner)
      ..close()
      ..addRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(6.5, 6.5, 33.5, 18.5),
          windshield,
        ),
      )
      ..addOval(Rect.fromCircle(center: const Offset(10.2, 25.6), radius: 2.9))
      ..addOval(Rect.fromCircle(center: const Offset(29.8, 25.6), radius: 2.9));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final colors = isDark
        ? const [Color(0xFFFF7A70), Color(0xFFE86AA0), Color(0xFFC084FC)]
        : const [Color(0xFFD4262C), Color(0xFFDB3A7A), Color(0xFF8B5CF6)];

    final dx = math.cos(angle);
    final dy = math.sin(angle);
    final paint = Paint()
      ..shader = LinearGradient(
        begin: Alignment(-dx, -dy),
        end: Alignment(dx, dy),
        colors: colors,
      ).createShader(const Rect.fromLTWH(0, 0, _designWidth, _designHeight));

    canvas.save();
    canvas.scale(size.height / _designHeight);
    canvas.drawPath(_path, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _HotongAiLogoPainter oldDelegate) =>
      oldDelegate.isDark != isDark || oldDelegate.angle != angle;
}
