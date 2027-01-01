import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/ai_location_context.dart';
import 'package:hsro/features/ai/tools/pre_clarification.dart';
import 'package:hsro/features/ai/tools/tool_fallback_runner.dart';

// 이전 대화를 다음 질문에 이어 붙이는 규칙 모음. 상태를 갖지 않고 계산만 한다.
//
// 위치 규칙: 현재 위치로 알아낸 정류장 이름과 [AiChatMessage.keepOnDevice] 대화는
// 서버로 보내지 않는다. 서버로 나가는 글은 모두 이 파일에서 만든다.
// - 질문: [composeAiTurnPrompt]
// - 대화 기록: [buildAiServerHistory]
// - 직전 카드 요약: [findRecentAiCards] → [buildAiRecentContext]

/// 이어받을 수 있는 최근 대화의 턴 수.
const int _recentTurnWindow = 3;

/// 최근 답변에 나온 카드. 종류별로 가장 최근 것만 담는다.
class AiRecentCards {
  const AiRecentCards({
    this.latest,
    this.shuttle,
    this.cityBus,
    this.subway,
    this.weather,
    this.distinct = const [],
  });

  final AiInfoCard? latest;
  final AiInfoCard? shuttle;
  final AiCityBusCard? cityBus;
  final AiSubwayCard? subway;
  final AiWeatherCard? weather;

  /// 서버에 요약해 보낼, 서로 다른 최근 카드 (최대 2개).
  final List<AiInfoCard> distinct;
}

/// 최근 답변의 카드를 모은다. 서버 AI가 답할 때는 기기 안에서만 처리한 대화를 뺀다.
AiRecentCards findRecentAiCards(
  List<AiChatMessage> messages, {
  required Set<String> excludeIds,
  required bool isServerBacked,
}) {
  AiInfoCard? latest;
  AiInfoCard? shuttle;
  AiCityBusCard? cityBus;
  AiSubwayCard? subway;
  AiWeatherCard? weather;
  final distinct = <AiInfoCard>[];
  final seenKeys = <String>{};
  var answersSeen = 0;

  for (final msg in messages.reversed) {
    if (excludeIds.contains(msg.id) ||
        msg.role != AiMessageRole.assistant ||
        (msg.keepOnDevice && isServerBacked) ||
        (msg.text.isEmpty && msg.cards.isEmpty) ||
        msg.isError) {
      continue;
    }
    answersSeen++;
    for (final card in msg.cards.reversed) {
      latest ??= card;
      switch (card) {
        case AiShuttleJourneyCard() || AiShuttleDeparturesCard():
          shuttle ??= card;
        case AiCityBusCard():
          cityBus ??= card;
        case AiSubwayCard():
          subway ??= card;
        case AiWeatherCard():
          weather ??= card;
        default:
          break;
      }
      if (distinct.length < 2 && seenKeys.add(aiCardIdentityKey(card))) {
        distinct.add(card);
      }
    }
    if (answersSeen >= _recentTurnWindow) break;
  }
  return AiRecentCards(
    latest: latest,
    shuttle: shuttle,
    cityBus: cityBus,
    subway: subway,
    weather: weather,
    distinct: distinct,
  );
}

/// 서버 AI에 함께 보낼 최근 대화. 기기 안에서만 처리한 답변은 대신 쓸 문장이 있을 때만 싣는다.
List<({String role, String text})> buildAiServerHistory(
  List<AiChatMessage> messages, {
  required Set<String> excludeIds,
}) {
  final eligible = messages
      .where(
        (m) =>
            !excludeIds.contains(m.id) &&
            (!m.keepOnDevice || m.serverHistoryText != null) &&
            !m.isError &&
            m.text.trim().isNotEmpty,
      )
      .toList();
  const maxMessages = _recentTurnWindow * 2;
  final recent = eligible.length > maxMessages
      ? eligible.sublist(eligible.length - maxMessages)
      : eligible;

  return recent
      .map(
        (m) => (
          role: m.role == AiMessageRole.user ? 'user' : 'assistant',
          text:
              (m.role == AiMessageRole.user
                      ? (m.effectivePrompt ?? m.text)
                      : m.serverHistoryText ?? stripAiCardMarkers(m.text))
                  .trim(),
        ),
      )
      .toList();
}

