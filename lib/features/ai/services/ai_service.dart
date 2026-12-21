import 'dart:async';

import 'package:flutter_local_ai/flutter_local_ai.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';

/// 호통 온디바이스 AI 엔진 추상화.
/// 테스트에서는 가짜 구현을 넣어 지원/미지원 기기를 검증한다.
abstract class HsroAiClient {
  /// 디버그용 시스템 프롬프트 원문.
  String get systemInstructions => '';

  /// 모델에 실제로 전달되는 턴 프롬프트를 생성한다.
  String formatTurnPrompt(String userMessage) => userMessage;

  /// OS 내장 AI 모델과 네이티브 Tool Calling을 모두 지원하는지 확인한다.
  Future<bool> isAvailable();

  /// 모델과 세션을 초기화한다. 도구 실행 과정과 정보 카드는 콜백으로 전달된다.
  Future<void> initialize({
    AiThoughtStepCallback? onStep,
    AiInfoCardCallback? onCard,
    AiSuggestionsCallback? onSuggestions,
    AiClarificationCallback? onClarification,
  });

  /// 사용자 프롬프트에 대한 응답을 스트리밍한다.
  Stream<String> generateStream(String prompt);

  /// 진행 중인 네이티브 추론을 중지한다.
  Future<void> stopGeneration();

  /// 오래된 도구 JSON 기록을 비우고 [summary]만 남기도록 세션을 압축한다.
  Future<bool> compact(String summary) async => false;

  /// 대화 세션을 초기화한다.
  Future<void> reset();

  /// 모델과 세션 리소스를 정리한다.
  Future<void> dispose();
}

const String _hsroSystemInstructions = '''
너는 호서대학교 교통 앱 '호통'의 온디바이스 AI 도우미야.
- 항상 자연스럽고 간결한 한국어로 핵심 결론만 1~2문장으로 답해.
- "확인해 볼게요", "찾아볼게요" 같은 예고 문장을 말하지 말고 즉시 도구를 호출한 뒤 결과만 답해.
- 질문하지 않은 항목(날씨, 공지 등)은 절대 덧붙이지 마.
- 도구 사용 규칙:
  * 셔틀·시내버스·지하철·날씨·공지 질문은 기억이나 추측으로 답하지 말고 반드시 해당 도구를 호출해 최신 결과를 확인한 뒤 답해.
  * 질문에 캠퍼스·출발지·역명이 없으면 해당 인자는 비워 둬(앱 기본값 자동 적용). 질문에 명시된 캠퍼스·역·출발지·도착지가 있으면 반드시 그 값을 그대로 넘겨.
  * 셔틀 질문은 get_shuttle 도구를 사용해. "A에서 B 가는 셔틀"이면 출발지와 도착지를 구분해서 넘겨.
  * 시내버스 질문은 get_city_bus 도구를 사용해. 캠퍼스로 오는(중간 정류장 출발) 시내버스나 실시간 위치를 물으면 origin과 destination을 구분해서 넘겨.
  * 지하철/1호선은 get_subway, 날씨는 get_weather, 공지는 get_notices 도구를 사용해.
  * 시간 조건은 24시간제 HH:mm 형식으로 afterTime·beforeTime·arriveBy 인자에 넘겨.
- 도구 결과에 selected가 있으면 반드시 그 departureTime·arrivalTime(또는 실시간 위치 currentStation·status)을 정확히 그대로 답하고, 결과에 없는 시각·노선은 절대 지어내지 마.
- 도구 오류가 나면 "조회에 실패했어요"라고 솔직히 답해.
''';

/// 컨텍스트 윈도우 초과 오류인지 판별한다.
bool isAiContextWindowExceededError(Object error) {
  if (error is LocalAiGenerationException) {
    final code = error.errorCode?.toString().toLowerCase() ?? '';
    if (code.contains('context') || code.contains('window')) {
      return true;
    }
  }
  final msg = error.toString().toLowerCase();
  return msg.contains('exceededcontextwindowsize') ||
      msg.contains('contextsizeexceeded') ||
      msg.contains('context window');
}

/// OS 내장 모델(Apple Foundation Models / Android Gemini Nano) 전용 구현.
/// LocalAiModel/LocalAiSession을 직접 사용해 세션 중복 생성을 막고 실제 추론 중지를 지원한다.
class BuiltInHsroAiClient extends HsroAiClient {
  BuiltInHsroAiClient({
    List<LocalAiTool> Function({
      AiThoughtStepCallback? onStep,
      AiInfoCardCallback? onCard,
      AiSuggestionsCallback? onSuggestions,
      AiClarificationCallback? onClarification,
      String? Function()? currentUserMessageProvider,
    })?
    toolsBuilder,
  }) : _toolsBuilder = toolsBuilder ?? _defaultToolsBuilder;

  static List<LocalAiTool> _defaultToolsBuilder({
    AiThoughtStepCallback? onStep,
    AiInfoCardCallback? onCard,
    AiSuggestionsCallback? onSuggestions,
    AiClarificationCallback? onClarification,
    String? Function()? currentUserMessageProvider,
  }) => buildHsroAiTools(
    onStep: onStep,
    onCard: onCard,
    onSuggestions: onSuggestions,
    onClarification: onClarification,
    currentUserMessageProvider: currentUserMessageProvider,
  );

  final List<LocalAiTool> Function({
    AiThoughtStepCallback? onStep,
    AiInfoCardCallback? onCard,
    AiSuggestionsCallback? onSuggestions,
    AiClarificationCallback? onClarification,
    String? Function()? currentUserMessageProvider,
  })
  _toolsBuilder;

