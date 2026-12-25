import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/ai_location_context.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/ai/tools/tool_fallback_runner.dart';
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

/// 시간표·다음 차를 묻는 표현. 분실물·탑승 규정처럼 출발지를 몰라도 답할 수 있는 질문과 구분한다.
final RegExp _scheduleQuestionPattern = RegExp(
  r'시간표|언제|몇\s*시|첫\s*차|막\s*차|마지막|다음|이후|이전|지금|실시간|어디\s*쯤|어디야|알려|'
  r'(?:셔틀|버스|지하철|전철|1호선)\s*(?:은|는|이|가|도)?\s*(?:있|없|좀|\?|$)',
);

final RegExp _nonScheduleQuestionPattern = RegExp(
  r'두고\s*(?:내|왔)|놓고\s*(?:내|왔)|잃어|분실|현금|카드|환승|갈아|예약|외부인|휠체어|자전거|'
  r'탈\s*수|태워|실어|실을',
);

bool _isBareScheduleQuestion(String text) =>
    _scheduleQuestionPattern.hasMatch(text) &&
    !_nonScheduleQuestionPattern.hasMatch(text);

bool _mentionsPlace(String text) =>
    RegExp(r'아산|천안|아캠|천캠|[가-힣]역').hasMatch(text) ||
    _anyPlaceKeywordPattern.hasMatch(text);

/// 서버 AI가 기본 출발지로 답한 뒤, 현재 위치가 다른 정류장 근처일 때 보여 줄 선택 버튼.
///
/// 현재 위치에서 알아낸 정류장 이름은 AI 서버로 보내지 않는다.
/// 버튼을 누르면 앱이 [AiSuggestion.localLookup]으로 시간표를 직접 조회해 답한다.
AiClarification? buildNearbyOriginOffer(
  String userMessage, {
  required AiNearbyPlace? nearbyPlace,
  required AiInfoCard answeredCard,
}) {
  if (nearbyPlace == null) return null;
  final text = userMessage.trim();
  final lower = text.toLowerCase();
  final place = nearbyPlace.label;
  final placeNorm = normalizeAiPlace(nearbyPlace.stationName);
  final defaultCampus = resolveAiCampus(null);
  final isDefaultCampus =
      nearbyPlace.isCampus && nearbyPlace.campus == defaultCampus;

  AiClarification offer(String label, String prompt, AiLocalLookup lookup) =>
      AiClarification(
        question: '현재 위치 · ${nearbyPlace.badgeText}',
        suggestions: [
          AiSuggestion(label: label, prompt: prompt, localLookup: lookup),
        ],
      );

  if (answeredCard is AiSubwayCard) {
    final nearStation = placeNorm.contains('천안아산') || placeNorm.contains('아산역')
        ? '아산'
        : (placeNorm.contains('천안역') ? '천안' : null);
    if (nearStation == null ||
        nearStation == answeredCard.stationName ||
        _mentionsPlace(lower)) {
      return null;
    }
    return offer(
      '$nearStation역으로 보기',
      _composeSelectedPrompt(text, '$nearStation역 1호선 지하철'),
      const AiLocalLookup(AiToolDomain.subway),
    );
  }

  // 날씨처럼 목적지가 없는 질문은 "여기"라고 물었을 때만 다른 캠퍼스를 제안한다.
  if (answeredCard is AiWeatherCard) {
    final campus = nearbyPlace.campus;
    if (campus == null ||
        campus == answeredCard.campus ||
        applyNearbyOriginIfNeeded(text, nearbyPlace) == null) {
      return null;
    }
    return offer(
      '$campus캠퍼스 날씨로 보기',
      _composeSelectedPrompt(text, '$campus캠퍼스 날씨'),
      const AiLocalLookup(AiToolDomain.weather),
    );
  }

  final isShuttle =
      answeredCard is AiShuttleJourneyCard ||
      answeredCard is AiShuttleDeparturesCard;
  final isCityBus = answeredCard is AiCityBusCard;
  if (!isShuttle && !isCityBus) return null;
  if (isDefaultCampus || (isCityBus && !nearbyPlace.supportsCityBus)) {
    return null;
  }

  final statedDestination = inferShuttleFallbackArgs(text)['destination'];
  final lookup = isShuttle
      ? AiLocalLookup(
          AiToolDomain.shuttle,
          args: {
            'origin': nearbyPlace.stationName,
            if (statedDestination != null) 'destination': statedDestination,
          },
        )
      : const AiLocalLookup(AiToolDomain.cityBus);

  // 목적지만 말한 질문("아캠 가는 셔틀")은 목적지를 그대로 두고 출발지만 바꾼다.
  final rewritten = applyNearbyOriginIfNeeded(text, nearbyPlace);
  if (rewritten != null) {
    return offer('$place 출발로 보기', rewritten.rewrittenPrompt, lookup);
  }
  if (_mentionsPlace(lower) ||
      _routeNumberPattern.hasMatch(text) ||
      !_isBareScheduleQuestion(lower)) {
    return null;
  }
  // 셔틀은 한 방향만 서는 정류장이 있어 갈 수 있는 캠퍼스를 조회할 때 고른다.
  final condition = isShuttle
      ? '$place에서 출발하는 셔틀'
      : (nearbyPlace.isCampus
            ? '$place에서 출발하는 시내버스'
            : '$place에서 $defaultCampus캠퍼스 가는 시내버스');
  return offer(
    '$place 출발로 보기',
    _composeSelectedPrompt(text, condition),
    lookup,
  );
}

