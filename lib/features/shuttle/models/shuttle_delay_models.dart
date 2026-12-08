// 셔틀 지연 제보 서버 계약 모델 (`/shuttle/delays`, `/shuttle/delay-reports`)

/// 회차 상태. 서버가 새 상태를 보내면 [unknown]으로 두고 표시하지 않는다.
///
/// 배차 간격이 좁으면 지연이 어느 회차 것인지 알 수 없어서, 서버는 결행과
/// 앞뒤 회차와 멀리 떨어진 회차의 지연만 보낸다. 나머지는 [ShuttleStopLive]로 본다.
enum ShuttleRunDelayStatus {
  cancelled('cancelled'),
  suspectedCancelled('suspected_cancelled'),
  delayed('delayed'),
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
  // 탔어요 / 지났어요 / 만차라 못 탔어요(버스는 왔다)
  arrived('ARRIVED'),
  // n분째 안 와요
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
    this.cancelReporterCount = 0,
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
  final int cancelReporterCount;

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

  factory ShuttleRunDelay.fromJson(Map<String, dynamic> json) {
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
      cancelReporterCount: _asInt(json['cancel_reporter_count']) ?? 0,
    );
  }
}

/// 정류장에 온 버스 한 대(몇 분 안의 도착 제보를 묶은 것)
class ShuttleStopBus {
  const ShuttleStopBus({
    required this.at,
    this.reporters = 1,
    this.rider = false,
    this.full = false,
  });

  /// 가장 이른 제보 시각
  final DateTime at;

  /// 서로 다른 기기 수
  final int reporters;

  /// 버스 안에서 낸 제보가 있다.
  final bool rider;

  /// 만차라 못 탔다는 제보가 있다.
  final bool full;

  /// 2명 이상이거나 탑승자 제보면 믿을 만하다.
  bool get trusted => rider || reporters >= 2;

  static ShuttleStopBus? tryParse(Object? json) {
    if (json is! Map) return null;
    final at = _asDateTime(json['at']);
    if (at == null) return null;
    return ShuttleStopBus(
      at: at,
      reporters: _asInt(json['reporters']) ?? 1,
      rider: json['rider'] == true,
      full: json['full'] == true,
    );
  }
}

/// 마지막 버스 뒤로 이 정류장에 버스가 안 왔다는 제보
class ShuttleStopNotYet {
  const ShuttleStopNotYet({
    required this.since,
    required this.count,
    required this.asOf,
  });

  /// 이때부터 안 왔다(기다린 시간을 이어 붙인 값)
  final DateTime since;
  final int count;

  /// 마지막 제보 시각
  final DateTime asOf;

  bool get trusted => count >= 2;

  static ShuttleStopNotYet? tryParse(Object? json) {
    if (json is! Map) return null;
    final since = _asDateTime(json['since']);
    final asOf = _asDateTime(json['as_of']);
    if (since == null || asOf == null) return null;
    return ShuttleStopNotYet(
      since: since,
      count: _asInt(json['count']) ?? 1,
      asOf: asOf,
    );
  }
}

/// 앞 정류장에서 본 버스와 이 정류장 도착 예상
class ShuttleStopApproaching {
  const ShuttleStopApproaching({
    required this.fromStationId,
    required this.seenAt,
    required this.eta,
    this.reporters = 1,
    this.rider = false,
  });

  final int fromStationId;
  final DateTime seenAt;

  /// 앞 정류장 시각 + 시간표 소요
  final DateTime eta;
  final int reporters;
  final bool rider;

  bool get trusted => rider || reporters >= 2;

  static ShuttleStopApproaching? tryParse(Object? json) {
    if (json is! Map) return null;
    final from = _asInt(json['from_station_id']);
    final seenAt = _asDateTime(json['seen_at']);
    final eta = _asDateTime(json['eta']);
    if (from == null || seenAt == null || eta == null) return null;
    return ShuttleStopApproaching(
      fromStationId: from,
      seenAt: seenAt,
      eta: eta,
      reporters: _asInt(json['reporters']) ?? 1,
      rider: json['rider'] == true,
    );
  }
}

