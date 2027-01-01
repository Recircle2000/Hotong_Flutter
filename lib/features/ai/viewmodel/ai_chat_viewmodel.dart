import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/ai_error_report_service.dart';
import 'package:hsro/features/ai/services/ai_local_lookup_service.dart';
import 'package:hsro/features/ai/services/ai_service.dart';
import 'package:hsro/features/ai/services/server_ai_client.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/tools/answer_grounding_verifier.dart';
import 'package:hsro/features/ai/tools/city_bus_live_service.dart';
import 'package:hsro/features/ai/viewmodel/ai_conversation_context.dart';
import 'package:hsro/features/ai/viewmodel/ai_thought_steps.dart';
import 'package:hsro/features/notice/repository/notice_repository.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:hsro/features/subway/repository/subway_repository.dart';
import 'package:hsro/features/taxi/repository/taxi_repository.dart';
import 'package:hsro/features/weather/repository/weather_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 질문 하나와 그 답변. 답변이 끝날 때까지 함께 넘겨 쓴다.
class _AiTurn {
  _AiTurn({required this.userMessageId, required this.assistantId});

  final String userMessageId;
  final String assistantId;
  final DateTime startedAt = DateTime.now();
  final Stopwatch stopwatch = Stopwatch()..start();
}

/// 이번 질문 전에 기기 내 AI 세션을 준비하거나 정리할지에 대한 계획.
typedef _SessionPlan = ({
  bool needsInit,

  /// 값이 있으면 이 요약만 남기고 이전 대화를 비운다.
  String? compactSummary,
  String systemPrompt,
  String turnPrompt,
});

/// 호통 AI 대화창의 상태와 질문 처리 순서를 맡는다.
///
/// - 이전 대화를 잇고 서버로 보낼 글을 만드는 규칙: `ai_conversation_context.dart`
/// - 생각 과정 단계: `ai_thought_steps.dart`
/// - 앱이 직접 하는 조회: [AiLocalLookupService]
class AiChatViewModel extends GetxController {
  AiChatViewModel({
    HsroAiClient? client,
    ShuttleRepository? shuttleRepository,
    SubwayRepository? subwayRepository,
    WeatherRepository? weatherRepository,
    NoticeRepository? noticeRepository,
    TaxiRepository? taxiRepository,
    Future<Map<String, dynamic>> Function()? busTimesLoader,
    CityBusLiveFetcher? cityBusLiveFetcher,
    CityBusStopsLoader? cityBusStopsLoader,
    DateTime Function()? nowProvider,
    AiPositionProvider? positionProvider,
    AiErrorReportService? errorReportService,
  }) : _client = client ?? HybridHsroAiClient(),
       _errorReportService = errorReportService ?? AiErrorReportService(),
       _lookup = AiLocalLookupService(
         shuttleRepository: shuttleRepository,
         subwayRepository: subwayRepository,
         weatherRepository: weatherRepository,
         noticeRepository: noticeRepository,
         taxiRepository: taxiRepository,
         busTimesLoader: busTimesLoader,
         cityBusLiveFetcher: cityBusLiveFetcher,
         cityBusStopsLoader: cityBusStopsLoader,
         nowProvider: nowProvider,
         positionProvider: positionProvider,
       );

  final HsroAiClient _client;
  final AiErrorReportService _errorReportService;
  final AiLocalLookupService _lookup;
  DateTime? _lastLocationRefreshAt;

  /// OS 내장 AI 모델 + Tool Calling 지원 여부.
  /// 미지원 기기에서는 항상 false로 남아 홈 AI 버튼을 숨긴다.
  final isAvailable = false.obs;
  final isCheckingAvailability = true.obs;
  final isInitialized = false.obs;
  final isGenerating = false.obs;
  final messages = <AiChatMessage>[].obs;
  final reportedMessageIds = <String>{}.obs;

  /// 입력창 위에 띄워 한 손으로 바로 선택할 수 있는 현재 역질문/선택지 창.
  final pendingClarification = Rxn<AiClarification>();

  /// 현재 위치 반경 2km 내에서 감지된 가장 가까운 정류장/캠퍼스.
  /// 위치 권한이 없거나 반경 밖이면 null을 유지한다.
  final nearbyPlace = Rxn<AiNearbyPlace>();

  /// 디버그 빌드 전용 가상 위치 오버라이드 라벨 (미설정 또는 릴리즈 시 null).
  final debugLocationLabel = RxnString(AiDebugLocationOverride.current?.label);

  /// 서버 AI 기기당 일일 남은 호출 한도 (온디바이스 전용이면 null).
  final dailyQuota = Rxn<AiDailyQuota>();

  /// 첫 화면 추천 질문에 쓸 현재 위치. 누르면 그대로 AI에 보내므로 서버 AI일 때는 쓰지 않는다.
  AiNearbyPlace? get quickPromptPlace {
    final place = nearbyPlace.value;
    return isAvailable.value && !_client.isServerBacked ? place : null;
  }

  /// 첫 화면 추천 질문(기기 내 AI일 때만 현재 위치에 맞게 구성).
  List<String> get quickPrompts =>
      buildLocationAwareQuickPrompts(quickPromptPlace);

  /// 서버 일일 호출 한도가 모두 소진(0회)되었는지 여부.
  bool get isQuotaExhausted => dailyQuota.value?.isExhausted == true;

  /// 서버 한도 소진 시 기기 내 온디바이스 AI 폴백이 가능한지 여부.
  bool get supportsOnDeviceFallback => _client.supportsOnDeviceFallback;

  /// 서버 일일 한도 소진으로 온디바이스 폴백 모드가 활성화된 상태인지 여부.
  bool get isOnDeviceFallbackActive =>
      _client.isServerBacked && isQuotaExhausted && supportsOnDeviceFallback;

  /// 이번 질문을 서버 AI가 처리하는지 여부 (한도 소진으로 온디바이스가 답하면 false).
  bool get _serverCanAnswer =>
      _client.isServerBacked && !isOnDeviceFallbackActive;

  /// 요금·환승·분실물·학사일정 안내까지 답할 수 있는지 여부. 이 안내는 서버 AI에만 있다.
  /// 가용성을 확인하는 동안에는 문구가 바뀌며 깜빡이지 않도록 서버 기준으로 본다.
  bool get canAnswerCampusGuides {
    final checking = isCheckingAvailability.value;
    final exhausted = isQuotaExhausted;
    return checking ||
        (_client.isServerBacked && !(exhausted && supportsOnDeviceFallback));
  }

  /// 상단 앱바 부제목 (서버 연동 vs 온디바이스 전환).
  String get engineSubtitle {
    if (isOnDeviceFallbackActive) return '온디바이스';
    if (isQuotaExhausted) return '${_client.engineSubtitle} · 한도 초과';
    return _client.engineSubtitle;
  }

  /// 사용자가 상단바에서 답변할 AI를 고를 수 있는지 여부.
  bool get supportsEngineChoice => _client.supportsEngineChoice;

  /// 지금 질문을 처리하는 AI.
  AiEngine get activeEngine =>
      _serverCanAnswer ? AiEngine.cloud : AiEngine.onDevice;

  /// 클라우드를 고를 수 없는 이유 (고를 수 있으면 null).
  String? get cloudBlockedReason {
    if (!_client.isCloudAvailable) return '지금은 연결할 수 없어요';
    if (isQuotaExhausted) return '오늘 한도를 모두 썼어요 · 자정 초기화';
    return null;
  }

