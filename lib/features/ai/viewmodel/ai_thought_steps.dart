import 'package:hsro/features/ai/models/ai_chat_message.dart';

// 답변 위에 접혀 보이는 '생각 과정'의 단계를 만들고 바꾸는 규칙 모음.
// 메시지를 직접 고치지 않고 단계 목록만 돌려준다.

const _initStepId = 'init_session';
const _compactStepId = 'compact_memory';
const _analyzeStepId = 'analyze_intent';
const _composeStepId = 'compose_answer';

/// 진행 중인 단계의 시간을 재며 단계 목록을 갱신한다.
class AiThoughtStepTracker {
  Stopwatch? _analyzeStopwatch;
  Stopwatch? _composeStopwatch;

  void startAnalyze() => _analyzeStopwatch = Stopwatch()..start();

  void reset() {
    _analyzeStopwatch = null;
    _composeStopwatch = null;
  }

  /// AI나 도구가 알려 온 [step]을 목록에 반영한다.
  /// [showsCompose]면 도구가 모두 끝났을 때 '답변 정리 중' 단계를 임시로 붙인다.
  List<AiThoughtStep> apply(
    List<AiThoughtStep> steps,
    AiThoughtStep step, {
    required bool showsCompose,
  }) {
    final updated = List<AiThoughtStep>.from(steps);

    // 실제 도구 호출이 시작되면 '질문 의도 파악 중' 단계를 완료로 전환하고
    // 모델이 어떤 도구 호출을 결정했는지 아웃풋으로 남긴다.
    final analyzeIdx = updated.indexWhere((s) => s.id == _analyzeStepId);
    if (analyzeIdx != -1 &&
        step.isTool &&
        step.status == AiThoughtStatus.running) {
      final analyze = updated[analyzeIdx];
      final callDesc = step.debugInput ?? step.label;
      final existingOut = analyze.debugOutput;
      final nextOut = (existingOut == null || existingOut.isEmpty)
          ? '모델 도구 호출 결정:\n$callDesc'
          : '$existingOut\n\n$callDesc';
      if (analyze.status == AiThoughtStatus.running) {
        _analyzeStopwatch?.stop();
        updated[analyzeIdx] = analyze.copyWith(
          label: '질문 의도 파악 완료',
          status: AiThoughtStatus.done,
          elapsed: _analyzeStopwatch?.elapsed,
          debugOutput: nextOut,
        );
      } else {
        updated[analyzeIdx] = analyze.copyWith(debugOutput: nextOut);
      }
    }

    // 추가 도구가 시작되면 임시 '답변 정리 중' 단계는 제거하고 도구 완료 후 다시 붙인다.
    if (step.status == AiThoughtStatus.running) {
      updated.removeWhere(
        (s) => s.id == _composeStepId && s.status == AiThoughtStatus.running,
      );
      _composeStopwatch = null;
    }

    final existingIdx = updated.indexWhere((s) => s.id == step.id);
    if (step.id == _composeStepId) {
      // '답변 정리 완료' 단계는 항상 모든 도구 단계 뒤(맨 끝)에 위치하도록 정렬한다.
      updated.removeWhere((s) => s.id == _composeStepId);
      updated.add(step);
    } else if (existingIdx == -1) {
      final composeIdx = updated.indexWhere((s) => s.id == _composeStepId);
      updated.insert(composeIdx == -1 ? updated.length : composeIdx, step);
    } else {
      updated[existingIdx] = step;
    }

    final hasRunningTool = updated.any(
      (s) => s.isTool && s.status == AiThoughtStatus.running,
    );
    final hasCompletedTool = updated.any(
      (s) => s.isTool && s.status != AiThoughtStatus.running,
    );
    if (showsCompose &&
        !hasRunningTool &&
        hasCompletedTool &&
        !updated.any((s) => s.id == _composeStepId)) {
      _composeStopwatch = Stopwatch()..start();
      final toolSummaryInput = updated
          .where((s) => s.isTool)
          .map((s) => '• ${s.label}\n${s.debugOutput ?? s.detail ?? ''}')
          .join('\n\n');
      updated.add(
        AiThoughtStep(
          id: _composeStepId,
          label: '조회한 정보로 답변 정리 중',
          status: AiThoughtStatus.running,
          debugInput: toolSummaryInput.isEmpty ? null : toolSummaryInput,
        ),
      );
    }
    return updated;
  }

  /// 아직 진행 중인 단계를 완료(또는 [stopped]면 중지)로 바꾼다.
  List<AiThoughtStep> finishPending(
    List<AiThoughtStep> steps, {
    bool stopped = false,
  }) {
    final status = stopped ? AiThoughtStatus.failed : AiThoughtStatus.done;
    final suffix = stopped ? '중지' : '완료';
    return steps.map((s) {
      if (s.status != AiThoughtStatus.running) return s;
      switch (s.id) {
        case _initStepId:
          return s.copyWith(label: '기기 내 AI 세션 준비 $suffix', status: status);
        case _analyzeStepId:
          _analyzeStopwatch?.stop();
          return s.copyWith(
            label: '질문 의도 파악 $suffix',
            status: status,
            elapsed: _analyzeStopwatch?.elapsed,
          );
        case _composeStepId:
          _composeStopwatch?.stop();
          return s.copyWith(
            label: '답변 정리 $suffix',
            status: status,
            elapsed: _composeStopwatch?.elapsed,
          );
        default:
          return s.copyWith(status: status);
      }
    }).toList();
  }
}

