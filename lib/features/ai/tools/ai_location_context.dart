import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';

/// 디버그 빌드에서 시뮬레이터 위치 테스트용으로 사용하는 프리셋 항목.
class AiDebugLocationPreset {
  const AiDebugLocationPreset({
    required this.label,
    required this.subtitle,
    this.latitude,
    this.longitude,
  });

  final String label;
  final String subtitle;
  final double? latitude;
  final double? longitude;

  bool get isRealGps => latitude == null || longitude == null;
}

/// 시뮬레이터 테스트용 대표 위치 프리셋 목록 (`kDebugMode` 전용).
const List<AiDebugLocationPreset> kAiDebugLocationPresets = [
  AiDebugLocationPreset(
    label: '실제 GPS 사용',
    subtitle: '기기 위치 권한 및 실제 좌표 사용',
  ),
  AiDebugLocationPreset(
    label: '천안아산역(KTX)',
    subtitle: '아산권 셔틀 · 순환5/1000 · 1호선 아산역',
    latitude: 36.7944,
    longitude: 127.1044,
  ),
  AiDebugLocationPreset(
    label: '아산캠퍼스',
    subtitle: '아산캠퍼스 정류장 앞',
    latitude: 36.7363,
    longitude: 127.0745,
  ),
  AiDebugLocationPreset(
    label: '천안캠퍼스',
    subtitle: '천안캠퍼스 정류장 · 24/81번',
    latitude: 36.8271,
    longitude: 127.1828,
  ),
  AiDebugLocationPreset(
    label: '천안역',
    subtitle: '1호선 천안역 · 셔틀 · 시내버스',
    latitude: 36.8099,
    longitude: 127.1465,
  ),
  AiDebugLocationPreset(
    label: '천안터미널',
    subtitle: '종합터미널 · 24/81번 실시간 위치',
    latitude: 36.8195,
    longitude: 127.1563,
  ),
  AiDebugLocationPreset(
    label: '온양온천역',
    subtitle: '아산 외곽 정류장 · 810번',
    latitude: 36.7805,
    longitude: 127.0033,
  ),
  // 시내버스 정류장 좌표는 assets/bus_stops에서 가져왔다.
  AiDebugLocationPreset(
    label: '두정역',
    subtitle: '81번 · 중간 정류장',
    latitude: 36.83266,
    longitude: 127.14791,
  ),
  AiDebugLocationPreset(
    label: '천안삼거리공원',
    subtitle: '24번 · 중간 정류장',
    latitude: 36.78402,
    longitude: 127.16973,
  ),
  AiDebugLocationPreset(
    label: '탕정역',
    subtitle: '순환5/821/1000번 · 중간 정류장',
    latitude: 36.78881,
    longitude: 127.08522,
  ),
  AiDebugLocationPreset(
    label: '탕정면사무소 지중해마을',
    subtitle: '1000번 기점 · 순환5번',
    latitude: 36.79868,
    longitude: 127.06042,
  ),
  AiDebugLocationPreset(
    label: '배방환승정류장',
    subtitle: '순환5/810/821/822번 · 중간 정류장',
    latitude: 36.77569,
    longitude: 127.0639,
  ),
  AiDebugLocationPreset(
    label: '갈매보건지소',
    subtitle: '820/821/822번 · 중간 정류장',
    latitude: 36.76262,
    longitude: 127.0884,
  ),
  AiDebugLocationPreset(
    label: '아산시외버스터미널',
    subtitle: '810/820/821/822번 기점',
    latitude: 36.78487,
    longitude: 127.01633,
  ),
  AiDebugLocationPreset(
    label: '서울역 (반경 2km 밖)',
    subtitle: '위치 자동 대입 미발동 상태 테스트',
    latitude: 37.5547,
    longitude: 126.9707,
  ),
];

/// 디버그 빌드 전용 가상 위치 상태 홀더.
/// 릴리즈 빌드(`!kDebugMode`)에서는 항상 null을 반환하고 어떤 상태도 쓰지 않는다.
abstract final class AiDebugLocationOverride {
  static ({double latitude, double longitude, String label})? _override;

