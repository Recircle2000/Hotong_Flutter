// 셔틀 지연 제보 서버 계약 모델 (`/shuttle/delays`, `/shuttle/delay-reports`)

/// 회차 상태. 서버가 새 상태를 보내면 [unknown]으로 두고 표시하지 않는다.
enum ShuttleRunDelayStatus {
  cancelled('cancelled'),
  suspectedCancelled('suspected_cancelled'),
  delayed('delayed'),
  notYet('not_yet'),
  // 직행 예고만 있는 회차
  skipped('skipped'),
  unknown('');

  const ShuttleRunDelayStatus(this.code);

  final String code;

  static ShuttleRunDelayStatus fromCode(Object? code) {
    for (final status in values) {
      if (status != unknown && status.code == code) return status;
    }
    return unknown;
  }
}

enum ShuttleDelayReportType {
  // 버스가 방금 왔어요 / 방금 지났어요
  arrived('ARRIVED'),
  // 아직 안 왔어요
  notYet('NOT_YET'),
  // 다음 정류장 안 서요(만차 직행). 탑승 모드에서만 보낸다.
  passedBy('PASSED_BY');

  const ShuttleDelayReportType(this.code);

  final String code;

  static ShuttleDelayReportType? fromCode(Object? code) {
    for (final type in values) {
      if (type.code == code) return type;
    }
    return null;
  }
}

enum ShuttleDelayReportMode {
  waiting('WAITING'),
  riding('RIDING');

  const ShuttleDelayReportMode(this.code);

  final String code;

  static ShuttleDelayReportMode? fromCode(Object? code) {
    for (final mode in values) {
      if (mode.code == code) return mode;
    }
    return null;
  }
}

/// 정류장별 지연(분). 첫 관측 정류장부터 뒤로 전파된 값이다.
class ShuttleStopDelay {
  const ShuttleStopDelay({required this.stopOrder, required this.delayMinutes});

  final int stopOrder;
  final int delayMinutes;

  factory ShuttleStopDelay.fromJson(Map<String, dynamic> json) {
    return ShuttleStopDelay(
      stopOrder: _asInt(json['stop_order']) ?? 0,
      delayMinutes: _asInt(json['delay_minutes']) ?? 0,
    );
  }
}

/// 한 정류장의 "아직 안 왔어요" 제보
class ShuttleNotYetStop {
  const ShuttleNotYetStop({
    required this.stopOrder,
    required this.count,
    this.asOf,
    this.skipPossible = false,
  });

  final int stopOrder;
  final int count;
  final DateTime? asOf;

  /// 만차로 직행했을 수 있는 정류장·시간대의 제보
  final bool skipPossible;

  factory ShuttleNotYetStop.fromJson(Map<String, dynamic> json) {
    return ShuttleNotYetStop(
      stopOrder: _asInt(json['stop_order']) ?? 0,
      count: _asInt(json['count']) ?? 0,
      asOf: _asDateTime(json['as_of']),
      skipPossible: json['skip_possible'] == true,
    );
  }
}

/// "아직 안 왔어요" 제보 묶음.
///
/// 정류장 S에 아직 안 왔다는 제보는 S와 그 뒤 정류장에만 뜻이 있다.
/// 앞 정류장을 보는 사람에게는 버스가 이미 지나갔는지 알려 주지 못한다.
class ShuttleNotYet {
  const ShuttleNotYet({required this.count, this.asOf, this.stops = const []});

  /// 회차 전체 기준(서로 다른 기기 수)
  final int count;
  final DateTime? asOf;

  /// 정류장 순서대로
  final List<ShuttleNotYetStop> stops;

  /// [stopOrder] 정류장을 보는 사람에게 해당하는 제보.
  /// 그 정류장이나 앞 정류장 제보 중 가장 가까운 것이고, 없으면 null.
  ShuttleNotYetStop? forStop(int stopOrder) {
    ShuttleNotYetStop? best;
    for (final item in stops) {
      if (item.count <= 0 || item.stopOrder > stopOrder) continue;
      if (best == null || item.stopOrder > best.stopOrder) best = item;
    }
    return best;
  }

  factory ShuttleNotYet.fromJson(Map<String, dynamic> json) {
    final stops =
        _asMapList(json['stops']).map(ShuttleNotYetStop.fromJson).toList()
          ..sort((a, b) => a.stopOrder.compareTo(b.stopOrder));
    return ShuttleNotYet(
      count: _asInt(json['count']) ?? 0,
      asOf: _asDateTime(json['as_of']),
      stops: List.unmodifiable(stops),
    );
  }
}

/// 탑승자가 "다음 정류장 안 서요"로 예고한 정류장
class ShuttleSkippedStop {
  const ShuttleSkippedStop({
    required this.stopOrder,
    required this.count,
    required this.confirmed,
  });

