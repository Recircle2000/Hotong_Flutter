import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';

/// 운행이 없거나 끝났다고 말하는 표현. 여기 없는 표현으로 맞게 답하면
/// 오답으로 보고 고정 문구로 바꿔 버리므로, 부정형을 폭넓게 인정한다.
final RegExp _noServicePattern = RegExp(
  r'없|않|못|끝|종료|마감|지났|미운행|운휴|휴무|불가|어렵|쉬어요|쉬는|'
  r'운행\s*안|안\s*(?:다녀|다닙|다니|운행|와|해|보)',
);

bool _mentionsNoService(String text) => _noServicePattern.hasMatch(text);

/// 답변 텍스트에서 추출한 시각 표현 1건.
class MentionedClock {
  const MentionedClock({
    required this.raw,
    required this.candidates,
  });

  final String raw;

  /// 이 시각 표현이 가리킬 수 있는 24시간제 HH:mm 후보 집합.
  /// 예: "오전 7시 40분" -> {'07:40'}, "4시 30분"(오전/오후 생략) -> {'04:30', '16:30'}.
  final Set<String> candidates;
}

String _pad2(int v) => v.toString().padLeft(2, '0');

/// 답변 문장에 등장하는 모든 시각 표현(HH:mm, 오전/오후 N시 M분, N시 반 등)을 추출한다.
/// "15분 뒤", "33분 소요", "1시간 47분" 같은 소요/잔여 시간은 시각으로 오인하지 않는다.
List<MentionedClock> extractMentionedClocks(String text) {
  final results = <MentionedClock>[];
  final pattern = RegExp(
    r'(?:(오전|오후|아침|저녁|밤|새벽|낮)\s*)?(?:(\d{1,2})\s*:\s*(\d{2})|(\d{1,2})\s*시(?!간)(?:\s*(반|(\d{1,2})\s*분))?|(열두|열한|열|아홉|여덟|일곱|여섯|다섯|네|세|두|한)\s*시(?!간)(?:\s*(반|(\d{1,2})\s*분))?)',
  );

  for (final match in pattern.allMatches(text)) {
    final period = match.group(1);
    int? hour;
    var minute = 0;

    if (match.group(2) != null && match.group(3) != null) {
      hour = int.tryParse(match.group(2)!);
      minute = int.tryParse(match.group(3)!) ?? -1;
    } else if (match.group(4) != null) {
      hour = int.tryParse(match.group(4)!);
      if (match.group(5) == '반') {
        minute = 30;
      } else if (match.group(6) != null) {
        minute = int.tryParse(match.group(6)!) ?? -1;
      }
    } else if (match.group(7) != null) {
      hour = koreanHourWordMap[match.group(7)!];
      if (match.group(8) == '반') {
        minute = 30;
      } else if (match.group(9) != null) {
        minute = int.tryParse(match.group(9)!) ?? -1;
      }
    }

    if (hour == null || hour < 0 || hour > 23 || minute < 0 || minute > 59) {
      continue;
    }

    final isPm =
        period == '오후' || period == '저녁' || period == '밤' || period == '낮';
    final isAm = period == '오전' || period == '아침' || period == '새벽';

    final candidates = <String>{};
    if (isPm) {
      final h = hour < 12 ? hour + 12 : hour;
      candidates.add('${_pad2(h)}:${_pad2(minute)}');
    } else if (isAm) {
      final h = hour == 12 ? 0 : hour;
      candidates.add('${_pad2(h)}:${_pad2(minute)}');
    } else if (hour >= 13 || hour == 0 || hour == 12) {
      candidates.add('${_pad2(hour)}:${_pad2(minute)}');
    } else {
      // 오전/오후가 생략된 1~11시는 오전·오후 둘 다 허용 후보로 인정한다.
      candidates.add('${_pad2(hour)}:${_pad2(minute)}');
      candidates.add('${_pad2(hour + 12)}:${_pad2(minute)}');
    }

    results.add(MentionedClock(raw: match.group(0)!, candidates: candidates));
  }

  return results;
}

