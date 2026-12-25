import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

/// AI 응답 상단에 표시되는 접이식 생각 과정 타임라인 및 디버그 프롬프트 뷰어.
class AiThinkingSection extends StatefulWidget {
  const AiThinkingSection({
    super.key,
    required this.isThinking,
    required this.steps,
    this.startedAt,
    this.duration,
  });

  /// 생각 과정이 접히는 시간. 답변은 이 시간이 지난 뒤 나타나야 위로 끌려 올라가지 않는다.
  static const collapseDuration = Duration(milliseconds: 160);

  final bool isThinking;
  final List<AiThoughtStep> steps;
  final DateTime? startedAt;
  final Duration? duration;

  @override
  State<AiThinkingSection> createState() => _AiThinkingSectionState();
}

class _AiThinkingSectionState extends State<AiThinkingSection>
    with SingleTickerProviderStateMixin {
  bool? _userExpanded;
  late final AnimationController _expansion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
    reverseDuration: AiThinkingSection.collapseDuration,
    value: _isExpanded ? 1 : 0,
  );
  late final CurvedAnimation _expansionCurve = CurvedAnimation(
    parent: _expansion,
    curve: Curves.easeOut,
    reverseCurve: Curves.easeInOut,
  );
  Timer? _elapsedTimer;

  bool get _isExpanded => _userExpanded ?? widget.isThinking;

  @override
  void initState() {
    super.initState();
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant AiThinkingSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTimer();
    // 생각이 끝나고 답변이 시작되면 사용자가 직접 열지 않은 경우 자동으로 접는다.
    _syncExpansion();
  }

  /// 내용을 바로 없애지 않고 흐려지면서 접히도록 한다.
  void _syncExpansion() {
    if (MediaQuery.disableAnimationsOf(context)) {
      _expansion.value = _isExpanded ? 1 : 0;
    } else if (_isExpanded) {
      _expansion.forward();
    } else {
      _expansion.reverse();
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
    _expansionCurve.dispose();
    _expansion.dispose();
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
    final askedCount = widget.steps.where((s) => s.isClarification).length;
    final parts = [
      if (toolCount > 0) '앱 정보 $toolCount건 확인',
      if (askedCount > 0) '추가 질문 $askedCount회',
    ];
    final base = parts.isEmpty ? '생각 과정' : parts.join(' · ');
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
              _syncExpansion();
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
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      _headerTitle(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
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
                      PhosphorIconsRegular.caretDown,
                      size: 18,
                      color: mutedColor,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        AnimatedBuilder(
          animation: _expansion,
          builder: (context, child) => _expansion.isDismissed
              ? const SizedBox.shrink()
              : SizeTransition(
                  sizeFactor: _expansionCurve,
                  alignment: Alignment.topLeft,
                  child: FadeTransition(opacity: _expansionCurve, child: child),
                ),
          child: AnimatedSize(
            duration: disableAnim
                ? Duration.zero
                : const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            alignment: Alignment.topLeft,
            child: widget.steps.isNotEmpty
                ? Container(
                    margin: const EdgeInsets.only(top: 4, bottom: 2, left: 8),
                    padding: const EdgeInsets.only(left: 12, top: 2, bottom: 2),
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(color: hairline, width: 1.5),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (var i = 0; i < widget.steps.length; i++) ...[
                          if (i > 0) const SizedBox(height: 8),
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
        width: 14,
        height: 14,
        child: widget.disableAnimations
            ? Icon(PhosphorIconsRegular.circleDashed, size: 14, color: mutedColor)
            : CircularProgressIndicator(
                strokeWidth: 1.6,
                color: secondaryColor,
              ),
      ),
      AiThoughtStatus.done => Icon(
        PhosphorIconsRegular.check,
        size: 14,
        color: mutedColor,
      ),
      AiThoughtStatus.failed => Icon(
        PhosphorIconsRegular.warningCircle,
        size: 14,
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
                              fontSize: 13,
                              height: 1.35,
                              color: step.status == AiThoughtStatus.running
                                  ? UpcomingDepartureColors.title(context)
                                  : secondaryColor,
                            ),
                          ),
                        ),
                        if (kDebugMode && step.tokenUsage != null) ...[
                          const SizedBox(width: 8),
                          Text(
                            step.tokenUsage!.formatCompact(),
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.35,
                              color: mutedColor,
                              fontFamily: 'monospace',
                              fontFeatures: tabularFigures,
                            ),
                          ),
                        ],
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
                          const SizedBox(width: 8),
                          Icon(
                            _showDebug
                                ? PhosphorIconsRegular.codeSimple
                                : PhosphorIconsRegular.code,
                            size: 14,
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
            tokenUsage: step.tokenUsage,
          ),
      ],
    );
  }
}

class _DebugPromptBox extends StatelessWidget {
  const _DebugPromptBox({
    this.debugInput,
    this.debugOutput,
    this.tokenUsage,
  });

  final String? debugInput;
  final String? debugOutput;
  final AiTokenUsage? tokenUsage;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF1A1C21) : const Color(0xFFF3F4F6);
    final badgeBg = isDark ? const Color(0xFF252830) : const Color(0xFFE5E7EB);
    final border = UpcomingDepartureColors.hairline(context);
    final labelColor = UpcomingDepartureColors.muted(context);
    final codeColor = UpcomingDepartureColors.title(context);

    final isModelStep = tokenUsage != null;
    final inputLabel = isModelStep ? '[FULL INPUT PROMPT]' : '[INPUT]';
    final outputLabel = isModelStep ? '[FULL OUTPUT]' : '[OUTPUT]';
    final inputText = (debugInput != null && debugInput!.isNotEmpty)
        ? debugInput!
        : '(없음)';
    final outputText = (debugOutput != null && debugOutput!.isNotEmpty)
        ? debugOutput!
        : '(없음)';

    final fullPayload = [
      if (tokenUsage != null) '[TOKENS]\n${tokenUsage!.formatSummary()}',
      '$inputLabel\n$inputText',
      '$outputLabel\n$outputText',
    ].join('\n\n');

    return Container(
      margin: const EdgeInsets.only(top: 8, left: 20, bottom: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'DEBUG PROMPT / OUTPUT',
                style: TextStyle(
                  fontSize: 11,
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
                      Icon(PhosphorIconsRegular.copy, size: 14, color: labelColor),
                      const SizedBox(width: 4),
                      Text(
                        '복사',
                        style: TextStyle(fontSize: 11, color: labelColor),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (tokenUsage != null) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: badgeBg,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                tokenUsage!.isExact
                    ? tokenUsage!.formatSummary()
                    : '${tokenUsage!.formatSummary()} (추정)',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  color: codeColor,
                  fontFeatures: tabularFigures,
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 280),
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
