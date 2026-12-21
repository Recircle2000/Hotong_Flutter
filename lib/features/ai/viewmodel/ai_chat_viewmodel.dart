import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/ai_service.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/tools/answer_grounding_verifier.dart';
import 'package:hsro/features/ai/tools/city_bus_live_service.dart';
import 'package:hsro/features/notice/repository/notice_repository.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:hsro/features/subway/repository/subway_repository.dart';
import 'package:hsro/features/weather/repository/weather_repository.dart';
import 'package:intl/intl.dart';

class AiChatViewModel extends GetxController {
  AiChatViewModel({
    HsroAiClient? client,
    ShuttleRepository? shuttleRepository,
    SubwayRepository? subwayRepository,
    WeatherRepository? weatherRepository,
    NoticeRepository? noticeRepository,
    Future<Map<String, dynamic>> Function()? busTimesLoader,
    CityBusLiveFetcher? cityBusLiveFetcher,
    CityBusStopsLoader? cityBusStopsLoader,
    DateTime Function()? nowProvider,
    AiPositionProvider? positionProvider,
  }) : _client = client ?? BuiltInHsroAiClient(),
       _shuttleRepository = shuttleRepository ?? ShuttleRepository(),
       _subwayRepository = subwayRepository,
       _weatherRepository = weatherRepository,
       _noticeRepository = noticeRepository,
       _busTimesLoader = busTimesLoader,
       _cityBusLiveFetcher = cityBusLiveFetcher,
       _cityBusStopsLoader = cityBusStopsLoader,
       _nowProvider = nowProvider,
       _positionProvider = positionProvider ?? defaultAiPositionProvider;

  final HsroAiClient _client;
  final ShuttleRepository _shuttleRepository;
  final SubwayRepository? _subwayRepository;
  final WeatherRepository? _weatherRepository;
  final NoticeRepository? _noticeRepository;
  final Future<Map<String, dynamic>> Function()? _busTimesLoader;
  final CityBusLiveFetcher? _cityBusLiveFetcher;
  final CityBusStopsLoader? _cityBusStopsLoader;
  final DateTime Function()? _nowProvider;
  final AiPositionProvider _positionProvider;
  List<ShuttleStation>? _stationsCache;
  DateTime? _lastLocationRefreshAt;

  /// OS 내장 AI 모델 + Tool Calling 지원 여부.
  /// 미지원 기기에서는 항상 false로 남아 홈 AI 버튼을 숨긴다.
  final isAvailable = false.obs;
  final isCheckingAvailability = true.obs;
  final isInitialized = false.obs;
  final isGenerating = false.obs;
  final messages = <AiChatMessage>[].obs;

  /// 입력창 위에 띄워 한 손으로 바로 선택할 수 있는 현재 역질문/선택지 창.
  final pendingClarification = Rxn<AiClarification>();

  /// 현재 위치 반경 2km 내에서 감지된 가장 가까운 정류장/캠퍼스.
  /// 위치 권한이 없거나 반경 밖이면 null을 유지한다.
  final nearbyPlace = Rxn<AiNearbyPlace>();

  /// 디버그 빌드 전용 가상 위치 오버라이드 라벨 (미설정 또는 릴리즈 시 null).
  final debugLocationLabel = RxnString(AiDebugLocationOverride.current?.label);

  /// 첫 화면 추천 질문(현재 위치에 맞게 동적으로 구성).
  List<String> get quickPrompts =>
      buildLocationAwareQuickPrompts(nearbyPlace.value);

  static const _locationCacheTtl = Duration(seconds: 45);

  StreamSubscription<String>? _activeSubscription;
  Completer<void>? _activeCompleter;
  String? _activeAssistantId;
  String? _pendingClarificationUserMsgId;
  AiClarification? _activeClarification;
  final List<AiInfoCard> _pendingCards = [];
  List<AiSuggestion> _pendingSuggestions = const [];
  Stopwatch? _analyzeStopwatch;
  Stopwatch? _composeStopwatch;
  bool _hasToolCallInTurn = false;
  bool _stoppedByUser = false;
  int _messageSeq = 0;
  int _turnsSinceCompact = 0;
  int _toolCallsSinceCompact = 0;

  static const _initStepId = 'init_session';
  static const _compactStepId = 'compact_memory';
  static const _analyzeStepId = 'analyze_intent';
  static const _composeStepId = 'compose_answer';

  /// 3B 온디바이스 모델의 4K 컨텍스트 열화를 막기 위해
  /// 2턴 또는 도구 호출 2회 누적 시 자동으로 이전 도구 JSON을 비운다.
  static const int _maxTurnsBeforeCompact = 2;
  static const int _maxToolCallsBeforeCompact = 2;

  String _nextId() => 'ai_msg_${++_messageSeq}';

  @override
  void onInit() {
    super.onInit();
    unawaited(checkAvailability());
  }

  @override
  void onClose() {
    _activeSubscription?.cancel();
    if (_activeCompleter != null && !_activeCompleter!.isCompleted) {
      _activeCompleter!.complete();
    }
    unawaited(_client.dispose());
    super.onClose();
  }