  static ({double latitude, double longitude, String label})? get current =>
      kDebugMode ? _override : null;

  static void set({
    required double latitude,
    required double longitude,
    String? label,
  }) {
    if (!kDebugMode) return;
    _override = (
      latitude: latitude,
      longitude: longitude,
      label: label ??
          '${latitude.toStringAsFixed(4)}, ${longitude.toStringAsFixed(4)}',
    );
  }

  static void clear() {
    _override = null;
  }
}

/// 위치 좌표를 비동기로 제공하는 콜백 (테스트에서는 가짜 좌표를 주입한다).
typedef AiPositionProvider =
    Future<({double latitude, double longitude})?> Function();

/// 현재 위치 반경 내에서 감지된 가장 가까운 주요 정류장/캠퍼스 정보.
class AiNearbyPlace {
  const AiNearbyPlace({
    required this.stationName,
    required this.label,
    required this.distanceMeters,
    required this.isCampus,
    this.campus,
    this.supportsCityBus = false,
  });

  /// 논리 정류장명 (예: '아산캠퍼스', '천안아산역(KTX)', '천안역', '천안터미널')
  final String stationName;

  /// UI 표시용 짧은 이름 (예: '아산캠퍼스', '천안아산역', '천안역', '천안터미널')
  final String label;

  /// 직선 거리 (미터)
  final int distanceMeters;

  /// 캠퍼스(아산/천안) 자체 여부
  final bool isCampus;

  /// 연관 캠퍼스 ('아산' 또는 '천안')
  final String? campus;

  /// 시내버스 기준 정류장으로 사용할 수 있는지 여부
  final bool supportsCityBus;

  String get distanceLabel => distanceMeters < 1000
      ? '${distanceMeters}m'
      : '${(distanceMeters / 1000).toStringAsFixed(1)}km';

  String get badgeText => '$label · $distanceLabel';
}

/// 정류장 자동 대입이 발동하는 최대 반경 (2km).
/// 집·타지역 등 정류장 밖에서는 위치 기반 제안을 띄우지 않는다.
const int kAiNearbyPlaceMaxMeters = 2000;

/// 셔틀 정류장 목록이 아직 로드되지 않았거나 좌표가 누락된 경우 사용하는 주요 거점 좌표.
const List<({String name, double lat, double lng})> _fallbackHubAnchors = [
  (name: '아산캠퍼스', lat: 36.7363, lng: 127.0745),
  (name: '천안캠퍼스', lat: 36.8271, lng: 127.1828),
  (name: '천안아산역(KTX)', lat: 36.7944, lng: 127.1044),
  (name: '천안역', lat: 36.8099, lng: 127.1465),
  (name: '천안터미널', lat: 36.8195, lng: 127.1563),
  (name: '온양온천역', lat: 36.7805, lng: 127.0033),
];

/// 권한 팝업을 띄우지 않고 이미 허용된 위치 권한이 있을 때만 조용히 현재 좌표를 읽는다.
/// 디버그 빌드에서 [AiDebugLocationOverride]가 설정된 경우 권한 없이 즉시 가상 좌표를 반환한다.
Future<({double latitude, double longitude})?> defaultAiPositionProvider() async {
  if (kDebugMode) {
    final mock = AiDebugLocationOverride.current;
    if (mock != null) {
      return (latitude: mock.latitude, longitude: mock.longitude);
    }
  }
  try {
    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) return null;

    final permission = await Geolocator.checkPermission();
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      return null;
    }

    final lastKnown = await Geolocator.getLastKnownPosition();
    if (lastKnown != null) {
      final age = DateTime.now().difference(lastKnown.timestamp);
      if (age <= const Duration(minutes: 5)) {
        return (latitude: lastKnown.latitude, longitude: lastKnown.longitude);
      }
    }

    final current = await Geolocator.getCurrentPosition(
      desiredAccuracy: LocationAccuracy.medium,
      timeLimit: const Duration(seconds: 2),
    );
    return (latitude: current.latitude, longitude: current.longitude);
  } catch (_) {
    return null;
  }
}