/// 뒤 정류장에서 본 버스로 짐작한, 이 정류장을 지난 시각
class ShuttleStopPassedEstimate {
  const ShuttleStopPassedEstimate({
    required this.at,
    required this.fromStationId,
    required this.seenAt,
    this.reporters = 1,
    this.rider = false,
  });

  /// 짐작한 통과 시각
  final DateTime at;

  /// 버스를 본 뒤 정류장
  final int fromStationId;
  final DateTime seenAt;
  final int reporters;
  final bool rider;

  static ShuttleStopPassedEstimate? tryParse(Object? json) {
    if (json is! Map) return null;
    final at = _asDateTime(json['at']);
    final from = _asInt(json['from_station_id']);
    final seenAt = _asDateTime(json['seen_at']);
    if (at == null || from == null || seenAt == null) return null;
    return ShuttleStopPassedEstimate(
      at: at,
      fromStationId: from,
      seenAt: seenAt,
      reporters: _asInt(json['reporters']) ?? 1,
      rider: json['rider'] == true,
    );
  }
}

/// 가장 가까운 앞 정류장의 "안 와요". 도착 예상은 만들지 않고 알림으로만 쓴다.
class ShuttleStopUpstreamNotYet {
  const ShuttleStopUpstreamNotYet({
    required this.stationId,
    required this.since,
    required this.count,
    required this.asOf,
    this.travelMinutes = 0,
  });

  final int stationId;
  final DateTime since;
  final int count;
  final DateTime asOf;

  /// 앞 정류장에서 이 정류장까지 시간표 소요(분)
  final int travelMinutes;

  bool get trusted => count >= 2;

  /// 같은 값을 [ShuttleStopNotYet]으로 다룬다("n분째" 문구 재사용).
  ShuttleStopNotYet get notYet =>
      ShuttleStopNotYet(since: since, count: count, asOf: asOf);

  static ShuttleStopUpstreamNotYet? tryParse(Object? json) {
    if (json is! Map) return null;
    final stationId = _asInt(json['station_id']);
    final since = _asDateTime(json['since']);
    final asOf = _asDateTime(json['as_of']);
    if (stationId == null || since == null || asOf == null) return null;
    return ShuttleStopUpstreamNotYet(
      stationId: stationId,
      since: since,
      count: _asInt(json['count']) ?? 1,
      asOf: asOf,
      travelMinutes: _asInt(json['travel_minutes']) ?? 0,
    );
  }
}

/// 탑승자가 알린 "만차로 안 서고 지나갔어요"
class ShuttleStopSkipped {
  const ShuttleStopSkipped({required this.at, this.count = 1});

  final DateTime at;
  final int count;

  static ShuttleStopSkipped? tryParse(Object? json) {
    if (json is! Map) return null;
    final at = _asDateTime(json['at']);
    if (at == null) return null;
    return ShuttleStopSkipped(at: at, count: _asInt(json['count']) ?? 1);
  }
}

/// 노선의 한 정류장에서 이용자가 본 사실. 회차에 붙이지 않는다.
class ShuttleStopLive {
  const ShuttleStopLive({
    required this.routeId,
    required this.stationId,
    this.lastBus,
    this.passedEstimate,
    this.notYet,
    this.approaching,
    this.upstreamNotYet,
    this.skipped,
    this.skipPossible = false,
  });

  final int routeId;
  final int stationId;
  final ShuttleStopBus? lastBus;

  /// 마지막 버스 뒤로, 뒤 정류장 제보로 짐작한 이 정류장 통과
  final ShuttleStopPassedEstimate? passedEstimate;
  final ShuttleStopNotYet? notYet;
  final ShuttleStopApproaching? approaching;

