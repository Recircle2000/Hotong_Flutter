import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/notice/models/emergency_notice_model.dart';
import 'package:hsro/features/notice/models/notice_model.dart';
import 'package:hsro/features/taxi/models/taxi_models.dart';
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
    this.isLastBus = false,
  });

  final String departureTime;
  final String arrivalTime;
  final String routeName;
  final int durationMinutes;
  final int? minutesLeft;
  final bool isLastBus;
}

class AiShuttleJourneyCard extends AiInfoCard {
  const AiShuttleJourneyCard({
    required this.origin,
    required this.destination,
    required this.dateLabel,
    required this.scheduleType,
    required this.totalCount,
    required this.journeys,
    this.previousJourney,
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
  final AiShuttleJourneyItem? previousJourney;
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
    this.previousDeparture,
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
  final AiShuttleDepartureItem? previousDeparture;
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

/// 현재 위치 카드에서 한 방향(캠퍼스행 또는 시내행)의 버스 묶음.
class AiCityBusDirection {
  const AiCityBusDirection({
    required this.title,
    required this.stopName,
    this.livePositions = const [],
    this.departures = const [],
    this.hasMixedDestinations = false,
  });

  /// "아산캠퍼스 방면"처럼 구역 제목으로 쓰는 말.
  final String title;

  /// 이 방향 버스를 타는 가장 가까운 정류장.
  final String stopName;
  final List<AiCityBusLiveItem> livePositions;

  /// 다음 출발. 타는 곳이 기점인 편이 있으면 그 편만 담는다.
  final List<AiCityBusItem> departures;

  /// 종점이 다른 노선이 섞여 있어 줄마다 방면을 따로 표시해야 하는지 여부.
  final bool hasMixedDestinations;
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
    this.directions = const [],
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

  /// 현재 위치에서 가까운 정류장([referenceStopName]) 기준으로 앱이 기기 안에서 만든 카드.
  bool get isFromCurrentLocation => directions.isNotEmpty;

  /// 현재 위치 카드의 방향별 묶음. 다른 카드에서는 비어 있다.
  final List<AiCityBusDirection> directions;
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

class AiSubwayRealtimeItem {
  const AiSubwayRealtimeItem({
    required this.direction,
    required this.trainLine,
    required this.message,
  });

  final String direction;
  final String trainLine;
  final String message;
}

class AiSubwayCard extends AiInfoCard {
  const AiSubwayCard({
    required this.stationName,
    required this.dayType,
    required this.trainsByDirection,
    this.afterTime,
    this.beforeTime,
    this.realtimeArrivals = const [],
  });

  final String stationName;
  final String dayType;
  final Map<String, List<AiSubwayTrainItem>> trainsByDirection;
  final String? afterTime;
  final String? beforeTime;
  final List<AiSubwayRealtimeItem> realtimeArrivals;
}

class AiTrainItem {
  const AiTrainItem({
    required this.departureTime,
    required this.arrivalTime,
    required this.destination,
    required this.kind,
    this.isTourist = false,
    this.minutesLeft,
    this.laterStops = const [],
  });

  final String departureTime;
  final String arrivalTime;
  final String destination;

  /// 용산에 섰다가 서울까지 가는 열차처럼, 물어본 도착역 중 [destination] 다음에 서는 역.
  final List<({String station, String arrivalTime})> laterStops;

  /// KTX, 무궁화호처럼 표에 적는 열차 종류. 관광열차는 열차 이름이다.
  final String kind;
  final bool isTourist;
  final int? minutesLeft;
}

/// KTX·일반열차 시간표. 출발역을 말하지 않으면 천안아산역과 천안역을 함께 보여 준다.
class AiTrainCard extends AiInfoCard {
  const AiTrainCard({
    required this.trainType,
    required this.dateLabel,
    required this.destinations,
    required this.stations,
    this.afterTime,
    this.arriveBy,
    this.intent = ShuttleQueryIntent.next,
    this.shuttleArrival,
    this.transferMinutes,
  });

  /// KTX, 일반열차, 전체 중 하나.
  final String trainType;
  final String dateLabel;
  final List<String> destinations;
  final List<({String station, List<AiTrainItem> trains})> stations;
  final String? afterTime;
  final String? arriveBy;
  final ShuttleQueryIntent intent;

  /// 셔틀에서 갈아타는 질문이면 셔틀이 역에 닿는 시각과 갈아타는 데 둔 여유.
  final String? shuttleArrival;
  final int? transferMinutes;
}

class AiWeatherHourlyItem {
  const AiWeatherHourlyItem({
    required this.time,
    this.temperature,
    this.condition = WeatherCondition.unknown,
    this.isDay = true,
    this.rainProbability,
    this.isTarget = false,
  });

  final String time;
  final int? temperature;
  final WeatherCondition condition;
  final bool isDay;
  final int? rainProbability;
  final bool isTarget;
}

class AiWeatherCard extends AiInfoCard {
  const AiWeatherCard({
    required this.campus,
    this.targetLabel,
    required this.temperature,
    required this.condition,
    required this.isDay,
    this.minTemp,
    this.maxTemp,
    this.humidity,
    this.windSpeed,
    this.rainProbability,
    this.message,
    this.hourlyItems = const [],
  });

  final String campus;

  /// 특정 시각/날짜 예보일 때 상단에 표시하는 기준 라벨 (예: '오늘 16:00 예보', '내일 · 12월 25일(금) 예보').
  final String? targetLabel;
  final int? temperature;
  final WeatherCondition condition;
  final bool isDay;
  final int? minTemp;
  final int? maxTemp;
  final int? humidity;
  final double? windSpeed;
  final int? rainProbability;
  final String? message;
  final List<AiWeatherHourlyItem> hourlyItems;
}

class AiNoticesCard extends AiInfoCard {
  const AiNoticesCard({
    required this.notices,
    this.keyword,
    this.emergencyNotices = const [],
    this.pinnedNoticeIds = const {},
  });

  final List<Notice> notices;
  final String? keyword;
  final List<EmergencyNotice> emergencyNotices;
  final Set<int> pinnedNoticeIds;
}

class AiShuttleStationItem {
  const AiShuttleStationItem({
    required this.id,
    required this.name,
    this.description,
    this.imageUrl,
  });

  final int id;
  final String name;
  final String? description;
  final String? imageUrl;
}

class AiShuttleStationsCard extends AiInfoCard {
  const AiShuttleStationsCard({
    required this.stations,
    this.query,
    this.totalCount,
  });

  final List<AiShuttleStationItem> stations;
  final String? query;
  final int? totalCount;
}

/// 앱이 로그인된 계정으로 직접 조회한 택시팟 카드.
class AiTaxiPartyCard extends AiInfoCard {
  const AiTaxiPartyCard({
    required this.label,
    required this.title,
    required this.parties,
    this.isOtherTime = false,
    this.hasFullRoute = false,
    this.myPartyId,
    this.draft,
  }) : needsLogin = false;

  /// 로그인해야 볼 수 있다고 알리는 카드.
  const AiTaxiPartyCard.login()
    : label = '택시팟',
      title = '학교 이메일 로그인이 필요해요',
      parties = const [],
      isOtherTime = false,
      hasFullRoute = false,
      myPartyId = null,
      draft = null,
      needsLogin = true;

  /// 조회한 날짜와 시간대 (예: 오늘 18:00 전후).
  final String label;
  final String title;
  final List<TaxiPartySummary> parties;

  /// 물어본 시간에는 없어 같은 날 다른 시간의 팟을 담았으면 true.
  final bool isOtherTime;

  /// 출발지와 도착지가 모두 정해져 줄마다 경로를 적지 않아도 되면 true.
  final bool hasFullRoute;

  /// 이미 참여 중인 팟. 있으면 새로 만들 수 없다.
  final String? myPartyId;

  /// 만들기 화면에 미리 채울 조건.
  final TaxiPartyDraft? draft;
  final bool needsLogin;
}

/// 인라인 카드 마커(`[[card:shuttle]]` 등)로 분할된 답변 세그먼트.
sealed class AiInlineSegment {
  const AiInlineSegment();
}

class AiInlineTextSegment extends AiInlineSegment {
  const AiInlineTextSegment(this.text);

  final String text;
}

class AiInlineCardSegment extends AiInlineSegment {
  const AiInlineCardSegment(this.card);

  final AiInfoCard card;
}

final RegExp _aiCardMarkerPattern = RegExp(
  r'\[\[card:([a-z0-9_]+)\]\]',
  caseSensitive: false,
);

/// 스트리밍 도중 끝에 걸린 불완전 마커(`[[`, `[[card`, `[[card:shutt` 등)를 숨기기 위한 정규식.
final RegExp _trailingPartialCardMarkerPattern = RegExp(
  r'\[\[(?:c(?:a(?:r(?:d(?::[a-z0-9_]*)?)?)?)?)?\]?$',
  caseSensitive: false,
);

/// [AiInfoCard]에 대응하는 인라인 마커 슬롯명.
String aiCardSlotName(AiInfoCard card) {
  return switch (card) {
    AiShuttleJourneyCard() || AiShuttleDeparturesCard() => 'shuttle',
    AiShuttleStationsCard() => 'shuttle_stations',
    AiCityBusCard() => 'city_bus',
    AiSubwayCard() => 'subway',
    AiTrainCard() => 'train',
    AiWeatherCard() => 'weather',
    AiNoticesCard() => 'notices',
    AiTaxiPartyCard() => 'taxi_party',
  };
}

/// 같은 타입이라도 목적지·캠퍼스·역이 다른 카드는 공존할 수 있도록 논리 식별 키를 생성한다.
/// 같은 경로를 조건만 바꿔 재조회한 경우에만 기존 카드를 최신 결과로 교체한다.
String aiCardIdentityKey(AiInfoCard card) {
  return switch (card) {
    AiShuttleJourneyCard() =>
      'shuttle_journey:${card.origin}:${card.destination}:${card.dateLabel}',
    AiShuttleDeparturesCard() =>
      'shuttle_departures:${card.campus}:${card.dateLabel}',
    AiCityBusCard() =>
      'city_bus:${card.campus}:${card.destinationFilter ?? ''}:${card.isHeadingToCampus}:${card.referenceStopName ?? ''}',
    AiSubwayCard() => 'subway:${card.stationName}:${card.dayType}',
    AiTrainCard() =>
      'train:${card.stations.map((s) => s.station).join(',')}:${card.destinations.join(',')}:${card.dateLabel}',
    AiWeatherCard() => 'weather:${card.campus}:${card.targetLabel ?? ''}',
    AiNoticesCard() => 'notices:${card.keyword ?? ''}',
    AiShuttleStationsCard() => 'shuttle_stations:${card.query ?? 'all'}',
    AiTaxiPartyCard() => 'taxi_party',
  };
}

/// 텍스트에서 완료된 `[[card:...]]` 슬롯별 등장 횟수를 집계한다.
Map<String, int> countCompletedAiCardSlots(String text) {
  final counts = <String, int>{};
  for (final match in _aiCardMarkerPattern.allMatches(text)) {
    final slot = match.group(1)!.toLowerCase();
    counts[slot] = (counts[slot] ?? 0) + 1;
  }
  return counts;
}

/// 스트리밍 중 본문에 마커가 완성된 만큼만 [cards]를 순서대로 고른다.
List<AiInfoCard> pickAiCardsWithMarker(String text, List<AiInfoCard> cards) {
  final remaining = countCompletedAiCardSlots(text);
  final picked = <AiInfoCard>[];
  for (final card in cards) {
    final slot = aiCardSlotName(card);
    final left = remaining[slot] ?? 0;
    if (left == 0) continue;
    remaining[slot] = left - 1;
    picked.add(card);
  }
  return picked;
}

/// 히스토리 동기화용으로 `[[card:...]]` 마커를 제거한 순수 텍스트를 반환한다.
String stripAiCardMarkers(String text) {
  return text
      .replaceAll(_aiCardMarkerPattern, '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}

/// 답변 텍스트의 `[[card:...]]` 마커를 실제 [cards]와 매칭해 인라인 세그먼트와
/// 미배치 후행 카드 목록으로 분리한다.
({List<AiInlineSegment> segments, List<AiInfoCard> trailingCards})
parseAiInlineCardSegments(String rawText, List<AiInfoCard> cards) {
  final sanitized = rawText.replaceFirst(_trailingPartialCardMarkerPattern, '');
  if (sanitized.isEmpty) {
    return (segments: const [], trailingCards: cards);
  }

  final matches = _aiCardMarkerPattern.allMatches(sanitized).toList();
  if (matches.isEmpty) {
    final trimmed = sanitized.trim();
    return (
      segments: trimmed.isEmpty ? const [] : [AiInlineTextSegment(trimmed)],
      trailingCards: cards,
    );
  }

  final segments = <AiInlineSegment>[];
  final usedIndices = <int>{};
  var cursor = 0;

  for (final match in matches) {
    final before = sanitized.substring(cursor, match.start).trim();
    if (before.isNotEmpty) {
      segments.add(AiInlineTextSegment(before));
    }
    final slot = match.group(1)!.toLowerCase();
    for (var i = 0; i < cards.length; i++) {
      if (usedIndices.contains(i)) continue;
      if (aiCardSlotName(cards[i]) == slot) {
        usedIndices.add(i);
        segments.add(AiInlineCardSegment(cards[i]));
        break;
      }
    }
    cursor = match.end;
  }

  final tail = sanitized.substring(cursor).trim();
  if (tail.isNotEmpty) {
    segments.add(AiInlineTextSegment(tail));
  }

  final trailingCards = <AiInfoCard>[
    for (var i = 0; i < cards.length; i++)
      if (!usedIndices.contains(i)) cards[i],
  ];

  return (segments: segments, trailingCards: trailingCards);
}