/// 정류장 하나를 고를 만큼 정확한 현재 좌표를 새로 측정한다.
/// 권한이 없거나 오차가 커서 정류장을 가려낼 수 없으면 null. 권한 팝업은 띄우지 않는다.
Future<({double latitude, double longitude})?>
preciseAiPositionProvider() async {
  if (AiDebugLocationOverride.current case final mock?) {
    return (latitude: mock.latitude, longitude: mock.longitude);
  }
  bool isUsable(Position p) => p.accuracy <= 200;
  try {
    if (!await Geolocator.isLocationServiceEnabled()) return null;
    final permission = await Geolocator.checkPermission();
    if (permission != LocationPermission.whileInUse &&
        permission != LocationPermission.always) {
      return null;
    }
    Position? position;
    try {
      position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 4),
      );
    } catch (_) {
      // 실내처럼 측정이 늦는 곳에서는 방금 전 위치까지만 대신 쓴다.
      final last = await Geolocator.getLastKnownPosition();
      final isRecent =
          last != null &&
          DateTime.now().difference(last.timestamp) <=
              const Duration(minutes: 1);
      if (isRecent) position = last;
    }
    if (position == null || !isUsable(position)) return null;
    return (latitude: position.latitude, longitude: position.longitude);
  } catch (_) {
    return null;
  }
}

/// 두 위경도 좌표 사이의 직선 거리(미터)를 하버사인 공식으로 계산한다.
double calculateDistanceMeters(
  double lat1,
  double lng1,
  double lat2,
  double lng2,
) {
  const earthRadiusMeters = 6371000.0;
  final dLat = _degToRad(lat2 - lat1);
  final dLng = _degToRad(lng2 - lng1);
  final a =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(_degToRad(lat1)) *
          math.cos(_degToRad(lat2)) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return earthRadiusMeters * c;
}

double _degToRad(double deg) => deg * math.pi / 180.0;

/// 현재 좌표에서 반경 [maxDistanceMeters] 이내 가장 가까운 셔틀 정류장/거점을 찾는다.
AiNearbyPlace? resolveNearbyAiPlace({
  required double latitude,
  required double longitude,
  List<ShuttleStation>? stations,
  int maxDistanceMeters = kAiNearbyPlaceMaxMeters,
}) {
  final candidates = <({String name, double lat, double lng})>[];
  final seenNames = <String>{};

  if (stations != null) {
    for (final s in stations) {
      if (s.latitude == 0 && s.longitude == 0) continue;
      final logical = logicalShuttleStationName(s.name);
      if (seenNames.add(logical)) {
        candidates.add((name: logical, lat: s.latitude, lng: s.longitude));
      }
    }
  }

  for (final anchor in _fallbackHubAnchors) {
    if (seenNames.add(anchor.name)) {
      candidates.add(anchor);
    }
  }

  ({String name, double distance})? best;
  for (final c in candidates) {
    final dist = calculateDistanceMeters(latitude, longitude, c.lat, c.lng);
    if (best == null || dist < best.distance) {
      best = (name: c.name, distance: dist);
    }
  }

  if (best == null || best.distance > maxDistanceMeters) {
    return null;
  }

  final name = best.name;
  final norm = normalizeAiPlace(name);
  final isAsanCampus = norm.contains('아산캠') || norm.contains('아캠');
  final isCheonanCampus = norm.contains('천안캠') || norm.contains('천캠');
  final isCampus = isAsanCampus || isCheonanCampus;

  String? campus;
  if (isAsanCampus ||
      norm.contains('천안아산') ||
      norm.contains('ktx') ||
      norm.contains('아산역') ||
      norm.contains('온양') ||
      norm.contains('배방') ||
      norm.contains('탕정') ||
      norm.contains('아산터미널')) {
    campus = '아산';
  } else if (isCheonanCampus ||
      norm.contains('천안역') ||
      norm.contains('천안터미널') ||
      norm.contains('두정') ||
      norm.contains('신부')) {
    campus = '천안';
  }

  final supportsCityBus =
      isCampus ||
      norm.contains('천안아산') ||
      norm.contains('ktx') ||
      norm.contains('아산역') ||
      norm.contains('천안역') ||
      norm.contains('터미널') ||
      norm.contains('온양') ||
      norm.contains('배방') ||
      norm.contains('탕정') ||
      norm.contains('두정');

  return AiNearbyPlace(
    stationName: name,
    label: shuttleChipLabel(name),
    distanceMeters: best.distance.round(),
    isCampus: isCampus,
    campus: campus,
    supportsCityBus: supportsCityBus,
  );
}

