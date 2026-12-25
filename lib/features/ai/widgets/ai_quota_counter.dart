import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

/// 상단바의 오늘 남은 질문 횟수 캡슐.
/// 미니 원형 게이지 링과 숫자 롤링 모션을 함께 보여주고,
/// 탭하면 자정 초기화 안내를 잠깐 보여준 뒤 되돌아온다.
class AiQuotaCounter extends StatefulWidget {
  const AiQuotaCounter({super.key, required this.quota});

  final AiDailyQuota quota;

  @override
  State<AiQuotaCounter> createState() => _AiQuotaCounterState();
}

class _AiQuotaCounterState extends State<AiQuotaCounter> {
  static const _resetNoticeDuration = Duration(milliseconds: 2200);

  Timer? _noticeTimer;
  bool _showReset = false;
  bool _countingDown = true;

  @override
  void didUpdateWidget(covariant AiQuotaCounter oldWidget) {
    super.didUpdateWidget(oldWidget);
    final before = oldWidget.quota.dailyRemaining;
    final after = widget.quota.dailyRemaining;
    if (before != after) _countingDown = after < before;
  }

  @override
  void dispose() {
    _noticeTimer?.cancel();
    super.dispose();
  }

  void _toggleNotice() {
    HapticFeedback.selectionClick();
    _noticeTimer?.cancel();
    setState(() => _showReset = !_showReset);
    if (_showReset) {
      _noticeTimer = Timer(_resetNoticeDuration, () {
        if (mounted) setState(() => _showReset = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final quota = widget.quota;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final ratio = quota.dailyLimit > 0
        ? (quota.dailyRemaining / quota.dailyLimit).clamp(0.0, 1.0)
        : 0.0;

    final Color accentColor;
    if (quota.isExhausted) {
      accentColor = isDark ? const Color(0xFFF87171) : const Color(0xFFEF4444);
    } else if (quota.isLow) {
      accentColor = isDark ? const Color(0xFFFB923C) : const Color(0xFFF97316);
    } else {
      accentColor = UpcomingDepartureColors.title(context);
    }

    final trackColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : Colors.black.withValues(alpha: 0.08);
    final mutedColor = UpcomingDepartureColors.muted(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);

    final numberStyle = TextStyle(
      fontSize: 12.5,
      height: 1.2,
      fontWeight: FontWeight.w700,
      color: accentColor,
      fontFeatures: tabularFigures,
    );
    final limitStyle = TextStyle(
      fontSize: 11.5,
      height: 1.2,
      fontWeight: FontWeight.w500,
      color: mutedColor,
      fontFeatures: tabularFigures,
    );
    final noticeStyle = TextStyle(
      fontSize: 12,
      height: 1.2,
      fontWeight: FontWeight.w500,
      color: secondaryColor,
    );

    final digits = '${quota.dailyRemaining}'.split('');

    return Semantics(
      button: true,
      excludeSemantics: true,
      label:
          '오늘 남은 AI 질문 ${quota.dailyRemaining}회, '
          '하루 ${quota.dailyLimit}회, 매일 자정 초기화',
      onTap: _toggleNotice,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _toggleNotice,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Center(
            widthFactor: 1,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                color: UpcomingDepartureColors.card(context),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: quota.isExhausted
                      ? accentColor.withValues(alpha: isDark ? 0.45 : 0.35)
                      : UpcomingDepartureColors.hairline(context),
                  width: 1,
                ),
              ),
              child: AnimatedSize(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: _Roll(
                  downward: !_showReset,
                  child: _showReset
                      ? Row(
                          key: const ValueKey('reset'),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              PhosphorIconsRegular.clockCountdown,
                              size: 13,
                              color: secondaryColor,
                            ),
                            const SizedBox(width: 4),
                            Text('자정에 초기화', style: noticeStyle),
                          ],
                        )
                      : Row(
                          key: const ValueKey('count'),
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _QuotaRing(
                              ratio: ratio,
                              activeColor: accentColor,
                              trackColor: trackColor,
                            ),
                            const SizedBox(width: 6),
                            for (final (index, digit) in digits.indexed)
                              _Roll(
                                key: ValueKey(digits.length - index),
                                downward: _countingDown,
                                child: Text(
                                  digit,
                                  key: ValueKey(digit),
                                  style: numberStyle,
                                ),
                              ),
                            Text('/${quota.dailyLimit}', style: limitStyle),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 한도가 생기면 자리를 열며 캡슐이 떠오르고, 없어지면 사라진 뒤 자리를 닫는다.
class AiQuotaCounterSlot extends StatefulWidget {
  const AiQuotaCounterSlot({
    super.key,
    required this.quota,
    this.padding = EdgeInsets.zero,
  });

  /// 보여줄 한도. 온디바이스처럼 한도가 없으면 null이다.
  final AiDailyQuota? quota;
  final EdgeInsets padding;

  @override
  State<AiQuotaCounterSlot> createState() => _AiQuotaCounterSlotState();
}

class _AiQuotaCounterSlotState extends State<AiQuotaCounterSlot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _space = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0, 0.6, curve: Curves.easeInOutCubic),
  );
  late final Animation<double> _fade = CurvedAnimation(
    parent: _controller,
    curve: const Interval(0.35, 1, curve: Curves.easeOut),
  );
  late final Animation<double> _scale = Tween<double>(begin: 0.86, end: 1)
      .animate(
        CurvedAnimation(
          parent: _controller,
          curve: const Interval(0.35, 1, curve: Curves.easeOutCubic),
        ),
      );

  /// 사라지는 동안에도 그릴 마지막 한도.
  AiDailyQuota? _shown;

  @override
  void initState() {
    super.initState();
    // 늦게 만들면 한도가 막 들어온 순간의 값으로 시작해 나타나는 움직임이 빠진다.
    _shown = widget.quota;
    _controller =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 420),
          reverseDuration: const Duration(milliseconds: 300),
          value: widget.quota == null ? 0 : 1,
        )..addStatusListener((status) {
          if (status == AnimationStatus.dismissed) {
            setState(() => _shown = null);
          }
        });
  }

  @override
  void didUpdateWidget(covariant AiQuotaCounterSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    final quota = widget.quota;
    if (quota != null) _shown = quota;
    if ((quota == null) == (oldWidget.quota == null)) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _shown = quota;
      _controller.value = quota == null ? 0 : 1;
    } else if (quota == null) {
      _controller.reverse();
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final quota = _shown;
    if (quota == null) return const SizedBox.shrink();
    return IgnorePointer(
      ignoring: widget.quota == null,
      child: AnimatedBuilder(
        animation: _space,
        builder: (context, child) => Align(
          alignment: Alignment.centerRight,
          widthFactor: _space.value,
          child: child,
        ),
        child: FadeTransition(
          opacity: _fade,
          child: ScaleTransition(
            scale: _scale,
            alignment: Alignment.centerRight,
            child: Padding(
              padding: widget.padding,
              child: AiQuotaCounter(quota: quota),
            ),
          ),
        ),
      ),
    );
  }
}

class _QuotaRing extends StatelessWidget {
  const _QuotaRing({
    required this.ratio,
    required this.activeColor,
    required this.trackColor,
  });

  final double ratio;
  final Color activeColor;
  final Color trackColor;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      // 처음 나타날 때는 빈 고리에서 남은 만큼 차오른다.
      tween: Tween<double>(begin: 0, end: ratio),
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 600),
      curve: Curves.easeOutCubic,
      builder: (context, value, _) {
        return SizedBox(
          width: 14,
          height: 14,
          child: CustomPaint(
            painter: _QuotaRingPainter(
              ratio: value,
              activeColor: activeColor,
              trackColor: trackColor,
            ),
          ),
        );
      },
    );
  }
}

