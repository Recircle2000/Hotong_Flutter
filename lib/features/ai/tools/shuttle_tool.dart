import 'package:flutter_local_ai/flutter_local_ai.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:intl/intl.dart';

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
  String? arriveByStr,
  ShuttleQueryIntent intent = ShuttleQueryIntent.next,
}) async {
  final targetDay = DateTime.tryParse(dateStr) ?? now;
  final isToday =
      targetDay.year == now.year &&
      targetDay.month == now.month &&
      targetDay.day == now.day;
  final logicalStations = buildLogicalShuttleStations(rawStations);

  final originStation = matchShuttleStation(logicalStations, originInput);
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

  final destStation = matchShuttleStation(reachableStations, destInput);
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

  final parsed = <({ShuttleJourney j, DateTime dep, DateTime? arr})>[];
  for (final j in result.journeys) {
    final dep = parseKoreanClock(targetDay, j.originArrivalTime);
    if (dep == null) continue;
    final arr = parseKoreanClock(targetDay, j.destinationArrivalTime);
    parsed.add((j: j, dep: dep, arr: arr));
  }
  parsed.sort((a, b) => a.dep.compareTo(b.dep));

  final afterDt = parseKoreanClock(targetDay, afterStr);
  final beforeDt = parseKoreanClock(targetDay, beforeStr);
  final arriveByDt = parseKoreanClock(targetDay, arriveByStr);
  final effectiveIntent =
      arriveByDt != null ? ShuttleQueryIntent.arriveBy : intent;

  List<({ShuttleJourney j, DateTime dep, DateTime? arr})> filtered;
  if (effectiveIntent == ShuttleQueryIntent.first) {
    filtered = parsed.isEmpty ? const [] : [parsed.first];
  } else if (effectiveIntent == ShuttleQueryIntent.last) {
    filtered = parsed.isEmpty ? const [] : [parsed.last];
  } else if (effectiveIntent == ShuttleQueryIntent.arriveBy &&
      arriveByDt != null) {
    filtered = parsed.where((e) {
      if (afterDt != null) {
        if (e.dep.isBefore(afterDt)) return false;
      } else if (isToday && !e.dep.isAfter(now)) {
        return false;
      }
      if (beforeDt != null && e.dep.isAfter(beforeDt)) return false;
      if (e.arr == null || e.arr!.isAfter(arriveByDt)) return false;
      return true;
    }).toList();
    // 도착 마감 기준일 때는 마감 내 도착 가능한 가장 늦은 출발편이 1순위다.
    filtered.sort((a, b) => b.dep.compareTo(a.dep));
  } else {
    filtered = parsed.where((e) {
      if (afterDt != null) {
        if (e.dep.isBefore(afterDt)) return false;
      } else if (isToday && !e.dep.isAfter(now)) {
        return false;
      }
      if (beforeDt != null && e.dep.isAfter(beforeDt)) return false;
      return true;
    }).toList();
  }

  Map<String, dynamic> toPayloadItem(
    ({ShuttleJourney j, DateTime dep, DateTime? arr}) e,
  ) {
    return {
      'routeName': e.j.routeName,
      'departureTime': formatAiHm(e.dep),
      'arrivalTime':
          e.arr != null ? formatAiHm(e.arr!) : e.j.destinationArrivalTime,
      'durationMinutes': e.j.durationMinutes,
      if (isToday && e.dep.isAfter(now))
        'minutesLeft': (e.dep.difference(now).inSeconds / 60)
            .ceil()
            .clamp(1, 9999),
    };
  }

  final cardLimit =
      (effectiveIntent == ShuttleQueryIntent.first ||
          effectiveIntent == ShuttleQueryIntent.last)
      ? 1
      : 4;
  final lastDepDt = parsed.isEmpty ? null : parsed.last.dep;
  final cardItems = filtered.take(cardLimit).map((e) {
    return AiShuttleJourneyItem(
      departureTime: formatAiHm(e.dep),
      arrivalTime:
          e.arr != null ? formatAiHm(e.arr!) : e.j.destinationArrivalTime,
      routeName: e.j.routeName,
      durationMinutes: e.j.durationMinutes,
      minutesLeft: isToday && e.dep.isAfter(now)
          ? (e.dep.difference(now).inSeconds / 60).ceil().clamp(1, 9999)
          : null,
      isLastBus: lastDepDt != null && e.dep == lastDepDt,
    );
  }).toList();

  final card = AiShuttleJourneyCard(
    origin: logicalShuttleStationName(result.originStationName),
    destination: logicalShuttleStationName(result.destinationStationName),
    dateLabel: formatAiDateLabel(targetDay, now),
    scheduleType: result.scheduleTypeName,
    totalCount: parsed.length,
    journeys: cardItems,
    lastDeparture: parsed.isEmpty ? null : formatAiHm(parsed.last.dep),
    afterTime: afterStr,
    arriveBy: arriveByStr,
    intent: effectiveIntent,
    matchingCount: filtered.length,
  );

  final fallbackSuggestions = parsed.isEmpty && reachable.isNotEmpty
      ? reachable
            .take(6)
            .map((d) => logicalShuttleStationName(d.stationName))
            .toSet()
            .toList()
      : const <String>[];

  final llmJourneyLimit = switch (effectiveIntent) {
    ShuttleQueryIntent.first || ShuttleQueryIntent.last => 1,
    ShuttleQueryIntent.next || ShuttleQueryIntent.arriveBy => 3,
    ShuttleQueryIntent.list => 4,
  };
  final selectedItem = filtered.isEmpty ? null : toPayloadItem(filtered.first);
  final llmJourneys = filtered.take(llmJourneyLimit).map(toPayloadItem).toList();

  return (
    card: card,
    suggestions: fallbackSuggestions,
    payload: {
      'matched': true,
      'intent': effectiveIntent.name,
      'origin': card.origin,
      'destination': card.destination,
      'date': result.date,
      'dateLabel': card.dateLabel,
      'scheduleType': result.scheduleTypeName,
      if (afterStr != null && afterStr.isNotEmpty) 'afterTime': afterStr,
      if (beforeStr != null && beforeStr.isNotEmpty) 'beforeTime': beforeStr,
      if (arriveByStr != null && arriveByStr.isNotEmpty) 'arriveBy': arriveByStr,
      'totalJourneys': parsed.length,
      'matchingCount': filtered.length,
      if (selectedItem != null) 'selected': selectedItem,
      if (filtered.isEmpty && parsed.isNotEmpty)
        'lastDeparture': formatAiHm(parsed.last.dep),
      if (fallbackSuggestions.isNotEmpty)
        'reachableDestinations': fallbackSuggestions,
      'journeys': llmJourneys,
    },
  );
}

