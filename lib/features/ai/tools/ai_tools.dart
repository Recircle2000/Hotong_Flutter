import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_ai/flutter_local_ai.dart';
import 'package:get/get.dart';
import 'package:hsro/core/utils/bus_times_loader.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/home/viewmodel/upcoming_departure_viewmodel.dart';
import 'package:hsro/features/notice/models/notice_model.dart';
import 'package:hsro/features/notice/repository/notice_repository.dart';
import 'package:hsro/features/notice/viewmodel/notice_viewmodel.dart';
import 'package:hsro/features/settings/viewmodel/settings_viewmodel.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:hsro/features/subway/repository/subway_repository.dart';
import 'package:hsro/features/weather/repository/weather_repository.dart';
import 'package:hsro/features/weather/viewmodel/weather_viewmodel.dart';
import 'package:intl/intl.dart';

typedef AiThoughtStepCallback = void Function(AiThoughtStep step);
typedef AiInfoCardCallback = void Function(AiInfoCard card);
typedef AiSuggestionsCallback = void Function(List<AiSuggestion> suggestions);
typedef AiClarificationCallback = void Function(AiClarification clarification);

const List<String> _preferredShuttleDestOrder = [
  '천안캠퍼스',
  '아산캠퍼스',
  '천안아산역',
  '천안역',
  '천안터미널',
  '터미널',
  '온양온천역',
  '온양온천',
  '배방역',
];

String _shuttleChipLabel(String logicalName) {
  final cleaned = logicalName.replaceAll(RegExp(r'\s*\(KTX\)'), '').trim();
  return cleaned.isEmpty ? logicalName : cleaned;
}

List<String> _prioritizeShuttleDestinations(
  Iterable<String> rawNames, {
  required String excludeOrigin,
  int limit = 4,
}) {
  final originNorm = _normalizePlace(excludeOrigin);
  final seen = <String>{};
  final unique = <String>[];
  for (final raw in rawNames) {
    final logical = logicalShuttleStationName(raw);
    final norm = _normalizePlace(logical);
    if (norm.isEmpty || norm == originNorm || !seen.add(norm)) continue;
    unique.add(logical);
  }

  int rankOf(String name) {
    final norm = _normalizePlace(name);
    for (var i = 0; i < _preferredShuttleDestOrder.length; i++) {
      if (norm.contains(_normalizePlace(_preferredShuttleDestOrder[i]))) {
        return i;
      }
    }
    return _preferredShuttleDestOrder.length;
  }

  unique.sort((a, b) => rankOf(a).compareTo(rankOf(b)));
  return unique.take(limit).toList();
}

String _buildTimeQualifier({
  String? dateStr,
  DateTime? now,
  String? afterStr,
  String? beforeStr,
}) {
  final parts = <String>[];
  if (dateStr != null && dateStr.isNotEmpty && now != null) {
    final todayStr = DateFormat('yyyy-MM-dd').format(now);
    if (dateStr != todayStr) {
      parts.add(dateStr);
    }
  }
  if (afterStr != null && afterStr.isNotEmpty) {
    parts.add('$afterStr 이후');
  }
  if (beforeStr != null && beforeStr.isNotEmpty) {
    parts.add('$beforeStr 이전');
  }
  return parts.isEmpty ? '' : '${parts.join(' ')} ';
}

List<AiSuggestion> _buildShuttleDestinationSuggestions({
  required String originName,
  required List<String> destinations,
  required String dateStr,
  required DateTime now,
  String? afterStr,
  String? beforeStr,
  bool includeShowAll = true,
}) {
  final qualifier = _buildTimeQualifier(
    dateStr: dateStr,
    now: now,
    afterStr: afterStr,
    beforeStr: beforeStr,
  );
  return [
    for (final dest in destinations)
      AiSuggestion(
        label: _shuttleChipLabel(dest),
        prompt: '$originName에서 ${_shuttleChipLabel(dest)} 가는 $qualifier셔틀 알려줘',
      ),
    if (includeShowAll)
      AiSuggestion(
        label: '전체 시간표',
        prompt: '$originName $qualifier전체 셔틀 시간표 알려줘',
      ),
  ];
}

bool _isShowAllKeyword(String? text) {
  if (text == null || text.trim().isEmpty) return false;
  final norm = _normalizePlace(text);
  return norm == '전체' ||
      norm == '모두' ||
      norm == '전부' ||
      norm.contains('전체시간표') ||
      norm.contains('전체노선');
}

