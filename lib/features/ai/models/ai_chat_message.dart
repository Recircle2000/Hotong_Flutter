import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/tool_fallback_runner.dart';

enum AiMessageRole { user, assistant }

enum AiThoughtStatus { running, done, failed }

/// 답변 하단에 표시되는 빠른 선택 버튼.
/// 화면과 사용자 말풍선에는 짧은 [label]을 보여주고,
/// 실제 모델 호출에는 문맥이 완성된 [prompt]를 전달한다.
class AiSuggestion {
  const AiSuggestion({
    required this.label,
    required this.prompt,
    this.localLookup,
  });

  final String label;
  final String prompt;

  /// 값이 있으면 현재 위치가 담긴 선택지라 AI 서버로 보내지 않고 앱이 직접 조회해 답한다.
  final AiLocalLookup? localLookup;
}

/// 앱이 AI를 거치지 않고 직접 조회할 대상. [args]가 비어 있으면 질문에서 조건을 읽는다.
class AiLocalLookup {
  const AiLocalLookup(this.domain, {this.args = const {}});

  final AiToolDomain domain;
  final Map<String, dynamic> args;
}

/// 필수 조건이 비어 있을 때 앱이 확정적으로 되묻는 역질문과 선택 버튼 묶음.
class AiClarification {
  const AiClarification({
    required this.question,
    required this.suggestions,
    this.locationBadge,
    this.switchLabel,
    this.alternate,
  });

  final String question;
  final List<AiSuggestion> suggestions;

  /// 현재 위치 자동 대입 시 헤더에 표시하는 배지 (예: '천안아산역 · 120m').
  final String? locationBadge;

  /// 출발지를 1탭으로 전환하는 버튼 라벨 (예: '아산캠퍼스로 변경').
  final String? switchLabel;

  /// [switchLabel] 탭 시 즉시 교체할 대체 역질문 상태.
  final AiClarification? alternate;
}

/// 서버 AI 기기당 일일 호출 한도 현황.
class AiDailyQuota {
  const AiDailyQuota({
    required this.dailyLimit,
    required this.dailyUsed,
    required this.dailyRemaining,
  });

  final int dailyLimit;
  final int dailyUsed;
  final int dailyRemaining;

  bool get isExhausted => dailyRemaining <= 0;
  bool get isLow => dailyRemaining > 0 && dailyRemaining <= 5;
}

/// 모델 호출 1턴의 입출력 토큰 사용량(디버그 전용).
class AiTokenUsage {
  const AiTokenUsage({
    required this.inputTokens,
    required this.outputTokens,
    this.isExact = false,
    this.tokenLimit,
    this.cachedInputTokens,
    this.costKrw,
    this.model,
    this.sharedCacheHit = false,
  });

  final int inputTokens;
  final int outputTokens;

  /// 플랫폼 네이티브 토크나이저로 정확히 측정된 값이면 true, 추정치(길이/4)면 false.
  final bool isExact;

  /// 모델의 전체 컨텍스트 윈도우 한도(알 수 있으면 표시).
  final int? tokenLimit;

  /// 서버 AI가 알려 준 할인 적용 입력 토큰·비용·모델. 기기 내 AI면 null.
  final int? cachedInputTokens;
  final double? costKrw;
  final String? model;

  /// AI를 부르지 않고 저장된 공용 답변을 쓴 경우 true.
  final bool sharedCacheHit;

  int get totalTokens => inputTokens + outputTokens;

  String formatSummary() {
    final prefix = isExact ? '' : '~';
    final limitText = tokenLimit != null ? ' / $tokenLimit' : '';
    return [
      '입력 $prefix$inputTokens',
      if ((cachedInputTokens ?? 0) > 0) '그중 캐시 $cachedInputTokens',
      '출력 $prefix$outputTokens',
      '합계 $prefix$totalTokens 토큰$limitText',
      if (costKrw != null) '약 ${costKrw!.toStringAsFixed(2)}원',
      if (model != null && model!.isNotEmpty) model!,
      if (sharedCacheHit) '저장된 답변 사용',
    ].join(' · ');
  }

