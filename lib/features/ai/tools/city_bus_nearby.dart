import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/ai_location_context.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/city_bus_live_service.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/city_bus/models/bus_city_model.dart';

/// 걸어가서 탈 만한 정류장으로 보는 최대 직선 거리.
const int kNearbyCityBusStopMaxMeters = 500;

/// 기점이 이 안에 있으면 중간 정류장 대신 기점에서 타는 것으로 보고 출발 시각을 안내한다.
const int _terminusPreferredMeters = 300;

const int _maxItemsPerDirection = 3;

/// 서버 AI가 현재 위치가 필요하다고 판단해 앱에 넘긴 시내버스 질문의 조건.
class AiNearbyCityBusQuery {
  const AiNearbyCityBusQuery({this.campus, this.destination, this.routeNumber});

  /// 서버의 `local_lookup` 이벤트를 읽는다. 모르는 도구면 null.
  static AiNearbyCityBusQuery? fromServer(Map<String, dynamic> payload) {
    if (payload['tool'] != 'get_city_bus') return null;
    final args = payload['args'];
    String? read(String key) {
      final value = args is Map ? args[key]?.toString().trim() : null;
      return value == null || value.isEmpty ? null : value;
    }

    return AiNearbyCityBusQuery(
      campus: read('campus'),
      destination: read('destination'),
      routeNumber: read('route'),
    );
  }

  final String? campus;
  final String? destination;
  final String? routeNumber;
}

class _Boarding {
  const _Boarding({
    required this.routeKey,
    required this.endpoint,
    required this.stops,
    required this.index,
    required this.distance,
  });

  final String routeKey;
  final String endpoint;
  final List<CityBusStopInfo> stops;
  final int index;
  final double distance;

  /// 종점 정류장 이름 대신 학생이 알아볼 캠퍼스 이름을 쓴다.
  String get direction => endpoint.contains('호서대학교')
      ? '아산캠퍼스'
      : endpoint.contains('각원사')
      ? '천안캠퍼스'
      : endpoint;

  String get routeName => routeKey.split('_').first;
  String get stopName => stops[index].name;
  bool get isUp => routeKey.endsWith('_UP');
}

/// 노선에서 [position]과 가장 가까운 승차 정류장. 종점은 내리는 곳이라 제외한다.
({int index, double distance})? _nearestBoardingStop(
  List<CityBusStopInfo> stops,
  ({double latitude, double longitude}) position,
) {
  ({int index, double distance})? best;
  for (var i = 0; i < stops.length - 1; i++) {
    final lat = stops[i].latitude;
    final lng = stops[i].longitude;
    if (lat == null || lng == null) continue;
    final distance = calculateDistanceMeters(
      position.latitude,
      position.longitude,
      lat,
      lng,
    );
    if (i == 0 && distance <= _terminusPreferredMeters) {
      return (index: 0, distance: distance);
    }
    if (best == null || distance < best.distance) {
      best = (index: i, distance: distance);
    }
  }
  return best == null || best.distance > kNearbyCityBusStopMaxMeters
      ? null
      : best;
}

/// 승차 정류장 뒤에 목적지가 있는 노선인지 확인한다. 같은 이름의 길 건너 정류장도 방향으로 갈린다.
bool _reachesDestination(_Boarding boarding, String destination) {
  final norm = normalizeAiPlace(destination);
  // 캠퍼스를 밝히지 않은 "학교"는 그 노선이 가는 캠퍼스로 본다.
  final isAnyCampus = RegExp(r'^(?:학교|호서대|호서대학교|캠퍼스)$').hasMatch(norm);
  final ahead = boarding.stops.sublist(boarding.index + 1);
  return [
    if (isAnyCampus) ...['아산캠퍼스', '천안캠퍼스'] else destination,
  ].any((query) => findBoardingStopIndex(ahead, query) >= 0);
}

