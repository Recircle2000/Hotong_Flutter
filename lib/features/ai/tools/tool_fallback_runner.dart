import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/tools/answer_grounding_verifier.dart';
import 'package:hsro/features/ai/tools/city_bus_live_service.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/notice/repository/notice_repository.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:hsro/features/subway/repository/subway_repository.dart';
import 'package:hsro/features/weather/repository/weather_repository.dart';

/// 실시간 도구 조회가 반드시 필요한 호통 AI 도메인.
enum AiToolDomain { shuttle, cityBus, subway, weather, notices }

final RegExp _metaOrGreetingPattern = RegExp(
  r'^(?:안녕(?:하세요|하십니까)?|하이|헬로|고마워(?:요)?|감사(?:해|해요|합니다)|땡큐|반가워(?:요)?|ㅎ+|ㅋ+|네|응|오키|알겠어(?:요)?)$',
);

final RegExp _capabilityQuestionPattern = RegExp(
  r'(?:뭐\s*할\s*수\s*있|무슨\s*기능|어떤\s*기능|사용법|도움말|어떻게\s*써)',
);

final RegExp _cityBusRoutePattern = RegExp(
  r'(?:순환\s*5|(?:1000|810|820|821|822|24|81)\s*번)',
);

final RegExp _shuttleCuePattern = RegExp(
  r'첫차|막차|다음\s*차|몇\s*시\s*차|시간표|언제\s*출발|타려면|타야\s*돼|타야\s*해|갈\s*수\s*있',
);

final RegExp _transportPlacePattern = RegExp(
  r'천안아산|천안역|아산역|아캠|천캠|아산캠|천안캠|ktx|터미널|배방|온양|탕정|쌍용|두정|신창|학교|호서',
  caseSensitive: false,
);

