import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:hsro/core/network/authenticated_api_client.dart';
import 'package:hsro/core/services/auth_service.dart';
import 'package:hsro/core/utils/bus_times_loader.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/ai_location_context.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/city_bus_live_service.dart';
import 'package:hsro/features/ai/tools/city_bus_nearby.dart';
import 'package:hsro/features/ai/tools/pre_clarification.dart';
import 'package:hsro/features/ai/tools/shuttle_tool.dart';
import 'package:hsro/features/ai/tools/taxi_party_lookup.dart';
import 'package:hsro/features/ai/tools/tool_fallback_runner.dart';
import 'package:hsro/features/notice/repository/notice_repository.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:hsro/features/subway/repository/subway_repository.dart';
import 'package:hsro/features/taxi/repository/taxi_repository.dart';
import 'package:hsro/features/weather/repository/weather_repository.dart';
import 'package:intl/intl.dart';

/// AI를 거치지 않고 앱이 직접 조회하는 정보. 현재 위치와 로그인 계정은 여기서만 쓴다.
/// 화면 상태는 다루지 않고 조회 결과만 돌려준다.
class AiLocalLookupService {
  AiLocalLookupService({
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
  }) : _shuttleRepository = shuttleRepository ?? ShuttleRepository(),
       _subwayRepository = subwayRepository,
       _weatherRepository = weatherRepository,
       _noticeRepository = noticeRepository,
       _taxiRepository = taxiRepository,
       _busTimesLoader = busTimesLoader ?? BusTimesLoader.loadBusTimes,
       _cityBusLiveFetcher = cityBusLiveFetcher ?? defaultCityBusLiveFetcher,
       _cityBusStopsLoader = cityBusStopsLoader ?? defaultCityBusStopsLoader,
       now = nowProvider ?? DateTime.now,
       _positionProvider = positionProvider ?? defaultAiPositionProvider,
       precisePosition = positionProvider ?? preciseAiPositionProvider;

  final ShuttleRepository _shuttleRepository;
  final SubwayRepository? _subwayRepository;
  final WeatherRepository? _weatherRepository;
  final NoticeRepository? _noticeRepository;
  TaxiRepository? _taxiRepository;
  final Future<Map<String, dynamic>> Function() _busTimesLoader;
  final CityBusLiveFetcher _cityBusLiveFetcher;
  final CityBusStopsLoader _cityBusStopsLoader;
  final AiPositionProvider _positionProvider;

  final DateTime Function() now;

  /// 시내버스 정류장 하나를 고를 때 쓰는 새로 측정한 위치.
  final AiPositionProvider precisePosition;

  List<ShuttleStation>? _stationsCache;

  Future<List<ShuttleStation>> _loadStations() async =>
      _stationsCache ??= await _shuttleRepository.fetchStations();

  /// 현재 위치에서 가장 가까운 정류장·캠퍼스. 위치를 모르거나 근처에 없으면 null.
  Future<AiNearbyPlace?> findNearbyPlace() async {
    final position = await _positionProvider();
    if (position == null) return null;
    try {
      await _loadStations();
    } catch (_) {
      // 정류장 목록 로드 실패 시 주요 거점 좌표로 판별한다.
    }
    return resolveNearbyAiPlace(
      latitude: position.latitude,
      longitude: position.longitude,
      stations: _stationsCache,
    );
  }

  /// 모호한 단독 질문("셔틀 시간표좀", "지하철 시간표좀" 등)에 되물을 말. 되물을 필요가 없으면 null.
  Future<({AiClarification clarification, AiThoughtStep step})?>
  buildPreClarification(
    String text, {
    AiNearbyPlace? nearbyPlace,
    required ({bool shuttle, bool cityBus, bool subway}) skip,
  }) => tryBuildPreClarification(
    text,
    shuttleRepository: _shuttleRepository,
    cachedStations: _stationsCache,
    onStationsLoaded: (stations) => _stationsCache = stations,
    nowProvider: now,
    nearbyPlace: nearbyPlace,
    skipShuttle: skip.shuttle,
    skipCityBus: skip.cityBus,
    skipSubway: skip.subway,
  );