  final int stopOrder;
  final int count;
  final bool confirmed;

  factory ShuttleSkippedStop.fromJson(Map<String, dynamic> json) {
    return ShuttleSkippedStop(
      stopOrder: _asInt(json['stop_order']) ?? 0,
      count: _asInt(json['count']) ?? 0,
      confirmed: json['confirmed'] == true,
    );
  }
}

/// 회차 하나의 지연·결행 상태. 서버 출력 필드를 그대로 담는다.
class ShuttleRunDelay {
  const ShuttleRunDelay({
    required this.scheduleId,
    required this.status,
    this.routeId,
    this.delayMinutes,
    this.asOf,
    this.confirmed = false,
    this.reporterCount = 0,
    this.stopDelays = const [],
    this.notYet,
    this.cancelReporterCount = 0,
    this.skippedStops = const [],
    this.skipPossible = false,
  });

  final int scheduleId;
  final int? routeId;
  final ShuttleRunDelayStatus status;

  /// 대표 지연(분). 음수면 조기 출발이다.
  final int? delayMinutes;
  final DateTime? asOf;
  final bool confirmed;
  final int reporterCount;
  final List<ShuttleStopDelay> stopDelays;
  final ShuttleNotYet? notYet;
  final int cancelReporterCount;
  final List<ShuttleSkippedStop> skippedStops;

  /// 직행 가능 정류장의 "아직 안 왔어요"라 직행했을 수도 있다.
  final bool skipPossible;

  bool get isCancelled => status == ShuttleRunDelayStatus.cancelled;
  bool get isSuspectedCancelled =>
      status == ShuttleRunDelayStatus.suspectedCancelled;
  bool get isCancelledOrSuspected => isCancelled || isSuspectedCancelled;

  /// 정류장 지연. 첫 관측 정류장보다 앞이면 null.
  int? delayAtStop(int stopOrder) {
    for (final item in stopDelays) {
      if (item.stopOrder == stopOrder) return item.delayMinutes;
    }
    return null;
  }

  ShuttleSkippedStop? skippedAt(int stopOrder) {
    for (final item in skippedStops) {
      if (item.stopOrder == stopOrder) return item;
    }
    return null;
  }

  factory ShuttleRunDelay.fromJson(Map<String, dynamic> json) {
    final notYet = json['not_yet'];
    return ShuttleRunDelay(
      scheduleId: _asInt(json['schedule_id']) ?? 0,
      routeId: _asInt(json['route_id']),
      status: ShuttleRunDelayStatus.fromCode(json['status']),
      delayMinutes: _asInt(json['delay_minutes']),
      asOf: _asDateTime(json['as_of']),
      confirmed: json['confirmed'] == true,
      reporterCount: _asInt(json['reporter_count']) ?? 0,
      stopDelays: _asMapList(
        json['stop_delays'],
      ).map(ShuttleStopDelay.fromJson).toList(growable: false),
      notYet: notYet is Map
          ? ShuttleNotYet.fromJson(Map<String, dynamic>.from(notYet))
          : null,
      cancelReporterCount: _asInt(json['cancel_reporter_count']) ?? 0,
      skippedStops: _asMapList(
        json['skipped_stops'],
      ).map(ShuttleSkippedStop.fromJson).toList(growable: false),
      skipPossible: json['skip_possible'] == true,
    );
  }
}

/// 만차면 안 서고 직행하는 일이 잦은 정류장과 시간대 (관리자 설정)
class ShuttleSkipProneStop {
  const ShuttleSkipProneStop({
    required this.routeId,
    required this.stationId,
    required this.startMinutes,
    required this.endMinutes,
  });

  final int routeId;
  final int stationId;

  /// 0시부터 센 분. 끝이 시작보다 이르면 자정을 넘는 시간대다.
  final int startMinutes;
  final int endMinutes;

  bool covers({
    required int routeId,
    required int stationId,
    required DateTime at,
  }) {
    if (routeId != this.routeId || stationId != this.stationId) return false;
    final minutes = at.hour * 60 + at.minute;
    if (startMinutes <= endMinutes) {
      return startMinutes <= minutes && minutes <= endMinutes;
    }
    return minutes >= startMinutes || minutes <= endMinutes;
  }

  /// 형식이 맞지 않으면 null
  static ShuttleSkipProneStop? tryParse(Map<String, dynamic> json) {
    final routeId = _asInt(json['route_id']);
    final stationId = _asInt(json['station_id']);
    final start = _parseHourMinute(json['start']);
    final end = _parseHourMinute(json['end']);
    if (routeId == null || stationId == null || start == null || end == null) {
      return null;
    }
    return ShuttleSkipProneStop(
      routeId: routeId,
      stationId: stationId,
      startMinutes: start,
      endMinutes: end,
    );
  }