/// Option A 검증기:
/// 모델이 생성한 답변 [modelText]가 도구에서 생성된 [cards](Ground Truth)의 시각과
/// 일치하면 원문을 그대로 유지하고, 조회 결과에 없는 시각(환각)이나 잘못된 편(첫차/막차 오답 등)을
/// 말한 경우에만 카드 기반의 확정 문장으로 교체한다.
({String text, bool corrected, String? reason}) verifyAnswerAgainstCards({
  required String modelText,
  required List<AiInfoCard> cards,
}) {
  if (cards.isEmpty) {
    return (text: modelText, corrected: false, reason: null);
  }

  // 다중 카드(예: 날씨+셔틀)가 동시에 있는 턴은 단일 셔틀 템플릿으로 덮어쓰지 않고
  // 환각 시각 검사만 단일 교통 카드일 때 안전하게 적용한다.
  if (cards.length != 1) {
    return (text: modelText, corrected: false, reason: null);
  }

  final card = cards.single;
  final clocks = extractMentionedClocks(modelText);

  if (card is AiShuttleJourneyCard) {
    return _verifyShuttleJourney(modelText, card, clocks);
  }
  if (card is AiShuttleDeparturesCard) {
    return _verifyShuttleDepartures(modelText, card, clocks);
  }
  if (card is AiCityBusCard) {
    return _verifyCityBus(modelText, card, clocks);
  }
  return (text: modelText, corrected: false, reason: null);
}

({String text, bool corrected, String? reason}) _verifyCityBus(
  String modelText,
  AiCityBusCard card,
  List<MentionedClock> clocks,
) {
  final allowedTimes = <String>{
    for (final d in card.departures)
      if (!card.locationMode || d.isTerminusDeparture) d.departureTime,
    if (card.afterTime != null && card.afterTime!.isNotEmpty) card.afterTime!,
    if (card.departures.isEmpty &&
        card.lastDeparture != null &&
        card.lastDeparture!.isNotEmpty)
      card.lastDeparture!,
  };

  for (final clock in clocks) {
    if (clock.candidates.intersection(allowedTimes).isEmpty) {
      return (
        text: formatCityBusAnswer(card),
        corrected: true,
        reason: '조회 결과에 없는 시내버스 시각(${clock.raw}) 감지',
      );
    }
  }

  if (card.locationMode) {
    if (card.livePositions.isEmpty) {
      final mentionsUnavailable = _mentionsNoService(modelText) ||
          modelText.contains('기점');
      if (!mentionsUnavailable) {
        return (
          text: formatCityBusAnswer(card),
          corrected: true,
          reason: '실시간 버스 없음 결과를 오출력',
        );
      }
      return (text: modelText, corrected: false, reason: null);
    }

    final primary = card.livePositions.first;
    // 노선 번호와 현재 정류장을 모두 언급해야 정확한 실시간 위치 안내다.
    if (!modelText.contains(primary.routeName) ||
        !modelText.contains(primary.currentStation)) {
      return (
        text: formatCityBusAnswer(card),
        corrected: true,
        reason: '핵심 실시간 버스(${primary.routeName} · ${primary.currentStation}) 누락',
      );
    }

    // 남은 정거장 수 왜곡 검사 ("2정거장 전"인데 "다음 정류장"이라고 하거나 다른 숫자를 말한 경우)
    final allowedStops = <int>{
      for (final p in card.livePositions)
        if (p.stopsUntilTarget != null) p.stopsUntilTarget!,
    };
    for (final m in RegExp(r'(\d{1,2})\s*정(?:거장|류장)').allMatches(modelText)) {
      final n = int.tryParse(m.group(1)!);
      if (n != null && allowedStops.isNotEmpty && !allowedStops.contains(n)) {
        return (
          text: formatCityBusAnswer(card),
          corrected: true,
          reason: '실시간 남은 정거장 수(${m.group(0)}) 불일치',
        );
      }
    }
    if (primary.stopsUntilTarget != null &&
        primary.stopsUntilTarget! > 1 &&
        RegExp(r'다음\s*정류장').hasMatch(modelText)) {
      return (
        text: formatCityBusAnswer(card),
        corrected: true,
        reason: '${primary.stopsUntilTarget}정거장 전을 "다음 정류장"으로 오출력',
      );
    }
    return (text: modelText, corrected: false, reason: null);
  }

  if (card.departures.isEmpty) {
    final mentionsUnavailable = _mentionsNoService(modelText);
    if (!mentionsUnavailable) {
      return (
        text: formatCityBusAnswer(card),
        corrected: true,
        reason: '운행 없음 결과를 긍정 답변으로 오출력',
      );
    }
    return (text: modelText, corrected: false, reason: null);
  }

  final primaryDeparture = card.departures.first.departureTime;
  final mentionsPrimary = clocks.any(
    (c) => c.candidates.contains(primaryDeparture),
  );
  if (!mentionsPrimary) {
    return (
      text: formatCityBusAnswer(card),
      corrected: true,
      reason: '핵심 출발 시각($primaryDeparture) 누락 또는 불일치',
    );
  }
  return (text: modelText, corrected: false, reason: null);
}