/// 캠퍼스가 아닌 [originInput]에서 셔틀로 갈 수 있는 캠퍼스 이름. 캠퍼스 출발이거나 알 수 없으면 null.
Future<String?> _campusReachableFrom(
  String? originInput, {
  required ShuttleRepository shuttleRepo,
  required Future<List<ShuttleStation>> Function() getStations,
  required String dateStr,
}) async {
  if (originInput == null || originInput.isEmpty) return null;
  try {
    final origin = matchShuttleStation(
      buildLogicalShuttleStations(await getStations()),
      originInput,
    );
    if (origin == null || origin.name.contains('캠퍼스')) return null;
    final reachable = (await shuttleRepo.fetchJourneyDestinations(
      originStationId: origin.id,
      date: dateStr,
    )).map((d) => logicalShuttleStationName(d.stationName)).toSet();
    final preferred = resolveAiCampus(null);
    final other = preferred == '천안' ? '아산' : '천안';
    return ['$preferred캠퍼스', '$other캠퍼스'].where(reachable.contains).firstOrNull;
  } catch (_) {
    return null;
  }
}

LocalAiTool buildShuttleTool({
  required ShuttleRepository shuttleRepo,
  required DateTime Function() nowFn,
  required AiToolTracer runTraced,
  AiInfoCardCallback? onCard,
  AiSuggestionsCallback? onSuggestions,
  AiClarificationCallback? onClarification,
  String? Function()? currentUserMessageProvider,
}) {
  final routeNameCache = <int, String>{};
  List<ShuttleStation>? stationsCache;

  Future<List<ShuttleStation>> getStations() async {
    return stationsCache ??= await shuttleRepo.fetchStations();
  }

  return LocalAiTool(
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
      ToolParameter(
        name: 'arriveBy',
        type: ToolArgumentType.string,
        description:
            'Target arrival deadline HH:mm (e.g. 15:00) when user must arrive by a certain time.',
        optional: true,
      ),
    ],
    onCall: (arguments) async {
      final now = nowFn();
      final rawUserMsg = currentUserMessageProvider?.call() ?? '';
      final constraints = parseShuttleConstraints(rawUserMsg, now);

      final originInput = argString(arguments, 'origin');
      final rawDestInput = argString(arguments, 'destination');
      final showAll = isShowAllKeyword(rawDestInput);
      var destInput = showAll ? null : rawDestInput;
      final campus = resolveAiCampus(originInput);

      final rawDateArg = argString(arguments, 'date');
      final parsedArgDate =
          rawDateArg == null ? null : resolveKoreanDate(rawDateArg, now);
      final ResolvedKoreanDate? effectiveResolvedDate;
      if (constraints.resolvedDate != null) {
        final expected = constraints.resolvedDate!;
        if (parsedArgDate == null ||
            (expected.explicitWeekday != null &&
                parsedArgDate.weekday != expected.explicitWeekday) ||
            parsedArgDate.dateStr != expected.dateStr) {
          effectiveResolvedDate = expected;
        } else {
          effectiveResolvedDate = parsedArgDate;
        }
      } else {
        effectiveResolvedDate = parsedArgDate;
      }
      final dateStr =
          effectiveResolvedDate?.dateStr ?? DateFormat('yyyy-MM-dd').format(now);
      final targetDayForClock = DateTime.tryParse(dateStr) ?? now;

      String? normalizeArgTime(String? raw) {
        if (raw == null || raw.trim().isEmpty) return null;
        final dt = parseKoreanClock(
          targetDayForClock,
          raw,
          now: now,
          inferCampusAmPm: true,
        );
        return dt == null ? raw.trim() : formatAiHm(dt);
      }

      final argAfterStr = normalizeArgTime(argString(arguments, 'afterTime'));
      final argBeforeStr = normalizeArgTime(argString(arguments, 'beforeTime'));
      final argArriveByStr = normalizeArgTime(argString(arguments, 'arriveBy'));

      final afterStr = (constraints.afterTime != null &&
              (argAfterStr == null || constraints.offsetMinutes != null))
          ? constraints.afterTime
          : argAfterStr;
      final arriveByStr = (constraints.arriveBy != null &&
              (argArriveByStr == null || constraints.bufferMinutes != null))
          ? constraints.arriveBy
          : argArriveByStr;
      final beforeStr = arriveByStr != null
          ? null
          : (argBeforeStr ?? constraints.beforeTime);
      final intent = arriveByStr != null
          ? ShuttleQueryIntent.arriveBy
          : constraints.intent;

      final timeHint = [
        if (afterStr != null && afterStr.isNotEmpty) '$afterStr 이후',
        if (beforeStr != null && beforeStr.isNotEmpty) '$beforeStr 이전',
        if (arriveByStr != null && arriveByStr.isNotEmpty)
          '$arriveByStr 이전 도착',
      ].join(' · ');

      // 역·정류장에서 출발하는데 목적지가 없으면 그곳에서 갈 수 있는 캠퍼스(기본 캠퍼스 우선)로 본다.
      if (destInput == null && !showAll && !isShowAllKeyword(rawUserMsg)) {
        destInput = await _campusReachableFrom(
          originInput,
          shuttleRepo: shuttleRepo,
          getStations: getStations,
          dateStr: dateStr,
        );
      }
      final destination = destInput;

      if (destination != null && destination.isNotEmpty) {
        final originDisplay =
            (originInput == null || originInput.isEmpty)
                ? '$campus캠퍼스'
                : originInput;
        return runTraced(
          toolName: 'get_shuttle',
          arguments: arguments,
          runningLabel: '셔틀 구간 검색 중',
          runningDetail:
              '$originDisplay → $destination${timeHint.isEmpty ? '' : ' ($timeHint)'}',
          doneLabel: '셔틀 구간 검색 확인',
          action: () async {
            final stations = await getStations();
            final res = await queryShuttleJourney(
              shuttleRepo: shuttleRepo,
              rawStations: stations,
              originInput: originDisplay,
              destInput: destination,
              dateStr: dateStr,
              now: now,
              afterStr: afterStr,
              beforeStr: beforeStr,
              arriveByStr: arriveByStr,
              intent: intent,
            );
            if (res.card != null) onCard?.call(res.card!);
            if (res.suggestions.isNotEmpty) {
              final resolvedOrigin =
                  res.payload['origin']?.toString() ?? originDisplay;
              final prioritized = prioritizeShuttleDestinations(
                res.suggestions,
                excludeOrigin: resolvedOrigin,
                limit: 5,
              );
              final chips = buildShuttleDestinationSuggestions(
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
                    '$resolvedOrigin에서 $destination 방면 직통 셔틀이 없어요. 아래 목적지 중 어디로 가세요?';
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
            final dt = parseKoreanClock(targetDay, timeStr);
            if (dt == null) continue;
            parsed.add((routeId: routeId, dt: dt));
            final prevLast = lastPerRoute[routeId];
            if (prevLast == null || prevLast.isBefore(dt)) {
              lastPerRoute[routeId] = dt;
            }
          }
          parsed.sort((a, b) => a.dt.compareTo(b.dt));

          final afterDt = parseKoreanClock(targetDay, afterStr);
          final beforeDt = parseKoreanClock(targetDay, beforeStr);

          List<({int routeId, DateTime dt})> filtered;
          if (intent == ShuttleQueryIntent.first) {
            filtered = parsed.isEmpty ? const [] : [parsed.first];
          } else if (intent == ShuttleQueryIntent.last) {
            filtered = parsed.isEmpty ? const [] : [parsed.last];
          } else {
            filtered = parsed.where((e) {
              if (afterDt != null) {
                if (e.dt.isBefore(afterDt)) return false;
              } else if (isToday && !e.dt.isAfter(now)) {
                return false;
              }
              if (beforeDt != null && e.dt.isAfter(beforeDt)) return false;
              return true;
            }).toList();
          }

          final sliceLimit =
              (intent == ShuttleQueryIntent.first ||
                  intent == ShuttleQueryIntent.last)
              ? 1
              : 4;
          final slice = filtered.take(sliceLimit).toList();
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
              dateLabel: formatAiDateLabel(targetDay, now),
              scheduleType: scheduleType,
              totalCount: parsed.length,
              lastDeparture:
                  parsed.isEmpty ? null : formatAiHm(parsed.last.dt),
              afterTime: afterStr,
              intent: intent,
              matchingCount: filtered.length,
              departures: slice
                  .take(5)
                  .map(
                    (e) => AiShuttleDepartureItem(
                      departureTime: formatAiHm(e.dt),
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

          Map<String, dynamic> toDepItem(({int routeId, DateTime dt}) e) => {
            'routeName': routeNameCache[e.routeId] ?? '노선 ${e.routeId}',
            'departureTime': formatAiHm(e.dt),
            if (isToday && e.dt.isAfter(now))
              'minutesLeft': (e.dt.difference(now).inSeconds / 60)
                  .ceil()
                  .clamp(1, 9999),
            'isLastBus': lastPerRoute[e.routeId] == e.dt,
          };

          return {
            'campus': campus,
            'intent': intent.name,
            'date': dateStr,
            'dateLabel': formatAiDateLabel(targetDay, now),
            'scheduleType': scheduleType,
            'operated': true,
            'serviceEnded':
                isToday &&
                afterDt == null &&
                beforeDt == null &&
                filtered.isEmpty,
            'totalCount': parsed.length,
            'matchingCount': filtered.length,
            if (slice.isNotEmpty) 'selected': toDepItem(slice.first),
            if (filtered.isEmpty && parsed.isNotEmpty)
              'lastDeparture': formatAiHm(parsed.last.dt),
            'upcoming': slice.map(toDepItem).toList(),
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
  );
}
