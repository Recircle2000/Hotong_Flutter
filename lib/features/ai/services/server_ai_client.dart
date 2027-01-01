import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:hsro/core/repository/app_config_repository.dart';
import 'package:hsro/core/services/app_check_service.dart';
import 'package:hsro/core/utils/env_config.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/ai_service.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/city_bus_nearby.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/ai/tools/taxi_party_lookup.dart';
import 'package:hsro/features/notice/models/emergency_notice_model.dart';
import 'package:hsro/features/notice/models/notice_model.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// 서버 AI API(`/api/ai/chat`) 오류 응답.
class ServerAiException implements Exception {
  const ServerAiException({
    required this.statusCode,
    required this.code,
    required this.message,
    this.shouldFallbackOnDevice = false,
  });

  final int statusCode;
  final String code;
  final String message;
  final bool shouldFallbackOnDevice;

  @override
  String toString() => 'ServerAiException($statusCode, $code): $message';
}

/// 서버 `cards` JSON 1건을 Flutter [AiInfoCard] 모델로 변환한다.
/// 구버전 앱이 모르는 신규 카드 타입은 null을 반환해 안전하게 무시한다.
AiInfoCard? parseServerAiInfoCard(Map<String, dynamic> map) {
  final type = map['type']?.toString();
  switch (type) {
    case 'shuttle_journey':
      final rawJourneys = (map['journeys'] as List?) ?? const [];
      AiShuttleJourneyItem parseJourney(Map j) => AiShuttleJourneyItem(
        departureTime: j['departureTime']?.toString() ?? '',
        arrivalTime: j['arrivalTime']?.toString() ?? '',
        routeName: j['routeName']?.toString() ?? '',
        durationMinutes: (j['durationMinutes'] as num?)?.toInt() ?? 0,
        minutesLeft: (j['minutesLeft'] as num?)?.toInt(),
        isLastBus: j['isLastBus'] == true,
      );
      final rawPrevJourney = map['previousJourney'];
      return AiShuttleJourneyCard(
        origin: map['origin']?.toString() ?? '',
        destination: map['destination']?.toString() ?? '',
        dateLabel: map['dateLabel']?.toString() ?? '',
        scheduleType: map['scheduleType']?.toString() ?? '',
        totalCount: (map['totalCount'] as num?)?.toInt() ?? 0,
        journeys: rawJourneys.whereType<Map>().map(parseJourney).toList(),
        previousJourney:
            rawPrevJourney is Map ? parseJourney(rawPrevJourney) : null,
        lastDeparture: map['lastDeparture']?.toString(),
        afterTime: map['afterTime']?.toString(),
        arriveBy: map['arriveBy']?.toString(),
        intent: _parseIntent(map['intent']?.toString()),
        matchingCount: (map['matchingCount'] as num?)?.toInt(),
      );

    case 'shuttle_departures':
      final rawDeps = (map['departures'] as List?) ?? const [];
      AiShuttleDepartureItem parseDep(Map d) => AiShuttleDepartureItem(
        departureTime: d['departureTime']?.toString() ?? '',
        routeName: d['routeName']?.toString() ?? '',
        minutesLeft: (d['minutesLeft'] as num?)?.toInt(),
        isLastBus: d['isLastBus'] == true,
      );
      final rawPrevDep = map['previousDeparture'];
      return AiShuttleDeparturesCard(
        campus: map['campus']?.toString() ?? '아산',
        dateLabel: map['dateLabel']?.toString() ?? '',
        scheduleType: map['scheduleType']?.toString() ?? '',
        totalCount: (map['totalCount'] as num?)?.toInt() ?? 0,
        departures: rawDeps.whereType<Map>().map(parseDep).toList(),
        previousDeparture: rawPrevDep is Map ? parseDep(rawPrevDep) : null,
        lastDeparture: map['lastDeparture']?.toString(),
        afterTime: map['afterTime']?.toString(),
        intent: _parseIntent(map['intent']?.toString()),
        matchingCount: (map['matchingCount'] as num?)?.toInt(),
      );

    case 'city_bus':
      final rawDeps = (map['departures'] as List?) ?? const [];
      final rawLive = (map['livePositions'] as List?) ?? const [];
      return AiCityBusCard(
        campus: map['campus']?.toString() ?? '아산',
        departureOrigin: map['departureOrigin']?.toString() ?? '',
        destinationFilter: map['destinationFilter']?.toString(),
        lastDeparture: map['lastDeparture']?.toString(),
        realtimeCount: (map['realtimeCount'] as num?)?.toInt() ?? 0,
        isHeadingToCampus: map['isHeadingToCampus'] == true,
        locationMode: map['locationMode'] == true,
        referenceStopName: map['referenceStopName']?.toString(),
        intent: _parseIntent(map['intent']?.toString()),
        afterTime: map['afterTime']?.toString(),
        matchingCount: (map['matchingCount'] as num?)?.toInt(),
        routeNote: map['routeNote']?.toString(),
        departures: rawDeps.whereType<Map>().map((d) {
          return AiCityBusItem(
            routeName: d['routeName']?.toString() ?? '',
            destination: d['destination']?.toString() ?? '',
            departureTime: d['departureTime']?.toString() ?? '',
            origin: d['origin']?.toString(),
            minutesLeft: (d['minutesLeft'] as num?)?.toInt(),
            isLastBus: d['isLastBus'] == true,
            isTerminusDeparture: d['isTerminusDeparture'] != false,
          );
        }).toList(),
        livePositions: rawLive.whereType<Map>().map((p) {
          return AiCityBusLiveItem(
            routeName: p['routeName']?.toString() ?? '',
            currentStation: p['currentStation']?.toString() ?? '',
            statusLabel: p['statusLabel']?.toString() ?? '',
            destination: p['destination']?.toString() ?? '',
            targetStopName: p['targetStopName']?.toString(),
            stopsUntilTarget: (p['stopsUntilTarget'] as num?)?.toInt(),
          );
        }).toList(),
      );

    case 'subway':
      final rawByDir = map['trainsByDirection'];
      final trainsByDir = <String, List<AiSubwayTrainItem>>{};
      if (rawByDir is Map) {
        rawByDir.forEach((key, value) {
          if (value is List) {
            trainsByDir[key.toString()] = value.whereType<Map>().map((t) {
              return AiSubwayTrainItem(
                departureTime: t['departureTime']?.toString() ?? '',
                destination: t['destination']?.toString() ?? '',
                isExpress: t['isExpress'] == true,
                minutesLeft: (t['minutesLeft'] as num?)?.toInt(),
              );
            }).toList();
          }
        });
      }
      final rawRealtime = (map['realtimeArrivals'] as List?) ?? const [];
      final realtimeArrivals = rawRealtime
          .whereType<Map>()
          .map(
            (r) => AiSubwayRealtimeItem(
              direction: r['direction']?.toString() ?? '',
              trainLine: r['trainLine']?.toString() ?? '',
              message: r['message']?.toString() ?? '',
            ),
          )
          .where((r) => r.message.isNotEmpty)
          .toList();
      return AiSubwayCard(
        stationName: map['stationName']?.toString() ?? '아산',
        dayType: map['dayType']?.toString() ?? '평일',
        trainsByDirection: trainsByDir,
        afterTime: map['afterTime']?.toString(),
        beforeTime: map['beforeTime']?.toString(),
        realtimeArrivals: realtimeArrivals,
      );

    case 'train':
      final rawStations = (map['stations'] as List?) ?? const [];
      final stations = rawStations
          .whereType<Map>()
          .map((s) {
            final rawTrains = (s['trains'] as List?) ?? const [];
            return (
              station: s['station']?.toString() ?? '',
              trains: rawTrains.whereType<Map>().map((t) {
                return AiTrainItem(
                  departureTime: t['departureTime']?.toString() ?? '',
                  arrivalTime: t['arrivalTime']?.toString() ?? '',
                  destination: t['destination']?.toString() ?? '',
                  kind: t['kind']?.toString() ?? '',
                  isTourist: t['isTourist'] == true,
                  minutesLeft: (t['minutesLeft'] as num?)?.toInt(),
                  laterStops: ((t['laterStops'] as List?) ?? const [])
                      .whereType<Map>()
                      .map(
                        (stop) => (
                          station: stop['station']?.toString() ?? '',
                          arrivalTime: stop['arrivalTime']?.toString() ?? '',
                        ),
                      )
                      .toList(),
                );
              }).toList(),
            );
          })
          .where((s) => s.trains.isNotEmpty)
          .toList();
      if (stations.isEmpty) return null;
      final rawDestinations = (map['destinations'] as List?) ?? const [];
      return AiTrainCard(
        trainType: map['trainType']?.toString() ?? '전체',
        dateLabel: map['dateLabel']?.toString() ?? '',
        destinations: rawDestinations.map((d) => d.toString()).toList(),
        stations: stations,
        afterTime: map['afterTime']?.toString(),
        arriveBy: map['arriveBy']?.toString(),
        intent: _parseIntent(map['intent']?.toString()),
        shuttleArrival: map['shuttleArrival']?.toString(),
        transferMinutes: (map['transferMinutes'] as num?)?.toInt(),
      );

    case 'weather':
      final rawHourly = (map['hourlyItems'] as List?) ?? const [];
      final hourlyItems = rawHourly.whereType<Map>().map((h) {
        return AiWeatherHourlyItem(
          time: h['time']?.toString() ?? '',
          temperature: (h['temperature'] as num?)?.round(),
          condition: WeatherCondition.parse(h['condition']),
          isDay: h['isDay'] != false,
          rainProbability: (h['rainProbability'] as num?)?.round(),
          isTarget: h['isTarget'] == true,
        );
      }).toList();
      return AiWeatherCard(
        campus: map['campus']?.toString() ?? '아산',
        targetLabel: map['targetLabel']?.toString(),
        temperature: (map['temperature'] as num?)?.round(),
        condition: WeatherCondition.parse(map['condition']),
        isDay: map['isDay'] != false,
        minTemp: (map['minTemp'] as num?)?.round(),
        maxTemp: (map['maxTemp'] as num?)?.round(),
        humidity: (map['humidity'] as num?)?.round(),
        windSpeed: (map['windSpeed'] as num?)?.toDouble(),
        rainProbability: (map['rainProbability'] as num?)?.round(),
        message: map['message']?.toString(),
        hourlyItems: hourlyItems,
      );

    case 'notices':
      final rawNotices = (map['notices'] as List?) ?? const [];
      final pinnedIds = <int>{};
      final notices = rawNotices.whereType<Map>().map((n) {
        final id = (n['id'] as num?)?.toInt() ?? 0;
        if (n['isPinned'] == true) {
          pinnedIds.add(id);
        }
        final createdAtRaw = n['createdAt']?.toString() ?? '';
        return Notice(
          id: id,
          title: n['title']?.toString() ?? '',
          content: n['content']?.toString() ?? '',
          noticeType: n['noticeType']?.toString() ?? 'App',
          createdAt: DateTime.tryParse(createdAtRaw) ?? DateTime.now(),
        );
      }).toList();
      final rawEmergencies = (map['emergencyNotices'] as List?) ?? const [];
      final emergencies = rawEmergencies.whereType<Map>().map((em) {
        final createdAtRaw = em['createdAt']?.toString() ?? '';
        final endAtRaw = em['endAt']?.toString() ?? '';
        return EmergencyNotice(
          id: (em['id'] as num?)?.toInt() ?? 0,
          category: em['category']?.toString() ?? 'shuttle',
          title: em['title']?.toString() ?? '',
          content: em['content']?.toString() ?? '',
          createdAt: DateTime.tryParse(createdAtRaw) ?? DateTime.now(),
          endAt: DateTime.tryParse(endAtRaw) ?? DateTime.now(),
        );
      }).toList();
      return AiNoticesCard(
        notices: notices,
        keyword: map['keyword']?.toString(),
        emergencyNotices: emergencies,
        pinnedNoticeIds: pinnedIds,
      );

    case 'shuttle_stations':
      final rawStations = (map['stations'] as List?) ?? const [];
      final stations = rawStations
          .whereType<Map>()
          .map(
            (s) => AiShuttleStationItem(
              id: (s['id'] as num?)?.toInt() ?? 0,
              name: s['name']?.toString() ?? '',
              description: s['description']?.toString(),
              imageUrl: s['imageUrl']?.toString(),
            ),
          )
          .where((s) => s.name.isNotEmpty)
          .toList();
      if (stations.isEmpty) return null;
      return AiShuttleStationsCard(
        stations: stations,
        query: map['query']?.toString(),
        totalCount: (map['totalCount'] as num?)?.toInt() ?? stations.length,
      );

    default:
      return null;
  }
}