  /// 온디바이스를 고를 수 없는 이유 (고를 수 있으면 null).
  String? get onDeviceBlockedReason =>
      _client.supportsOnDeviceFallback ? null : '이 기기에서는 지원하지 않아요';

  static const _enginePreferenceKey = 'ai_preferred_engine';
  static const _introSeenKey = 'ai_intro_seen';
  bool _isFirstVisit = false;

  static const _locationCacheTtl = Duration(seconds: 45);

  StreamSubscription<String>? _activeSubscription;
  Completer<void>? _activeCompleter;
  String? _activeAssistantId;
  String? _pendingClarificationUserMsgId;
  AiClarification? _activeClarification;
  final List<AiInfoCard> _pendingCards = [];
  List<AiSuggestion> _pendingSuggestions = const [];
  final _stepTracker = AiThoughtStepTracker();
  bool _hasToolCallInTurn = false;
  bool _stoppedByUser = false;
  int _messageSeq = 0;
  int _turnsSinceCompact = 0;
  int _toolCallsSinceCompact = 0;

  /// 현재 위치로 답한 시내버스 안내 대신 서버 기록에 남기는 문장. 위치를 짐작할 정보를 넣지 않는다.
  static const _nearbyBusHistoryText = '현재 위치에서 가까운 정류장 기준으로 시내버스를 안내했어요.';
  static const _nearbyBusStepId = 'nearby_city_bus';

  /// 앱이 조회한 택시팟 대신 서버 기록에 남기는 문장. 팟 정보나 로그인 상태를 넣지 않는다.
  static const _taxiPartyHistoryText = '택시팟을 앱에서 조회해 안내했어요.';
  static const _taxiPartyStepId = 'find_taxi_party';