/// 카드 데이터(Ground Truth)로 100% 정확한 시내버스 답변 문장을 생성한다.
String formatCityBusAnswer(AiCityBusCard card) {
  if (card.locationMode) {
    final refStop = card.referenceStopName ??
        (card.isHeadingToCampus ? card.departureOrigin : '${card.campus}캠퍼스');
    if (card.livePositions.isEmpty) {
      final directNext = card.departures
          .where((d) => d.isTerminusDeparture)
          .firstOrNull;
      if (directNext != null) {
        return '현재 $refStop 정류장으로 접근 중인 실시간 버스가 없어요. 기점(${directNext.origin ?? card.departureOrigin}) 다음 출발은 ${directNext.routeName}번 ${directNext.departureTime}이에요.';
      }
      return '현재 $refStop 정류장으로 접근 중인 실시간 버스가 없어요.';
    }
    final first = card.livePositions.first;
    final target = first.targetStopName ?? refStop;
    final distanceText = switch (first.stopsUntilTarget) {
      0 => '부근(곧 도착)',
      final n? => '$target까지 $n정거장 전',
      null => first.statusLabel,
    };
    return '지금 $target에 가장 가까운 버스는 ${first.routeName}번이고, 현재 ${first.currentStation}($distanceText)에 있어요.';
  }

  if (card.departures.isEmpty) {
    if (card.lastDeparture == null) {
      return '조건에 맞는 시내버스가 없어요.';
    }
    return '조건에 맞는 시내버스가 없어요. (막차 ${card.lastDeparture})';
  }
  final first = card.departures.first;
  return switch (card.intent) {
    ShuttleQueryIntent.first =>
      '${card.campus}캠퍼스 첫 시내버스는 ${first.routeName}번 ${first.departureTime} 출발이에요.',
    ShuttleQueryIntent.last =>
      '${card.campus}캠퍼스 막차 시내버스는 ${first.routeName}번 ${first.departureTime} 출발이에요.',
    ShuttleQueryIntent.list when card.matchingCount != null =>
      '조건에 맞는 시내버스는 ${card.matchingCount}편 남아 있고, 다음 버스는 ${first.routeName}번 ${first.departureTime} 출발이에요.',
    _ => () {
      final afterPart =
          (card.afterTime != null && card.afterTime!.isNotEmpty)
              ? '${card.afterTime} 이후 '
              : '';
      return '${card.campus}캠퍼스 $afterPart다음 시내버스는 ${first.routeName}번 ${first.departureTime} 출발이에요.';
    }(),
  };
}

