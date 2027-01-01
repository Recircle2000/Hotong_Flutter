import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show VertexMode, Vertices, lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';

/// 입력·전송·생각·대화 상태에 유기적으로 반응하며 흐르는 제미나이 스타일 플루이드 오로라 배경.
///
/// - 빈 화면: 4개의 타원형 오로라 리본이 서로 다른 주기로 숨 쉬듯 유영한다.
/// - 타이핑 중: 하단 입력창 뒤로 빛 에너지가 은은하게 모인다.
/// - 첫 질문 전송 순간: 입력창에서 화면 상단으로 푸른·보라빛 파동이 솟구치며 전체 오로라가 함께 일렁인다.
/// - AI 생성 중: 상단과 하단 주변에서 오로라 회전 속도와 밀도가 높아지며 생각 중임을 표현한다.
///   이어지는 질문에서는 이 효과를 절반으로 낮춰 잔잔하게 유지한다.
/// - 답변 완료 후: 본문 가독성을 해치지 않도록 화면 가장자리로 부드럽게 물러나 잔잔한 여운을 유지한다.
class AiAuroraBackdrop extends StatefulWidget {
  const AiAuroraBackdrop({
    super.key,
    required this.viewModel,
    required this.inputController,
    this.afterglow,
    this.entrance = const Duration(milliseconds: 1300),
  });

  final AiChatViewModel viewModel;
  final TextEditingController inputController;

  /// 창이 닫힐 때 지금 빛을 이어받을 곳.
  final AiAuroraAfterglow? afterglow;

  /// 창에 들어온 뒤 배경빛이 다 차오르기까지 걸리는 시간.
  final Duration entrance;

  @override
  State<AiAuroraBackdrop> createState() => _AiAuroraBackdropState();
}

class AiAuroraSimulation extends ChangeNotifier {
  double phase = 0.35;
  double chatPresence = 0.0; // 0: 빈 화면, 1: 대화 진행 중
  double thinkingEnergy = 0.0; // 0: 대기, 1: AI 생성 중
  double typingEnergy = 0.0; // 0: 빈 입력, 1: 글자 입력 중
  double sendWave = 0.0; // 0: 비활성, 0..1: 전송 상승 파동 진행률
  bool waveActive = false;
  double visibility = 1.0; // 전체 진하기. 창이 닫힌 뒤 0으로 줄어든다.

  AiAuroraSimulation snapshot() => AiAuroraSimulation()
    ..phase = phase
    ..chatPresence = chatPresence
    ..thinkingEnergy = thinkingEnergy
    ..typingEnergy = typingEnergy
    ..sendWave = sendWave
    ..waveActive = waveActive
    ..visibility = visibility;

  void notify() => notifyListeners();
}

