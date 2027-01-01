import 'package:flutter/material.dart';
import 'dart:async';

// 자동 스크롤 텍스트 위젯
class AutoScrollText extends StatefulWidget {
  final String text;
  final TextStyle style;
  final double height;
  final Duration pauseDuration;
  final Duration scrollDuration;

  AutoScrollText({
    super.key,
    required this.text,
    required this.style,
    this.height = 20,
    this.pauseDuration = const Duration(seconds: 1),
    this.scrollDuration = const Duration(seconds: 2),
  });

  @override
  _AutoScrollTextState createState() => _AutoScrollTextState();
}

class _AutoScrollTextState extends State<AutoScrollText> {
  static const double _fadeWidth = 24;

  late ScrollController _scrollController;
  final ValueNotifier<int> _metricsTick = ValueNotifier<int>(0);
  late final Listenable _scrollListenable;
  double _lastMaxExtent = -1;
  double _lastViewportDimension = -1;
  Timer? _timer;
  bool _isScrolling = false;

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _scrollListenable = Listenable.merge([_scrollController, _metricsTick]);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _startScrolling();
    });
  }

  @override
  void didUpdateWidget(covariant AutoScrollText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _timer?.cancel();
      _isScrolling = false;
      _lastMaxExtent = -1;
      _lastViewportDimension = -1;
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startScrolling();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _metricsTick.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _syncMetrics(ScrollMetrics metrics) {
    if (metrics.maxScrollExtent == _lastMaxExtent &&
        metrics.viewportDimension == _lastViewportDimension) {
      return;
    }
    _lastMaxExtent = metrics.maxScrollExtent;
    _lastViewportDimension = metrics.viewportDimension;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _metricsTick.value++;
    });
  }

  void _startScrolling() {
    // 레이아웃 완료 직후 페이드 마스크가 바로 반영되도록 한 번 동기화한다.
    if (_scrollController.hasClients &&
        _scrollController.position.hasContentDimensions) {
      _syncMetrics(_scrollController.position);
    }
    // 스크롤할 필요가 없는 경우는 타이머 설정 안함
    if (!_hasOverflow()) {
      return;
    }

    // 일정 시간 후에 스크롤 시작
    _timer = Timer(widget.pauseDuration, () {
      if (_scrollController.hasClients && mounted) {
        setState(() {
          _isScrolling = true;
        });

        // 오른쪽 끝까지 스크롤
        _scrollController
            .animateTo(
          _scrollController.position.maxScrollExtent,
          duration: widget.scrollDuration,
          curve: Curves.linear,
        )
            .then((_) {
          // 스크롤이 끝나면 다시 처음으로 돌아가기 전에 잠시 멈춤
          if (mounted) {
            setState(() {
              _isScrolling = false;
            });

            _timer = Timer(widget.pauseDuration, () {
              if (_scrollController.hasClients && mounted) {
                // 처음으로 돌아가기
                _scrollController
                    .animateTo(
                  0,
                  duration: Duration(microseconds: 1), // 0.5초
                  curve: Curves.easeInOut,
                )
                    .then((_) {
                  if (mounted) {
                    // 다시 시작
                    _startScrolling();
                  }
                });
              }
            });
          }
        });
      }
    });
  }

  bool _hasOverflow() {
    if (!_scrollController.hasClients) {
      return false;
    }
    final maxScrollExtent = _scrollController.position.maxScrollExtent;
    return maxScrollExtent > 0;
  }

  @override
  Widget build(BuildContext context) {
    final scrollView = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      controller: _scrollController,
      physics: NeverScrollableScrollPhysics(), // 사용자 스크롤 비활성화
      child: Text(
        widget.text,
        style: widget.style,
      ),
    );

    return SizedBox(
      height: widget.height,
      child: Align(
        alignment: Alignment.centerLeft,
        // 레이아웃 변화(maxScrollExtent 확정)도 감지해 정지 상태에서 바로 페이드를 건다.
        child: NotificationListener<ScrollMetricsNotification>(
          onNotification: (notification) {
            _syncMetrics(notification.metrics);
            return false;
          },
          // 글자가 잘려 나가는 쪽 가장자리를 거리에 비례해 부드럽게 흐리게 한다.
          child: AnimatedBuilder(
            animation: _scrollListenable,
            builder: (context, child) {
              if (!_scrollController.hasClients ||
                  !_scrollController.position.hasContentDimensions) {
                return child!;
              }
              final position = _scrollController.position;
              if (position.maxScrollExtent <= 0) {
                return child!;
              }
              final startOpacity =
                  1 - (position.pixels / _fadeWidth).clamp(0.0, 1.0);
              final endOpacity =
                  1 -
                  ((position.maxScrollExtent - position.pixels) / _fadeWidth)
                      .clamp(0.0, 1.0);
              if (startOpacity >= 1.0 && endOpacity >= 1.0) return child!;
              return ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) {
                  final edge = bounds.width <= 0
                      ? 0.0
                      : (_fadeWidth / bounds.width).clamp(0.0, 0.35);
                  return LinearGradient(
                    colors: [
                      Colors.black.withValues(alpha: startOpacity),
                      Colors.black,
                      Colors.black,
                      Colors.black.withValues(alpha: endOpacity),
                    ],
                    stops: [0, edge, 1 - edge, 1],
                  ).createShader(bounds);
                },
                child: child,
              );
            },
            child: scrollView,
          ),
        ),
      ),
    );
  }
}