/// 같은 id의 단계는 바꾸고, 없으면 맨 뒤에 붙인다.
List<AiThoughtStep> upsertAiThoughtStep(
  List<AiThoughtStep> steps,
  AiThoughtStep step,
) {
  final updated = List<AiThoughtStep>.from(steps);
  final idx = updated.indexWhere((s) => s.id == step.id);
  if (idx == -1) {
    updated.add(step);
  } else {
    updated[idx] = step;
  }
  return updated;
}

/// AI의 최종 출력을 적어 둘 단계의 위치. '답변 정리'가 없으면 '질문 의도 파악'에 적는다.
int findAiAnswerStepIndex(List<AiThoughtStep> steps) {
  final composeIdx = steps.indexWhere((s) => s.id == _composeStepId);
  return composeIdx != -1
      ? composeIdx
      : steps.indexWhere((s) => s.id == _analyzeStepId);
}

AiThoughtStep buildAiInitStep(
  String label,
  AiThoughtStatus status, {
  required String systemPrompt,
  Duration? elapsed,
  String? output,
}) => AiThoughtStep(
  id: _initStepId,
  label: label,
  status: status,
  elapsed: elapsed,
  debugInput: systemPrompt.isEmpty ? '(시스템 프롬프트 없음)' : systemPrompt,
  debugOutput: output,
);

AiThoughtStep buildAiCompactStep(
  String label,
  AiThoughtStatus status, {
  required String summary,
  String? detail,
  Duration? elapsed,
  String? output,
}) => AiThoughtStep(
  id: _compactStepId,
  label: label,
  detail: detail,
  status: status,
  elapsed: elapsed,
  debugInput: summary,
  debugOutput: output,
);

AiThoughtStep buildAiAnalyzeStep(String debugInput) => AiThoughtStep(
  id: _analyzeStepId,
  label: '질문 의도 파악 중',
  status: AiThoughtStatus.running,
  debugInput: debugInput,
);

/// 되물은 질문과 선택지를 생각 과정에 남길 단계로 만든다.
AiThoughtStep buildAiClarificationStep(
  AiClarification clarification, {
  AiSuggestion? selected,
}) {
  final options = clarification.suggestions.map((s) => s.label).join(' · ');
  return AiThoughtStep(
    id: AiThoughtStep.clarificationId,
    label: '되물은 질문: ${clarification.question}',
    detail: [
      if (clarification.locationBadge != null)
        '현재 위치: ${clarification.locationBadge}',
      '선택지: $options',
      if (selected != null) '선택: ${selected.label}',
    ].join('\n'),
    status: AiThoughtStatus.done,
    debugInput: _describeSuggestions(clarification.suggestions),
    debugOutput: selected == null
        ? '(아직 고르지 않음)'
        : '선택한 조건으로 보낸 질문:\n${selected.prompt}',
  );
}

/// 답변 뒤에 띄운 선택 버튼을 생각 과정에 남길 단계로 만든다.
AiThoughtStep buildAiFollowUpStep(AiClarification options) {
  final question = options.question.trim();
  return AiThoughtStep(
    id: 'follow_up_options',
    label: '이어서 고를 수 있는 선택지 제안',
    detail: [
      if (question.isNotEmpty) question,
      options.suggestions.map((s) => s.label).join(' · '),
    ].join('\n'),
    status: AiThoughtStatus.done,
    debugOutput: _describeSuggestions(options.suggestions),
  );
}

String _describeSuggestions(List<AiSuggestion> suggestions) =>
    suggestions.map((s) => '[${s.label}]\n${s.prompt}').join('\n\n');

/// 디버그 화면에 보여 줄 AI 입력 전체. [steps]의 도구 호출 결과까지 이어 붙인다.
String buildAiDebugInput({
  required String systemInstructions,
  required String toolsSchema,
  required String turnPrompt,
  List<AiThoughtStep> steps = const [],
}) {
  final system = systemInstructions.trim();
  final schema = toolsSchema.trim();
  final toolLog = steps
      .where((s) => s.isTool)
      .map(
        (s) => [
          '• ${s.label}',
          if (s.debugInput?.isNotEmpty ?? false) '  input: ${s.debugInput}',
          if (s.debugOutput?.isNotEmpty ?? false) '  output: ${s.debugOutput}',
        ].join('\n'),
      )
      .join('\n');
  return [
    if (system.isNotEmpty) '=== SYSTEM INSTRUCTION ===\n$system',
    if (schema.isNotEmpty) '=== REGISTERED TOOLS ===\n$schema',
    '=== USER TURN PROMPT ===\n$turnPrompt',
    if (toolLog.isNotEmpty) '=== TOOL CALLS & RESULTS ===\n$toolLog',
  ].join('\n\n');
}
