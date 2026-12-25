import 'package:intl/intl.dart';

/// 셔틀 질문의 핵심 의도.
/// 3B 모델이 첫차·막차·다음차·도착마감을 혼동하지 않도록 Dart에서 확정 분류한다.
enum ShuttleQueryIntent {
  /// 지금(또는 지정 시각) 이후 가장 빠른 다음 차
  next,

  /// 해당 날짜의 첫차
  first,

  /// 해당 날짜의 막차
  last,

  /// 특정 시각까지 도착하기 위해 타야 하는 가장 늦은 차
  arriveBy,

  /// 전체 목록 또는 남은 편수 확인
  list,
}

/// 한국어 날짜·요일 표현을 결정론적으로 해석한 결과.
class ResolvedKoreanDate {
  const ResolvedKoreanDate({
    required this.date,
    required this.dateStr,
    required this.weekday,
    this.explicitWeekday,
  });

  final DateTime date;
  final String dateStr;
  final int weekday;

  /// 질문에 특정 요일(예: "토요일")이 명시되어 있었다면 1(월)~7(일).
  final int? explicitWeekday;
}

/// 원본 사용자 질문에서 Dart가 결정론적으로 추출·계산한 셔틀 시간 제약.
class ShuttleQueryConstraints {
  const ShuttleQueryConstraints({
    this.resolvedDate,
    this.intent = ShuttleQueryIntent.next,
    this.afterTime,
    this.beforeTime,
    this.arriveBy,
    this.offsetMinutes,
    this.bufferMinutes,
    this.asksCount = false,
  });

  final ResolvedKoreanDate? resolvedDate;
  final ShuttleQueryIntent intent;
  final String? afterTime;
  final String? beforeTime;
  final String? arriveBy;
  final int? offsetMinutes;
  final int? bufferMinutes;
  final bool asksCount;

  bool get hasAnyConstraint =>
      resolvedDate != null ||
      afterTime != null ||
      beforeTime != null ||
      arriveBy != null ||
      intent != ShuttleQueryIntent.next;
}

String weekdayKorean(int weekday) {
  const days = ['월', '화', '수', '목', '금', '토', '일'];
  return days[(weekday - 1).clamp(0, 6)];
}

String _formatHm(DateTime value) => DateFormat('HH:mm').format(value);

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

const Map<String, int> _koreanWeekdayMap = {
  '월': DateTime.monday,
  '화': DateTime.tuesday,
  '수': DateTime.wednesday,
  '목': DateTime.thursday,
  '금': DateTime.friday,
  '토': DateTime.saturday,
  '일': DateTime.sunday,
};

String normalizeAiPlace(String raw) =>
    raw.toLowerCase().replaceAll(RegExp(r'[\s\(\)\[\]\-·]'), '');

const Map<String, int> koreanHourWordMap = {
  '열두': 12,
  '열한': 11,
  '열': 10,
  '아홉': 9,
  '여덟': 8,
  '일곱': 7,
  '여섯': 6,
  '다섯': 5,
  '네': 4,
  '세': 3,
  '두': 2,
  '한': 1,
};