  String formatCompact() {
    final prefix = isExact ? '' : '~';
    return '$prefix$inputTokens→$prefix$outputTokens tok';
  }
}

class AiThoughtStep {
  const AiThoughtStep({
    required this.id,
    required this.label,
    required this.status,
    this.detail,
    this.elapsed,
    this.isTool = false,
    this.debugInput,
    this.debugOutput,
    this.tokenUsage,
  });

  final String id;
  final String label;
  final AiThoughtStatus status;
  final String? detail;
  final Duration? elapsed;
  final bool isTool;
  final String? debugInput;
  final String? debugOutput;
  final AiTokenUsage? tokenUsage;

  /// 답을 고르기 전에 되물은 질문과 선택지를 담은 단계의 id.
  static const clarificationId = 'clarification';

  bool get isClarification => id.endsWith(clarificationId);

  AiThoughtStep copyWith({
    String? id,
    String? label,
    AiThoughtStatus? status,
    String? detail,
    Duration? elapsed,
    bool? isTool,
    String? debugInput,
    String? debugOutput,
    AiTokenUsage? tokenUsage,
  }) {
    return AiThoughtStep(
      id: id ?? this.id,
      label: label ?? this.label,
      status: status ?? this.status,
      detail: detail ?? this.detail,
      elapsed: elapsed ?? this.elapsed,
      isTool: isTool ?? this.isTool,
      debugInput: debugInput ?? this.debugInput,
      debugOutput: debugOutput ?? this.debugOutput,
      tokenUsage: tokenUsage ?? this.tokenUsage,
    );
  }
}

class AiChatMessage {
  const AiChatMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.createdAt,
    this.effectivePrompt,
    this.keepOnDevice = false,
    this.serverHistoryText,
    this.isError = false,
    this.isThinking = false,
    this.steps = const [],
    this.cards = const [],
    this.suggestions = const [],
    this.thinkingStartedAt,
    this.thinkingDuration,
  });

  final String id;
  final AiMessageRole role;
  final String text;
  final DateTime createdAt;

  /// 화면 말풍선([text])과 달리 모델로 실제 전달된 선택/이어받기 결합 프롬프트.
  final String? effectivePrompt;

  /// 기기 안에서만 처리한 대화. 현재 위치가 담겼을 수 있어 AI 서버로 보내는 기록·문맥에서 뺀다.
  final bool keepOnDevice;

  /// [keepOnDevice]인 답변 대신 AI 서버 기록에 남길 문장. 정류장 이름이나 시각을 넣지 않는다.
  final String? serverHistoryText;
  final bool isError;
  final bool isThinking;
  final List<AiThoughtStep> steps;
  final List<AiInfoCard> cards;
  final List<AiSuggestion> suggestions;
  final DateTime? thinkingStartedAt;
  final Duration? thinkingDuration;

  AiChatMessage copyWith({
    String? text,
    String? effectivePrompt,
    bool? keepOnDevice,
    String? serverHistoryText,
    bool? isError,
    bool? isThinking,
    List<AiThoughtStep>? steps,
    List<AiInfoCard>? cards,
    List<AiSuggestion>? suggestions,
    DateTime? thinkingStartedAt,
    Duration? thinkingDuration,
  }) {
    return AiChatMessage(
      id: id,
      role: role,
      text: text ?? this.text,
      createdAt: createdAt,
      effectivePrompt: effectivePrompt ?? this.effectivePrompt,
      keepOnDevice: keepOnDevice ?? this.keepOnDevice,
      serverHistoryText: serverHistoryText ?? this.serverHistoryText,
      isError: isError ?? this.isError,
      isThinking: isThinking ?? this.isThinking,
      steps: steps ?? this.steps,
      cards: cards ?? this.cards,
      suggestions: suggestions ?? this.suggestions,
      thinkingStartedAt: thinkingStartedAt ?? this.thinkingStartedAt,
      thinkingDuration: thinkingDuration ?? this.thinkingDuration,
    );
  }
}
