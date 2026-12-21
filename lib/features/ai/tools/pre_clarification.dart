import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/tools/ai_location_context.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:intl/intl.dart';

final RegExp _anyPlaceKeywordPattern = RegExp(
  r'(천안아산|아산역|천안역|배방|온양|탕정|쌍용|두정|봉명|신창|ktx|터미널|충무|지중해|차암|학교|각원사)',
  caseSensitive: false,
);

final RegExp _routeNumberPattern = RegExp(
  r'(순환\s*\d+|\d+\s*번|\b(?:1000|810|820|821|822|24|81)\b)',
);

/// 기본 캠퍼스·역명은 인자가 비어 있을 때 Dart 도구가 자동으로 채우므로 프롬프트에 넣지 않는다.
/// 대신 상대 날짜·요일·시간 산술 표현이 있는 질문에 한해 Dart가 이미 계산한
/// 확정 날짜/출발 기준/도착 마감을 짧게 붙여 3B 모델의 달력·산술 오답을 원천 차단한다.
String buildHsroTurnPrompt(
  String userMessage, {
  DateTime Function()? nowProvider,
}) {
  final now = (nowProvider ?? DateTime.now)();
  final constraints = parseShuttleConstraints(userMessage, now);

  final hints = <String>[];
  if (constraints.resolvedDate != null) {
    final d = constraints.resolvedDate!;
    hints.add('조회 날짜: ${d.dateStr}(${weekdayKorean(d.weekday)})');
  }
  if (constraints.afterTime != null && constraints.offsetMinutes != null) {
    hints.add('계산 기준: ${constraints.afterTime} 이후 출발');
  }
  if (constraints.arriveBy != null) {
    hints.add('도착 마감: ${constraints.arriveBy} 이전 도착');
  }

  if (hints.isEmpty) {
    return userMessage;
  }
  return '$userMessage\n(${hints.join(' · ')})';
}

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
  AiNearbyPlace? nearbyPlace,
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

  if (lower.contains('전체') || lower.contains('모두') || lower.contains('전부')) {
    return null;
  }

  final now = (nowProvider ?? DateTime.now)();
  final constraints = parseShuttleConstraints(trimmed, now);
  final dateStr =
      constraints.resolvedDate?.dateStr ?? DateFormat('yyyy-MM-dd').format(now);
  final todayStr = DateFormat('yyyy-MM-dd').format(now);
  final dateHint = dateStr == todayStr ? null : dateStr;
  final afterStr = constraints.afterTime;
  final beforeStr = constraints.beforeTime;
  final arriveByStr = constraints.arriveBy;
  final busKind = constraints.intent == ShuttleQueryIntent.last
      ? '막차 '
      : (constraints.intent == ShuttleQueryIntent.first ? '첫차 ' : '');

  final qualifierParts = <String>[
    if (dateHint != null) dateHint,
    if (afterStr != null) '$afterStr 이후',
    if (beforeStr != null) '$beforeStr 이전',
    if (arriveByStr != null) '$arriveByStr까지 도착',
    if (busKind.isNotEmpty) busKind.trim(),
  ];
  final qualifier =
      qualifierParts.isEmpty ? '' : '${qualifierParts.join(' ')} ';

  if (asksShuttle) {
    if (_anyPlaceKeywordPattern.hasMatch(trimmed)) return null;
    final mentionsAsan = lower.contains('아캠') || lower.contains('아산');
    final mentionsCheonan = lower.contains('천캠') || lower.contains('천안');
    if (mentionsAsan && mentionsCheonan) return null;
    if ((mentionsAsan || mentionsCheonan) &&
        RegExp(r'(가는|행|방면|까지|쪽으로)').hasMatch(trimmed)) {
      return null;
    }

    final defaultCampus = resolveAiCampus(null);
    final explicitCampus = mentionsCheonan
        ? '천안'
        : (mentionsAsan ? '아산' : null);
    final useNearby = explicitCampus == null && nearbyPlace != null;
    final primaryOriginQuery =
        useNearby ? nearbyPlace.stationName : '${explicitCampus ?? defaultCampus}캠퍼스';

    final sw = Stopwatch()..start();
    try {
      final stations =
          cachedStations ?? await shuttleRepository.fetchStations();
      onStationsLoaded?.call(stations);
      final logicalStations = buildLogicalShuttleStations(stations);

      Future<({AiClarification clarification, List<String> dests, String originName})?>
      buildForOrigin(
        String originQuery, {
        String? locationBadge,
        String? switchLabel,
        AiClarification? alternate,
      }) async {
        final originStation = matchShuttleStation(logicalStations, originQuery);
        if (originStation == null) return null;
        final reachable = await shuttleRepository.fetchJourneyDestinations(
          originStationId: originStation.id,
          date: dateStr,
        );
        final prioritized = prioritizeShuttleDestinations(
          reachable.map((d) => d.stationName),
          excludeOrigin: originStation.name,
          limit: 4,
        );
        if (prioritized.isEmpty) return null;

        final originLabel = shuttleChipLabel(originStation.name);
        final chips = [
          for (final dest in prioritized)
            AiSuggestion(
              label: shuttleChipLabel(dest),
              prompt:
                  '${originStation.name}에서 ${shuttleChipLabel(dest)} 가는 $qualifier셔틀 알려줘',
            ),
          AiSuggestion(
            label: '전체 시간표',
            prompt: '${originStation.name} $qualifier전체 셔틀 시간표 알려줘',
          ),
        ];
        return (
          clarification: AiClarification(
            question: '$originLabel에서 어디로 가세요?',
            suggestions: chips,
            locationBadge: locationBadge,
            switchLabel: switchLabel,
            alternate: alternate,
          ),
          dests: prioritized,
          originName: originStation.name,
        );
      }

      if (useNearby) {
        final fallbackCampusOrigin = '$defaultCampus캠퍼스';
        final differentFromDefault =
            normalizeAiPlace(nearbyPlace.stationName) !=
            normalizeAiPlace(fallbackCampusOrigin);
        final altBuilt = differentFromDefault
            ? await buildForOrigin(fallbackCampusOrigin)
            : null;
        final primaryBuilt = await buildForOrigin(
          primaryOriginQuery,
          locationBadge: nearbyPlace.badgeText,
          switchLabel: altBuilt != null ? '$fallbackCampusOrigin로 변경' : null,
          alternate: altBuilt?.clarification,
        );
        sw.stop();
        if (primaryBuilt != null) {
          return (
            clarification: primaryBuilt.clarification,
            step: AiThoughtStep(
              id: 'pre_clarify_shuttle',
              label: '${primaryBuilt.originName} 셔틀 목적지 확인',
              detail: primaryBuilt.dests.map(shuttleChipLabel).join(' · '),
              status: AiThoughtStatus.done,
              elapsed: sw.elapsed,
              isTool: true,
            ),
          );
        }
        if (altBuilt != null) {
          return (
            clarification: altBuilt.clarification,
            step: AiThoughtStep(
              id: 'pre_clarify_shuttle',
              label: '${altBuilt.originName} 셔틀 목적지 확인',
              detail: altBuilt.dests.map(shuttleChipLabel).join(' · '),
              status: AiThoughtStatus.done,
              elapsed: sw.elapsed,
              isTool: true,
            ),
          );
        }
        return null;
      }

      final built = await buildForOrigin(primaryOriginQuery);
      sw.stop();
      if (built == null) return null;

      return (
        clarification: built.clarification,
        step: AiThoughtStep(
          id: 'pre_clarify_shuttle',
          label: '${built.originName} 셔틀 목적지 확인',
          detail: built.dests.map(shuttleChipLabel).join(' · '),
          status: AiThoughtStatus.done,
          elapsed: sw.elapsed,
          isTool: true,
        ),
      );
    } catch (_) {
      return null;
    }
  }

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

    AiClarification buildCampusCityBusClarification(
      String campusName, {
      String? locationBadge,
      String? switchLabel,
      AiClarification? alternate,
    }) {
      final chips = campusName == '천안'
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
      return AiClarification(
        question: '$campusName캠퍼스 시내버스, 어느 방면을 찾으세요?',
        suggestions: chips,
        locationBadge: locationBadge,
        switchLabel: switchLabel,
        alternate: alternate,
      );
    }

    final defaultCampus = resolveAiCampus(null);
    final explicitCampus = mentionsCheonan
        ? '천안'
        : (mentionsAsan ? '아산' : null);

    if (explicitCampus == null &&
        nearbyPlace != null &&
        nearbyPlace.supportsCityBus) {
      final defaultAlt = buildCampusCityBusClarification(defaultCampus);
      if (!nearbyPlace.isCampus) {
        final targetCampus = nearbyPlace.campus ?? defaultCampus;
        final chips = [
          AiSuggestion(
            label: '$targetCampus캠퍼스행 (실시간)',
            prompt:
                '${nearbyPlace.label}에서 $targetCampus캠퍼스 가는 $qualifier시내버스 위치 알려줘',
          ),
          AiSuggestion(
            label: '$targetCampus캠퍼스 출발 시간표',
            prompt: '$targetCampus캠퍼스 $qualifier전체 시내버스 시간표 알려줘',
          ),
        ];
        return (
          clarification: AiClarification(
            question: '${nearbyPlace.label} 기준 시내버스, 어디로 가세요?',
            suggestions: chips,
            locationBadge: nearbyPlace.badgeText,
            switchLabel: '$defaultCampus캠퍼스로 변경',
            alternate: defaultAlt,
          ),
          step: AiThoughtStep(
            id: 'pre_clarify_city_bus',
            label: '${nearbyPlace.label} 시내버스 방면 확인',
            detail: chips.map((c) => c.label).join(' · '),
            status: AiThoughtStatus.done,
            elapsed: Duration.zero,
            isTool: true,
          ),
        );
      }

      final nearCampus = nearbyPlace.campus ?? defaultCampus;
      final clarification = buildCampusCityBusClarification(
        nearCampus,
        locationBadge: nearbyPlace.badgeText,
        switchLabel: nearCampus != defaultCampus ? '$defaultCampus캠퍼스로 변경' : null,
        alternate: nearCampus != defaultCampus ? defaultAlt : null,
      );
      return (
        clarification: clarification,
        step: AiThoughtStep(
          id: 'pre_clarify_city_bus',
          label: '$nearCampus캠퍼스 시내버스 방면 확인',
          detail: clarification.suggestions.map((c) => c.label).join(' · '),
          status: AiThoughtStatus.done,
          elapsed: Duration.zero,
          isTool: true,
        ),
      );
    }

    final campus = explicitCampus ?? defaultCampus;
    final clarification = buildCampusCityBusClarification(campus);
    return (
      clarification: clarification,
      step: AiThoughtStep(
        id: 'pre_clarify_city_bus',
        label: '$campus캠퍼스 시내버스 방면 확인',
        detail: clarification.suggestions.map((c) => c.label).join(' · '),
        status: AiThoughtStatus.done,
        elapsed: Duration.zero,
        isTool: true,
      ),
    );
  }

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
    final nearCheonanStation =
        nearbyPlace != null &&
        normalizeAiPlace(nearbyPlace.stationName).contains('천안역');
    final nearAsanStation =
        nearbyPlace != null &&
        (normalizeAiPlace(nearbyPlace.stationName).contains('천안아산') ||
            normalizeAiPlace(nearbyPlace.stationName).contains('아산역'));
    final asanChip = AiSuggestion(
      label: '아산역 (천안아산)',
      prompt: '아산역 ${subQualifier}1호선 지하철 시간표 알려줘',
    );
    final cheonanChip = AiSuggestion(
      label: '천안역',
      prompt: '천안역 ${subQualifier}1호선 지하철 시간표 알려줘',
    );
    final chips = nearCheonanStation
        ? [cheonanChip, asanChip]
        : [asanChip, cheonanChip];
    return (
      clarification: AiClarification(
        question: '어느 역 1호선 시간표를 볼까요?',
        suggestions: chips,
        locationBadge:
            (nearCheonanStation || nearAsanStation)
                ? nearbyPlace.badgeText
                : null,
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
