import 'package:flutter_local_ai/flutter_local_ai.dart';
import 'package:hsro/core/utils/bus_times_loader.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/city_bus_live_service.dart';
import 'package:hsro/features/ai/tools/city_bus_tool.dart';
import 'package:hsro/features/ai/tools/shuttle_tool.dart';
import 'package:hsro/features/ai/tools/subway_weather_notice_tools.dart';
import 'package:hsro/features/notice/repository/notice_repository.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:hsro/features/subway/repository/subway_repository.dart';
import 'package:hsro/features/weather/repository/weather_repository.dart';

export 'package:hsro/features/ai/tools/ai_location_context.dart'
    show
        AiDebugLocationOverride,
        AiDebugLocationPreset,
        AiNearbyPlace,
        AiPositionProvider,
        applyNearbyOriginIfNeeded,
        buildLocationAwareQuickPrompts,
        calculateDistanceMeters,
        defaultAiPositionProvider,
        kAiDebugLocationPresets,
        kAiNearbyPlaceMaxMeters,
        preciseAiPositionProvider,
        resolveNearbyAiPlace;
export 'package:hsro/features/ai/tools/ai_tool_common.dart'
    show
        AiClarificationCallback,
        AiInfoCardCallback,
        AiSuggestionsCallback,
        AiThoughtStepCallback,
        buildLogicalShuttleStations,
        logicalShuttleStationName,
        normalizeSubwayStationName;
export 'package:hsro/features/ai/tools/city_bus_nearby.dart'
    show AiNearbyCityBusQuery, lookupNearbyCityBus;
export 'package:hsro/features/ai/tools/pre_clarification.dart'
    show
        buildDefaultSubwayStationHint,
        buildHsroTurnPrompt,
        buildNearbyOriginOffer,
        tryBuildPreClarification;
export 'package:hsro/features/ai/tools/shuttle_tool.dart'
    show queryShuttleJourney;
export 'package:hsro/features/ai/tools/taxi_party_lookup.dart'
    show AiTaxiPartyQuery, lookupTaxiParties;
export 'package:hsro/features/ai/tools/tool_fallback_runner.dart'
    show
        AiToolDomain,
        detectAiToolDomains,
        executeDirectToolFallback,
        inferCityBusFallbackArgs,
        inferNoticesFallbackArgs,
        inferShuttleFallbackArgs,
        inferSubwayFallbackArgs,
        inferWeatherFallbackArgs;

/// 호통 온디바이스 AI 핵심 도구 5종을 조립한다.
/// 온디바이스 3B 모델의 Tool Calling 정확도를 높이기 위해 스키마를 5개로 유지한다.
/// 택시팟 찾기는 서버 AI가 조건만 읽어 앱에 넘기므로([lookupTaxiParties]) 여기에 없다.
List<LocalAiTool> buildHsroAiTools({
  ShuttleRepository? shuttleRepository,
  SubwayRepository? subwayRepository,
  WeatherRepository? weatherRepository,
  NoticeRepository? noticeRepository,
  Future<Map<String, dynamic>> Function()? busTimesLoader,
  CityBusLiveFetcher? cityBusLiveFetcher,
  CityBusStopsLoader? cityBusStopsLoader,
  DateTime Function()? nowProvider,
  AiThoughtStepCallback? onStep,
  AiInfoCardCallback? onCard,
  AiSuggestionsCallback? onSuggestions,
  AiClarificationCallback? onClarification,
  String? Function()? currentUserMessageProvider,
}) {
  final shuttleRepo = shuttleRepository ?? ShuttleRepository();
  final subwayRepo = subwayRepository ?? SubwayRepository();
  final weatherRepo = weatherRepository ?? WeatherRepository();
  final noticeRepo = noticeRepository ?? NoticeRepository();
  final loadBusTimes = busTimesLoader ?? BusTimesLoader.loadBusTimes;
  final fetchLiveBuses = cityBusLiveFetcher ?? defaultCityBusLiveFetcher;
  final loadBusStops = cityBusStopsLoader ?? defaultCityBusStopsLoader;
  final nowFn = nowProvider ?? DateTime.now;
  final runTraced = createAiToolTracer(onStep);

  return [
    buildShuttleTool(
      shuttleRepo: shuttleRepo,
      nowFn: nowFn,
      runTraced: runTraced,
      onCard: onCard,
      onSuggestions: onSuggestions,
      onClarification: onClarification,
      currentUserMessageProvider: currentUserMessageProvider,
    ),
    buildCityBusTool(
      loadBusTimes: loadBusTimes,
      fetchLiveBuses: fetchLiveBuses,
      loadBusStops: loadBusStops,
      nowFn: nowFn,
      runTraced: runTraced,
      onCard: onCard,
      currentUserMessageProvider: currentUserMessageProvider,
    ),
    buildSubwayTool(
      subwayRepo: subwayRepo,
      nowFn: nowFn,
      runTraced: runTraced,
      onCard: onCard,
      onSuggestions: onSuggestions,
    ),
    buildWeatherTool(
      weatherRepo: weatherRepo,
      nowFn: nowFn,
      runTraced: runTraced,
      onCard: onCard,
      currentUserMessageProvider: currentUserMessageProvider,
    ),
    buildNoticesTool(
      noticeRepo: noticeRepo,
      runTraced: runTraced,
      onCard: onCard,
    ),
  ];
}