/// 사용자 질문이 실시간 앱 데이터 조회(도구 호출)를 필요로 하는 도메인을 판별한다.
/// 일반 인사/잡담/기능 소개 질문은 빈 리스트를 반환해 스트리밍 게이팅과 폴백을 타지 않게 한다.
List<AiToolDomain> detectAiToolDomains(String rawText) {
  final trimmed = rawText.trim();
  if (trimmed.isEmpty) return const [];

  final cleaned = trimmed.replaceAll(RegExp(r'[?!.~,\s]+'), ' ').trim();
  final compact = cleaned.replaceAll(' ', '');
  if (_metaOrGreetingPattern.hasMatch(compact)) return const [];

  final lower = trimmed.toLowerCase();

  final asksAcademicGuide = RegExp(r'개강|종강|학사\s*일정').hasMatch(lower);
  final asksGuideOrLocation = RegExp(
    r'얼마|요금|가격|무료|유료|결제|교통카드|탑승\s*조건|어떻게\s*타|탑승\s*방법|'
    r'정류장|정거장|타는\s*곳|승차|탑승\s*위치|어디서\s*타|어디에\s*서|'
    r'분실물|문의처|연락처|통학버스',
  ).hasMatch(lower);
  final asksTimeOrLive = RegExp(
    r'시간표|언제|몇\s*시|첫차|막차|다음|실시간|어디야|어디\s*쯤|오고\s*있|몇\s*정거장',
  ).hasMatch(lower);
  if (asksAcademicGuide || (asksGuideOrLocation && !asksTimeOrLive)) {
    return const [];
  }

  final asksNotices = RegExp(r'공지|안내문|새\s*소식').hasMatch(lower);
  final asksWeather =
      RegExp(
        r'날씨|기온|온도|우산|미세먼지|일기\s*예보|예보|더워|추워|쌀쌀|덥나|춥나',
      ).hasMatch(lower) ||
      RegExp(r'(?:비|눈)\s*(?:와|오|올|내려|내릴|예보|소식|확률|그쳐|그칠)').hasMatch(lower);
  final asksSubway =
      RegExp(r'지하철|1호선|전철|열차|수도권\s*전철|급행').hasMatch(lower) ||
      (RegExp(r'상행|하행').hasMatch(lower) &&
          RegExp(r'역|시간표|열차|언제').hasMatch(lower));
  final hasBusRouteNum = _cityBusRoutePattern.hasMatch(trimmed);
  final asksCityBus =
      lower.contains('시내버스') ||
      lower.contains('시내 버스') ||
      hasBusRouteNum ||
      (lower.contains('버스') &&
          !lower.contains('셔틀') &&
          !lower.contains('통학') &&
          !lower.contains('스쿨'));
  final explicitShuttle =
      lower.contains('셔틀') ||
      lower.contains('통학버스') ||
      lower.contains('통학 버스') ||
      lower.contains('스쿨버스');
  final implicitShuttle =
      !asksCityBus &&
      !asksSubway &&
      !asksNotices &&
      !asksWeather &&
      _shuttleCuePattern.hasMatch(lower) &&
      _transportPlacePattern.hasMatch(lower);
  final asksShuttle = explicitShuttle || implicitShuttle;

  // "너 뭐 할 수 있어? 셔틀도 알려줘?" 같은 기능 소개 질문은 제외하되,
  // 구체적인 시각/장소/조회 의도가 같이 있으면 정상 조회로 처리한다.
  if (_capabilityQuestionPattern.hasMatch(lower) &&
      !_shuttleCuePattern.hasMatch(lower) &&
      !_transportPlacePattern.hasMatch(lower) &&
      !asksWeather &&
      !asksNotices) {
    return const [];
  }

  // "셔틀 공지 알려줘", "1000번 버스 공지"처럼 공지 검색이 목적인 질문은 공지만 조회한다.
  final asksScheduleOrLive = RegExp(
    r'시간표|언제|몇\s*시|첫차|막차|다음|위치|어디|실시간',
  ).hasMatch(lower);
  if (asksNotices && !asksScheduleOrLive && !asksWeather) {
    return const [AiToolDomain.notices];
  }

  return [
    if (asksShuttle) AiToolDomain.shuttle,
    if (asksCityBus) AiToolDomain.cityBus,
    if (asksSubway) AiToolDomain.subway,
    if (asksWeather) AiToolDomain.weather,
    if (asksNotices) AiToolDomain.notices,
  ];
}

const _orderedPlaceTokens = <String>[
  '천안아산역',
  '천안아산',
  '천안캠퍼스',
  '아산캠퍼스',
  '천안터미널',
  '아산터미널',
  '종합터미널',
  '고속터미널',
  '시외버스터미널',
  '온양온천역',
  '온양온천',
  '지중해마을',
  '충무병원',
  '아산역',
  '천안역',
  '배방역',
  '탕정역',
  '쌍용역',
  '두정역',
  '신창역',
  'ktx역',
  'ktx',
  '각원사',
  '천캠',
  '아캠',
  '터미널',
  '배방',
  '온양',
  '탕정',
  '쌍용',
  '두정',
  '신창',
  '지중해',
  '학교',
];

bool _isCampusToken(String token) {
  final n = normalizeAiPlace(token);
  return n.contains('아캠') ||
      n.contains('아산캠') ||
      n.contains('천캠') ||
      n.contains('천안캠') ||
      n.contains('호서') ||
      n == '학교';
}

/// 문자열에서 알려진 장소 토큰을 등장 위치 순으로(겹침 없이) 추출한다.
List<({String token, int start, int end})> _extractPlaceMentions(String text) {
  final lower = text.toLowerCase();
  final occupied = List<bool>.filled(lower.length, false);
  final found = <({String token, int start, int end})>[];

  for (final token in _orderedPlaceTokens) {
    final needle = token.toLowerCase();
    var searchFrom = 0;
    while (searchFrom < lower.length) {
      final idx = lower.indexOf(needle, searchFrom);
      if (idx == -1) break;
      final end = idx + needle.length;
      var overlaps = false;
      for (var i = idx; i < end; i++) {
        if (occupied[i]) {
          overlaps = true;
          break;
        }
      }
      if (!overlaps) {
        for (var i = idx; i < end; i++) {
          occupied[i] = true;
        }
        found.add((token: token, start: idx, end: end));
      }
      searchFrom = end;
    }
  }

  found.sort((a, b) => a.start.compareTo(b.start));
  return found;
}