({String text, bool corrected, String? reason}) _verifyShuttleJourney(
  String modelText,
  AiShuttleJourneyCard card,
  List<MentionedClock> clocks,
) {
  final allowedTimes = <String>{
    for (final j in card.journeys) ...[j.departureTime, j.arrivalTime],
    if (card.afterTime != null && card.afterTime!.isNotEmpty) card.afterTime!,
    if (card.arriveBy != null && card.arriveBy!.isNotEmpty) card.arriveBy!,
    if (card.journeys.isEmpty &&
        card.lastDeparture != null &&
        card.lastDeparture!.isNotEmpty)
      card.lastDeparture!,
  };

  for (final clock in clocks) {
    if (clock.candidates.intersection(allowedTimes).isEmpty) {
      return (
        text: formatShuttleJourneyAnswer(card),
        corrected: true,
        reason: '조회 결과에 없는 시각(${clock.raw}) 감지',
      );
    }
  }

  if (card.journeys.isEmpty) {
    final mentionsUnavailable = _mentionsNoService(modelText);
    if (!mentionsUnavailable) {
      return (
        text: formatShuttleJourneyAnswer(card),
        corrected: true,
        reason: '운행 없음 결과를 긍정 답변으로 오출력',
      );
    }
    return (text: modelText, corrected: false, reason: null);
  }

  final primaryDeparture = card.journeys.first.departureTime;
  final mentionsPrimary = clocks.any(
    (c) => c.candidates.contains(primaryDeparture),
  );
  if (!mentionsPrimary) {
    return (
      text: formatShuttleJourneyAnswer(card),
      corrected: true,
      reason: '핵심 출발 시각($primaryDeparture) 누락 또는 불일치',
    );
  }

  return (text: modelText, corrected: false, reason: null);
}

({String text, bool corrected, String? reason}) _verifyShuttleDepartures(
  String modelText,
  AiShuttleDeparturesCard card,
  List<MentionedClock> clocks,
) {
  final allowedTimes = <String>{
    for (final d in card.departures) d.departureTime,
    if (card.afterTime != null && card.afterTime!.isNotEmpty) card.afterTime!,
    if (card.departures.isEmpty &&
        card.lastDeparture != null &&
        card.lastDeparture!.isNotEmpty)
      card.lastDeparture!,
  };

  for (final clock in clocks) {
    if (clock.candidates.intersection(allowedTimes).isEmpty) {
      return (
        text: formatShuttleDeparturesAnswer(card),
        corrected: true,
        reason: '조회 결과에 없는 시각(${clock.raw}) 감지',
      );
    }
  }

  if (card.departures.isEmpty) {
    final mentionsUnavailable = _mentionsNoService(modelText);
    if (!mentionsUnavailable) {
      return (
        text: formatShuttleDeparturesAnswer(card),
        corrected: true,
        reason: '운행 없음 결과를 긍정 답변으로 오출력',
      );
    }
    return (text: modelText, corrected: false, reason: null);
  }

  final primaryDeparture = card.departures.first.departureTime;
  final mentionsPrimary = clocks.any(
    (c) => c.candidates.contains(primaryDeparture),
  );
  if (!mentionsPrimary) {
    return (
      text: formatShuttleDeparturesAnswer(card),
      corrected: true,
      reason: '핵심 출발 시각($primaryDeparture) 누락 또는 불일치',
    );
  }

  return (text: modelText, corrected: false, reason: null);
}