  Future<void> checkAvailability() async {
    isCheckingAvailability.value = true;
    try {
      final available = await _client.isAvailable();
      isAvailable.value = available;
    } catch (_) {
      isAvailable.value = false;
    } finally {
      isCheckingAvailability.value = false;
    }
  }

  Future<bool> ensureInitialized() async {
    if (isInitialized.value) return true;
    if (!isAvailable.value) return false;
    try {
      await _client.initialize(
        onStep: _handleThoughtStep,
        onCard: _handleInfoCard,
        onSuggestions: _handleSuggestions,
        onClarification: _handleClarification,
      );
      isInitialized.value = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 이미 허용된 위치 권한이 있을 때만 조용히 현재 위치를 확인해 반경 2km 내 정류장을 캐시한다.
  Future<AiNearbyPlace?> refreshNearbyPlace({bool force = false}) async {
    final now = (_nowProvider ?? DateTime.now)();
    if (!force &&
        _lastLocationRefreshAt != null &&
        now.difference(_lastLocationRefreshAt!) < _locationCacheTtl) {
      return nearbyPlace.value;
    }
    _lastLocationRefreshAt = now;
    try {
      final pos = await _positionProvider();
      if (pos == null) {
        nearbyPlace.value = null;
        return null;
      }
      if (_stationsCache == null) {
        try {
          _stationsCache = await _shuttleRepository.fetchStations();
        } catch (_) {
          // 정류장 목록 로드 실패 시 주요 거점 좌표로 판별한다.
        }
      }
      final resolved = resolveNearbyAiPlace(
        latitude: pos.latitude,
        longitude: pos.longitude,
        stations: _stationsCache,
      );
      nearbyPlace.value = resolved;
      return resolved;
    } catch (_) {
      nearbyPlace.value = null;
      return null;
    }
  }

  /// 디버그 빌드 전용: 가상 좌표를 설정하고 가까운 정류장을 즉시 다시 계산한다.
  Future<void> setDebugLocation({
    required double latitude,
    required double longitude,
    String? label,
  }) async {
    if (!kDebugMode) return;
    AiDebugLocationOverride.set(
      latitude: latitude,
      longitude: longitude,
      label: label,
    );
    debugLocationLabel.value = AiDebugLocationOverride.current?.label;
    pendingClarification.value = null;
    _pendingClarificationUserMsgId = null;
    await refreshNearbyPlace(force: true);
  }

  /// 디버그 빌드 전용: 가상 위치 오버라이드를 해제하고 실제 GPS 기준으로 되돌린다.
  Future<void> clearDebugLocation() async {
    if (!kDebugMode) return;
    AiDebugLocationOverride.clear();
    debugLocationLabel.value = null;
    pendingClarification.value = null;
    _pendingClarificationUserMsgId = null;
    await refreshNearbyPlace(force: true);
  }

  void _handleInfoCard(AiInfoCard card) {
    if (_activeAssistantId == null) return;
    // 답변 텍스트 생성이 완료된 뒤 카드를 띄우기 위해 턴 버퍼에만 모아 둔다.
    _pendingCards
      ..removeWhere((existing) => existing.runtimeType == card.runtimeType)
      ..add(card);
  }

  void _handleSuggestions(List<AiSuggestion> suggestions) {
    if (_activeAssistantId == null || suggestions.isEmpty) return;
    _pendingSuggestions = List<AiSuggestion>.unmodifiable(suggestions);
  }

  void _handleClarification(AiClarification clarification) {
    if (_activeAssistantId == null) return;
    _activeClarification = clarification;
    _pendingSuggestions = List<AiSuggestion>.unmodifiable(
      clarification.suggestions,
    );
  }

  AiSuggestion? _matchPendingSuggestion(String rawInput) {
    final pending = pendingClarification.value;
    if (pending == null || pending.suggestions.isEmpty) {
      return null;
    }
    final inputNorm = rawInput
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\(\)\[\]\-·]'), '')
        .replaceFirst(RegExp(r'(으로|로|에|에서|방면|쪽|역)$'), '');
    if (inputNorm.isEmpty) return null;

    const shorthand = <String, String>{
      '천캠': '천안캠퍼스',
      '아캠': '아산캠퍼스',
      'ktx': '천안아산',
      '온양': '온양온천',
      '전체': '전체시간표',
      '다': '전체시간표',
      '모두': '전체시간표',
    };
    final expanded = shorthand[inputNorm] ?? inputNorm;

    for (final chip in pending.suggestions) {
      final labelNorm = chip.label
          .toLowerCase()
          .replaceAll(RegExp(r'[\s\(\)\[\]\-·]'), '')
          .replaceFirst(RegExp(r'역$'), '');
      if (labelNorm == inputNorm ||
          labelNorm == expanded ||
          (expanded.length >= 2 && labelNorm.contains(expanded))) {
        return chip;
      }
    }
    return null;
  }

  /// 입력창 위 역질문의 출발지를 1탭으로 전환한다 (현재 위치 ↔ 기본 캠퍼스).
  void switchClarificationOrigin() {
    final current = pendingClarification.value;
    final alt = current?.alternate;
    if (current == null || alt == null) return;
    final backLabel = current.locationBadge != null
        ? '현재 위치(${current.locationBadge!.split(' · ').first})'
        : '원래 출발지';
    pendingClarification.value = AiClarification(
      question: alt.question,
      suggestions: alt.suggestions,
      locationBadge: alt.locationBadge,
      switchLabel: alt.switchLabel ?? backLabel,
      alternate: AiClarification(
        question: current.question,
        suggestions: current.suggestions,
        locationBadge: current.locationBadge,
        switchLabel: current.switchLabel,
      ),
    );
  }

  /// 입력창 위 역질문 창을 닫는다. 사전 역질문 대기 중이었다면 미완료 질문 말풍선도 정리한다.
  void dismissClarification() {
    final pendingUserId = _pendingClarificationUserMsgId;
    pendingClarification.value = null;
    _pendingClarificationUserMsgId = null;
    if (pendingUserId != null &&
        messages.isNotEmpty &&
        messages.last.id == pendingUserId) {
      messages.removeLast();
    }
  }

  /// 입력창 위 역질문/선택지 버튼을 눌렀을 때 처리한다.
  /// 사전 역질문 대기 중이었다면 직전 모호한 질문 말풍선을 완성된 질문으로 정리하고,
  /// 이미 AI 답변이 있는 상태의 후속 선택지라면 짧은 라벨 말풍선을 새로 추가한다.
  Future<void> selectSuggestion(AiSuggestion suggestion) {
    final replaceUserId = _pendingClarificationUserMsgId;
    pendingClarification.value = null;
    _pendingClarificationUserMsgId = null;
    return sendMessage(
      suggestion.prompt,
      displayText: replaceUserId != null ? suggestion.prompt : suggestion.label,
      replaceUserMessageId: replaceUserId,
    );
  }

  void _upsertStep(String messageId, AiThoughtStep step) {
    final idx = messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return;
    final current = messages[idx];
    final updated = List<AiThoughtStep>.from(current.steps);
    final existingIdx = updated.indexWhere((s) => s.id == step.id);
    if (existingIdx == -1) {
      updated.add(step);
    } else {
      updated[existingIdx] = step;
    }
    messages[idx] = current.copyWith(steps: updated);
  }

  void _handleThoughtStep(AiThoughtStep step) {
    final targetId = _activeAssistantId;
    if (targetId == null) return;
    final idx = messages.indexWhere((m) => m.id == targetId);
    if (idx == -1) return;

    final current = messages[idx];
    final updatedSteps = List<AiThoughtStep>.from(current.steps);

    // 실제 도구 호출이 시작되면 '질문 의도 파악 중' 단계를 완료로 전환한다.
    final analyzeIdx = updatedSteps.indexWhere((s) => s.id == _analyzeStepId);
    if (analyzeIdx != -1 &&
        updatedSteps[analyzeIdx].status == AiThoughtStatus.running) {
      _analyzeStopwatch?.stop();
      updatedSteps[analyzeIdx] = updatedSteps[analyzeIdx].copyWith(
        label: '질문 의도 파악 완료',
        status: AiThoughtStatus.done,
        elapsed: _analyzeStopwatch?.elapsed,
      );
    }

    // 추가 도구가 시작되면 임시 '답변 정리 중' 단계는 제거하고 도구 완료 후 다시 붙인다.
    if (step.status == AiThoughtStatus.running) {
      updatedSteps.removeWhere(
        (s) => s.id == _composeStepId && s.status == AiThoughtStatus.running,
      );
      _composeStopwatch = null;
    }

    if (step.isTool) {
      _hasToolCallInTurn = true;
    }

    final existingIdx = updatedSteps.indexWhere((s) => s.id == step.id);
    if (existingIdx == -1) {
      updatedSteps.add(step);
      if (step.isTool) _toolCallsSinceCompact++;
    } else {
      updatedSteps[existingIdx] = step;
    }

    // 모든 도구가 끝났고 아직 답변 토큰이 안 나왔다면 '답변 정리 중' 단계를 추가한다.
    final hasRunningTool = updatedSteps.any(
      (s) => s.isTool && s.status == AiThoughtStatus.running,
    );
    final hasCompletedTool = updatedSteps.any(
      (s) => s.isTool && s.status != AiThoughtStatus.running,
    );
    if (!hasRunningTool &&
        hasCompletedTool &&
        current.isThinking &&
        !updatedSteps.any((s) => s.id == _composeStepId)) {
      _composeStopwatch = Stopwatch()..start();
      updatedSteps.add(
        const AiThoughtStep(
          id: _composeStepId,
          label: '조회한 정보로 답변 정리 중',
          status: AiThoughtStatus.running,
        ),
      );
    }

    messages[idx] = current.copyWith(steps: updatedSteps);
  }

  List<AiThoughtStep> _finishPendingSteps(
    List<AiThoughtStep> steps, {
    bool stopped = false,
  }) {
    return steps.map((s) {
      if (s.status != AiThoughtStatus.running) return s;
      if (s.id == _initStepId) {
        return s.copyWith(
          label: stopped ? '기기 내 AI 세션 준비 중지' : '기기 내 AI 세션 준비 완료',
          status: stopped ? AiThoughtStatus.failed : AiThoughtStatus.done,
        );
      }
      if (s.id == _analyzeStepId) {
        _analyzeStopwatch?.stop();
        return s.copyWith(
          label: stopped ? '질문 의도 파악 중지' : '질문 의도 파악 완료',
          status: stopped ? AiThoughtStatus.failed : AiThoughtStatus.done,
          elapsed: _analyzeStopwatch?.elapsed,
        );
      }
      if (s.id == _composeStepId) {
        _composeStopwatch?.stop();
        return s.copyWith(
          label: stopped ? '답변 정리 중지' : '답변 정리 완료',
          status: stopped ? AiThoughtStatus.failed : AiThoughtStatus.done,
          elapsed: _composeStopwatch?.elapsed,
        );
      }
      return s.copyWith(
        status: stopped ? AiThoughtStatus.failed : AiThoughtStatus.done,
      );
    }).toList();
  }

  Future<void> stopGeneration() async {
    if (!isGenerating.value && _activeSubscription == null) return;
    _stoppedByUser = true;
    final sub = _activeSubscription;
    final completer = _activeCompleter;
    _activeSubscription = null;
    _activeCompleter = null;
    isGenerating.value = false;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    final cancelFuture = sub?.cancel();
    try {
      await _client.stopGeneration();
    } finally {
      await cancelFuture;
    }
  }

  String _buildRecentConversationSummary({required Set<String> excludeIds}) {
    // AI 답변의 시각·정류장 숫자를 요약에 실으면 3B 모델이 과거 답을 베끼고
    // 도구 호출을 건너뛰는 현상이 생기므로, 최근 사용자 질문 주제만 남긴다.
    final userQuestions = messages
        .where(
          (m) =>
              m.role == AiMessageRole.user &&
              !excludeIds.contains(m.id) &&
              m.text.trim().isNotEmpty,
        )
        .toList();
    final recent = userQuestions.length > 3
        ? userQuestions.sublist(userQuestions.length - 3)
        : userQuestions;
    if (recent.isEmpty) return '';

    final lines = <String>[];
    for (final msg in recent) {
      final clean = msg.text.replaceAll(RegExp(r'\s+'), ' ').trim();
      final clipped = clean.length > 80 ? '${clean.substring(0, 80)}…' : clean;
      lines.add('이전 질문: $clipped');
    }
    return lines.join('\n');
  }

  static const _contextExceededMessage =
      '대화가 길어져서 기기 내 AI 용량을 넘었어요. 오른쪽 위 휴지통 버튼으로 대화를 비우고 다시 물어봐 주세요.';

  AiChatMessage? _findMessage(String messageId) {
    final idx = messages.indexWhere((m) => m.id == messageId);
    return idx == -1 ? null : messages[idx];
  }

  void _updateAssistantMessage(
    String messageId, {
    String? content,
    bool? isError,
    bool? isThinking,
    List<AiThoughtStep>? steps,
    List<AiInfoCard>? cards,
    List<AiSuggestion>? suggestions,
    Duration? thinkingDuration,
  }) {
    final idx = messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return;
    messages[idx] = messages[idx].copyWith(
      text: content,
      isError: isError,
      isThinking: isThinking,
      steps: steps,
      cards: cards,
      suggestions: suggestions,
      thinkingDuration: thinkingDuration,
    );
  }

  void _finishThinking(
    String messageId,
    Stopwatch stopwatch, {
    bool stopped = false,
  }) {
    final current = _findMessage(messageId);
    if (current == null || !current.isThinking) return;
    stopwatch.stop();
    _updateAssistantMessage(
      messageId,
      isThinking: false,
      thinkingDuration: stopwatch.elapsed,
      steps: _finishPendingSteps(current.steps, stopped: stopped),
    );
  }

  /// 모호한 단독 질문("셔틀 시간표좀", "지하철 시간표좀" 등)은
  /// 3B 모델 호출 전에 확정적으로 역질문 + 선택 버튼을 입력창 위에 즉시 띄운다.
  Future<bool> _tryHandlePreClarification({
    required String text,
    required String userMessageId,
    required Stopwatch stopwatch,
    AiNearbyPlace? nearbyPlace,
  }) async {
    isGenerating.value = true;
    try {
      final pre = await tryBuildPreClarification(
        text,
        shuttleRepository: _shuttleRepository,
        cachedStations: _stationsCache,
        onStationsLoaded: (s) => _stationsCache = s,
        nowProvider: _nowProvider,
        nearbyPlace: nearbyPlace,
      );
      if (pre == null) return false;

      stopwatch.stop();
      pendingClarification.value = pre.clarification;
      _pendingClarificationUserMsgId = userMessageId;
      _activeAssistantId = null;
      isGenerating.value = false;
      return true;
    } catch (_) {
      // 사전 확인 실패 시 정상적으로 AI 경로로 폴백한다.
      return false;
    }
  }

  List<AiThoughtStep> _buildInitialSteps({
    required bool needsInit,
    required bool shouldCompact,
    required String systemPrompt,
    required String compactSummary,
    required String turnPrompt,
  }) {
    if (needsInit) {
      return [
        AiThoughtStep(
          id: _initStepId,
          label: '기기 내 AI 세션 준비 중',
          status: AiThoughtStatus.running,
          debugInput: systemPrompt.isEmpty ? null : systemPrompt,
        ),
      ];
    }
    if (shouldCompact) {
      return [
        AiThoughtStep(
          id: _compactStepId,
          label: '이전 대화 메모리 정리 중',
          detail: '최근 2턴 핵심 맥락만 유지',
          status: AiThoughtStatus.running,
          debugInput: compactSummary,
        ),
      ];
    }
    return [
      AiThoughtStep(
        id: _analyzeStepId,
        label: '질문 의도 파악 중',
        status: AiThoughtStatus.running,
        debugInput: turnPrompt,
      ),
    ];
  }

  void _startAnalyzeStep(String assistantId, String turnPrompt) {
    _analyzeStopwatch = Stopwatch()..start();
    _upsertStep(
      assistantId,
      AiThoughtStep(
        id: _analyzeStepId,
        label: '질문 의도 파악 중',
        status: AiThoughtStatus.running,
        debugInput: turnPrompt,
      ),
    );
  }

  Future<bool> _prepareSessionForTurn({
    required String assistantId,
    required bool needsInit,
    required bool shouldCompact,
    required String systemPrompt,
    required String compactSummary,
    required String turnPrompt,
    required Stopwatch stopwatch,
  }) async {
    if (needsInit) {
      final initSw = Stopwatch()..start();
      final ready = await ensureInitialized();
      initSw.stop();
      if (_stoppedByUser) {
        _finishThinking(assistantId, stopwatch, stopped: true);
        _updateAssistantMessage(assistantId, content: '응답 생성을 멈췄어요.');
        return false;
      }
      if (!ready) {
        _finishThinking(assistantId, stopwatch, stopped: true);
        _updateAssistantMessage(
          assistantId,
          content: '기기 내 AI를 준비하지 못했어요. 잠시 후 다시 시도해 주세요.',
          isError: true,
        );
        return false;
      }
      _upsertStep(
        assistantId,
        AiThoughtStep(
          id: _initStepId,
          label: '기기 내 AI 세션 준비 완료',
          status: AiThoughtStatus.done,
          elapsed: initSw.elapsed,
          debugInput: systemPrompt.isEmpty ? null : systemPrompt,
        ),
      );
      _startAnalyzeStep(assistantId, turnPrompt);
      return true;
    }

    if (shouldCompact) {
      final compactSw = Stopwatch()..start();
      var compacted = false;
      try {
        compacted = await _client.compact(compactSummary);
      } catch (_) {
        compacted = false;
      }
      compactSw.stop();
      if (_stoppedByUser) {
        _finishThinking(assistantId, stopwatch, stopped: true);
        _updateAssistantMessage(assistantId, content: '응답 생성을 멈췄어요.');
        return false;
      }
      if (compacted) {
        _turnsSinceCompact = 0;
        _toolCallsSinceCompact = 0;
      }
      _upsertStep(
        assistantId,
        AiThoughtStep(
          id: _compactStepId,
          label: compacted ? '이전 대화 메모리 정리 완료' : '메모리 정리 건너뜀',
          detail: compacted ? '오래된 조회 기록을 비우고 최근 맥락만 유지' : null,
          status: AiThoughtStatus.done,
          elapsed: compactSw.elapsed,
          debugInput: compactSummary,
        ),
      );
      _startAnalyzeStep(assistantId, turnPrompt);
    }
    return true;
  }

  void _handleGenerationError({
    required String assistantId,
    required Object error,
    required Stopwatch stopwatch,
    required bool hasBuffer,
    required bool isStreamError,
  }) {
    _finishThinking(assistantId, stopwatch, stopped: _stoppedByUser);
    if (isStreamError && _stoppedByUser) {
      if (!hasBuffer) {
        _updateAssistantMessage(assistantId, content: '응답 생성을 멈췄어요.');
      }
    } else if (isAiContextWindowExceededError(error)) {
      _updateAssistantMessage(
        assistantId,
        content: _contextExceededMessage,
        isError: true,
      );
    } else if (!isStreamError || !hasBuffer) {
      _updateAssistantMessage(
        assistantId,
        content: '답변을 생성하는 중 문제가 발생했어요.',
        isError: true,
      );
    }
  }

  Future<bool> _recoverMissingToolCall({
    required String assistantId,
    required String userMessageId,
    required String userText,
    required List<AiToolDomain> domains,
    required String rawModelText,
    required Stopwatch stopwatch,
  }) async {
    final result = await executeDirectToolFallback(
      userMessage: userText,
      domains: domains,
      shuttleRepository: _shuttleRepository,
      subwayRepository: _subwayRepository,
      weatherRepository: _weatherRepository,
      noticeRepository: _noticeRepository,
      busTimesLoader: _busTimesLoader,
      cityBusLiveFetcher: _cityBusLiveFetcher,
      cityBusStopsLoader: _cityBusStopsLoader,
      nowProvider: _nowProvider,
      onStep: _handleThoughtStep,
      onCard: _handleInfoCard,
      onSuggestions: _handleSuggestions,
      onClarification: _handleClarification,
    );
    if (_stoppedByUser) {
      _finishThinking(assistantId, stopwatch, stopped: true);
      _updateAssistantMessage(assistantId, content: '응답 생성을 멈췄어요.');
      return true;
    }
    if (!result.succeeded || result.text.trim().isEmpty) {
      return false;
    }

    final clarification = _activeClarification;
    if (clarification != null && _pendingCards.isEmpty) {
      stopwatch.stop();
      messages.removeWhere((m) => m.id == assistantId);
      pendingClarification.value = clarification;
      _pendingClarificationUserMsgId = userMessageId;
      return true;
    }

    _finishThinking(assistantId, stopwatch);
    final current = _findMessage(assistantId);
    List<AiThoughtStep>? updatedSteps;
    if (current != null && current.steps.isNotEmpty) {
      final updated = List<AiThoughtStep>.from(current.steps);
      final composeIdx = updated.indexWhere((s) => s.id == _composeStepId);
      final targetIdx = composeIdx != -1
          ? composeIdx
          : updated.indexWhere((s) => s.id == _analyzeStepId);
      if (targetIdx != -1) {
        final modelPreview =
            rawModelText.trim().isEmpty ? '(빈 응답)' : rawModelText.trim();
        updated[targetIdx] = updated[targetIdx].copyWith(
          debugOutput:
              '[도구 미호출 감지 → 직접 조회 복구]\n원본 모델 응답: $modelPreview\n복구 응답: ${result.text}',
        );
        updatedSteps = updated;
      }
    }

    _updateAssistantMessage(
      assistantId,
      content: result.text,
      steps: updatedSteps,
      cards: _pendingCards.isEmpty
          ? null
          : List<AiInfoCard>.unmodifiable(_pendingCards),
    );
    if (_pendingSuggestions.isNotEmpty) {
      pendingClarification.value = AiClarification(
        question: '',
        suggestions: _pendingSuggestions,
      );
      _pendingClarificationUserMsgId = null;
    }
    _turnsSinceCompact++;
    return true;
  }

  void _finalizeAssistantTurn({
    required String assistantId,
    required String userMessageId,
    required String rawBufferText,
    required Stopwatch stopwatch,
    bool forceContentUpdate = false,
  }) {
    _finishThinking(assistantId, stopwatch, stopped: _stoppedByUser);
    final clarification = _activeClarification;
    final current = _findMessage(assistantId);
    final useClarificationText =
        clarification != null &&
        _pendingCards.isEmpty &&
        (current?.cards.isEmpty ?? true);

    if (useClarificationText) {
      messages.removeWhere((m) => m.id == assistantId);
      pendingClarification.value = clarification;
      _pendingClarificationUserMsgId = userMessageId;
      return;
    }

    if (rawBufferText.isEmpty) {
      _updateAssistantMessage(
        assistantId,
        content: _stoppedByUser
            ? '응답 생성을 멈췄어요.'
            : '빈 응답이 돌아왔어요. 다시 물어봐 주세요.',
        isError: !_stoppedByUser,
      );
      return;
    }

    final rawText = rawBufferText;
    final verification = _pendingCards.isNotEmpty
        ? verifyAnswerAgainstCards(
            modelText: rawText,
            cards: _pendingCards,
          )
        : (text: rawText, corrected: false, reason: null);

    List<AiThoughtStep>? updatedSteps;
    if (current != null && current.steps.isNotEmpty) {
      final updated = List<AiThoughtStep>.from(current.steps);
      final composeIdx = updated.indexWhere((s) => s.id == _composeStepId);
      final targetIdx = composeIdx != -1
          ? composeIdx
          : updated.indexWhere((s) => s.id == _analyzeStepId);
      if (targetIdx != -1) {
        final debugOut = verification.corrected
            ? '[시각 검증 교정: ${verification.reason}]\n원본: $rawText\n교정: ${verification.text}'
            : rawText;
        updated[targetIdx] = updated[targetIdx].copyWith(debugOutput: debugOut);
        updatedSteps = updated;
      }
    }

    // 답변 텍스트 정리가 끝난 시점에 시각 검증을 마친 본문과 정보 카드를 함께 노출한다.
    _updateAssistantMessage(
      assistantId,
      content: (verification.corrected || forceContentUpdate)
          ? verification.text
          : null,
      steps: updatedSteps,
      cards: _pendingCards.isEmpty
          ? null
          : List<AiInfoCard>.unmodifiable(_pendingCards),
    );
    if (_pendingSuggestions.isNotEmpty) {
      pendingClarification.value = AiClarification(
        question: '',
        suggestions: _pendingSuggestions,
      );
      _pendingClarificationUserMsgId = null;
    }
    _turnsSinceCompact++;
  }

  void _resetActiveTurnState() {
    _activeSubscription = null;
    _activeCompleter = null;
    _activeAssistantId = null;
    _activeClarification = null;
    _pendingCards.clear();
    _pendingSuggestions = const [];
    _analyzeStopwatch = null;
    _composeStopwatch = null;
    _hasToolCallInTurn = false;
    _stoppedByUser = false;
    isGenerating.value = false;
  }

  Future<void> sendMessage(
    String rawText, {
    String? displayText,
    String? replaceUserMessageId,
  }) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty || isGenerating.value) return;