ShuttleQueryIntent _parseIntent(String? raw) {
  return switch (raw) {
    'first' => ShuttleQueryIntent.first,
    'last' => ShuttleQueryIntent.last,
    'arriveBy' => ShuttleQueryIntent.arriveBy,
    'list' => ShuttleQueryIntent.list,
    _ => ShuttleQueryIntent.next,
  };
}

AiClarification? _parseClarification(Object? raw) {
  if (raw is! Map) return null;
  final question = raw['question']?.toString() ?? '';
  final rawSuggestions = (raw['suggestions'] as List?) ?? const [];
  final suggestions = rawSuggestions
      .whereType<Map>()
      .map(
        (s) => AiSuggestion(
          label: s['label']?.toString() ?? '',
          prompt: s['prompt']?.toString() ?? '',
        ),
      )
      .where((s) => s.label.isNotEmpty && s.prompt.isNotEmpty)
      .toList();
  if (suggestions.isEmpty) return null;
  return AiClarification(
    question: question,
    suggestions: suggestions,
    switchLabel: raw['switch_label']?.toString(),
    alternate: _parseClarification(raw['alternate']),
  );
}

/// `Hotong_Fastapi` 서버(`POST /api/ai/chat`)와 통신하는 호통 AI 클라이언트.
/// 위치정보법 준수를 위해 위치 좌표는 전송하지 않으며, 텍스트·캠퍼스·익명 기기 ID만 전송한다.
class ServerHsroAiClient extends HsroAiClient {
  ServerHsroAiClient({
    http.Client? httpClient,
    AppConfigRepository? appConfigRepository,
    String? baseUrl,
    Future<String?> Function()? appCheckTokenProvider,
    Future<String> Function()? installIdProvider,
    String Function()? campusProvider,
  }) : _httpClient = httpClient ?? http.Client(),
       _ownsHttpClient = httpClient == null,
       _appConfig = appConfigRepository ?? AppConfigRepository.shared,
       _baseUrl = baseUrl,
       _appCheckTokenProvider = appCheckTokenProvider,
       _installIdProvider = installIdProvider,
       _campusProvider = campusProvider;