/// 카드 데이터(Ground Truth)로 100% 정확한 셔틀 구간 답변 문장을 생성한다.
String formatShuttleJourneyAnswer(AiShuttleJourneyCard card) {
  final datePrefix =
      card.dateLabel.startsWith('오늘') ? '' : '${card.dateLabel} ';

  if (card.journeys.isEmpty) {
    if (card.arriveBy != null && card.arriveBy!.isNotEmpty) {
      final afterPart =
          (card.afterTime != null && card.afterTime!.isNotEmpty)
              ? '${card.afterTime} 이후 출발해 '
              : '';
      return '$datePrefix${card.origin}에서 ${card.destination}까지 $afterPart${card.arriveBy} 이전에 도착하는 셔틀이 없어요.';
    }
    if (card.lastDeparture == null) {
      return '$datePrefix${card.origin}에서 ${card.destination} 방면 직통 셔틀 운행이 없어요.';
    }
    return '$datePrefix${card.origin}에서 ${card.destination} 가는 조건에 맞는 셔틀이 없어요. (막차 ${card.lastDeparture})';
  }

  final first = card.journeys.first;
  final durationText = first.durationMinutes > 0
      ? ', ${first.durationMinutes}분 소요'
      : '';

  return switch (card.intent) {
    ShuttleQueryIntent.first =>
      '$datePrefix${card.origin}에서 ${card.destination} 가는 첫차는 ${first.departureTime} 출발(${first.arrivalTime} 도착$durationText)이에요.',
    ShuttleQueryIntent.last =>
      '$datePrefix${card.origin}에서 ${card.destination} 가는 막차는 ${first.departureTime} 출발(${first.arrivalTime} 도착$durationText)이에요.',
    ShuttleQueryIntent.arriveBy when card.arriveBy != null =>
      '$datePrefix${card.arriveBy}까지 ${card.destination}에 도착하려면 ${card.origin}에서 ${first.departureTime}에 출발하는 셔틀(${first.arrivalTime} 도착$durationText)을 타면 돼요.',
    ShuttleQueryIntent.list when card.matchingCount != null =>
      '$datePrefix${card.origin}에서 ${card.destination} 가는 셔틀은 ${card.matchingCount}편 남아 있고, 가장 빠른 차는 ${first.departureTime} 출발(${first.arrivalTime} 도착)이에요.',
    _ => () {
      final afterPart =
          (card.afterTime != null && card.afterTime!.isNotEmpty)
              ? '${card.afterTime} 이후 '
              : '';
      return '$datePrefix${card.origin}에서 ${card.destination} 가는 $afterPart다음 셔틀은 ${first.departureTime} 출발(${first.arrivalTime} 도착$durationText)이에요.';
    }(),
  };
}

/// 카드 데이터(Ground Truth)로 100% 정확한 캠퍼스 전체 셔틀 답변 문장을 생성한다.
String formatShuttleDeparturesAnswer(AiShuttleDeparturesCard card) {
  final datePrefix =
      card.dateLabel.startsWith('오늘') ? '' : '${card.dateLabel} ';

  if (card.departures.isEmpty) {
    if (card.lastDeparture == null) {
      return '$datePrefix${card.campus}캠퍼스 셔틀 운행이 없어요.';
    }
    return '$datePrefix${card.campus}캠퍼스 조건에 맞는 셔틀이 없어요. (막차 ${card.lastDeparture})';
  }

  final first = card.departures.first;
  return switch (card.intent) {
    ShuttleQueryIntent.first =>
      '$datePrefix${card.campus}캠퍼스 첫차는 ${first.departureTime}(${first.routeName})이에요.',
    ShuttleQueryIntent.last =>
      '$datePrefix${card.campus}캠퍼스 막차는 ${first.departureTime}(${first.routeName})이에요.',
    ShuttleQueryIntent.list when card.matchingCount != null =>
      '$datePrefix${card.campus}캠퍼스 셔틀은 ${card.matchingCount}편 남아 있고, 다음 차는 ${first.departureTime}(${first.routeName})이에요.',
    _ => () {
      final afterPart =
          (card.afterTime != null && card.afterTime!.isNotEmpty)
              ? '${card.afterTime} 이후 '
              : '';
      return '$datePrefix${card.campus}캠퍼스 $afterPart다음 셔틀은 ${first.departureTime}(${first.routeName})이에요.';
    }(),
  };
}