/// 이미 노선이 향하는 곳에 와 있는지 확인한다. 캠퍼스에서 캠퍼스행 버스를 권하지 않기 위해서다.
bool _hasArrived(
  _Boarding boarding,
  ({double latitude, double longitude}) position,
) {
  final last = boarding.stops.last;
  if (last.latitude != null &&
      last.longitude != null &&
      calculateDistanceMeters(
            position.latitude,
            position.longitude,
            last.latitude!,
            last.longitude!,
          ) <=
          kNearbyCityBusStopMaxMeters) {
    return true;
  }
  if (!boarding.direction.endsWith('캠퍼스')) return false;
  final campusStop = findBoardingStopIndex(boarding.stops, boarding.direction);
  return campusStop >= 0 && campusStop <= boarding.index;
}

/// [position] 근처 정류장으로 오는 시내버스를 기기 안에서 찾는다.
///
/// 실시간 위치와 시간표는 노선 전체를 받아 여기서 고르므로, 어느 정류장을 봤는지 서버가 알 수 없다.
/// 근처에 조건에 맞는 정류장이 없으면 null을 반환한다.
Future<({AiCityBusCard card, String text})?> lookupNearbyCityBus({
  required ({double latitude, double longitude}) position,
  required AiNearbyCityBusQuery query,
  required Future<Map<String, dynamic>> Function() loadBusTimes,
  required CityBusLiveFetcher fetchLiveBuses,
  required CityBusStopsLoader loadBusStops,
  required DateTime now,
}) async {
  final busTimes = await loadBusTimes();
  final nearby = <_Boarding>[];
  for (final MapEntry(key: routeKey, value: route) in busTimes.entries) {
    if (route is! Map) continue;
    if (query.routeNumber != null &&
        routeKey.split('_').first != query.routeNumber) {
      continue;
    }
    final stops = await loadBusStops(routeKey);
    final nearest = _nearestBoardingStop(stops, position);
    if (nearest == null) continue;
    nearby.add(
      _Boarding(
        routeKey: routeKey,
        endpoint: route['종점']?.toString() ?? stops.last.name,
        stops: stops,
        index: nearest.index,
        distance: nearest.distance,
      ),
    );
  }
  if (nearby.isEmpty) return null;

  final destination = query.destination;
  final matching = destination == null
      ? nearby.where((b) => !_hasArrived(b, position)).toList()
      : nearby.where((b) => _reachesDestination(b, destination)).toList();
  final destinationMissing = destination != null && matching.isEmpty;
  final boardings = matching.isEmpty ? nearby : matching;
  boardings.sort((a, b) => a.distance.compareTo(b.distance));
  final primary = boardings.first;

  final snapshot = await fetchLiveBuses();
  // 캠퍼스행을 먼저, 나머지는 시내행으로 묶는다. 길 건너 타는 곳이 달라 방향별로 따로 보여 준다.
  final groups = <String, List<_Boarding>>{};
  for (final boarding in [
    ...boardings.where((b) => b.isUp),
    ...boardings.where((b) => !b.isUp),
  ]) {
    groups
        .putIfAbsent(boarding.isUp ? boarding.direction : '시내', () => [])
        .add(boarding);
  }
  final directions = [
    for (final MapEntry(key: name, value: group) in groups.entries)
      _buildDirection(name, group, snapshot, busTimes, now),
  ];

  final livePositions = [for (final d in directions) ...d.livePositions];
  final departures = [for (final d in directions) ...d.departures];
  final card = AiCityBusCard(
    campus: const {'24', '81'}.contains(primary.routeName) ? '천안' : '아산',
    departureOrigin: primary.stopName,
    destinationFilter: destinationMissing ? null : destination,
    departures: departures,
    livePositions: livePositions,
    realtimeCount: livePositions.length,
    // 기점에서 타는데 오는 버스가 없으면 실시간 대신 출발 시각을 보여 준다.
    locationMode:
        livePositions.isNotEmpty ||
        !departures.any((d) => d.isTerminusDeparture),
    referenceStopName: primary.stopName,
    directions: directions,
  );
  return (
    card: card,
    text: [
      if (destinationMissing)
        '근처에서 $destination 가는 시내버스를 찾지 못해, 가까운 정류장에 오는 버스를 보여드려요.',
      for (final direction in directions)
        _formatDirection(
          direction,
          // 목적지를 물었으면 노선의 종점 대신 물어본 곳으로 답한다.
          destination: directions.length == 1 ? card.destinationFilter : null,
        ),
    ].join('\n'),
  );
}