/// 챗봇 첫 화면 추천 질문을 현재 위치([nearbyPlace])에 맞게 구성한다.
/// 반경 밖이거나 위치가 없으면 기본 추천 질문 4개를 반환한다.
List<String> buildLocationAwareQuickPrompts(AiNearbyPlace? nearbyPlace) {
  const defaultPrompts = [
    '곧 출발하는 셔틀 알려줘',
    '곧 출발하는 시내버스 알려줘',
    '다음 1호선 지하철 언제야?',
    '오늘 캠퍼스 날씨랑 비 소식 알려줘',
  ];
  if (nearbyPlace == null) return defaultPrompts;

  final norm = normalizeAiPlace(nearbyPlace.stationName);
  if (nearbyPlace.isCampus && nearbyPlace.campus == '아산') {
    return const [
      '아산캠퍼스에서 천안아산역 가는 다음 셔틀 알려줘',
      '아산캠퍼스에서 천안역 가는 다음 셔틀 알려줘',
      '아산캠퍼스에서 천안아산역 가는 시내버스 알려줘',
      '오늘 아산캠퍼스 날씨랑 비 소식 알려줘',
    ];
  }
  if (nearbyPlace.isCampus && nearbyPlace.campus == '천안') {
    return const [
      '천안캠퍼스에서 천안터미널 가는 다음 셔틀 알려줘',
      '천안캠퍼스에서 아산캠퍼스 가는 다음 셔틀 알려줘',
      '천안캠퍼스에서 천안터미널 가는 시내버스 위치 알려줘',
      '오늘 천안캠퍼스 날씨랑 비 소식 알려줘',
    ];
  }
  if (norm.contains('천안아산') || norm.contains('ktx') || norm.contains('아산역')) {
    return const [
      '천안아산역에서 아산캠퍼스 가는 다음 셔틀 알려줘',
      '천안아산역에서 아산캠퍼스 가는 시내버스 위치 알려줘',
      '아산역 1호선 지하철 시간표 알려줘',
      '오늘 아산캠퍼스 날씨랑 비 소식 알려줘',
    ];
  }
  if (norm.contains('천안역')) {
    return const [
      '천안역에서 아산캠퍼스 가는 다음 셔틀 알려줘',
      '천안역에서 천안캠퍼스 가는 시내버스 위치 알려줘',
      '천안역 1호선 지하철 시간표 알려줘',
      '오늘 천안캠퍼스 날씨랑 비 소식 알려줘',
    ];
  }
  if (norm.contains('터미널')) {
    final targetCampus = nearbyPlace.campus ?? '천안';
    return [
      '${nearbyPlace.label}에서 $targetCampus캠퍼스 가는 시내버스 위치 알려줘',
      '${nearbyPlace.label}에서 아산캠퍼스 가는 다음 셔틀 알려줘',
      '천안역 1호선 지하철 시간표 알려줘',
      '오늘 $targetCampus캠퍼스 날씨랑 비 소식 알려줘',
    ];
  }

  final targetCampus = nearbyPlace.campus ?? resolveAiCampus(null);
  return [
    '${nearbyPlace.label}에서 $targetCampus캠퍼스 가는 다음 셔틀 알려줘',
    if (nearbyPlace.supportsCityBus)
      '${nearbyPlace.label}에서 $targetCampus캠퍼스 가는 시내버스 위치 알려줘'
    else
      '곧 출발하는 시내버스 알려줘',
    '곧 출발하는 셔틀 알려줘',
    '오늘 $targetCampus캠퍼스 날씨랑 비 소식 알려줘',
  ];
}