class _AiAuroraBackdropState extends State<AiAuroraBackdrop>
    with SingleTickerProviderStateMixin {
  static final bool _isWidgetTest = WidgetsBinding.instance.runtimeType
      .toString()
      .contains('TestWidgetsFlutterBinding');

  /// 물결이 입력창에서 화면 위로 밀려 올라가 사라지기까지 걸리는 시간.
  static const double _sendWaveSeconds = 1.9;

  late final double _entranceSeconds = widget.entrance.inMilliseconds / 1000;
  double _entrance = 0.0;
  double _entranceFrom = 0.0;

  final AiAuroraSimulation _sim = AiAuroraSimulation();
  Ticker? _ticker;
  Duration? _lastElapsed;
  late final Worker _messagesWorker;
  late final Worker _generatingWorker;

  double _targetChatPresence = 0.0;
  double _targetThinking = 0.0;
  double _targetTyping = 0.0;
  int _lastUserMessageCount = 0;

  static int _countUserMessages(List<AiChatMessage> items) {
    var count = 0;
    for (final m in items) {
      if (m.role == AiMessageRole.user) count++;
    }
    return count;
  }

  @override
  void initState() {
    super.initState();
    _lastUserMessageCount = _countUserMessages(widget.viewModel.messages);
    _targetChatPresence = widget.viewModel.messages.isEmpty ? 0.0 : 1.0;
    _targetThinking = _computeThinkingTarget();
    _targetTyping = _computeTypingTarget();
    _sim
      ..chatPresence = _targetChatPresence
      ..thinkingEnergy = _targetThinking
      ..typingEnergy = _targetTyping
      ..visibility = 0.0;
    // 막 닫은 창의 빛이 아직 남아 있으면 그 밝기에서 이어서 차오른다.
    final lingering = widget.afterglow?.simulation;
    if (lingering != null) {
      _entranceFrom = lingering.visibility;
      _sim
        ..phase = lingering.phase
        ..visibility = _entranceFrom;
    }

    _messagesWorker = ever<List<AiChatMessage>>(widget.viewModel.messages, (
      items,
    ) {
      final userCount = _countUserMessages(items);
      // 큰 물결은 인사 화면에서 대화로 넘어가는 첫 질문에만 친다.
      if (_lastUserMessageCount == 0 && userCount > 0) {
        _startSendWave();
      }
      _lastUserMessageCount = userCount;
      _targetThinking = _computeThinkingTarget();
      _targetChatPresence = items.isEmpty ? 0.0 : 1.0;
      _syncStaticIfNeeded();
    });
    _generatingWorker = ever<bool>(widget.viewModel.isGenerating, (_) {
      _targetThinking = _computeThinkingTarget();
      _syncStaticIfNeeded();
    });
    widget.inputController.addListener(_handleInputChanged);

    _ticker = createTicker(_onTick);
  }

  /// 이어지는 질문에서는 읽는 데 방해되지 않도록 생각 중 효과를 절반만 쓴다.
  double _computeThinkingTarget() {
    if (!widget.viewModel.isGenerating.value) return 0.0;
    return _lastUserMessageCount > 1 ? 0.5 : 1.0;
  }

  double _computeTypingTarget() {
    final len = widget.inputController.text.trim().length;
    if (len == 0) return 0.0;
    return (0.35 + (len / 28.0) * 0.65).clamp(0.0, 1.0);
  }

  void _handleInputChanged() {
    _targetTyping = _computeTypingTarget();
    _syncStaticIfNeeded();
  }

  void _startSendWave() {
    if (_shouldDisableContinuousMotion) {
      _syncStaticIfNeeded();
      return;
    }
    _sim
      ..waveActive = true
      ..sendWave = 0.001;
    _ensureTickerRunning();
  }

  bool get _shouldDisableContinuousMotion =>
      _isWidgetTest ||
      (mounted && MediaQuery.maybeDisableAnimationsOf(context) == true);

  void _syncStaticIfNeeded() {
    if (_shouldDisableContinuousMotion) {
      _ticker?.stop();
      _lastElapsed = null;
      _sim
        ..chatPresence = _targetChatPresence
        ..thinkingEnergy = _targetThinking
        ..typingEnergy = _targetTyping
        ..waveActive = false
        ..sendWave = 0.0
        ..visibility = 1.0
        ..notify();
    } else {
      _ensureTickerRunning();
    }
  }

  void _ensureTickerRunning() {
    final ticker = _ticker;
    if (ticker != null && !ticker.isActive && !_shouldDisableContinuousMotion) {
      _lastElapsed = null;
      ticker.start();
    }
  }

  Animation<double>? _routeAnimation;

  /// 다 열리면 빛을 홈에 맡겨 두고, 닫히기 시작하면 놓아 준다.
  void _handleRouteStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      widget.afterglow?.hold(_sim);
    } else if (status == AnimationStatus.reverse) {
      // 다 열리기 전에 닫아도 그때까지 차오른 빛을 넘긴다.
      widget.afterglow
        ?..hold(_sim)
        ..release();
    }
  }

  void _watchRoute() {
    if (widget.afterglow == null) return;
    final animation = ModalRoute.of(context)?.animation;
    if (animation == _routeAnimation) return;
    _routeAnimation?.removeStatusListener(_handleRouteStatus);
    _routeAnimation = animation?..addStatusListener(_handleRouteStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _watchRoute();
    if (_shouldDisableContinuousMotion) {
      _syncStaticIfNeeded();
    } else {
      _ensureTickerRunning();
    }
  }

  @override
  void didUpdateWidget(covariant AiAuroraBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.inputController != widget.inputController) {
      oldWidget.inputController.removeListener(_handleInputChanged);
      widget.inputController.addListener(_handleInputChanged);
      _targetTyping = _computeTypingTarget();
    }
  }

  void _onTick(Duration elapsed) {
    final prev = _lastElapsed;
    _lastElapsed = elapsed;
    if (prev == null) return;

    final rawDt = (elapsed - prev).inMicroseconds / 1e6;
    final dt = rawDt.clamp(0.0, 0.05);
    if (dt <= 0) return;

    // 지수 감쇠 보간으로 모든 상태 전환이 끊김 없이 물 흐르듯 이어진다.
    double damp(double current, double target, double rate) {
      return current + (target - current) * (1.0 - math.exp(-rate * dt));
    }

    _sim.chatPresence = damp(_sim.chatPresence, _targetChatPresence, 2.2);
    _sim.thinkingEnergy = damp(_sim.thinkingEnergy, _targetThinking, 3.4);
    _sim.typingEnergy = damp(_sim.typingEnergy, _targetTyping, 6.0);

    if (_entrance < 1.0) {
      _entrance = math.min(1.0, _entrance + dt / _entranceSeconds);
      _sim.visibility = lerpDouble(
        _entranceFrom,
        1.0,
        Curves.easeInOutSine.transform(_entrance),
      )!;
    }

    var waveBoost = 0.0;
    if (_sim.waveActive) {
      _sim.sendWave += dt / _sendWaveSeconds;
      if (_sim.sendWave >= 1.0) {
        _sim.sendWave = 0.0;
        _sim.waveActive = false;
      } else {
        waveBoost = math.sin(_sim.sendWave * math.pi);
      }
    }

    // 평소엔 유려하게 유영하고, 타이핑·전송·생각 중일 때는 유속이 확연히 빨라진다.
    final speed =
        0.58 +
        0.35 * _sim.typingEnergy +
        1.45 * _sim.thinkingEnergy +
        0.90 * waveBoost;
    _sim.phase = (_sim.phase + dt * speed) % (math.pi * 200);
    _sim.notify();
  }

  @override
  void dispose() {
    _routeAnimation?.removeStatusListener(_handleRouteStatus);
    widget.afterglow?.detach(_sim);
    _messagesWorker.dispose();
    _generatingWorker.dispose();
    widget.inputController.removeListener(_handleInputChanged);
    _ticker?.dispose();
    _sim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return CustomPaint(
      painter: _AiAuroraPainter(sim: _sim, isDark: isDark),
      size: Size.infinite,
    );
  }
}

