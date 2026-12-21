import 'package:hsro/features/ai/models/ai_info_card.dart';

enum AiMessageRole { user, assistant }

enum AiThoughtStatus { running, done, failed }

/// 답변 하단에 표시되는 빠른 선택 버튼.
/// 화면과 사용자 말풍선에는 짧은 [label]을 보여주고,
/// 실제 모델 호출에는 문맥이 완성된 [prompt]를 전달한다.
class AiSuggestion {
  const AiSuggestion({
    required this.label,
    required this.prompt,
  });

  final String label;
  final String prompt;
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
  });

  final String id;
  final String label;
  final AiThoughtStatus status;
  final String? detail;
  final Duration? elapsed;
  final bool isTool;
  final String? debugInput;
  final String? debugOutput;

  AiThoughtStep copyWith({
    String? label,
    AiThoughtStatus? status,
    String? detail,
    Duration? elapsed,
    bool? isTool,
    String? debugInput,
    String? debugOutput,
  }) {
    return AiThoughtStep(
      id: id,
      label: label ?? this.label,
      status: status ?? this.status,
      detail: detail ?? this.detail,
      elapsed: elapsed ?? this.elapsed,
      isTool: isTool ?? this.isTool,
      debugInput: debugInput ?? this.debugInput,
      debugOutput: debugOutput ?? this.debugOutput,
    );
  }
}

class AiChatMessage {
  const AiChatMessage({
    required this.id,
    required this.role,
    required this.text,
    required this.createdAt,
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
  final bool isError;
  final bool isThinking;
  final List<AiThoughtStep> steps;
  final List<AiInfoCard> cards;
  final List<AiSuggestion> suggestions;
  final DateTime? thinkingStartedAt;
  final Duration? thinkingDuration;

  AiChatMessage copyWith({
    String? text,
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
