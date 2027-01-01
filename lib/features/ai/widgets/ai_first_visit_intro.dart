import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

/// 호통 AI에 처음 들어왔을 때 한 번만 재생하는 시작 연출의 시간표.
///
/// 질문 말풍선이 하나씩 튀어나왔다가 인사말 위의 로고로 모이고, 이어서 상단바·인사말·
/// 입력창이 차례로 나타난다. 화면을 누르면 남은 연출을 건너뛴다.
class AiFirstVisitIntro extends ChangeNotifier {
  AiFirstVisitIntro({required TickerProvider vsync, required this.onFinished})
    : _timeline = AnimationController(vsync: vsync, duration: duration),
      _skip = AnimationController(
        vsync: vsync,
        duration: const Duration(milliseconds: 280),
      ) {
    for (final controller in [_timeline, _skip]) {
      controller
        ..addListener(notifyListeners)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed) onFinished();
        });
    }
  }

  static const Duration duration = Duration(milliseconds: 3300);

  /// 배경빛이 말풍선과 함께 천천히 차오르는 시간.
  static const Duration backdropEntrance = Duration(milliseconds: 2200);

  final VoidCallback onFinished;
  final AnimationController _timeline;
  final AnimationController _skip;
  BuildContext? _logoContext;

  /// 연출이 시작된 뒤 흐른 시간(초).
  double get seconds => _timeline.value * duration.inMilliseconds / 1000;

  /// 건너뛰기 진행률. 말풍선은 이만큼 옅어지고 화면 요소는 이만큼 드러난다.
  double get skipped => Curves.easeOut.transform(_skip.value);

  void start() {
    if (_timeline.value == 0 && !_timeline.isAnimating) _timeline.forward();
  }

  void skip() {
    if (_skip.value > 0 || _skip.isAnimating) return;
    _timeline.stop();
    _skip.forward();
  }

  double span(double begin, double end) =>
      ((seconds - begin) / (end - begin)).clamp(0.0, 1.0);

  /// [begin]~[end]초 사이에 드러나는 요소의 진행률. 건너뛰면 바로 드러난다.
  double reveal(double begin, double end, {Curve curve = Curves.easeInOut}) =>
      math.max(curve.transform(span(begin, end)), skipped);

  /// 말풍선이 모일 로고의 가운데. [area] 안 좌표이며 아직 그려지지 않았으면 null이다.
  Offset? logoCenterIn(RenderBox area) {
    final context = _logoContext;
    if (context == null || !context.mounted) return null;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return null;
    return area.globalToLocal(box.localToGlobal(box.size.center(Offset.zero)));
  }

  @override
  void dispose() {
    _timeline.dispose();
    _skip.dispose();
    super.dispose();
  }
}

/// 연출 시간에 맞춰 서서히 나타나는 화면 요소.
///
/// 연출이 없을 때도 같은 틀을 유지해, 끝나는 순간 안쪽 상태(입력 글자 등)가 초기화되지 않는다.
class AiIntroReveal extends StatelessWidget {
  const AiIntroReveal({
    super.key,
    required this.intro,
    required this.begin,
    required this.end,
    this.rise = 0,
    required this.child,
  });

  final AiFirstVisitIntro? intro;
  final double begin;
  final double end;

  /// 나타나면서 아래에서 올라오는 거리.
  final double rise;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: intro ?? const AlwaysStoppedAnimation<double>(1),
      builder: (context, child) {
        final shown = intro?.reveal(begin, end) ?? 1.0;
        return IgnorePointer(
          ignoring: shown < 0.6,
          child: Opacity(
            opacity: shown,
            child: Transform.translate(
              offset: Offset(0, rise * (1 - shown)),
              child: child,
            ),
          ),
        );
      },
      child: child,
    );
  }
}

/// 말풍선이 모이는 순간 살짝 기울었다가 튀어나오는 로고 자리.
class AiIntroLogo extends StatelessWidget {
  const AiIntroLogo({super.key, required this.intro, required this.child});

  final AiFirstVisitIntro? intro;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final intro = this.intro;
    intro?._logoContext = context;
    return ListenableBuilder(
      listenable: intro ?? const AlwaysStoppedAnimation<double>(1),
      builder: (context, child) {
        final t = intro == null
            ? 1.0
            : math.max(intro.span(_burstAt, _burstAt + 0.45), intro.skipped);
        return Opacity(
          opacity: (t * 3).clamp(0.0, 1.0),
          child: Transform.rotate(
            angle: -0.22 * (1 - Curves.easeOutCubic.transform(t)),
            child: Transform.scale(scale: _springOut(t), child: child),
          ),
        );
      },
      child: child,
    );
  }
}

/// 말풍선이 로고로 모여 빛이 터지는 시각(초).
const double _burstAt = 2.3;