class _AiAuroraPainter extends CustomPainter {
  const _AiAuroraPainter({required this.sim, required this.isDark})
    : super(repaint: sim);

  final AiAuroraSimulation sim;
  final bool isDark;

  void _drawAuroraRibbon({
    required Canvas canvas,
    required Size size,
    required Offset normCenter,
    required double normRadius,
    required double scaleX,
    required double scaleY,
    required double rotation,
    required List<Color> colors,
    required List<double> stops,
  }) {
    final shortest = size.shortestSide;
    final radius = shortest * normRadius;
    if (radius <= 1) return;

    final cx = (normCenter.dx * 0.5 + 0.5) * size.width;
    final cy = (normCenter.dy * 0.5 + 0.5) * size.height;

    canvas.save();
    canvas.translate(cx, cy);
    canvas.rotate(rotation);
    canvas.scale(scaleX, scaleY);

    final rect = Rect.fromCircle(center: Offset.zero, radius: radius);
    final paint = Paint()
      ..shader = RadialGradient(
        colors: colors,
        stops: stops,
      ).createShader(rect);
    canvas.drawCircle(Offset.zero, radius, paint);
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    // 창이 옆으로 밀려날 때 빛이 창 밖으로 새어 홈 카드를 덮지 않게 한다.
    canvas.clipRect(Offset.zero & size);

    final p = sim.phase;
    final chat = sim.chatPresence;
    final think = sim.thinkingEnergy;
    final typing = sim.typingEnergy;
    final waveT = sim.waveActive ? sim.sendWave : 0.0;
    // 시작과 끝의 기울기가 0이라 배경이 튀지 않고 부풀었다 가라앉는다.
    final waveEnv = sim.waveActive
        ? math.pow(math.sin(math.pow(waveT, 0.72) * math.pi), 2).toDouble()
        : 0.0;

    // 대화 중에는 본문이 잘 읽히도록 오로라가 화면 가장자리로 살짝 물러나되,
    // AI가 생각하는 중이거나 전송 파동이 일 때는 다시 생동감 있게 차오른다.
    final baseIntensity = lerpDouble(1.0, 0.40, chat)!;
    final activeIntensity =
        (baseIntensity + 0.42 * think + 0.20 * waveEnv).clamp(0.0, 1.35) *
        sim.visibility;

    final outward = chat * (1.0 - 0.50 * think);
    // 전송 파동이 지나갈 때 주변 오로라 리본들도 위쪽으로 함께 이끌려 올라간다.
    final waveLift = -0.16 * waveEnv;

    final crimsonBase = (isDark ? 0.25 : 0.185) * activeIntensity;
    final coralBase = (isDark ? 0.18 : 0.14) * activeIntensity;
    final violetBase = (isDark ? 0.22 : 0.16) * activeIntensity;
    final plumBase = (isDark ? 0.17 : 0.13) * activeIntensity;

    // 1) 우상단 호통 레드 리본
    final c1 = Offset(
      0.56 + 0.22 * outward + 0.32 * math.cos(p * 0.73),
      -0.34 - 0.20 * outward + 0.28 * math.sin(p * 0.59) + waveLift * 0.8,
    );
    _drawAuroraRibbon(
      canvas: canvas,
      size: size,
      normCenter: c1,
      normRadius: 0.98 + 0.12 * math.sin(p * 0.9) + 0.14 * waveEnv,
      scaleX: 1.52,
      scaleY: 0.86,
      rotation: 0.48 * math.sin(p * 0.41) - 0.25,
      colors: [
        const Color(0xFFE5383B).withValues(alpha: crimsonBase.clamp(0.0, 0.48)),
        const Color(
          0xFFC2408F,
        ).withValues(alpha: (crimsonBase * 0.46).clamp(0.0, 0.32)),
        Colors.transparent,
      ],
      stops: const [0.0, 0.48, 1.0],
    );

    // 2) 좌측 코랄 리본
    final c2 = Offset(
      -0.66 - 0.20 * outward + 0.30 * math.sin(p * 0.64 + 1.3),
      0.08 + 0.32 * math.cos(p * 0.51 + 0.7) + waveLift * 0.95,
    );
    _drawAuroraRibbon(
      canvas: canvas,
      size: size,
      normCenter: c2,
      normRadius: 0.94 + 0.11 * math.cos(p * 0.82),
      scaleX: 1.40,
      scaleY: 0.90,
      rotation: -0.52 * math.cos(p * 0.33) + 0.35,
      colors: [
        const Color(0xFFF2785C).withValues(alpha: coralBase.clamp(0.0, 0.44)),
        const Color(
          0xFFFF7A70,
        ).withValues(alpha: (coralBase * 0.42).clamp(0.0, 0.28)),
        Colors.transparent,
      ],
      stops: const [0.0, 0.5, 1.0],
    );

    // 3) 하단 오키드·바이올렛 리본 (타이핑 시 입력창 쪽으로 응집)
    final c3 = Offset(
      0.14 + 0.34 * math.sin(p * 0.55 + 2.4) * (1.0 - 0.45 * typing),
      lerpDouble(
            0.92 + 0.15 * outward + 0.18 * math.cos(p * 0.68),
            0.92,
            typing * 0.65,
          )! +
          waveLift * 1.15,
    );
    _drawAuroraRibbon(
      canvas: canvas,
      size: size,
      normCenter: c3,
      normRadius: 1.04 + 0.10 * typing + 0.15 * waveEnv,
      scaleX: 1.58,
      scaleY: 0.84,
      rotation: 0.38 * math.sin(p * 0.37 + 1.1),
      colors: [
        const Color(0xFF8B5CF6).withValues(
          alpha: (violetBase * (1.0 + 0.32 * typing)).clamp(0.0, 0.48),
        ),
        const Color(
          0xFFD6336C,
        ).withValues(alpha: (crimsonBase * 0.50).clamp(0.0, 0.30)),
        Colors.transparent,
      ],
      stops: const [0.0, 0.5, 1.0],
    );

    // 4) 중앙~상단 자주·보라 브리지 (AI 생성 중 상단 생각 오라로 활성화)
    final c4 = Offset(
      -0.14 + 0.38 * math.cos(p * 0.83 + 3.1),
      lerpDouble(0.20, -0.50, chat * 0.65 + think * 0.35)! +
          0.22 * math.sin(p * 0.77) +
          waveLift * 0.85,
    );
    _drawAuroraRibbon(
      canvas: canvas,
      size: size,
      normCenter: c4,
      normRadius: 0.84 + 0.18 * think + 0.09 * math.sin(p * 1.15),
      scaleX: 1.48,
      scaleY: 0.78,
      rotation: p * 0.22,
      colors: [
        const Color(
          0xFFC2408F,
        ).withValues(alpha: (plumBase * (1.0 + 0.65 * think)).clamp(0.0, 0.45)),
        const Color(0xFFA855F7).withValues(
          alpha: (plumBase * 0.45 * (1.0 + 0.55 * think)).clamp(0.0, 0.28),
        ),
        Colors.transparent,
      ],
      stops: const [0.0, 0.46, 1.0],
    );

    // 5) 타이핑 중 입력창 바로 뒤에 맺히는 반응형 빛 무리
    if (typing > 0.01) {
      final poolAlpha = (isDark ? 0.28 : 0.20) * typing * sim.visibility;
      _drawAuroraRibbon(
        canvas: canvas,
        size: size,
        normCenter: Offset(0.10 * math.sin(p * 1.4), 0.95),
        normRadius: 0.72 + 0.07 * math.sin(p * 2.0),
        scaleX: 1.70,
        scaleY: 0.56,
        rotation: 0.0,
        colors: [
          const Color(0xFFDB3A5E).withValues(alpha: poolAlpha),
          const Color(0xFF8B5CF6).withValues(alpha: poolAlpha * 0.50),
          Colors.transparent,
        ],
        stops: const [0.0, 0.5, 1.0],
      );
    }

    // 6) 첫 질문을 보낸 순간 입력창에서 위로 밀려 올라가는 물결 두 겹
    if (sim.waveActive) {
      final strength = (isDark ? 0.46 : 0.34) * sim.visibility;
      _drawWaveSheet(
        canvas: canvas,
        size: size,
        progress: ((waveT - 0.14) / 0.86).clamp(0.0, 1.0),
        strength: strength * 0.62,
        swayPhase: 2.4,
        colors: const [Color(0xFFC2408F), Color(0xFF9B4DE0), Color(0xFF8B5CF6)],
      );
      _drawWaveSheet(
        canvas: canvas,
        size: size,
        progress: (waveT / 0.88).clamp(0.0, 1.0),
        strength: strength,
        swayPhase: 0.0,
        colors: const [Color(0xFFF2785C), Color(0xFFE5383B), Color(0xFFC2408F)],
      );
    }
  }