  static const _installIdPrefKey = 'hsro_ai_install_id';

  final http.Client _httpClient;
  final bool _ownsHttpClient;
  final AppConfigRepository _appConfig;
  final String? _baseUrl;
  final Future<String?> Function()? _appCheckTokenProvider;
  final Future<String> Function()? _installIdProvider;
  final String Function()? _campusProvider;

  AiThoughtStepCallback? _onStep;
  AiInfoCardCallback? _onCard;
  AiClarificationCallback? _onClarification;
  List<({String role, String text})> _history = const [];
  String? _recentContext;
  AiTokenUsage? _lastTurnUsage;
  String? _correctedText;
  AiNearbyCityBusQuery? _nearbyCityBusQuery;
  AiTaxiPartyQuery? _taxiPartyQuery;
  AiDailyQuota? _latestQuota;
  String? _cachedInstallId;
  bool _cancelled = false;

  String get _resolvedBaseUrl =>
      (_baseUrl ?? EnvConfig.baseUrl).replaceFirst(RegExp(r'/$'), '');

  @override
  bool get isServerBacked => true;

  @override
  bool get supportsOnDeviceFallback => false;

  @override
  String get engineSubtitle => '클라우드';

  @override
  void syncConversationHistory(
    List<({String role, String text})> history, {
    String? recentContext,
  }) {
    _history = List.unmodifiable(history);
    final trimmed = recentContext?.trim();
    _recentContext = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
  }

