import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/notice/models/notice_model.dart';
import 'package:hsro/features/weather/models/weather_models.dart';

/// 도구 실행 결과에서 직접 생성되어 AI 답변 아래에 렌더링되는 구조화 정보 카드.
sealed class AiInfoCard {
  const AiInfoCard();
}

class AiShuttleJourneyItem {
  const AiShuttleJourneyItem({
    required this.departureTime,
    required this.arrivalTime,
    required this.routeName,
    required this.durationMinutes,
    this.minutesLeft,
  });

  final String departureTime;
  final String arrivalTime;
  final String routeName;
  final int durationMinutes;
  final int? minutesLeft;
}

class AiShuttleJourneyCard extends AiInfoCard {
  const AiShuttleJourneyCard({
    required this.origin,
    required this.destination,
    required this.dateLabel,
    required this.scheduleType,
    required this.totalCount,
    required this.journeys,
    this.lastDeparture,
    this.afterTime,
    this.arriveBy,
    this.intent = ShuttleQueryIntent.next,
    this.matchingCount,
  });

  final String origin;
  final String destination;
  final String dateLabel;
  final String scheduleType;
  final int totalCount;
  final List<AiShuttleJourneyItem> journeys;
  final String? lastDeparture;
  final String? afterTime;
  final String? arriveBy;
  final ShuttleQueryIntent intent;
  final int? matchingCount;
}

class AiShuttleDepartureItem {
  const AiShuttleDepartureItem({
    required this.departureTime,
    required this.routeName,
    this.minutesLeft,
    this.isLastBus = false,
  });

  final String departureTime;
  final String routeName;
  final int? minutesLeft;
  final bool isLastBus;
}

class AiShuttleDeparturesCard extends AiInfoCard {
  const AiShuttleDeparturesCard({
    required this.campus,
    required this.dateLabel,
    required this.scheduleType,
    required this.totalCount,
    required this.departures,
    this.lastDeparture,
    this.afterTime,
    this.intent = ShuttleQueryIntent.next,
    this.matchingCount,
  });

  final String campus;
  final String dateLabel;
  final String scheduleType;
  final int totalCount;
  final List<AiShuttleDepartureItem> departures;
  final String? lastDeparture;
  final String? afterTime;
  final ShuttleQueryIntent intent;
  final int? matchingCount;
}

class AiCityBusItem {
  const AiCityBusItem({
    required this.routeName,
    required this.destination,
    required this.departureTime,
    this.origin,
    this.minutesLeft,
    this.isLastBus = false,
    this.isTerminusDeparture = true,
  });

  final String routeName;
  final String destination;
  final String departureTime;

  /// 시간표의 실제 기점 출발지 (예: "천안아산역", "탕정면사무소 지중해마을").
  final String? origin;
  final int? minutesLeft;
  final bool isLastBus;

  /// false면 사용자가 묻는 정류장이 기점이 아니라 경유지라, 출발 시각이 기점 기준임을 뜻한다.
  final bool isTerminusDeparture;
}

class AiCityBusLiveItem {
  const AiCityBusLiveItem({
    required this.routeName,
    required this.currentStation,
    required this.statusLabel,
    required this.destination,
    this.targetStopName,
    this.stopsUntilTarget,
  });

  final String routeName;
  final String currentStation;
  final String statusLabel;
  final String destination;
  final String? targetStopName;
  final int? stopsUntilTarget;
}

class AiCityBusCard extends AiInfoCard {
  const AiCityBusCard({
    required this.campus,
    required this.departureOrigin,
    required this.departures,
    this.destinationFilter,
    this.lastDeparture,
    this.realtimeCount = 0,
    this.livePositions = const [],
    this.isHeadingToCampus = false,
    this.locationMode = false,
    this.referenceStopName,
    this.intent = ShuttleQueryIntent.next,
    this.afterTime,
    this.matchingCount,
    this.routeNote,
  });

  final String campus;
  final String departureOrigin;
  final List<AiCityBusItem> departures;
  final String? destinationFilter;
  final String? lastDeparture;
  final int realtimeCount;
  final List<AiCityBusLiveItem> livePositions;
  final bool isHeadingToCampus;

  /// true면 기점 시간표 대신 실시간 버스 위치 정보를 메인으로 표시한다.
  final bool locationMode;

  /// 실시간 남은 정거장 수를 계산한 기준 정류장명 (예: "종합터미널", "아산역 건너", "호서대(천안)").
  final String? referenceStopName;
  final ShuttleQueryIntent intent;
  final String? afterTime;
  final int? matchingCount;
  final String? routeNote;
}

class AiSubwayTrainItem {
  const AiSubwayTrainItem({
    required this.departureTime,
    required this.destination,
    required this.isExpress,
    this.minutesLeft,
  });

  final String departureTime;
  final String destination;
  final bool isExpress;
  final int? minutesLeft;
}

class AiSubwayCard extends AiInfoCard {
  const AiSubwayCard({
    required this.stationName,
    required this.dayType,
    required this.trainsByDirection,
  });

  final String stationName;
  final String dayType;
  final Map<String, List<AiSubwayTrainItem>> trainsByDirection;
}

class AiWeatherCard extends AiInfoCard {
  const AiWeatherCard({
    required this.campus,
    required this.temperature,
    required this.condition,
    required this.isDay,
    this.minTemp,
    this.maxTemp,
    this.humidity,
    this.windSpeed,
    this.rainProbability,
    this.message,
  });

  final String campus;
  final int? temperature;
  final WeatherCondition condition;
  final bool isDay;
  final int? minTemp;
  final int? maxTemp;
  final int? humidity;
  final double? windSpeed;
  final int? rainProbability;
  final String? message;
}

class AiNoticesCard extends AiInfoCard {
  const AiNoticesCard({
    required this.notices,
    this.keyword,
  });

  final List<Notice> notices;
  final String? keyword;
}