/// 살짝 넘쳤다가 제자리로 돌아오는 튀어나옴.
double _springOut(double t) {
  if (t <= 0) return 0;
  if (t >= 1) return 1;
  final u = t - 1;
  return 1 + 2.2 * u * u * u + 1.2 * u * u;
}

class _Question {
  const _Question(
    this.text,
    this.x,
    this.y,
    this.fontSize, {
    this.colors,
    this.mine = false,
  });

  final String text;

  /// 402×874 화면을 기준으로 한 말풍선 가운데 위치.
  final double x;
  final double y;
  final double fontSize;
  final List<Color>? colors;
  final bool mine;
}

const List<_Question> _questions = [
  _Question('막차 몇 시야?', 120, 188, 17),
  _Question('오늘 비 와?', 300, 251, 15, mine: true),
  _Question('셔틀 요금 얼마야?', 262, 147, 14),
  _Question(
    '천안아산역 가는 버스',
    130,
    318,
    16,
    colors: [Color(0xFFF2785C), Color(0xFFE5383B)],
  ),
  _Question('1호선 급행 있어?', 292, 349, 17, mine: true),
  _Question('아캠 날씨 어때?', 98, 415, 14),
  _Question(
    '순환5 지금 어디야?',
    252,
    459,
    18,
    colors: [Color(0xFFE5383B), Color(0xFFC2408F)],
  ),
  _Question('첫차 놓쳤어', 92, 518, 17, mine: true),
  _Question('정류장 어디서 타?', 290, 556, 15),
  _Question(
    '지갑 두고 내렸어',
    140,
    610,
    16,
    colors: [Color(0xFFC2408F), Color(0xFF9B4DE0)],
  ),
  _Question('크리스마스에도 다녀?', 276, 664, 16, mine: true),
  _Question('새 공지 있어?', 100, 706, 15),
];

/// 질문 말풍선과 로고에서 터지는 빛을 그리는 막. 누르면 연출을 건너뛴다.
class AiFirstVisitIntroLayer extends StatefulWidget {
  const AiFirstVisitIntroLayer({super.key, required this.intro});

  final AiFirstVisitIntro intro;

  @override
  State<AiFirstVisitIntroLayer> createState() => _AiFirstVisitIntroLayerState();
}