/// 한국어 날짜·요일 표현("내일", "모레", "이번 주 토요일", "다음 주 수요일", "12월 26일" 등)을
/// [now] 기준으로 정확히 계산한다.
ResolvedKoreanDate? resolveKoreanDate(String text, DateTime now) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;
  final today = _dateOnly(now);

  // 1) ISO yyyy-MM-dd
  final isoMatch = RegExp(r'(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(trimmed);
  if (isoMatch != null) {
    final y = int.tryParse(isoMatch.group(1)!);
    final m = int.tryParse(isoMatch.group(2)!);
    final d = int.tryParse(isoMatch.group(3)!);
    if (y != null && m != null && d != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
      final dt = DateTime(y, m, d);
      if (dt.month == m && dt.day == d) {
        return ResolvedKoreanDate(
          date: dt,
          dateStr: DateFormat('yyyy-MM-dd').format(dt),
          weekday: dt.weekday,
        );
      }
    }
  }

  // 2) M월 D일
  final mdMatch = RegExp(r'(\d{1,2})\s*월\s*(\d{1,2})\s*일').firstMatch(trimmed);
  if (mdMatch != null) {
    final m = int.tryParse(mdMatch.group(1)!);
    final d = int.tryParse(mdMatch.group(2)!);
    if (m != null && d != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
      var candidate = DateTime(today.year, m, d);
      if (candidate.month == m && candidate.day == d) {
        if (today.difference(candidate).inDays > 180) {
          candidate = DateTime(today.year + 1, m, d);
        }
        return ResolvedKoreanDate(
          date: candidate,
          dateStr: DateFormat('yyyy-MM-dd').format(candidate),
          weekday: candidate.weekday,
        );
      }
    }
  }

  // 3) 요일 표현 (이번 주/다음 주/돌아오는/차주/금주 + 월~일요일 또는 월~일욜)
  final weekdayMatch = RegExp(
    r'(?:(이번\s*주|금주|다음\s*주|담주|내주|돌아오는|다음)\s*)?([월화수목금토일])(?:요일|욜)',
  ).firstMatch(trimmed);
  if (weekdayMatch != null) {
    final modifier = (weekdayMatch.group(1) ?? '').replaceAll(RegExp(r'\s+'), '');
    final dayChar = weekdayMatch.group(2)!;
    final targetWeekday = _koreanWeekdayMap[dayChar]!;
    final thisMonday = today.subtract(Duration(days: today.weekday - 1));

    late final DateTime target;
    if (modifier == '다음주' || modifier == '담주' || modifier == '내주') {
      target = thisMonday.add(Duration(days: 7 + (targetWeekday - 1)));
    } else if (modifier == '이번주' || modifier == '금주') {
      target = thisMonday.add(Duration(days: targetWeekday - 1));
    } else if (modifier == '다음' || modifier == '돌아오는') {
      var diff = (targetWeekday - today.weekday + 7) % 7;
      if (diff == 0) diff = 7;
      target = today.add(Duration(days: diff));
    } else {
      final diff = (targetWeekday - today.weekday + 7) % 7;
      target = today.add(Duration(days: diff));
    }

    return ResolvedKoreanDate(
      date: target,
      dateStr: DateFormat('yyyy-MM-dd').format(target),
      weekday: target.weekday,
      explicitWeekday: targetWeekday,
    );
  }

  // 4) 상대 일수: 어제, 오늘, 내일, 모레, 글피, N일 뒤/후
  if (trimmed.contains('글피')) {
    final target = today.add(const Duration(days: 3));
    return ResolvedKoreanDate(
      date: target,
      dateStr: DateFormat('yyyy-MM-dd').format(target),
      weekday: target.weekday,
    );
  }
  if (trimmed.contains('모레')) {
    final target = today.add(const Duration(days: 2));
    return ResolvedKoreanDate(
      date: target,
      dateStr: DateFormat('yyyy-MM-dd').format(target),
      weekday: target.weekday,
    );
  }
  if (trimmed.contains('내일')) {
    final target = today.add(const Duration(days: 1));
    return ResolvedKoreanDate(
      date: target,
      dateStr: DateFormat('yyyy-MM-dd').format(target),
      weekday: target.weekday,
    );
  }
  if (trimmed.contains('어제')) {
    final target = today.subtract(const Duration(days: 1));
    return ResolvedKoreanDate(
      date: target,
      dateStr: DateFormat('yyyy-MM-dd').format(target),
      weekday: target.weekday,
    );
  }
  final daysLaterMatch = RegExp(r'(\d{1,2})\s*일\s*(?:뒤|후)').firstMatch(trimmed);
  if (daysLaterMatch != null) {
    final offset = int.tryParse(daysLaterMatch.group(1)!);
    if (offset != null && offset >= 1 && offset <= 30) {
      final target = today.add(Duration(days: offset));
      return ResolvedKoreanDate(
        date: target,
        dateStr: DateFormat('yyyy-MM-dd').format(target),
        weekday: target.weekday,
      );
    }
  }

  // 5) 주말 / 평일
  final weekendMatch = RegExp(r'(다음\s*주|담주|다음)?\s*주말').firstMatch(trimmed);
  if (weekendMatch != null) {
    final isNext = (weekendMatch.group(1) ?? '').trim().isNotEmpty;
    final thisMonday = today.subtract(Duration(days: today.weekday - 1));
    final DateTime target;
    if (isNext) {
      target = thisMonday.add(const Duration(days: 7 + 5)); // 다음 주 토요일
    } else if (today.weekday >= DateTime.saturday) {
      target = today;
    } else {
      target = thisMonday.add(const Duration(days: 5)); // 이번 주 토요일
    }
    return ResolvedKoreanDate(
      date: target,
      dateStr: DateFormat('yyyy-MM-dd').format(target),
      weekday: target.weekday,
    );
  }

  if (trimmed.contains('평일')) {
    final DateTime target;
    if (today.weekday >= DateTime.saturday) {
      final daysToMonday = (DateTime.monday - today.weekday + 7) % 7;
      target = today.add(Duration(days: daysToMonday));
    } else {
      target = today;
    }
    return ResolvedKoreanDate(
      date: target,
      dateStr: DateFormat('yyyy-MM-dd').format(target),
      weekday: target.weekday,
    );
  }

  if (trimmed.contains('오늘')) {
    return ResolvedKoreanDate(
      date: today,
      dateStr: DateFormat('yyyy-MM-dd').format(today),
      weekday: today.weekday,
    );
  }

  return null;
}