  /// 가장 가까운 앞 정류장의 "안 와요"
  final ShuttleStopUpstreamNotYet? upstreamNotYet;
  final ShuttleStopSkipped? skipped;

  /// 지금 만차 직행이 잦은 시간대
  final bool skipPossible;

  bool get isEmpty =>
      lastBus == null &&
      passedEstimate == null &&
      notYet == null &&
      approaching == null &&
      upstreamNotYet == null &&
      skipped == null;

  String get key => '$routeId:$stationId';

  static ShuttleStopLive? tryParse(Map<String, dynamic> json) {
    final routeId = _asInt(json['route_id']);
    final stationId = _asInt(json['station_id']);
    if (routeId == null || stationId == null) return null;
    return ShuttleStopLive(
      routeId: routeId,
      stationId: stationId,
      lastBus: ShuttleStopBus.tryParse(json['last_bus']),
      passedEstimate: ShuttleStopPassedEstimate.tryParse(
        json['passed_estimate'],
      ),
      notYet: ShuttleStopNotYet.tryParse(json['not_yet']),
      approaching: ShuttleStopApproaching.tryParse(json['approaching']),
      upstreamNotYet: ShuttleStopUpstreamNotYet.tryParse(
        json['upstream_not_yet'],
      ),
      skipped: ShuttleStopSkipped.tryParse(json['skipped']),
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
    this.stops = const [],
  });

  final String date;
  final bool enabled;
  final DateTime? serverTime;
  final List<ShuttleRunDelay> items;
  final List<ShuttleSkipProneStop> skipProneStops;

  /// 오늘 정류장 실시간
  final List<ShuttleStopLive> stops;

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
      stops: _asMapList(json['stops'])
          .map(ShuttleStopLive.tryParse)
          .whereType<ShuttleStopLive>()
          .where((stop) => !stop.isEmpty)
          .toList(growable: false),
    );
  }
}

/// `POST /shuttle/delay-reports` 응답
class ShuttleDelayReportResult {
  const ShuttleDelayReportResult({
    required this.clientReportId,
    this.reportIds = const [],
    this.routeIds = const [],
    this.serverTime,
  });

  /// 취소할 때 쓰는 ID
  final String clientReportId;
  final List<int> reportIds;

  /// 실제로 저장한 노선. 지금 시간대에 이 정류장을 지나는 회차가 없는 노선은 빠진다.
  final List<int> routeIds;
  final DateTime? serverTime;

  factory ShuttleDelayReportResult.fromJson(Map<String, dynamic> json) {
    List<int> ints(Object? raw) => raw is List
        ? raw.map(_asInt).whereType<int>().toList(growable: false)
        : const [];
    return ShuttleDelayReportResult(
      clientReportId: json['client_report_id']?.toString() ?? '',
      reportIds: ints(json['report_ids']),
      routeIds: ints(json['route_ids']),
      serverTime: _asDateTime(json['server_time']),
    );
  }
}

/// 이 기기에서 보낸 제보 기록. "제보함 08:50", 취소, 탑승 중 다음 정류장에 쓴다.
class MyShuttleDelayReport {
  const MyShuttleDelayReport({
    required this.routeId,
    required this.stationId,
    required this.stopOrder,
    required this.type,
    required this.mode,
    required this.reportedAt,
    this.scheduleId,
    this.clientReportId,
    this.waitedMinutes,
    this.full = false,
  });

  /// 같은 버튼으로 여러 노선에 보낸 제보는 이 ID 하나로 묶인다.
  final String? clientReportId;
  final int? waitedMinutes;
  final bool full;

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
    'clientReportId': clientReportId,
    'waitedMinutes': waitedMinutes,
    'full': full,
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
      clientReportId: json['clientReportId']?.toString(),
      waitedMinutes: _asInt(json['waitedMinutes']),
      full: json['full'] == true,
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