  @override
  AiTokenUsage? consumeLastTurnUsage() {
    final usage = _lastTurnUsage;
    _lastTurnUsage = null;
    return usage;
  }

  @override
  String? consumeCorrectedText() {
    final text = _correctedText;
    _correctedText = null;
    return text;
  }

  @override
  AiNearbyCityBusQuery? consumeNearbyCityBusQuery() {
    final query = _nearbyCityBusQuery;
    _nearbyCityBusQuery = null;
    return query;
  }

  @override
  AiTaxiPartyQuery? consumeTaxiPartyQuery() {
    final query = _taxiPartyQuery;
    _taxiPartyQuery = null;
    return query;
  }

  @override
  AiDailyQuota? get latestQuota => _latestQuota;

  AiTokenUsage _parseUsage(Map<dynamic, dynamic> raw) => AiTokenUsage(
    inputTokens: (raw['input_tokens'] as num?)?.toInt() ?? 0,
    outputTokens: (raw['output_tokens'] as num?)?.toInt() ?? 0,
    isExact: true,
    cachedInputTokens: (raw['cached_input_tokens'] as num?)?.toInt(),
    costKrw: (raw['estimated_cost_krw'] as num?)?.toDouble(),
    model: raw['model']?.toString(),
    sharedCacheHit: raw['cache_hit'] == true,
  );

  AiDailyQuota? _parseQuota(Object? raw) {
    if (raw is! Map) return null;
    final limit = (raw['daily_limit'] as num?)?.toInt();
    final used = (raw['daily_used'] as num?)?.toInt();
    final remaining = (raw['daily_remaining'] as num?)?.toInt();
    if (limit == null || used == null || remaining == null || limit <= 0) {
      return null;
    }
    return AiDailyQuota(
      dailyLimit: limit,
      dailyUsed: used,
      dailyRemaining: remaining,
    );
  }