    // 입력창 위 역질문이 열려 있을 때 사용자가 짧게 입력한 답("천안역", "천캠" 등)도
    // 대응되는 선택지의 완성 프롬프트로 자동 확장해 3B 모델의 문맥 유실을 막는다.
    final matchedSuggestion = displayText == null
        ? _matchPendingSuggestion(trimmed)
        : null;
    final effectiveReplaceId =
        replaceUserMessageId ??
        (matchedSuggestion != null ? _pendingClarificationUserMsgId : null);

    // 새 턴이 시작되면 기존 입력창 위 역질문 창은 즉시 닫는다.
    pendingClarification.value = null;
    _pendingClarificationUserMsgId = null;

    final text = matchedSuggestion?.prompt ?? trimmed;
    final bubbleText =
        (displayText ??
                (matchedSuggestion != null && effectiveReplaceId != null
                    ? matchedSuggestion.prompt
                    : trimmed))
            .trim();

    late final String userMessageId;
    final replaceIdx = effectiveReplaceId == null
        ? -1
        : messages.indexWhere((m) => m.id == effectiveReplaceId);
    if (replaceIdx != -1) {
      userMessageId = messages[replaceIdx].id;
      messages[replaceIdx] = messages[replaceIdx].copyWith(text: bubbleText);
    } else {
      userMessageId = _nextId();
      messages.add(
        AiChatMessage(
          id: userMessageId,
          role: AiMessageRole.user,
          text: bubbleText,
          createdAt: DateTime.now(),
        ),
      );
    }