  static const _stoppedText = '응답 생성을 멈췄어요.';
  static const _contextExceededMessage =
      '대화가 길어져서 기기 내 AI 용량을 넘었어요. 오른쪽 위 휴지통 버튼으로 대화를 비우고 다시 물어봐 주세요.';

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
    _errorReportService.dispose();
    super.onClose();
  }

  Future<void> checkAvailability() async {
    isCheckingAvailability.value = true;
    try {
      await _restorePreferredEngine();
      await _restoreFirstVisit();
      final available = await _client.isAvailable();
      isAvailable.value = available;
      if (available && _client.isServerBacked) {
        unawaited(refreshDailyQuota());
      } else {
        dailyQuota.value = null;
      }
    } catch (_) {
      isAvailable.value = false;
      dailyQuota.value = null;
    } finally {
      isCheckingAvailability.value = false;
    }
  }

  Future<void> _restorePreferredEngine() async {
    if (!_client.supportsEngineChoice) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_enginePreferenceKey);
      if (saved == AiEngine.onDevice.name) {
        _client.setPreferredEngine(AiEngine.onDevice);
      }
    } catch (_) {
      // 저장된 선택을 읽지 못하면 기본값(클라우드 우선)을 쓴다.
    }
  }

  Future<void> _restoreFirstVisit() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _isFirstVisit = !(prefs.getBool(_introSeenKey) ?? false);
    } catch (_) {
      // 읽지 못하면 매번 재생될 수 있으므로 이미 본 것으로 둔다.
      _isFirstVisit = false;
    }
  }

  /// 처음 들어온 창이면 true를 한 번만 돌려주고, 다음부터는 시작 연출이 나오지 않게 기록한다.
  bool consumeFirstVisit() {
    if (!_isFirstVisit) return false;
    _isFirstVisit = false;
    unawaited(_saveIntroSeen());
    return true;
  }

  Future<void> _saveIntroSeen() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_introSeenKey, true);
    } catch (_) {
      // 저장에 실패해도 이번 실행에서는 다시 재생하지 않는다.
    }
  }

  /// 답변할 AI를 바꾸고 다음 실행에도 유지한다. 보이는 대화는 그대로 둔다.
  Future<void> selectEngine(AiEngine engine) async {
    if (!supportsEngineChoice || isGenerating.value) return;
    final blocked = engine == AiEngine.cloud
        ? cloudBlockedReason
        : onDeviceBlockedReason;
    if (blocked != null) return;

    _client.setPreferredEngine(engine);
    // 한도는 클라우드에만 있다. 바로 비워 배지와 한도 초과 안내를 함께 숨긴다.
    if (engine == AiEngine.onDevice) dailyQuota.value = null;
    isInitialized.value = false;
    unawaited(ensureInitialized());
    if (engine == AiEngine.cloud) unawaited(refreshDailyQuota());

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_enginePreferenceKey, engine.name);
    } catch (_) {
      // 저장에 실패해도 이번 실행에서는 고른 AI를 그대로 쓴다.
    }
  }

  /// 서버 AI 모드에서 현재 기기의 오늘 남은 호출 한도를 최신화한다.
  Future<void> refreshDailyQuota() async {
    if (!_client.isServerBacked) {
      dailyQuota.value = null;
      return;
    }
    final quota = await _client.fetchDailyQuota();
    // 조회하는 사이 온디바이스로 바꿨다면 한도를 다시 띄우지 않는다.
    if (quota != null && _client.isServerBacked) {
      dailyQuota.value = quota;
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
    final now = _lookup.now();
    if (!force &&
        _lastLocationRefreshAt != null &&
        now.difference(_lastLocationRefreshAt!) < _locationCacheTtl) {
      return nearbyPlace.value;
    }
    _lastLocationRefreshAt = now;
    AiNearbyPlace? place;
    try {
      place = await _lookup.findNearbyPlace();
    } catch (_) {
      // 위치를 읽지 못하면 근처 정류장이 없는 것으로 본다.
    }
    return nearbyPlace.value = place;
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
    _closeClarification();
    await refreshNearbyPlace(force: true);
  }

  /// 디버그 빌드 전용: 가상 위치 오버라이드를 해제하고 실제 GPS 기준으로 되돌린다.
  Future<void> clearDebugLocation() async {
    if (!kDebugMode) return;
    AiDebugLocationOverride.clear();
    debugLocationLabel.value = null;
    _closeClarification();
    await refreshNearbyPlace(force: true);
  }

  void _handleInfoCard(AiInfoCard card) {
    if (_activeAssistantId == null) return;
    // 같은 경로/캠퍼스/역 재조회만 교체하고, 목적지나 캠퍼스가 다른 같은 타입 카드는 모두 유지한다.
    final key = aiCardIdentityKey(card);
    _pendingCards
      ..removeWhere((existing) => aiCardIdentityKey(existing) == key)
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

  void _openClarification(AiClarification clarification, {String? askedFor}) {
    pendingClarification.value = clarification;
    _pendingClarificationUserMsgId = askedFor;
  }

  void _closeClarification() {
    pendingClarification.value = null;
    _pendingClarificationUserMsgId = null;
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
    final asked = _askedMessageFor(pendingUserId);
    if (asked != null) messages.removeWhere((m) => m.id == asked.id);
    _closeClarification();
    if (pendingUserId != null &&
        messages.isNotEmpty &&
        messages.last.id == pendingUserId) {
      messages.removeLast();
    }
  }

  /// 입력창 위 역질문/선택지 버튼을 눌렀을 때 처리한다.
  /// 사전 역질문 대기 중이었다면 사용자가 쓴 원래 질문 말풍선은 그대로 유지하고,
  /// 내부 AI 전송 프롬프트에만 선택 조건이 결합된 prompt를 전달한다.
  /// 이미 AI 답변이 있는 상태의 후속 선택지라면 짧은 라벨 말풍선을 새로 추가한다.
  ///
  /// 현재 위치가 담긴 선택지는 AI로 보내지 않고 앱이 직접 조회해 답한다.
  Future<void> selectSuggestion(AiSuggestion suggestion) {
    if (isGenerating.value) return Future.value();
    if (suggestion.localLookup != null) return _answerOnDevice(suggestion);
    final askedSteps = _takeAskedSteps(suggestion);
    final replaceUserId = _pendingClarificationUserMsgId;
    _closeClarification();
    final preservedOriginalText = replaceUserId == null
        ? null
        : _findMessage(replaceUserId)?.text;
    return sendMessage(
      suggestion.prompt,
      displayText: preservedOriginalText ?? suggestion.label,
      replaceUserMessageId: replaceUserId,
      askedSteps: askedSteps,
    );
  }

  /// [userMessageId] 질문에 되물은 뒤 남겨 둔, 생각 과정만 있는 메시지.
  AiChatMessage? _askedMessageFor(String? userMessageId) {
    if (userMessageId == null) return null;
    final next = messages.indexWhere((m) => m.id == userMessageId) + 1;
    if (next == 0 || next >= messages.length) return null;
    final message = messages[next];
    return message.role == AiMessageRole.assistant &&
            message.text.isEmpty &&
            message.steps.any((s) => s.isClarification)
        ? message
        : null;
  }

  /// 선택지를 고르면 되물은 과정을 답변의 생각 과정 앞부분으로 옮긴다.
  List<AiThoughtStep> _takeAskedSteps(AiSuggestion selected) {
    final clarification = pendingClarification.value;
    final asked = _askedMessageFor(_pendingClarificationUserMsgId);
    if (clarification == null || asked == null) return const [];
    messages.removeWhere((m) => m.id == asked.id);
    return [
      // 새 답변의 단계와 id가 겹치면 덮어써지므로 구분해 둔다.
      for (final step in asked.steps)
        (step.isClarification
                ? buildAiClarificationStep(clarification, selected: selected)
                : step)
            .copyWith(id: 'asked_${step.id}'),
    ];
  }

  /// 답 대신 되물었을 때 역질문 창을 열고, 거기까지의 생각 과정은 메시지로 남긴다.
  void _showClarification(
    _AiTurn turn,
    AiClarification clarification, {
    String rawModelText = '',
  }) {
    _finishThinking(turn);
    final usage = _client.consumeLastTurnUsage();
    final steps = _findMessage(turn.assistantId)?.steps ?? const [];
    final answerIdx = findAiAnswerStepIndex(steps);
    _updateAssistantMessage(
      turn.assistantId,
      content: '',
      steps: [
        for (final (index, step) in steps.indexed)
          index == answerIdx
              ? step.copyWith(
                  debugOutput: step.debugOutput ?? rawModelText,
                  tokenUsage: usage,
                )
              // 답변에 쓴 정보가 아니므로 '앱 정보 N건'에는 세지 않는다.
              : step.copyWith(isTool: false),
        buildAiClarificationStep(clarification),
      ],
    );
    _openClarification(clarification, askedFor: turn.userMessageId);
  }

  /// 답변 뒤에 이어서 고를 수 있는 선택지를 띄우고 생각 과정에도 남긴다.
  void _showFollowUpOptions(String assistantId, AiClarification options) {
    _openClarification(options);
    final steps = _findMessage(assistantId)?.steps ?? const [];
    _updateAssistantMessage(
      assistantId,
      steps: [...steps, buildAiFollowUpStep(options)],
    );
  }

  /// 질문 말풍선을 놓고 답변할 차례를 시작한다.
  /// [replaceUserMessageId]가 있으면 되물었던 원래 질문의 말풍선을 그대로 쓴다.
  _AiTurn _beginTurn(
    String bubbleText, {
    required bool keepOnDevice,
    String? replaceUserMessageId,
  }) {
    final replaceIdx = replaceUserMessageId == null
        ? -1
        : messages.indexWhere((m) => m.id == replaceUserMessageId);
    final userMessageId = replaceIdx == -1
        ? _nextId()
        : messages[replaceIdx].id;
    final turn = _AiTurn(userMessageId: userMessageId, assistantId: _nextId());
    if (replaceIdx == -1) {
      messages.add(
        AiChatMessage(
          id: userMessageId,
          role: AiMessageRole.user,
          text: bubbleText,
          createdAt: turn.startedAt,
          keepOnDevice: keepOnDevice,
        ),
      );
    } else {
      messages[replaceIdx] = messages[replaceIdx].copyWith(
        text: bubbleText,
        keepOnDevice: keepOnDevice,
      );
    }
    _activeAssistantId = turn.assistantId;
    _activeClarification = null;
    _pendingCards.clear();
    _pendingSuggestions = const [];
    _hasToolCallInTurn = false;
    return turn;
  }

  /// 생각 중인 답변 말풍선을 놓고 생성을 시작한다.
  void _startThinking(
    _AiTurn turn, {
    required bool keepOnDevice,
    required List<AiThoughtStep> steps,
  }) {
    messages.add(
      AiChatMessage(
        id: turn.assistantId,
        role: AiMessageRole.assistant,
        text: '',
        createdAt: turn.startedAt,
        keepOnDevice: keepOnDevice,
        isThinking: true,
        thinkingStartedAt: turn.startedAt,
        steps: steps,
      ),
    );
    _stoppedByUser = false;
    isGenerating.value = true;
  }

  /// 현재 위치가 담긴 선택지를 AI 없이 앱이 직접 조회해 답한다.
  /// 이 대화는 [AiChatMessage.keepOnDevice]로 표시해 다음 질문의 기록에도 싣지 않는다.
  Future<void> _answerOnDevice(
    AiSuggestion suggestion, {
    String? displayText,
  }) async {
    final lookup = suggestion.localLookup;
    if (lookup == null || isGenerating.value) return;
    _closeClarification();

    final turn = _beginTurn(
      displayText ?? suggestion.label,
      keepOnDevice: true,
    );
    _startThinking(
      turn,
      keepOnDevice: true,
      steps: [
        AiThoughtStep(
          id: 'local_lookup',
          label: '앱에서 직접 조회',
          detail: '현재 위치가 담긴 조건이라 AI 서버로 보내지 않았어요.',
          status: AiThoughtStatus.done,
          debugInput: suggestion.prompt,
          debugOutput: '조회 조건: ${lookup.domain.name} ${lookup.args}',
        ),
      ],
    );

    const failedText = '시간표를 불러오지 못했어요. 잠시 후 다시 시도해 주세요.';
    try {
      final result = await _lookup.runTools(
        userMessage: suggestion.prompt,
        domains: [lookup.domain],
        knownArgs: lookup.args,
        onStep: _handleThoughtStep,
        onCard: _handleInfoCard,
        onSuggestions: _handleSuggestions,
        onClarification: _handleClarification,
      );
      if (_stoppedByUser) return _showStopped(turn);

      _finishThinking(turn);
      final text = result.text.trim();
      final failed = !result.succeeded || text.isEmpty;
      _updateAssistantMessage(
        turn.assistantId,
        content: failed ? failedText : text,
        isError: failed,
        cards: List<AiInfoCard>.unmodifiable(_pendingCards),
      );
      if (_pendingSuggestions.isNotEmpty) {
        final origin = lookup.args['origin'];
        _showFollowUpOptions(
          turn.assistantId,
          AiClarification(
            question: '',
            // 이어지는 선택지에도 현재 위치가 들어 있으므로 똑같이 앱에서 답한다.
            suggestions: [
              for (final s in _pendingSuggestions)
                AiSuggestion(
                  label: s.label,
                  prompt: s.prompt,
                  localLookup: AiLocalLookup(
                    lookup.domain,
                    args: origin == null
                        ? const {}
                        : {'origin': origin, 'destination': s.label},
                  ),
                ),
            ],
          ),
        );
      }
    } catch (_) {
      _finishThinking(turn, stopped: true);
      _updateAssistantMessage(
        turn.assistantId,
        content: failedText,
        isError: true,
      );
    } finally {
      _resetActiveTurnState();
    }
  }

  /// 서버 AI가 현재 위치가 필요하다고 넘긴 시내버스 질문을 기기 안에서 찾아 답한다.
  /// 위치를 쓸 수 없거나 근처에 정류장이 없으면 캠퍼스 기준으로 답하고 이유를 알린다.
  Future<void> _answerNearbyCityBus(
    _AiTurn turn,
    AiNearbyCityBusQuery query, {
    required String userText,
  }) async {
    final messageIdx = messages.indexWhere((m) => m.id == turn.assistantId);
    if (messageIdx == -1) return;
    messages[messageIdx] = messages[messageIdx].copyWith(
      keepOnDevice: true,
      serverHistoryText: _nearbyBusHistoryText,
    );
    const step = AiThoughtStep(
      id: _nearbyBusStepId,
      label: '현재 위치에서 가까운 정류장 찾는 중',
      status: AiThoughtStatus.running,
      isTool: true,
    );
    _handleThoughtStep(step);
    final stepWatch = Stopwatch()..start();

    void finishStep(String detail) => _handleThoughtStep(
      step.copyWith(
        label: '현재 위치에서 가까운 정류장 확인',
        status: AiThoughtStatus.done,
        detail: detail,
        elapsed: stepWatch.elapsed,
        tokenUsage: _client.consumeLastTurnUsage(),
      ),
    );

    final position = await _lookup.precisePosition();
    if (_stoppedByUser) return _showStopped(turn);
    if (position != null) {
      final nearby = await _lookup.findNearbyCityBus(position, query);
      if (_stoppedByUser) return _showStopped(turn);
      if (nearby != null) {
        finishStep(nearby.card.referenceStopName!);
        _finishThinking(turn);
        _updateAssistantMessage(
          turn.assistantId,
          content: nearby.text,
          cards: [nearby.card],
        );
        return;
      }
    }

    final route = query.routeNumber;
    final reason = position == null
        ? '현재 위치를 확인할 수 없어'
        : '근처에서 ${route == null ? '시내버스' : '$route번'} 정류장을 찾지 못해';
    finishStep(position == null ? '위치를 확인할 수 없음' : '근처 정류장 없음');
    final result = await _lookup.runTools(
      // 이어 묻는 질문이라 노선 번호가 빠졌으면 서버가 읽어 낸 번호를 붙인다.
      userMessage: route == null || userText.contains(route)
          ? userText
          : '$route번 $userText',
      domains: const [AiToolDomain.cityBus],
      knownArgs: {
        'campus': query.campus ?? resolveAiCampus(null),
        if (query.destination != null) 'destination': query.destination,
      },
      onStep: _handleThoughtStep,
      onCard: _handleInfoCard,
    );
    if (_stoppedByUser) return _showStopped(turn);
    final failed = !result.succeeded || result.text.trim().isEmpty;
    _finishThinking(turn);
    _updateAssistantMessage(
      turn.assistantId,
      content: failed
          ? '시내버스 정보를 불러오지 못했어요. 잠시 후 다시 시도해 주세요.'
          : '$reason 캠퍼스 기준으로 알려드려요. ${result.text.trim()}',
      isError: failed,
      cards: List<AiInfoCard>.unmodifiable(_pendingCards),
    );
  }

  /// 서버 AI가 조건만 읽어 넘긴 택시팟 질문을 로그인된 계정으로 조회해 답한다.
  /// 다른 정보도 함께 물어 서버가 이미 답했으면 그 답변 뒤에 덧붙인다.
  Future<void> _answerTaxiParty(_AiTurn turn, AiTaxiPartyQuery query) async {
    final messageIdx = messages.indexWhere((m) => m.id == turn.assistantId);
    if (messageIdx == -1) return;
    final answered = messages[messageIdx];
    final previousText = answered.isError ? '' : answered.text.trim();
    messages[messageIdx] = answered.copyWith(
      isError: false,
      keepOnDevice: true,
      serverHistoryText: [
        if (previousText.isNotEmpty) stripAiCardMarkers(previousText),
        _taxiPartyHistoryText,
      ].join(' '),
    );

    const step = AiThoughtStep(
      id: _taxiPartyStepId,
      label: '택시팟 찾는 중',
      status: AiThoughtStatus.running,
      isTool: true,
    );
    _handleThoughtStep(step);
    final stepWatch = Stopwatch()..start();
    final (:card, :text, :failed) = await _lookup.findTaxiParties(query);

    // 팟이 없으면 같은 구간의 셔틀을 함께 보여준다. 이미 셔틀을 답했으면 되풀이하지 않는다.
    AiShuttleJourneyCard? shuttle;
    if (!_stoppedByUser &&
        card != null &&
        card.parties.isEmpty &&
        card.hasFullRoute &&
        !answered.cards.any((c) => aiCardSlotName(c) == 'shuttle')) {
      shuttle = await _lookup.findShuttleForTaxi(query);
    }

    _handleThoughtStep(
      step.copyWith(
        label: '택시팟 찾기',
        status: failed ? AiThoughtStatus.failed : AiThoughtStatus.done,
        elapsed: stepWatch.elapsed,
        tokenUsage: _client.consumeLastTurnUsage(),
      ),
    );
    if (_stoppedByUser) {
      return _showStopped(turn, keepsText: previousText.isNotEmpty);
    }
    _finishThinking(turn);
    _updateAssistantMessage(
      turn.assistantId,
      content: [
        if (previousText.isNotEmpty) previousText,
        shuttle == null ? text : '$text 같은 구간의 셔틀도 함께 보여드릴게요.',
      ].join('\n\n'),
      isError: failed && previousText.isEmpty,
      cards: [...answered.cards, ?card, ?shuttle],
    );
  }

  void _handleThoughtStep(AiThoughtStep step) {
    final current = _findMessage(_activeAssistantId);
    if (current == null) return;

    if (step.isTool) {
      _hasToolCallInTurn = true;
      if (!current.steps.any((s) => s.id == step.id)) _toolCallsSinceCompact++;
    }
    _updateAssistantMessage(
      current.id,
      steps: _stepTracker.apply(
        current.steps,
        step,
        // 서버 모드는 '답변 정리' 단계까지 서버가 보내므로 임시 단계를 붙이지 않는다.
        showsCompose: !_client.isServerBacked && current.isThinking,
      ),
    );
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

  AiChatMessage? _findMessage(String? messageId) =>
      messages.firstWhereOrNull((m) => m.id == messageId);

  void _updateAssistantMessage(
    String messageId, {
    String? content,
    bool? isError,
    bool? isThinking,
    List<AiThoughtStep>? steps,
    List<AiInfoCard>? cards,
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
      thinkingDuration: thinkingDuration,
    );
  }

  void _upsertStep(String messageId, AiThoughtStep step) {
    final current = _findMessage(messageId);
    if (current == null) return;
    _updateAssistantMessage(
      messageId,
      steps: upsertAiThoughtStep(current.steps, step),
    );
  }

  void _finishThinking(_AiTurn turn, {bool stopped = false}) {
    final current = _findMessage(turn.assistantId);
    if (current == null || !current.isThinking) return;
    turn.stopwatch.stop();
    _updateAssistantMessage(
      turn.assistantId,
      isThinking: false,
      thinkingDuration: turn.stopwatch.elapsed,
      steps: _stepTracker.finishPending(current.steps, stopped: stopped),
    );
  }

  /// 사용자가 멈춘 답변을 마무리한다. [keepsText]면 이미 보여 준 본문을 남긴다.
  void _showStopped(_AiTurn turn, {bool keepsText = false}) {
    _finishThinking(turn, stopped: true);
    if (!keepsText) {
      _updateAssistantMessage(turn.assistantId, content: _stoppedText);
    }
  }

  /// 모호한 단독 질문("셔틀 시간표좀", "지하철 시간표좀" 등)은
  /// 3B 모델 호출 전에 확정적으로 역질문 + 선택 버튼을 입력창 위에 즉시 띄운다.
  Future<bool> _askBeforeAnswering(
    _AiTurn turn,
    String text, {
    required AiRecentCards recentCards,
    AiNearbyPlace? nearbyPlace,
  }) async {
    isGenerating.value = true;
    try {
      final pre = await _lookup.buildPreClarification(
        text,
        nearbyPlace: nearbyPlace,
        skip: findInheritableDomains(text, recentCards),
      );
      if (pre == null) return false;

      messages.add(
        AiChatMessage(
          id: turn.assistantId,
          role: AiMessageRole.assistant,
          text: '',
          createdAt: DateTime.now(),
          keepOnDevice: !_client.isServerBacked,
          isThinking: true,
          steps: [pre.step],
        ),
      );
      _showClarification(turn, pre.clarification);
      _activeAssistantId = null;
      isGenerating.value = false;
      return true;
    } catch (_) {
      // 사전 확인 실패 시 정상적으로 AI 경로로 폴백한다.
      return false;
    }
  }

  String _buildDebugInput(
    String turnPrompt, {
    List<AiThoughtStep> steps = const [],
  }) => buildAiDebugInput(
    systemInstructions: _client.activeSystemInstructions,
    toolsSchema: _client.toolsSchemaSummary,
    turnPrompt: turnPrompt,
    steps: steps,
  );

  _SessionPlan _planSession(
    String question, {
    required Set<String> excludeIds,
  }) {
    final needsInit = !isInitialized.value;
    final needsCompact =
        !needsInit &&
        !_client.isServerBacked &&
        (_turnsSinceCompact >= _maxTurnsBeforeCompact ||
            _toolCallsSinceCompact >= _maxToolCallsBeforeCompact);
    final summary = needsCompact
        ? buildAiCompactSummary(messages, excludeIds: excludeIds)
        : '';
    return (
      needsInit: needsInit,
      compactSummary: summary.isEmpty ? null : summary,
      systemPrompt: _client.systemInstructions,
      turnPrompt: _client.formatTurnPrompt(question),
    );
  }

  AiThoughtStep _buildFirstStep(_SessionPlan plan) {
    if (plan.needsInit) {
      return buildAiInitStep(
        '기기 내 AI 세션 준비 중',
        AiThoughtStatus.running,
        systemPrompt: plan.systemPrompt,
      );
    }
    if (plan.compactSummary case final summary?) {
      return buildAiCompactStep(
        '이전 대화 메모리 정리 중',
        AiThoughtStatus.running,
        summary: summary,
        detail: '최근 2턴 핵심 맥락만 유지',
      );
    }
    return buildAiAnalyzeStep(_buildDebugInput(plan.turnPrompt));
  }

  /// 계획대로 세션을 준비한다. 멈췄거나 준비하지 못해 답할 수 없으면 false.
  Future<bool> _prepareSession(_AiTurn turn, _SessionPlan plan) async {
    final summary = plan.compactSummary;
    if (plan.needsInit) {
      if (!await _initSession(turn, plan.systemPrompt)) return false;
    } else if (summary != null) {
      if (!await _compactSession(turn, summary)) return false;
    } else {
      return true;
    }
    _stepTracker.startAnalyze();
    _upsertStep(
      turn.assistantId,
      buildAiAnalyzeStep(_buildDebugInput(plan.turnPrompt)),
    );
    return true;
  }

  Future<bool> _initSession(_AiTurn turn, String systemPrompt) async {
    final stopwatch = Stopwatch()..start();
    final ready = await ensureInitialized();
    stopwatch.stop();

    void finishStep(String label, AiThoughtStatus status, String output) =>
        _upsertStep(
          turn.assistantId,
          buildAiInitStep(
            label,
            status,
            systemPrompt: systemPrompt,
            elapsed: stopwatch.elapsed,
            output: output,
          ),
        );

    if (_stoppedByUser) {
      finishStep(
        '기기 내 AI 세션 준비 중지',
        AiThoughtStatus.failed,
        '사용자가 세션 준비를 중지했습니다.',
      );
      _showStopped(turn);
      return false;
    }
    if (!ready) {
      finishStep(
        '기기 내 AI 세션 준비 실패',
        AiThoughtStatus.failed,
        '온디바이스 AI 세션 초기화에 실패했습니다.',
      );
      _finishThinking(turn, stopped: true);
      _updateAssistantMessage(
        turn.assistantId,
        content: '기기 내 AI를 준비하지 못했어요. 잠시 후 다시 시도해 주세요.',
        isError: true,
      );
      return false;
    }
    final toolsSchema = _client.toolsSchemaSummary.trim();
    finishStep(
      '기기 내 AI 세션 준비 완료',
      AiThoughtStatus.done,
      toolsSchema.isEmpty
          ? '세션 초기화 완료'
          : '세션 초기화 완료\n\n=== REGISTERED TOOLS ===\n$toolsSchema',
    );
    return true;
  }

  Future<bool> _compactSession(_AiTurn turn, String summary) async {
    final stopwatch = Stopwatch()..start();
    var compacted = false;
    try {
      compacted = await _client.compact(summary);
    } catch (_) {
      // 정리하지 못하면 기존 세션을 그대로 쓴다.
    }
    stopwatch.stop();

    void finishStep(
      String label,
      AiThoughtStatus status,
      String output, {
      String? detail,
    }) => _upsertStep(
      turn.assistantId,
      buildAiCompactStep(
        label,
        status,
        summary: summary,
        detail: detail,
        elapsed: stopwatch.elapsed,
        output: output,
      ),
    );

    if (_stoppedByUser) {
      finishStep(
        '이전 대화 메모리 정리 중지',
        AiThoughtStatus.failed,
        '사용자가 메모리 정리를 중지했습니다.',
      );
      _showStopped(turn);
      return false;
    }
    if (!compacted) {
      finishStep('메모리 정리 건너뜀', AiThoughtStatus.done, '메모리 정리 건너뜀 (기존 세션 유지)');
      return true;
    }
    _turnsSinceCompact = 0;
    _toolCallsSinceCompact = 0;
    final system = _client.activeSystemInstructions.trim();
    finishStep(
      '이전 대화 메모리 정리 완료',
      AiThoughtStatus.done,
      system.isEmpty
          ? '세션 재생성 완료 (최근 맥락만 유지)'
          : '세션 재생성 완료\n\n=== ACTIVE SYSTEM INSTRUCTION ===\n$system',
      detail: '오래된 조회 기록을 비우고 최근 맥락만 유지',
    );
    return true;
  }

  /// AI의 출력을 적어 두는 단계를 [update]로 바꾼 목록. 적을 단계가 없으면 null.
  List<AiThoughtStep>? _updateAnswerStep(
    List<AiThoughtStep> steps,
    AiThoughtStep Function(AiThoughtStep step) update,
  ) {
    final index = findAiAnswerStepIndex(steps);
    if (index == -1) return null;
    return List<AiThoughtStep>.from(steps)..[index] = update(steps[index]);
  }

  void _attachStepOutput(String assistantId, String output) {
    final steps = _findMessage(assistantId)?.steps ?? const [];
    _updateAssistantMessage(
      assistantId,
      steps: _updateAnswerStep(
        steps,
        (step) => step.copyWith(debugOutput: output),
      ),
    );
  }

  void _handleGenerationError(
    _AiTurn turn,
    Object error, {
    required bool hasVisibleText,
    required bool isStreamError,
  }) {
    _finishThinking(turn, stopped: _stoppedByUser);
    _attachStepOutput(
      turn.assistantId,
      _stoppedByUser ? '[사용자 중지]\n$error' : '[오류]\n$error',
    );
    if (isStreamError && _stoppedByUser) {
      if (!hasVisibleText) {
        _updateAssistantMessage(turn.assistantId, content: _stoppedText);
      }
      return;
    }
    final message = switch (error) {
      ServerAiException() => error.message,
      _ when isAiContextWindowExceededError(error) => _contextExceededMessage,
      _ when !isStreamError || !hasVisibleText => '답변을 생성하는 중 문제가 발생했어요.',
      _ => null,
    };
    if (message == null) return;
    _updateAssistantMessage(turn.assistantId, content: message, isError: true);
  }

  /// 디버그 화면에 보여 줄 입력 전체와 토큰 수. 릴리즈에서는 재지 않는다.
  Future<({String fullInput, AiTokenUsage usage})?> _measureDebugUsage({
    required String turnPrompt,
    required String rawOutput,
    required List<AiThoughtStep> steps,
  }) async {
    if (!kDebugMode) return null;
    final fullInput = _buildDebugInput(turnPrompt, steps: steps);
    final results = await Future.wait<Object?>([
      _client.countTokens(fullInput),
      _client.countTokens(rawOutput),
      _client.getTokenLimit(),
    ]);
    final input = results[0] as ({int count, bool isExact});
    final output = results[1] as ({int count, bool isExact});
    return (
      fullInput: fullInput,
      usage: AiTokenUsage(
        inputTokens: input.count,
        outputTokens: output.count,
        isExact: input.isExact && output.isExact,
        tokenLimit: results[2] as int?,
      ),
    );
  }

  /// 도구를 부르지 않은 기기 내 AI 대신 앱이 직접 조회해 답한다. 답하지 못하면 false.
  Future<bool> _recoverMissingToolCall(
    _AiTurn turn, {
    required String userText,
    required String turnPrompt,
    required List<AiToolDomain> domains,
    required String rawModelText,
  }) async {
    final result = await _lookup.runTools(
      userMessage: userText,
      domains: domains,
      onStep: _handleThoughtStep,
      onCard: _handleInfoCard,
      onSuggestions: _handleSuggestions,
      onClarification: _handleClarification,
    );
    if (_stoppedByUser) {
      _showStopped(turn);
      return true;
    }
    if (!result.succeeded || result.text.trim().isEmpty) return false;

    final clarification = _activeClarification;
    if (clarification != null && _pendingCards.isEmpty) {
      _showClarification(turn, clarification, rawModelText: rawModelText);
      return true;
    }

    _finishThinking(turn);
    final steps = _findMessage(turn.assistantId)?.steps ?? const [];
    List<AiThoughtStep>? updatedSteps;
    if (findAiAnswerStepIndex(steps) != -1) {
      final modelPreview = rawModelText.trim().isEmpty
          ? '(빈 응답)'
          : rawModelText;
      final measured = await _measureDebugUsage(
        turnPrompt: turnPrompt,
        rawOutput: rawModelText,
        steps: steps,
      );
      updatedSteps = _updateAnswerStep(
        steps,
        (step) => step.copyWith(
          debugInput: measured?.fullInput,
          debugOutput:
              '[도구 미호출 감지 → 직접 조회 복구]\n원본 모델 응답:\n$modelPreview\n\n복구 응답:\n${result.text}',
          tokenUsage: measured?.usage,
        ),
      );
    }
    _completeAnswer(turn, content: result.text, steps: updatedSteps);
    return true;
  }

  /// 답변 도중 기기 내 AI로 전환했다면 서버 답으로 보지 않는다.
  bool _answeredByServer(String assistantId) =>
      _client.isServerBacked &&
      !(_findMessage(
            assistantId,
          )?.steps.any((s) => s.id == 'server_fallback') ??
          false);

  /// 답변 대신 보여 줄 역질문. 카드가 있으면 답을 한 것이므로 되묻지 않는다.
  AiClarification? _clarificationToAsk(String assistantId) =>
      _pendingCards.isEmpty &&
          (_findMessage(assistantId)?.cards.isEmpty ?? true)
      ? _activeClarification
      : null;

  /// 스트리밍이 끝난 답변을 검사하고 카드·선택지와 함께 마무리한다.
  /// [nearbyOfferQuestion]이 있으면 현재 위치에서 출발하는 선택지를 권할 수 있다.
  Future<void> _finalizeAnswer(
    _AiTurn turn, {
    required String turnPrompt,
    required String rawBufferText,
    required bool forceContentUpdate,
    String? nearbyOfferQuestion,
  }) async {
    _finishThinking(turn, stopped: _stoppedByUser);
    if (_clarificationToAsk(turn.assistantId) case final clarification?) {
      _showClarification(turn, clarification, rawModelText: rawBufferText);
      return;
    }
    if (rawBufferText.isEmpty) {
      _updateAssistantMessage(
        turn.assistantId,
        content: _stoppedByUser ? _stoppedText : '빈 응답이 돌아왔어요. 다시 물어봐 주세요.',
        isError: !_stoppedByUser,
      );
      return;
    }

    // 스트리밍으로 이미 보여 준 본문을 서버가 검증 후 고쳤다면 고친 본문으로 바꾼다.
    final serverCorrectedText = _client.consumeCorrectedText();
    final rawText = serverCorrectedText ?? rawBufferText;
    // 서버 답은 카드가 없는 조회 결과(열차 등)까지 아는 서버가 이미 검사했다.
    // 카드만 아는 앱이 다시 검사하면 맞는 시각을 지우므로 온디바이스 답만 검사한다.
    final verification =
        _pendingCards.isNotEmpty && !_answeredByServer(turn.assistantId)
        ? verifyAnswerAgainstCards(modelText: rawText, cards: _pendingCards)
        : (text: rawText, corrected: false, reason: null);

    final steps = _findMessage(turn.assistantId)?.steps ?? const [];
    final answerIdx = findAiAnswerStepIndex(steps);
    final serverUsage = _client.consumeLastTurnUsage();
    List<AiThoughtStep>? updatedSteps;
    if (answerIdx != -1) {
      final usesServerUsage =
          serverUsage != null &&
          (steps[answerIdx].debugInput != null || _client.isServerBacked);
      final measured = usesServerUsage
          ? null
          : await _measureDebugUsage(
              turnPrompt: turnPrompt,
              rawOutput: rawText,
              steps: steps,
            );
      final prefersStepInput = _client.isServerBacked && serverUsage != null;
      final hasServerStepUsage =
          _client.isServerBacked && steps.any((s) => s.tokenUsage != null);
      updatedSteps = _updateAnswerStep(
        steps,
        (step) => step.copyWith(
          debugInput: prefersStepInput
              ? (step.debugInput ?? measured?.fullInput)
              : (measured?.fullInput ?? step.debugInput),
          debugOutput: verification.corrected
              ? '[시각 검증 교정: ${verification.reason}]\n원본:\n$rawText\n\n교정:\n${verification.text}'
              : (step.debugOutput ?? rawText),
          tokenUsage: hasServerStepUsage
              ? step.tokenUsage
              : (serverUsage ?? measured?.usage),
        ),
      );
    }

    _completeAnswer(
      turn,
      content:
          verification.corrected ||
              forceContentUpdate ||
              serverCorrectedText != null
          ? verification.text
          : null,
      steps: updatedSteps,
      nearbyOfferQuestion: nearbyOfferQuestion,
    );
  }

  /// 답변 텍스트 정리가 끝난 시점에 본문과 정보 카드, 이어서 고를 선택지를 함께 노출한다.
  void _completeAnswer(
    _AiTurn turn, {
    required String? content,
    required List<AiThoughtStep>? steps,
    String? nearbyOfferQuestion,
  }) {
    _updateAssistantMessage(
      turn.assistantId,
      content: content,
      steps: steps,
      cards: _pendingCards.isEmpty
          ? null
          : List<AiInfoCard>.unmodifiable(_pendingCards),
    );
    if (_pendingSuggestions.isNotEmpty) {
      _showFollowUpOptions(
        turn.assistantId,
        AiClarification(question: '', suggestions: _pendingSuggestions),
      );
    } else if (nearbyOfferQuestion != null &&
        !_stoppedByUser &&
        _pendingCards.length == 1) {
      final offer = buildNearbyOriginOffer(
        nearbyOfferQuestion,
        nearbyPlace: nearbyPlace.value,
        answeredCard: _pendingCards.single,
      );
      if (offer != null) _showFollowUpOptions(turn.assistantId, offer);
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
    _stepTracker.reset();
    _hasToolCallInTurn = false;
    _stoppedByUser = false;
    isGenerating.value = false;
  }

  /// 질문을 보내고 답변이 끝날 때까지 기다린다.
  ///
  /// 선택지로 고른 질문이면 [displayText]에 말풍선에 보여 줄 글을 넘긴다.
  Future<void> sendMessage(
    String rawText, {
    String? displayText,
    String? replaceUserMessageId,
    List<AiThoughtStep> askedSteps = const [],
  }) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty || isGenerating.value) return;

    // 입력창 위 역질문이 열려 있을 때 사용자가 짧게 입력한 답("천안역", "천캠" 등)도
    // 대응되는 선택지의 완성 프롬프트로 자동 확장해 3B 모델의 문맥 유실을 막는다.
    final matched = displayText == null
        ? matchAiSuggestion(
            trimmed,
            pendingClarification.value?.suggestions ?? const [],
          )
        : null;
    final replaceId =
        replaceUserMessageId ??
        (matched != null ? _pendingClarificationUserMsgId : null);
    final carriedSteps = matched == null
        ? askedSteps
        : _takeAskedSteps(matched);

    // 새 턴이 시작되면 기존 입력창 위 역질문 창은 즉시 닫는다.
    _closeClarification();

    if (matched?.localLookup != null) {
      return _answerOnDevice(matched!, displayText: trimmed);
    }

    final text = matched?.prompt ?? trimmed;
    // 선택지로 고른 질문은 조건이 이미 완성돼 있어 되묻거나 문맥을 붙이지 않는다.
    final isTyped = displayText == null && matched == null;
    final originalText = matched != null && replaceId != null
        ? _findMessage(replaceId)?.text
        : null;
    final turn = _beginTurn(
      (displayText ?? originalText ?? trimmed).trim(),
      keepOnDevice: !_client.isServerBacked,
      replaceUserMessageId: replaceId,
    );
    final excludeIds = {turn.userMessageId, turn.assistantId};

    final nearby = nearbyPlace.value;
    unawaited(refreshNearbyPlace());

    final recentCards = findRecentAiCards(
      messages,
      excludeIds: excludeIds,
      isServerBacked: _client.isServerBacked,
    );

    // 서버 AI는 기본값으로 바로 답하고 정말 모호할 때만 스스로 되묻는다.
    if (isTyped &&
        !_serverCanAnswer &&
        await _askBeforeAnswering(
          turn,
          text,
          recentCards: recentCards,
          // 한도 소진으로 기기 내 AI가 답하더라도 질문은 서버를 먼저 거치므로 위치를 넣지 않는다.
          nearbyPlace: _client.isServerBacked ? null : nearby,
        )) {
      return;
    }

    final prompt = composeAiTurnPrompt(
      text,
      messages: messages,
      recentCards: recentCards,
      isTyped: isTyped,
      isServerBacked: _client.isServerBacked,
      serverCanAnswer: _serverCanAnswer,
      nearbyPlace: nearby,
    );
    _rememberSentPrompt(turn.userMessageId, prompt.text);

    final plan = _planSession(prompt.text, excludeIds: excludeIds);
    // 서버 기반 클라이언트에는 최근 3턴 텍스트 히스토리와 직전 카드 요약 1줄을 함께 동기화한다.
    if (_client.isServerBacked) {
      _client.syncConversationHistory(
        buildAiServerHistory(messages, excludeIds: excludeIds),
        recentContext: buildAiRecentContext(recentCards),
      );
    }

    final firstStep = _buildFirstStep(plan);
    if (!plan.needsInit && plan.compactSummary == null) {
      _stepTracker.startAnalyze();
    }
    _startThinking(
      turn,
      keepOnDevice: !_client.isServerBacked,
      steps: [...carriedSteps, ..._buildPromptSteps(text, prompt), firstStep],
    );

    try {
      await _generateAnswer(
        turn,
        plan,
        question: prompt.text,
        // 선택지로 고른 질문이나 직전 경로를 이어받은 질문은 출발지가 이미 정해져 있다.
        nearbyOfferQuestion: isTyped && prompt.inheritedRouteHint == null
            ? text
            : null,
      );
    } catch (error) {
      _handleGenerationError(
        turn,
        error,
        hasVisibleText: false,
        isStreamError: false,
      );
    } finally {
      final latestQuota = _client.latestQuota;
      if (latestQuota != null) {
        dailyQuota.value = latestQuota;
      }
      _resetActiveTurnState();
    }
  }

  /// 실제 모델에 전달된 선택/이어받기 결합 문맥을 사용자 메시지에 내부 기록해
  /// 다음 턴 히스토리 동기화 시 UI 말풍선을 건드리지 않고도 정확한 경로가 유지되게 한다.
  void _rememberSentPrompt(String userMessageId, String sentText) {
    final idx = messages.indexWhere((m) => m.id == userMessageId);
    if (idx == -1 || messages[idx].text == sentText) return;
    messages[idx] = messages[idx].copyWith(effectivePrompt: sentText);
  }

  /// 질문에 붙인 조건을 생각 과정에 남길 단계.
  List<AiThoughtStep> _buildPromptSteps(String text, AiTurnPrompt prompt) => [
    if (prompt.contextHint case final hint?)
      AiThoughtStep(
        id: 'context_hint',
        label: prompt.inheritedRouteHint != null
            ? '이전 대화의 조건 이어받기'
            : '설정한 기본 역 적용',
        detail: hint,
        status: AiThoughtStatus.done,
      ),
    if (prompt.locationRewrite case final rewrite?)
      AiThoughtStep(
        id: 'nearby_origin',
        label: '현재 위치 기준 출발지 적용',
        detail: rewrite.appliedPlace.badgeText,
        status: AiThoughtStatus.done,
        debugInput:
            '원본 질문: $text\n감지된 위치: ${rewrite.appliedPlace.stationName} (${rewrite.appliedPlace.distanceLabel})',
        debugOutput: '적용된 질문: ${rewrite.rewrittenPrompt}',
      ),
  ];

  /// 세션을 준비하고 답을 받아, 앱이 이어받을 조회가 있으면 마저 처리한다.
  Future<void> _generateAnswer(
    _AiTurn turn,
    _SessionPlan plan, {
    required String question,
    required String? nearbyOfferQuestion,
  }) async {
    final requiredDomains = detectAiToolDomains(question);
    if (!await _prepareSession(turn, plan)) return;

    final answer = await _streamAnswer(
      turn,
      plan.turnPrompt,
      waitsForTool: requiredDomains.isNotEmpty,
    );
    if (_stoppedByUser) {
      _finishThinking(turn, stopped: true);
      _attachStepOutput(
        turn.assistantId,
        answer.text.isEmpty ? '[사용자 중지] (출력 없음)' : '[사용자 중지]\n${answer.text}',
      );
      _showStopped(turn, keepsText: answer.isVisible);
      return;
    }
    if (answer.failed) return;

    final nearbyBusQuery = _client.consumeNearbyCityBusQuery();
    if (nearbyBusQuery != null) {
      return _answerNearbyCityBus(turn, nearbyBusQuery, userText: question);
    }

    final taxiPartyQuery = _client.consumeTaxiPartyQuery();
    if (taxiPartyQuery != null && answer.text.isEmpty) {
      return _answerTaxiParty(turn, taxiPartyQuery);
    }

    final missingToolCall =
        !_answeredByServer(turn.assistantId) &&
        requiredDomains.isNotEmpty &&
        !_hasGroundedAnswer;
    if (missingToolCall) {
      final recovered = await _recoverMissingToolCall(
        turn,
        userText: question,
        turnPrompt: plan.turnPrompt,
        domains: requiredDomains,
        rawModelText: answer.text,
      );
      if (recovered || _stoppedByUser) return;
    }

    await _finalizeAnswer(
      turn,
      turnPrompt: plan.turnPrompt,
      rawBufferText: answer.text,
      forceContentUpdate: !answer.isVisible,
      nearbyOfferQuestion: _client.isServerBacked ? nearbyOfferQuestion : null,
    );
    if (taxiPartyQuery != null && !_stoppedByUser) {
      await _answerTaxiParty(turn, taxiPartyQuery);
    }
  }

  /// 이번 답변이 실제로 조회한 정보나 역질문을 갖고 있는지 여부.
  bool get _hasGroundedAnswer =>
      _hasToolCallInTurn ||
      _pendingCards.isNotEmpty ||
      _activeClarification != null;

  /// 답변을 스트리밍하며 화면에 보여 준다. 멈추거나 오류가 나도 받은 만큼 돌려준다.
  ///
  /// [waitsForTool]이면 실시간 정보 질문이라, 도구가 1회 이상 호출되기 전까지 화면에 노출하지 않아
  /// 도구 미호출 환각 문장이 깜빡이는 현상을 원천 차단한다.
  Future<({String text, bool isVisible, bool failed})> _streamAnswer(
    _AiTurn turn,
    String turnPrompt, {
    required bool waitsForTool,
  }) async {
    final buffer = StringBuffer();
    final completer = Completer<void>();
    _activeCompleter = completer;
    var isVisible = false;
    var failed = false;

    await _activeSubscription?.cancel();
    _activeSubscription = _client
        .generateStream(turnPrompt)
        .listen(
          (chunk) {
            buffer.write(chunk);
            if (waitsForTool && !_hasGroundedAnswer) return;
            if (!isVisible && buffer.isNotEmpty) {
              _finishThinking(turn);
              isVisible = true;
            }
            _showStreamedText(turn.assistantId, buffer.toString());
          },
          onError: (Object error) {
            failed = true;
            _handleGenerationError(
              turn,
              error,
              hasVisibleText: isVisible,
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
    return (text: buffer.toString(), isVisible: isVisible, failed: failed);
  }

  void _showStreamedText(String assistantId, String text) {
    final clarification = _clarificationToAsk(assistantId);
    final shownText = clarification?.question ?? text;
    // 스트리밍 중 완료된 `[[card:...]]` 마커 개수만큼 해당 슬롯 카드를 순차적으로 인라인 노출한다.
    final cards = clarification == null
        ? pickAiCardsWithMarker(shownText, _pendingCards)
        : const <AiInfoCard>[];
    _updateAssistantMessage(
      assistantId,
      content: shownText,
      cards: cards.isEmpty ? null : List<AiInfoCard>.unmodifiable(cards),
    );
  }

  /// 셔틀 구간 카드의 출발·도착 바꾸기(⇄) 버튼 처리.
  /// AI를 다시 거치지 않고 반대 방향을 즉시 조회해 카드를 제자리에서 뒤집는다.
  Future<void> reverseShuttleCard({
    required String messageId,
    required AiShuttleJourneyCard card,
  }) async {
    if (_findMessage(messageId) == null) return;
    try {
      final reversed = await _lookup.findReversedShuttle(card);
      final current = _findMessage(messageId);
      if (current == null) return;
      _updateAssistantMessage(
        messageId,
        cards: [
          for (final c in current.cards) identical(c, card) ? reversed : c,
        ],
      );
    } catch (_) {
      // 네트워크 일시 오류 시 기존 카드를 유지한다.
    }
  }

  Future<void> reportAssistantMessage({
    required String messageId,
    required AiErrorReportReason reason,
    String? comment,
  }) async {
    final idx = messages.indexWhere((m) => m.id == messageId);
    if (idx < 0) return;
    final assistant = messages[idx];
    if (assistant.role != AiMessageRole.assistant || assistant.keepOnDevice) {
      return;
    }

    var userIdx = -1;
    for (var i = idx - 1; i >= 0; i--) {
      if (messages[i].role == AiMessageRole.user) {
        userIdx = i;
        break;
      }
    }

    final userMsg = userIdx >= 0 ? messages[userIdx] : null;
    final userText = userMsg == null
        ? '(질문 없음)'
        : (userMsg.keepOnDevice
              ? (userMsg.serverHistoryText ?? '(기기 내 처리 질문)')
              : userMsg.text);

    final history = <({String role, String text})>[];
    final historyEnd = userIdx >= 0 ? userIdx : idx;
    for (var i = 0; i < historyEnd; i++) {
      final item = messages[i];
      if (item.isError || item.isThinking) continue;
      final text = item.keepOnDevice
          ? (item.serverHistoryText ?? '')
          : item.text;
      if (text.trim().isEmpty) continue;
      history.add((
        role: item.role == AiMessageRole.user ? 'user' : 'assistant',
        text: text,
      ));
    }

    await _errorReportService.submitReport(
      reason: reason,
      comment: comment,
      userMessage: userText,
      aiAnswer: assistant.text,
      history: history,
      steps: assistant.steps,
      cards: assistant.cards,
      campus: resolveAiCampus(null),
    );
    reportedMessageIds.add(messageId);
  }

  Future<void> clearConversation() async {
    await stopGeneration();
    messages.clear();
    reportedMessageIds.clear();
    _closeClarification();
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