/// 셔틀 미호출 폴백 시 원문에서 `get_shuttle` 인자를 추론한다.
Map<String, dynamic> inferShuttleFallbackArgs(String userMessage) {
  final args = <String, dynamic>{};
  final mentions = _extractPlaceMentions(userMessage);
  final showAll = isShowAllKeyword(userMessage);

  // "A에서 ... B" 또는 "A 출발 ... B" 형태 우선 인식
  final fromMatch = RegExp(
    r'([가-힣a-zA-Z0-9()]+)\s*(?:에서|출발)',
  ).firstMatch(userMessage);
  if (fromMatch != null) {
    final fromRaw = fromMatch.group(1) ?? '';
    final originMentions = _extractPlaceMentions(fromRaw);
    if (originMentions.isNotEmpty) {
      args['origin'] = originMentions.first.token;
      if (!showAll) {
        final afterFrom = userMessage.substring(fromMatch.end);
        final destMentions = _extractPlaceMentions(afterFrom);
        if (destMentions.isNotEmpty) {
          args['destination'] = destMentions.first.token;
        }
      }
      return args;
    }
  }

  if (showAll) {
    final campusMention = mentions.where((m) => _isCampusToken(m.token)).firstOrNull;
    if (campusMention != null) {
      args['origin'] = campusMention.token;
    }
    return args;
  }

  if (mentions.length >= 2) {
    args['origin'] = mentions[0].token;
    args['destination'] = mentions[1].token;
  } else if (mentions.length == 1) {
    final only = mentions.single;
    final trailing = userMessage.substring(only.end);
    final isTargetDirection = RegExp(
      r'^\s*(?:으로|로)?\s*(?:가는|오는|행|방면|까지|쪽으로|도착)',
    ).hasMatch(trailing);
    if (_isCampusToken(only.token) && !isTargetDirection) {
      args['origin'] = only.token;
    } else {
      args['destination'] = only.token;
    }
  }
  return args;
}

/// 시내버스 미호출 폴백 시 원문에서 `get_city_bus` 인자를 추론한다.
Map<String, dynamic> inferCityBusFallbackArgs(String userMessage) {
  final args = <String, dynamic>{};
  final lower = userMessage.toLowerCase();
  final mentions = _extractPlaceMentions(userMessage);

  if (lower.contains('천캠') ||
      lower.contains('천안캠') ||
      lower.contains('천안터미널') ||
      lower.contains('천안역') ||
      lower.contains('각원사')) {
    args['campus'] = '천안';
  } else if (lower.contains('아캠') ||
      lower.contains('아산캠') ||
      lower.contains('천안아산') ||
      lower.contains('ktx') ||
      lower.contains('온양') ||
      lower.contains('배방') ||
      lower.contains('탕정')) {
    args['campus'] = '아산';
  }

  if (isShowAllKeyword(userMessage)) {
    return args;
  }

  final nonCampus = mentions.where((m) => !_isCampusToken(m.token)).toList();
  final campusMention = mentions.where((m) => _isCampusToken(m.token)).firstOrNull;
  if (nonCampus.isNotEmpty) {
    args['destination'] = nonCampus.first.token;
  } else if (campusMention != null &&
      RegExp(r'(?:오는|가는|행|방면|까지)').hasMatch(userMessage)) {
    args['destination'] = campusMention.token;
  }
  return args;
}