    final assistantId = _nextId();
    _activeAssistantId = assistantId;
    _activeClarification = null;
    _pendingCards.clear();
    _pendingSuggestions = const [];
    _hasToolCallInTurn = false;
    final startedAt = DateTime.now();
    final stopwatch = Stopwatch()..start();

    final nearby = nearbyPlace.value;
    unawaited(refreshNearbyPlace());

    if (displayText == null && matchedSuggestion == null) {
      final handled = await _tryHandlePreClarification(
        text: text,
        userMessageId: userMessageId,
        stopwatch: stopwatch,
        nearbyPlace: nearby,
      );
      if (handled) return;
    }

    final locationRewrite = (displayText == null && matchedSuggestion == null)
        ? applyNearbyOriginIfNeeded(text, nearby)
        : null;
    final effectiveText = locationRewrite?.rewrittenPrompt ?? text;

    final requiredDomains = detectAiToolDomains(effectiveText);
    final gateStreamingUntilTool = requiredDomains.isNotEmpty;

    final needsInit = !isInitialized.value;
    final needsCompact =
        !needsInit &&
        (_turnsSinceCompact >= _maxTurnsBeforeCompact ||
            _toolCallsSinceCompact >= _maxToolCallsBeforeCompact);
    final compactSummary = needsCompact
        ? _buildRecentConversationSummary(
            excludeIds: {userMessageId, assistantId},
          )
        : '';
    final shouldCompact = needsCompact && compactSummary.isNotEmpty;
    final turnPrompt = _client.formatTurnPrompt(effectiveText);
    final systemPrompt = _client.systemInstructions;

