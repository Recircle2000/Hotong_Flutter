import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:hsro/core/network/authenticated_api_client.dart';
import 'package:hsro/core/services/auth_service.dart';
import 'package:hsro/core/utils/bus_times_loader.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/ai_service.dart';
import 'package:hsro/features/ai/services/server_ai_client.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/tools/answer_grounding_verifier.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/city_bus_live_service.dart';
import 'package:hsro/features/notice/repository/notice_repository.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:hsro/features/subway/repository/subway_repository.dart';
import 'package:hsro/features/taxi/repository/taxi_repository.dart';
import 'package:hsro/features/weather/repository/weather_repository.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  }) : _client = client ?? HybridHsroAiClient(),
       _shuttleRepository = shuttleRepository ?? ShuttleRepository(),
       _subwayRepository = subwayRepository,
       _weatherRepository = weatherRepository,
       _noticeRepository = noticeRepository,
       _taxiRepository = taxiRepository,
       _busTimesLoader = busTimesLoader,
       _cityBusLiveFetcher = cityBusLiveFetcher,
       _cityBusStopsLoader = cityBusStopsLoader,
       _nowProvider = nowProvider,
       _positionProvider = positionProvider ?? defaultAiPositionProvider,
       _precisePositionProvider = positionProvider ?? preciseAiPositionProvider;

  final HsroAiClient _client;
  final ShuttleRepository _shuttleRepository;
  final SubwayRepository? _subwayRepository;
  final WeatherRepository? _weatherRepository;
  final NoticeRepository? _noticeRepository;
  TaxiRepository? _taxiRepository;
  final Future<Map<String, dynamic>> Function()? _busTimesLoader;
  final CityBusLiveFetcher? _cityBusLiveFetcher;
  final CityBusStopsLoader? _cityBusStopsLoader;
  final DateTime Function()? _nowProvider;
  final AiPositionProvider _positionProvider;

  /// 시내버스 정류장 하나를 고를 때 쓰는 새로 측정한 위치.
  final AiPositionProvider _precisePositionProvider;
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
  Stopwatch? _analyzeStopwatch;
  Stopwatch? _composeStopwatch;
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
    final asked = _askedMessageFor(pendingUserId);
    if (asked != null) messages.removeWhere((m) => m.id == asked.id);
    pendingClarification.value = null;
    _pendingClarificationUserMsgId = null;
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
    pendingClarification.value = null;
    _pendingClarificationUserMsgId = null;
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

  /// 되물은 질문과 선택지를 생각 과정에 남길 단계로 만든다.
  AiThoughtStep _clarificationStep(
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
      debugInput: clarification.suggestions
          .map((s) => '[${s.label}]\n${s.prompt}')
          .join('\n\n'),
      debugOutput: selected == null
          ? '(아직 고르지 않음)'
          : '선택한 조건으로 보낸 질문:\n${selected.prompt}',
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
                ? _clarificationStep(clarification, selected: selected)
                : step)
            .copyWith(id: 'asked_${step.id}'),
    ];
  }

  /// 답 대신 되물었을 때 역질문 창을 열고, 거기까지의 생각 과정은 메시지로 남긴다.
  void _showClarification({
    required String assistantId,
    required String userMessageId,
    required AiClarification clarification,
    required Stopwatch stopwatch,
    String rawModelText = '',
  }) {
    _finishThinking(assistantId, stopwatch);
    final usage = _client.consumeLastTurnUsage();
    final steps = _findMessage(assistantId)?.steps ?? const <AiThoughtStep>[];
    final hasCompose = steps.any((s) => s.id == _composeStepId);
    _updateAssistantMessage(
      assistantId,
      content: '',
      steps: [
        for (final step in steps)
          step.id == (hasCompose ? _composeStepId : _analyzeStepId)
              ? step.copyWith(
                  debugOutput: step.debugOutput ?? rawModelText,
                  tokenUsage: usage,
                )
              // 답변에 쓴 정보가 아니므로 '앱 정보 N건'에는 세지 않는다.
              : step.copyWith(isTool: false),
        _clarificationStep(clarification),
      ],
    );
    pendingClarification.value = clarification;
    _pendingClarificationUserMsgId = userMessageId;
  }

  /// 답변 뒤에 띄운 선택 버튼도 생각 과정에 남긴다.
  void _recordFollowUpOptions(String assistantId, AiClarification options) {
    final steps = _findMessage(assistantId)?.steps ?? const <AiThoughtStep>[];
    final question = options.question.trim();
    _updateAssistantMessage(
      assistantId,
      steps: [
        ...steps,
        AiThoughtStep(
          id: 'follow_up_options',
          label: '이어서 고를 수 있는 선택지 제안',
          detail: [
            if (question.isNotEmpty) question,
            options.suggestions.map((s) => s.label).join(' · '),
          ].join('\n'),
          status: AiThoughtStatus.done,
          debugOutput: options.suggestions
              .map((s) => '[${s.label}]\n${s.prompt}')
              .join('\n\n'),
        ),
      ],
    );
  }

  /// 현재 위치가 담긴 선택지를 AI 없이 앱이 직접 조회해 답한다.
  /// 이 대화는 [AiChatMessage.keepOnDevice]로 표시해 다음 질문의 기록에도 싣지 않는다.
  Future<void> _answerOnDevice(
    AiSuggestion suggestion, {
    String? displayText,
  }) async {
    final lookup = suggestion.localLookup;
    if (lookup == null || isGenerating.value) return;
    pendingClarification.value = null;
    _pendingClarificationUserMsgId = null;

    final startedAt = DateTime.now();
    final stopwatch = Stopwatch()..start();
    messages.add(
      AiChatMessage(
        id: _nextId(),
        role: AiMessageRole.user,
        text: displayText ?? suggestion.label,
        createdAt: startedAt,
        keepOnDevice: true,
      ),
    );
    final assistantId = _nextId();
    messages.add(
      AiChatMessage(
        id: assistantId,
        role: AiMessageRole.assistant,
        text: '',
        createdAt: startedAt,
        keepOnDevice: true,
        isThinking: true,
        thinkingStartedAt: startedAt,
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
      ),
    );
    _activeAssistantId = assistantId;
    _activeClarification = null;
    _pendingCards.clear();
    _pendingSuggestions = const [];
    _stoppedByUser = false;
    isGenerating.value = true;

    try {
      final result = await executeDirectToolFallback(
        userMessage: suggestion.prompt,
        domains: [lookup.domain],
        knownArgs: lookup.args,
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
      _finishThinking(assistantId, stopwatch, stopped: _stoppedByUser);
      if (_stoppedByUser) {
        _updateAssistantMessage(assistantId, content: '응답 생성을 멈췄어요.');
        return;
      }
      final text = result.text.trim();
      final failed = !result.succeeded || text.isEmpty;
      _updateAssistantMessage(
        assistantId,
        content: failed ? '시간표를 불러오지 못했어요. 잠시 후 다시 시도해 주세요.' : text,
        isError: failed,
        cards: List<AiInfoCard>.unmodifiable(_pendingCards),
      );
      if (_pendingSuggestions.isNotEmpty) {
        final origin = lookup.args['origin'];
        pendingClarification.value = AiClarification(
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
        );
        _recordFollowUpOptions(assistantId, pendingClarification.value!);
      }
    } catch (_) {
      _finishThinking(assistantId, stopwatch, stopped: true);
      _updateAssistantMessage(
        assistantId,
        content: '시간표를 불러오지 못했어요. 잠시 후 다시 시도해 주세요.',
        isError: true,
      );
    } finally {
      _resetActiveTurnState();
    }
  }

  /// 서버 AI가 현재 위치가 필요하다고 넘긴 시내버스 질문을 기기 안에서 찾아 답한다.
  /// 위치를 쓸 수 없거나 근처에 정류장이 없으면 캠퍼스 기준으로 답하고 이유를 알린다.
  Future<void> _answerNearbyCityBus(
    AiNearbyCityBusQuery query, {
    required String assistantId,
    required String userText,
    required Stopwatch stopwatch,
  }) async {
    final messageIdx = messages.indexWhere((m) => m.id == assistantId);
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

    bool stopIfRequested() {
      if (!_stoppedByUser) return false;
      _finishThinking(assistantId, stopwatch, stopped: true);
      _updateAssistantMessage(assistantId, content: '응답 생성을 멈췄어요.');
      return true;
    }

    void finishStep(String detail) => _handleThoughtStep(
      step.copyWith(
        label: '현재 위치에서 가까운 정류장 확인',
        status: AiThoughtStatus.done,
        detail: detail,
        elapsed: stepWatch.elapsed,
        tokenUsage: _client.consumeLastTurnUsage(),
      ),
    );

    ({AiCityBusCard card, String text})? nearby;
    final position = await _precisePositionProvider();
    if (stopIfRequested()) return;
    if (position != null) {
      try {
        nearby = await lookupNearbyCityBus(
          position: position,
          query: query,
          loadBusTimes: _busTimesLoader ?? BusTimesLoader.loadBusTimes,
          fetchLiveBuses: _cityBusLiveFetcher ?? defaultCityBusLiveFetcher,
          loadBusStops: _cityBusStopsLoader ?? defaultCityBusStopsLoader,
          now: (_nowProvider ?? DateTime.now)(),
        );
      } catch (error) {
        debugPrint('현재 위치 시내버스 조회 실패: $error');
      }
      if (stopIfRequested()) return;
    }
    if (nearby != null) {
      finishStep(nearby.card.referenceStopName!);
      _finishThinking(assistantId, stopwatch);
      _updateAssistantMessage(
        assistantId,
        content: nearby.text,
        cards: [nearby.card],
      );
      return;
    }

    final route = query.routeNumber;
    final reason = position == null
        ? '현재 위치를 확인할 수 없어'
        : '근처에서 ${route == null ? '시내버스' : '$route번'} 정류장을 찾지 못해';
    finishStep(position == null ? '위치를 확인할 수 없음' : '근처 정류장 없음');
    final result = await executeDirectToolFallback(
      // 이어 묻는 질문이라 노선 번호가 빠졌으면 서버가 읽어 낸 번호를 붙인다.
      userMessage: route == null || userText.contains(route)
          ? userText
          : '$route번 $userText',
      domains: const [AiToolDomain.cityBus],
      knownArgs: {
        'campus': query.campus ?? resolveAiCampus(null),
        if (query.destination != null) 'destination': query.destination,
      },
      busTimesLoader: _busTimesLoader,
      cityBusLiveFetcher: _cityBusLiveFetcher,
      cityBusStopsLoader: _cityBusStopsLoader,
      nowProvider: _nowProvider,
      onStep: _handleThoughtStep,
      onCard: _handleInfoCard,
    );
    if (stopIfRequested()) return;
    final failed = !result.succeeded || result.text.trim().isEmpty;
    _finishThinking(assistantId, stopwatch);
    _updateAssistantMessage(
      assistantId,
      content: failed
          ? '시내버스 정보를 불러오지 못했어요. 잠시 후 다시 시도해 주세요.'
          : '$reason 캠퍼스 기준으로 알려드려요. ${result.text.trim()}',
      isError: failed,
      cards: List<AiInfoCard>.unmodifiable(_pendingCards),
    );
  }

  /// 서버 AI가 조건만 읽어 넘긴 택시팟 질문을 로그인된 계정으로 조회해 답한다.
  /// 다른 정보도 함께 물어 서버가 이미 답했으면 그 답변 뒤에 덧붙인다.
  Future<void> _answerTaxiParty(
    AiTaxiPartyQuery query, {
    required String assistantId,
    required Stopwatch stopwatch,
  }) async {
    final messageIdx = messages.indexWhere((m) => m.id == assistantId);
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
    AiTaxiPartyCard? card;
    var text = '';
    var failed = false;
    try {
      final repository = _taxiRepository ??= _createTaxiRepository();
      final result = await lookupTaxiParties(
        repository: repository,
        query: query,
        now: (_nowProvider ?? DateTime.now)(),
      );
      (card, text) = (result.card, result.text);
    } on AuthenticationRequiredException {
      card = const AiTaxiPartyCard.login();
      text = '택시팟은 학교 이메일로 로그인해야 볼 수 있어요. 로그인한 뒤 다시 물어봐 주세요.';
    } on TaxiApiException catch (error) {
      failed = true;
      text = error.message;
    } catch (error) {
      debugPrint('택시팟 조회 실패: $error');
      failed = true;
      text = '택시팟을 불러오지 못했어요. 잠시 후 다시 시도해 주세요.';
    }

    // 팟이 없으면 같은 구간의 셔틀을 함께 보여준다. 이미 셔틀을 답했으면 되풀이하지 않는다.
    AiShuttleJourneyCard? shuttle;
    if (!_stoppedByUser &&
        card != null &&
        card.parties.isEmpty &&
        card.hasFullRoute &&
        !answered.cards.any((c) => aiCardSlotName(c) == 'shuttle')) {
      shuttle = await _findShuttleForTaxi(query);
      if (shuttle != null) text = '$text 같은 구간의 셔틀도 함께 보여드릴게요.';
    }

    _handleThoughtStep(
      step.copyWith(
        label: '택시팟 찾기',
        status: failed ? AiThoughtStatus.failed : AiThoughtStatus.done,
        elapsed: stepWatch.elapsed,
        tokenUsage: _client.consumeLastTurnUsage(),
      ),
    );
    _finishThinking(assistantId, stopwatch, stopped: _stoppedByUser);
    if (_stoppedByUser) {
      if (previousText.isEmpty) {
        _updateAssistantMessage(assistantId, content: '응답 생성을 멈췄어요.');
      }
      return;
    }
    _updateAssistantMessage(
      assistantId,
      content: [
        if (previousText.isNotEmpty) previousText,
        text,
      ].join('\n\n'),
      isError: failed && previousText.isEmpty,
      cards: [...answered.cards, ?card, ?shuttle],
    );
  }

  TaxiRepository _createTaxiRepository() {
    if (!Get.isRegistered<AuthService>()) throw AuthenticationRequiredException();
    return TaxiRepository(
      client: AuthenticatedApiClient(authService: Get.find<AuthService>()),
    );
  }

  Future<AiShuttleJourneyCard?> _findShuttleForTaxi(
    AiTaxiPartyQuery query,
  ) async {
    try {
      final now = (_nowProvider ?? DateTime.now)();
      final result = await queryShuttleJourney(
        shuttleRepo: _shuttleRepository,
        rawStations: _stationsCache ??= await _shuttleRepository
            .fetchStations(),
        originInput: query.departure!,
        destInput: query.destination!,
        dateStr: query.date ?? DateFormat('yyyy-MM-dd').format(now),
        now: now,
        afterStr: query.time ?? query.afterTime,
      );
      final card = result.card;
      return card == null || card.journeys.isEmpty ? null : card;
    } catch (_) {
      // 셔틀은 곁들이는 정보라 실패해도 택시팟 답변은 그대로 둔다.
      return null;
    }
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

    // 실제 도구 호출이 시작되면 '질문 의도 파악 중' 단계를 완료로 전환하고
    // 모델이 어떤 도구 호출을 결정했는지 아웃풋으로 남긴다.
    final analyzeIdx = updatedSteps.indexWhere((s) => s.id == _analyzeStepId);
    if (analyzeIdx != -1 && step.isTool && step.status == AiThoughtStatus.running) {
      final prevAnalyze = updatedSteps[analyzeIdx];
      final callDesc = step.debugInput ?? step.label;
      final existingOut = prevAnalyze.debugOutput;
      final nextOut = (existingOut == null || existingOut.isEmpty)
          ? '모델 도구 호출 결정:\n$callDesc'
          : '$existingOut\n\n$callDesc';
      if (prevAnalyze.status == AiThoughtStatus.running) {
        _analyzeStopwatch?.stop();
        updatedSteps[analyzeIdx] = prevAnalyze.copyWith(
          label: '질문 의도 파악 완료',
          status: AiThoughtStatus.done,
          elapsed: _analyzeStopwatch?.elapsed,
          debugOutput: nextOut,
        );
      } else {
        updatedSteps[analyzeIdx] = prevAnalyze.copyWith(debugOutput: nextOut);
      }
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
    if (step.id == _composeStepId) {
      // '답변 정리 완료' 단계는 항상 모든 도구 단계 뒤(맨 끝)에 위치하도록 정렬한다.
      updatedSteps.removeWhere((s) => s.id == _composeStepId);
      updatedSteps.add(step);
    } else if (existingIdx == -1) {
      final composeIdx = updatedSteps.indexWhere((s) => s.id == _composeStepId);
      if (composeIdx != -1) {
        updatedSteps.insert(composeIdx, step);
      } else {
        updatedSteps.add(step);
      }
      if (step.isTool) _toolCallsSinceCompact++;
    } else {
      updatedSteps[existingIdx] = step;
    }

    // 온디바이스 스트리밍 모드에서 모든 도구가 끝나고 답변 토큰 대기 중일 때만
    // 임시 '답변 정리 중' 단계를 추가한다 (서버 모드는 단계가 일괄 도착한다).
    final hasRunningTool = updatedSteps.any(
      (s) => s.isTool && s.status == AiThoughtStatus.running,
    );
    final hasCompletedTool = updatedSteps.any(
      (s) => s.isTool && s.status != AiThoughtStatus.running,
    );
    if (!_client.isServerBacked &&
        !hasRunningTool &&
        hasCompletedTool &&
        current.isThinking &&
        !updatedSteps.any((s) => s.id == _composeStepId)) {
      _composeStopwatch = Stopwatch()..start();
      final toolSummaryInput = updatedSteps
          .where((s) => s.isTool)
          .map((s) => '• ${s.label}\n${s.debugOutput ?? s.detail ?? ''}')
          .join('\n\n');
      updatedSteps.add(
        AiThoughtStep(
          id: _composeStepId,
          label: '조회한 정보로 답변 정리 중',
          status: AiThoughtStatus.running,
          debugInput: toolSummaryInput.isEmpty ? null : toolSummaryInput,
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

  static const int _recentContextTurnWindow = 3;

  ({
    AiInfoCard? latest,
    AiInfoCard? shuttle,
    AiCityBusCard? cityBus,
    AiSubwayCard? subway,
    AiWeatherCard? weather,
    AiNoticesCard? notices,
    List<AiInfoCard> recentDistinctCards,
  })
  _findRecentContextCards({
    required Set<String> excludeIds,
    int maxTurns = _recentContextTurnWindow,
  }) {
    AiInfoCard? latest;
    AiInfoCard? shuttle;
    AiCityBusCard? cityBus;
    AiSubwayCard? subway;
    AiWeatherCard? weather;
    AiNoticesCard? notices;
    final recentDistinctCards = <AiInfoCard>[];
    final seenKeys = <String>{};
    var assistantTurnsSeen = 0;

    for (var i = messages.length - 1; i >= 0; i--) {
      final msg = messages[i];
      if (excludeIds.contains(msg.id) ||
          msg.role != AiMessageRole.assistant ||
          (msg.keepOnDevice && _client.isServerBacked) ||
          (msg.text.isEmpty && msg.cards.isEmpty) ||
          msg.isError) {
        continue;
      }
      assistantTurnsSeen++;
      for (final card in msg.cards.reversed) {
        latest ??= card;
        if (card is AiShuttleJourneyCard || card is AiShuttleDeparturesCard) {
          shuttle ??= card;
        } else if (card is AiCityBusCard) {
          cityBus ??= card;
        } else if (card is AiSubwayCard) {
          subway ??= card;
        } else if (card is AiWeatherCard) {
          weather ??= card;
        } else if (card is AiNoticesCard) {
          notices ??= card;
        }
        if (recentDistinctCards.length < 2) {
          final key = aiCardIdentityKey(card);
          if (seenKeys.add(key)) {
            recentDistinctCards.add(card);
          }
        }
      }
      if (assistantTurnsSeen >= maxTurns) break;
    }
    return (
      latest: latest,
      shuttle: shuttle,
      cityBus: cityBus,
      subway: subway,
      weather: weather,
      notices: notices,
      recentDistinctCards: recentDistinctCards,
    );
  }

  String _summarizeCardForContext(AiInfoCard card) {
    return switch (card) {
      final AiShuttleJourneyCard c => () {
          final times = c.journeys
              .take(2)
              .map((j) => '${j.departureTime}→${j.arrivalTime}')
              .join(', ');
          return '셔틀 ${c.origin}→${c.destination}(${c.dateLabel}): '
              '${times.isEmpty ? '없음' : times}';
        }(),
      final AiShuttleDeparturesCard c => () {
          final times = c.departures
              .take(2)
              .map((d) => '${d.departureTime}(${d.routeName})')
              .join(', ');
          return '셔틀 ${c.campus}캠퍼스 출발(${c.dateLabel}): '
              '${times.isEmpty ? '없음' : times}';
        }(),
      final AiCityBusCard c => () {
          if (c.locationMode) {
            final live = c.livePositions
                .take(2)
                .map((p) => '${p.routeName}번 ${p.currentStation}')
                .join(', ');
            final ref = c.referenceStopName ?? c.departureOrigin;
            return '시내버스 실시간($ref): ${live.isEmpty ? '접근 없음' : live}';
          }
          final times = c.departures
              .take(2)
              .map((d) => '${d.routeName}번 ${d.departureTime}')
              .join(', ');
          final dest = c.destinationFilter != null ? '→${c.destinationFilter}' : '';
          return '시내버스 ${c.campus}캠퍼스$dest: ${times.isEmpty ? '없음' : times}';
        }(),
      final AiSubwayCard c => () {
          final dirs = c.trainsByDirection.entries
              .where((e) => e.value.isNotEmpty)
              .take(2)
              .map((e) {
                final first = e.value.first;
                return '${e.key} ${first.departureTime}(${first.destination})';
              })
              .join(', ');
          return '지하철 ${c.stationName}역(${c.dayType}): ${dirs.isEmpty ? '없음' : dirs}';
        }(),
      final AiTrainCard c => () {
          final trains = c.stations
              .map((s) {
                final first = s.trains.first;
                final arrivals = [
                  '${first.arrivalTime} ${first.destination}',
                  for (final stop in first.laterStops)
                    '${stop.arrivalTime} ${stop.station}',
                ].join(', ');
                return '${s.station}역 ${first.departureTime}→$arrivals(${first.kind})';
              })
              .join(', ');
          return '열차 ${c.destinations.join('·')} 방면(${c.dateLabel}): $trains';
        }(),
      final AiWeatherCard c => () {
          final label = c.targetLabel ?? '현재';
          final temp = c.temperature != null
              ? '${c.temperature}°C'
              : (c.minTemp != null || c.maxTemp != null
                    ? '${c.minTemp ?? '-'}~${c.maxTemp ?? '-'}°C'
                    : '');
          final rain = c.rainProbability != null ? ' 강수${c.rainProbability}%' : '';
          return '날씨 ${c.campus}캠퍼스($label): $temp ${c.condition.label}$rain'.trim();
        }(),
      final AiNoticesCard c => () {
          final titles = [
            ...c.emergencyNotices.take(1).map((e) => '[긴급]${e.title}'),
            ...c.notices.take(2).map((n) => n.title),
          ].join(', ');
          return '공지: ${titles.isEmpty ? '없음' : titles}';
        }(),
      final AiShuttleStationsCard c => () {
          final names = c.stations.take(3).map((s) => s.name).join(', ');
          return '셔틀 정류장(${c.totalCount ?? c.stations.length}곳): $names';
        }(),
      // 이 답변은 keepOnDevice라 문맥에 실리지 않는다. 실리더라도 팟 정보는 넣지 않는다.
      AiTaxiPartyCard() => '택시팟 조회',
    };
  }

  String? _buildRecentContextSummary(List<AiInfoCard> recentDistinctCards) {
    if (recentDistinctCards.isEmpty) return null;
    final joined = recentDistinctCards.map(_summarizeCardForContext).join(' | ');
    if (joined.isEmpty) return null;
    return joined.length > 300 ? joined.substring(0, 300) : joined;
  }

  String? _routeHintFromCard(AiInfoCard? card) {
    return switch (card) {
      final AiShuttleJourneyCard c => '${c.origin}에서 ${c.destination} 가는 셔틀',
      final AiShuttleDeparturesCard c => '${c.campus}캠퍼스 전체 셔틀 시간표',
      final AiCityBusCard c when c.isHeadingToCampus =>
        '${c.referenceStopName ?? c.departureOrigin}에서 ${c.campus}캠퍼스 가는 시내버스',
      final AiCityBusCard c when c.destinationFilter != null =>
        '${c.campus}캠퍼스에서 ${c.destinationFilter} 가는 시내버스',
      // 출발지를 정한 적 없는 답변이면 이어받지 않고, 현재 위치가 필요한지 서버 AI가 판단하게 둔다.
      final AiCityBusCard _ when _serverCanAnswer => null,
      final AiCityBusCard c => '${c.campus}캠퍼스 전체 시내버스 시간표',
      final AiSubwayCard c => '${c.stationName}역 1호선 지하철',
      final AiWeatherCard c => '${c.campus}캠퍼스 날씨',
      _ => null,
    };
  }

  String? _crossDomainRouteHint(
    AiToolDomain targetDomain,
    AiInfoCard? latestCard,
  ) {
    if (latestCard == null) return null;
    if (targetDomain == AiToolDomain.cityBus &&
        latestCard is AiShuttleJourneyCard) {
      return '${latestCard.origin}에서 ${latestCard.destination} 가는 시내버스';
    }
    if (targetDomain == AiToolDomain.shuttle &&
        latestCard is AiShuttleStationsCard &&
        latestCard.stations.length == 1) {
      return '${latestCard.stations.first.name} 출발 셔틀';
    }
    if (targetDomain == AiToolDomain.shuttle && latestCard is AiCityBusCard) {
      if (latestCard.isHeadingToCampus) {
        final orig = latestCard.referenceStopName ?? latestCard.departureOrigin;
        return '$orig에서 ${latestCard.campus}캠퍼스 가는 셔틀';
      }
      if (latestCard.destinationFilter != null &&
          latestCard.destinationFilter!.isNotEmpty) {
        return '${latestCard.campus}캠퍼스에서 ${latestCard.destinationFilter} 가는 셔틀';
      }
    }
    if (targetDomain == AiToolDomain.subway) {
      final place = switch (latestCard) {
        final AiShuttleJourneyCard c => '${c.destination} ${c.origin}',
        final AiCityBusCard c => '${c.destinationFilter ?? ''} ${c.departureOrigin}',
        _ => '',
      };
      if (place.contains('천안아산') || place.contains('아산역') || place.contains('KTX')) {
        return '아산역 1호선 지하철';
      }
      if (place.contains('천안역')) {
        return '천안역 1호선 지하철';
      }
    }
    return null;
  }

  bool _isCrossDomainFollowUp(String text) {
    return RegExp(
      r'대신|말고|내려|내리|갈아|환승|그럼|아니면|타고|거기|그쪽|같은\s*곳',
    ).hasMatch(text.toLowerCase());
  }

  bool _asksTaxiOrTrain(String text) {
    final lower = text.toLowerCase();
    return RegExp(r'택시|기차|열차|ktx|srt|itx|무궁화|새마을|코레일').hasMatch(lower) &&
        !RegExp(r'지하철|1호선|전철').hasMatch(lower);
  }

  String? _buildInheritedRouteHint(
    String text,
    ({
      AiInfoCard? latest,
      AiInfoCard? shuttle,
      AiCityBusCard? cityBus,
      AiSubwayCard? subway,
      AiWeatherCard? weather,
      AiNoticesCard? notices,
      List<AiInfoCard> recentDistinctCards,
    })
    recentCards,
  ) {
    final domains = detectAiToolDomains(text);
    final lower = text.toLowerCase();
    final hasExplicitPlace = RegExp(
      r'(천안아산|아산역|천안역|배방|온양|탕정|쌍용|두정|봉명|신창|ktx|터미널|충무|지중해|차암|각원사|아캠|천캠|아산캠|천안캠)',
      caseSensitive: false,
    ).hasMatch(lower);
    final asksReversal = RegExp(
      r'반대|거꾸로|돌아오|돌아가|복귀|오는\s*(?:차|셔틀|버스|건|거)',
    ).hasMatch(lower);
    if (hasExplicitPlace ||
        lower.contains('전체') ||
        lower.contains('모두') ||
        lower.contains('전부')) {
      return null;
    }
    if (asksReversal) {
      final latest = recentCards.latest;
      if (latest is AiShuttleJourneyCard &&
          (domains.isEmpty || domains.contains(AiToolDomain.shuttle))) {
        return '${latest.destination}에서 ${latest.origin} 가는 셔틀';
      }
      return null;
    }
    if (domains.length == 1) {
      final target = domains.single;
      final sameDomain = switch (target) {
        AiToolDomain.shuttle => _routeHintFromCard(recentCards.shuttle),
        AiToolDomain.cityBus => _routeHintFromCard(recentCards.cityBus),
        AiToolDomain.subway => _routeHintFromCard(recentCards.subway),
        AiToolDomain.weather => _routeHintFromCard(recentCards.weather),
        _ => null,
      };
      // 수단을 바꿔 이어 묻는 경우("대신 시내버스는?", "내려서 지하철은?")는
      // 직전 카드의 목적지·역을 교차 도메인으로 자연스럽게 이어받는다.
      if (_isCrossDomainFollowUp(text)) {
        final crossDomain = _crossDomainRouteHint(target, recentCards.latest);
        if (crossDomain != null) return crossDomain;
      }
      return sameDomain;
    }
    // "수업이 4시에 끝나는데 그 이후는?", "막차는?", "내일은?"처럼
    // 도메인 단어를 생략한 순수 후속 질문도 직전 카드 맥락(교통·날씨)을 이어받는다.
    if (domains.isEmpty && recentCards.latest != null) {
      final isTimeOrScheduleFollowUp = RegExp(
        r'이후|이전|전에|후에|뒤에|끝나|마치|\d+\s*시|\d+\s*분|내일|모레|주말|평일|[월화수목금토일]요일|오전|오후|저녁|밤|첫차|막차|다음|그\s*다음|또\s*있|더\s*있|언제|몇\s*(?:시|대|편)',
      ).hasMatch(lower);
      if (isTimeOrScheduleFollowUp) {
        return _routeHintFromCard(recentCards.latest);
      }
    }
    return null;
  }

  List<({String role, String text})> _buildServerHistory({
    required Set<String> excludeIds,
  }) {
    final eligible = messages
        .where(
          (m) =>
              !excludeIds.contains(m.id) &&
              (!m.keepOnDevice || m.serverHistoryText != null) &&
              !m.isError &&
              m.text.trim().isNotEmpty,
        )
        .toList();
    final maxMessages = _recentContextTurnWindow * 2;
    final recent = eligible.length > maxMessages
        ? eligible.sublist(eligible.length - maxMessages)
        : eligible;

    return recent
        .map(
          (m) => (
            role: m.role == AiMessageRole.user ? 'user' : 'assistant',
            text: (m.role == AiMessageRole.user
                    ? (m.effectivePrompt ?? m.text)
                    : m.serverHistoryText ?? stripAiCardMarkers(m.text))
                .trim(),
          ),
        )
        .toList();
  }

  /// 모호한 단독 질문("셔틀 시간표좀", "지하철 시간표좀" 등)은
  /// 3B 모델 호출 전에 확정적으로 역질문 + 선택 버튼을 입력창 위에 즉시 띄운다.
  Future<bool> _tryHandlePreClarification({
    required String text,
    required String userMessageId,
    required String assistantId,
    required Stopwatch stopwatch,
    AiNearbyPlace? nearbyPlace,
    bool skipShuttle = false,
    bool skipCityBus = false,
    bool skipSubway = false,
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
        skipShuttle: skipShuttle,
        skipCityBus: skipCityBus,
        skipSubway: skipSubway,
      );
      if (pre == null) return false;

      messages.add(
        AiChatMessage(
          id: assistantId,
          role: AiMessageRole.assistant,
          text: '',
          createdAt: DateTime.now(),
          keepOnDevice: !_client.isServerBacked,
          isThinking: true,
          steps: [pre.step],
        ),
      );
      _showClarification(
        assistantId: assistantId,
        userMessageId: userMessageId,
        clarification: pre.clarification,
        stopwatch: stopwatch,
      );
      _activeAssistantId = null;
      isGenerating.value = false;
      return true;
    } catch (_) {
      // 사전 확인 실패 시 정상적으로 AI 경로로 폴백한다.
      return false;
    }
  }

  String _buildAnalyzeDebugInput(String turnPrompt) {
    final sections = <String>[];
    final sys = _client.activeSystemInstructions.trim();
    if (sys.isNotEmpty) {
      sections.add('=== SYSTEM INSTRUCTION ===\n$sys');
    }
    final toolsSchema = _client.toolsSchemaSummary.trim();
    if (toolsSchema.isNotEmpty) {
      sections.add('=== REGISTERED TOOLS ===\n$toolsSchema');
    }
    sections.add('=== USER TURN PROMPT ===\n$turnPrompt');
    return sections.join('\n\n');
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
          debugInput: systemPrompt.isEmpty ? '(시스템 프롬프트 없음)' : systemPrompt,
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
        debugInput: _buildAnalyzeDebugInput(turnPrompt),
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
        debugInput: _buildAnalyzeDebugInput(turnPrompt),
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
        _upsertStep(
          assistantId,
          AiThoughtStep(
            id: _initStepId,
            label: '기기 내 AI 세션 준비 중지',
            status: AiThoughtStatus.failed,
            elapsed: initSw.elapsed,
            debugInput: systemPrompt.isEmpty ? '(시스템 프롬프트 없음)' : systemPrompt,
            debugOutput: '사용자가 세션 준비를 중지했습니다.',
          ),
        );
        _finishThinking(assistantId, stopwatch, stopped: true);
        _updateAssistantMessage(assistantId, content: '응답 생성을 멈췄어요.');
        return false;
      }
      if (!ready) {
        _upsertStep(
          assistantId,
          AiThoughtStep(
            id: _initStepId,
            label: '기기 내 AI 세션 준비 실패',
            status: AiThoughtStatus.failed,
            elapsed: initSw.elapsed,
            debugInput: systemPrompt.isEmpty ? '(시스템 프롬프트 없음)' : systemPrompt,
            debugOutput: '온디바이스 AI 세션 초기화에 실패했습니다.',
          ),
        );
        _finishThinking(assistantId, stopwatch, stopped: true);
        _updateAssistantMessage(
          assistantId,
          content: '기기 내 AI를 준비하지 못했어요. 잠시 후 다시 시도해 주세요.',
          isError: true,
        );
        return false;
      }
      final toolsSchema = _client.toolsSchemaSummary.trim();
      final initOutput = toolsSchema.isEmpty
          ? '세션 초기화 완료'
          : '세션 초기화 완료\n\n=== REGISTERED TOOLS ===\n$toolsSchema';
      _upsertStep(
        assistantId,
        AiThoughtStep(
          id: _initStepId,
          label: '기기 내 AI 세션 준비 완료',
          status: AiThoughtStatus.done,
          elapsed: initSw.elapsed,
          debugInput: systemPrompt.isEmpty ? '(시스템 프롬프트 없음)' : systemPrompt,
          debugOutput: initOutput,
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
        _upsertStep(
          assistantId,
          AiThoughtStep(
            id: _compactStepId,
            label: '이전 대화 메모리 정리 중지',
            status: AiThoughtStatus.failed,
            elapsed: compactSw.elapsed,
            debugInput: compactSummary,
            debugOutput: '사용자가 메모리 정리를 중지했습니다.',
          ),
        );
        _finishThinking(assistantId, stopwatch, stopped: true);
        _updateAssistantMessage(assistantId, content: '응답 생성을 멈췄어요.');
        return false;
      }
      if (compacted) {
        _turnsSinceCompact = 0;
        _toolCallsSinceCompact = 0;
      }
      final activeSys = _client.activeSystemInstructions.trim();
      final compactOutput = compacted
          ? (activeSys.isEmpty
                ? '세션 재생성 완료 (최근 맥락만 유지)'
                : '세션 재생성 완료\n\n=== ACTIVE SYSTEM INSTRUCTION ===\n$activeSys')
          : '메모리 정리 건너뜀 (기존 세션 유지)';
      _upsertStep(
        assistantId,
        AiThoughtStep(
          id: _compactStepId,
          label: compacted ? '이전 대화 메모리 정리 완료' : '메모리 정리 건너뜀',
          detail: compacted ? '오래된 조회 기록을 비우고 최근 맥락만 유지' : null,
          status: AiThoughtStatus.done,
          elapsed: compactSw.elapsed,
          debugInput: compactSummary,
          debugOutput: compactOutput,
        ),
      );
      _startAnalyzeStep(assistantId, turnPrompt);
    }
    return true;
  }

  void _attachStepOutput(String assistantId, String output) {
    final current = _findMessage(assistantId);
    if (current == null || current.steps.isEmpty) return;
    final updated = List<AiThoughtStep>.from(current.steps);
    final composeIdx = updated.indexWhere((s) => s.id == _composeStepId);
    final targetIdx = composeIdx != -1
        ? composeIdx
        : updated.indexWhere((s) => s.id == _analyzeStepId);
    if (targetIdx == -1) return;
    updated[targetIdx] = updated[targetIdx].copyWith(debugOutput: output);
    _updateAssistantMessage(assistantId, steps: updated);
  }

  void _handleGenerationError({
    required String assistantId,
    required Object error,
    required Stopwatch stopwatch,
    required bool hasBuffer,
    required bool isStreamError,
  }) {
    _finishThinking(assistantId, stopwatch, stopped: _stoppedByUser);
    _attachStepOutput(
      assistantId,
      _stoppedByUser ? '[사용자 중지]\n$error' : '[오류]\n$error',
    );
    if (isStreamError && _stoppedByUser) {
      if (!hasBuffer) {
        _updateAssistantMessage(assistantId, content: '응답 생성을 멈췄어요.');
      }
    } else if (error is ServerAiException) {
      _updateAssistantMessage(
        assistantId,
        content: error.message,
        isError: true,
      );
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

  String _buildFullDebugInputPrompt({
    required String turnPrompt,
    required List<AiThoughtStep> steps,
  }) {
    final sections = <String>[];
    final sys = _client.activeSystemInstructions.trim();
    if (sys.isNotEmpty) {
      sections.add('=== SYSTEM INSTRUCTION ===\n$sys');
    }
    final toolsSchema = _client.toolsSchemaSummary.trim();
    if (toolsSchema.isNotEmpty) {
      sections.add('=== REGISTERED TOOLS ===\n$toolsSchema');
    }
    sections.add('=== USER TURN PROMPT ===\n$turnPrompt');

    final toolSteps = steps.where((s) => s.isTool).toList();
    if (toolSteps.isNotEmpty) {
      final toolLog = toolSteps
          .map((s) {
            final buf = StringBuffer('• ${s.label}');
            if (s.debugInput != null && s.debugInput!.isNotEmpty) {
              buf.write('\n  input: ${s.debugInput}');
            }
            if (s.debugOutput != null && s.debugOutput!.isNotEmpty) {
              buf.write('\n  output: ${s.debugOutput}');
            }
            return buf.toString();
          })
          .join('\n');
      sections.add('=== TOOL CALLS & RESULTS ===\n$toolLog');
    }
    return sections.join('\n\n');
  }

  Future<({String fullInput, AiTokenUsage? usage})> _buildDebugTelemetry({
    required String turnPrompt,
    required String rawOutput,
    required List<AiThoughtStep> steps,
  }) async {
    final fullInput = _buildFullDebugInputPrompt(
      turnPrompt: turnPrompt,
      steps: steps,
    );
    if (!kDebugMode) {
      return (fullInput: fullInput, usage: null);
    }
    final results = await Future.wait<Object?>([
      _client.countTokens(fullInput),
      _client.countTokens(rawOutput),
      _client.getTokenLimit(),
    ]);
    final inRes = results[0] as ({int count, bool isExact});
    final outRes = results[1] as ({int count, bool isExact});
    final limit = results[2] as int?;
    return (
      fullInput: fullInput,
      usage: AiTokenUsage(
        inputTokens: inRes.count,
        outputTokens: outRes.count,
        isExact: inRes.isExact && outRes.isExact,
        tokenLimit: limit,
      ),
    );
  }

  Future<bool> _recoverMissingToolCall({
    required String assistantId,
    required String userMessageId,
    required String userText,
    required String turnPrompt,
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
      _showClarification(
        assistantId: assistantId,
        userMessageId: userMessageId,
        clarification: clarification,
        stopwatch: stopwatch,
        rawModelText: rawModelText,
      );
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
            rawModelText.trim().isEmpty ? '(빈 응답)' : rawModelText;
        final telemetry = kDebugMode
            ? await _buildDebugTelemetry(
                turnPrompt: turnPrompt,
                rawOutput: rawModelText,
                steps: updated,
              )
            : null;
        updated[targetIdx] = updated[targetIdx].copyWith(
          debugInput: telemetry?.fullInput,
          debugOutput:
              '[도구 미호출 감지 → 직접 조회 복구]\n원본 모델 응답:\n$modelPreview\n\n복구 응답:\n${result.text}',
          tokenUsage: telemetry?.usage,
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
      _recordFollowUpOptions(assistantId, pendingClarification.value!);
    }
    _turnsSinceCompact++;
    return true;
  }

  /// 답변 도중 기기 내 AI로 전환했다면 서버 답으로 보지 않는다.
  bool _answeredByServer(String assistantId) =>
      _client.isServerBacked &&
      !(_findMessage(assistantId)?.steps.any((s) => s.id == 'server_fallback') ??
          false);

  Future<void> _finalizeAssistantTurn({
    required String assistantId,
    required String userMessageId,
    required String turnPrompt,
    required String rawBufferText,
    required Stopwatch stopwatch,
    bool forceContentUpdate = false,
    String? nearbyOfferQuestion,
  }) async {
    _finishThinking(assistantId, stopwatch, stopped: _stoppedByUser);
    final clarification = _activeClarification;
    final current = _findMessage(assistantId);
    final useClarificationText =
        clarification != null &&
        _pendingCards.isEmpty &&
        (current?.cards.isEmpty ?? true);

    if (useClarificationText) {
      _showClarification(
        assistantId: assistantId,
        userMessageId: userMessageId,
        clarification: clarification,
        stopwatch: stopwatch,
        rawModelText: rawBufferText,
      );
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

    // 스트리밍으로 이미 보여 준 본문을 서버가 검증 후 고쳤다면 고친 본문으로 바꾼다.
    final serverCorrectedText = _client.consumeCorrectedText();
    final rawText = serverCorrectedText ?? rawBufferText;
    // 서버 답은 카드가 없는 조회 결과(열차 등)까지 아는 서버가 이미 검사했다.
    // 카드만 아는 앱이 다시 검사하면 맞는 시각을 지우므로 온디바이스 답만 검사한다.
    final verification = _pendingCards.isNotEmpty && !_answeredByServer(assistantId)
        ? verifyAnswerAgainstCards(
            modelText: rawText,
            cards: _pendingCards,
          )
        : (text: rawText, corrected: false, reason: null);

    List<AiThoughtStep>? updatedSteps;
    final serverUsage = _client.consumeLastTurnUsage();
    if (current != null && current.steps.isNotEmpty) {
      final updated = List<AiThoughtStep>.from(current.steps);
      final composeIdx = updated.indexWhere((s) => s.id == _composeStepId);
      final targetIdx = composeIdx != -1
          ? composeIdx
          : updated.indexWhere((s) => s.id == _analyzeStepId);
      if (targetIdx != -1) {
        final existingStep = updated[targetIdx];
        final useServerTelemetry =
            serverUsage != null &&
            (existingStep.debugInput != null || _client.isServerBacked);
        final telemetry = (!useServerTelemetry && kDebugMode)
            ? await _buildDebugTelemetry(
                turnPrompt: turnPrompt,
                rawOutput: rawText,
                steps: updated,
              )
            : null;
        final debugOut = verification.corrected
            ? '[시각 검증 교정: ${verification.reason}]\n원본:\n$rawText\n\n교정:\n${verification.text}'
            : (existingStep.debugOutput ?? rawText);
        final hasServerCompose = _client.isServerBacked && serverUsage != null;
        updated[targetIdx] = existingStep.copyWith(
          debugInput: hasServerCompose
              ? (existingStep.debugInput ?? telemetry?.fullInput)
              : (telemetry?.fullInput ?? existingStep.debugInput),
          debugOutput: debugOut,
          tokenUsage: serverUsage ?? telemetry?.usage,
        );
        updatedSteps = updated;
      }
    }

    // 답변 텍스트 정리가 끝난 시점에 시각 검증을 마친 본문과 정보 카드를 함께 노출한다.
    _updateAssistantMessage(
      assistantId,
      content:
          (verification.corrected ||
              forceContentUpdate ||
              serverCorrectedText != null)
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
      _recordFollowUpOptions(assistantId, pendingClarification.value!);
    } else if (nearbyOfferQuestion != null &&
        !_stoppedByUser &&
        _pendingCards.length == 1) {
      final offer = buildNearbyOriginOffer(
        nearbyOfferQuestion,
        nearbyPlace: nearbyPlace.value,
        answeredCard: _pendingCards.single,
      );
      if (offer != null) {
        pendingClarification.value = offer;
        _pendingClarificationUserMsgId = null;
        _recordFollowUpOptions(assistantId, offer);
      }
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
    List<AiThoughtStep> askedSteps = const [],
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

    final carriedSteps = matchedSuggestion == null
        ? askedSteps
        : _takeAskedSteps(matchedSuggestion);

    // 새 턴이 시작되면 기존 입력창 위 역질문 창은 즉시 닫는다.
    pendingClarification.value = null;
    _pendingClarificationUserMsgId = null;

    if (matchedSuggestion?.localLookup != null) {
      return _answerOnDevice(matchedSuggestion!, displayText: trimmed);
    }

    final text = matchedSuggestion?.prompt ?? trimmed;
    final preservedOriginalText =
        (matchedSuggestion != null && effectiveReplaceId != null)
            ? _findMessage(effectiveReplaceId)?.text
            : null;
    final bubbleText =
        (displayText ?? preservedOriginalText ?? trimmed).trim();

    late final String userMessageId;
    final replaceIdx = effectiveReplaceId == null
        ? -1
        : messages.indexWhere((m) => m.id == effectiveReplaceId);
    if (replaceIdx != -1) {
      userMessageId = messages[replaceIdx].id;
      messages[replaceIdx] = messages[replaceIdx].copyWith(
        text: bubbleText,
        keepOnDevice: !_client.isServerBacked,
      );
    } else {
      userMessageId = _nextId();
      messages.add(
        AiChatMessage(
          id: userMessageId,
          role: AiMessageRole.user,
          text: bubbleText,
          createdAt: DateTime.now(),
          keepOnDevice: !_client.isServerBacked,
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

    final recentCards = _findRecentContextCards(
      excludeIds: {userMessageId, assistantId},
    );

    // 서버 AI는 기본값으로 바로 답하고 정말 모호할 때만 스스로 되묻는다.
    if (displayText == null && matchedSuggestion == null && !_serverCanAnswer) {
      final allowCrossFollowUp = _isCrossDomainFollowUp(text);
      final hasCrossShuttle =
          allowCrossFollowUp &&
          _crossDomainRouteHint(AiToolDomain.shuttle, recentCards.latest) !=
              null;
      final hasCrossBus =
          allowCrossFollowUp &&
          _crossDomainRouteHint(AiToolDomain.cityBus, recentCards.latest) !=
              null;
      final hasCrossSubway =
          allowCrossFollowUp &&
          _crossDomainRouteHint(AiToolDomain.subway, recentCards.latest) !=
              null;
      final handled = await _tryHandlePreClarification(
        text: text,
        userMessageId: userMessageId,
        assistantId: assistantId,
        stopwatch: stopwatch,
        // 한도 소진으로 기기 내 AI가 답하더라도 질문은 서버를 먼저 거치므로 위치를 넣지 않는다.
        nearbyPlace: _client.isServerBacked ? null : nearby,
        skipShuttle: recentCards.shuttle != null || hasCrossShuttle,
        skipCityBus: recentCards.cityBus != null || hasCrossBus,
        skipSubway: recentCards.subway != null || hasCrossSubway,
      );
      if (handled) return;
    }

    // 앱이 직접 답한 직후에는 그보다 오래된 카드의 경로를 이어받지 않는다. 서버 AI가 기록을 보고 잇는다.
    // 택시팟·기차 질문에도 셔틀·버스 카드의 조건을 붙이지 않는다.
    final lastAnswer = messages.reversed
        .where((m) => m.role == AiMessageRole.assistant && !m.isError)
        .firstOrNull;
    final followsLocalAnswer =
        _client.isServerBacked && lastAnswer?.serverHistoryText != null;
    final inheritedRouteHint =
        (displayText == null &&
            matchedSuggestion == null &&
            !followsLocalAnswer &&
            !(_client.isServerBacked && _asksTaxiOrTrain(text)))
        ? _buildInheritedRouteHint(text, recentCards)
        : null;
    final locationRewrite =
        (displayText == null &&
            matchedSuggestion == null &&
            inheritedRouteHint == null &&
            // 위치에서 알아낸 정류장 이름은 AI 서버로 보내지 않는다.
            !_client.isServerBacked)
        ? applyNearbyOriginIfNeeded(text, nearby)
        : null;
    final contextHint =
        inheritedRouteHint ??
        (displayText == null && matchedSuggestion == null && _serverCanAnswer
            ? buildDefaultSubwayStationHint(text)
            : null);
    final effectiveText = contextHint != null
        ? '$text\n($contextHint)'
        : (locationRewrite?.rewrittenPrompt ?? text);

    // 실제 모델에 전달된 선택/이어받기 결합 문맥을 사용자 메시지에 내부 기록해
    // 다음 턴 히스토리 동기화 시 UI 말풍선을 건드리지 않고도 정확한 경로가 유지되게 한다.
    final userMsgIdx = messages.indexWhere((m) => m.id == userMessageId);
    if (userMsgIdx != -1 && effectiveText != messages[userMsgIdx].text) {
      messages[userMsgIdx] = messages[userMsgIdx].copyWith(
        effectivePrompt: effectiveText,
      );
    }

    final requiredDomains = detectAiToolDomains(effectiveText);
    final gateStreamingUntilTool = requiredDomains.isNotEmpty;

    final needsInit = !isInitialized.value;
    final needsCompact =
        !needsInit &&
        !_client.isServerBacked &&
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

    // 서버 기반 클라이언트에는 최근 3턴 텍스트 히스토리와 직전 카드 요약 1줄을 함께 동기화한다.
    if (_client.isServerBacked) {
      _client.syncConversationHistory(
        _buildServerHistory(excludeIds: {userMessageId, assistantId}),
        recentContext: _buildRecentContextSummary(
          recentCards.recentDistinctCards,
        ),
      );
    }

    final initialSteps = <AiThoughtStep>[
      ...carriedSteps,
      if (contextHint != null)
        AiThoughtStep(
          id: 'context_hint',
          label: inheritedRouteHint != null
              ? '이전 대화의 조건 이어받기'
              : '설정한 기본 역 적용',
          detail: contextHint,
          status: AiThoughtStatus.done,
        ),
      if (locationRewrite != null)
        AiThoughtStep(
          id: 'nearby_origin',
          label: '현재 위치 기준 출발지 적용',
          detail: locationRewrite.appliedPlace.badgeText,
          status: AiThoughtStatus.done,
          debugInput:
              '원본 질문: $text\n감지된 위치: ${locationRewrite.appliedPlace.stationName} (${locationRewrite.appliedPlace.distanceLabel})',
          debugOutput: '적용된 질문: ${locationRewrite.rewrittenPrompt}',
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
        keepOnDevice: !_client.isServerBacked,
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
          final streamedText = useClarification
              ? clarification.question
              : buffer.toString();
          // 스트리밍 중 완료된 `[[card:...]]` 마커 개수만큼 해당 슬롯 카드를 순차적으로 인라인 노출한다.
          List<AiInfoCard>? inlineReadyCards;
          if (!useClarification && _pendingCards.isNotEmpty) {
            final slotCounts = countCompletedAiCardSlots(streamedText);
            if (slotCounts.isNotEmpty) {
              final usedPerSlot = <String, int>{};
              final matched = <AiInfoCard>[];
              for (final card in _pendingCards) {
                final slot = aiCardSlotName(card);
                final allowed = slotCounts[slot] ?? 0;
                final used = usedPerSlot[slot] ?? 0;
                if (used < allowed) {
                  usedPerSlot[slot] = used + 1;
                  matched.add(card);
                }
              }
              if (matched.isNotEmpty) {
                inlineReadyCards = List<AiInfoCard>.unmodifiable(matched);
              }
            }
          }
          _updateAssistantMessage(
            assistantId,
            content: streamedText,
            cards: inlineReadyCards,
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
        _attachStepOutput(
          assistantId,
          buffer.isEmpty ? '[사용자 중지] (출력 없음)' : '[사용자 중지]\n${buffer.toString()}',
        );
        if (!streamVisible || buffer.isEmpty) {
          _updateAssistantMessage(assistantId, content: '응답 생성을 멈췄어요.');
        }
        return;
      }
      if (streamError != null) return;

      final nearbyBusQuery = _client.consumeNearbyCityBusQuery();
      if (nearbyBusQuery != null) {
        await _answerNearbyCityBus(
          nearbyBusQuery,
          assistantId: assistantId,
          userText: effectiveText,
          stopwatch: stopwatch,
        );
        return;
      }

      final taxiPartyQuery = _client.consumeTaxiPartyQuery();
      if (taxiPartyQuery != null && buffer.isEmpty) {
        await _answerTaxiParty(
          taxiPartyQuery,
          assistantId: assistantId,
          stopwatch: stopwatch,
        );
        return;
      }

      final missingToolCall =
          !_answeredByServer(assistantId) &&
          requiredDomains.isNotEmpty &&
          !_hasToolCallInTurn &&
          _pendingCards.isEmpty &&
          _activeClarification == null;

      if (missingToolCall) {
        final recovered = await _recoverMissingToolCall(
          assistantId: assistantId,
          userMessageId: userMessageId,
          userText: effectiveText,
          turnPrompt: turnPrompt,
          domains: requiredDomains,
          rawModelText: buffer.toString(),
          stopwatch: stopwatch,
        );
        if (recovered || _stoppedByUser) return;
      }

      await _finalizeAssistantTurn(
        assistantId: assistantId,
        userMessageId: userMessageId,
        turnPrompt: turnPrompt,
        rawBufferText: buffer.toString(),
        stopwatch: stopwatch,
        forceContentUpdate: !streamVisible,
        // 선택지로 고른 질문이나 직전 경로를 이어받은 질문은 출발지가 이미 정해져 있다.
        nearbyOfferQuestion:
            _client.isServerBacked &&
                displayText == null &&
                matchedSuggestion == null &&
                inheritedRouteHint == null
            ? text
            : null,
      );
      if (taxiPartyQuery != null && !_stoppedByUser) {
        await _answerTaxiParty(
          taxiPartyQuery,
          assistantId: assistantId,
          stopwatch: stopwatch,
        );
      }
    } catch (error) {
      _handleGenerationError(
        assistantId: assistantId,
        error: error,
        stopwatch: stopwatch,
        hasBuffer: false,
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
      final now = (_nowProvider ?? DateTime.now)();
      // 오늘이 아니라 카드에 적힌 날짜의 반대 방향을 조회한다.
      final targetDay = parseAiDateLabel(card.dateLabel, now) ?? now;
      final dateStr = DateFormat('yyyy-MM-dd').format(targetDay);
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
