// 셔틀 지연 제보 순수 계산 (화면·서비스에서 같이 쓰고 테스트한다)
import 'dart:math' as math;

import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';

/// 이 값보다 작은 지연은 보여 주지 않는다.
const int kMinDisplayDelayMinutes = 3;

/// 같은 정류장·같은 종류 제보는 5분에 1번만 받는다(서버와 같다).
const Duration kRepeatReportWindow = Duration(minutes: 5);

/// 기다리는 중 바는 승차 예정 10분 전부터 30분 뒤까지의 회차가 있을 때 띄운다.
const Duration kWaitingBarBefore = Duration(minutes: 10);
const Duration kWaitingBarAfter = Duration(minutes: 30);

/// "n분째"는 마지막 제보가 이 안일 때만 쓰고, 아니면 "08:50 기준"으로 쓴다.
const Duration kFreshStopFact = Duration(minutes: 2);

/// 도착 예상이 이만큼 지나면 "예상이었어요"로 흐리게 보여 준다.
const Duration kStaleEta = Duration(minutes: 3);

/// 버스가 예정보다 이만큼 일찍 떠나기도 한다(서버와 같다).
/// 예정 직전부터 기다린 "안 와요"는 그 버스가 안 왔다는 근거가 못 된다.
const Duration kEarlyDepartureGrace = Duration(minutes: 3);

const double kWaitingReportRadiusMeters = 200;
const double kRidingReportRadiusMeters = 500;
const double kMaxAccuracyAllowanceMeters = 300;

/// 정류장에서 이 거리 안이면 제보할 수 있다. 위치 오차는 300m까지만 봐준다.
bool isWithinReportRadius(
  double distanceMeters,
  double accuracyMeters,
  ShuttleDelayReportMode mode,
) {
  final radius = mode == ShuttleDelayReportMode.waiting
      ? kWaitingReportRadiusMeters
      : kRidingReportRadiusMeters;
  final allowance = math.min(
    math.max(accuracyMeters, 0),
    kMaxAccuracyAllowanceMeters,
  );
  return distanceMeters <= radius + allowance;
}

/// "HH:mm" 또는 "HH:mm:ss"를 분으로 바꾼다.
int? minutesOfDay(String time) {
  final parts = time.split(':');
  if (parts.length < 2) return null;
  final hour = int.tryParse(parts[0]);
  final minute = int.tryParse(parts[1]);
  if (hour == null || minute == null) return null;
  return hour * 60 + minute;
}

