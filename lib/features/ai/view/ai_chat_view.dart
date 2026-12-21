import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/ai/widgets/ai_info_cards.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/shared/widgets/app_top_bar.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

class AiChatView extends StatefulWidget {
  const AiChatView({super.key, required this.viewModel});

  final AiChatViewModel viewModel;

  @override
  State<AiChatView> createState() => _AiChatViewState();
}

class _AiChatViewState extends State<AiChatView> {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  late final Worker _messagesWorker;

  static const _quickPrompts = [
    '곧 출발하는 셔틀 알려줘',
    '곧 출발하는 시내버스 알려줘',
    '다음 1호선 지하철 언제야?',
    '오늘 캠퍼스 날씨랑 비 소식 알려줘',
  ];

  @override
  void initState() {
    super.initState();
    widget.viewModel.ensureInitialized();
    _messagesWorker = ever<List<AiChatMessage>>(
      widget.viewModel.messages,
      (_) => _scrollToBottom(),
    );
  }

  @override
  void dispose() {
    _messagesWorker.dispose();
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      final target = _scrollController.position.maxScrollExtent;
      if ((target - _scrollController.offset).abs() < 2) return;
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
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

  Future<void> _selectSuggestion(AiSuggestion suggestion) async {
    if (widget.viewModel.isGenerating.value) return;
    HapticFeedback.lightImpact();
    await widget.viewModel.selectSuggestion(suggestion);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleColor = UpcomingDepartureColors.title(context);
    final mutedColor = UpcomingDepartureColors.muted(context);

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppTopBar(
        centerTitle: false,
        backgroundColor: theme.scaffoldBackgroundColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios, color: titleColor, size: 20),
          onPressed: () => Get.back(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '호통 AI',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: titleColor,
              ),
            ),
            Text(
              '기기 내 AI · 서버 전송 없음',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: mutedColor,
              ),
            ),
          ],
        ),
        actions: [
          Obx(
            () => widget.viewModel.messages.isEmpty
                ? const SizedBox.shrink()
                : IconButton(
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
      body: Column(
        children: [
          Expanded(
            child: Obx(() {
              final items = widget.viewModel.messages;
              if (items.isEmpty) {
                return _EmptyState(
                  quickPrompts: _quickPrompts,
                  onSelect: _submit,
                );
              }
              return ListView.separated(
                controller: _scrollController,
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(height: 12),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return _MessageBubble(
                    key: ValueKey(item.id),
                    message: item,
                    onSelectSuggestion: _selectSuggestion,
                    onReverseShuttle: (card) => widget.viewModel
                        .reverseShuttleCard(messageId: item.id, card: card),
                  );
                },
              );
            }),
          ),
          _InputBar(
            controller: _inputController,
            viewModel: widget.viewModel,
            onSubmit: _submit,
            onStop: () {
              HapticFeedback.lightImpact();
              widget.viewModel.stopGeneration();
            },
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.quickPrompts,
    required this.onSelect,
  });

  final List<String> quickPrompts;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final cardColor = UpcomingDepartureColors.card(context);
    final hairline = UpcomingDepartureColors.hairline(context);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 48, 20, 24),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: cardColor,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: hairline),
            ),
            child: Icon(
              PhosphorIconsRegular.chatCircleText,
              size: 22,
              color: titleColor,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          '무엇을 찾아볼까요?',
          style: TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w600,
            color: titleColor,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '기기 안에서 바로 답변하고, 셔틀·시내버스·지하철·날씨·공지 정보를 함께 확인합니다.',
          style: TextStyle(
            fontSize: 14,
            height: 1.5,
            color: secondaryColor,
          ),
        ),
        const SizedBox(height: 24),
        for (final prompt in quickPrompts) ...[
          Material(
            color: cardColor,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => onSelect(prompt),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: hairline),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        prompt,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: titleColor,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right,
                      size: 18,
                      color: UpcomingDepartureColors.muted(context),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _MessageBubble extends StatelessWidget {
  const _MessageBubble({
    super.key,
    required this.message,
    required this.onSelectSuggestion,
    required this.onReverseShuttle,
  });

  final AiChatMessage message;
  final ValueChanged<AiSuggestion> onSelectSuggestion;
  final Future<void> Function(AiShuttleJourneyCard card) onReverseShuttle;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == AiMessageRole.user;
    final titleColor = UpcomingDepartureColors.title(context);
    final cardColor = UpcomingDepartureColors.card(context);
    final hairline = UpcomingDepartureColors.hairline(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenWidth = MediaQuery.sizeOf(context).width;

    if (isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: screenWidth * 0.78),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            decoration: BoxDecoration(
              color: titleColor,
              borderRadius: BorderRadius.circular(20),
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

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showThinking) ...[
          _ThinkingSection(
            isThinking: message.isThinking,
            steps: message.steps,
            startedAt: message.thinkingStartedAt,
            duration: message.thinkingDuration,
          ),
          if (message.text.isNotEmpty) const SizedBox(height: 6),
        ],
        if (message.text.isNotEmpty)
          if (message.isError)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: errorBg,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(message.text, style: bodyStyle),
            )
          else
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: MarkdownBody(
                data: message.text,
                softLineBreak: true,
                styleSheet: MarkdownStyleSheet(
                  p: bodyStyle,
                  listBullet: bodyStyle,
                  strong: bodyStyle.copyWith(fontWeight: FontWeight.w600),
                  h1: bodyStyle.copyWith(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                  h2: bodyStyle.copyWith(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                  h3: bodyStyle.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                  blockSpacing: 8,
                  listIndent: 16,
                ),
              ),
            ),
        if (message.cards.isNotEmpty) ...[
          const SizedBox(height: 12),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: 1),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            builder: (context, value, child) => Opacity(
              opacity: value,
              child: Transform.translate(
                offset: Offset(0, (1 - value) * 6),
                child: child,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < message.cards.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  AiInfoCardView(
                    card: message.cards[i],
                    onReverseShuttle: onReverseShuttle,
                  ),
                ],
              ],
            ),
          ),
        ],
        if (message.suggestions.isNotEmpty) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final chip in message.suggestions)
                Material(
                  color: cardColor,
                  borderRadius: BorderRadius.circular(20),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => onSelectSuggestion(chip),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: hairline),
                      ),
                      child: Text(
                        chip.label,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: titleColor,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _ThinkingSection extends StatefulWidget {
  const _ThinkingSection({
    required this.isThinking,
    required this.steps,
    this.startedAt,
    this.duration,
  });

  final bool isThinking;
  final List<AiThoughtStep> steps;
  final DateTime? startedAt;
  final Duration? duration;

  @override
  State<_ThinkingSection> createState() => _ThinkingSectionState();
}

class _ThinkingSectionState extends State<_ThinkingSection> {
  bool? _userExpanded;
  Timer? _elapsedTimer;

  bool get _isExpanded => _userExpanded ?? widget.isThinking;

  @override
  void initState() {
    super.initState();
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant _ThinkingSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTimer();
    // 생각이 끝나고 답변이 시작되면 사용자가 직접 열지 않은 경우 자동으로 접는다.
    if (oldWidget.isThinking && !widget.isThinking && _userExpanded == null) {
      setState(() {});
    }
  }

  void _syncTimer() {
    if (widget.isThinking && widget.startedAt != null) {
      _elapsedTimer ??= Timer.periodic(
        const Duration(milliseconds: 100),
        (_) {
          if (mounted) setState(() {});
        },
      );
    } else {
      _elapsedTimer?.cancel();
      _elapsedTimer = null;
    }
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    super.dispose();
  }

  String _formatSeconds(Duration? d) {
    if (d == null) return '';
    return '${(d.inMilliseconds / 1000).toStringAsFixed(1)}초';
  }

  String _headerTitle() {
    if (widget.isThinking) {
      final running = widget.steps
          .where((s) => s.status == AiThoughtStatus.running)
          .lastOrNull;
      final base = running?.label ?? '생각하는 중…';
      final startedAt = widget.startedAt;
      if (startedAt == null) return base;
      final elapsed = DateTime.now().difference(startedAt);
      if (elapsed.inMilliseconds < 100) return base;
      return '$base · ${_formatSeconds(elapsed)}';
    }

    final toolCount = widget.steps.where((s) => s.isTool).length;
    final dur = _formatSeconds(widget.duration);
    final base = toolCount > 0 ? '앱 정보 $toolCount건 확인' : '생각 과정';
    return dur.isEmpty ? base : '$base · $dur';
  }

  @override
  Widget build(BuildContext context) {
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final mutedColor = UpcomingDepartureColors.muted(context);
    final hairline = UpcomingDepartureColors.hairline(context);
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final expanded = _isExpanded;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          expanded: expanded,
          label: _headerTitle(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() {
                _userExpanded = !expanded;
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _ThinkingLeadingIndicator(
                    isThinking: widget.isThinking,
                    disableAnimations: disableAnim,
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      _headerTitle(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: secondaryColor,
                        fontFeatures: tabularFigures,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  AnimatedRotation(
                    turns: expanded ? 0.5 : 0,
                    duration: disableAnim
                        ? Duration.zero
                        : const Duration(milliseconds: 180),
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: mutedColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: disableAnim
              ? Duration.zero
              : const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          alignment: Alignment.topLeft,
          child: expanded && widget.steps.isNotEmpty
              ? Container(
                  margin: const EdgeInsets.only(top: 4, bottom: 2, left: 6),
                  padding: const EdgeInsets.only(left: 12, top: 2, bottom: 2),
                  decoration: BoxDecoration(
                    border: Border(left: BorderSide(color: hairline, width: 1.5)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < widget.steps.length; i++) ...[
                        if (i > 0) const SizedBox(height: 6),
                        _ThoughtStepRow(
                          step: widget.steps[i],
                          disableAnimations: disableAnim,
                        ),
                      ],
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _ThinkingLeadingIndicator extends StatefulWidget {
  const _ThinkingLeadingIndicator({
    required this.isThinking,
    required this.disableAnimations,
  });

  final bool isThinking;
  final bool disableAnimations;

  @override
  State<_ThinkingLeadingIndicator> createState() =>
      _ThinkingLeadingIndicatorState();
}

class _ThinkingLeadingIndicatorState extends State<_ThinkingLeadingIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _ThinkingLeadingIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (widget.isThinking && !widget.disableAnimations) {
      if (!_pulse.isAnimating) _pulse.repeat(reverse: true);
    } else {
      _pulse.stop();
      _pulse.value = 1;
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isThinking) {
      return Icon(
        PhosphorIconsRegular.checkCircle,
        size: 14,
        color: UpcomingDepartureColors.muted(context),
      );
    }

    final color = UpcomingDepartureColors.secondary(context);
    return FadeTransition(
      opacity: Tween<double>(begin: 0.35, end: 1.0).animate(_pulse),
      child: Container(
        width: 8,
        height: 8,
        margin: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    );
  }
}

class _ThoughtStepRow extends StatefulWidget {
  const _ThoughtStepRow({
    required this.step,
    required this.disableAnimations,
  });

  final AiThoughtStep step;
  final bool disableAnimations;

  @override
  State<_ThoughtStepRow> createState() => _ThoughtStepRowState();
}

class _ThoughtStepRowState extends State<_ThoughtStepRow> {
  bool _showDebug = false;

  String? _formatStepElapsed(Duration? d) {
    if (d == null) return null;
    final ms = d.inMilliseconds;
    if (ms < 1000) return '${ms}ms';
    return '${(ms / 1000).toStringAsFixed(1)}초';
  }

  @override
  Widget build(BuildContext context) {
    final step = widget.step;
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final mutedColor = UpcomingDepartureColors.muted(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final elapsedText = step.status == AiThoughtStatus.running
        ? null
        : _formatStepElapsed(step.elapsed);
    final hasDebug =
        kDebugMode &&
        ((step.debugInput != null && step.debugInput!.isNotEmpty) ||
            (step.debugOutput != null && step.debugOutput!.isNotEmpty));

    final Widget icon = switch (step.status) {
      AiThoughtStatus.running => SizedBox(
        width: 12,
        height: 12,
        child: widget.disableAnimations
            ? Icon(PhosphorIconsRegular.circleDashed, size: 12, color: mutedColor)
            : CircularProgressIndicator(
                strokeWidth: 1.6,
                color: secondaryColor,
              ),
      ),
      AiThoughtStatus.done => Icon(
        PhosphorIconsRegular.check,
        size: 12,
        color: mutedColor,
      ),
      AiThoughtStatus.failed => Icon(
        PhosphorIconsRegular.warningCircle,
        size: 12,
        color: isDark ? const Color(0xFFFF8A80) : const Color(0xFFB42318),
      ),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: hasDebug
              ? () {
                  HapticFeedback.selectionClick();
                  setState(() => _showDebug = !_showDebug);
                }
              : null,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.only(top: 2), child: icon),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            step.label,
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.35,
                              color: step.status == AiThoughtStatus.running
                                  ? UpcomingDepartureColors.title(context)
                                  : secondaryColor,
                            ),
                          ),
                        ),
                        if (elapsedText != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            elapsedText,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.35,
                              color: mutedColor,
                              fontFeatures: tabularFigures,
                            ),
                          ),
                        ],
                        if (hasDebug) ...[
                          const SizedBox(width: 6),
                          Icon(
                            _showDebug
                                ? PhosphorIconsRegular.codeSimple
                                : PhosphorIconsRegular.code,
                            size: 13,
                            color: _showDebug
                                ? UpcomingDepartureColors.title(context)
                                : mutedColor,
                          ),
                        ],
                      ],
                    ),
                    if (step.detail != null && step.detail!.isNotEmpty)
                      Text(
                        step.detail!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.35,
                          color: mutedColor,
                          fontFeatures: tabularFigures,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (hasDebug && _showDebug)
          _DebugPromptBox(
            debugInput: step.debugInput,
            debugOutput: step.debugOutput,
          ),
      ],
    );
  }
}

class _DebugPromptBox extends StatelessWidget {
  const _DebugPromptBox({this.debugInput, this.debugOutput});

  final String? debugInput;
  final String? debugOutput;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF1A1C21) : const Color(0xFFF3F4F6);
    final border = UpcomingDepartureColors.hairline(context);
    final labelColor = UpcomingDepartureColors.muted(context);
    final codeColor = UpcomingDepartureColors.title(context);

    final fullPayload = [
      if (debugInput != null && debugInput!.isNotEmpty)
        '[INPUT]\n$debugInput',
      if (debugOutput != null && debugOutput!.isNotEmpty)
        '[OUTPUT]\n$debugOutput',
    ].join('\n\n');

    return Container(
      margin: const EdgeInsets.only(top: 6, left: 20, bottom: 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'DEBUG PROMPT / PAYLOAD',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  color: labelColor,
                ),
              ),
              const Spacer(),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.selectionClick();
                  Clipboard.setData(ClipboardData(text: fullPayload));
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(PhosphorIconsRegular.copy, size: 12, color: labelColor),
                      const SizedBox(width: 4),
                      Text(
                        '복사',
                        style: TextStyle(fontSize: 10, color: labelColor),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 200),
            child: SingleChildScrollView(
              child: SelectableText(
                fullPayload,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.4,
                  fontFamily: 'monospace',
                  color: codeColor,
                ),
              ),
            ),
          ),
        ],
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
    final cardColor = UpcomingDepartureColors.card(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Container(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 12 + bottomInset),
      decoration: BoxDecoration(
        color: Theme.of(context).scaffoldBackgroundColor,
        border: Border(
          top: BorderSide(color: UpcomingDepartureColors.hairline(context)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: cardColor,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: UpcomingDepartureColors.hairline(context),
                ),
              ),
              child: TextField(
                controller: controller,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => onSubmit(),
                style: TextStyle(fontSize: 15, color: titleColor),
                decoration: InputDecoration(
                  hintText: '질문을 입력하세요',
                  hintStyle: TextStyle(
                    fontSize: 15,
                    color: UpcomingDepartureColors.muted(context),
                  ),
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Obx(() {
            final busy = viewModel.isGenerating.value;
            return SizedBox(
              width: 44,
              height: 44,
              child: Tooltip(
                message: busy ? '응답 중지' : '보내기',
                child: Material(
                  color: titleColor,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: busy ? onStop : onSubmit,
                    child: Icon(
                      busy
                          ? PhosphorIconsFill.stop
                          : PhosphorIconsRegular.paperPlaneTilt,
                      size: busy ? 18 : 20,
                      color: isDark ? const Color(0xFF16181D) : Colors.white,
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}