/// 서버 AI가 답할 수 있을 때, 역 이름 없는 1호선 질문에 붙일 설정상의 기본 역 문맥.
/// 서버는 캠퍼스만 알기 때문에 설정에서 고른 역이 다르면 엉뚱한 역을 안내하게 된다.
/// 현재 위치가 아니라 사용자가 설정한 값만 쓴다.
String? buildDefaultSubwayStationHint(String userMessage) {
  final text = userMessage.trim().toLowerCase();
  final asksSubway =
      text.contains('지하철') || text.contains('1호선') || text.contains('전철');
  if (!asksSubway ||
      !_isBareScheduleQuestion(text) ||
      text.contains('셔틀') ||
      text.contains('버스') ||
      _mentionsPlace(text)) {
    return null;
  }
  return '${resolveAiSubwayStation()}역 1호선 지하철';
}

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

String _composeSelectedPrompt(String originalMessage, String selection) {
  final base = originalMessage.trim();
  if (base.isEmpty) return selection;
  return '$base\n($selection)';
}

/// 3B 모델에 빈 인자({}) 툴콜을 맡기면 오작동하기 쉬운 모호한 단독 질문
/// ("셔틀 시간표좀", "시내버스 알려줘", "지하철 시간표좀" 등)을
/// 모델 호출 전에 확정적으로 역질문 + 선택 버튼으로 처리한다(1-A).
///
/// 서버 AI를 쓸 때는 부르지 않는다. 서버는 기본값으로 바로 답하고, 정말 모호할 때만 스스로 되묻는다.
Future<({AiClarification clarification, AiThoughtStep step})?>
tryBuildPreClarification(
  String userMessage, {
  required ShuttleRepository shuttleRepository,
  List<ShuttleStation>? cachedStations,
  void Function(List<ShuttleStation>)? onStationsLoaded,
  DateTime Function()? nowProvider,
  AiNearbyPlace? nearbyPlace,
  bool skipShuttle = false,
  bool skipCityBus = false,
  bool skipSubway = false,
}) async {
  final trimmed = userMessage.trim();
  if (trimmed.isEmpty) return null;

  final lower = trimmed.toLowerCase();
  final asksGuideOrLocation = RegExp(
    r'얼마|요금|가격|무료|유료|결제|교통카드|탑승\s*조건|어떻게\s*타|탑승\s*방법|'
    r'정류장|정거장|타는\s*곳|승차|탑승\s*위치|어디서\s*타|어디에\s*서|'
    r'개강|종강|학사\s*일정|분실물|문의처|연락처|사용법|이용\s*방법|규정|원칙|통학버스',
  ).hasMatch(lower);
  if (asksGuideOrLocation) return null;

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

  if (asksShuttle) {
    if (skipShuttle) return null;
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
              prompt: _composeSelectedPrompt(
                trimmed,
                '${originStation.name}에서 ${shuttleChipLabel(dest)} 가는 셔틀',
              ),
            ),
          AiSuggestion(
            label: '전체 시간표',
            prompt: _composeSelectedPrompt(
              trimmed,
              '${originStation.name} 전체 셔틀 시간표',
            ),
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
    if (skipCityBus) return null;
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
                prompt: _composeSelectedPrompt(
                  trimmed,
                  '천안캠퍼스에서 천안터미널 가는 시내버스',
                ),
              ),
              AiSuggestion(
                label: '천안캠퍼스행',
                prompt: _composeSelectedPrompt(
                  trimmed,
                  '천안캠퍼스로 오는 시내버스',
                ),
              ),
              AiSuggestion(
                label: '전체 시간표',
                prompt: _composeSelectedPrompt(
                  trimmed,
                  '천안캠퍼스 전체 시내버스 시간표',
                ),
              ),
            ]
          : [
              AiSuggestion(
                label: '천안아산역(KTX)',
                prompt: _composeSelectedPrompt(
                  trimmed,
                  '아산캠퍼스에서 천안아산역 가는 시내버스',
                ),
              ),
              AiSuggestion(
                label: '온양온천·터미널',
                prompt: _composeSelectedPrompt(
                  trimmed,
                  '아산캠퍼스에서 온양온천 가는 시내버스',
                ),
              ),
              AiSuggestion(
                label: '아산캠퍼스행',
                prompt: _composeSelectedPrompt(
                  trimmed,
                  '아산캠퍼스로 오는 시내버스',
                ),
              ),
              AiSuggestion(
                label: '전체 시간표',
                prompt: _composeSelectedPrompt(
                  trimmed,
                  '아산캠퍼스 전체 시내버스 시간표',
                ),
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
            prompt: _composeSelectedPrompt(
              trimmed,
              '${nearbyPlace.label}에서 $targetCampus캠퍼스 가는 시내버스 위치',
            ),
          ),
          AiSuggestion(
            label: '$targetCampus캠퍼스 출발 시간표',
            prompt: _composeSelectedPrompt(
              trimmed,
              '$targetCampus캠퍼스 전체 시내버스 시간표',
            ),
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
    if (skipSubway) return null;
    if (_anyPlaceKeywordPattern.hasMatch(trimmed) ||
        lower.contains('아산') ||
        lower.contains('천안')) {
      return null;
    }
    final nearCheonanStation =
        nearbyPlace != null &&
        normalizeAiPlace(nearbyPlace.stationName).contains('천안역');
    final nearAsanStation =
        nearbyPlace != null &&
        (normalizeAiPlace(nearbyPlace.stationName).contains('천안아산') ||
            normalizeAiPlace(nearbyPlace.stationName).contains('아산역'));
    final asanChip = AiSuggestion(
      label: '아산역 (천안아산)',
      prompt: _composeSelectedPrompt(trimmed, '아산역 1호선 지하철'),
    );
    final cheonanChip = AiSuggestion(
      label: '천안역',
      prompt: _composeSelectedPrompt(trimmed, '천안역 1호선 지하철'),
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
