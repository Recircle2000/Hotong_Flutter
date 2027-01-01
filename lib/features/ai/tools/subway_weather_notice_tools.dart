import 'package:flutter_local_ai/flutter_local_ai.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/notice/models/notice_model.dart';
import 'package:hsro/features/notice/repository/notice_repository.dart';
import 'package:hsro/features/notice/viewmodel/notice_viewmodel.dart';
import 'package:hsro/features/subway/repository/subway_repository.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/repository/weather_repository.dart';
import 'package:hsro/features/weather/viewmodel/weather_viewmodel.dart';
import 'package:intl/intl.dart';

/// 자정을 넘긴 시각(00:01 등)은 그날 운행의 맨 끝(막차)으로 본다.
/// 지금이 새벽이면 곧 올 열차이므로 그대로 둔다.
DateTime? _inSubwayServiceDay(DateTime? dt, DateTime now) {
  const dayStartHour = 4;
  if (dt == null || dt.hour >= dayStartHour || now.hour < dayStartHour) {
    return dt;
  }
  return DateTime(dt.year, dt.month, dt.day + 1, dt.hour, dt.minute, dt.second);
}

LocalAiTool buildSubwayTool({
  required SubwayRepository subwayRepo,
  required DateTime Function() nowFn,
  required AiToolTracer runTraced,
  AiInfoCardCallback? onCard,
  AiSuggestionsCallback? onSuggestions,
}) {
  return LocalAiTool(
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
      final rawStation = argString(arguments, 'stationName');
      final station = normalizeSubwayStationName(rawStation);
      final rawNorm = normalizeAiPlace(rawStation ?? '');
      final mappedFromCheonanAsan =
          rawNorm.contains('천안아산') || rawNorm.contains('ktx');
      final rawDayType = argString(arguments, 'dayType');
      final dayType = (rawDayType == '평일' || rawDayType == '주말')
          ? rawDayType!
          : (now.weekday >= DateTime.saturday ? '주말' : '평일');
      final rawDirection = argString(arguments, 'direction') ?? '';
      final rawAfter = argString(arguments, 'afterTime');
      // 시간을 말하지 않았을 때 모델이 00:00을 채우기도 해서 '시간 없음'으로 본다.
      final afterStr = rawAfter?.trim() == '00:00' ? null : rawAfter;
      final beforeStr = argString(arguments, 'beforeTime');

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
          if (!supportedSubwayStations.contains(station)) {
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
          DateTime? parseClock(String? raw) =>
              _inSubwayServiceDay(parseKoreanClock(now, raw), now);
          final afterDt = parseClock(afterStr);
          final beforeDt = parseClock(beforeStr);
          final directions = <String, List<Map<String, dynamic>>>{};

          schedule.timetable.forEach((direction, items) {
            final isUpDir =
                direction.contains('상행') ||
                direction.toLowerCase().contains('up');
            if (wantUp && !wantDown && !isUpDir) return;
            if (wantDown && !wantUp && isUpDir) return;

            final upcoming = <({DateTime dt, Map<String, dynamic> map})>[];
            for (final item in items) {
              final dt = parseClock(item.departureTime);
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
                  'departureTime': formatAiHm(dt),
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
                upcoming.take(4).map((e) => e.map).toList();
          });

          final cardByDir = <String, List<AiSubwayTrainItem>>{};
          directions.forEach((dir, list) {
            cardByDir[dir] = list
                .take(4)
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
              afterTime: afterDt != null ? formatAiHm(afterDt) : null,
              beforeTime: beforeDt != null ? formatAiHm(beforeDt) : null,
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
  );
}

LocalAiTool buildWeatherTool({
  required WeatherRepository weatherRepo,
  DateTime Function()? nowFn,
  required AiToolTracer runTraced,
  AiInfoCardCallback? onCard,
  String? Function()? currentUserMessageProvider,
}) {
  return LocalAiTool(
    name: 'get_weather',
    description:
        'Get campus weather (current, up to 48h hourly, 7-day daily) for 아산 or 천안. Pass date/time when user asks a specific time or day.',
    parameters: const [
      ToolParameter(
        name: 'campus',
        type: ToolArgumentType.string,
        description: '아산 or 천안. Omit for current campus.',
        optional: true,
      ),
      ToolParameter(
        name: 'date',
        type: ToolArgumentType.string,
        description: 'Target date yyyy-MM-dd. Omit for today.',
        optional: true,
      ),
      ToolParameter(
        name: 'time',
        type: ToolArgumentType.string,
        description: 'Target 24h HH:mm when user asks a specific time.',
        optional: true,
      ),
    ],
    onCall: (arguments) {
      final campus = resolveAiCampus(arguments['campus']);
      final now = (nowFn ?? DateTime.now)();
      final userMessage = currentUserMessageProvider?.call() ?? '';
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

            final rawDate = arguments['date']?.toString().trim();
            final parsedArgDate =
                rawDate != null && rawDate.isNotEmpty
                    ? resolveKoreanDate(rawDate, now)
                    : null;
            final parsedMsgDate =
                userMessage.isNotEmpty
                    ? resolveKoreanDate(userMessage, now)
                    : null;
            final targetDay =
                parsedArgDate?.date ??
                parsedMsgDate?.date ??
                DateTime(now.year, now.month, now.day);

            final rawTime = arguments['time']?.toString().trim();
            DateTime? targetDt;
            if (rawTime != null && rawTime.isNotEmpty) {
              targetDt = parseKoreanClock(
                targetDay,
                rawTime,
                now: now,
                inferCampusAmPm: true,
              );
            } else if (userMessage.isNotEmpty) {
              final c = parseShuttleConstraints(userMessage, now);
              final clockStr = c.arriveBy ?? c.afterTime ?? c.beforeTime;
              targetDt = clockStr != null
                  ? parseKoreanClock(
                      targetDay,
                      clockStr,
                      now: now,
                      inferCampusAmPm: true,
                    )
                  : parseKoreanClock(
                      targetDay,
                      userMessage,
                      now: now,
                      inferCampusAmPm: true,
                    );
              if (targetDt == null) {
                if (RegExp(r'밤|야간').hasMatch(userMessage)) {
                  targetDt = DateTime(targetDay.year, targetDay.month, targetDay.day, 21);
                } else if (RegExp(r'저녁|퇴근|하교').hasMatch(userMessage)) {
                  targetDt = DateTime(targetDay.year, targetDay.month, targetDay.day, 18);
                } else if (RegExp(r'오후|낮|점심').hasMatch(userMessage)) {
                  targetDt = DateTime(targetDay.year, targetDay.month, targetDay.day, 15);
                } else if (RegExp(r'오전|아침|등교').hasMatch(userMessage)) {
                  targetDt = DateTime(targetDay.year, targetDay.month, targetDay.day, 9);
                }
              }
            }

            final localHourly = forecast.hourly;
            List<WeatherHour> selectedHourly = const [];
            WeatherHour? matchedHour;

            if (localHourly.isNotEmpty) {
              if (targetDt != null) {
                var bestIdx = 0;
                var bestDiff =
                    localHourly.first.time.toLocal().difference(targetDt).abs();
                for (var i = 1; i < localHourly.length; i++) {
                  final diff =
                      localHourly[i].time.toLocal().difference(targetDt).abs();
                  if (diff < bestDiff) {
                    bestDiff = diff;
                    bestIdx = i;
                  }
                }
                if (bestDiff.inMinutes <= 90) {
                  matchedHour = localHourly[bestIdx];
                  var start = (bestIdx - 1).clamp(0, localHourly.length - 1);
                  final end = (start + 4).clamp(0, localHourly.length);
                  start = (end - 4).clamp(0, localHourly.length);
                  selectedHourly = localHourly.sublist(start, end);
                }
              } else {
                final sameDay = localHourly.where((h) {
                  final l = h.time.toLocal();
                  return l.year == targetDay.year &&
                      l.month == targetDay.month &&
                      l.day == targetDay.day;
                }).toList();
                if (sameDay.isNotEmpty) {
                  const anchorHours = {9, 12, 15, 18, 21};
                  final indices = <int>[0];
                  for (var i = 1; i < sameDay.length; i++) {
                    if (anchorHours.contains(sameDay[i].time.toLocal().hour)) {
                      indices.add(i);
                    }
                  }
                  if (indices.length < 4) {
                    for (var i = 0; i < sameDay.length && indices.length < 4; i++) {
                      if (!indices.contains(i)) indices.add(i);
                    }
                  }
                  var peakIdx = 0;
                  for (var i = 1; i < sameDay.length; i++) {
                    if ((sameDay[i].precipitationProbability ?? 0) >
                        (sameDay[peakIdx].precipitationProbability ?? 0)) {
                      peakIdx = i;
                    }
                  }
                  if ((sameDay[peakIdx].precipitationProbability ?? 0) >= 40 &&
                      !indices.contains(peakIdx)) {
                    indices.add(peakIdx);
                  }
                  indices.sort();
                  selectedHourly =
                      indices.take(5).map((i) => sameDay[i]).toList();
                }
              }
            }

            final selectedDaily = forecast.daily.take(3).toList();
            final hasTargetDaily = selectedDaily.any(
              (d) =>
                  d.date.year == targetDay.year &&
                  d.date.month == targetDay.month &&
                  d.date.day == targetDay.day,
            );
            if (!hasTargetDaily) {
              final extra = forecast.daily.where(
                (d) =>
                    d.date.year == targetDay.year &&
                    d.date.month == targetDay.month &&
                    d.date.day == targetDay.day,
              );
              if (extra.isNotEmpty) {
                selectedDaily.add(extra.first);
              }
            }

            Map<String, dynamic> formatHourMap(WeatherHour h) {
              final l = h.time.toLocal();
              final isSameDay =
                  l.year == now.year && l.month == now.month && l.day == now.day;
              return {
                'time': isSameDay
                    ? formatAiHm(l)
                    : '${DateFormat('MM-dd').format(l)} ${formatAiHm(l)}',
                'temp': h.temperature,
                'cond': h.condition.label,
                if (h.precipitationProbability != null)
                  'rainProb': h.precipitationProbability,
                if (h.rainText != null) 'rain': h.rainText,
                if (h.snowText != null) 'snow': h.snowText,
              };
            }

            final cardHourly = selectedHourly
                .map(
                  (h) => AiWeatherHourlyItem(
                    time: formatAiHm(h.time.toLocal()),
                    temperature: h.temperature,
                    condition: h.condition,
                    isDay: h.isDay,
                    rainProbability: h.precipitationProbability,
                    isTarget:
                        matchedHour != null && h.time == matchedHour.time,
                  ),
                )
                .toList();

            final targetDailyMatches = forecast.daily.where(
              (d) =>
                  d.date.year == targetDay.year &&
                  d.date.month == targetDay.month &&
                  d.date.day == targetDay.day,
            );
            final targetDaily =
                targetDailyMatches.isNotEmpty ? targetDailyMatches.first : today;
            final isTodayTarget =
                targetDay.year == now.year &&
                targetDay.month == now.month &&
                targetDay.day == now.day;

            if (matchedHour != null) {
              final mhLocal = matchedHour.time.toLocal();
              final dayDiff = DateTime(mhLocal.year, mhLocal.month, mhLocal.day)
                  .difference(DateTime(now.year, now.month, now.day))
                  .inDays;
              final dayPrefix = dayDiff == 0
                  ? '오늘'
                  : (dayDiff == 1 ? '내일' : '${mhLocal.month}/${mhLocal.day}');
              onCard?.call(
                AiWeatherCard(
                  campus: campus,
                  targetLabel: '$dayPrefix ${formatAiHm(mhLocal)} 예보',
                  temperature: matchedHour.temperature,
                  condition: matchedHour.condition,
                  isDay: matchedHour.isDay,
                  minTemp: targetDaily?.minTemperature,
                  maxTemp: targetDaily?.maxTemperature,
                  rainProbability: matchedHour.precipitationProbability,
                  hourlyItems: cardHourly,
                ),
              );
            } else if (!isTodayTarget && targetDaily != null) {
              final dayLabel =
                  '${targetDay.month}월 ${targetDay.day}일(${weekdayKorean(targetDay.weekday)}) 예보';
              final amPart =
                  '오전 ${targetDaily.amCondition.label}'
                  '${targetDaily.amProbability != null ? ' ${targetDaily.amProbability}%' : ''}';
              final pmPart =
                  '오후 ${targetDaily.pmCondition.label}'
                  '${targetDaily.pmProbability != null ? ' ${targetDaily.pmProbability}%' : ''}';
              onCard?.call(
                AiWeatherCard(
                  campus: campus,
                  targetLabel: dayLabel,
                  temperature: null,
                  condition: targetDaily.pmCondition,
                  isDay: true,
                  minTemp: targetDaily.minTemperature,
                  maxTemp: targetDaily.maxTemperature,
                  message: '$amPart · $pmPart',
                  hourlyItems: cardHourly,
                ),
              );
            } else if (current != null) {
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
                  hourlyItems: cardHourly,
                ),
              );
            }

            return {
              'campus': campus,
              'available': true,
              'targetDate':
                  '${DateFormat('yyyy-MM-dd').format(targetDay)}(${weekdayKorean(targetDay.weekday)})',
              if (current != null)
                'current': {
                  'temperatureCelsius': current.temperature,
                  'condition': current.condition.label,
                  'humidityPercent': current.humidity,
                  'windSpeedMs': current.windSpeed,
                  'isDay': current.isDay,
                },
              if (matchedHour != null) 'targetHour': formatHourMap(matchedHour),
              'hourly': selectedHourly.map(formatHourMap).toList(),
              'daily': selectedDaily
                  .map(
                    (d) => {
                      'date':
                          '${DateFormat('MM-dd').format(d.date)}(${weekdayKorean(d.date.weekday)})',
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
              '현재 ${formatAiTemp(current['temperatureCelsius'] as num)} ${current['condition'] ?? ''}'.trim(),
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
  );
}

LocalAiTool buildNoticesTool({
  required NoticeRepository noticeRepo,
  required AiToolTracer runTraced,
  AiInfoCardCallback? onCard,
}) {
  return LocalAiTool(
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
      final keyword = argString(arguments, 'keyword') ?? '';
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
          return '${list.length}건 · "${clipAiText(latestTitle, 22)}"';
        },
      );
    },
  );
}
