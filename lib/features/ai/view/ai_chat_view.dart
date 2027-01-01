import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:get/get.dart';
import 'package:hsro/app/theme/upcoming_departure_colors.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/ai/widgets/ai_aurora_backdrop.dart';
import 'package:hsro/features/ai/widgets/ai_debug_location_sheet.dart';
import 'package:hsro/features/ai/widgets/ai_engine_selector.dart';
import 'package:hsro/features/ai/widgets/ai_chat_surface.dart';
import 'package:hsro/features/ai/widgets/ai_error_report_sheet.dart';
import 'package:hsro/features/ai/widgets/ai_first_visit_intro.dart';
import 'package:hsro/features/ai/widgets/ai_info_cards.dart';
import 'package:hsro/features/ai/widgets/ai_quota_counter.dart';
import 'package:hsro/features/ai/widgets/ai_thinking_section.dart';
import 'package:hsro/features/ai/widgets/hotong_ai_logo.dart';
import 'package:hsro/shared/widgets/app_top_bar.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

class AiChatView extends StatefulWidget {
  const AiChatView({super.key, required this.viewModel, this.afterglow});

  final AiChatViewModel viewModel;

  /// 창을 닫을 때 배경빛을 이어받을 홈의 자리.
  final AiAuroraAfterglow? afterglow;

  @override
  State<AiChatView> createState() => _AiChatViewState();
}

class _AiChatViewState extends State<AiChatView> with TickerProviderStateMixin {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<double> _topBarScrim = ValueNotifier<double>(0.0);

  /// 이 거리 안이면 맨 아래에 있는 것으로 본다.
  static const _followThreshold = 48.0;
  final Set<String> _seenUserMessageIds = {};
  bool _followBottom = true;
  double? _lastViewportDimension;
  double? _followTarget;
  late final Worker _messagesWorker;

  /// 처음 들어온 창에서만 있는 시작 연출. 끝나면 null이 된다.
  AiFirstVisitIntro? _intro;
  bool _introChecked = false;
  Duration? _backdropEntrance;
  Animation<double>? _openingRoute;

  @override
  void initState() {
    super.initState();
    widget.viewModel.ensureInitialized();
    unawaited(widget.viewModel.refreshNearbyPlace());
    unawaited(widget.viewModel.refreshDailyQuota());
    _seenUserMessageIds.addAll(widget.viewModel.messages.map((m) => m.id));
    _scrollController.addListener(_handleScroll);
    _messagesWorker = ever<List<AiChatMessage>>(widget.viewModel.messages, (
      items,
    ) {
      if (items.isEmpty && _topBarScrim.value != 0.0) {
        _topBarScrim.value = 0.0;
      }
      // 새 질문을 보냈다면 지난 대화를 읽던 중이라도 맨 아래로 내려간다.
      if (items.any(
        (m) =>
            m.role == AiMessageRole.user && !_seenUserMessageIds.contains(m.id),
      )) {
        _followBottom = true;
      }
      _scrollToBottom();
    });
    if (widget.viewModel.messages.isNotEmpty) {
      _scrollToBottom(immediate: true);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_introChecked) return;
    _introChecked = true;
    if (!widget.viewModel.consumeFirstVisit()) return;
    final media = MediaQuery.of(context);
    if (media.disableAnimations ||
        media.accessibleNavigation ||
        widget.viewModel.messages.isNotEmpty) {
      return;
    }
    _intro = AiFirstVisitIntro(vsync: this, onFinished: _finishIntro);
    _backdropEntrance = AiFirstVisitIntro.backdropEntrance;
    // 창이 밀려 들어오는 동안에는 기다렸다가, 다 열리면 시작한다.
    final opening = ModalRoute.of(context)?.animation;
    if (opening == null || opening.isCompleted) {
      _intro!.start();
    } else {
      _openingRoute = opening..addStatusListener(_startIntroWhenOpened);
    }
  }

  void _startIntroWhenOpened(AnimationStatus status) {
    if (status == AnimationStatus.completed) _intro?.start();
  }

  void _finishIntro() {
    final intro = _intro;
    if (intro == null || !mounted) return;
    setState(() => _intro = null);
    // 이번 프레임에서 듣던 위젯들이 모두 떨어진 뒤 정리한다.
    WidgetsBinding.instance.addPostFrameCallback((_) => intro.dispose());
  }