    final initialSteps = <AiThoughtStep>[
      if (locationRewrite != null)
        AiThoughtStep(
          id: 'nearby_origin',
          label: '현재 위치 기준 출발지 적용',
          detail: locationRewrite.appliedPlace.badgeText,
          status: AiThoughtStatus.done,
        ),
      ..._buildInitialSteps(
        needsInit: needsInit,
        shouldCompact: shouldCompact,
        systemPrompt: systemPrompt,
        compactSummary: compactSummary,
        turnPrompt: turnPrompt,
      ),
    ];
    if (!needsInit && !shouldCompact) {
      _analyzeStopwatch = Stopwatch()..start();
    }

    messages.add(
      AiChatMessage(
        id: assistantId,
        role: AiMessageRole.assistant,
        text: '',
        createdAt: startedAt,
        isThinking: true,
        thinkingStartedAt: startedAt,
        steps: initialSteps,
      ),
    );
    isGenerating.value = true;
    _stoppedByUser = false;

    try {
      final ready = await _prepareSessionForTurn(
        assistantId: assistantId,
        needsInit: needsInit,
        shouldCompact: shouldCompact,
        systemPrompt: systemPrompt,
        compactSummary: compactSummary,
        turnPrompt: turnPrompt,
        stopwatch: stopwatch,
      );
      if (!ready) return;

      final buffer = StringBuffer();
      final completer = Completer<void>();
      _activeCompleter = completer;
      var streamVisible = false;
      Object? streamError;

      await _activeSubscription?.cancel();
      _activeSubscription = _client.generateStream(turnPrompt).listen(
        (chunk) {
          buffer.write(chunk);
          // 실시간 정보 질문은 도구가 1회 이상 호출되기 전까지 스트리밍을 화면에 노출하지 않아
          // 도구 미호출 환각 문장이 깜빡이는 현상을 원천 차단한다.
          final hasGroundedTool =
              _hasToolCallInTurn ||
              _pendingCards.isNotEmpty ||
              _activeClarification != null;
          if (gateStreamingUntilTool && !hasGroundedTool) {
            return;
          }
          if (!streamVisible && buffer.isNotEmpty) {
            _finishThinking(assistantId, stopwatch);
            streamVisible = true;
          }
          final clarification = _activeClarification;
          final current = _findMessage(assistantId);
          final useClarification =
              clarification != null &&
              _pendingCards.isEmpty &&
              (current?.cards.isEmpty ?? true);
          _updateAssistantMessage(
            assistantId,
            content: useClarification
                ? clarification.question
                : buffer.toString(),
          );
        },
        onError: (Object error) {
          streamError = error;
          _handleGenerationError(
            assistantId: assistantId,
            error: error,
            stopwatch: stopwatch,
            hasBuffer: streamVisible && buffer.isNotEmpty,
            isStreamError: true,
          );
          if (!completer.isCompleted) completer.complete();
        },
        onDone: () {
          if (!completer.isCompleted) completer.complete();
        },
        cancelOnError: true,
      );

      await completer.future;
      if (_stoppedByUser) {
        _finishThinking(assistantId, stopwatch, stopped: true);
        if (!streamVisible || buffer.isEmpty) {
          _updateAssistantMessage(assistantId, content: '응답 생성을 멈췄어요.');
        }
        return;
      }
      if (streamError != null) return;

      final missingToolCall =
          requiredDomains.isNotEmpty &&
          !_hasToolCallInTurn &&
          _pendingCards.isEmpty &&
          _activeClarification == null;

      if (missingToolCall) {
        final recovered = await _recoverMissingToolCall(
          assistantId: assistantId,
          userMessageId: userMessageId,
          userText: effectiveText,
          domains: requiredDomains,
          rawModelText: buffer.toString(),
          stopwatch: stopwatch,
        );
        if (recovered || _stoppedByUser) return;
      }

      _finalizeAssistantTurn(
        assistantId: assistantId,
        userMessageId: userMessageId,
        rawBufferText: buffer.toString(),
        stopwatch: stopwatch,
        forceContentUpdate: !streamVisible,
      );
    } catch (error) {
      _handleGenerationError(
        assistantId: assistantId,
        error: error,
        stopwatch: stopwatch,
        hasBuffer: false,
        isStreamError: false,
      );
    } finally {
      _resetActiveTurnState();
    }
  }

  /// 셔틀 구간 카드의 출발·도착 바꾸기(⇄) 버튼 처리.
  /// 3B 모델을 다시 거치지 않고 ShuttleRepository로 반대 방향을 즉시 조회해 카드를 제자리에서 뒤집는다.
  Future<void> reverseShuttleCard({
    required String messageId,
    required AiShuttleJourneyCard card,
  }) async {
    final msgIdx = messages.indexWhere((m) => m.id == messageId);
    if (msgIdx == -1) return;

    try {
      final stations =
          _stationsCache ??= await _shuttleRepository.fetchStations();
      final now = DateTime.now();
      final dateStr = DateFormat('yyyy-MM-dd').format(now);
      final res = await queryShuttleJourney(
        shuttleRepo: _shuttleRepository,
        rawStations: stations,
        originInput: card.destination,
        destInput: card.origin,
        dateStr: dateStr,
        now: now,
        afterStr: card.afterTime,
      );

      final updatedCard =
          res.card ??
          AiShuttleJourneyCard(
            origin: card.destination,
            destination: card.origin,
            dateLabel: card.dateLabel,
            scheduleType: card.scheduleType,
            totalCount: 0,
            journeys: const [],
            afterTime: card.afterTime,
          );

      final freshIdx = messages.indexWhere((m) => m.id == messageId);
      if (freshIdx == -1) return;
      final current = messages[freshIdx];
      final updatedCards = current.cards
          .map((c) => identical(c, card) ? updatedCard : c)
          .toList();
      messages[freshIdx] = current.copyWith(cards: updatedCards);
    } catch (_) {
      // 네트워크 일시 오류 시 기존 카드를 유지한다.
    }
  }

  Future<void> clearConversation() async {
    await stopGeneration();
    messages.clear();
    pendingClarification.value = null;
    _pendingClarificationUserMsgId = null;
    _turnsSinceCompact = 0;
    _toolCallsSinceCompact = 0;
    if (isInitialized.value) {
      try {
        await _client.reset();
      } catch (_) {
        isInitialized.value = false;
      }
    }
  }
}