final RegExp _explicitOriginPattern = RegExp(r'(?:에서|출발|발\s)');
final RegExp _destinationDirectionPattern = RegExp(
  r'(?:가는|오는|행|방면|까지|쪽으로|도착)',
);

/// 출발지 없이 목적지만 말한 교통 질문("아캠 가는 셔틀", "학교 가는 시내버스 어디야?")에
/// 반경 2km 내 현재 정류장을 출발지로 자동 대입한다.
/// 이미 출발지를 명시했거나, 목적지가 현재 위치와 같거나, 위치 정보가 없으면 null을 반환한다.
({String rewrittenPrompt, AiNearbyPlace appliedPlace})?
applyNearbyOriginIfNeeded(String userMessage, AiNearbyPlace? nearbyPlace) {
  if (nearbyPlace == null) return null;
  final trimmed = userMessage.trim();
  if (trimmed.isEmpty) return null;

  final lower = trimmed.toLowerCase();

  // "여기 날씨 어때?"처럼 현재 위치를 명시한 날씨 질문 처리
  if (RegExp(r'(?:여기|현재\s*위치|지금\s*위치)').hasMatch(lower) &&
      RegExp(r'날씨|기온|온도|우산|비|눈|예보').hasMatch(lower) &&
      !lower.contains('아산') &&
      !lower.contains('아캠') &&
      !lower.contains('천안') &&
      !lower.contains('천캠') &&
      nearbyPlace.campus != null) {
    return (
      rewrittenPrompt: '${nearbyPlace.campus}캠퍼스 $trimmed',
      appliedPlace: nearbyPlace,
    );
  }

  // 이미 출발지("A에서 ...")를 명시했거나 전체 시간표 요청이면 건드리지 않는다.
  if (_explicitOriginPattern.hasMatch(trimmed) || isShowAllKeyword(trimmed)) {
    return null;
  }

  final asksShuttle =
      lower.contains('셔틀') ||
      lower.contains('통학') ||
      lower.contains('스쿨버스');
  final asksCityBus =
      lower.contains('시내버스') ||
      lower.contains('시내 버스') ||
      (!asksShuttle && lower.contains('버스'));
  if (!asksShuttle && !asksCityBus) return null;
  if (asksCityBus && !nearbyPlace.supportsCityBus) return null;

  // 목적지 방향 표현("아캠 가는 셔틀", "천안역 가는 다음 차")이 있을 때만 자동 대입한다.
  if (!_destinationDirectionPattern.hasMatch(trimmed)) return null;

  final placeNorm = normalizeAiPlace(nearbyPlace.stationName);
  final labelNorm = normalizeAiPlace(nearbyPlace.label);
  final msgNorm = normalizeAiPlace(trimmed);

  // 질문이 이미 현재 위치와 같은 장소를 목적지로 말하고 있으면 대입하지 않는다.
  if (msgNorm.contains(labelNorm) || msgNorm.contains(placeNorm)) {
    return null;
  }
  if (nearbyPlace.isCampus) {
    if (nearbyPlace.campus == '아산' &&
        (msgNorm.contains('아캠') || msgNorm.contains('아산캠'))) {
      return null;
    }
    if (nearbyPlace.campus == '천안' &&
        (msgNorm.contains('천캠') || msgNorm.contains('천안캠'))) {
      return null;
    }
  }
  // 현재 위치가 앱 기본 캠퍼스와 같으면 어차피 기본값이므로 원문을 유지한다.
  final defaultCampus = resolveAiCampus(null);
  if (nearbyPlace.isCampus && nearbyPlace.campus == defaultCampus) {
    return null;
  }

  return (
    rewrittenPrompt: '${nearbyPlace.label}에서 $trimmed',
    appliedPlace: nearbyPlace,
  );
}