class _QuotaRingPainter extends CustomPainter {
  const _QuotaRingPainter({
    required this.ratio,
    required this.activeColor,
    required this.trackColor,
  });

  final double ratio;
  final Color activeColor;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 2.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (ratio <= 0) return;

    final activePaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    final sweep = 2 * math.pi * ratio.clamp(0.0, 1.0);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      sweep,
      false,
      activePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _QuotaRingPainter oldDelegate) {
    return oldDelegate.ratio != ratio ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.trackColor != trackColor;
  }
}

/// [child]의 key가 바뀌면 이전 내용을 밀어내며 한 칸 굴러가는 창.
class _Roll extends StatelessWidget {
  const _Roll({super.key, required this.child, required this.downward});

  final Widget child;
  final bool downward;

  @override
  Widget build(BuildContext context) {
    final currentKey = child.key;
    return ClipRect(
      child: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 280),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.center,
          children: [...previous, if (current != null) current],
        ),
        transitionBuilder: (child, animation) {
          final entering = child.key == currentKey;
          final from = entering == downward ? -1.0 : 1.0;
          return SlideTransition(
            position: Tween<Offset>(
              begin: Offset(0, from),
              end: Offset.zero,
            ).animate(animation),
            child: FadeTransition(opacity: animation, child: child),
          );
        },
        child: child,
      ),
    );
  }
}