/// 직전 카드를 한 줄로 줄인 문맥. 이어받을 카드가 없으면 null.
String? buildAiRecentContext(AiRecentCards recentCards) {
  if (recentCards.distinct.isEmpty) return null;
  final joined = recentCards.distinct.map(_summarizeCard).join(' | ');
  if (joined.isEmpty) return null;
  return joined.length > 300 ? joined.substring(0, 300) : joined;
}

/// 기기 내 AI의 기억을 비울 때 남겨 둘 최근 질문.
String buildAiCompactSummary(
  List<AiChatMessage> messages, {
  required Set<String> excludeIds,
}) {
  // AI 답변의 시각·정류장 숫자를 요약에 실으면 3B 모델이 과거 답을 베끼고
  // 도구 호출을 건너뛰는 현상이 생기므로, 최근 사용자 질문 주제만 남긴다.
  final userQuestions = messages
      .where(
        (m) =>
            m.role == AiMessageRole.user &&
            !excludeIds.contains(m.id) &&
            m.text.trim().isNotEmpty,
      )
      .toList();
  final recent = userQuestions.length > 3
      ? userQuestions.sublist(userQuestions.length - 3)
      : userQuestions;
  return recent
      .map((msg) {
        final clean = msg.text.replaceAll(RegExp(r'\s+'), ' ').trim();
        final clipped = clean.length > 80
            ? '${clean.substring(0, 80)}…'
            : clean;
        return '이전 질문: $clipped';
      })
      .join('\n');
}

/// AI에 보낼 질문과, 거기에 붙인 조건.
typedef AiTurnPrompt = ({
  /// 조건까지 붙여 실제로 보내는 질문.
  String text,

  /// 직전 카드에서 이어받은 경로.
  String? inheritedRouteHint,

  /// 질문 뒤에 붙인 조건 (이어받은 경로 또는 설정한 기본 역).
  String? contextHint,

  /// 현재 위치를 출발지로 넣어 고친 질문. 서버 AI일 때는 항상 null이다.
  ({String rewrittenPrompt, AiNearbyPlace appliedPlace})? locationRewrite,
});

/// 사용자 질문에 이전 대화의 조건을 붙여 AI에 보낼 질문을 만든다.
///
/// [isTyped]가 false면 선택지로 고른 질문이라 조건이 이미 완성돼 있어 그대로 보낸다.
/// [isServerBacked]는 질문이 서버를 거치는지, [serverCanAnswer]는 서버 AI가 답까지 하는지를 뜻한다.
/// 서버를 거치는 질문에는 [nearbyPlace]를 쓰지 않는다.
AiTurnPrompt composeAiTurnPrompt(
  String text, {
  required List<AiChatMessage> messages,
  required AiRecentCards recentCards,
  required bool isTyped,
  required bool isServerBacked,
  required bool serverCanAnswer,
  AiNearbyPlace? nearbyPlace,
}) {
  if (!isTyped) {
    return (
      text: text,
      inheritedRouteHint: null,
      contextHint: null,
      locationRewrite: null,
    );
  }
  // 앱이 직접 답한 직후에는 그보다 오래된 카드의 경로를 이어받지 않는다. 서버 AI가 기록을 보고 잇는다.
  // 택시팟·기차 질문에도 셔틀·버스 카드의 조건을 붙이지 않는다.
  final lastAnswer = messages.reversed
      .where((m) => m.role == AiMessageRole.assistant && !m.isError)
      .firstOrNull;
  final skipsInheriting =
      isServerBacked &&
      (lastAnswer?.serverHistoryText != null || _asksTaxiOrTrain(text));
  final inheritedRouteHint = skipsInheriting
      ? null
      : _inheritedRouteHint(
          text,
          recentCards,
          serverCanAnswer: serverCanAnswer,
        );
  final locationRewrite = inheritedRouteHint == null && !isServerBacked
      ? applyNearbyOriginIfNeeded(text, nearbyPlace)
      : null;
  final suppressDefaultSubway =
      lastAnswer != null && _isCrossDomainFollowUp(text);
  final contextHint =
      inheritedRouteHint ??
      (serverCanAnswer && !suppressDefaultSubway
          ? buildDefaultSubwayStationHint(text)
          : null);
  return (
    text: contextHint != null
        ? '$text\n($contextHint)'
        : (locationRewrite?.rewrittenPrompt ?? text),
    inheritedRouteHint: inheritedRouteHint,
    contextHint: contextHint,
    locationRewrite: locationRewrite,
  );
}