/// 한국어 구어체/24시간제 시각 문자열을 [DateTime]으로 파싱한다.
/// - 지원: "16:00", "07:40:00", "오후 4시", "2시 반", "세 시 반", "14시반", "정오", "자정"
/// - 오전/오후 생략 시 셔틀 운행 시간대(06~23시)와 [now]를 고려해 1~6시는 오후(13~18시)로 보정한다.
DateTime? parseKoreanClock(
  DateTime baseDay,
  String? raw, {
  DateTime? now,
  bool inferCampusAmPm = false,
}) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  if (trimmed.contains('정오')) {
    return DateTime(baseDay.year, baseDay.month, baseDay.day, 12, 0);
  }
  if (trimmed.contains('자정')) {
    return DateTime(baseDay.year, baseDay.month, baseDay.day, 0, 0);
  }

  final isPm =
      trimmed.contains('오후') ||
      trimmed.contains('저녁') ||
      trimmed.contains('밤') ||
      trimmed.contains('낮');
  final isAm =
      trimmed.contains('오전') ||
      trimmed.contains('아침') ||
      trimmed.contains('새벽');

  int? hour;
  var minute = 0;
  var second = 0;
  var isExplicit24h = false;

  // 1) HH:mm(:ss)
  final colonMatch = RegExp(
    r'(\d{1,2})\s*:\s*(\d{1,2})(?::(\d{1,2}))?',
  ).firstMatch(trimmed);
  if (colonMatch != null) {
    final hourStr = colonMatch.group(1)!;
    hour = int.tryParse(hourStr);
    isExplicit24h =
        !isPm && !isAm && hourStr.length == 2 && hourStr.startsWith('0');
    minute = int.tryParse(colonMatch.group(2)!) ?? 0;
    second = int.tryParse(colonMatch.group(3) ?? '0') ?? 0;
  } else {
    // 2) N시 (M분 | 반)?  — "N시간"은 제외
    final siMatch = RegExp(
      r'(\d{1,2})\s*시(?!간)(?:\s*(반|(\d{1,2})\s*분?))?',
    ).firstMatch(trimmed);
    if (siMatch != null) {
      hour = int.tryParse(siMatch.group(1)!);
      final tail = siMatch.group(2);
      if (tail == '반') {
        minute = 30;
      } else if (siMatch.group(3) != null) {
        minute = int.tryParse(siMatch.group(3)!) ?? 0;
      }
    } else {
      // 3) 한글 수사 시각: "세 시 반", "두시", "열한 시 20분" ("한 시간" 제외)
      final wordMatch = RegExp(
        r'(열두|열한|열|아홉|여덟|일곱|여섯|다섯|네|세|두|한)\s*시(?!간)(?:\s*(반|(\d{1,2})\s*분?))?',
      ).firstMatch(trimmed);
      if (wordMatch != null) {
        hour = koreanHourWordMap[wordMatch.group(1)!];
        final tail = wordMatch.group(2);
        if (tail == '반') {
          minute = 30;
        } else if (wordMatch.group(3) != null) {
          minute = int.tryParse(wordMatch.group(3)!) ?? 0;
        }
      } else {
        // 4) 순수 숫자 (예: "16")
        final bareMatch = RegExp(r'^(\d{1,2})$').firstMatch(trimmed);
        if (bareMatch != null) {
          hour = int.tryParse(bareMatch.group(1)!);
        }
      }
    }
  }

  if (hour == null || minute < 0 || minute > 59 || second < 0 || second > 59) {
    return null;
  }

  if (isPm && hour < 12) {
    hour += 12;
  } else if (isAm && hour == 12) {
    hour = 0;
  } else if (!isPm &&
      !isAm &&
      !isExplicit24h &&
      inferCampusAmPm &&
      hour >= 1 &&
      hour <= 11) {
    if (hour <= 6) {
      // 새벽 1~6시 셔틀은 없으므로 13~18시(오후)로 해석한다.
      hour += 12;
    } else if (now != null &&
        baseDay.year == now.year &&
        baseDay.month == now.month &&
        baseDay.day == now.day) {
      // 오늘 기준 오전 7~11시가 이미 지났으면 같은 숫자의 오후(19~23시)로 해석한다.
      final amCandidate = DateTime(
        baseDay.year,
        baseDay.month,
        baseDay.day,
        hour,
        minute,
      );
      if (amCandidate.isBefore(now) && hour + 12 <= 23) {
        hour += 12;
      }
    }
  }

  if (hour < 0 || hour > 23) return null;
  return DateTime(baseDay.year, baseDay.month, baseDay.day, hour, minute, second);
}