  /// 기기 내 AI가 쓰는 조회 도구를 AI 없이 바로 실행한다.
  Future<({String text, bool succeeded})> runTools({
    required String userMessage,
    required List<AiToolDomain> domains,
    Map<String, dynamic> knownArgs = const {},
    AiThoughtStepCallback? onStep,
    AiInfoCardCallback? onCard,
    AiSuggestionsCallback? onSuggestions,
    AiClarificationCallback? onClarification,
  }) => executeDirectToolFallback(
    userMessage: userMessage,
    domains: domains,
    knownArgs: knownArgs,
    shuttleRepository: _shuttleRepository,
    subwayRepository: _subwayRepository,
    weatherRepository: _weatherRepository,
    noticeRepository: _noticeRepository,
    busTimesLoader: _busTimesLoader,
    cityBusLiveFetcher: _cityBusLiveFetcher,
    cityBusStopsLoader: _cityBusStopsLoader,
    nowProvider: now,
    onStep: onStep,
    onCard: onCard,
    onSuggestions: onSuggestions,
    onClarification: onClarification,
  );

  /// [position]에서 가까운 정류장의 시내버스. 정류장이 없거나 조회에 실패하면 null.
  Future<({AiCityBusCard card, String text})?> findNearbyCityBus(
    ({double latitude, double longitude}) position,
    AiNearbyCityBusQuery query,
  ) async {
    try {
      return await lookupNearbyCityBus(
        position: position,
        query: query,
        loadBusTimes: _busTimesLoader,
        fetchLiveBuses: _cityBusLiveFetcher,
        loadBusStops: _cityBusStopsLoader,
        now: now(),
      );
    } catch (error) {
      debugPrint('현재 위치 시내버스 조회 실패: $error');
      return null;
    }
  }

  /// 로그인된 계정으로 택시팟을 찾는다. 로그인이 필요하면 로그인 카드를 돌려준다.
  Future<({AiTaxiPartyCard? card, String text, bool failed})> findTaxiParties(
    AiTaxiPartyQuery query,
  ) async {
    try {
      final result = await lookupTaxiParties(
        repository: _taxiRepository ??= _createTaxiRepository(),
        query: query,
        now: now(),
      );
      return (card: result.card, text: result.text, failed: false);
    } on AuthenticationRequiredException {
      return (
        card: const AiTaxiPartyCard.login(),
        text: '택시팟은 학교 이메일로 로그인해야 볼 수 있어요. 로그인한 뒤 다시 물어봐 주세요.',
        failed: false,
      );
    } on TaxiApiException catch (error) {
      return (card: null, text: error.message, failed: true);
    } catch (error) {
      debugPrint('택시팟 조회 실패: $error');
      return (
        card: null,
        text: '택시팟을 불러오지 못했어요. 잠시 후 다시 시도해 주세요.',
        failed: true,
      );
    }
  }

  TaxiRepository _createTaxiRepository() {
    if (!Get.isRegistered<AuthService>()) {
      throw AuthenticationRequiredException();
    }
    return TaxiRepository(
      client: AuthenticatedApiClient(authService: Get.find<AuthService>()),
    );
  }

  /// 택시팟과 같은 구간의 셔틀. 운행이 없거나 조회에 실패하면 null.
  Future<AiShuttleJourneyCard?> findShuttleForTaxi(
    AiTaxiPartyQuery query,
  ) async {
    try {
      final today = now();
      final result = await queryShuttleJourney(
        shuttleRepo: _shuttleRepository,
        rawStations: await _loadStations(),
        originInput: query.departure!,
        destInput: query.destination!,
        dateStr: query.date ?? _formatDate(today),
        now: today,
        afterStr: query.time ?? query.afterTime,
      );
      final card = result.card;
      return card == null || card.journeys.isEmpty ? null : card;
    } catch (_) {
      // 셔틀은 곁들이는 정보라 실패해도 택시팟 답변은 그대로 둔다.
      return null;
    }
  }

  /// [card]의 출발·도착을 바꿔 조회한 카드. 운행이 없으면 빈 카드를 돌려준다.
  Future<AiShuttleJourneyCard> findReversedShuttle(
    AiShuttleJourneyCard card,
  ) async {
    final stations = await _loadStations();
    final today = now();
    // 오늘이 아니라 카드에 적힌 날짜의 반대 방향을 조회한다.
    final targetDay = parseAiDateLabel(card.dateLabel, today) ?? today;
    final result = await queryShuttleJourney(
      shuttleRepo: _shuttleRepository,
      rawStations: stations,
      originInput: card.destination,
      destInput: card.origin,
      dateStr: _formatDate(targetDay),
      now: today,
      afterStr: card.afterTime,
    );
    return result.card ??
        AiShuttleJourneyCard(
          origin: card.destination,
          destination: card.origin,
          dateLabel: card.dateLabel,
          scheduleType: card.scheduleType,
          totalCount: 0,
          journeys: const [],
          afterTime: card.afterTime,
        );
  }

  static String _formatDate(DateTime date) =>
      DateFormat('yyyy-MM-dd').format(date);
}