/// 카드 데이터(Ground Truth)로 100% 정확한 1호선 지하철 답변 문장을 생성한다.
String formatSubwayAnswer(AiSubwayCard card) {
  final parts = <String>[];
  card.trainsByDirection.forEach((direction, trains) {
    if (trains.isEmpty) return;
    final first = trains.first;
    final expressTag = first.isExpress ? ' 급행' : '';
    parts.add(
      '$direction 다음 열차는 ${first.departureTime}(${first.destination}행$expressTag)',
    );
  });
  if (parts.isEmpty) {
    return '${card.stationName}역(${card.dayType}) 조건에 맞는 1호선 열차가 없어요.';
  }
  return '${card.stationName}역 1호선(${card.dayType}) ${parts.join(', ')}이에요.';
}

/// 카드 데이터(Ground Truth)로 100% 정확한 날씨 답변 문장을 생성한다.
String formatWeatherAnswer(AiWeatherCard card) {
  final temp = card.temperature;
  final tempStr =
      temp == null
          ? ''
          : (temp == temp.roundToDouble()
                ? '${temp.toInt()}°C'
                : '${temp.toStringAsFixed(1)}°C');
  final cond = card.condition.label;
  final extras = <String>[
    if (card.minTemp != null && card.maxTemp != null)
      '최저 ${card.minTemp!.round()}° / 최고 ${card.maxTemp!.round()}°',
    if (card.rainProbability != null) '강수확률 ${card.rainProbability}%',
  ];
  final extraText = extras.isEmpty ? '' : ' (${extras.join(', ')})';
  if (tempStr.isEmpty) {
    return '${card.campus}캠퍼스 현재 날씨는 $cond예요.$extraText';
  }
  return '${card.campus}캠퍼스 현재 날씨는 $cond, 기온은 $tempStr예요.$extraText';
}

/// 카드 데이터(Ground Truth)로 100% 정확한 공지사항 답변 문장을 생성한다.
String formatNoticesAnswer(AiNoticesCard card) {
  if (card.notices.isEmpty) {
    return card.keyword != null
        ? '"${card.keyword}" 관련 공지사항이 없어요.'
        : '등록된 공지사항이 없어요.';
  }
  final latest = card.notices.first;
  final prefix = card.keyword != null ? '"${card.keyword}" 관련 ' : '최근 ';
  if (card.notices.length == 1) {
    return '$prefix공지 1건이 있어요. "${latest.title}"';
  }
  return '$prefix공지 ${card.notices.length}건이 있어요. 가장 최근 공지는 "${latest.title}"예요.';
}

/// 임의의 [AiInfoCard]에서 Ground Truth 기반 확정 답변을 생성한다.
String formatInfoCardAnswer(AiInfoCard card) {
  return switch (card) {
    AiShuttleJourneyCard() => formatShuttleJourneyAnswer(card),
    AiShuttleDeparturesCard() => formatShuttleDeparturesAnswer(card),
    AiCityBusCard() => formatCityBusAnswer(card),
    AiSubwayCard() => formatSubwayAnswer(card),
    AiTrainCard() => '열차 시간표를 아래 카드에서 확인해 보세요.',
    AiWeatherCard() => formatWeatherAnswer(card),
    AiNoticesCard() => formatNoticesAnswer(card),
    AiShuttleStationsCard() =>
      card.stations.length == 1
          ? '${card.stations.first.name} 정류장 위치를 아래 카드에서 확인해 보세요.'
          : '셔틀 정류장 ${card.totalCount ?? card.stations.length}곳의 위치를 아래 카드에서 확인해 보세요.',
    AiTaxiPartyCard() => '택시팟을 아래 카드에서 확인해 보세요.',
  };
}