/// 문자열 내 소요 시간(분)을 파싱한다.
/// 예: "75분" -> 75, "1시간 15분" -> 75, "1시간 반" -> 90, "한 시간" -> 60, "반시간" -> 30.
int? parseKoreanDurationMinutes(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;

  // 1) "반시간" / "반 시간"
  if (RegExp(r'(?:^|[^가-힣0-9])반\s*시간').hasMatch(trimmed)) {
    return 30;
  }

  // 2) "N시간 M분" / "N시간 반" / "N시간" / "한 시간 반"
  final hourDurMatch = RegExp(
    r'(?:(\d{1,2})|(열두|열한|열|아홉|여덟|일곱|여섯|다섯|네|세|두|한))\s*시간(?:\s*(반|(\d{1,2})\s*분))?',
  ).firstMatch(trimmed);
  if (hourDurMatch != null) {
    final hours = hourDurMatch.group(1) != null
        ? int.tryParse(hourDurMatch.group(1)!)
        : koreanHourWordMap[hourDurMatch.group(2)!];
    if (hours != null && hours > 0 && hours <= 12) {
      var mins = hours * 60;
      if (hourDurMatch.group(3) == '반') {
        mins += 30;
      } else if (hourDurMatch.group(4) != null) {
        mins += int.tryParse(hourDurMatch.group(4)!) ?? 0;
      }
      return mins;
    }
  }

  // 3) "75분", "15분" (단, "N시 15분"의 분 부분은 제외)
  final minMatch = RegExp(
    r'(?<![:\d시]\s*)(\d{1,3})\s*분',
  ).firstMatch(trimmed);
  if (minMatch != null) {
    // 앞 문맥이 "시 15분" 형태면 시각의 일부이므로 제외한다.
    final before = trimmed.substring(0, minMatch.start);
    if (!RegExp(r'(?:\d{1,2}|한|두|세|네|다섯|여섯|일곱|여덟|아홉|열|열한|열두)\s*시\s*$')
        .hasMatch(before)) {
      final mins = int.tryParse(minMatch.group(1)!);
      if (mins != null && mins > 0 && mins <= 720) {
        return mins;
      }
    }
  }

  return null;
}

const String _clockTokenPattern =
    r'(?:(?:오전|오후|아침|저녁|밤|낮|새벽)\s*)?(?:\d{1,2}\s*:\s*\d{2}|\d{1,2}\s*시(?!간)(?:\s*(?:반|\d{1,2}\s*분?))?|(?:열두|열한|열|아홉|여덟|일곱|여섯|다섯|네|세|두|한)\s*시(?!간)(?:\s*(?:반|\d{1,2}\s*분?))?|정오|자정)';

const String _durationTokenPattern =
    r'(?:반\s*시간|(?:\d{1,2}|열두|열한|열|아홉|여덟|일곱|여섯|다섯|네|세|두|한)\s*시간(?:\s*(?:반|\d{1,2}\s*분))?|\d{1,3}\s*분)';

