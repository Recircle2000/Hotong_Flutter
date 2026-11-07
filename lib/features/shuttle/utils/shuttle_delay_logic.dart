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