String? _argString(Map<String, dynamic> arguments, String key) {
  final value = arguments[key];
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

final RegExp _anyPlaceKeywordPattern = RegExp(
  r'(천안아산|아산역|천안역|배방|온양|탕정|쌍용|두정|봉명|신창|ktx|터미널|충무|지중해|차암|학교|각원사)',
  caseSensitive: false,
);

final RegExp _routeNumberPattern = RegExp(r'(순환\s*\d+|\d+\s*번|\b(?:1000|810|820|821|822|24|81)\b)');

/// 3B 모델에 빈 인자({}) 툴콜을 맡기면 오작동하기 쉬운 모호한 단독 질문
/// ("셔틀 시간표좀", "시내버스 알려줘", "지하철 시간표좀" 등)을
/// 모델 호출 전에 확정적으로 역질문 + 선택 버튼으로 처리한다(1-A).
Future<({AiClarification clarification, AiThoughtStep step})?>
tryBuildPreClarification(
  String userMessage, {
  required ShuttleRepository shuttleRepository,
  List<ShuttleStation>? cachedStations,
  void Function(List<ShuttleStation>)? onStationsLoaded,
  DateTime Function()? nowProvider,
}) async {
  final trimmed = userMessage.trim();
  if (trimmed.isEmpty) return null;

  final lower = trimmed.toLowerCase();
  final asksShuttle = lower.contains('셔틀');
  final asksCityBus =
      lower.contains('시내버스') || (!asksShuttle && lower.contains('버스'));
  final asksSubway =
      lower.contains('지하철') || lower.contains('1호선') || lower.contains('전철');
  final asksOther =
      lower.contains('날씨') ||
      lower.contains('비') ||
      lower.contains('공지') ||
      lower.contains('기온') ||
      lower.contains('우산');

  final topicCount =
      (asksShuttle ? 1 : 0) + (asksCityBus ? 1 : 0) + (asksSubway ? 1 : 0);
  if (topicCount != 1 || asksOther) return null;

  // "전체", "모두" 등 전체 시간표 명시 요청은 역질문 없이 그대로 조회한다.
  if (lower.contains('전체') || lower.contains('모두') || lower.contains('전부')) {
    return null;
  }

  final now = (nowProvider ?? DateTime.now)();

  // 상대 날짜·시간 조건·첫차/막차 의도를 추출해 선택 버튼 프롬프트에 그대로 보존한다.
  String? dateHint;
  DateTime targetDay = now;
  if (lower.contains('내일')) {
    dateHint = '내일';
    targetDay = now.add(const Duration(days: 1));
  } else if (lower.contains('모레')) {
    dateHint = '모레';
    targetDay = now.add(const Duration(days: 2));
  } else if (lower.contains('글피')) {
    dateHint = '글피';
    targetDay = now.add(const Duration(days: 3));
  }
  final dateStr = DateFormat('yyyy-MM-dd').format(targetDay);

  String? extractTimeBefore(RegExp pattern) {
    final m = pattern.firstMatch(trimmed);
    if (m == null) return null;
    final dt = _parseClock(targetDay, m.group(1));
    return dt == null ? null : _formatHm(dt);
  }

  final afterStr = extractTimeBefore(
    RegExp(
      r'((?:오전|오후|아침|저녁|밤)?\s*\d{1,2}(?:시(?:\s*\d{1,2}분?)?|:\d{2}))\s*(?:이후|부터|뒤|넘어)',
    ),
  );
  final beforeStr = extractTimeBefore(
    RegExp(
      r'((?:오전|오후|아침|저녁|밤)?\s*\d{1,2}(?:시(?:\s*\d{1,2}분?)?|:\d{2}))\s*(?:이전|전|까지)',
    ),
  );
  final busKind = lower.contains('막차')
      ? '막차 '
      : (lower.contains('첫차') ? '첫차 ' : '');

  final qualifierParts = <String>[
    if (dateHint != null) dateHint,
    if (afterStr != null) '$afterStr 이후',
    if (beforeStr != null) '$beforeStr 이전',
    if (busKind.isNotEmpty) busKind.trim(),
  ];
  final qualifier =
      qualifierParts.isEmpty ? '' : '${qualifierParts.join(' ')} ';

  // 1) 셔틀 목적지 미지정 역질문
  if (asksShuttle) {
    if (_anyPlaceKeywordPattern.hasMatch(trimmed)) return null;
    final mentionsAsan = lower.contains('아캠') || lower.contains('아산');
    final mentionsCheonan = lower.contains('천캠') || lower.contains('천안');
    // 두 캠퍼스가 모두 언급되거나 목적지 방향("천캠 가는", "천캠행")이면 LLM으로 바로 보낸다.
    if (mentionsAsan && mentionsCheonan) return null;
    if ((mentionsAsan || mentionsCheonan) &&
        RegExp(r'(가는|행|방면|까지|쪽으로)').hasMatch(trimmed)) {
      return null;
    }

    final campus = mentionsCheonan
        ? '천안'
        : (mentionsAsan ? '아산' : _resolveCampus(null));
    final originDisplay = '$campus캠퍼스';

    final sw = Stopwatch()..start();
    try {
      final stations =
          cachedStations ?? await shuttleRepository.fetchStations();
      onStationsLoaded?.call(stations);
      final logicalStations = buildLogicalShuttleStations(stations);
      final originStation = _matchShuttleStation(logicalStations, originDisplay);
      if (originStation == null) return null;

      final reachable = await shuttleRepository.fetchJourneyDestinations(
        originStationId: originStation.id,
        date: dateStr,
      );
      final prioritized = _prioritizeShuttleDestinations(
        reachable.map((d) => d.stationName),
        excludeOrigin: originStation.name,
        limit: 4,
      );
      sw.stop();
      if (prioritized.isEmpty) {
        // 운행 없는 날이면 모델이 정상적으로 미운행 안내를 하도록 넘긴다.
        return null;
      }

      final chips = [
        for (final dest in prioritized)
          AiSuggestion(
            label: _shuttleChipLabel(dest),
            prompt:
                '${originStation.name}에서 ${_shuttleChipLabel(dest)} 가는 $qualifier셔틀 알려줘',
          ),
        AiSuggestion(
          label: '전체 시간표',
          prompt: '${originStation.name} $qualifier전체 셔틀 시간표 알려줘',
        ),
      ];
      final question = '${originStation.name}에서 어디로 가세요?';
      return (
        clarification: AiClarification(question: question, suggestions: chips),
        step: AiThoughtStep(
          id: 'pre_clarify_shuttle',
          label: '${originStation.name} 셔틀 목적지 확인',
          detail: prioritized.map(_shuttleChipLabel).join(' · '),
          status: AiThoughtStatus.done,
          elapsed: sw.elapsed,
          isTool: true,
        ),
      );
    } catch (_) {
      return null;
    }
  }

  // 2) 시내버스 방면 미지정 역질문
  if (asksCityBus) {
    if (_anyPlaceKeywordPattern.hasMatch(trimmed) ||
        _routeNumberPattern.hasMatch(trimmed)) {
      return null;
    }
    final mentionsAsan = lower.contains('아캠') || lower.contains('아산');
    final mentionsCheonan = lower.contains('천캠') || lower.contains('천안');
    if (mentionsAsan && mentionsCheonan) return null;
    if ((mentionsAsan || mentionsCheonan) &&
        RegExp(r'(가는|오는|행|방면|까지)').hasMatch(trimmed)) {
      return null;
    }

    final campus = mentionsCheonan
        ? '천안'
        : (mentionsAsan ? '아산' : _resolveCampus(null));
    final chips = campus == '천안'
        ? [
            AiSuggestion(
              label: '천안터미널·천안역',
              prompt: '천안캠퍼스에서 천안터미널 가는 $qualifier시내버스 알려줘',
            ),
            AiSuggestion(
              label: '천안캠퍼스행',
              prompt: '천안캠퍼스로 오는 $qualifier시내버스 알려줘',
            ),
            AiSuggestion(
              label: '전체 시간표',
              prompt: '천안캠퍼스 $qualifier전체 시내버스 시간표 알려줘',
            ),
          ]
        : [
            AiSuggestion(
              label: '천안아산역(KTX)',
              prompt: '아산캠퍼스에서 천안아산역 가는 $qualifier시내버스 알려줘',
            ),
            AiSuggestion(
              label: '온양온천·터미널',
              prompt: '아산캠퍼스에서 온양온천 가는 $qualifier시내버스 알려줘',
            ),
            AiSuggestion(
              label: '아산캠퍼스행',
              prompt: '아산캠퍼스로 오는 $qualifier시내버스 알려줘',
            ),
            AiSuggestion(
              label: '전체 시간표',
              prompt: '아산캠퍼스 $qualifier전체 시내버스 시간표 알려줘',
            ),
          ];
    final question = '$campus캠퍼스 시내버스, 어느 방면을 찾으세요?';
    return (
      clarification: AiClarification(question: question, suggestions: chips),
      step: AiThoughtStep(
        id: 'pre_clarify_city_bus',
        label: '$campus캠퍼스 시내버스 방면 확인',
        detail: chips.map((c) => c.label).join(' · '),
        status: AiThoughtStatus.done,
        elapsed: Duration.zero,
        isTool: true,
      ),
    );
  }

  // 3) 지하철 역명 미지정 역질문
  if (asksSubway) {
    if (_anyPlaceKeywordPattern.hasMatch(trimmed) ||
        lower.contains('아산') ||
        lower.contains('천안')) {
      return null;
    }
    final dirHint =
        (lower.contains('상행') ||
            lower.contains('서울') ||
            lower.contains('청량리') ||
            lower.contains('수원'))
        ? '상행'
        : ((lower.contains('하행') || lower.contains('신창')) ? '하행' : null);
    final dayHint = (lower.contains('주말') ||
            lower.contains('토요일') ||
            lower.contains('일요일'))
        ? '주말'
        : (lower.contains('평일') ? '평일' : null);
    final subParts = <String>[
      if (dayHint != null) dayHint,
      if (dirHint != null) dirHint,
      if (afterStr != null) '$afterStr 이후',
      if (beforeStr != null) '$beforeStr 이전',
      if (busKind.isNotEmpty) busKind.trim(),
    ];
    final subQualifier = subParts.isEmpty ? '' : '${subParts.join(' ')} ';
    final chips = [
      AiSuggestion(
        label: '아산역 (천안아산)',
        prompt: '아산역 ${subQualifier}1호선 지하철 시간표 알려줘',
      ),
      AiSuggestion(
        label: '천안역',
        prompt: '천안역 ${subQualifier}1호선 지하철 시간표 알려줘',
      ),
    ];
    return (
      clarification: AiClarification(
        question: '어느 역 1호선 시간표를 볼까요?',
        suggestions: chips,
      ),
      step: const AiThoughtStep(
        id: 'pre_clarify_subway',
        label: '1호선 지하철역 확인',
        detail: '아산역 · 천안역',
        status: AiThoughtStatus.done,
        elapsed: Duration.zero,
        isTool: true,
      ),
    );
  }

  return null;
}

String _formatDateLabel(DateTime target, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(target.year, target.month, target.day);
  final diff = day.difference(today).inDays;
  final md = '${target.month}월 ${target.day}일(${_weekdayKorean(target.weekday)})';
  if (diff == 0) return '오늘 · $md';
  if (diff == 1) return '내일 · $md';
  return md;
}

final RegExp _stationDirectionSuffixPattern = RegExp(
  r'\s*[\[(]\s*(?:천캠|아캠|천안|아산)방향\s*[\])]\s*$',
);

const Map<String, String> _stationLogicalNameAliases = {
  '아산캠퍼스 [출발]': '아산캠퍼스',
  '아산캠퍼스 [도착]': '아산캠퍼스',
  '천안캠퍼스 [출발]': '천안캠퍼스',
  '천안캠퍼스 [도착]': '천안캠퍼스',
  '천안 충무병원': '천안 충무병원',
  '천안 충무병원 맞은편': '천안 충무병원',
};

/// ShuttleViewModel.logicalStationName과 동일한 논리 정류장 이름 정규화.
String logicalShuttleStationName(String name) {
  final trimmed = name.trim();
  return _stationLogicalNameAliases[trimmed] ??
      trimmed
          .replaceFirst(_stationDirectionSuffixPattern, '')
          .replaceAll(RegExp(r'\s*\[(출발|도착|하차|승차)\]'), '')
          .trim();
}

/// ShuttleViewModel.logicalJourneyStations와 동일하게 같은 논리 정류장은
/// 가장 작은 stationId를 대표로 묶는다(서버 /shuttle/journeys 400 방지).
List<ShuttleStation> buildLogicalShuttleStations(
  List<ShuttleStation> stations,
) {
  final grouped = <String, ShuttleStation>{};
  for (final s in stations) {
    final logicalName = logicalShuttleStationName(s.name);
    final existing = grouped[logicalName];
    if (existing == null || s.id < existing.id) {
      grouped[logicalName] = ShuttleStation(
        id: s.id,
        name: logicalName,
        latitude: s.latitude,
        longitude: s.longitude,
        description: s.description,
        imageUrl: s.imageUrl,
      );
    }
  }
  return grouped.values.toList();
}

/// 출발지·도착지 이름으로 셔틀 구간을 직접 조회해 [AiShuttleJourneyCard]를 만든다.
/// AI 도구와 카드의 왕복 전환(⇄) 버튼이 같은 로직을 공유한다.
Future<({AiShuttleJourneyCard? card, Map<String, dynamic> payload, List<String> suggestions})>
queryShuttleJourney({
  required ShuttleRepository shuttleRepo,
  required List<ShuttleStation> rawStations,
  required String originInput,
  required String destInput,
  required String dateStr,
  required DateTime now,
  String? afterStr,
  String? beforeStr,
}) async {
  final targetDay = DateTime.tryParse(dateStr) ?? now;
  final isToday =
      targetDay.year == now.year &&
      targetDay.month == now.month &&
      targetDay.day == now.day;
  final logicalStations = buildLogicalShuttleStations(rawStations);

  final originStation = _matchShuttleStation(logicalStations, originInput);
  if (originStation == null) {
    return (
      card: null,
      suggestions: const <String>[],
      payload: {
        'matched': false,
        'reason': '출발 정류장($originInput)을 찾지 못했습니다.',
        'availableStations':
            logicalStations.take(12).map((s) => s.name).toList(),
      },
    );
  }

  final reachable = await shuttleRepo.fetchJourneyDestinations(
    originStationId: originStation.id,
    date: dateStr,
  );
  final reachableStations = reachable
      .map(
        (d) => ShuttleStation(
          id: d.stationId,
          name: logicalShuttleStationName(d.stationName),
          latitude: 0,
          longitude: 0,
        ),
      )
      .toList();

  final destStation = _matchShuttleStation(reachableStations, destInput);
  if (destStation == null) {
    final destSuggestions = reachable
        .take(6)
        .map((d) => logicalShuttleStationName(d.stationName))
        .toSet()
        .toList();
    return (
      card: null,
      suggestions: destSuggestions,
      payload: {
        'matched': false,
        'origin': originStation.name,
        'requestedDestination': destInput,
        'reason': '${originStation.name}에서 $destInput 방면 직통 셔틀을 찾지 못했습니다.',
        'reachableDestinations': destSuggestions,
      },
    );
  }

  if (destStation.id == originStation.id) {
    return (
      card: null,
      suggestions: const <String>[],
      payload: {
        'matched': false,
        'origin': originStation.name,
        'destination': destStation.name,
        'reason': '출발지와 도착지가 같습니다.',
      },
    );
  }

  final result = await shuttleRepo.fetchJourneys(
    originStationId: originStation.id,
    destinationStationId: destStation.id,
    date: dateStr,
  );

  final parsed = <({ShuttleJourney j, DateTime dep})>[];
  for (final j in result.journeys) {
    final dep = _parseClock(targetDay, j.originArrivalTime);
    if (dep != null) parsed.add((j: j, dep: dep));
  }
  parsed.sort((a, b) => a.dep.compareTo(b.dep));

  final afterDt = _parseClock(targetDay, afterStr);
  final beforeDt = _parseClock(targetDay, beforeStr);

  final filtered = parsed.where((e) {
    if (afterDt != null) {
      if (e.dep.isBefore(afterDt)) return false;
    } else if (isToday && !e.dep.isAfter(now)) {
      return false;
    }
    if (beforeDt != null && e.dep.isAfter(beforeDt)) return false;
    return true;
  }).toList();

  final cardItems = filtered.take(5).map((e) {
    final arr = _parseClock(targetDay, e.j.destinationArrivalTime);
    return AiShuttleJourneyItem(
      departureTime: _formatHm(e.dep),
      arrivalTime: arr != null ? _formatHm(arr) : e.j.destinationArrivalTime,
      routeName: e.j.routeName,
      durationMinutes: e.j.durationMinutes,
      minutesLeft: isToday && e.dep.isAfter(now)
          ? (e.dep.difference(now).inSeconds / 60).ceil().clamp(1, 9999)
          : null,
    );
  }).toList();

  final card = AiShuttleJourneyCard(
    origin: logicalShuttleStationName(result.originStationName),
    destination: logicalShuttleStationName(result.destinationStationName),
    dateLabel: _formatDateLabel(targetDay, now),
    scheduleType: result.scheduleTypeName,
    totalCount: parsed.length,
    journeys: cardItems,
    lastDeparture: parsed.isEmpty ? null : _formatHm(parsed.last.dep),
    afterTime: afterStr,
  );

  final fallbackSuggestions = parsed.isEmpty && reachable.isNotEmpty
      ? reachable
            .take(6)
            .map((d) => logicalShuttleStationName(d.stationName))
            .toSet()
            .toList()
      : const <String>[];

  return (
    card: card,
    suggestions: fallbackSuggestions,
    payload: {
      'matched': true,
      'origin': card.origin,
      'destination': card.destination,
      'date': result.date,
      'scheduleType': result.scheduleTypeName,
      'totalJourneys': parsed.length,
      'matchingCount': filtered.length,
      'firstDeparture': parsed.isEmpty ? null : _formatHm(parsed.first.dep),
      'lastDeparture': parsed.isEmpty ? null : _formatHm(parsed.last.dep),
      if (fallbackSuggestions.isNotEmpty)
        'reachableDestinations': fallbackSuggestions,
      'journeys': filtered.take(4).map((e) {
        final arr = _parseClock(targetDay, e.j.destinationArrivalTime);
        return {
          'routeName': e.j.routeName,
          'departureTime': _formatHm(e.dep),
          'arrivalTime':
              arr != null ? _formatHm(arr) : e.j.destinationArrivalTime,
          'durationMinutes': e.j.durationMinutes,
          if (isToday && e.dep.isAfter(now))
            'minutesLeft': (e.dep.difference(now).inSeconds / 60)
                .ceil()
                .clamp(1, 9999),
        };
      }).toList(),
    },
  );
}

String _resolveCampus(Object? raw) {
  final text = raw?.toString().trim() ?? '';
  if (text.contains('천안') || text.contains('천캠')) return '천안';
  if (text.contains('아산') || text.contains('아캠')) return '아산';
  if (Get.isRegistered<SettingsViewModel>()) {
    return Get.find<SettingsViewModel>().selectedCampus.value;
  }
  return '아산';
}

String _resolveStation() {
  if (Get.isRegistered<SettingsViewModel>()) {
    return Get.find<SettingsViewModel>().selectedSubwayStation.value;
  }
  return '아산';
}

/// 1호선 지하철 역명 정규화.
/// KTX 천안아산역은 1호선 아산역과 환승 연계되어 있으므로 '아산'으로 매핑한다.
String normalizeSubwayStationName(String? raw) {
  final source = (raw == null || raw.trim().isEmpty)
      ? _resolveStation()
      : raw.trim();
  final norm = _normalizePlace(source);
  if (norm.contains('천안아산') || norm.contains('ktx')) {
    return '아산';
  }
  final cleaned = source
      .replaceAll(RegExp(r'\s*[\(\[].*?[\)\]]\s*'), '')
      .trim()
      .replaceFirst(RegExp(r'역$'), '');
  return cleaned.isEmpty ? _resolveStation() : cleaned;
}

const Set<String> _supportedSubwayStations = {'아산', '천안'};

String _weekdayKorean(int weekday) {
  const days = ['월', '화', '수', '목', '금', '토', '일'];
  return days[(weekday - 1).clamp(0, 6)];
}

final RegExp _relativeDateHintPattern = RegExp(
  r'(내일|모레|글피|어제|주말|평일|월요일|화요일|수요일|목요일|금요일|토요일|일요일)',
);

/// 기본 캠퍼스·역명은 인자가 비어 있을 때 Dart 도구가 자동으로 채우므로 프롬프트에 넣지 않는다.
/// (넣으면 3B 모델이 "천안역", "천캠" 질문에도 기본값에 끌려 오탐하는 문제가 생김)
/// 상대 날짜("내일", "모레", "토요일" 등)가 포함된 질문에만 현재 날짜·시각을 짧게 붙인다.
String buildHsroTurnPrompt(
  String userMessage, {
  DateTime Function()? nowProvider,
}) {
  if (!_relativeDateHintPattern.hasMatch(userMessage)) {
    return userMessage;
  }
  final now = (nowProvider ?? DateTime.now)();
  final dateStr = DateFormat('yyyy-MM-dd').format(now);
  final timeStr = DateFormat('HH:mm').format(now);
  final weekday = _weekdayKorean(now.weekday);
  return '$userMessage\n(오늘: $dateStr($weekday) $timeStr)';
}

DateTime? _parseClock(DateTime baseDay, String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  // "오후 4시", "16시 30분", "16:00", "16:00:00" 모두 유연하게 파싱한다.
  final isPm =
      trimmed.contains('오후') || trimmed.contains('저녁') || trimmed.contains('밤');
  final isAm = trimmed.contains('오전') || trimmed.contains('아침');
  final match = RegExp(
    r'(\d{1,2})(?:[:시]\s*(\d{1,2}))?(?::(\d{1,2}))?',
  ).firstMatch(trimmed);
  if (match == null) return null;

  var hour = int.tryParse(match.group(1) ?? '');
  final minute = int.tryParse(match.group(2) ?? '0') ?? 0;
  final second = int.tryParse(match.group(3) ?? '0') ?? 0;
  if (hour == null || minute < 0 || minute > 59) return null;
  if (isPm && hour < 12) hour += 12;
  if (isAm && hour == 12) hour = 0;
  if (hour < 0 || hour > 23) return null;

  return DateTime(baseDay.year, baseDay.month, baseDay.day, hour, minute, second);
}

String _formatHm(DateTime value) => DateFormat('HH:mm').format(value);

String _formatTemp(num value) => value < 0 ? '−${value.abs()}°' : '$value°';

String _clip(String text, int maxLength) =>
    text.length <= maxLength ? text : '${text.substring(0, maxLength)}…';

String _normalizePlace(String raw) =>
    raw.toLowerCase().replaceAll(RegExp(r'[\s\(\)\[\]\-·]'), '');

/// 학생이 자주 쓰는 캠퍼스/정류장 줄임말을 공식 정류장 키워드로 확장한다.
List<String> _stationAliases(String query) {
  final norm = _normalizePlace(query);
  final candidates = <String>[norm];
  const aliasMap = <String, List<String>>{
    '아캠': ['아산캠퍼스', '아산캠'],
    '아산캠': ['아산캠퍼스'],
    '천캠': ['천안캠퍼스', '천안캠'],
    '천안캠': ['천안캠퍼스'],
    'ktx': ['천안아산역', 'ktx', '아산역'],
    'ktx역': ['천안아산역', 'ktx', '아산역'],
    '천안아산': ['천안아산역', 'ktx', '아산역'],
    '천안아산역': ['천안아산역', 'ktx', '아산역'],
    '아산역': ['천안아산역', '아산역', 'ktx'],
    '터미널': ['터미널', '천안터미널', '종합터미널'],
    '천안터미널': ['천안터미널', '터미널'],
    '온양': ['온양온천', '온양'],
    '온양온천': ['온양온천역', '온양온천', '온양'],
    '온양온천역': ['온양온천역', '온양온천'],
    '천안역': ['천안역'],
    '배방': ['배방역', '배방'],
    '배방역': ['배방역', '배방'],
    '탕정': ['탕정역', '탕정', '지중해마을'],
  };

  aliasMap.forEach((key, values) {
    if (norm == key || norm.contains(key)) {
      candidates.addAll(values.map(_normalizePlace));
    }
  });
  return candidates.toSet().toList();
}

ShuttleStation? _matchShuttleStation(
  List<ShuttleStation> stations,
  String query, {
  bool preferDeparture = false,
}) {
  final aliases = _stationAliases(query);
  ShuttleStation? best;
  var bestScore = 0;

  for (final station in stations) {
    final nameNorm = _normalizePlace(station.name);
    var score = 0;
    for (var i = 0; i < aliases.length; i++) {
      final alias = aliases[i];
      if (alias.isEmpty) continue;
      if (nameNorm == alias) {
        score = i == 0 ? 100 : 90;
        break;
      }
      if (nameNorm.contains(alias)) {
        final candidateScore = i == 0 ? 75 : 65;
        if (candidateScore > score) score = candidateScore;
      } else if (alias.contains(nameNorm) && nameNorm.length >= 2) {
        if (50 > score) score = 50;
      }
    }
    if (score > 0 && preferDeparture && station.name.contains('출발')) {
      score += 5;
    }
    if (score > bestScore) {
      bestScore = score;
      best = station;
    }
  }
  return best;
}

/// 시내버스 노선별 주요 경유지 키워드 (목적지 검색 보조용)
const Map<String, List<String>> _cityBusKnownStops = {
  '순환5': ['천안아산역', '아산역', 'ktx', '배방', '배방역', '탕정', '지중해마을'],
  '1000': ['천안아산역', '아산역', 'ktx', '탕정', '탕정역', '지중해마을'],
  '810': ['배방', '온양', '온양온천', '온양온천역', '아산터미널', '터미널'],
  '820': ['배방', '온양', '온양온천', '온양온천역', '아산터미널', '터미널'],
  '821': ['배방', '온양', '온양온천', '온양온천역', '아산터미널', '터미널'],
  '822': ['배방', '온양', '온양온천', '온양온천역', '아산터미널', '터미널'],
  '24': ['천안터미널', '터미널', '천안역', '차암'],
  '81': ['천안터미널', '터미널', '두정동', '두정역', '동우아파트'],
};

bool _cityBusMatchesDestination(
  String routeNumber,
  String endpoint,
  String destinationQuery,
) {
  final aliases = _stationAliases(destinationQuery);
  final endpointNorm = _normalizePlace(endpoint);
  final stops = (_cityBusKnownStops[routeNumber] ?? const [])
      .map(_normalizePlace)
      .toList();

  for (final alias in aliases) {
    if (alias.isEmpty) continue;
    if (endpointNorm.contains(alias)) return true;
    if (stops.any((s) => s.contains(alias) || alias.contains(s))) return true;
  }
  return false;
}

/// 호통 온디바이스 AI 핵심 도구 5종.
/// 온디바이스 3B 모델의 Tool Calling 정확도를 높이기 위해 스키마를 5개로 압축했다.
/// 추후 택시팟 매칭이 다시 열리면 여기에 택시팟 도구를 추가한다.
List<LocalAiTool> buildHsroAiTools({
  ShuttleRepository? shuttleRepository,
  SubwayRepository? subwayRepository,
  WeatherRepository? weatherRepository,
  NoticeRepository? noticeRepository,
  Future<Map<String, dynamic>> Function()? busTimesLoader,
  DateTime Function()? nowProvider,
  AiThoughtStepCallback? onStep,
  AiInfoCardCallback? onCard,
  AiSuggestionsCallback? onSuggestions,
  AiClarificationCallback? onClarification,
}) {
  final shuttleRepo = shuttleRepository ?? ShuttleRepository();
  final subwayRepo = subwayRepository ?? SubwayRepository();
  final weatherRepo = weatherRepository ?? WeatherRepository();
  final noticeRepo = noticeRepository ?? NoticeRepository();
  final loadBusTimes = busTimesLoader ?? BusTimesLoader.loadBusTimes;
  final nowFn = nowProvider ?? DateTime.now;

  final routeNameCache = <int, String>{};
  List<ShuttleStation>? stationsCache;
  var traceSeq = 0;

  Future<List<ShuttleStation>> getStations() async {
    return stationsCache ??= await shuttleRepo.fetchStations();
  }

  const prettyJson = JsonEncoder.withIndent('  ');

  Future<Map<String, dynamic>> runTraced({
    required String toolName,
    required Map<String, dynamic> arguments,
    required String runningLabel,
    required String doneLabel,
    String? runningDetail,
    required Future<Map<String, dynamic>> Function() action,
    String? Function(Map<String, dynamic> result)? detailBuilder,
  }) async {
    final id = 'tool_${++traceSeq}';
    final sw = Stopwatch()..start();
    final debugInput = '$toolName(\n${prettyJson.convert(arguments)}\n)';
    if (kDebugMode) {
      debugPrint('[HsroAI] tool call -> $toolName($arguments)');
    }
    onStep?.call(
      AiThoughtStep(
        id: id,
        label: runningLabel,
        detail: runningDetail,
        status: AiThoughtStatus.running,
        isTool: true,
        debugInput: debugInput,
      ),
    );
    try {
      final result = await action();
      sw.stop();
      final hasError = result['error'] != null;
      onStep?.call(
        AiThoughtStep(
          id: id,
          label: hasError ? '$doneLabel 실패' : doneLabel,
          status: hasError ? AiThoughtStatus.failed : AiThoughtStatus.done,
          detail: hasError
              ? result['error']?.toString()
              : detailBuilder?.call(result),
          elapsed: sw.elapsed,
          isTool: true,
          debugInput: debugInput,
          debugOutput: prettyJson.convert(result),
        ),
      );
      return result;
    } catch (e) {
      sw.stop();
      final errMap = {'error': '$doneLabel 중 오류가 발생했습니다: $e'};
      onStep?.call(
        AiThoughtStep(
          id: id,
          label: '$doneLabel 실패',
          status: AiThoughtStatus.failed,
          detail: e.toString(),
          elapsed: sw.elapsed,
          isTool: true,
          debugInput: debugInput,
          debugOutput: prettyJson.convert(errMap),
        ),
      );
      return errMap;
    }
  }

  return [
    LocalAiTool(
      name: 'get_shuttle',
      description:
          'Get shuttle bus schedules. Pass destination to search point-to-point journeys (e.g. 천캠, 아캠, KTX, 천안아산역, 터미널, 온양), or omit destination for all campus departures. Supports date and 24h afterTime/beforeTime.',
      parameters: const [
        ToolParameter(
          name: 'origin',
          type: ToolArgumentType.string,
          description:
              'Origin station name. ALWAYS specify when user says "A에서 B 가는..." (e.g. 천안아산역, 천안역, 천안캠퍼스). Omit only when departing from the default campus.',
          optional: true,
        ),
        ToolParameter(
          name: 'destination',
          type: ToolArgumentType.string,
          description:
              'Destination station/place name if user wants to go somewhere (e.g. 아산캠퍼스, 천안캠퍼스, 천안아산역, KTX, 천안역, 터미널).',
          optional: true,
        ),
        ToolParameter(
          name: 'date',
          type: ToolArgumentType.string,
          description: 'Date yyyy-MM-dd. Omit for today.',
          optional: true,
        ),
        ToolParameter(
          name: 'afterTime',
          type: ToolArgumentType.string,
          description: '24h time HH:mm (e.g. 16:00). Omit for current time.',
          optional: true,
        ),
        ToolParameter(
          name: 'beforeTime',
          type: ToolArgumentType.string,
          description: '24h time HH:mm (e.g. 19:00).',
          optional: true,
        ),
      ],
      onCall: (arguments) {
        final now = nowFn();
        final originInput = _argString(arguments, 'origin');
        final rawDestInput = _argString(arguments, 'destination');
        final showAll = _isShowAllKeyword(rawDestInput);
        final destInput = showAll ? null : rawDestInput;
        final campus = _resolveCampus(originInput);
        final dateStr =
            _argString(arguments, 'date') ?? DateFormat('yyyy-MM-dd').format(now);
        final afterStr = _argString(arguments, 'afterTime');
        final beforeStr = _argString(arguments, 'beforeTime');
        final timeHint = [
          if (afterStr != null && afterStr.isNotEmpty) '$afterStr 이후',
          if (beforeStr != null && beforeStr.isNotEmpty) '$beforeStr 이전',
        ].join(' · ');

        // 목적지가 있으면 구간 검색(fetchJourneys)으로 처리한다.
        if (destInput != null && destInput.isNotEmpty) {
          final originDisplay =
              (originInput == null || originInput.isEmpty)
                  ? '$campus캠퍼스'
                  : originInput;
          return runTraced(
            toolName: 'get_shuttle',
            arguments: arguments,
            runningLabel: '셔틀 구간 검색 중',
            runningDetail:
                '$originDisplay → $destInput${timeHint.isEmpty ? '' : ' ($timeHint)'}',
            doneLabel: '셔틀 구간 검색 확인',
            action: () async {
              final stations = await getStations();
              final res = await queryShuttleJourney(
                shuttleRepo: shuttleRepo,
                rawStations: stations,
                originInput: originDisplay,
                destInput: destInput,
                dateStr: dateStr,
                now: now,
                afterStr: afterStr,
                beforeStr: beforeStr,
              );
              if (res.card != null) onCard?.call(res.card!);
              if (res.suggestions.isNotEmpty) {
                final resolvedOrigin =
                    res.payload['origin']?.toString() ?? originDisplay;
                final prioritized = _prioritizeShuttleDestinations(
                  res.suggestions,
                  excludeOrigin: resolvedOrigin,
                  limit: 5,
                );
                final chips = _buildShuttleDestinationSuggestions(
                  originName: resolvedOrigin,
                  destinations: prioritized,
                  dateStr: dateStr,
                  now: now,
                  afterStr: afterStr,
                  beforeStr: beforeStr,
                  includeShowAll: false,
                );
                if (res.card == null) {
                  final question =
                      '$resolvedOrigin에서 $destInput 방면 직통 셔틀이 없어요. 아래 목적지 중 어디로 가세요?';
                  onClarification?.call(
                    AiClarification(question: question, suggestions: chips),
                  );
                } else {
                  onSuggestions?.call(chips);
                }
              }
              return res.payload;
            },
            detailBuilder: (r) {
              if (r['matched'] != true) {
                return r['reason']?.toString() ?? '정류장 매칭 실패';
              }
              final routeLabel = '${r['origin']} → ${r['destination']}';
              final list = (r['journeys'] as List?) ?? const [];
              if (list.isEmpty) {
                final last = r['lastDeparture'];
                return last == null
                    ? '$routeLabel · 직통 운행 없음'
                    : '$routeLabel · 조건에 맞는 편 없음 (막차 $last)';
              }
              final first = list.first as Map;
              return '$routeLabel · ${first['departureTime']}→${first['arrivalTime']} (${first['durationMinutes']}분) 등 ${r['matchingCount']}편';
            },
          );
        }

        // 목적지가 없으면 캠퍼스 기점 전체 셔틀 시간표를 조회한다.
        final filterDesc = [
          dateStr,
          if (timeHint.isNotEmpty) timeHint,
        ].join(' · ');

        return runTraced(
          toolName: 'get_shuttle',
          arguments: arguments,
          runningLabel: '$campus캠퍼스 셔틀 시간표 조회 중',
          runningDetail: '$filterDesc 기준',
          doneLabel: '$campus캠퍼스 셔틀 시간표 확인',
          action: () async {
            final targetDay = DateTime.tryParse(dateStr) ?? now;
            final isToday =
                targetDay.year == now.year &&
                targetDay.month == now.month &&
                targetDay.day == now.day;
            final stationId = campus == '천안' ? 14 : 1;

            final data = await shuttleRepo.fetchStationSchedulesByDate(
              stationId: stationId,
              date: dateStr,
            );
            final scheduleType =
                (data['schedule_type_name'] ?? data['schedule_type'] ?? '')
                    .toString();
            final rawSchedules = (data['schedules'] as List?) ?? const [];

            if (rawSchedules.isEmpty) {
              return {
                'campus': campus,
                'date': dateStr,
                'scheduleType': scheduleType,
                'operated': false,
                'upcoming': const [],
              };
            }

            final parsed = <({int routeId, DateTime dt})>[];
            final lastPerRoute = <int, DateTime>{};
            for (final item in rawSchedules) {
              if (item is! Map) continue;
              final routeId = (item['route_id'] as num?)?.toInt();
              final timeStr = item['arrival_time']?.toString();
              if (routeId == null || timeStr == null) continue;
              final dt = _parseClock(targetDay, timeStr);
              if (dt == null) continue;
              parsed.add((routeId: routeId, dt: dt));
              final prevLast = lastPerRoute[routeId];
              if (prevLast == null || prevLast.isBefore(dt)) {
                lastPerRoute[routeId] = dt;
              }
            }
            parsed.sort((a, b) => a.dt.compareTo(b.dt));

            final afterDt = _parseClock(targetDay, afterStr);
            final beforeDt = _parseClock(targetDay, beforeStr);

            final filtered = parsed.where((e) {
              if (afterDt != null) {
                if (e.dt.isBefore(afterDt)) return false;
              } else if (isToday && !e.dt.isAfter(now)) {
                return false;
              }
              if (beforeDt != null && e.dt.isAfter(beforeDt)) return false;
              return true;
            }).toList();

            final slice = filtered.take(4).toList();
            for (final entry in slice) {
              if (!routeNameCache.containsKey(entry.routeId)) {
                try {
                  final name = await shuttleRepo.fetchRouteName(entry.routeId);
                  routeNameCache[entry.routeId] = name ?? '노선 ${entry.routeId}';
                } catch (_) {
                  routeNameCache[entry.routeId] = '노선 ${entry.routeId}';
                }
              }
            }

            onCard?.call(
              AiShuttleDeparturesCard(
                campus: campus,
                dateLabel: _formatDateLabel(targetDay, now),
                scheduleType: scheduleType,
                totalCount: parsed.length,
                lastDeparture:
                    parsed.isEmpty ? null : _formatHm(parsed.last.dt),
                afterTime: afterStr,
                departures: slice
                    .take(5)
                    .map(
                      (e) => AiShuttleDepartureItem(
                        departureTime: _formatHm(e.dt),
                        routeName:
                            routeNameCache[e.routeId] ?? '노선 ${e.routeId}',
                        minutesLeft: isToday && e.dt.isAfter(now)
                            ? (e.dt.difference(now).inSeconds / 60)
                                .ceil()
                                .clamp(1, 9999)
                            : null,
                        isLastBus: lastPerRoute[e.routeId] == e.dt,
                      ),
                    )
                    .toList(),
              ),
            );

            return {
              'campus': campus,
              'date': dateStr,
              'scheduleType': scheduleType,
              'operated': true,
              'serviceEnded':
                  isToday &&
                  afterDt == null &&
                  beforeDt == null &&
                  filtered.isEmpty,
              'totalCount': parsed.length,
              'matchingCount': filtered.length,
              'firstDeparture':
                  parsed.isEmpty ? null : _formatHm(parsed.first.dt),
              'lastDeparture': parsed.isEmpty ? null : _formatHm(parsed.last.dt),
              'upcoming': slice
                  .map(
                    (e) => {
                      'routeName':
                          routeNameCache[e.routeId] ?? '노선 ${e.routeId}',
                      'departureTime': _formatHm(e.dt),
                      if (isToday && e.dt.isAfter(now))
                        'minutesLeft': (e.dt.difference(now).inSeconds / 60)
                            .ceil()
                            .clamp(1, 9999),
                      'isLastBus': lastPerRoute[e.routeId] == e.dt,
                    },
                  )
                  .toList(),
            };
          },
          detailBuilder: (r) {
            final type = (r['scheduleType'] ?? '').toString();
            final prefix = type.isNotEmpty ? '$type 시간표 · ' : '';
            if (r['operated'] == false) return '$prefix운행 없음';
            final list = (r['upcoming'] as List?) ?? const [];
            if (list.isEmpty) {
              return '$prefix해당 시간 편 없음 (막차 ${r['lastDeparture'] ?? '-'})';
            }
            final preview = list
                .take(2)
                .map((e) {
                  final m = e as Map;
                  return '${m['departureTime']}(${m['routeName']})';
                })
                .join(', ');
            return '$prefix$preview · ${r['matchingCount']}편';
          },
        );
      },
    ),
    LocalAiTool(
      name: 'get_city_bus',
      description:
          'Get city bus departures (아산: 순환5/1000/810~822, 천안: 24/81). Supports destination filter and 24h afterTime/beforeTime.',
      parameters: const [
        ToolParameter(
          name: 'campus',
          type: ToolArgumentType.string,
          description: '아산 or 천안. Omit for current campus.',
          optional: true,
        ),
        ToolParameter(
          name: 'origin',
          type: ToolArgumentType.string,
          description:
              'Optional origin when heading TO campus (e.g. 천안아산역, KTX, 터미널).',
          optional: true,
        ),
        ToolParameter(
          name: 'destination',
          type: ToolArgumentType.string,
          description:
              'Destination keyword (e.g. 천안아산역, KTX, 천안역, 터미널, 온양, 아산캠퍼스, 천안캠퍼스).',
          optional: true,
        ),
        ToolParameter(
          name: 'afterTime',
          type: ToolArgumentType.string,
          description: '24h time HH:mm (e.g. 16:00). Omit for current time.',
          optional: true,
        ),
        ToolParameter(
          name: 'beforeTime',
          type: ToolArgumentType.string,
          description: '24h time HH:mm (e.g. 19:00).',
          optional: true,
        ),
      ],
      onCall: (arguments) {
        final campus = _resolveCampus(arguments['campus']);
        final originFilter = _argString(arguments, 'origin');
        final rawDestination = _argString(arguments, 'destination');
        final destination =
            _isShowAllKeyword(rawDestination) ? null : rawDestination;
        final afterStr = _argString(arguments, 'afterTime');
        final beforeStr = _argString(arguments, 'beforeTime');

        final destNorm = _normalizePlace(destination ?? '');
        final headingToCampus =
            destNorm.contains('호서') ||
            destNorm.contains('아산캠') ||
            destNorm.contains('아캠') ||
            destNorm.contains('천안캠') ||
            destNorm.contains('천캠') ||
            destNorm.contains('학교');
        final targetCampus = destNorm.contains('천안캠') || destNorm.contains('천캠')
            ? '천안'
            : (destNorm.contains('아산캠') || destNorm.contains('아캠')
                  ? '아산'
                  : campus);
        final campusStopName = targetCampus == '천안' ? '각원사 회차지' : '호서대학교 기점';
        final filterDetail = [
          headingToCampus ? '$targetCampus캠퍼스 방면' : campusStopName,
          if (originFilter != null && originFilter.isNotEmpty)
            '$originFilter 출발',
          if (!headingToCampus && destination != null && destination.isNotEmpty)
            '$destination 방면',
          if (afterStr != null && afterStr.isNotEmpty) '$afterStr 이후',
          if (beforeStr != null && beforeStr.isNotEmpty) '$beforeStr 이전',
        ].join(' · ');

        return runTraced(
          toolName: 'get_city_bus',
          arguments: arguments,
          runningLabel: '$targetCampus캠퍼스 시내버스 시간표 조회 중',
          runningDetail: filterDetail,
          doneLabel: '$targetCampus캠퍼스 시내버스 시간표 확인',
          action: () async {
            final now = nowFn();
            final today = DateTime(now.year, now.month, now.day);
            final busData = await loadBusTimes();
            final lastPerRoute = lastBusTimeByRoute(busData, today);
            final afterDt = _parseClock(today, afterStr);
            final beforeDt = _parseClock(today, beforeStr);

            final allMatches = <({DateTime dt, Map<String, dynamic> map})>[];
            final filtered = <({DateTime dt, Map<String, dynamic> map})>[];
            final nextPerRoute = <String, DateTime>{};
            final lastByRouteNumber = <String, DateTime>{};

            busData.forEach((routeKey, routeData) {
              if (routeKey == 'version' || routeData is! Map) return;
              final startPlace = routeData['출발지']?.toString() ?? '';
              final endpoint = routeData['종점']?.toString() ?? '';
              final routeNumber = routeKey.split('_')[0];

              if (headingToCampus) {
                final isToTargetCampus = targetCampus == '천안'
                    ? endpoint == '각원사 회차지'
                    : endpoint.contains('호서대학교');
                if (!isToTargetCampus) return;
                if (originFilter != null &&
                    originFilter.isNotEmpty &&
                    !_cityBusMatchesDestination(
                      routeNumber,
                      startPlace,
                      originFilter,
                    )) {
                  return;
                }
              } else {
                if (startPlace != campusStopName) return;
                if (destination != null &&
                    destination.isNotEmpty &&
                    !_cityBusMatchesDestination(
                      routeNumber,
                      endpoint,
                      destination,
                    )) {
                  return;
                }
              }

              final timeList = (routeData['시간표'] as List?) ?? const [];
              for (final rawTime in timeList) {
                final dt = _parseClock(today, rawTime.toString());
                if (dt == null) continue;

                final prevLast = lastByRouteNumber[routeNumber];
                if (prevLast == null || prevLast.isBefore(dt)) {
                  lastByRouteNumber[routeNumber] = dt;
                }

                final entry = {
                  'routeName': routeNumber,
                  'origin': startPlace,
                  'destination': endpoint,
                  'departureTime': _formatHm(dt),
                  if (dt.isAfter(now))
                    'minutesLeft': (dt.difference(now).inSeconds / 60)
                        .ceil()
                        .clamp(1, 9999),
                  'isLastBus': lastPerRoute[routeKey] == dt,
                };
                allMatches.add((dt: dt, map: entry));

                if (afterDt != null) {
                  if (dt.isBefore(afterDt)) continue;
                } else if (!dt.isAfter(now)) {
                  continue;
                }
                if (beforeDt != null && dt.isAfter(beforeDt)) continue;

                final prevNext = nextPerRoute[routeNumber];
                if (prevNext == null || dt.isBefore(prevNext)) {
                  nextPerRoute[routeNumber] = dt;
                }
                filtered.add((dt: dt, map: entry));
              }
            });

            allMatches.sort((a, b) => a.dt.compareTo(b.dt));
            filtered.sort((a, b) => a.dt.compareTo(b.dt));

            final realtime = <Map<String, dynamic>>[];
            if (targetCampus == '천안' &&
                Get.isRegistered<UpcomingDepartureViewModel>()) {
              final vm = Get.find<UpcomingDepartureViewModel>();
              for (final b in vm.ceRealtimeBuses) {
                realtime.add({
                  'routeName': b.routeName,
                  'destination': b.destination,
                  'status': b.departureTime.toString(),
                });
              }
            }

            if (filtered.isNotEmpty) {
              onCard?.call(
                AiCityBusCard(
                  campus: targetCampus,
                  departureOrigin: headingToCampus
                      ? (originFilter?.isNotEmpty == true
                            ? originFilter!
                            : '시내 출발')
                      : campusStopName,
                  destinationFilter: headingToCampus
                      ? '$targetCampus캠퍼스'
                      : destination,
                  lastDeparture: allMatches.isEmpty
                      ? null
                      : _formatHm(allMatches.last.dt),
                  realtimeCount: realtime.length,
                  departures: filtered
                      .take(5)
                      .map(
                        (e) => AiCityBusItem(
                          routeName: e.map['routeName'] as String,
                          destination: e.map['destination'] as String,
                          departureTime: e.map['departureTime'] as String,
                          minutesLeft: e.map['minutesLeft'] as int?,
                          isLastBus: e.map['isLastBus'] == true,
                        ),
                      )
                      .toList(),
                ),
              );
            }

            return {
              'campus': targetCampus,
              'direction': headingToCampus ? '캠퍼스행' : '캠퍼스 출발',
              if (destination != null && destination.isNotEmpty)
                'destinationFilter': destination,
              'serviceEnded':
                  afterDt == null && beforeDt == null && filtered.isEmpty,
              'matchingCount': filtered.length,
              'firstDeparture':
                  allMatches.isEmpty ? null : _formatHm(allMatches.first.dt),
              'lastDeparture':
                  allMatches.isEmpty ? null : _formatHm(allMatches.last.dt),
              'nextByRoute':
                  nextPerRoute.map((k, v) => MapEntry(k, _formatHm(v))),
              'lastByRoute':
                  lastByRouteNumber.map((k, v) => MapEntry(k, _formatHm(v))),
              'upcoming': filtered.take(4).map((e) => e.map).toList(),
              if (realtime.isNotEmpty) 'realtimeApproachingCampus': realtime,
            };
          },
          detailBuilder: (r) {
            final nextByRoute = r['nextByRoute'] as Map?;
            if (nextByRoute == null || nextByRoute.isEmpty) {
              return '해당 조건 버스 없음 (막차 ${r['lastDeparture'] ?? '-'})';
            }
            final parts = <String>[
              nextByRoute.entries
                  .take(3)
                  .map((e) => '${e.key} ${e.value}')
                  .join(', '),
            ];
            final rt = r['realtimeApproachingCampus'] as List?;
            if (rt != null && rt.isNotEmpty) {
              parts.add('실시간 접근 ${rt.length}대');
            }
            return parts.join(' · ');
          },
        );
      },
    ),
    LocalAiTool(
      name: 'get_subway',
      description:
          'Get Line 1 subway schedule for 아산 or 천안 station only. Supports direction (상행/하행) and 24h afterTime/beforeTime.',
      parameters: const [
        ToolParameter(
          name: 'stationName',
          type: ToolArgumentType.string,
          description:
              'Station name: 아산 or 천안 only (천안아산역/KTX maps to 아산). Omit for selected station.',
          optional: true,
        ),
        ToolParameter(
          name: 'direction',
          type: ToolArgumentType.string,
          description: '상행 (서울 방면) or 하행 (신창 방면).',
          optional: true,
        ),
        ToolParameter(
          name: 'dayType',
          type: ToolArgumentType.string,
          description: '평일 or 주말. Omit for today.',
          optional: true,
        ),
        ToolParameter(
          name: 'afterTime',
          type: ToolArgumentType.string,
          description: '24h time HH:mm (e.g. 16:00). Omit for current time.',
          optional: true,
        ),
        ToolParameter(
          name: 'beforeTime',
          type: ToolArgumentType.string,
          description: '24h time HH:mm (e.g. 19:00).',
          optional: true,
        ),
      ],
      onCall: (arguments) {
        final now = nowFn();
        final rawStation = _argString(arguments, 'stationName');
        final station = normalizeSubwayStationName(rawStation);
        final rawNorm = _normalizePlace(rawStation ?? '');
        final mappedFromCheonanAsan =
            rawNorm.contains('천안아산') || rawNorm.contains('ktx');
        final rawDayType = _argString(arguments, 'dayType');
        final dayType = (rawDayType == '평일' || rawDayType == '주말')
            ? rawDayType!
            : (now.weekday >= DateTime.saturday ? '주말' : '평일');
        final rawDirection = _argString(arguments, 'direction') ?? '';
        final afterStr = _argString(arguments, 'afterTime');
        final beforeStr = _argString(arguments, 'beforeTime');

        final wantUp =
            rawDirection.contains('상행') ||
            rawDirection.contains('서울') ||
            rawDirection.contains('청량리') ||
            rawDirection.contains('광운대') ||
            rawDirection.contains('수원');
        final wantDown =
            rawDirection.contains('하행') ||
            rawDirection.contains('신창') ||
            rawDirection.contains('온양');

        return runTraced(
          toolName: 'get_subway',
          arguments: arguments,
          runningLabel: '$station역 1호선 시간표 조회 중',
          runningDetail: [
            if (mappedFromCheonanAsan) '천안아산역 → 아산역(1호선)',
            '$dayType 기준',
            if (rawDirection.isNotEmpty) rawDirection,
            if (afterStr != null && afterStr.isNotEmpty) '$afterStr 이후',
          ].join(' · '),
          doneLabel: '$station역 1호선 시간표 확인',
          action: () async {
            if (!_supportedSubwayStations.contains(station)) {
              onSuggestions?.call(const [
                AiSuggestion(
                  label: '아산역 (천안아산)',
                  prompt: '아산역 1호선 지하철 시간표 알려줘',
                ),
                AiSuggestion(
                  label: '천안역',
                  prompt: '천안역 1호선 지하철 시간표 알려줘',
                ),
              ]);
              return {
                'supported': false,
                'requestedStation': rawStation ?? station,
                'supportedStations': const ['아산', '천안'],
                'message': '1호선 시간표는 아산역(천안아산)과 천안역만 조회할 수 있어요.',
              };
            }
            final schedule = await subwayRepo.fetchSchedule(station, dayType);
            final afterDt = _parseClock(now, afterStr);
            final beforeDt = _parseClock(now, beforeStr);
            final directions = <String, List<Map<String, dynamic>>>{};

            schedule.timetable.forEach((direction, items) {
              final isUpDir =
                  direction.contains('상행') ||
                  direction.toLowerCase().contains('up');
              if (wantUp && !wantDown && !isUpDir) return;
              if (wantDown && !wantUp && isUpDir) return;

              final upcoming = <({DateTime dt, Map<String, dynamic> map})>[];
              for (final item in items) {
                final dt = _parseClock(now, item.departureTime);
                if (dt == null) continue;
                if (afterDt != null) {
                  if (dt.isBefore(afterDt)) continue;
                } else if (!dt.isAfter(now)) {
                  continue;
                }
                if (beforeDt != null && dt.isAfter(beforeDt)) continue;

                upcoming.add((
                  dt: dt,
                  map: {
                    'departureTime': _formatHm(dt),
                    'destination': item.arrivalStation,
                    'isExpress': item.isExpress,
                    if (dt.isAfter(now))
                      'minutesLeft': (dt.difference(now).inSeconds / 60)
                          .ceil()
                          .clamp(1, 9999),
                  },
                ));
              }
              upcoming.sort((a, b) => a.dt.compareTo(b.dt));
              directions[direction] =
                  upcoming.take(3).map((e) => e.map).toList();
            });

            final cardByDir = <String, List<AiSubwayTrainItem>>{};
            directions.forEach((dir, list) {
              cardByDir[dir] = list
                  .take(3)
                  .map(
                    (m) => AiSubwayTrainItem(
                      departureTime: m['departureTime'] as String,
                      destination: m['destination'] as String,
                      isExpress: m['isExpress'] == true,
                      minutesLeft: m['minutesLeft'] as int?,
                    ),
                  )
                  .toList();
            });
            onCard?.call(
              AiSubwayCard(
                stationName: schedule.stationName,
                dayType: schedule.dayType,
                trainsByDirection: cardByDir,
              ),
            );

            return {
              'station': schedule.stationName,
              if (mappedFromCheonanAsan)
                'note': '천안아산역(KTX)과 연결된 1호선 역은 아산역입니다.',
              'dayType': schedule.dayType,
              'upcomingByDirection': directions,
            };
          },
          detailBuilder: (r) {
            if (r['supported'] == false) {
              return '${r['requestedStation']} · 아산역·천안역만 조회 가능';
            }
            final byDir = r['upcomingByDirection'] as Map?;
            if (byDir == null || byDir.isEmpty) {
              return '${r['station']}역 (${r['dayType']})';
            }
            final summary = byDir.entries
                .where((e) => e.value is List && (e.value as List).isNotEmpty)
                .take(2)
                .map((e) {
                  final first = (e.value as List).first as Map;
                  return '${e.key} ${first['departureTime']}(${first['destination']})';
                })
                .join(' · ');
            return summary.isEmpty ? '${r['station']}역 · 조건에 맞는 열차 없음' : summary;
          },
        );
      },
    ),
    LocalAiTool(
      name: 'get_weather',
      description:
          'Get current weather, 8-hour hourly forecast, and 3-day daily forecast for a campus (아산 or 천안).',
      parameters: const [
        ToolParameter(
          name: 'campus',
          type: ToolArgumentType.string,
          description: '아산 or 천안. Omit for current campus.',
          optional: true,
        ),
      ],
      onCall: (arguments) {
        final campus = _resolveCampus(arguments['campus']);
        return runTraced(
          toolName: 'get_weather',
          arguments: arguments,
          runningLabel: '$campus캠퍼스 날씨 예보 조회 중',
          runningDetail: '현재 날씨 · 시간별 · 일별 예보 확인',
          doneLabel: '$campus캠퍼스 날씨 예보 확인',
          action: () async {
            final forecast = await weatherRepo.fetchForecast(campus);
            if (forecast != null && forecast.available) {
              final current = forecast.current;
              final today = forecast.daily.isEmpty ? null : forecast.daily.first;
              final nextHour =
                  forecast.hourly.isEmpty ? null : forecast.hourly.first;
              if (current != null) {
                onCard?.call(
                  AiWeatherCard(
                    campus: campus,
                    temperature: current.temperature,
                    condition: current.condition,
                    isDay: current.isDay,
                    minTemp: today?.minTemperature,
                    maxTemp: today?.maxTemperature,
                    humidity: current.humidity,
                    windSpeed: current.windSpeed,
                    rainProbability: nextHour?.precipitationProbability,
                  ),
                );
              }
              return {
                'campus': campus,
                'available': true,
                if (current != null)
                  'current': {
                    'temperatureCelsius': current.temperature,
                    'condition': current.condition.label,
                    'humidityPercent': current.humidity,
                    'windSpeedMs': current.windSpeed,
                    'isDay': current.isDay,
                  },
                'hourlyNext4': forecast.hourly
                    .take(4)
                    .map(
                      (h) => {
                        'time': _formatHm(h.time.toLocal()),
                        'temp': h.temperature,
                        'cond': h.condition.label,
                        if (h.precipitationProbability != null)
                          'rainProb': h.precipitationProbability,
                        if (h.rainText != null) 'rain': h.rainText,
                        if (h.snowText != null) 'snow': h.snowText,
                      },
                    )
                    .toList(),
                'dailyNext3': forecast.daily
                    .take(3)
                    .map(
                      (d) => {
                        'date': DateFormat('MM-dd').format(d.date),
                        'min': d.minTemperature,
                        'max': d.maxTemperature,
                        'am': d.amCondition.label,
                        'pm': d.pmCondition.label,
                        if (d.amProbability != null) 'amRain': d.amProbability,
                        if (d.pmProbability != null) 'pmRain': d.pmProbability,
                      },
                    )
                    .toList(),
              };
            }

            if (Get.isRegistered<WeatherViewModel>()) {
              final weather = Get.find<WeatherViewModel>().visible.value;
              if (weather != null && weather.available) {
                onCard?.call(
                  AiWeatherCard(
                    campus: campus,
                    temperature: weather.temperature,
                    condition: weather.displayCondition,
                    isDay: weather.isDay,
                    message: weather.displayMessage,
                  ),
                );
                return {
                  'campus': campus,
                  'available': true,
                  'current': {
                    'temperatureCelsius': weather.temperature,
                    'condition': weather.displayCondition.label,
                    'message': weather.displayMessage,
                  },
                };
              }
            }
            return {'campus': campus, 'available': false};
          },
          detailBuilder: (r) {
            final current = r['current'];
            final hourly = r['hourlyNext4'] as List?;
            final daily = r['dailyNext3'] as List?;
            final parts = <String>[];
            if (current is Map && current['temperatureCelsius'] is num) {
              parts.add(
                '현재 ${_formatTemp(current['temperatureCelsius'] as num)} ${current['condition'] ?? ''}'.trim(),
              );
            }
            if (hourly != null && hourly.isNotEmpty) {
              parts.add('시간별 ${hourly.length}시간');
            }
            if (daily != null && daily.isNotEmpty) {
              parts.add('일별 ${daily.length}일');
            }
            return parts.isEmpty
                ? (r['available'] == true ? '예보 확인' : '날씨 정보 없음')
                : parts.join(' · ');
          },
        );
      },
    ),
    LocalAiTool(
      name: 'get_notices',
      description: 'Get recent campus/shuttle/bus notices. Optional keyword filter.',
      parameters: const [
        ToolParameter(
          name: 'keyword',
          type: ToolArgumentType.string,
          description: 'Optional search keyword (e.g. 방학, 1000번, 셔틀).',
          optional: true,
        ),
        ToolParameter(
          name: 'limit',
          type: ToolArgumentType.integer,
          description: 'Number of notices (1-5, default 3).',
          optional: true,
        ),
      ],
      onCall: (arguments) {
        final limit = ((arguments['limit'] as num?)?.toInt() ?? 3).clamp(1, 5);
        final keyword = (arguments['keyword'] as String?)?.trim() ?? '';
        return runTraced(
          toolName: 'get_notices',
          arguments: arguments,
          runningLabel: keyword.isEmpty ? '최근 공지사항 조회 중' : '"$keyword" 공지 검색 중',
          runningDetail: keyword.isEmpty ? '최신 $limit건 확인' : '제목·본문 검색',
          doneLabel: keyword.isEmpty ? '최근 공지사항 확인' : '"$keyword" 공지 검색 확인',
          action: () async {
            List<Notice> list = const [];
            String Function(String) typeNameOf = (type) => type;

            if (Get.isRegistered<NoticeViewModel>()) {
              final vm = Get.find<NoticeViewModel>();
              typeNameOf = vm.getNoticeTypeDisplayName;
              if (vm.allNotices.isNotEmpty) {
                list = vm.allNotices;
              } else if (keyword.isEmpty &&
                  limit == 1 &&
                  vm.notice.value != null) {
                list = [vm.notice.value!];
              }
            }

            if (list.isEmpty) {
              try {
                list = await noticeRepo.fetchAllNotices();
              } catch (_) {
                if (Get.isRegistered<NoticeViewModel>() &&
                    Get.find<NoticeViewModel>().notice.value != null) {
                  list = [Get.find<NoticeViewModel>().notice.value!];
                }
              }
            }

            if (keyword.isNotEmpty) {
              final q = keyword.toLowerCase();
              list = list
                  .where(
                    (n) =>
                        n.title.toLowerCase().contains(q) ||
                        n.content.toLowerCase().contains(q),
                  )
                  .toList();
            }

            if (list.isEmpty) {
              return {
                'available': false,
                if (keyword.isNotEmpty) 'keyword': keyword,
                'notices': const [],
              };
            }

            final sliced = list.take(limit).toList();
            onCard?.call(
              AiNoticesCard(
                notices: sliced,
                keyword: keyword.isEmpty ? null : keyword,
              ),
            );

            return {
              'available': true,
              if (keyword.isNotEmpty) 'keyword': keyword,
              'notices': sliced.map((n) {
                final preview = n.content.length > 110
                    ? '${n.content.substring(0, 110)}...'
                    : n.content;
                return {
                  'title': n.title,
                  'type': typeNameOf(n.noticeType),
                  'createdAt': DateFormat(
                    'yyyy-MM-dd HH:mm',
                  ).format(n.createdAt.toLocal()),
                  'contentPreview': preview,
                };
              }).toList(),
            };
          },
          detailBuilder: (r) {
            final list = r['notices'] as List?;
            if (list == null || list.isEmpty) return '일치하는 공지 없음';
            final latestTitle = (list.first as Map)['title']?.toString() ?? '';
            if (latestTitle.isEmpty) return '${list.length}건 확인';
            return '${list.length}건 · "${_clip(latestTitle, 22)}"';
          },
        );
      },
    ),
  ];
}