/// 지하철 미호출 폴백 시 원문에서 `get_subway` 인자를 추론한다.
Map<String, dynamic> inferSubwayFallbackArgs(String userMessage, DateTime now) {
  final args = <String, dynamic>{};
  final lower = userMessage.toLowerCase();

  if (lower.contains('천안아산') || lower.contains('ktx')) {
    args['stationName'] = '천안아산역';
  } else if (lower.contains('아산')) {
    args['stationName'] = '아산';
  } else if (lower.contains('천안')) {
    args['stationName'] = '천안';
  } else {
    final stationMatch = RegExp(r'([가-힣]{2,6})역').firstMatch(userMessage);
    if (stationMatch != null) {
      final candidate = stationMatch.group(0)!;
      if (candidate != '지하철역' && candidate != '전철역') {
        args['stationName'] = candidate;
      }
    }
  }

  if (RegExp(r'상행|서울|청량리|광운대|수원').hasMatch(lower)) {
    args['direction'] = '상행';
  } else if (RegExp(r'하행|신창|온양').hasMatch(lower)) {
    args['direction'] = '하행';
  }

  if (RegExp(r'주말|토요일|일요일').hasMatch(lower)) {
    args['dayType'] = '주말';
  } else if (lower.contains('평일')) {
    args['dayType'] = '평일';
  }

  final constraints = parseShuttleConstraints(userMessage, now);
  if (constraints.afterTime != null) args['afterTime'] = constraints.afterTime;
  if (constraints.beforeTime != null) {
    args['beforeTime'] = constraints.beforeTime;
  }
  return args;
}

/// 날씨 미호출 폴백 시 원문에서 `get_weather` 인자를 추론한다.
Map<String, dynamic> inferWeatherFallbackArgs(String userMessage) {
  final lower = userMessage.toLowerCase();
  if (lower.contains('천캠') || lower.contains('천안')) {
    return {'campus': '천안'};
  }
  if (lower.contains('아캠') || lower.contains('아산')) {
    return {'campus': '아산'};
  }
  return const {};
}