/// 원본 사용자 질문에서 날짜·의도·출발 기준 시각·도착 마감 시각·오프셋을
/// 100% 결정론적으로 추출한다.
ShuttleQueryConstraints parseShuttleConstraints(
  String userMessage,
  DateTime now,
) {
  final text = userMessage.trim();
  if (text.isEmpty) return const ShuttleQueryConstraints();

  final resolvedDate = resolveKoreanDate(text, now);
  final targetDay = resolvedDate?.date ?? _dateOnly(now);
  final isToday =
      targetDay.year == now.year &&
      targetDay.month == now.month &&
      targetDay.day == now.day;

  DateTime? parseClock(String raw) => parseKoreanClock(
    targetDay,
    raw,
    now: now,
    inferCampusAmPm: true,
  );

  String? afterTime;
  String? beforeTime;
  String? arriveBy;
  int? offsetMinutes;
  int? bufferMinutes;

  // 1) 도착 마감(arriveBy) 추출
  // 예: "3시까지 도착", "2시 반 KTX 10분 전까지 도착", "15:00 전에 도착", "3시 수업 맞춰 가려면"
  final arriveWithBufferMatch = RegExp(
    '($_clockTokenPattern)[^\\n]{0,18}?($_durationTokenPattern)\\s*(?:전|일찍|여유|미리)[^\\n]{0,12}?(?:도착|가야|가려면|까지)',
  ).firstMatch(text);
  if (arriveWithBufferMatch != null) {
    final targetClock = parseClock(arriveWithBufferMatch.group(1)!);
    final buf = parseKoreanDurationMinutes(arriveWithBufferMatch.group(2)!);
    if (targetClock != null && buf != null) {
      bufferMinutes = buf;
      final deadline = targetClock.subtract(Duration(minutes: buf));
      arriveBy = _formatHm(deadline);
    }
  }

  if (arriveBy == null) {
    // 예: "3시까지 천안아산역 도착", "2시 30분까지 가야 해", "14:30 전에 도착", "3시 KTX 타야 해"
    final arriveMatch = RegExp(
      '($_clockTokenPattern)\\s*(?:까지|전에|전까지|에\\s*맞춰|맞춰(?:서)?|까지\\s*\\S+\\s*)\\s*(?:[가-힣a-zA-Z0-9()]+\\s*){0,3}(?:도착|가야|가려면|들어가야|들어가려면|닿|와야|오려면)',
    ).firstMatch(text);
    final trainMatch = RegExp(
      '($_clockTokenPattern)\\s*(?:ktx|KTX|기차|열차|시외버스|고속버스|수업|강의|시험|약속|출발\\s*기차)[^\\n]{0,14}?(?:타야|타려면|맞춰|전|까지|인데)',
    ).firstMatch(text);
    final rawArrive = arriveMatch?.group(1) ?? trainMatch?.group(1);
    if (rawArrive != null) {
      final dt = parseClock(rawArrive);
      if (dt != null) {
        // 별도로 "10분 전/미리/여유" 버퍼가 문장 안에 있는지 확인
        final bufMatch = RegExp(
          '($_durationTokenPattern)\\s*(?:전|일찍|여유|미리)',
        ).firstMatch(text);
        final buf = bufMatch == null
            ? null
            : parseKoreanDurationMinutes(bufMatch.group(1)!);
        if (buf != null) {
          bufferMinutes = buf;
          arriveBy = _formatHm(dt.subtract(Duration(minutes: buf)));
        } else {
          arriveBy = _formatHm(dt);
        }
      }
    }
  }

  // 2) "HH시 (수업/강의/회의) N분(짜리) 끝나고" -> baseClock + duration
  final clockPlusDurMatch = RegExp(
    '($_clockTokenPattern)[^\\n]{0,12}?($_durationTokenPattern)(?:짜리)?[^\\n]{0,12}?(?:끝나고|끝나면|마치고|뒤|후)',
  ).firstMatch(text);
  if (clockPlusDurMatch != null && arriveBy == null) {
    final baseClock = parseClock(clockPlusDurMatch.group(1)!);
    final dur = parseKoreanDurationMinutes(clockPlusDurMatch.group(2)!);
    if (baseClock != null && dur != null) {
      offsetMinutes = dur;
      afterTime = _formatHm(baseClock.add(Duration(minutes: dur)));
    }
  }

  // 3) 범위 표현: "4시에서 6시 사이", "14시부터 16시까지"
  final rangeMatch = RegExp(
    '($_clockTokenPattern)\\s*(?:에서|부터|~|-)\\s*($_clockTokenPattern)\\s*(?:사이|까지|전)',
  ).firstMatch(text);
  if (rangeMatch != null) {
    final startDt = parseClock(rangeMatch.group(1)!);
    final endDt = parseClock(rangeMatch.group(2)!);
    if (startDt != null) afterTime ??= _formatHm(startDt);
    if (endDt != null) beforeTime ??= _formatHm(endDt);
  }

  // 4) 명시적 출발 이후/이전 표현
  if (afterTime == null) {
    final afterMatch = RegExp(
      '($_clockTokenPattern)\\s*(?:이후|부터|지나서|넘어|넘어서|끝나고|끝나면|마치고|출발)',
    ).firstMatch(text);
    if (afterMatch != null) {
      final dt = parseClock(afterMatch.group(1)!);
      if (dt != null) afterTime = _formatHm(dt);
    }
  }
  if (beforeTime == null && arriveBy == null) {
    final beforeMatch = RegExp(
      '($_clockTokenPattern)\\s*(?:이전|전에\\s*출발|전\\s*셔틀|까지\\s*출발)',
    ).firstMatch(text);
    if (beforeMatch != null) {
      final dt = parseClock(beforeMatch.group(1)!);
      if (dt != null) beforeTime = _formatHm(dt);
    }
  }

  // 5) 상대 소요/대기 시간 오프셋 (now + duration)
  // 예: "정류장까지 15분 걸리는데", "걸어서 15분", "75분 수업 끝나고", "5시간 뒤에 수업 끝나는데", "1시간 반 뒤"
  if (afterTime == null && isToday) {
    final relOffsetMatch = RegExp(
      '($_durationTokenPattern)\\s*(?:정도|쯤|가량)?\\s*(?:짜리\\s*)?(?:(?:수업|강의|시험|회의|점심|밥|준비)\\s*)?(?:걸리|걸려|소요|뒤|후|있다가|끝나고|끝나면|마치고|나가|출발)',
    ).firstMatch(text);
    final walkMatch = RegExp(
      '(?:정류장까지|걸어서|도보로?|이동(?:시간)?|준비(?:하는\\s*데)?)\\s*($_durationTokenPattern)',
    ).firstMatch(text);
    final rawDur = relOffsetMatch?.group(1) ?? walkMatch?.group(1);
    if (rawDur != null) {
      // 도착 버퍼로 이미 사용한 "N분 전"은 제외
      final matchStart = (relOffsetMatch ?? walkMatch)!.start;
      final tailSlice = text.substring(matchStart);
      final isArrivalBuffer =
          RegExp('^$_durationTokenPattern\\s*(?:전|일찍|여유|미리)').hasMatch(tailSlice);
      if (!isArrivalBuffer) {
        final mins = parseKoreanDurationMinutes(rawDur);
        if (mins != null) {
          offsetMinutes = mins;
          afterTime = _formatHm(now.add(Duration(minutes: mins)));
        }
      }
    }
  }

  // 6) 단순 시각 언급("오후 4시 셔틀", "2시 반 차") — 도착 마감이 아닐 때 afterTime으로 보정
  if (afterTime == null && beforeTime == null && arriveBy == null) {
    final singleClockMatch = RegExp(
      '($_clockTokenPattern)\\s*(?:쯤|경|정도|대)?\\s*(?:셔틀|버스|차|시간표|출발)',
    ).firstMatch(text);
    if (singleClockMatch != null) {
      final dt = parseClock(singleClockMatch.group(1)!);
      if (dt != null) afterTime = _formatHm(dt);
    }
  }

  // 7) 질문 의도 분류
  final asksCount = RegExp(
    r'몇\s*(?:대|편|번)\s*(?:남|있|운행|다니)|남은\s*(?:셔틀|차|편)',
  ).hasMatch(text);
  final asksFirst = RegExp(
    r'첫\s*차|첫\s*셔틀|맨\s*처음|가장\s*이른|제일\s*이른',
  ).hasMatch(text);
  final asksLast = RegExp(
    r'막\s*차|마지막\s*(?:차|셔틀|버스|편)|끝\s*차|제일\s*늦은|가장\s*늦은',
  ).hasMatch(text);
  final asksList = RegExp(
    r'전체|모두|전부|다\s*알려|시간표\s*다',
  ).hasMatch(text);

  final ShuttleQueryIntent intent;
  if (arriveBy != null) {
    intent = ShuttleQueryIntent.arriveBy;
  } else if (asksLast) {
    intent = ShuttleQueryIntent.last;
  } else if (asksFirst && afterTime == null) {
    intent = ShuttleQueryIntent.first;
  } else if (asksList || asksCount) {
    intent = ShuttleQueryIntent.list;
  } else {
    intent = ShuttleQueryIntent.next;
  }

  return ShuttleQueryConstraints(
    resolvedDate: resolvedDate,
    intent: intent,
    afterTime: afterTime,
    beforeTime: beforeTime,
    arriveBy: arriveBy,
    offsetMinutes: offsetMinutes,
    bufferMinutes: bufferMinutes,
    asksCount: asksCount,
  );
}