  /// 물마루가 굽은 빛의 막을 한 겹 그린다.
  ///
  /// 앞쪽은 또렷하고 뒤로 갈수록 길게 옅어진다. 흐림 효과 대신 꼭짓점마다 색을 준
  /// 그물을 써서 화면 전체를 덮어도 가볍다.
  void _drawWaveSheet({
    required Canvas canvas,
    required Size size,
    required double progress,
    required double strength,
    required double swayPhase,
    required List<Color> colors,
  }) {
    if (progress <= 0 || progress >= 1) return;

    double smooth(double from, double to, double value) {
      final t = ((value - from) / (to - from)).clamp(0.0, 1.0);
      return t * t * (3 - 2 * t);
    }

    const columns = 24;
    const rows = 20;
    final rise = 1 - math.pow(1 - progress, 1.75).toDouble();
    final fade = smooth(0, 0.16, progress) * (1 - smooth(0.48, 1, progress));
    final depth = size.height * lerpDouble(0.40, 0.80, rise)!;
    final crestY = size.height * lerpDouble(0.98, -0.16, rise)!;
    // 입력창 가운데서 시작해 번지듯, 처음엔 가운데가 앞서고 점점 평평해진다.
    final bow = size.height * lerpDouble(0.10, 0.035, rise)!;

    final positions = Float32List((columns + 1) * (rows + 1) * 2);
    final vertexColors = Int32List((columns + 1) * (rows + 1));
    var v = 0;
    for (var row = 0; row <= rows; row++) {
      final d = row / rows;
      final body = smooth(0, 0.36, d) * (1 - smooth(0.30, 1, d));
      final tone = d < 0.45
          ? Color.lerp(colors[0], colors[1], d / 0.45)!
          : Color.lerp(colors[1], colors[2], (d - 0.45) / 0.55)!;
      for (var column = 0; column <= columns; column++) {
        final x = column / columns;
        final fromCenter = x * 2 - 1;
        final ripple =
            0.026 * math.sin(x * 4.6 + swayPhase + progress * 4.4) +
            0.006 * math.sin(x * 8.0 - swayPhase - progress * 4.0);
        positions[v * 2] = x * size.width;
        positions[v * 2 + 1] =
            crestY +
            bow * fromCenter * fromCenter +
            size.height * ripple +
            depth * d;
        vertexColors[v] = tone
            .withValues(
              alpha:
                  strength * fade * body * (1 - 0.30 * fromCenter * fromCenter),
            )
            .toARGB32();
        v++;
      }
    }

    canvas.drawVertices(
      Vertices.raw(
        VertexMode.triangles,
        positions,
        colors: vertexColors,
        indices: _waveSheetIndices(columns, rows),
      ),
      BlendMode.dst,
      Paint(),
    );
  }

