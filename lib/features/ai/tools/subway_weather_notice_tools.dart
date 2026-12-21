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
import 'package:hsro/features/weather/repository/weather_repository.dart';
import 'package:hsro/features/weather/viewmodel/weather_viewmodel.dart';
import 'package:intl/intl.dart';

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
      final afterStr = argString(arguments, 'afterTime');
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
          final afterDt = parseKoreanClock(now, afterStr);
          final beforeDt = parseKoreanClock(now, beforeStr);
          final directions = <String, List<Map<String, dynamic>>>{};

          schedule.timetable.forEach((direction, items) {
            final isUpDir =
                direction.contains('상행') ||
                direction.toLowerCase().contains('up');
            if (wantUp && !wantDown && !isUpDir) return;
            if (wantDown && !wantUp && isUpDir) return;

            final upcoming = <({DateTime dt, Map<String, dynamic> map})>[];
            for (final item in items) {
              final dt = parseKoreanClock(now, item.departureTime);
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
  );
}

LocalAiTool buildWeatherTool({
  required WeatherRepository weatherRepo,
  required AiToolTracer runTraced,
  AiInfoCardCallback? onCard,
}) {
  return LocalAiTool(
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
      final campus = resolveAiCampus(arguments['campus']);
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
                      'time': formatAiHm(h.time.toLocal()),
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
