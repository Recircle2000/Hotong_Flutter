import 'package:flutter_local_ai/flutter_local_ai.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/city_bus_live_service.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/home/viewmodel/upcoming_departure_viewmodel.dart';

bool _isCampusWord(String norm) =>
    norm.contains('아캠') ||
    norm.contains('아산캠') ||
    norm.contains('천캠') ||
    norm.contains('천안캠') ||
    norm.contains('호서') ||
    norm.contains('학교');

String _inferCampusFromCityBusStop(
  String norm,
  String? routeNumberFilter,
  String fallback,
) {
  if (norm.contains('천안캠') ||
      norm.contains('천캠') ||
      norm.contains('천안터미널') ||
      norm.contains('천안역') ||
      norm.contains('두정') ||
      norm.contains('각원사')) {
    return '천안';
  }
  if (norm.contains('아산캠') ||
      norm.contains('아캠') ||
      norm.contains('천안아산') ||
      norm.contains('ktx') ||
      norm.contains('배방') ||
      norm.contains('탕정') ||
      norm.contains('온양') ||
      norm.contains('지중해')) {
    return '아산';
  }
  if (routeNumberFilter == '24' || routeNumberFilter == '81') {
    return '천안';
  }
  if (routeNumberFilter == '순환5' ||
      routeNumberFilter == '1000' ||
      (routeNumberFilter?.startsWith('8') ?? false)) {
    return '아산';
  }
  return fallback;
}

