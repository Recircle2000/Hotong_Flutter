import 'dart:async';
import 'dart:convert';

import 'package:get/get.dart';
import 'package:hsro/core/utils/bus_static_data_loader.dart';
import 'package:hsro/core/utils/env_config.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/city_bus/models/bus_city_model.dart';
import 'package:hsro/features/city_bus/viewmodel/busmap_viewmodel.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

typedef CityBusLiveFetcher = Future<Map<String, List<Bus>>> Function();
typedef CityBusStopsLoader = Future<List<CityBusStopInfo>> Function(
  String routeKey,
);

/// 시내버스 정류장 정적 정보 (정류장 순서 매칭용 경량 모델).
class CityBusStopInfo {
  const CityBusStopInfo({
    required this.name,
    required this.nodeOrd,
    this.latitude,
    this.longitude,
  });

  final String name;
  final int nodeOrd;
  final double? latitude;
  final double? longitude;
}

/// 특정 노선·기준 정류장으로 계산된 실시간 버스 1대의 위치 정보.
class CityBusLivePosition {
  const CityBusLivePosition({
    required this.routeKey,
    required this.routeName,
    required this.currentStation,
    required this.statusLabel,
    required this.destination,
    this.nodeOrd,
    this.vehicleNo = '',
    this.targetStopName,
    this.stopsUntilTarget,
  });

  final String routeKey;
  final String routeName;
  final String currentStation;
  final String statusLabel;
  final String destination;
  final int? nodeOrd;
  final String vehicleNo;
  final String? targetStopName;

  /// 기준 정류장까지 남은 정거장 수 (0이면 해당 정류장 부근).
  final int? stopsUntilTarget;

  Map<String, dynamic> toPayload() => {
    'routeName': routeName,
    'currentStation': currentStation,
    'status': statusLabel,
    if (targetStopName != null) 'targetStop': targetStopName,
    if (stopsUntilTarget != null) 'stopsUntilTarget': stopsUntilTarget,
  };
}

/// 학생이 말하는 정류장·장소 키워드를 실제 정류장명(`assets/bus_stops/*.json`) 후보로 매핑한다.
List<String> _boardingStopKeywords(String query) {
  final norm = normalizeAiPlace(query);
  final out = <String>[norm];
  const map = <String, List<String>>{
    '천안아산': ['천안아산역', '아산역 건너', '아산역'],
    'ktx': ['천안아산역', '아산역 건너', '아산역'],
    '아산역': ['아산역 건너', '아산역', '천안아산역'],
    '온양': ['온양온천역', '온양온천', '시외버스터미널'],
    '아산터미널': ['시외버스터미널', '아산고속버스터미널', '아산시외버스터미널'],
    '천안터미널': ['종합터미널', '고속터미널', '천안터미널', '신부동'],
    '터미널': ['종합터미널', '고속터미널', '시외버스터미널', '터미널'],
    '천안역': ['천안역동부광장', '천안역서부광장', '천안역'],
    '배방': ['배방역', '배방환승'],
    '탕정': ['탕정역', '지중해마을', '탕정'],
    '지중해마을': ['지중해마을', '탕정면사무소'],
    '두정': ['두정역', '두정도서관', '두정'],
    '선문대': ['선문대'],
    // 천안캠퍼스 실제 정류장명은 '호서대(천안)' (각원사회차지가 아님!)
    '천안캠퍼스': ['호서대(천안)', '호서대천안'],
    '천캠': ['호서대(천안)', '호서대천안'],
    '호서대천안': ['호서대(천안)', '호서대천안'],
    // 아산캠퍼스 실제 정류장명은 '호서대학교 기점' / '호서대학교' / '호서대학교종점 건너'
    '아산캠퍼스': ['호서대학교 기점', '호서대학교', '호서대학교종점 건너'],
    '아캠': ['호서대학교 기점', '호서대학교', '호서대학교종점 건너'],
    '호서대학교기점': ['호서대학교 기점', '호서대학교'],
    '각원사': ['각원사회차지', '각원사'],
  };
  map.forEach((k, values) {
    if (norm == k || norm.contains(k)) {
      out.addAll(values.map(normalizeAiPlace));
    }
  });
  return out.toSet().toList();
}