/// 직전 대화에서 조건을 이어받을 수 있어 되묻지 않아도 되는 정보 종류.
({bool shuttle, bool cityBus, bool subway}) findInheritableDomains(
  String text,
  AiRecentCards recentCards,
) {
  final switchesDomain = _isCrossDomainFollowUp(text);
  bool canInherit(AiToolDomain domain, AiInfoCard? recentCard) =>
      recentCard != null ||
      (switchesDomain &&
          _crossDomainRouteHint(domain, recentCards.latest) != null);
  return (
    shuttle: canInherit(AiToolDomain.shuttle, recentCards.shuttle),
    cityBus: canInherit(AiToolDomain.cityBus, recentCards.cityBus),
    subway: canInherit(AiToolDomain.subway, recentCards.subway),
  );
}

/// 역질문이 열려 있을 때 짧게 입력한 답("천안역", "천캠" 등)에 맞는 선택지를 찾는다.
AiSuggestion? matchAiSuggestion(
  String rawInput,
  List<AiSuggestion> suggestions,
) {
  final inputNorm = rawInput
      .toLowerCase()
      .replaceAll(RegExp(r'[\s\(\)\[\]\-·]'), '')
      .replaceFirst(RegExp(r'(으로|로|에|에서|방면|쪽|역)$'), '');
  if (inputNorm.isEmpty) return null;

  const shorthand = <String, String>{
    '천캠': '천안캠퍼스',
    '아캠': '아산캠퍼스',
    'ktx': '천안아산',
    '온양': '온양온천',
    '전체': '전체시간표',
    '다': '전체시간표',
    '모두': '전체시간표',
  };
  final expanded = shorthand[inputNorm] ?? inputNorm;

  for (final chip in suggestions) {
    final labelNorm = chip.label
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\(\)\[\]\-·]'), '')
        .replaceFirst(RegExp(r'역$'), '');
    if (labelNorm == inputNorm ||
        labelNorm == expanded ||
        (expanded.length >= 2 && labelNorm.contains(expanded))) {
      return chip;
    }
  }
  return null;
}

String _summarizeCard(AiInfoCard card) {
  return switch (card) {
    final AiShuttleJourneyCard c => () {
      final times = c.journeys
          .take(2)
          .map((j) => '${j.departureTime}→${j.arrivalTime}')
          .join(', ');
      return '셔틀 ${c.origin}→${c.destination}(${c.dateLabel}): '
          '${times.isEmpty ? '없음' : times}';
    }(),
    final AiShuttleDeparturesCard c => () {
      final times = c.departures
          .take(2)
          .map((d) => '${d.departureTime}(${d.routeName})')
          .join(', ');
      return '셔틀 ${c.campus}캠퍼스 출발(${c.dateLabel}): '
          '${times.isEmpty ? '없음' : times}';
    }(),
    final AiCityBusCard c => () {
      if (c.locationMode) {
        final live = c.livePositions
            .take(2)
            .map((p) => '${p.routeName}번 ${p.currentStation}')
            .join(', ');
        final ref = c.referenceStopName ?? c.departureOrigin;
        return '시내버스 실시간($ref): ${live.isEmpty ? '접근 없음' : live}';
      }
      final times = c.departures
          .take(2)
          .map((d) => '${d.routeName}번 ${d.departureTime}')
          .join(', ');
      final dest = c.destinationFilter != null ? '→${c.destinationFilter}' : '';
      return '시내버스 ${c.campus}캠퍼스$dest: ${times.isEmpty ? '없음' : times}';
    }(),
    final AiSubwayCard c => () {
      final dirs = c.trainsByDirection.entries
          .where((e) => e.value.isNotEmpty)
          .take(2)
          .map((e) {
            final first = e.value.first;
            return '${e.key} ${first.departureTime}(${first.destination})';
          })
          .join(', ');
      return '지하철 ${c.stationName}역(${c.dayType}): ${dirs.isEmpty ? '없음' : dirs}';
    }(),
    final AiTrainCard c => () {
      final trains = c.stations
          .map((s) {
            final first = s.trains.first;
            final arrivals = [
              '${first.arrivalTime} ${first.destination}',
              for (final stop in first.laterStops)
                '${stop.arrivalTime} ${stop.station}',
            ].join(', ');
            return '${s.station}역 ${first.departureTime}→$arrivals(${first.kind})';
          })
          .join(', ');
      return '열차 ${c.destinations.join('·')} 방면(${c.dateLabel}): $trains';
    }(),
    final AiWeatherCard c => () {
      final label = c.targetLabel ?? '현재';
      final temp = c.temperature != null
          ? '${c.temperature}°C'
          : (c.minTemp != null || c.maxTemp != null
                ? '${c.minTemp ?? '-'}~${c.maxTemp ?? '-'}°C'
                : '');
      final rain = c.rainProbability != null ? ' 강수${c.rainProbability}%' : '';
      return '날씨 ${c.campus}캠퍼스($label): $temp ${c.condition.label}$rain'
          .trim();
    }(),
    final AiNoticesCard c => () {
      final titles = [
        ...c.emergencyNotices.take(1).map((e) => '[긴급]${e.title}'),
        ...c.notices.take(2).map((n) => n.title),
      ].join(', ');
      return '공지: ${titles.isEmpty ? '없음' : titles}';
    }(),
    final AiShuttleStationsCard c => () {
      final names = c.stations.take(3).map((s) => s.name).join(', ');
      return '셔틀 정류장(${c.totalCount ?? c.stations.length}곳): $names';
    }(),
    // 이 답변은 keepOnDevice라 문맥에 실리지 않는다. 실리더라도 팟 정보는 넣지 않는다.
    AiTaxiPartyCard() => '택시팟 조회',
  };
}