LocalAiTool buildCityBusTool({
  required Future<Map<String, dynamic>> Function() loadBusTimes,
  required CityBusLiveFetcher fetchLiveBuses,
  required CityBusStopsLoader loadBusStops,
  required DateTime Function() nowFn,
  required AiToolTracer runTraced,
  AiInfoCardCallback? onCard,
  String? Function()? currentUserMessageProvider,
}) {
  return LocalAiTool(
    name: 'get_city_bus',
    description:
        'Get city bus live positions or terminus departures (아산: 순환5/1000/810~822, 천안: 24/81). Pass origin and destination separately for "A에서 B 가는 시내버스".',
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
      final now = nowFn();
      final rawUserMsg = currentUserMessageProvider?.call() ?? '';
      final constraints = parseShuttleConstraints(rawUserMsg, now);

      var originFilter = argString(arguments, 'origin');
      var rawDestination = argString(arguments, 'destination');
      String? inferredCampusFromMsg;

      final fromToMatch = RegExp(
        r'([가-힣a-zA-Z0-9()]+)\s*(?:에서|발)\s*([가-힣a-zA-Z0-9()]+)(?:\s*(?:가는|오는|행|방면|까지|쪽))?',
      ).firstMatch(rawUserMsg);
      if (fromToMatch != null) {
        final parsedOrigin = fromToMatch.group(1)?.trim();
        final parsedDest = fromToMatch.group(2)?.trim();
        if (parsedOrigin != null &&
            parsedOrigin.isNotEmpty &&
            parsedDest != null &&
            parsedDest.isNotEmpty &&
            !parsedDest.contains('시내') &&
            !parsedDest.contains('버스')) {
          final oNorm = normalizeAiPlace(parsedOrigin);
          final dNorm = normalizeAiPlace(parsedDest);
          if (_isCampusWord(dNorm) && !_isCampusWord(oNorm)) {
            originFilter = parsedOrigin;
            rawDestination = parsedDest;
          } else if (_isCampusWord(oNorm) && !_isCampusWord(dNorm)) {
            originFilter = null;
            rawDestination = parsedDest;
            if (oNorm.contains('천캠') || oNorm.contains('천안캠')) {
              inferredCampusFromMsg = '천안';
            } else if (oNorm.contains('아캠') || oNorm.contains('아산캠')) {
              inferredCampusFromMsg = '아산';
            }
          }
        }
      }

      String? routeNumberFilter;
      final routeNumMatch = RegExp(
        r'(순환\s*5|\b(?:1000|810|820|821|822|24|81)(?=\s*번|\b))',
      ).firstMatch(rawUserMsg);
      if (routeNumMatch != null) {
        routeNumberFilter = routeNumMatch.group(1)!.replaceAll(RegExp(r'\s+'), '');
      }

      final asksLocationExplicitly = RegExp(
        r'어디|위치|실시간|몇\s*정거장|오는\s*중|오고\s*있|지나갔|언제\s*와|언제\s*도착',
      ).hasMatch(rawUserMsg);

      var destination =
          isShowAllKeyword(rawDestination) ? null : rawDestination;
      final mentionsOutboundDirection = RegExp(
        r'(?:가는|방면|행|쪽으로|까지|캠퍼스에서|아캠에서|천캠에서|호서대에서|학교에서)',
      ).hasMatch(rawUserMsg);
      if (asksLocationExplicitly &&
          (originFilter == null || originFilter.isEmpty) &&
          destination != null &&
          destination.isNotEmpty &&
          !_isCampusWord(normalizeAiPlace(destination)) &&
          !mentionsOutboundDirection) {
        originFilter = destination;
        destination = null;
      }

      final campus = inferredCampusFromMsg ?? resolveAiCampus(arguments['campus']);
      final argAfterStr = argString(arguments, 'afterTime');
      final argBeforeStr = argString(arguments, 'beforeTime');
      final afterStr = (constraints.afterTime != null &&
              (argAfterStr == null || constraints.offsetMinutes != null))
          ? constraints.afterTime
          : argAfterStr;
      final beforeStr = argBeforeStr ?? constraints.beforeTime;
      final intent = constraints.intent;

      final destNorm = normalizeAiPlace(destination ?? '');
      final originNorm = normalizeAiPlace(originFilter ?? '');
      final headingToCampus =
          _isCampusWord(destNorm) ||
          (originFilter != null &&
              originFilter.isNotEmpty &&
              (destination == null || destination.isEmpty));

      final targetCampus = destNorm.contains('천안캠') || destNorm.contains('천캠')
          ? '천안'
          : (destNorm.contains('아산캠') || destNorm.contains('아캠')
                ? '아산'
                : _inferCampusFromCityBusStop(
                    originNorm.isNotEmpty ? originNorm : destNorm,
                    routeNumberFilter,
                    campus,
                  ));
      final campusStopName = targetCampus == '천안' ? '각원사 회차지' : '호서대학교 기점';

      final referenceStopQuery =
          (headingToCampus && originFilter != null && originFilter.isNotEmpty)
              ? originFilter
              : '$targetCampus캠퍼스';

      final hasExplicitTimeQuery =
          (afterStr != null && afterStr.isNotEmpty) ||
          (beforeStr != null && beforeStr.isNotEmpty) ||
          intent == ShuttleQueryIntent.first ||
          intent == ShuttleQueryIntent.last;
      final locationMode =
          asksLocationExplicitly || (headingToCampus && !hasExplicitTimeQuery);

      final filterDetail = [
        headingToCampus
            ? '${originFilter?.isNotEmpty == true ? '$originFilter → ' : ''}$targetCampus캠퍼스행'
            : '$targetCampus캠퍼스 출발',
        if (routeNumberFilter != null) '$routeNumberFilter번',
        if (!headingToCampus && destination != null && destination.isNotEmpty)
          '$destination 방면',
        if (locationMode) '$referenceStopQuery 기준 실시간 위치',
        if (afterStr != null && afterStr.isNotEmpty) '$afterStr 이후',
        if (beforeStr != null && beforeStr.isNotEmpty) '$beforeStr 이전',
      ].join(' · ');

      return runTraced(
        toolName: 'get_city_bus',
        arguments: arguments,
        runningLabel: locationMode
            ? '시내버스 실시간 위치 조회 중'
            : '$targetCampus캠퍼스 시내버스 시간표 조회 중',
        runningDetail: filterDetail,
        doneLabel: locationMode
            ? '시내버스 실시간 위치 확인'
            : '$targetCampus캠퍼스 시내버스 시간표 확인',
        action: () async {
          final today = DateTime(now.year, now.month, now.day);
          final busData = await loadBusTimes();
          final lastPerRoute = lastBusTimeByRoute(busData, today);
          final afterDt = parseKoreanClock(today, afterStr);
          final beforeDt = parseKoreanClock(today, beforeStr);

          final matchedRouteKeys =
              <String, ({String routeNumber, String startPlace, String endpoint})>{};
          final allMatches =
              <({DateTime dt, Map<String, dynamic> map, bool isDirectOrigin})>[];
          final filtered =
              <({DateTime dt, Map<String, dynamic> map, bool isDirectOrigin})>[];

          busData.forEach((routeKey, routeData) {
            if (routeKey == 'version' || routeData is! Map) return;
            final startPlace = routeData['출발지']?.toString() ?? '';
            final endpoint = routeData['종점']?.toString() ?? '';
            final routeNumber = routeKey.split('_')[0];
            if (routeNumberFilter != null && routeNumber != routeNumberFilter) {
              return;
            }

            var isDirectOrigin = true;
            if (headingToCampus) {
              final isToTargetCampus = targetCampus == '천안'
                  ? endpoint == '각원사 회차지'
                  : endpoint.contains('호서대학교');
              if (!isToTargetCampus) return;
              if (originFilter != null && originFilter.isNotEmpty) {
                if (!cityBusMatchesPlace(routeNumber, startPlace, originFilter)) {
                  return;
                }
                final originAliases = stationAliases(originFilter);
                final startNorm = normalizeAiPlace(startPlace);
                isDirectOrigin = originAliases.any(
                  (a) => a.isNotEmpty && startNorm.contains(a),
                );
              }
            } else {
              if (startPlace != campusStopName) return;
              if (destination != null &&
                  destination.isNotEmpty &&
                  !cityBusMatchesPlace(routeNumber, endpoint, destination)) {
                return;
              }
            }

            matchedRouteKeys[routeKey] = (
              routeNumber: routeNumber,
              startPlace: startPlace,
              endpoint: endpoint,
            );

            final timeList = (routeData['시간표'] as List?) ?? const [];
            for (final rawTime in timeList) {
              final dt = parseKoreanClock(today, rawTime.toString());
              if (dt == null) continue;

              final entry = {
                'routeName': routeNumber,
                'origin': startPlace,
                'destination': endpoint,
                'departureTime': formatAiHm(dt),
                'isTerminusDeparture': isDirectOrigin,
                if (dt.isAfter(now))
                  'minutesLeft': (dt.difference(now).inSeconds / 60)
                      .ceil()
                      .clamp(1, 9999),
                'isLastBus': lastPerRoute[routeKey] == dt,
              };
              allMatches.add((dt: dt, map: entry, isDirectOrigin: isDirectOrigin));

              final includeInTimeFilter =
                  intent == ShuttleQueryIntent.first ||
                  intent == ShuttleQueryIntent.last ||
                  (afterDt != null ? !dt.isBefore(afterDt) : dt.isAfter(now));
              if (!includeInTimeFilter) continue;
              if (intent != ShuttleQueryIntent.first &&
                  intent != ShuttleQueryIntent.last &&
                  beforeDt != null &&
                  dt.isAfter(beforeDt)) {
                continue;
              }
              filtered.add((dt: dt, map: entry, isDirectOrigin: isDirectOrigin));
            }
          });

          allMatches.sort((a, b) => a.dt.compareTo(b.dt));
          filtered.sort((a, b) => a.dt.compareTo(b.dt));

          final directAllMatches =
              allMatches.where((e) => e.isDirectOrigin).toList();
          final directFiltered =
              filtered.where((e) => e.isDirectOrigin).toList();

          final List<({DateTime dt, Map<String, dynamic> map, bool isDirectOrigin})>
          effectiveTimetable;
          if (intent == ShuttleQueryIntent.first) {
            final src =
                directAllMatches.isNotEmpty ? directAllMatches : allMatches;
            effectiveTimetable = src.isEmpty ? const [] : [src.first];
          } else if (intent == ShuttleQueryIntent.last) {
            final src =
                directAllMatches.isNotEmpty ? directAllMatches : allMatches;
            effectiveTimetable = src.isEmpty ? const [] : [src.last];
          } else {
            effectiveTimetable =
                directFiltered.isNotEmpty ? directFiltered : filtered;
          }

          final livePositions = <CityBusLivePosition>[];
          String? resolvedReferenceStopName;
          if (locationMode || headingToCampus) {
            final liveSnapshot = await fetchLiveBuses();
            for (final entry in matchedRouteKeys.entries) {
              final stops = await loadBusStops(entry.key);
              if (resolvedReferenceStopName == null && stops.isNotEmpty) {
                final refIdx = findBoardingStopIndex(stops, referenceStopQuery);
                if (refIdx >= 0) {
                  resolvedReferenceStopName = stops[refIdx].name;
                }
              }
              final buses = liveSnapshot[entry.key] ?? const [];
              if (buses.isEmpty) continue;
              livePositions.addAll(
                buildCityBusLivePositions(
                  routeKey: entry.key,
                  destination: entry.value.endpoint,
                  buses: buses,
                  stops: stops,
                  referenceStopQuery: referenceStopQuery,
                ),
              );
            }
            livePositions.sort((a, b) {
              final sa = a.stopsUntilTarget ?? 9999;
              final sb = b.stopsUntilTarget ?? 9999;
              return sa.compareTo(sb);
            });
            resolvedReferenceStopName ??= livePositions.isNotEmpty
                ? livePositions.first.targetStopName
                : referenceStopQuery;
          }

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

          final hasIndirectRoutes = matchedRouteKeys.entries.any(
            (entry) =>
                headingToCampus &&
                originFilter != null &&
                originFilter.isNotEmpty &&
                !stationAliases(originFilter).any(
                  (a) =>
                      a.isNotEmpty &&
                      normalizeAiPlace(entry.value.startPlace).contains(a),
                ),
          );
          final routeNote = locationMode
              ? (hasIndirectRoutes
                    ? '기점 출발 시간표만 제공돼 실시간 위치를 우선 표시해요.'
                    : '운행 중인 버스 실시간 위치 기준이에요.')
              : null;

          final cardDepartures = effectiveTimetable
              .take(intent == ShuttleQueryIntent.first ||
                      intent == ShuttleQueryIntent.last
                  ? 1
                  : 4)
              .map(
                (e) => AiCityBusItem(
                  routeName: e.map['routeName'] as String,
                  destination: e.map['destination'] as String,
                  departureTime: e.map['departureTime'] as String,
                  origin: e.map['origin'] as String?,
                  minutesLeft: e.map['minutesLeft'] as int?,
                  isLastBus: e.map['isLastBus'] == true,
                  isTerminusDeparture: e.isDirectOrigin,
                ),
              )
              .toList();

          final cardLiveItems = livePositions
              .take(4)
              .map(
                (p) => AiCityBusLiveItem(
                  routeName: p.routeName,
                  currentStation: p.currentStation,
                  statusLabel: p.statusLabel,
                  destination: p.destination,
                  targetStopName: p.targetStopName,
                  stopsUntilTarget: p.stopsUntilTarget,
                ),
              )
              .toList();

          final shouldEmitCard = locationMode
              ? matchedRouteKeys.isNotEmpty
              : effectiveTimetable.isNotEmpty;
          if (shouldEmitCard) {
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
                    : formatAiHm(
                        (directAllMatches.isNotEmpty
                                ? directAllMatches
                                : allMatches)
                            .last
                            .dt,
                      ),
                realtimeCount: livePositions.isNotEmpty
                    ? livePositions.length
                    : realtime.length,
                departures: cardDepartures,
                livePositions: cardLiveItems,
                isHeadingToCampus: headingToCampus,
                locationMode: locationMode,
                referenceStopName: resolvedReferenceStopName,
                intent: intent,
                afterTime: afterStr,
                matchingCount: effectiveTimetable.length,
                routeNote: routeNote,
              ),
            );
          }

          if (locationMode) {
            final nextDirect =
                directFiltered.isNotEmpty ? directFiltered.first.map : null;
            return {
              'campus': targetCampus,
              'direction': headingToCampus ? '캠퍼스행' : '캠퍼스 출발',
              'mode': 'live_location',
              if (resolvedReferenceStopName != null)
                'referenceStop': resolvedReferenceStopName,
              if (originFilter != null && originFilter.isNotEmpty)
                'origin': originFilter,
              'liveCount': livePositions.length,
              if (livePositions.isNotEmpty)
                'selected': livePositions.first.toPayload(),
              'liveBuses':
                  livePositions.take(3).map((p) => p.toPayload()).toList(),
              if (nextDirect != null)
                'nextTerminusDeparture': {
                  'routeName': nextDirect['routeName'],
                  'origin': nextDirect['origin'],
                  'departureTime': nextDirect['departureTime'],
                },
              if (routeNote != null) 'note': routeNote,
            };
          }

          final selectedItem =
              effectiveTimetable.isEmpty ? null : effectiveTimetable.first.map;
          return {
            'campus': targetCampus,
            'intent': intent.name,
            'direction': headingToCampus ? '캠퍼스행' : '캠퍼스 출발',
            if (destination != null && destination.isNotEmpty)
              'destinationFilter': destination,
            'serviceEnded':
                afterDt == null &&
                beforeDt == null &&
                effectiveTimetable.isEmpty,
            'matchingCount': effectiveTimetable.length,
            if (selectedItem != null) 'selected': selectedItem,
            if (effectiveTimetable.isEmpty && allMatches.isNotEmpty)
              'lastDeparture': formatAiHm(allMatches.last.dt),
            'upcoming': effectiveTimetable
                .take(intent == ShuttleQueryIntent.first ||
                        intent == ShuttleQueryIntent.last
                    ? 1
                    : 3)
                .map((e) => e.map)
                .toList(),
            if (livePositions.isNotEmpty)
              'liveBuses':
                  livePositions.take(2).map((p) => p.toPayload()).toList(),
            if (realtime.isNotEmpty) 'realtimeApproachingCampus': realtime,
          };
        },
        detailBuilder: (r) {
          if (r['mode'] == 'live_location') {
            final count = (r['liveCount'] as int?) ?? 0;
            if (count == 0) {
              final next = r['nextTerminusDeparture'] as Map?;
              return next == null
                  ? '접근 중인 실시간 버스 없음'
                  : '실시간 없음 · 기점 다음 ${next['routeName']} ${next['departureTime']}';
            }
            final first = (r['liveBuses'] as List).first as Map;
            return '${first['routeName']} ${first['currentStation']}(${first['status']}) 등 $count대';
          }
          final upcoming = r['upcoming'] as List?;
          if (upcoming == null || upcoming.isEmpty) {
            return '해당 조건 버스 없음 (막차 ${r['lastDeparture'] ?? '-'})';
          }
          final first = upcoming.first as Map;
          return '${first['routeName']} ${first['departureTime']} 등 ${r['matchingCount']}편';
        },
      );
    },
  );
}