  static Uint16List? _cachedWaveSheetIndices;

  static Uint16List _waveSheetIndices(int columns, int rows) =>
      _cachedWaveSheetIndices ??= Uint16List.fromList([
        for (var row = 0; row < rows; row++)
          for (var column = 0; column < columns; column++)
            for (final corner in [
              row * (columns + 1) + column,
              row * (columns + 1) + column + 1,
              (row + 1) * (columns + 1) + column,
              row * (columns + 1) + column + 1,
              (row + 1) * (columns + 1) + column + 1,
              (row + 1) * (columns + 1) + column,
            ])
              corner,
      ]);

  @override
  bool shouldRepaint(covariant _AiAuroraPainter oldDelegate) =>
      oldDelegate.isDark != isDark || oldDelegate.sim != sim;
}

/// 닫힌 호통 AI 창의 빛을 홈이 이어받게 전해 주는 통로.
class AiAuroraAfterglow extends ChangeNotifier {
  AiAuroraSimulation? _simulation;
  bool _isFading = false;
  bool _disposed = false;

  AiAuroraSimulation? get simulation => _simulation;
  bool get isFading => _isFading;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// 창이 열려 있는 동안 창과 같은 빛을 가리킨다. 옆으로 밀어 닫을 때 바로 비친다.
  void hold(AiAuroraSimulation live) {
    _simulation = live;
    _isFading = false;
    notifyListeners();
  }