String? _routeHintFromCard(AiInfoCard? card, {required bool serverCanAnswer}) {
  return switch (card) {
    final AiShuttleJourneyCard c => '${c.origin}에서 ${c.destination} 가는 셔틀',
    final AiShuttleDeparturesCard c => '${c.campus}캠퍼스 전체 셔틀 시간표',
    final AiCityBusCard c when c.isHeadingToCampus =>
      '${c.referenceStopName ?? c.departureOrigin}에서 ${c.campus}캠퍼스 가는 시내버스',
    final AiCityBusCard c when c.destinationFilter != null =>
      '${c.campus}캠퍼스에서 ${c.destinationFilter} 가는 시내버스',
    // 출발지를 정한 적 없는 답변이면 이어받지 않고, 현재 위치가 필요한지 서버 AI가 판단하게 둔다.
    final AiCityBusCard _ when serverCanAnswer => null,
    final AiCityBusCard c => '${c.campus}캠퍼스 전체 시내버스 시간표',
    final AiSubwayCard c => '${c.stationName}역 1호선 지하철',
    final AiWeatherCard c => '${c.campus}캠퍼스 날씨',
    _ => null,
  };
}

String? _crossDomainRouteHint(
  AiToolDomain targetDomain,
  AiInfoCard? latestCard,
) {
  if (latestCard == null) return null;
  if (targetDomain == AiToolDomain.cityBus &&
      latestCard is AiShuttleJourneyCard) {
    return '${latestCard.origin}에서 ${latestCard.destination} 가는 시내버스';
  }
  if (targetDomain == AiToolDomain.shuttle &&
      latestCard is AiShuttleStationsCard &&
      latestCard.stations.length == 1) {
    return '${latestCard.stations.first.name} 출발 셔틀';
  }
  if (targetDomain == AiToolDomain.shuttle && latestCard is AiCityBusCard) {
    if (latestCard.isHeadingToCampus) {
      final orig = latestCard.referenceStopName ?? latestCard.departureOrigin;
      return '$orig에서 ${latestCard.campus}캠퍼스 가는 셔틀';
    }
    if (latestCard.destinationFilter != null &&
        latestCard.destinationFilter!.isNotEmpty) {
      return '${latestCard.campus}캠퍼스에서 ${latestCard.destinationFilter} 가는 셔틀';
    }
  }
  if (targetDomain == AiToolDomain.subway) {
    if (latestCard is AiTrainCard && latestCard.stations.length == 1) {
      final st = latestCard.stations.first.station;
      if (st.contains('천안아산') || st == '아산' || st.contains('아산역')) {
        return '아산역 1호선 지하철';
      }
      if (st == '천안' || st.contains('천안역')) {
        return '천안역 1호선 지하철';
      }
    }
    final place = switch (latestCard) {
      final AiShuttleJourneyCard c => '${c.destination} ${c.origin}',
      final AiCityBusCard c =>
        '${c.destinationFilter ?? ''} ${c.departureOrigin}',
      _ => '',
    };
    if (place.contains('천안아산') ||
        place.contains('아산역') ||
        place.contains('KTX')) {
      return '아산역 1호선 지하철';
    }
    if (place.contains('천안역')) {
      return '천안역 1호선 지하철';
    }
  }
  return null;
}