/// 공지 미호출 폴백 시 원문에서 `get_notices` 인자를 추론한다.
Map<String, dynamic> inferNoticesFallbackArgs(String userMessage) {
  final stripped = userMessage
      .replaceAll(
        RegExp(
          r'(?:최근|최신|오늘|학교|호서대(?:학교)?|호통|공지사항|공지|안내문|새\s*소식|알려줘|보여줘|찾아줘|검색해줘|있어|있나|있나요|뭐|좀|부탁해|해줘|[?!.,~])',
        ),
        ' ',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (stripped.length >= 2 && stripped.length <= 16) {
    return {'keyword': stripped};
  }
  return const {};
}

/// 3B 모델이 실시간 정보 질문에 도구를 0회 호출하고 바로 텍스트를 뱉었을 때,
/// Dart에서 해당 도구를 직접 실행해 Ground Truth 카드와 확정 답변을 복구한다.
Future<({String text, bool succeeded})> executeDirectToolFallback({
  required String userMessage,
  required List<AiToolDomain> domains,
  Map<String, dynamic> knownArgs = const {},
  ShuttleRepository? shuttleRepository,
  SubwayRepository? subwayRepository,
  WeatherRepository? weatherRepository,
  NoticeRepository? noticeRepository,
  Future<Map<String, dynamic>> Function()? busTimesLoader,
  CityBusLiveFetcher? cityBusLiveFetcher,
  CityBusStopsLoader? cityBusStopsLoader,
  DateTime Function()? nowProvider,
  AiThoughtStepCallback? onStep,
  AiInfoCardCallback? onCard,
  AiSuggestionsCallback? onSuggestions,
  AiClarificationCallback? onClarification,
}) async {
  if (domains.isEmpty) return (text: '', succeeded: false);

  final nowFn = nowProvider ?? DateTime.now;
  final now = nowFn();
  final capturedCards = <AiInfoCard>[];
  AiClarification? capturedClarification;

  final tools = buildHsroAiTools(
    shuttleRepository: shuttleRepository,
    subwayRepository: subwayRepository,
    weatherRepository: weatherRepository,
    noticeRepository: noticeRepository,
    busTimesLoader: busTimesLoader,
    cityBusLiveFetcher: cityBusLiveFetcher,
    cityBusStopsLoader: cityBusStopsLoader,
    nowProvider: nowFn,
    onStep: onStep,
    onCard: (card) {
      capturedCards
        ..removeWhere((e) => e.runtimeType == card.runtimeType)
        ..add(card);
      onCard?.call(card);
    },
    onSuggestions: onSuggestions,
    onClarification: (c) {
      capturedClarification = c;
      onClarification?.call(c);
    },
    currentUserMessageProvider: () => userMessage,
  );

  final toolByName = {for (final t in tools) t.name: t};
  final fallbackMessages = <String>[];
  var anySucceeded = false;

  for (final domain in domains) {
    final (toolName, inferredArgs) = switch (domain) {
      AiToolDomain.shuttle => (
        'get_shuttle',
        inferShuttleFallbackArgs(userMessage),
      ),
      AiToolDomain.cityBus => (
        'get_city_bus',
        inferCityBusFallbackArgs(userMessage),
      ),
      AiToolDomain.subway => (
        'get_subway',
        inferSubwayFallbackArgs(userMessage, now),
      ),
      AiToolDomain.weather => (
        'get_weather',
        inferWeatherFallbackArgs(userMessage),
      ),
      AiToolDomain.notices => (
        'get_notices',
        inferNoticesFallbackArgs(userMessage),
      ),
    };

    final args = knownArgs.isEmpty ? inferredArgs : knownArgs;

    final tool = toolByName[toolName];
    if (tool == null) continue;

    final cardCountBefore = capturedCards.length;
    try {
      final result = await tool.onCall(args);
      anySucceeded = true;
      if (capturedCards.length == cardCountBefore &&
          result is Map<String, dynamic>) {
        final msg = _extractNoCardMessage(domain, result);
        if (msg != null && msg.isNotEmpty) {
          fallbackMessages.add(msg);
        }
      }
    } catch (_) {
      // 개별 도구 실패는 다음 도메인 또는 상위 오류 처리로 넘긴다.
    }
  }

  if (!anySucceeded) return (text: '', succeeded: false);

  if (capturedClarification != null && capturedCards.isEmpty) {
    return (text: capturedClarification!.question, succeeded: true);
  }

  final answerParts = <String>[
    for (final card in capturedCards) formatInfoCardAnswer(card),
    ...fallbackMessages,
  ];
  if (answerParts.isEmpty) {
    return (text: '조회 결과를 불러오지 못했어요. 잠시 후 다시 시도해 주세요.', succeeded: true);
  }
  return (text: answerParts.join('\n'), succeeded: true);
}

String? _extractNoCardMessage(
  AiToolDomain domain,
  Map<String, dynamic> payload,
) {
  final explicitMsg = payload['message']?.toString();
  if (explicitMsg != null && explicitMsg.isNotEmpty) return explicitMsg;

  final reason = payload['reason']?.toString();
  if (reason != null && reason.isNotEmpty) return reason;

  return switch (domain) {
    AiToolDomain.cityBus => () {
      final last = payload['lastDeparture']?.toString();
      return last == null
          ? '조건에 맞는 시내버스가 없어요.'
          : '조건에 맞는 시내버스가 없어요. (막차 $last)';
    }(),
    AiToolDomain.weather =>
      payload['available'] == false ? '현재 날씨 정보를 불러오지 못했어요.' : null,
    AiToolDomain.notices =>
      payload['available'] == false
          ? (payload['keyword'] != null
                ? '"${payload['keyword']}" 관련 공지사항이 없어요.'
                : '등록된 공지사항이 없어요.')
          : null,
    _ => null,
  };
}