String formatMinutesOfDay(int minutes) {
  final wrapped = minutes % (24 * 60);
  final hour = wrapped ~/ 60;
  final minute = wrapped % 60;
  return '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}

/// 원래 시각에 지연을 더한 "HH:mm". 자정을 넘기면 0시로 돌아간다.
String? adjustedTimeLabel(String scheduledTime, int delayMinutes) {
  final minutes = minutesOfDay(scheduledTime);
  if (minutes == null) return null;
  return formatMinutesOfDay(minutes + delayMinutes);
}

String formatClock(DateTime time) =>
    '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

/// 날짜의 "HH:mm[:ss]" 시각
DateTime? timeOnDate(String time, DateTime date) {
  final minutes = minutesOfDay(time);
  if (minutes == null) return null;
  return DateTime(date.year, date.month, date.day, minutes ~/ 60, minutes % 60);
}

/// 정류장 시간 칸에 보정 시간을 보여 줄 지연(분). 확정된 3분 이상만.
int? displayedStopDelay(ShuttleRunDelay? run, int stopOrder) {
  if (run == null || !run.confirmed || run.isCancelledOrSuspected) return null;
  final delay = run.delayAtStop(stopOrder);
  if (delay == null || delay < kMinDisplayDelayMinutes) return null;
  return delay;
}

/// 회차 대표 지연 중 화면에 반영할 값. 확정된 3분 이상만.
int? confirmedRunDelay(ShuttleRunDelay? run) {
  if (run == null ||
      run.status != ShuttleRunDelayStatus.delayed ||
      !run.confirmed) {
    return null;
  }
  final delay = run.delayMinutes;
  if (delay == null || delay < kMinDisplayDelayMinutes) return null;
  return delay;
}

/// 운행이 끝난 회차(마지막 정류장 예정 + 지연이 지남)
bool isRunFinished(
  List<ScheduleStop> stops,
  DateTime now, {
  ShuttleRunDelay? run,
}) {
  if (stops.isEmpty) return false;
  final last = timeOnDate(stops.last.arrivalTime, now);
  if (last == null) return false;
  final delay = math.max(0, confirmedRunDelay(run) ?? 0);
  return now.isAfter(last.add(Duration(minutes: delay)));
}

/// 시간표 행에서 운행 종료를 판단할 때 쓰는 값. 정류장 목록이 없으면 회차 종료 시각을 쓴다.
bool isScheduleFinished(Schedule schedule, DateTime now, ShuttleRunDelay? run) {
  final delay = math.max(0, confirmedRunDelay(run) ?? 0);
  return now.isAfter(schedule.endTime.add(Duration(minutes: delay)));
}

/// 같은 정류장에 같은 종류를 5분 안에 이미 냈으면 그 제보.
MyShuttleDelayReport? recentRepeatReport({
  required List<MyShuttleDelayReport> myReports,
  required int routeId,
  required int stationId,
  required ShuttleDelayReportType type,
  required DateTime now,
}) {
  MyShuttleDelayReport? latest;
  for (final report in myReports) {
    if (report.routeId != routeId ||
        report.stationId != stationId ||
        report.type != type) {
      continue;
    }
    if (now.difference(report.reportedAt) >= kRepeatReportWindow) continue;
    if (latest == null || report.reportedAt.isAfter(latest.reportedAt)) {
      latest = report;
    }
  }
  return latest;
}

/// 시간표에서 강조할 "다음 출발" 회차.
///
/// 확정 지연(3분 이상)을 더한 출발 시각으로 판단하고, 결행·결행 의심 회차는 건너뛴다.
int? emphasizedScheduleId({
  required List<Schedule> schedules,
  required DateTime now,
  Map<int, ShuttleRunDelay> delays = const {},
}) {
  Schedule? best;
  DateTime? bestStart;
  for (final schedule in schedules) {
    final run = delays[schedule.id];
    if (run != null && run.isCancelledOrSuspected) continue;
    final delay = confirmedRunDelay(run) ?? 0;
    final start = schedule.startTime.add(Duration(minutes: delay));
    if (start.isBefore(now)) continue;
    if (bestStart == null || start.isBefore(bestStart)) {
      best = schedule;
      bestStart = start;
    }
  }
  return best?.id;
}

/// 하차 정류장 예정 시각(+지연)이 이만큼 지나면 탑승 중 표시를 끝낸다.
const Duration kRidingSessionTail = Duration(minutes: 30);

/// 탑승을 시작한 뒤 승차~하차 구간에서 내가 마지막으로 지났다고 알린 정류장 제보.
///
/// 이 회차 제보와, 탑승을 시작한 뒤([since]) 같은 노선에 낸 제보를 함께 본다.
MyShuttleDelayReport? ridingLastPassed({
  required List<ScheduleStop> stops,
  required int boardingIndex,
  required int alightingIndex,
  required int routeId,
  required int scheduleId,
  List<MyShuttleDelayReport> myReports = const [],
  DateTime? since,
}) {
  if (stops.isEmpty ||
      boardingIndex < 0 ||
      alightingIndex >= stops.length ||
      alightingIndex < boardingIndex) {
    return null;
  }
  final firstOrder = stops[boardingIndex].stopOrder;
  final lastOrder = stops[alightingIndex].stopOrder;
  MyShuttleDelayReport? reached;
  for (final report in myReports) {
    // 만차로 안 서고 지나간 정류장도 지난 것으로 본다.
    final passed =
        (report.type == ShuttleDelayReportType.arrived && !report.full) ||
        report.type == ShuttleDelayReportType.passedBy;
    if (!passed || report.routeId != routeId) continue;
    final sameRun =
        report.scheduleId == null || report.scheduleId == scheduleId;
    final duringRide = since != null && !report.reportedAt.isBefore(since);
    if (!sameRun && !duringRide) continue;
    if (report.stopOrder < firstOrder || report.stopOrder > lastOrder) continue;
    if (reached == null || report.stopOrder > reached.stopOrder) {
      reached = report;
    }
  }
  return reached;
}

/// 탑승 중 바에서 다음에 제보할 정류장 인덱스. 하차 정류장까지 제보했으면 null.
///
/// [boardedAtOrigin]이면 승차 정류장(기점) 출발부터 받는다.
int? ridingNextStopIndex({
  required List<ScheduleStop> stops,
  required int boardingIndex,
  required int alightingIndex,
  required int routeId,
  required int scheduleId,
  List<MyShuttleDelayReport> myReports = const [],
  DateTime? since,
  bool boardedAtOrigin = false,
}) {
  if (stops.isEmpty ||
      boardingIndex < 0 ||
      alightingIndex >= stops.length ||
      alightingIndex < boardingIndex) {
    return null;
  }
  final reached = ridingLastPassed(
    stops: stops,
    boardingIndex: boardingIndex,
    alightingIndex: alightingIndex,
    routeId: routeId,
    scheduleId: scheduleId,
    myReports: myReports,
    since: since,
  );
  if (reached == null) {
    if (boardedAtOrigin) return boardingIndex;
    // 아직 아무 정류장도 안 지났으면 승차 정류장 다음부터 받는다.
    return boardingIndex < alightingIndex ? boardingIndex + 1 : boardingIndex;
  }
  for (var index = boardingIndex; index <= alightingIndex; index++) {
    if (stops[index].stopOrder > reached.stopOrder) return index;
  }
  return null;
}

/// 탑승 중 바의 다음 정류장 시각.
///
/// 내가 지났다고 알린 정류장이 있으면 그 시각 + 시간표 소요로 "약 08:57",
/// 없으면 시간표대로 "08:50 예정"(기점이면 "08:50 출발 예정").
String ridingEtaLabel({
  required List<ScheduleStop> stops,
  required int nextIndex,
  MyShuttleDelayReport? lastPassed,
  bool departure = false,
}) {
  final next = stops[nextIndex];
  final scheduled = next.arrivalTime.length > 5
      ? next.arrivalTime.substring(0, 5)
      : next.arrivalTime;
  if (lastPassed != null) {
    final from = stops.firstWhere(
      (stop) => stop.stopOrder == lastPassed.stopOrder,
      orElse: () => next,
    );
    final fromMinutes = minutesOfDay(from.arrivalTime);
    final nextMinutes = minutesOfDay(next.arrivalTime);
    if (fromMinutes != null && nextMinutes != null && from != next) {
      final travel = Duration(
        minutes: math.max(0, (nextMinutes - fromMinutes) % (24 * 60)),
      );
      return '약 ${formatClock(lastPassed.reportedAt.add(travel))}';
    }
  }
  return departure ? '$scheduled 출발 예정' : '$scheduled 예정';
}

/// 탑승 중 표시를 끝낼 때인지. 날짜가 바뀌었거나 하차 예정(+지연) 뒤 30분이 지났다.
bool isRidingSessionOver({
  required String sessionDate,
  required String today,
  required DateTime now,
  required String alightingTime,
  ShuttleRunDelay? run,
  int? alightingStopOrder,
}) {
  if (sessionDate != today) return true;
  final scheduled = timeOnDate(alightingTime, now);
  if (scheduled == null) return false;
  final delay = alightingStopOrder == null
      ? null
      : displayedStopDelay(run, alightingStopOrder);
  final end = scheduled
      .add(Duration(minutes: math.max(0, delay ?? 0)))
      .add(kRidingSessionTail);
  return now.isAfter(end);
}

// --- 기다리는 중 바 -----------------------------------------------------------

/// 여정 회차의 승차 정류장 예정 시각(+확정 지연)
DateTime? journeyBoardingTime(
  ShuttleJourney journey,
  DateTime now, {
  ShuttleRunDelay? run,
}) {
  final scheduled = timeOnDate(journey.originArrivalTime, now);
  if (scheduled == null) return null;
  final delay = displayedStopDelay(run, journey.originStopOrder) ?? 0;
  return scheduled.add(Duration(minutes: delay));
}

/// 기다리는 중 바에 쓸 회차: 승차 예정이 [now−30분, now+10분]이고 관리자 결행이 아닌 회차.
/// 비어 있으면 바를 띄우지 않는다.
List<ShuttleJourney> waitingJourneys(
  List<ShuttleJourney> journeys,
  DateTime now, {
  Map<int, ShuttleRunDelay> delays = const {},
}) {
  return [
    for (final journey in journeys)
      if (!(delays[journey.scheduleId]?.isCancelled ?? false))
        if (journeyBoardingTime(journey, now, run: delays[journey.scheduleId])
            case final boarding?)
          if (!now.isBefore(boarding.subtract(kWaitingBarBefore)) &&
              !now.isAfter(boarding.add(kWaitingBarAfter)))
            journey,
  ];
}

/// "안 와요"는 바의 회차 중 하나라도 승차 예정이 지났을 때만 누를 수 있다.
bool canReportNotYet(
  List<ShuttleJourney> waiting,
  DateTime now, {
  Map<int, ShuttleRunDelay> delays = const {},
}) => waiting.any((journey) {
  final boarding = journeyBoardingTime(
    journey,
    now,
    run: delays[journey.scheduleId],
  );
  return boarding != null && !now.isBefore(boarding);
});

/// 바의 회차들에서 노선만 순서대로(중복 없이)
List<int> waitingRouteIds(List<ShuttleJourney> waiting) => <int>{
  for (final journey in waiting) journey.routeId,
}.toList(growable: false);

/// 여정 회차가 실제로 서는 승차 정류장. 서버가 안 주면 검색한 정류장 [fallback].
///
/// 천안역·천안아산역처럼 방향별 정류장이 묶여 있으면 노선마다 승차 정류장이 다르다.
int journeyStationId(ShuttleJourney journey, int fallback) =>
    journey.originStationId ?? fallback;

/// 노선별 승차 정류장. 같은 노선 회차가 여럿이면 앞의 것을 쓴다.
Map<int, int> waitingRouteStations(List<ShuttleJourney> waiting, int fallback) {
  final stations = <int, int>{};
  for (final journey in waiting) {
    stations.putIfAbsent(
      journey.routeId,
      () => journeyStationId(journey, fallback),
    );
  }
  return stations;
}

/// 여러 노선의 같은 정류장 상태를 합친 것. 이 정류장에서 기다리는 사람은 어느 노선이든 탄다.
class MergedStopLive {
  const MergedStopLive({
    this.lastBus,
    this.lastBusRouteId,
    this.passedEstimate,
    this.notYet,
    this.approaching,
    this.approachingRouteId,
    this.upstreamNotYet,
    this.skipped,
    this.skipPossible = false,
  });

  final ShuttleStopBus? lastBus;
  final int? lastBusRouteId;

  /// 마지막 버스 뒤로, 뒤 정류장 제보로 짐작한 통과
  final ShuttleStopPassedEstimate? passedEstimate;
  final ShuttleStopNotYet? notYet;
  final ShuttleStopApproaching? approaching;
  final int? approachingRouteId;

  /// 앞 정류장의 "안 와요" (알림만)
  final ShuttleStopUpstreamNotYet? upstreamNotYet;
  final ShuttleStopSkipped? skipped;
  final bool skipPossible;

  bool get isEmpty =>
      lastBus == null &&
      passedEstimate == null &&
      notYet == null &&
      approaching == null &&
      upstreamNotYet == null &&
      skipped == null;
}

/// 마지막 버스는 가장 최근 것, 통과 짐작은 그보다 뒤인 가장 최근 것.
/// "안 와요"는 그 뒤에 낸 것 중 가장 이른 since·가장 큰 인원, 도착 예상은 가장 이른 것.
MergedStopLive mergeStopLive(Iterable<ShuttleStopLive?> lives) {
  final items = lives.whereType<ShuttleStopLive>().toList(growable: false);
  ShuttleStopLive? busOwner;
  for (final live in items) {
    final bus = live.lastBus;
    if (bus == null) continue;
    if (busOwner == null || bus.at.isAfter(busOwner.lastBus!.at)) {
      busOwner = live;
    }
  }
  final lastBus = busOwner?.lastBus;

  ShuttleStopPassedEstimate? passed;
  for (final live in items) {
    final item = live.passedEstimate;
    if (item == null) continue;
    if (lastBus != null && !item.at.isAfter(lastBus.at)) continue;
    if (passed == null || item.at.isAfter(passed.at)) passed = item;
  }

  // 마지막으로 버스가 왔거나 지나간 것으로 보이는 시각. "안 와요"는 그 뒤 것만 센다.
  final floor = passed?.at ?? lastBus?.at;

  DateTime? since;
  DateTime? asOf;
  var count = 0;
  for (final live in items) {
    final notYet = live.notYet;
    if (notYet == null) continue;
    // 다른 노선 버스가 그 뒤에 왔으면 이 정류장 사람은 그 버스를 탔을 것이다.
    if (floor != null && !notYet.asOf.isAfter(floor)) continue;
    if (since == null || notYet.since.isBefore(since)) since = notYet.since;
    if (asOf == null || notYet.asOf.isAfter(asOf)) asOf = notYet.asOf;
    count = math.max(count, notYet.count);
  }
  if (since != null && floor != null && since.isBefore(floor)) {
    since = floor;
  }

  ShuttleStopLive? approachingOwner;
  for (final live in items) {
    final approaching = live.approaching;
    if (approaching == null) continue;
    if (approachingOwner == null ||
        approaching.eta.isBefore(approachingOwner.approaching!.eta)) {
      approachingOwner = live;
    }
  }

  ShuttleStopUpstreamNotYet? upstream;
  for (final live in items) {
    final item = live.upstreamNotYet;
    if (item == null) continue;
    if (upstream == null || item.since.isBefore(upstream.since)) {
      upstream = item;
    }
  }

  ShuttleStopSkipped? skipped;
  for (final live in items) {
    final item = live.skipped;
    if (item == null) continue;
    if (lastBus != null && !item.at.isAfter(lastBus.at)) continue;
    if (skipped == null || item.at.isAfter(skipped.at)) skipped = item;
  }

  return MergedStopLive(
    lastBus: lastBus,
    lastBusRouteId: busOwner?.routeId,
    passedEstimate: passed,
    notYet: since == null || asOf == null
        ? null
        : ShuttleStopNotYet(since: since, count: count, asOf: asOf),
    approaching: approachingOwner?.approaching,
    approachingRouteId: approachingOwner?.routeId,
    upstreamNotYet: upstream,
    skipped: skipped,
    skipPossible: items.any((live) => live.skipPossible),
  );
}

/// 화면 한 줄. [strong]이면 진하게, 아니면 회색으로 그린다.
class StopLiveLine {
  const StopLiveLine(this.text, {this.strong = false});

  final String text;
  final bool strong;

  @override
  bool operator ==(Object other) =>
      other is StopLiveLine && other.text == text && other.strong == strong;

  @override
  int get hashCode => Object.hash(text, strong);

  @override
  String toString() => 'StopLiveLine($text, strong: $strong)';
}

/// "탑승자" / "2명" / "제보 1명"
String stopReporterLabel({required int reporters, bool rider = false}) {
  if (rider) return '탑승자';
  if (reporters >= 2) return '$reporters명';
  return '제보 1명';
}

/// "12분째" 또는 마지막 제보가 오래됐으면 "08:50 기준"
String _notYetAge(ShuttleStopNotYet notYet, DateTime now) {
  if (now.difference(notYet.asOf) <= kFreshStopFact) {
    final minutes = math.max(0, now.difference(notYet.since).inMinutes);
    return '$minutes분째';
  }
  return '${formatClock(notYet.asOf)} 기준';
}

String _approachingText(
  ShuttleStopApproaching approaching,
  DateTime now,
  String Function(int stationId) stationName,
) {
  final who = stopReporterLabel(
    reporters: approaching.reporters,
    rider: approaching.rider,
  );
  final from = stationName(approaching.fromStationId);
  final seen = '$from ${formatClock(approaching.seenAt)} 지남';
  if (now.difference(approaching.eta) > kStaleEta) {
    return '$seen · 약 ${formatClock(approaching.eta)} 예상이었어요 ($who)';
  }
  return '$seen → 약 ${formatClock(approaching.eta)} ($who)';
}

/// "11:42쯤 지나갔을 수 있어요"
String _passedLead(ShuttleStopPassedEstimate passed) =>
    '${formatClock(passed.at)}쯤 지나갔을 수 있어요';

/// 기다리는 중 바 첫 줄. 우선순위대로 하나만 보여 준다.
/// 시각은 버스를 본 제보(탑승자 우선)로만 만들고, "안 와요"는 알림으로만 쓴다.
///
/// 1. 앞 정류장 통과 → 도착 예상 (예상이 안 지났을 때)
/// 2. 이 정류장 "안 와요" (앞에 예상 지남 / 지나갔을 수 있음 / 마지막 버스 중 하나)
/// 3. 만차로 안 서고 지나감
/// 4. 뒤 정류장 제보로 짐작한 통과
/// 5. 예상이 지난 도착 예상
/// 6. 앞 정류장 "안 와요"
/// 7. 마지막 버스
/// 8. 다음 버스 예정([nextScheduled])
StopLiveLine? stopLiveHeadline(
  MergedStopLive live, {
  required DateTime now,
  required String Function(int stationId) stationName,
  DateTime? nextScheduled,
}) {
  final approaching = live.approaching;
  final staleApproaching =
      approaching != null && now.difference(approaching.eta) > kStaleEta;
  if (approaching != null && !staleApproaching) {
    return StopLiveLine(
      _approachingText(approaching, now, stationName),
      strong: approaching.trusted,
    );
  }
  final notYet = live.notYet;
  final lastBus = live.lastBus;
  final passed = live.passedEstimate;
  if (notYet != null) {
    final String? lead;
    if (approaching != null && notYet.asOf.isAfter(approaching.eta)) {
      lead = '약 ${formatClock(approaching.eta)} 예상이 지났어요';
    } else if (passed != null) {
      lead = _passedLead(passed);
    } else if (lastBus != null) {
      lead = '마지막 버스 ${formatClock(lastBus.at)}';
    } else {
      lead = null;
    }
    final parts = [
      ?lead,
      lead != null
          ? '그 뒤 안 왔다는 제보 ${notYet.count}명'
          : '안 왔다는 제보 ${notYet.count}명',
      _notYetAge(notYet, now),
    ];
    return StopLiveLine(parts.join(' · '), strong: notYet.trusted);
  }
  final skipped = live.skipped;
  if (skipped != null) {
    return StopLiveLine(
      '${formatClock(skipped.at)}쯤 만차로 안 서고 지나갔어요',
      strong: true,
    );
  }
  if (passed != null) {
    final who = passed.rider ? '탑승자' : '제보';
    return StopLiveLine(
      '${_passedLead(passed)} · ${stationName(passed.fromStationId)} $who 기준',
      strong: passed.rider,
    );
  }
  if (approaching != null) {
    return StopLiveLine(_approachingText(approaching, now, stationName));
  }
  final upstream = live.upstreamNotYet;
  if (upstream != null) {
    return StopLiveLine(
      '앞 정류장 ${stationName(upstream.stationId)} · '
      '안 왔다는 제보 ${upstream.count}명 · ${_notYetAge(upstream.notYet, now)}',
      strong: upstream.trusted,
    );
  }
  if (lastBus != null) {
    final who = stopReporterLabel(
      reporters: lastBus.reporters,
      rider: lastBus.rider,
    );
    final full = lastBus.full ? ' · 만차' : '';
    return StopLiveLine(
      '마지막 버스 ${formatClock(lastBus.at)} ($who)$full',
      strong: lastBus.trusted,
    );
  }
  if (nextScheduled != null) {
    return StopLiveLine('다음 버스 ${formatClock(nextScheduled)} 예정');
  }
  return null;
}

/// '지금 버스' 요약 카드의 정류장 한 줄. 보여 줄 게 없으면 null.
StopLiveLine? stopLiveSummaryLine(
  ShuttleStopLive live, {
  required DateTime now,
  required String name,
  required String Function(int stationId) stationName,
}) {
  final lastBus = live.lastBus;
  final notYet = live.notYet;
  if (notYet != null) {
    return StopLiveLine(
      '$name 안 왔다는 제보 ${notYet.count}명 · ${_notYetAge(notYet, now)}',
      strong: notYet.trusted,
    );
  }
  final skipped = live.skipped;
  if (skipped != null) {
    return StopLiveLine(
      '$name ${formatClock(skipped.at)}쯤 만차로 안 섰어요',
      strong: true,
    );
  }
  final passed = live.passedEstimate;
  if (passed != null) {
    return StopLiveLine('$name ${formatClock(passed.at)}쯤 지난 듯 (추정)');
  }
  if (lastBus != null) {
    final who = stopReporterLabel(
      reporters: lastBus.reporters,
      rider: lastBus.rider,
    );
    return StopLiveLine(
      '$name ${formatClock(lastBus.at)} 지남 ($who)${lastBus.full ? ' · 만차' : ''}',
      strong: lastBus.trusted,
    );
  }
  final approaching = live.approaching;
  if (approaching != null && now.difference(approaching.eta) <= kStaleEta) {
    final who = stopReporterLabel(
      reporters: approaching.reporters,
      rider: approaching.rider,
    );
    return StopLiveLine(
      '$name 약 ${formatClock(approaching.eta)} 도착 예상 ($who)',
      strong: approaching.trusted,
    );
  }
  return null;
}

/// 여정 카드의 "안 왔다는 제보 n명" 칩. 승차 예정이 지났고,
/// 예정보다 [kEarlyDepartureGrace] 이상 먼저부터 버스가 안 왔다는 제보가 있을 때 인원을 돌려준다.
/// 예정 직전부터 기다렸으면 버스가 조금 일찍 떠났을 수 있어 세지 않는다.
int? reportedNotComeCount({
  required DateTime boardingTime,
  required MergedStopLive live,
  required DateTime now,
}) {
  final notYet = live.notYet;
  if (notYet == null || now.isBefore(boardingTime)) return null;
  if (notYet.since.isAfter(boardingTime.subtract(kEarlyDepartureGrace))) {
    return null;
  }
  return notYet.count;
}