bool _isCrossDomainFollowUp(String text) {
  return RegExp(
    r'대신|말고|내려|내리|갈아|환승|그럼|아니면|타고|거기|그쪽|같은\s*곳',
  ).hasMatch(text.toLowerCase());
}

bool _asksTaxiOrTrain(String text) {
  final lower = text.toLowerCase();
  return RegExp(r'택시|기차|열차|ktx|srt|itx|무궁화|새마을|코레일').hasMatch(lower) &&
      !RegExp(r'지하철|1호선|전철').hasMatch(lower);
}

String? _inheritedRouteHint(
  String text,
  AiRecentCards recentCards, {
  required bool serverCanAnswer,
}) {
  String? hintFrom(AiInfoCard? card) =>
      _routeHintFromCard(card, serverCanAnswer: serverCanAnswer);

  final domains = detectAiToolDomains(text);
  final lower = text.toLowerCase();
  final hasExplicitPlace = RegExp(
    r'(천안아산|아산역|천안역|배방|온양|탕정|쌍용|두정|봉명|신창|ktx|터미널|충무|지중해|차암|각원사|아캠|천캠|아산캠|천안캠)',
    caseSensitive: false,
  ).hasMatch(lower);
  final asksReversal = RegExp(
    r'반대|거꾸로|돌아오|돌아가|복귀|오는\s*(?:차|셔틀|버스|건|거)',
  ).hasMatch(lower);
  if (hasExplicitPlace ||
      lower.contains('전체') ||
      lower.contains('모두') ||
      lower.contains('전부')) {
    return null;
  }
  if (asksReversal) {
    final latest = recentCards.latest;
    if (latest is AiShuttleJourneyCard &&
        (domains.isEmpty || domains.contains(AiToolDomain.shuttle))) {
      return '${latest.destination}에서 ${latest.origin} 가는 셔틀';
    }
    return null;
  }
  if (domains.length == 1) {
    final target = domains.single;
    final sameDomain = switch (target) {
      AiToolDomain.shuttle => hintFrom(recentCards.shuttle),
      AiToolDomain.cityBus => hintFrom(recentCards.cityBus),
      AiToolDomain.subway => hintFrom(recentCards.subway),
      AiToolDomain.weather => hintFrom(recentCards.weather),
      _ => null,
    };
    // 수단을 바꿔 이어 묻는 경우("대신 시내버스는?", "내려서 지하철은?")는
    // 직전 카드의 목적지·역을 교차 도메인으로 자연스럽게 이어받는다.
    if (_isCrossDomainFollowUp(text)) {
      final crossDomain = _crossDomainRouteHint(target, recentCards.latest);
      if (crossDomain != null) return crossDomain;
    }
    return sameDomain;
  }
  // "수업이 4시에 끝나는데 그 이후는?", "막차는?", "내일은?"처럼
  // 도메인 단어를 생략한 순수 후속 질문도 직전 카드 맥락(교통·날씨)을 이어받는다.
  if (domains.isEmpty && recentCards.latest != null) {
    final isTimeOrScheduleFollowUp = RegExp(
      r'이후|이전|전에|후에|뒤에|끝나|마치|\d+\s*시|\d+\s*분|내일|모레|주말|평일|[월화수목금토일]요일|오전|오후|저녁|밤|첫차|막차|다음|그\s*다음|또\s*있|더\s*있|언제|몇\s*(?:시|대|편)',
    ).hasMatch(lower);
    if (isTimeOrScheduleFollowUp) {
      return hintFrom(recentCards.latest);
    }
  }
  return null;
}