/// 한 방향 노선들의 오는 버스와 다음 출발을 가까운 순으로 모은다.
AiCityBusDirection _buildDirection(
  String name,
  List<_Boarding> boardings,
  Map<String, List<Bus>> snapshot,
  Map<String, dynamic> busTimes,
  DateTime now,
) {
  final live = [
    for (final boarding in boardings)
      ...buildCityBusLivePositionsAt(
        routeKey: boarding.routeKey,
        destination: boarding.direction,
        buses: snapshot[boarding.routeKey] ?? const [],
        stops: boarding.stops,
        targetIndex: boarding.index,
      ),
  ]..sort(
    (a, b) =>
        (a.stopsUntilTarget ?? 9999).compareTo(b.stopsUntilTarget ?? 9999),
  );
  final departures = _nextDepartures(boardings, busTimes, now);
  final fromTerminus = departures.where((d) => d.isTerminusDeparture).toList();
  final destinations = {for (final b in boardings) b.direction};
  return AiCityBusDirection(
    title: '${destinations.length == 1 ? destinations.first : name} 방면',
    stopName: boardings.first.stopName,
    hasMixedDestinations: destinations.length > 1,
    livePositions: [
      for (final bus in live.take(_maxItemsPerDirection))
        AiCityBusLiveItem(
          routeName: bus.routeName,
          currentStation: bus.currentStation,
          statusLabel: bus.statusLabel,
          destination: bus.destination,
          targetStopName: bus.targetStopName,
          stopsUntilTarget: bus.stopsUntilTarget,
        ),
    ],
    departures: (fromTerminus.isNotEmpty ? fromTerminus : departures)
        .take(_maxItemsPerDirection)
        .toList(),
  );
}

/// 노선별 다음 기점 출발. 승차 정류장이 기점이 아니면 출발 시각이 기점 기준임을 표시한다.
List<AiCityBusItem> _nextDepartures(
  List<_Boarding> boardings,
  Map<String, dynamic> busTimes,
  DateTime now,
) {
  final today = DateTime(now.year, now.month, now.day);
  final next = <({DateTime time, AiCityBusItem item})>[];
  for (final boarding in boardings) {
    final route = busTimes[boarding.routeKey] as Map;
    final times = [
      for (final raw in (route['시간표'] as List?) ?? const [])
        ?parseKoreanClock(today, raw.toString()),
    ]..sort();
    final time = times.where((t) => t.isAfter(now)).firstOrNull;
    if (time == null) continue;
    next.add((
      time: time,
      item: AiCityBusItem(
        routeName: boarding.routeName,
        destination: boarding.direction,
        departureTime: formatAiHm(time),
        origin: route['출발지']?.toString(),
        minutesLeft: (time.difference(now).inSeconds / 60).ceil(),
        isLastBus: time == times.last,
        isTerminusDeparture: boarding.index == 0,
      ),
    ));
  }
  next.sort((a, b) => a.time.compareTo(b.time));
  return [for (final e in next) e.item];
}

String _formatDirection(AiCityBusDirection direction, {String? destination}) {
  final subject = destination == null
      ? '${direction.title}은'
      : '$destination 가는 버스는';
  final bus = direction.livePositions.firstOrNull;
  if (bus != null) {
    final stop = bus.targetStopName ?? direction.stopName;
    final arrival = switch (bus.stopsUntilTarget) {
      0 || null => '$stop 정류장에 곧 도착해요',
      final n => '$stop 정류장까지 $n정거장 남았어요',
    };
    return '$subject ${bus.routeName}번이 $arrival.';
  }

  final next = direction.departures.firstOrNull;
  if (next == null) {
    return '$subject 지금 오는 게 없고, 오늘 남은 출발도 없어요.';
  }
  if (next.isTerminusDeparture) {
    final after = direction.departures.elementAtOrNull(1);
    return '$subject ${next.routeName}번이 ${next.origin}에서 ${next.departureTime}에 가장 먼저 출발해요.'
        '${after == null ? '' : ' 그다음은 ${after.routeName}번 ${after.departureTime}이에요.'}';
  }
  return '$subject 지금 오는 게 없어요. 다음 버스는 기점(${next.origin})에서 ${next.departureTime}에 출발하는 ${next.routeName}번이에요.';
}
