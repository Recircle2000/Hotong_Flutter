import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/ai/widgets/ai_debug_location_sheet.dart';
import 'package:hsro/features/ai/widgets/ai_info_cards.dart';
import 'package:hsro/features/ai/widgets/ai_thinking_section.dart';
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

  @override
  void initState() {
    super.initState();
    widget.viewModel.ensureInitialized();
    unawaited(widget.viewModel.refreshNearbyPlace());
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
          if (kDebugMode)
            Obx(() {
              final hasMock = widget.viewModel.debugLocationLabel.value != null;
              return IconButton(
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
              final nearby = widget.viewModel.nearbyPlace.value;
              if (items.isEmpty) {
                return _EmptyState(
                  quickPrompts: widget.viewModel.quickPrompts,
                  nearbyPlace: nearby,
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
                    onReverseShuttle: (card) => widget.viewModel
                        .reverseShuttleCard(messageId: item.id, card: card),
                  );
                },
              );
            }),
          ),
          Obx(() {
            final clarification = widget.viewModel.pendingClarification.value;
            final busy = widget.viewModel.isGenerating.value;
            return AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              alignment: Alignment.bottomCenter,
              child: (clarification == null ||
                      clarification.suggestions.isEmpty ||
                      busy)
                  ? const SizedBox.shrink()
                  : _ClarificationTray(
                      clarification: clarification,
                      onSelect: _selectSuggestion,
                      onSwitchOrigin: clarification.alternate != null
                          ? () {
                              HapticFeedback.selectionClick();
                              widget.viewModel.switchClarificationOrigin();
                            }
                          : null,
                      onDismiss: () {
                        HapticFeedback.lightImpact();
                        widget.viewModel.dismissClarification();
                      },
                    ),
            );
          }),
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
    this.nearbyPlace,
  });

  final List<String> quickPrompts;
  final AiNearbyPlace? nearbyPlace;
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
        const SizedBox(height: 20),
        if (nearbyPlace != null) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: cardColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: hairline),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    PhosphorIconsRegular.mapPin,
                    size: 13,
                    color: secondaryColor,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '현재 위치 · ${nearbyPlace!.badgeText}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: secondaryColor,
                      fontFeatures: tabularFigures,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
        ] else
          const SizedBox(height: 4),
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
    required this.onReverseShuttle,
  });

  final AiChatMessage message;
  final Future<void> Function(AiShuttleJourneyCard card) onReverseShuttle;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == AiMessageRole.user;
    final titleColor = UpcomingDepartureColors.title(context);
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
          AiThinkingSection(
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
      ],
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
    final cardColor = UpcomingDepartureColors.card(context);
    final hairline = UpcomingDepartureColors.hairline(context);
    final isDark = theme.brightness == Brightness.dark;
    final chipBg = theme.scaffoldBackgroundColor;
    final hasQuestion = clarification.question.trim().isNotEmpty;
    final hasLocationBadge = clarification.locationBadge != null;
    final hasSwitch =
        clarification.switchLabel != null && onSwitchOrigin != null;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
        decoration: BoxDecoration(
          color: cardColor,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: hairline),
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
                            size: 13,
                            color: secondaryColor,
                          ),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              clarification.locationBadge!,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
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
                      borderRadius: BorderRadius.circular(10),
                      onTap: onSwitchOrigin,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        child: Text(
                          clarification.switchLabel!,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: secondaryColor,
                          ),
                        ),
                      ),
                    ),
                  SizedBox(
                    width: 26,
                    height: 26,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      tooltip: '닫기',
                      icon: Icon(Icons.close, size: 17, color: mutedColor),
                      onPressed: onDismiss,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                hasQuestion ? clarification.question : '아래에서 바로 선택하세요',
                style: TextStyle(
                  fontSize: 14,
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
                        fontSize: 13.5,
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
                      icon: Icon(Icons.close, size: 17, color: mutedColor),
                      onPressed: onDismiss,
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 10),
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final chip in clarification.suggestions)
                    Material(
                      color: chipBg,
                      borderRadius: BorderRadius.circular(20),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () => onSelect(chip),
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