/// 노선 정류장 목록에서 [query]에 가장 잘 맞는 정류장의 인덱스를 찾는다.
/// (1000_UP처럼 nodeord가 15 → 17로 건너뛰는 경우가 있어 인덱스를 기준으로 계산한다.)
int findBoardingStopIndex(List<CityBusStopInfo> stops, String query) {
  final keywords = _boardingStopKeywords(query);
  var bestIdx = -1;
  var bestScore = 0;

  for (var i = 0; i < stops.length; i++) {
    final nameNorm = normalizeAiPlace(stops[i].name);
    var score = 0;
    for (var k = 0; k < keywords.length; k++) {
      final kw = keywords[k];
      if (kw.isEmpty) continue;
      if (nameNorm == kw) {
        score = k == 0 ? 100 : 95;
        break;
      }
      if (nameNorm.contains(kw)) {
        final s = k == 0 ? 80 : 75;
        if (s > score) score = s;
      } else if (kw.contains(nameNorm) && nameNorm.length >= 2) {
        if (50 > score) score = 50;
      }
    }
    if (score > bestScore) {
      bestScore = score;
      bestIdx = i;
    }
  }
  return bestIdx;
}

/// 현재 운행 중인 버스 목록과 정류장 순서를 결합해 [referenceStopQuery] 정류장으로
/// 접근 중인 버스만 계산한다.
///
/// - 종점(`stops.length - 1`)으로 임의 폴백하지 않는다.
/// - 해당 노선이 [referenceStopQuery] 정류장을 경유하지 않거나,
///   버스가 이미 [referenceStopQuery]를 지나쳤으면 제외한다.
List<CityBusLivePosition> buildCityBusLivePositions({
  required String routeKey,
  required String destination,
  required List<Bus> buses,
  required List<CityBusStopInfo> stops,
  required String referenceStopQuery,
}) {
  if (buses.isEmpty || stops.isEmpty || referenceStopQuery.trim().isEmpty) {
    return const [];
  }

  final targetIdx = findBoardingStopIndex(stops, referenceStopQuery);
  if (targetIdx < 0) {
    return const [];
  }
  return buildCityBusLivePositionsAt(
    routeKey: routeKey,
    destination: destination,
    buses: buses,
    stops: stops,
    targetIndex: targetIdx,
  );
}

/// [stops]의 [targetIndex]번째 정류장으로 접근 중인 버스만 가까운 순으로 계산한다.
List<CityBusLivePosition> buildCityBusLivePositionsAt({
  required String routeKey,
  required String destination,
  required List<Bus> buses,
  required List<CityBusStopInfo> stops,
  required int targetIndex,
}) {
  final routeName = routeKey.split('_')[0];
  final targetStopName = stops[targetIndex].name;

  final results = <CityBusLivePosition>[];
  for (final bus in buses) {
    final busStationName = bus.stationName.trim().isEmpty
        ? '위치 확인 중'
        : bus.stationName.trim();

    int? busIdx;
    if (bus.nodeOrd != null) {
      final byOrd = stops.indexWhere((s) => s.nodeOrd == bus.nodeOrd);
      if (byOrd >= 0) busIdx = byOrd;
    }
    if (busIdx == null && busStationName != '위치 확인 중') {
      final norm = normalizeAiPlace(busStationName);
      final byName = stops.indexWhere(
        (s) => normalizeAiPlace(s.name) == norm,
      );
      if (byName >= 0) busIdx = byName;
    }

    // 정류장 순서를 매칭할 수 없거나 이미 기준 정류장을 지나친 버스는 제외한다.
    if (busIdx == null) continue;
    final diff = targetIndex - busIdx;
    if (diff < 0) continue;

    final statusLabel = diff == 0
        ? '$targetStopName 부근'
        : '$targetStopName까지 $diff정거장 전';

    results.add(
      CityBusLivePosition(
        routeKey: routeKey,
        routeName: routeName,
        currentStation: busStationName,
        statusLabel: statusLabel,
        destination: destination,
        nodeOrd: bus.nodeOrd,
        vehicleNo: bus.vehicleNo,
        targetStopName: targetStopName,
        stopsUntilTarget: diff,
      ),
    );
  }

  results.sort((a, b) {
    final sa = a.stopsUntilTarget ?? 9999;
    final sb = b.stopsUntilTarget ?? 9999;
    return sa.compareTo(sb);
  });
  return results;
}