  /// 사용자가 위로 올려 읽는 동안에는 따라 내려가지 않고, 맨 아래로 돌아오면 다시 따라간다.
  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0) return false;
    if (notification is UserScrollNotification &&
        notification.direction == ScrollDirection.forward) {
      _followBottom = false;
    } else if (notification is ScrollEndNotification &&
        notification.metrics.extentAfter < _followThreshold) {
      _followBottom = true;
    }
    return false;
  }

  /// 답변이 길어지거나 역질문 창·키보드로 목록이 좁아질 때 마지막 내용을 계속 보여준다.
  bool _handleMetricsChanged(ScrollMetricsNotification notification) {
    if (notification.depth != 0) return false;
    final viewport = notification.metrics.viewportDimension;
    final shrank = viewport < (_lastViewportDimension ?? viewport);
    _lastViewportDimension = viewport;
    if (shrank || widget.viewModel.isGenerating.value) {
      _scrollToBottom();
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    return false;
  }

  void _handleScroll() {
    if (!_scrollController.hasClients) return;
    final next = (_scrollController.offset / 28.0).clamp(0.0, 1.0);
    if ((next - _topBarScrim.value).abs() > 0.01) {
      _topBarScrim.value = next;
    }
  }

  @override
  void dispose() {
    _openingRoute?.removeStatusListener(_startIntroWhenOpened);
    _intro?.dispose();
    _messagesWorker.dispose();
    _scrollController.removeListener(_handleScroll);
    _topBarScrim.dispose();
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom({bool immediate = false}) {
    if (!_followBottom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_followBottom || !_scrollController.hasClients) return;
      final target = _scrollController.position.maxScrollExtent;
      if ((target - _scrollController.offset).abs() < 2) return;
      if (immediate) {
        _scrollController.jumpTo(target);
        // 화면 밖 항목 높이가 확정된 다음 프레임에 실제 맨 아래로 한 번 더 맞춘다.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_scrollController.hasClients) return;
          final settled = _scrollController.position.maxScrollExtent;
          if ((settled - _scrollController.offset).abs() >= 2) {
            _scrollController.jumpTo(settled);
          }
        });
      } else {
        // 같은 곳으로 이미 내려가는 중이면 그대로 둔다. 매번 다시 시작하면 끝에 닿지 못한다.
        if (_followTarget == target) return;
        _followTarget = target;
        _scrollController
            .animateTo(
              target,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
            )
            .whenComplete(() {
              if (_followTarget == target) _followTarget = null;
            });
      }
    });
  }

  @override
  void reassemble() {
    super.reassemble();
    _scrollController.removeListener(_handleScroll);
    _scrollController.addListener(_handleScroll);
  }

  Future<void> _submit([String? preset]) async {
    final text = (preset ?? _inputController.text).trim();
    if (text.isEmpty || widget.viewModel.isGenerating.value) return;
    HapticFeedback.lightImpact();
    if (preset == null) {
      _inputController.clear();
    }
    await widget.viewModel.sendMessage(text);
  }

  Future<void> _handleReportError(AiChatMessage message) async {
    final reported = await showAiErrorReportSheet(
      context,
      onSubmit: (reason, comment) => widget.viewModel.reportAssistantMessage(
        messageId: message.id,
        reason: reason,
        comment: comment,
      ),
    );
    if (!reported || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('오류 제보가 접수되었어요. 개선에 참고할게요.'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
  }

  Future<void> _selectSuggestion(AiSuggestion suggestion) async {
    if (widget.viewModel.isGenerating.value) return;
    HapticFeedback.lightImpact();
    await widget.viewModel.selectSuggestion(suggestion);
  }

  Future<void> _openDebugLocationSheet() async {
    if (!kDebugMode) return;
    HapticFeedback.lightImpact();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => AiDebugLocationSheet(viewModel: widget.viewModel),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final titleColor = UpcomingDepartureColors.title(context);
    // 접은 iPhone Duo처럼 상태바 옆 좁은 자리에 놓이면 버튼 폭을 줄여 제목 자리를 남긴다.
    final barWidth = StatusBarRowScope.widthOf(context);
    final isNarrowBar = barWidth != null && barWidth < 340;
    final actionStyle = isNarrowBar
        ? IconButton.styleFrom(
            minimumSize: const Size(40, 48),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          )
        : null;

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      extendBodyBehindAppBar: true,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(kToolbarHeight),
        child: AiIntroReveal(
          intro: _intro,
          begin: 2.5,
          end: 2.9,
          child: ValueListenableBuilder<double>(
            valueListenable: _topBarScrim,
            builder: (context, scrim, _) => AppTopBar(
              centerTitle: false,
              backgroundColor: theme.scaffoldBackgroundColor.withValues(
                alpha: scrim * (isDark ? 0.86 : 0.82),
              ),
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              scrolledUnderElevation: 0,
              systemOverlayStyle: isDark
                  ? SystemUiOverlayStyle.light
                  : SystemUiOverlayStyle.dark,
              leadingWidth: isNarrowBar ? 44 : null,
              leading: IconButton(
                icon: Icon(
                  PhosphorIconsRegular.caretLeft,
                  color: titleColor,
                  size: 20,
                ),
                onPressed: () => Get.back(),
              ),
              title: AiEngineSelector(viewModel: widget.viewModel),
              actions: [
                if (kDebugMode)
                  Obx(() {
                    final hasMock =
                        widget.viewModel.debugLocationLabel.value != null;
                    return IconButton(
                      style: actionStyle,
                      tooltip: '디버그 위치 설정',
                      icon: Icon(
                        hasMock
                            ? PhosphorIconsFill.mapPin
                            : PhosphorIconsRegular.mapPin,
                        size: 20,
                        color: hasMock
                            ? const Color(0xFF2563EB)
                            : UpcomingDepartureColors.secondary(context),
                      ),
                      onPressed: _openDebugLocationSheet,
                    );
                  }),
                Obx(() {
                  final quota = widget.viewModel.dailyQuota.value;
                  final hasTrash = widget.viewModel.messages.isNotEmpty;
                  return AiQuotaCounterSlot(
                    quota: quota,
                    padding: EdgeInsets.only(right: hasTrash ? 4 : 16),
                  );
                }),
                Obx(
                  () => widget.viewModel.messages.isEmpty
                      ? const SizedBox.shrink()
                      : IconButton(
                          style: actionStyle,
                          tooltip: '대화 지우기',
                          icon: Icon(
                            PhosphorIconsRegular.trash,
                            size: 20,
                            color: UpcomingDepartureColors.secondary(context),
                          ),
                          onPressed: () {
                            HapticFeedback.lightImpact();
                            widget.viewModel.clearConversation();
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: AiAuroraBackdrop(
                  viewModel: widget.viewModel,
                  inputController: _inputController,
                  afterglow: widget.afterglow,
                  entrance:
                      _backdropEntrance ?? const Duration(milliseconds: 1300),
                ),
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                Expanded(
                  child: Obx(() {
                    final items = widget.viewModel.messages;
                    final isEmpty = items.isEmpty;
                    final Widget content = isEmpty
                        ? _EmptyState(
                            key: const ValueKey('empty_state'),
                            intro: _intro,
                          )
                        : NotificationListener<ScrollMetricsNotification>(
                            key: const ValueKey('chat_list_follow'),
                            onNotification: _handleMetricsChanged,
                            child: NotificationListener<ScrollNotification>(
                              onNotification: _handleScrollNotification,
                              child: ListView.separated(
                                key: const ValueKey('chat_list'),
                                controller: _scrollController,
                                padding: const EdgeInsets.fromLTRB(
                                  20,
                                  12,
                                  20,
                                  16,
                                ),
                                itemCount: items.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 12),
                                itemBuilder: (context, index) {
                                  final item = items[index];
                                  Future<void> reverse(
                                    AiShuttleJourneyCard card,
                                  ) => widget.viewModel.reverseShuttleCard(
                                    messageId: item.id,
                                    card: card,
                                  );
                                  if (item.role == AiMessageRole.user) {
                                    return _MessageBubble(
                                      key: ValueKey(item.id),
                                      message: item,
                                      // 처음 그릴 때만 true라서, 스크롤로 다시 만들어져도 등장 효과가 반복되지 않는다.
                                      animateEntrance: _seenUserMessageIds.add(
                                        item.id,
                                      ),
                                      onReverseShuttle: reverse,
                                    );
                                  }
                                  return Obx(
                                    () => _AssistantMessage(
                                      key: ValueKey(item.id),
                                      message: item,
                                      isReported: widget
                                          .viewModel
                                          .reportedMessageIds
                                          .contains(item.id),
                                      onReport: () => _handleReportError(item),
                                      onReverseShuttle: reverse,
                                      onGrow: _scrollToBottom,
                                    ),
                                  );
                                },
                              ),
                            ),
                          );

                    return AnimatedSwitcher(
                      duration: const Duration(milliseconds: 360),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      layoutBuilder: (currentChild, previousChildren) {
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            ...previousChildren,
                            if (currentChild != null) currentChild,
                          ],
                        );
                      },
                      transitionBuilder: (child, animation) {
                        if (child.key == const ValueKey('empty_state')) {
                          // 메시지 전송 파동과 같은 방향(위쪽)으로 자연스럽게 떠올라 사라진다.
                          final slide = Tween<Offset>(
                            begin: const Offset(0, -0.07),
                            end: Offset.zero,
                          ).animate(animation);
                          return FadeTransition(
                            opacity: animation,
                            child: SlideTransition(
                              position: slide,
                              child: child,
                            ),
                          );
                        }
                        return FadeTransition(opacity: animation, child: child);
                      },
                      child: content,
                    );
                  }),
                ),
                Obx(() {
                  final clarification =
                      widget.viewModel.pendingClarification.value;
                  final busy = widget.viewModel.isGenerating.value;
                  return AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.bottomCenter,
                    child:
                        (clarification == null ||
                            clarification.suggestions.isEmpty ||
                            busy)
                        ? const SizedBox.shrink()
                        : _ClarificationTray(
                            clarification: clarification,
                            onSelect: _selectSuggestion,
                            onSwitchOrigin: clarification.alternate != null
                                ? () {
                                    HapticFeedback.selectionClick();
                                    widget.viewModel
                                        .switchClarificationOrigin();
                                  }
                                : null,
                            onDismiss: () {
                              HapticFeedback.lightImpact();
                              widget.viewModel.dismissClarification();
                            },
                          ),
                  );
                }),
                Obx(() {
                  final exhausted = widget.viewModel.isQuotaExhausted;
                  final hasFallback = widget.viewModel.supportsOnDeviceFallback;
                  return AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.bottomCenter,
                    child: exhausted
                        ? _QuotaExhaustedNotice(onDeviceFallback: hasFallback)
                        : const SizedBox.shrink(),
                  );
                }),
                AiIntroReveal(
                  intro: _intro,
                  begin: 2.7,
                  end: 3.2,
                  rise: 46,
                  // 보내기·중지 버튼은 입력창의 일부로 보아 눌러도 키보드를 내리지 않는다.
                  child: TextFieldTapRegion(
                    child: _InputBar(
                      controller: _inputController,
                      viewModel: widget.viewModel,
                      onSubmit: _submit,
                      onStop: () {
                        HapticFeedback.lightImpact();
                        widget.viewModel.stopGeneration();
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (_intro case final intro?)
            Positioned.fill(child: AiFirstVisitIntroLayer(intro: intro)),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({super.key, this.intro});

  final AiFirstVisitIntro? intro;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final gradientColors = isDark
        ? const [Color(0xFFFF7A70), Color(0xFFE86AA0), Color(0xFFC084FC)]
        : const [Color(0xFFCC1F26), Color(0xFFDB3A5E), Color(0xFF9333EA)];

    return CustomScrollView(
      physics: const NeverScrollableScrollPhysics(),
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Spacer(flex: 3),
                AiIntroLogo(intro: intro, child: const HotongAiLogo(size: 32)),
                const SizedBox(height: 16),
                AiIntroReveal(
                  intro: intro,
                  begin: 2.6,
                  end: 3.0,
                  rise: 14,
                  child: ShaderMask(
                    blendMode: BlendMode.srcIn,
                    shaderCallback: (bounds) => LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: gradientColors,
                    ).createShader(bounds),
                    child: const Text(
                      '안녕하세요',
                      style: TextStyle(
                        fontSize: 30,
                        height: 1.25,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.5,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                AiIntroReveal(
                  intro: intro,
                  begin: 2.72,
                  end: 3.12,
                  rise: 14,
                  child: Text(
                    '무엇을 도와드릴까요?',
                    style: TextStyle(
                      fontSize: 26,
                      height: 1.32,
                      fontWeight: FontWeight.w500,
                      letterSpacing: -0.4,
                      color: secondaryColor,
                    ),
                  ),
                ),
                const Spacer(flex: 4),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 새로 만들어지는 답변을 뭉텅이 대신 짧게 흘려 보여준다.
///
/// 생각 과정이 접힌 뒤 글을 채우고, 글이 끝나면 카드를 띄운다. 이미 끝난 답변은
/// 스크롤로 다시 그려져도 효과 없이 바로 보여준다.
class _AssistantMessage extends StatefulWidget {
  const _AssistantMessage({
    super.key,
    required this.message,
    required this.onReverseShuttle,
    required this.onGrow,
    this.isReported = false,
    this.onReport,
  });

  final AiChatMessage message;
  final Future<void> Function(AiShuttleJourneyCard card) onReverseShuttle;
  final VoidCallback onGrow;
  final bool isReported;
  final VoidCallback? onReport;

  @override
  State<_AssistantMessage> createState() => _AssistantMessageState();
}

class _AssistantMessageState extends State<_AssistantMessage>
    with SingleTickerProviderStateMixin {
  /// 마지막으로 받은 글까지 이 시간 안에 모두 보여준다.
  static const _catchUpSeconds = 0.34;
  static const _minCharsPerSecond = 160.0;

  late final Ticker _ticker = createTicker(_onTick);
  late final bool _isLive = widget.message.isThinking;
  late double _shown = _isLive ? 0 : widget.message.text.length.toDouble();
  double _charsPerSecond = _minCharsPerSecond;
  double _holdSeconds = 0;
  Duration _lastElapsed = Duration.zero;

  bool get _isRevealing => _shown < widget.message.text.length;

  @override
  void didUpdateWidget(covariant _AssistantMessage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final text = widget.message.text;
    if (text == oldWidget.message.text) return;

    final shownText = oldWidget.message.text.substring(
      0,
      math.min(_shown.floor(), oldWidget.message.text.length),
    );
    // 검증에서 본문이 바뀌었거나 오류·동작 줄이기면 흘리지 않고 바로 보여준다.
    if (!_isLive ||
        widget.message.isError ||
        !text.startsWith(shownText) ||
        MediaQuery.disableAnimationsOf(context)) {
      _shown = text.length.toDouble();
      _ticker.stop();
      return;
    }
    if (oldWidget.message.text.isEmpty) {
      _holdSeconds =
          AiThinkingSection.collapseDuration.inMicroseconds /
          Duration.microsecondsPerSecond;
    }
    _charsPerSecond = math.max(
      _minCharsPerSecond,
      (text.length - _shown) / _catchUpSeconds,
    );
    if (!_ticker.isActive) {
      _lastElapsed = Duration.zero;
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    final dt =
        (elapsed - _lastElapsed).inMicroseconds /
        Duration.microsecondsPerSecond;
    _lastElapsed = elapsed;
    if (_holdSeconds > 0) {
      _holdSeconds -= dt;
      return;
    }
    setState(() {
      _shown = math.min(
        _shown + _charsPerSecond * dt,
        widget.message.text.length.toDouble(),
      );
    });
    if (!_isRevealing) _ticker.stop();
    widget.onGrow();
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  /// 앞에서부터 보이는 만큼 자른다. 반쪽 이모지와 닫히지 않은 굵은 글씨 표시는 드러내지 않는다.
  String _visibleText() {
    final text = widget.message.text;
    if (!_isRevealing) return text;
    var end = _shown.floor();
    if (end > 0 && (text.codeUnitAt(end - 1) & 0xFC00) == 0xD800) end--;
    final visible = text.substring(0, end).replaceFirst(RegExp(r'\*+$'), '');
    return '**'.allMatches(visible).length.isOdd ? '$visible**' : visible;
  }

  @override
  Widget build(BuildContext context) => _MessageBubble(
    message: widget.message,
    visibleText: _visibleText(),
    showTrailingCards: !_isRevealing,
    animateEntrance: _isLive,
    isReported: widget.isReported,
    onReport: widget.onReport,
    onReverseShuttle: widget.onReverseShuttle,
  );
}

/// 나타날 때 한 번만 살짝 떠오른다. [animate]는 처음 만들어질 때의 값만 쓴다.
class _Entrance extends StatefulWidget {
  const _Entrance({
    super.key,
    required this.animate,
    required this.duration,
    required this.offset,
    required this.child,
  });

  final bool animate;
  final Duration duration;
  final double offset;
  final Widget child;

  @override
  State<_Entrance> createState() => _EntranceState();
}

class _EntranceState extends State<_Entrance> {
  late final double _begin = widget.animate ? 0 : 1;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: _begin, end: 1),
    duration: widget.duration,
    curve: Curves.easeOutCubic,
    builder: (context, value, child) => Opacity(
      opacity: value,
      child: Transform.translate(
        offset: Offset(0, (1 - value) * widget.offset),
        child: child,
      ),
    ),
    child: widget.child,
  );
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    super.key,
    required this.message,
    required this.onReverseShuttle,
    required this.animateEntrance,
    this.visibleText,
    this.showTrailingCards = true,
    this.isReported = false,
    this.onReport,
  });

  final AiChatMessage message;

  /// 새 말풍선·카드가 떠오르는 효과를 줄지 여부.
  final bool animateEntrance;

  /// 지금까지 보여줄 본문. null이면 전체를 보여준다.
  final String? visibleText;
  final bool showTrailingCards;
  final bool isReported;
  final VoidCallback? onReport;
  final Future<void> Function(AiShuttleJourneyCard card) onReverseShuttle;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == AiMessageRole.user;
    final titleColor = UpcomingDepartureColors.title(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenWidth = MediaQuery.sizeOf(context).width;

    if (isUser) {
      return _Entrance(
        animate: animateEntrance,
        duration: const Duration(milliseconds: 260),
        offset: 10,
        child: Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: screenWidth * 0.78),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: titleColor,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text(
                message.text,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.45,
                  color: isDark ? const Color(0xFF16181D) : Colors.white,
                  fontFeatures: tabularFigures,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final errorBg = isDark ? const Color(0xFF3A1D1B) : const Color(0xFFFDECEA);
    final errorFg = isDark ? const Color(0xFFFF8A80) : const Color(0xFFB42318);
    final bodyStyle = TextStyle(
      fontSize: 15,
      height: 1.55,
      color: message.isError ? errorFg : titleColor,
      fontFeatures: tabularFigures,
    );

    final showThinking = message.isThinking || message.steps.isNotEmpty;
    final parsed = message.isError
        ? null
        : parseAiInlineCardSegments(visibleText ?? message.text, message.cards);
    final trailingCards = showTrailingCards
        ? (parsed?.trailingCards ?? const <AiInfoCard>[])
        : const <AiInfoCard>[];

    MarkdownStyleSheet buildMarkdownStyleSheet() => MarkdownStyleSheet(
      p: bodyStyle,
      listBullet: bodyStyle,
      strong: bodyStyle.copyWith(fontWeight: FontWeight.w600),
      h1: bodyStyle.copyWith(fontSize: 17, fontWeight: FontWeight.w600),
      h2: bodyStyle.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
      h3: bodyStyle.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
      blockSpacing: 8,
      listIndent: 16,
    );

    Widget buildCardBox(AiInfoCard card) {
      // 같은 종류 중 몇 번째인지로 구분해, 방향을 뒤집어도 같은 카드로 이어진다.
      final slot = aiCardSlotName(card);
      final order = message.cards
          .takeWhile((c) => !identical(c, card))
          .where((c) => aiCardSlotName(c) == slot)
          .length;
      return _Entrance(
        key: ValueKey('card_${slot}_$order'),
        animate: animateEntrance,
        duration: const Duration(milliseconds: 220),
        offset: 6,
        child: SizedBox(
          width: double.infinity,
          child: AiInfoCardView(card: card, onReverseShuttle: onReverseShuttle),
        ),
      );
    }

    final hasVisibleContent = message.isError
        ? message.text.isNotEmpty
        : (parsed!.segments.isNotEmpty || trailingCards.isNotEmpty);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showThinking) ...[
          AiThinkingSection(
            isThinking: message.isThinking,
            steps: message.steps,
            startedAt: message.thinkingStartedAt,
            duration: message.thinkingDuration,
          ),
          if (hasVisibleContent) const SizedBox(height: 8),
        ],
        if (message.isError && message.text.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: errorBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(message.text, style: bodyStyle),
          )
        else if (parsed != null) ...[
          for (final (idx, segment) in parsed.segments.indexed) ...[
            if (idx > 0)
              SizedBox(height: segment is AiInlineCardSegment ? 10 : 12),
            switch (segment) {
              AiInlineTextSegment(:final text) => Padding(
                padding: const EdgeInsets.only(right: 8),
                child: MarkdownBody(
                  data: text,
                  softLineBreak: true,
                  styleSheet: buildMarkdownStyleSheet(),
                ),
              ),
              AiInlineCardSegment(:final card) => buildCardBox(card),
            },
          ],
          if (trailingCards.isNotEmpty) ...[
            if (parsed.segments.isNotEmpty) const SizedBox(height: 12),
            for (var i = 0; i < trailingCards.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              buildCardBox(trailingCards[i]),
            ],
          ],
        ],
        if (!message.isThinking &&
            !message.isError &&
            !message.keepOnDevice &&
            showTrailingCards &&
            hasVisibleContent &&
            onReport != null) ...[
          const SizedBox(height: 8),
          _ReportErrorAction(isReported: isReported, onTap: onReport!),
        ],
      ],
    );
  }
}

class _ReportErrorAction extends StatelessWidget {
  const _ReportErrorAction({required this.isReported, required this.onTap});

  final bool isReported;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final mutedColor = UpcomingDepartureColors.muted(context);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: isReported ? null : onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isReported
                    ? PhosphorIconsFill.checkCircle
                    : PhosphorIconsRegular.flag,
                size: 13,
                color: mutedColor.withValues(alpha: isReported ? 0.7 : 0.85),
              ),
              const SizedBox(width: 4),
              Text(
                isReported ? '제보됨' : '오류 제보',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w500,
                  color: mutedColor.withValues(alpha: isReported ? 0.7 : 0.85),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClarificationTray extends StatelessWidget {
  const _ClarificationTray({
    required this.clarification,
    required this.onSelect,
    required this.onDismiss,
    this.onSwitchOrigin,
  });

  final AiClarification clarification;
  final ValueChanged<AiSuggestion> onSelect;
  final VoidCallback onDismiss;
  final VoidCallback? onSwitchOrigin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final mutedColor = UpcomingDepartureColors.muted(context);
    final cardColor = AiChatSurface.solid(context);
    final hairline = UpcomingDepartureColors.hairline(context);
    final isDark = theme.brightness == Brightness.dark;
    final chipBg = AiChatSurface.inset(context);
    final hasQuestion = clarification.question.trim().isNotEmpty;
    final hasLocationBadge = clarification.locationBadge != null;
    final hasSwitch =
        clarification.switchLabel != null && onSwitchOrigin != null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(AiChatSurface.radius),
          border: Border.all(color: AiChatSurface.border(context)),
          boxShadow: isDark
              ? null
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 12,
                    offset: const Offset(0, -2),
                  ),
                ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasLocationBadge || hasSwitch) ...[
              Row(
                children: [
                  if (hasLocationBadge)
                    Flexible(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            PhosphorIconsRegular.mapPin,
                            size: 14,
                            color: secondaryColor,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              clarification.locationBadge!,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: secondaryColor,
                                fontFeatures: tabularFigures,
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    const Spacer(),
                  if (hasLocationBadge && hasSwitch) const Spacer(),
                  if (hasSwitch)
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: onSwitchOrigin,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Text(
                          clarification.switchLabel!,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: secondaryColor,
                          ),
                        ),
                      ),
                    ),
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      tooltip: '닫기',
                      icon: Icon(
                        PhosphorIconsRegular.x,
                        size: 18,
                        color: mutedColor,
                      ),
                      onPressed: onDismiss,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                hasQuestion ? clarification.question : '아래에서 바로 선택하세요',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: hasQuestion ? titleColor : mutedColor,
                ),
              ),
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Text(
                      hasQuestion ? clarification.question : '아래에서 바로 선택하세요',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: hasQuestion ? titleColor : mutedColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      tooltip: '닫기',
                      icon: Icon(
                        PhosphorIconsRegular.x,
                        size: 18,
                        color: mutedColor,
                      ),
                      onPressed: onDismiss,
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final chip in clarification.suggestions)
                    Material(
                      color: chipBg,
                      borderRadius: BorderRadius.circular(16),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(16),
                        onTap: () => onSelect(chip),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: hairline),
                          ),
                          child: Text(
                            chip.label,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: titleColor,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.viewModel,
    required this.onSubmit,
    required this.onStop,
  });

  final TextEditingController controller;
  final AiChatViewModel viewModel;
  final VoidCallback onSubmit;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final mutedColor = UpcomingDepartureColors.muted(context);
    final cardColor = AiChatSurface.solid(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 8 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Obx(() {
            final busy = viewModel.isGenerating.value;
            return ValueListenableBuilder<TextEditingValue>(
              valueListenable: controller,
              builder: (context, value, child) {
                final hasText = value.text.trim().isNotEmpty;
                final energized = busy || hasText;
                final borderColor = busy
                    ? (isDark
                          ? const Color(0xFFD77BC4).withValues(alpha: 0.42)
                          : const Color(0xFFB0408F).withValues(alpha: 0.34))
                    : hasText
                    ? (isDark
                          ? const Color(0xFFE07BA8).withValues(alpha: 0.28)
                          : const Color(0xFFB8407F).withValues(alpha: 0.24))
                    : (isDark
                          ? Colors.white.withValues(alpha: 0.1)
                          : const Color(0xFFB8407F).withValues(alpha: 0.14));

                return AnimatedContainer(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  constraints: const BoxConstraints(minHeight: 52),
                  decoration: BoxDecoration(
                    color: cardColor,
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(color: borderColor),
                    boxShadow: isDark
                        ? (energized
                              ? [
                                  BoxShadow(
                                    color: const Color(
                                      0xFFA84A9C,
                                    ).withValues(alpha: busy ? 0.22 : 0.14),
                                    blurRadius: busy ? 24 : 18,
                                    offset: const Offset(0, 4),
                                  ),
                                ]
                              : null)
                        : [
                            BoxShadow(
                              color:
                                  (busy
                                          ? const Color(0xFFA84A9C)
                                          : const Color(0xFFB8407F))
                                      .withValues(
                                        alpha: busy
                                            ? 0.16
                                            : (hasText ? 0.12 : 0.08),
                                      ),
                              blurRadius: busy ? 26 : 20,
                              offset: const Offset(0, 6),
                            ),
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.04),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                  ),
                  child: child,
                );
              },
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: controller,
                      minLines: 1,
                      maxLines: 4,
                      maxLength: 200,
                      maxLengthEnforcement: MaxLengthEnforcement.enforced,
                      buildCounter:
                          (
                            context, {
                            required currentLength,
                            required isFocused,
                            required maxLength,
                          }) {
                            if (maxLength == null || currentLength < 170) {
                              return null;
                            }
                            return Padding(
                              padding: const EdgeInsets.only(
                                right: 8,
                                bottom: 8,
                              ),
                              child: Text(
                                '$currentLength/$maxLength',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: currentLength >= maxLength
                                      ? const Color(0xFFDC2626)
                                      : mutedColor,
                                ),
                              ),
                            );
                          },
                      textInputAction: TextInputAction.send,
                      onTapOutside: (_) =>
                          FocusManager.instance.primaryFocus?.unfocus(),
                      onSubmitted: (_) => onSubmit(),
                      style: TextStyle(fontSize: 15, color: titleColor),
                      decoration: InputDecoration(
                        hintText: '호통 AI에게 물어보기',
                        hintStyle: TextStyle(fontSize: 15, color: mutedColor),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: const EdgeInsets.fromLTRB(
                          20,
                          15,
                          8,
                          15,
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(6),
                    child: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: controller,
                      builder: (context, value, _) {
                        final hasText = value.text.trim().isNotEmpty;
                        return Obx(() {
                          final busy = viewModel.isGenerating.value;
                          final isActive = busy || hasText;
                          final buttonBg = isActive
                              ? titleColor
                              : (isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : Colors.black.withValues(alpha: 0.06));
                          final iconColor = isActive
                              ? (isDark
                                    ? const Color(0xFF16181D)
                                    : Colors.white)
                              : mutedColor;

                          return Tooltip(
                            message: busy ? '응답 중지' : '보내기',
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              curve: Curves.easeOutCubic,
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: buttonBg,
                                shape: BoxShape.circle,
                              ),
                              child: Material(
                                color: Colors.transparent,
                                shape: const CircleBorder(),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: busy
                                      ? onStop
                                      : (hasText ? onSubmit : null),
                                  child: Icon(
                                    busy
                                        ? PhosphorIconsFill.stop
                                        : PhosphorIconsBold.arrowUp,
                                    size: busy ? 16 : 19,
                                    color: iconColor,
                                  ),
                                ),
                              ),
                            ),
                          );
                        });
                      },
                    ),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 8),
          Text(
            '호통 AI는 틀릴 수 있어요. 중요한 시간표는 직접 확인해 주세요.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              height: 1.3,
              color: mutedColor.withValues(alpha: 0.78),
            ),
          ),
        ],
      ),
    );
  }
}

class _QuotaExhaustedNotice extends StatelessWidget {
  const _QuotaExhaustedNotice({required this.onDeviceFallback});

  final bool onDeviceFallback;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = onDeviceFallback
        ? UpcomingDepartureColors.secondary(context)
        : (isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626));

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: UpcomingDepartureColors.card(context),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: UpcomingDepartureColors.hairline(context)),
        ),
        child: Row(
          children: [
            Icon(
              onDeviceFallback
                  ? PhosphorIconsRegular.deviceMobile
                  : PhosphorIconsRegular.clockCountdown,
              size: 14,
              color: accent,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                onDeviceFallback
                    ? '일일 한도 초과로 온디바이스 AI로 전환됐어요'
                    : '오늘 AI 질문 한도를 모두 사용했어요 · 자정 초기화',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: accent,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