  @override
  Future<AiDailyQuota?> fetchDailyQuota() async {
    try {
      final installId = await _resolveInstallId();
      final resp = await _httpClient
          .get(
            Uri.parse('$_resolvedBaseUrl/api/ai/quota'),
            headers: {'X-Install-Id': installId},
          )
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) return _latestQuota;
      final parsed = _parseQuota(_tryDecodeMap(resp.bodyBytes));
      if (parsed != null) {
        _latestQuota = parsed;
      }
      return _latestQuota;
    } catch (_) {
      return _latestQuota;
    }
  }

  @override
  Future<bool> isAvailable() async {
    final config = await _appConfig.fetch();
    return config?.aiEnabled == true;
  }

  @override
  Future<void> initialize({
    AiThoughtStepCallback? onStep,
    AiInfoCardCallback? onCard,
    AiSuggestionsCallback? onSuggestions,
    AiClarificationCallback? onClarification,
  }) async {
    if (onStep != null) _onStep = onStep;
    if (onCard != null) _onCard = onCard;
    if (onClarification != null) _onClarification = onClarification;
  }

  Future<String> _resolveInstallId() async {
    if (_cachedInstallId != null) return _cachedInstallId!;
    if (_installIdProvider != null) {
      return _cachedInstallId = await _installIdProvider();
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getString(_installIdPrefKey);
      if (existing != null && existing.trim().isNotEmpty) {
        return _cachedInstallId = existing;
      }
      final generated = _generateRandomUuid();
      await prefs.setString(_installIdPrefKey, generated);
      return _cachedInstallId = generated;
    } catch (_) {
      return _cachedInstallId = _generateRandomUuid();
    }
  }

  String _generateRandomUuid() {
    final rng = Random.secure();
    final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex(int b) => b.toRadixString(16).padLeft(2, '0');
    final h = bytes.map(hex).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  @override
  Stream<String> generateStream(String prompt) async* {
    _cancelled = false;
    _lastTurnUsage = null;
    _correctedText = null;
    _nearbyCityBusQuery = null;
    _taxiPartyQuery = null;

    final installId = await _resolveInstallId();
    final campus = (_campusProvider ?? () => resolveAiCampus(null))();

    final trimmedHistory = _history.length > 6
        ? _history.sublist(_history.length - 6)
        : _history;
    final trimmedContext = _recentContext == null
        ? null
        : (_recentContext!.length > 320
              ? _recentContext!.substring(0, 320)
              : _recentContext!);
    final body = <String, dynamic>{
      'message': prompt.length > 300 ? prompt.substring(0, 300) : prompt,
      'history': trimmedHistory
          .map(
            (h) => {
              'role': h.role,
              'text': h.text.length > 300 ? h.text.substring(0, 300) : h.text,
            },
          )
          .toList(),
      'campus': campus == '천안' ? '천안' : '아산',
      if (trimmedContext != null && trimmedContext.isNotEmpty)
        'recent_context': trimmedContext,
      'install_id': installId,
      'include_debug': kDebugMode,
    };
    final encodedBody = jsonEncode(body);

    Future<String?> resolveAppCheckToken({required bool forceRefresh}) async {
      if (_appCheckTokenProvider != null) {
        return _appCheckTokenProvider();
      }
      return AppCheckService.getToken(forceRefresh: forceRefresh);
    }

    Future<http.StreamedResponse> sendStreamRequest({
      required bool forceRefreshToken,
    }) async {
      final appCheckToken = await resolveAppCheckToken(
        forceRefresh: forceRefreshToken,
      );
      final headers = <String, String>{
        'Content-Type': 'application/json',
        'X-Install-Id': installId,
        'Accept': 'text/event-stream',
        // 앱이 이어받을 수 있는 질문의 버전 표시(2: 현재 위치 시내버스·택시팟).
        // 위치나 권한, 로그인 상태는 담지 않는다.
        'X-AI-Local-Lookup': '2',
        if (appCheckToken != null && appCheckToken.trim().isNotEmpty)
          'X-Firebase-AppCheck': appCheckToken.trim(),
      };
      final request = http.Request(
        'POST',
        Uri.parse('$_resolvedBaseUrl/api/ai/chat/stream'),
      )
        ..headers.addAll(headers)
        ..body = encodedBody;
      try {
        return await _httpClient
            .send(request)
            .timeout(const Duration(seconds: 25));
      } catch (error) {
        throw const ServerAiException(
          statusCode: 0,
          code: 'network_error',
          message: '서버에 연결하지 못했어요. 네트워크 상태를 확인해 주세요.',
          shouldFallbackOnDevice: true,
        );
      }
    }

    var streamedResp = await sendStreamRequest(forceRefreshToken: false);

    if (_cancelled) return;

    if (streamedResp.statusCode == 401 && _appCheckTokenProvider == null) {
      final errBytes = await streamedResp.stream.toBytes();
      final decoded = _tryDecodeMap(errBytes);
      final detail = decoded?['detail'];
      final code = detail is Map ? detail['code']?.toString() : null;
      if (code == 'app_check_required') {
        // 캐시된 App Check 토큰이 방금 만료된 경우 강제 갱신 후 1회 재시도한다.
        streamedResp = await sendStreamRequest(forceRefreshToken: true);
        if (_cancelled) return;
      } else {
        final message =
            (detail is Map ? detail['message']?.toString() : null) ??
            (detail is String ? detail : 'AI 응답을 가져오지 못했어요.');
        final fallbackHint = detail is Map
            ? detail['fallback_hint']?.toString()
            : null;
        throw ServerAiException(
          statusCode: 401,
          code: code ?? 'http_401',
          message: message,
          shouldFallbackOnDevice: fallbackHint == 'on_device',
        );
      }
    }

    if (streamedResp.statusCode != 200) {
      final errBytes = await streamedResp.stream.toBytes();
      final decoded = _tryDecodeMap(errBytes);
      final detail = decoded?['detail'];
      final detailMap = detail is Map ? detail : null;
      final code =
          detailMap?['code']?.toString() ?? 'http_${streamedResp.statusCode}';
      final message =
          detailMap?['message']?.toString() ??
          (detail is String ? detail : 'AI 응답을 가져오지 못했어요.');
      final fallbackHint = detailMap?['fallback_hint']?.toString();
      if (code == 'daily_limit_exceeded' && _latestQuota != null) {
        _latestQuota = AiDailyQuota(
          dailyLimit: _latestQuota!.dailyLimit,
          dailyUsed: _latestQuota!.dailyLimit,
          dailyRemaining: 0,
        );
      }
      throw ServerAiException(
        statusCode: streamedResp.statusCode,
        code: code,
        message: message,
        shouldFallbackOnDevice:
            fallbackHint == 'on_device' || streamedResp.statusCode >= 500,
      );
    }

    final contentType =
        streamedResp.headers['content-type']?.toLowerCase() ?? '';
    if (!contentType.contains('text/event-stream')) {
      final bytes = await streamedResp.stream.toBytes();
      final decoded = _tryDecodeMap(bytes);
      if (decoded == null) {
        throw const ServerAiException(
          statusCode: 502,
          code: 'invalid_response',
          message: '서버 응답 형식을 읽지 못했어요.',
          shouldFallbackOnDevice: true,
        );
      }
      final text = _applyNonStreamResponse(decoded);
      if (text.isNotEmpty) yield text;
      return;
    }

    String? currentEvent;
    final dataLines = <String>[];
    var yieldedAnyText = false;

    String? handleSseBlock() {
      if (dataLines.isEmpty) {
        currentEvent = null;
        return null;
      }
      final eventName = (currentEvent ?? 'message').trim();
      final rawData = dataLines.join('\n').trim();
      currentEvent = null;
      dataLines.clear();
      if (rawData.isEmpty) return null;

      Map<String, dynamic>? payload;
      try {
        final parsed = jsonDecode(rawData);
        if (parsed is Map<String, dynamic>) {
          payload = parsed;
        }
      } catch (_) {
        return null;
      }
      if (payload == null) return null;

      switch (eventName) {
        case 'step':
          _emitStepMap(payload);
          return null;
        case 'card':
          final card = parseServerAiInfoCard(payload);
          if (card != null) _onCard?.call(card);
          return null;
        case 'clarification':
          final clarification = _parseClarification(payload);
          if (clarification != null) _onClarification?.call(clarification);
          return null;
        case 'local_lookup':
          _nearbyCityBusQuery ??= AiNearbyCityBusQuery.fromServer(payload);
          _taxiPartyQuery ??= AiTaxiPartyQuery.fromServer(payload);
          return null;
        case 'delta':
          final delta = payload['text']?.toString() ?? '';
          if (delta.isNotEmpty) {
            yieldedAnyText = true;
            return delta;
          }
          return null;
        case 'done':
          final finalText = payload['text']?.toString().trim() ?? '';
          if (payload['corrected'] == true && finalText.isNotEmpty) {
            _correctedText = finalText;
          }
          final rawUsage = payload['usage'];
          if (rawUsage is Map) {
            _lastTurnUsage = _parseUsage(rawUsage);
          }
          final parsedQuota = _parseQuota(payload['quota']);
          if (parsedQuota != null) {
            _latestQuota = parsedQuota;
          }
          return null;
        case 'error':
          final statusCode = (payload['status_code'] as num?)?.toInt() ?? 502;
          final code = payload['code']?.toString() ?? 'ai_upstream_error';
          final message =
              payload['message']?.toString() ?? 'AI 응답을 가져오지 못했어요.';
          final fallbackHint = payload['fallback_hint']?.toString();
          throw ServerAiException(
            statusCode: statusCode,
            code: code,
            message: message,
            shouldFallbackOnDevice:
                !yieldedAnyText &&
                (fallbackHint == 'on_device' || statusCode >= 500),
          );
        default:
          return null;
      }
    }

    await for (final line
        in utf8.decoder
            .bind(streamedResp.stream)
            .transform(const LineSplitter())) {
      if (_cancelled) return;
      if (line.isEmpty) {
        final chunk = handleSseBlock();
        if (chunk != null) yield chunk;
        continue;
      }
      if (line.startsWith(':')) continue;
      if (line.startsWith('event:')) {
        currentEvent = line.substring(6).trim();
      } else if (line.startsWith('data:')) {
        dataLines.add(line.substring(5).trimLeft());
      }
    }

    if (!_cancelled && dataLines.isNotEmpty) {
      final chunk = handleSseBlock();
      if (chunk != null) yield chunk;
    }
  }

  void _emitStepMap(Map<String, dynamic> rawStep) {
    final id = rawStep['id']?.toString() ?? 'server_step';
    final label = rawStep['label']?.toString() ?? '';
    if (label.isEmpty) return;
    final elapsedMs = (rawStep['elapsed_ms'] as num?)?.toInt();
    final rawStatus = rawStep['status']?.toString();
    final status = switch (rawStatus) {
      'running' => AiThoughtStatus.running,
      'failed' => AiThoughtStatus.failed,
      _ => AiThoughtStatus.done,
    };
    final rawStepUsage = rawStep['usage'];
    final stepUsage = rawStepUsage is Map ? _parseUsage(rawStepUsage) : null;
    _onStep?.call(
      AiThoughtStep(
        id: id,
        label: label,
        status: status,
        detail: rawStep['detail']?.toString(),
        elapsed: elapsedMs == null ? null : Duration(milliseconds: elapsedMs),
        isTool: rawStep['is_tool'] == true,
        debugInput: rawStep['debug_input']?.toString(),
        debugOutput: rawStep['debug_output']?.toString(),
        tokenUsage: stepUsage ?? (id == 'compose_answer' ? _lastTurnUsage : null),
      ),
    );
  }

  String _applyNonStreamResponse(Map<String, dynamic> decoded) {
    final rawUsage = decoded['usage'];
    if (rawUsage is Map) {
      _lastTurnUsage = _parseUsage(rawUsage);
    }

    final parsedQuota = _parseQuota(decoded['quota']);
    if (parsedQuota != null) {
      _latestQuota = parsedQuota;
    }

    final rawSteps = (decoded['steps'] as List?) ?? const [];
    for (final rawStep in rawSteps.whereType<Map>()) {
      _emitStepMap(Map<String, dynamic>.from(rawStep));
    }

    final rawCards = (decoded['cards'] as List?) ?? const [];
    for (final rawCard in rawCards.whereType<Map>()) {
      final parsed = parseServerAiInfoCard(Map<String, dynamic>.from(rawCard));
      if (parsed != null) {
        _onCard?.call(parsed);
      }
    }

    final clarification = _parseClarification(decoded['clarification']);
    if (clarification != null) {
      _onClarification?.call(clarification);
    }

    return decoded['text']?.toString() ?? '';
  }

  Map<String, dynamic>? _tryDecodeMap(List<int> bytes) {
    try {
      final raw = jsonDecode(utf8.decode(bytes));
      return raw is Map<String, dynamic> ? raw : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> stopGeneration() async {
    _cancelled = true;
  }

  @override
  Future<void> reset() async {
    _history = const [];
    _recentContext = null;
    _lastTurnUsage = null;
    _correctedText = null;
  }

  @override
  Future<void> dispose() async {
    _cancelled = true;
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }
}

/// 서버 AI(`POST /api/ai/chat`)를 우선 사용하고,
/// 서버 비활성·예산 초과·오프라인 시 지원 기기에서는 온디바이스 3B로 자동 폴백하는 하이브리드 클라이언트.
class HybridHsroAiClient extends HsroAiClient {
  HybridHsroAiClient({
    ServerHsroAiClient? serverClient,
    HsroAiClient? onDeviceClient,
  }) : _server = serverClient ?? ServerHsroAiClient(),
       _onDevice = onDeviceClient ?? BuiltInHsroAiClient();

  final ServerHsroAiClient _server;
  final HsroAiClient _onDevice;

  bool _serverReachable = false;
  bool _onDeviceAvailable = false;
  AiEngine _preferredEngine = AiEngine.cloud;
  bool _usingServerForTurn = false;
  AiThoughtStepCallback? _onStep;
  AiInfoCardCallback? _onCard;
  AiSuggestionsCallback? _onSuggestions;
  AiClarificationCallback? _onClarification;

  /// 서버로 보낼지 여부. 온디바이스를 고른 사용자의 질문은 서버로 보내지 않는다.
  bool get _serverAvailable =>
      _serverReachable &&
      !(_preferredEngine == AiEngine.onDevice && _onDeviceAvailable);

  @override
  bool get supportsEngineChoice => true;

  @override
  bool get isCloudAvailable => _serverReachable;

  @override
  void setPreferredEngine(AiEngine engine) => _preferredEngine = engine;

  @override
  bool get isServerBacked => _serverAvailable;

  @override
  bool get supportsOnDeviceFallback => _onDeviceAvailable;

  @override
  String get engineSubtitle =>
      _serverAvailable ? _server.engineSubtitle : _onDevice.engineSubtitle;

  @override
  String get systemInstructions =>
      _serverAvailable ? '' : _onDevice.systemInstructions;

  @override
  String get activeSystemInstructions =>
      _serverAvailable ? '' : _onDevice.activeSystemInstructions;

  @override
  String get toolsSchemaSummary =>
      _serverAvailable ? '' : _onDevice.toolsSchemaSummary;

  @override
  String formatTurnPrompt(String userMessage) => _serverAvailable
      ? _server.formatTurnPrompt(userMessage)
      : _onDevice.formatTurnPrompt(userMessage);

  @override
  void syncConversationHistory(
    List<({String role, String text})> history, {
    String? recentContext,
  }) {
    _server.syncConversationHistory(history, recentContext: recentContext);
  }

  @override
  AiTokenUsage? consumeLastTurnUsage() =>
      _usingServerForTurn ? _server.consumeLastTurnUsage() : null;

  @override
  String? consumeCorrectedText() =>
      _usingServerForTurn ? _server.consumeCorrectedText() : null;

  @override
  AiNearbyCityBusQuery? consumeNearbyCityBusQuery() =>
      _usingServerForTurn ? _server.consumeNearbyCityBusQuery() : null;

  @override
  AiTaxiPartyQuery? consumeTaxiPartyQuery() =>
      _usingServerForTurn ? _server.consumeTaxiPartyQuery() : null;

  @override
  AiDailyQuota? get latestQuota =>
      _serverAvailable ? _server.latestQuota : null;

  @override
  Future<AiDailyQuota?> fetchDailyQuota() async {
    if (!_serverAvailable) return null;
    return _server.fetchDailyQuota();
  }

  @override
  Future<({int count, bool isExact})> countTokens(String text) =>
      _usingServerForTurn
          ? _server.countTokens(text)
          : _onDevice.countTokens(text);

  @override
  Future<int?> getTokenLimit() =>
      _usingServerForTurn ? _server.getTokenLimit() : _onDevice.getTokenLimit();

  @override
  Future<bool> isAvailable() async {
    final results = await Future.wait<bool>([
      _server.isAvailable().catchError((_) => false),
      _onDevice.isAvailable().catchError((_) => false),
    ]);
    _serverReachable = results[0];
    _onDeviceAvailable = results[1];
    return _serverReachable || _onDeviceAvailable;
  }

  @override
  Future<void> initialize({
    AiThoughtStepCallback? onStep,
    AiInfoCardCallback? onCard,
    AiSuggestionsCallback? onSuggestions,
    AiClarificationCallback? onClarification,
  }) async {
    if (onStep != null) _onStep = onStep;
    if (onCard != null) _onCard = onCard;
    if (onSuggestions != null) _onSuggestions = onSuggestions;
    if (onClarification != null) _onClarification = onClarification;

    await _server.initialize(
      onStep: _onStep,
      onCard: _onCard,
      onSuggestions: _onSuggestions,
      onClarification: _onClarification,
    );
    if (!_serverAvailable && _onDeviceAvailable) {
      await _onDevice.initialize(
        onStep: _onStep,
        onCard: _onCard,
        onSuggestions: _onSuggestions,
        onClarification: _onClarification,
      );
    }
  }

  @override
  Stream<String> generateStream(String prompt) async* {
    if (_serverAvailable) {
      _usingServerForTurn = true;
      try {
        await for (final chunk in _server.generateStream(prompt)) {
          yield chunk;
        }
        return;
      } on ServerAiException catch (exc) {
        if (!exc.shouldFallbackOnDevice || !_onDeviceAvailable) {
          rethrow;
        }
        // 월간 예산 초과·레이트 리밋·일시 오류 시 온디바이스 3B로 자동 폴백
        _usingServerForTurn = false;
        _onStep?.call(
          AiThoughtStep(
            id: 'server_fallback',
            label: '기기 내 AI로 전환',
            detail: exc.message,
            status: AiThoughtStatus.done,
          ),
        );
        await _onDevice.initialize(
          onStep: _onStep,
          onCard: _onCard,
          onSuggestions: _onSuggestions,
          onClarification: _onClarification,
        );
        final localPrompt = _onDevice.formatTurnPrompt(prompt);
        yield* _onDevice.generateStream(localPrompt);
        return;
      }
    }

    _usingServerForTurn = false;
    await _onDevice.initialize(
      onStep: _onStep,
      onCard: _onCard,
      onSuggestions: _onSuggestions,
      onClarification: _onClarification,
    );
    yield* _onDevice.generateStream(prompt);
  }

  @override
  Future<void> stopGeneration() async {
    await Future.wait([
      _server.stopGeneration(),
      if (_onDeviceAvailable) _onDevice.stopGeneration(),
    ]);
  }

  @override
  Future<bool> compact(String summary) async {
    if (_serverAvailable) return false;
    return _onDevice.compact(summary);
  }

  @override
  Future<void> reset() async {
    await _server.reset();
    if (_onDeviceAvailable) {
      await _onDevice.reset();
    }
  }

  @override
  Future<void> dispose() async {
    await _server.dispose();
    if (_onDeviceAvailable) {
      await _onDevice.dispose();
    }
  }
}