final Map<String, List<CityBusStopInfo>> _stopsCache = {};

/// `assets/bus_stops/<routeKey>.json`(또는 최신 정적 번들)에서 정류장 목록을 읽어 캐싱한다.
Future<List<CityBusStopInfo>> defaultCityBusStopsLoader(
  String routeKey,
) async {
  final cached = _stopsCache[routeKey];
  if (cached != null) return cached;

  try {
    final data = await BusStaticDataLoader.loadStopJson(routeKey);
    final rawList = data['response']?['body']?['items']?['item'];
    if (rawList is! List) return const [];
    final parsed = <CityBusStopInfo>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final name = item['nodenm']?.toString().trim() ?? '';
      final ord = int.tryParse(item['nodeord']?.toString() ?? '');
      if (name.isEmpty || ord == null) continue;
      parsed.add(
        CityBusStopInfo(
          name: name,
          nodeOrd: ord,
          latitude: double.tryParse(item['gpslati']?.toString() ?? ''),
          longitude: double.tryParse(item['gpslong']?.toString() ?? ''),
        ),
      );
    }
    parsed.sort((a, b) => a.nodeOrd.compareTo(b.nodeOrd));
    _stopsCache[routeKey] = parsed;
    return parsed;
  } catch (_) {
    return const [];
  }
}

Map<String, List<Bus>>? _cachedLiveSnapshot;
DateTime? _cachedLiveAt;
const Duration _liveSnapshotTtl = Duration(seconds: 10);

/// 실시간 시내버스 위치를 가져온다.
/// 1) 이미 열린 [BusMapViewModel] 데이터 재사용
/// 2) 10초 이내 최근 스냅샷 캐시 재사용 (연속 질문 시 지연 방지)
/// 3) 없으면 `/ws/bus` 웹소켓에 짧게 연결해 첫 스냅샷만 받아 바로 닫는다.
Future<Map<String, List<Bus>>> defaultCityBusLiveFetcher({
  Duration timeout = const Duration(seconds: 3),
}) async {
  if (Get.isRegistered<BusMapViewModel>()) {
    final vm = Get.find<BusMapViewModel>();
    if (vm.hasReceivedWebSocketData.value && vm.allRoutesBusData.isNotEmpty) {
      return Map<String, List<Bus>>.from(vm.allRoutesBusData);
    }
  }

  final now = DateTime.now();
  if (_cachedLiveSnapshot != null &&
      _cachedLiveAt != null &&
      now.difference(_cachedLiveAt!) < _liveSnapshotTtl) {
    return _cachedLiveSnapshot!;
  }

  WebSocketChannel? channel;
  try {
    final base = EnvConfig.baseUrl
        .replaceFirst(RegExp(r'^https://'), 'wss://')
        .replaceFirst(RegExp(r'^http://'), 'ws://')
        .replaceFirst(RegExp(r'/$'), '');
    final wsUrl = '$base/ws/bus';
    channel = WebSocketChannel.connect(Uri.parse(wsUrl));
    final event = await channel.stream.first.timeout(timeout);
    if (event is! String) return const {};
    final decoded = jsonDecode(event);
    if (decoded is! Map) return const {};

    final result = <String, List<Bus>>{};
    decoded.forEach((key, value) {
      if (value is! List) return;
      final buses = <Bus>[];
      for (final raw in value) {
        if (raw is Map<String, dynamic>) {
          buses.add(Bus.fromJson(raw));
        } else if (raw is Map) {
          buses.add(Bus.fromJson(Map<String, dynamic>.from(raw)));
        }
      }
      result[key.toString()] = buses;
    });
    _cachedLiveSnapshot = result;
    _cachedLiveAt = DateTime.now();
    return result;
  } catch (_) {
    return const {};
  } finally {
    try {
      await channel?.sink.close();
    } catch (_) {}
  }
}