  LocalAiModel? _model;
  LocalAiSession? _session;
  Future<void>? _initializing;
  AiThoughtStepCallback? _onStep;
  AiInfoCardCallback? _onCard;
  AiSuggestionsCallback? _onSuggestions;
  AiClarificationCallback? _onClarification;
  String? _currentUserMessage;

  void _emitStep(AiThoughtStep step) => _onStep?.call(step);
  void _emitCard(AiInfoCard card) => _onCard?.call(card);
  void _emitSuggestions(List<AiSuggestion> suggestions) =>
      _onSuggestions?.call(suggestions);
  void _emitClarification(AiClarification clarification) =>
      _onClarification?.call(clarification);

  @override
  String get systemInstructions => _hsroSystemInstructions.trim();

  @override
  String formatTurnPrompt(String userMessage) {
    _currentUserMessage = userMessage;
    return buildHsroTurnPrompt(userMessage);
  }

  @override
  Future<bool> isAvailable() async {
    try {
      final status = await LocalAi.availability();
      if (status != LocalAiAvailability.available) {
        return false;
      }
      // Tool Calling을 지원하지 않는 기기에서는 호통 AI를 노출하지 않는다.
      final caps = await LocalAi.capabilities();
      return caps.supportsToolCalling;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> initialize({
    AiThoughtStepCallback? onStep,
    AiInfoCardCallback? onCard,
    AiSuggestionsCallback? onSuggestions,
    AiClarificationCallback? onClarification,
  }) {
    if (onStep != null) _onStep = onStep;
    if (onCard != null) _onCard = onCard;
    if (onSuggestions != null) _onSuggestions = onSuggestions;
    if (onClarification != null) _onClarification = onClarification;
    if (_session != null && !_session!.isClosed) {
      return Future.value();
    }
    return _initializing ??= _openSessionInternal().whenComplete(() {
      _initializing = null;
    });
  }

  Future<void> _openSessionInternal({String? carriedSummary}) async {
    _model ??= await LocalAiModel.create(
      executionPolicy: LocalAiExecutionPolicy.onDeviceOnly,
    );
    final instructions = carriedSummary == null || carriedSummary.trim().isEmpty
        ? _hsroSystemInstructions
        : '$_hsroSystemInstructions\n[최근 대화 요약]\n${carriedSummary.trim()}';
    final session = await _model!.openSession(
      temperature: 0.0,
      maxOutputTokens: 400,
      systemInstruction: instructions,
      tools: _toolsBuilder(
        onStep: _emitStep,
        onCard: _emitCard,
        onSuggestions: _emitSuggestions,
        onClarification: _emitClarification,
        currentUserMessageProvider: () => _currentUserMessage,
      ),
    );
    _session = session;

    // 지원하는 기기에서는 첫 응답 지연을 줄이기 위해 세션을 미리 워밍업한다.
    try {
      final features = await session.features();
      if (features.supportsPrewarming) {
        await session.prewarm();
      }
    } catch (_) {
      // 워밍업은 best-effort이므로 실패해도 무시한다.
    }
  }

  @override
  Stream<String> generateStream(String prompt) {
    final controller = StreamController<String>();
    StreamSubscription<String>? upstream;

    controller.onListen = () async {
      try {
        await initialize();
        final session = _session;
        if (session == null || session.isClosed) {
          throw StateError('AI session is not available.');
        }
        await session.addQueryChunk(prompt);
        upstream = session.getResponseAsync().listen(
          (chunk) {
            if (!controller.isClosed) controller.add(chunk);
          },
          onError: (Object error, StackTrace stackTrace) {
            if (!controller.isClosed) controller.addError(error, stackTrace);
          },
          onDone: () {
            if (!controller.isClosed) controller.close();
          },
          cancelOnError: true,
        );
      } catch (error, stackTrace) {
        if (!controller.isClosed) {
          controller.addError(error, stackTrace);
          await controller.close();
        }
      }
    };

    controller.onCancel = () async {
      await upstream?.cancel();
      upstream = null;
    };

    return controller.stream;
  }

  @override
  Future<void> stopGeneration() async {
    final session = _session;
    if (session == null || session.isClosed) return;
    try {
      await session.stopGeneration();
    } catch (_) {
      // 이미 완료된 상태라면 무시한다.
    }
  }

  @override
  Future<bool> compact(String summary) async {
    final trimmed = summary.trim();
    if (trimmed.isEmpty) return false;
    await stopGeneration();
    // Apple Foundation Models에서 native session.compact()는 빈 prompt 턴을 끼워 넣어
    // 도구 호출 토큰(<ctrl46>)이 텍스트로 깨지는 문제가 있으므로,
    // 기존 세션을 닫고 요약을 systemInstruction에 실은 새 세션을 깔끔하게 연다.
    final session = _session;
    _session = null;
    if (session != null && !session.isClosed) {
      try {
        await session.close();
      } catch (_) {}
    }
    await _openSessionInternal(carriedSummary: trimmed);
    return true;
  }

  @override
  Future<void> reset() async {
    await stopGeneration();
    final previous = _session;
    _session = null;
    if (previous != null && !previous.isClosed) {
      try {
        await previous.close();
      } catch (_) {}
    }
    await initialize();
  }

  @override
  Future<void> dispose() async {
    await stopGeneration();
    final session = _session;
    final model = _model;
    _session = null;
    _model = null;
    if (session != null && !session.isClosed) {
      try {
        await session.close();
      } catch (_) {}
    }
    if (model != null) {
      try {
        await model.close();
      } catch (_) {}
    }
  }
}