  /// 지금 모습을 떠서 홈이 따로 움직이며 걷어내게 한다.
  void release() {
    final current = _simulation;
    if (current == null || _isFading) return;
    _simulation = current.snapshot();
    _isFading = true;
    notifyListeners();
  }

  void clear() {
    if (_simulation == null) return;
    _simulation = null;
    _isFading = false;
    notifyListeners();
  }

  /// 닫히는 움직임 없이 사라진 창의 빛은 남기지 않는다.
  void detach(AiAuroraSimulation live) {
    if (!identical(_simulation, live)) return;
    _simulation = null;
    _isFading = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed) notifyListeners();
    });
  }
}

/// 호통 AI를 닫은 뒤 화면 뒤쪽에 남아 서서히 걷히는 빛.
class AiAuroraAfterglowLayer extends StatefulWidget {
  const AiAuroraAfterglowLayer({super.key, required this.afterglow});

  static const fadeDuration = Duration(milliseconds: 1300);

  final AiAuroraAfterglow afterglow;

  @override
  State<AiAuroraAfterglowLayer> createState() => _AiAuroraAfterglowLayerState();
}

class _AiAuroraAfterglowLayerState extends State<AiAuroraAfterglowLayer>
    with SingleTickerProviderStateMixin {
  // 창이 비켜나는 동안은 그대로 두었다가 천천히 걷는다.
  static const _fadeCurve = Interval(0.16, 1.0, curve: Curves.easeInOutSine);

  late final AnimationController _fade =
      AnimationController(
          vsync: this,
          duration: AiAuroraAfterglowLayer.fadeDuration,
        )
        ..addListener(_handleTick)
        ..addStatusListener((status) {
          if (status == AnimationStatus.completed) widget.afterglow.clear();
        });
  Duration _lastElapsed = Duration.zero;
  double _fadeFrom = 1.0;
  bool _wasOnStage = true;

  @override
  void initState() {
    super.initState();
    widget.afterglow.addListener(_handleAfterglow);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 걷히는 도중 다른 화면이 덮으면, 돌아왔을 때 뒤늦게 이어지지 않도록 끝낸다.
    final onStage = TickerMode.valuesOf(context).enabled;
    if (_wasOnStage && !onStage && widget.afterglow.isFading) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.afterglow.isFading) widget.afterglow.clear();
      });
    }
    _wasOnStage = onStage;
  }

  void _handleAfterglow() {
    if (!mounted) return;
    _lastElapsed = Duration.zero;
    if (widget.afterglow.isFading) {
      _fadeFrom = widget.afterglow.simulation!.visibility;
      _fade.forward(from: 0);
    } else {
      _fade.stop();
    }
    setState(() {});
  }

  void _handleTick() {
    final sim = widget.afterglow.simulation;
    if (sim == null || !widget.afterglow.isFading) return;
    final elapsed = _fade.lastElapsedDuration ?? Duration.zero;
    final dt = ((elapsed - _lastElapsed).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _lastElapsed = elapsed;
    sim.visibility = _fadeFrom * (1 - _fadeCurve.transform(_fade.value));
    if (MediaQuery.maybeDisableAnimationsOf(context) != true) {
      sim.phase += dt * 0.58;
      if (sim.waveActive) {
        sim.sendWave += dt / _AiAuroraBackdropState._sendWaveSeconds;
        if (sim.sendWave >= 1) sim.waveActive = false;
      }
    }
    sim.notify();
  }

  @override
  void dispose() {
    widget.afterglow.removeListener(_handleAfterglow);
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final sim = widget.afterglow.simulation;
    if (sim == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _AiAuroraPainter(
            sim: sim,
            isDark: Theme.of(context).brightness == Brightness.dark,
          ),
          size: Size.infinite,
        ),
      ),
    );
  }
}