class _AiFirstVisitIntroLayerState extends State<AiFirstVisitIntroLayer> {
  final List<TextPainter> _labels = [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _disposeLabels();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final base = DefaultTextStyle.of(context).style;
    // 말풍선끼리 겹치지 않도록 큰 글씨 설정은 조금만 반영한다.
    final scaler = MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.15);
    for (final q in _questions) {
      final color = q.colors != null || q.mine != isDark
          ? Colors.white
          : const Color(0xFF16181D);
      _labels.add(
        TextPainter(
          text: TextSpan(
            text: q.text,
            style: base.copyWith(
              fontSize: q.fontSize,
              height: 1.3,
              fontWeight: FontWeight.w500,
              letterSpacing: -0.2,
              color: color,
            ),
          ),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
          maxLines: 1,
        )..layout(),
      );
    }
  }

  void _disposeLabels() {
    for (final label in _labels) {
      label.dispose();
    }
    _labels.clear();
  }

  @override
  void dispose() {
    _disposeLabels();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.intro.skip,
        child: RepaintBoundary(
          child: CustomPaint(
            size: Size.infinite,
            painter: _QuestionBurstPainter(
              intro: widget.intro,
              labels: List.of(_labels),
              isDark: Theme.of(context).brightness == Brightness.dark,
              logoCenter: () {
                final area = context.findRenderObject();
                return area is RenderBox && area.hasSize
                    ? widget.intro.logoCenterIn(area)
                    : null;
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _QuestionBurstPainter extends CustomPainter {
  _QuestionBurstPainter({
    required this.intro,
    required this.labels,
    required this.isDark,
    required this.logoCenter,
  }) : super(repaint: intro);

  final AiFirstVisitIntro intro;
  final List<TextPainter> labels;
  final bool isDark;
  final Offset? Function() logoCenter;

  @override
  void paint(Canvas canvas, Size size) {
    final strength = 1 - intro.skipped;
    if (size.isEmpty || strength <= 0) return;
    canvas.clipRect(Offset.zero & size);

    final logo = logoCenter() ?? Offset(size.width * 0.1, size.height * 0.41);
    _paintBurst(canvas, logo, strength);
    for (var i = 0; i < _questions.length; i++) {
      _paintBubble(canvas, size, i, logo, strength);
    }
  }

  void _paintBubble(
    Canvas canvas,
    Size size,
    int index,
    Offset logo,
    double strength,
  ) {
    final q = _questions[index];
    final appearAt = 0.1 + index * 0.115;
    final shown = intro.span(appearAt, appearAt + 0.38);
    // 나온 순서대로 빨려 들어가면 기계적으로 보여서 순서를 섞는다.
    final leaveAt = 1.95 + (index * 5 % 12) * 0.03;
    final leaving = intro.span(leaveAt, leaveAt + 0.45);
    if (shown <= 0 || leaving >= 1) return;

    final label = labels[index];
    final width = label.width + q.fontSize * 2.0;
    final height = label.height + q.fontSize * 1.25;
    final gather = Curves.easeInOut.transform(leaving);
    final drift = -14 * math.max(0.0, intro.seconds - appearAt) * (1 - gather);

    // 좁은 화면에서도 말풍선이 옆으로 잘리지 않게 한다.
    final fit = math.min(1.0, (size.width - 24) / width);
    final half = width * fit / 2 + 12;
    final homeX = (q.x / 402 * size.width).clamp(half, size.width - half);
    final center = Offset(
      lerpDouble(homeX, logo.dx, gather)!,
      lerpDouble(q.y / 874 * size.height, logo.dy, gather)! +
          drift -
          50 * math.sin(gather * math.pi),
    );
    final scale = _springOut(shown) * lerpDouble(1, 0.04, gather)! * fit;
    if (scale <= 0) return;
    final alpha =
        (shown * 3).clamp(0.0, 1.0) *
        (1 - ((leaving - 0.75) / 0.25).clamp(0.0, 1.0)) *
        strength;

    final rect = Rect.fromCenter(
      center: Offset.zero,
      width: width,
      height: height,
    );
    final radius = Radius.circular(math.min(22, height / 2));
    final paint = Paint();
    final colors = q.colors;
    if (colors != null) {
      paint.shader = LinearGradient(colors: colors).createShader(rect);
    } else if (q.mine) {
      paint.color = isDark ? Colors.white : const Color(0xFF16181D);
    } else {
      paint.color = isDark ? const Color(0xFF2C2232) : Colors.white;
    }

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.scale(scale);
    final fading = alpha < 1;
    if (fading) {
      canvas.saveLayer(
        rect.inflate(1),
        Paint()..color = Color.fromRGBO(0, 0, 0, alpha),
      );
    }
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        rect,
        topLeft: radius,
        topRight: radius,
        bottomLeft: radius,
        bottomRight: q.mine ? const Radius.circular(6) : radius,
      ),
      paint,
    );
    label.paint(canvas, Offset(-label.width / 2, -label.height / 2));
    if (fading) canvas.restore();
    canvas.restore();
  }

  /// 로고가 나타나며 번지는 빛과 고리.
  void _paintBurst(Canvas canvas, Offset logo, double strength) {
    final glow =
        math.sin(math.pi * intro.span(_burstAt - 0.1, _burstAt + 0.6)) *
        0.6 *
        strength;
    if (glow > 0.001) {
      const color = Color(0xFFC2408F);
      final rect = Rect.fromCircle(center: logo, radius: 90);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: [
              color.withValues(alpha: glow),
              color.withValues(alpha: glow * 0.45),
              color.withValues(alpha: 0),
            ],
            stops: const [0, 0.35, 1],
          ).createShader(rect),
      );
    }

    final t = intro.span(_burstAt, _burstAt + 0.9);
    if (t <= 0 || t >= 1) return;
    final radius = Curves.easeOutCubic.transform(t) * 440;
    final outer = radius + 48;
    final inner = math.max(0.0, radius - 120) / outer;
    final alpha =
        (isDark ? 0.42 : 0.30) *
        (1 - t) *
        Curves.easeInOut.transform((t / 0.17).clamp(0.0, 1.0)) *
        strength;
    final colors = <Color>[];
    final stops = <double>[];
    for (var i = 0; i <= 8; i++) {
      final p = i / 8;
      final edge =
          Curves.easeInOut.transform((p / 0.7).clamp(0.0, 1.0)) *
          (1 - Curves.easeInOut.transform(((p - 0.7) / 0.3).clamp(0.0, 1.0)));
      colors.add(
        Color.lerp(
          const Color(0xFFC2408F),
          const Color(0xFFF2785C),
          p,
        )!.withValues(alpha: alpha * edge),
      );
      stops.add(lerpDouble(inner, 1, p)!);
    }
    final rect = Rect.fromCircle(center: logo, radius: outer);
    canvas.drawCircle(
      logo,
      outer,
      Paint()
        ..shader = RadialGradient(
          colors: colors,
          stops: stops,
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(covariant _QuestionBurstPainter oldDelegate) =>
      oldDelegate.intro != intro ||
      oldDelegate.isDark != isDark ||
      oldDelegate.labels != labels;
}
