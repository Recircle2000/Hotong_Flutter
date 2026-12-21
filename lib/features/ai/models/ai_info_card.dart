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
  });

  final String origin;
  final String destination;
  final String dateLabel;
  final String scheduleType;
  final int totalCount;
  final List<AiShuttleJourneyItem> journeys;
  final String? lastDeparture;
  final String? afterTime;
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
  });

  final String campus;
  final String dateLabel;
  final String scheduleType;
  final int totalCount;
  final List<AiShuttleDepartureItem> departures;
  final String? lastDeparture;
  final String? afterTime;
}

class AiCityBusItem {
  const AiCityBusItem({
    required this.routeName,
    required this.destination,
    required this.departureTime,
    this.minutesLeft,
    this.isLastBus = false,
  });

  final String routeName;
  final String destination;
  final String departureTime;
  final int? minutesLeft;
  final bool isLastBus;
}

class AiCityBusCard extends AiInfoCard {
  const AiCityBusCard({
    required this.campus,
    required this.departureOrigin,
    required this.departures,
    this.destinationFilter,
    this.lastDeparture,
    this.realtimeCount = 0,
  });

  final String campus;
  final String departureOrigin;
  final List<AiCityBusItem> departures;
  final String? destinationFilter;
  final String? lastDeparture;
  final int realtimeCount;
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
