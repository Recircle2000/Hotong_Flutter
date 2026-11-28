// 셔틀 지연 제보 순수 계산 (화면·서비스에서 같이 쓰고 테스트한다)
import 'dart:math' as math;

import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';

/// 이 값보다 작은 지연은 보여 주지 않는다.
const int kMinDisplayDelayMinutes = 3;

/// "아직 안 왔어요"와 "다음 정류장 안 서요"는 정류장마다 20분에 1번만 받는다.
const Duration kRepeatReportWindow = Duration(minutes: 20);

/// 제보 버튼은 첫 정류장 5분 전부터 마지막 정류장 60분 뒤까지 보인다.
const Duration kReportOpenBefore = Duration(minutes: 5);
const Duration kReportOpenAfter = Duration(minutes: 60);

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

/// 제보 버튼을 보여 줄 시간대인지. [now]는 서버 시각으로 보정한 값이다.
bool isReportWindowOpen(
  List<ScheduleStop> stops,
  DateTime now, {
  ShuttleRunDelay? run,
}) {
  if (stops.isEmpty) return false;
  final first = timeOnDate(stops.first.arrivalTime, now);
  final last = timeOnDate(stops.last.arrivalTime, now);
  if (first == null || last == null) return false;
  final delay = math.max(0, confirmedRunDelay(run) ?? 0);
  final opensAt = first.subtract(kReportOpenBefore);
  final closesAt = last.add(Duration(minutes: delay)).add(kReportOpenAfter);
  return !now.isBefore(opensAt) && !now.isAfter(closesAt);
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

/// 바텀시트 기본 정류장 위치.
///
/// 대기: 지금 시각에 가장 가까운 정류장. 탑승: 이 회차에서 마지막으로 제보한 정류장의 다음.
int defaultReportStopIndex({
  required List<ScheduleStop> stops,
  required ShuttleDelayReportMode mode,
  required DateTime now,
  List<MyShuttleDelayReport> myReports = const [],
  int? scheduleId,
  int? routeId,
}) {
  if (stops.isEmpty) return 0;
  if (mode == ShuttleDelayReportMode.riding) {
    final mine =
        myReports
            .where(
              (report) =>
                  report.type == ShuttleDelayReportType.arrived &&
                  (scheduleId == null ||
                      report.scheduleId == null ||
                      report.scheduleId == scheduleId) &&
                  (routeId == null || report.routeId == routeId),
            )
            .toList()
          ..sort((a, b) => a.reportedAt.compareTo(b.reportedAt));
    if (mine.isNotEmpty) {
      final lastOrder = mine.last.stopOrder;
      final next = stops.indexWhere((stop) => stop.stopOrder > lastOrder);
      return next == -1 ? stops.length - 1 : next;
    }
  }
  var bestIndex = 0;
  int? bestGap;
  final nowMinutes = now.hour * 60 + now.minute;
  for (var index = 0; index < stops.length; index++) {
    final minutes = minutesOfDay(stops[index].arrivalTime);
    if (minutes == null) continue;
    final gap = (minutes - nowMinutes).abs();
    if (bestGap == null || gap < bestGap) {
      bestGap = gap;
      bestIndex = index;
    }
  }
  return bestIndex;
}

/// 여정 화면에서 연 시트의 승차·하차 정류장 위치(정류장 목록 인덱스)
typedef ShuttleReportStopRange = ({int boarding, int alighting});

/// 모드별로 고를 수 있는 정류장 인덱스.
///
/// [range]가 있으면(여정 화면) 대기는 승차 정류장만, 탑승은 승차~하차 구간만 고른다.
/// 없거나 목록과 맞지 않으면 전체 정류장을 고를 수 있다.
List<int> selectableReportStopIndexes({
  required int stopCount,
  required ShuttleDelayReportMode mode,
  ShuttleReportStopRange? range,
}) {
  final all = [for (var index = 0; index < stopCount; index++) index];
  if (range == null ||
      range.boarding < 0 ||
      range.alighting >= stopCount ||
      range.alighting < range.boarding) {
    return all;
  }
  if (mode == ShuttleDelayReportMode.waiting) return [range.boarding];
  return [
    for (var index = range.boarding; index <= range.alighting; index++) index,
  ];
}

/// [index]가 고를 수 없는 위치면 가장 가까운 고를 수 있는 위치로 옮긴다.
int clampToSelectableIndex(int index, List<int> selectable) {
  if (selectable.isEmpty || selectable.contains(index)) return index;
  var best = selectable.first;
  for (final candidate in selectable) {
    if ((candidate - index).abs() < (best - index).abs()) best = candidate;
  }
  return best;
}

/// 같은 정류장에 같은 종류를 20분 안에 이미 냈으면 그 제보.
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

/// "아직 안 왔어요" 버튼 상태
enum NotYetButtonState {
  // 예정 시각 전이라 누를 수 없음
  beforeSchedule,
  // 20분 안에 이미 제보함
  alreadyReported,
  enabled,
}

NotYetButtonState notYetButtonState({
  required String scheduledTime,
  required DateTime now,
  MyShuttleDelayReport? recentReport,
}) {
  if (recentReport != null) return NotYetButtonState.alreadyReported;
  final scheduled = timeOnDate(scheduledTime, now);
  if (scheduled == null || now.isBefore(scheduled)) {
    return NotYetButtonState.beforeSchedule;
  }
  return NotYetButtonState.enabled;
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

/// 승차 정류장 예정 시각이 지나도 이 시간 동안은 "아직 안 왔을 수 있는" 회차로 본다.
const Duration kAwaitingArrivalGrace = Duration(minutes: 15);

/// "아직 안 왔어요" 제보가 살아 있으면 이 시간까지 늘려서 기다린다.
const Duration kAwaitingArrivalMax = Duration(minutes: 30);

/// 내 도착 제보 뒤 "이 버스 타셨나요?"를 묻는 시간
const Duration kBoardPromptWindow = Duration(minutes: 20);

/// 하차 정류장 예정 시각(+지연)이 이만큼 지나면 탑승 중 표시를 끝낸다.
const Duration kRidingSessionTail = Duration(minutes: 30);

/// 여정 카드의 승차 정류장 기준 제보 단계
enum BoardingReportPhase {
  /// 바로 제보를 보여 주지 않는다.
  none,

  /// 승차 예정 5분 전부터 예정 시각까지. "방금 왔어요"만 받는다.
  beforeDeparture,

  /// 예정 시각이 지났지만 버스 도착을 확인하지 못했다. "아직 안 왔어요"도 받는다.
  awaiting,
}

bool _isSameRun(
  MyShuttleDelayReport report, {
  required int routeId,
  required int scheduleId,
}) =>
    report.routeId == routeId &&
    (report.scheduleId == null || report.scheduleId == scheduleId);

/// 이 회차 [boardingStopOrder] 또는 그 뒤 정류장에 내가 낸 마지막 도착 제보
MyShuttleDelayReport? myArrivalAtOrAfter({
  required List<MyShuttleDelayReport> myReports,
  required int routeId,
  required int scheduleId,
  required int boardingStopOrder,
}) {
  MyShuttleDelayReport? latest;
  for (final report in myReports) {
    if (report.type != ShuttleDelayReportType.arrived ||
        report.stopOrder < boardingStopOrder ||
        !_isSameRun(report, routeId: routeId, scheduleId: scheduleId)) {
      continue;
    }
    if (latest == null || report.reportedAt.isAfter(latest.reportedAt)) {
      latest = report;
    }
  }
  return latest;
}

/// 여정 카드에서 승차 정류장 바로 제보를 보여 줄 단계.
///
/// [boardingTime]은 승차 정류장 예정 시각에 확정 지연을 더한 값이다.
/// 관리자 결행 회차와 내가 이미 도착을 제보한 회차는 [BoardingReportPhase.none]이다.
BoardingReportPhase boardingReportPhase({
  required DateTime boardingTime,
  required DateTime now,
  required int routeId,
  required int scheduleId,
  required int boardingStopOrder,
  ShuttleRunDelay? run,
  List<MyShuttleDelayReport> myReports = const [],
}) {
  if (run?.isCancelled ?? false) return BoardingReportPhase.none;
  final mine = myArrivalAtOrAfter(
    myReports: myReports,
    routeId: routeId,
    scheduleId: scheduleId,
    boardingStopOrder: boardingStopOrder,
  );
  if (mine != null) return BoardingReportPhase.none;
  if (now.isBefore(boardingTime.subtract(kReportOpenBefore))) {
    return BoardingReportPhase.none;
  }
  if (now.isBefore(boardingTime)) return BoardingReportPhase.beforeDeparture;
  // 뒤 정류장의 "아직 안 왔어요"는 내 정류장을 지났는지 알려 주지 못하므로 세지 않는다.
  final notYetActive = run?.notYet?.forStop(boardingStopOrder) != null;
  final until = boardingTime.add(
    notYetActive ? kAwaitingArrivalMax : kAwaitingArrivalGrace,
  );
  return now.isBefore(until)
      ? BoardingReportPhase.awaiting
      : BoardingReportPhase.none;
}

/// 내가 승차 정류장 도착을 제보한 지 얼마 안 돼 "이 버스 타셨나요?"를 물을지
bool shouldAskBoarded({
  required DateTime now,
  required int routeId,
  required int scheduleId,
  required int boardingStopOrder,
  List<MyShuttleDelayReport> myReports = const [],
}) {
  for (final report in myReports) {
    if (report.type != ShuttleDelayReportType.arrived ||
        report.mode != ShuttleDelayReportMode.waiting ||
        report.stopOrder != boardingStopOrder ||
        !_isSameRun(report, routeId: routeId, scheduleId: scheduleId)) {
      continue;
    }
    if (now.difference(report.reportedAt) < kBoardPromptWindow) return true;
  }
  return false;
}

/// 시트를 열 때 고를 모드. 이 회차를 타고 있다는 흔적이 있으면 "타고 있어요".
///
/// 흔적: 탑승 중 표시 중, 최근 탑승 모드 제보, 여정의 승차 정류장 도착 제보.
ShuttleDelayReportMode inferReportMode({
  required DateTime now,
  required int routeId,
  required int scheduleId,
  List<MyShuttleDelayReport> myReports = const [],
  int? boardingStopOrder,
  bool ridingThisRun = false,
}) {
  if (ridingThisRun) return ShuttleDelayReportMode.riding;
  for (final report in myReports) {
    if (!_isSameRun(report, routeId: routeId, scheduleId: scheduleId)) {
      continue;
    }
    if (now.difference(report.reportedAt) > const Duration(minutes: 90)) {
      continue;
    }
    if (report.mode == ShuttleDelayReportMode.riding) {
      return ShuttleDelayReportMode.riding;
    }
    if (boardingStopOrder != null &&
        report.type == ShuttleDelayReportType.arrived &&
        report.stopOrder == boardingStopOrder) {
      return ShuttleDelayReportMode.riding;
    }
  }
  return ShuttleDelayReportMode.waiting;
}

/// 탑승 중 바에서 다음에 제보할 정류장 인덱스. 하차 정류장까지 제보했으면 null.
///
/// 이 회차 제보와, 탑승을 시작한 뒤([since]) 같은 노선에 낸 도착 제보를 함께 본다.
/// 서버가 다른 회차로 맞춰도 내 위치는 그대로 이어 가기 위해서다.
int? ridingNextStopIndex({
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
  int? reachedOrder;
  for (final report in myReports) {
    // 만차로 안 서고 지나간 정류장도 지난 것으로 본다.
    final passed =
        report.type == ShuttleDelayReportType.arrived ||
        report.type == ShuttleDelayReportType.passedBy;
    if (!passed || report.routeId != routeId) continue;
    final sameRun =
        report.scheduleId == null || report.scheduleId == scheduleId;
    final duringRide = since != null && !report.reportedAt.isBefore(since);
    if (!sameRun && !duringRide) continue;
    if (report.stopOrder < firstOrder || report.stopOrder > lastOrder) continue;
    if (reachedOrder == null || report.stopOrder > reachedOrder) {
      reachedOrder = report.stopOrder;
    }
  }
  if (reachedOrder == null) {
    // 아직 아무 정류장도 안 지났으면 승차 정류장 다음부터 받는다.
    return boardingIndex < alightingIndex ? boardingIndex + 1 : boardingIndex;
  }
  for (var index = boardingIndex; index <= alightingIndex; index++) {
    if (stops[index].stopOrder > reachedOrder) return index;
  }
  return null;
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