  static int? _parseHourMinute(Object? raw) {
    final parts = raw?.toString().split(':');
    if (parts == null || parts.length < 2) return null;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) return null;
    return hour * 60 + minute;
  }
}

/// `GET /shuttle/delays?date=` 응답
class ShuttleDelaysResponse {
  const ShuttleDelaysResponse({
    required this.date,
    required this.enabled,
    required this.items,
    this.serverTime,
    this.skipProneStops = const [],
  });

  final String date;
  final bool enabled;
  final DateTime? serverTime;
  final List<ShuttleRunDelay> items;
  final List<ShuttleSkipProneStop> skipProneStops;

  factory ShuttleDelaysResponse.fromJson(Map<String, dynamic> json) {
    return ShuttleDelaysResponse(
      date: json['date']?.toString() ?? '',
      enabled: json['enabled'] == true,
      serverTime: _asDateTime(json['server_time']),
      items: _asMapList(json['items'])
          .map(ShuttleRunDelay.fromJson)
          .where((item) => item.status != ShuttleRunDelayStatus.unknown)
          .toList(growable: false),
      skipProneStops: _asMapList(json['skip_prone_stops'])
          .map(ShuttleSkipProneStop.tryParse)
          .whereType<ShuttleSkipProneStop>()
          .toList(growable: false),
    );
  }
}

/// `POST /shuttle/delay-reports` 응답
class ShuttleDelayReportResult {
  const ShuttleDelayReportResult({
    required this.matchedScheduleId,
    required this.ambiguous,
    this.item,
    this.serverTime,
  });

  final int? matchedScheduleId;

  /// 비슷한 시간대 회차가 많아 회차를 특정하지 못했다.
  final bool ambiguous;
  final ShuttleRunDelay? item;
  final DateTime? serverTime;

  factory ShuttleDelayReportResult.fromJson(Map<String, dynamic> json) {
    final item = json['item'];
    return ShuttleDelayReportResult(
      matchedScheduleId: _asInt(json['matched_schedule_id']),
      ambiguous: json['ambiguous'] == true,
      item: item is Map
          ? ShuttleRunDelay.fromJson(Map<String, dynamic>.from(item))
          : null,
      serverTime: _asDateTime(json['server_time']),
    );
  }
}

/// 이 기기에서 보낸 제보 기록. 바텀시트의 "제보함 08:38"과 기본 정류장 선택에 쓴다.
class MyShuttleDelayReport {
  const MyShuttleDelayReport({
    required this.routeId,
    required this.stationId,
    required this.stopOrder,
    required this.type,
    required this.mode,
    required this.reportedAt,
    this.scheduleId,
  });

  final int routeId;
  final int stationId;
  final int stopOrder;
  final int? scheduleId;
  final ShuttleDelayReportType type;
  final ShuttleDelayReportMode mode;
  final DateTime reportedAt;

  Map<String, dynamic> toJson() => {
    'routeId': routeId,
    'stationId': stationId,
    'stopOrder': stopOrder,
    'scheduleId': scheduleId,
    'type': type.code,
    'mode': mode.code,
    'reportedAt': reportedAt.toIso8601String(),
  };

  static MyShuttleDelayReport? tryParse(Object? json) {
    if (json is! Map) return null;
    final type = ShuttleDelayReportType.fromCode(json['type']);
    final mode = ShuttleDelayReportMode.fromCode(json['mode']);
    final reportedAt = DateTime.tryParse(json['reportedAt']?.toString() ?? '');
    final routeId = _asInt(json['routeId']);
    final stationId = _asInt(json['stationId']);
    final stopOrder = _asInt(json['stopOrder']);
    if (type == null ||
        mode == null ||
        reportedAt == null ||
        routeId == null ||
        stationId == null ||
        stopOrder == null) {
      return null;
    }
    return MyShuttleDelayReport(
      routeId: routeId,
      stationId: stationId,
      stopOrder: stopOrder,
      scheduleId: _asInt(json['scheduleId']),
      type: type,
      mode: mode,
      reportedAt: reportedAt,
    );
  }
}

int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value);
  return null;
}

// 서버 시각은 기기 시간대로 바꿔 둔다. 시간대가 없으면 기기 시각으로 본다.
DateTime? _asDateTime(Object? value) {
  if (value == null) return null;
  final parsed = DateTime.tryParse(value.toString());
  if (parsed == null) return null;
  return parsed.isUtc ? parsed.toLocal() : parsed;
}

List<Map<String, dynamic>> _asMapList(Object? value) {
  if (value is! List) return const [];
  return value
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .toList(growable: false);
}
