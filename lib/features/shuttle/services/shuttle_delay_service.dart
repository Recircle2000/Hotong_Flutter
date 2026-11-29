import 'dart:async';
import 'dart:convert';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:hsro/core/repository/app_config_repository.dart';
import 'package:hsro/core/services/anonymous_device_id.dart';
import 'package:hsro/core/services/preferences_service.dart';
import 'package:hsro/core/utils/uuid.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_delay_repository.dart';
import 'package:intl/intl.dart';

/// Analytics 이벤트 기록. 정류장·노선·회차·시각·위치는 파라미터에 넣지 않는다.
typedef ShuttleDelayAnalytics =
    void Function(String name, Map<String, Object> parameters);

/// "탑승 중" 표시. 탄 버스의 승차~하차 구간을 지나는 동안 정류장마다 한 번에 제보하게 한다.
///
/// 기기 안에만 두고 서버로 보내지 않는다. 앱을 완전히 종료하면 사라진다.
/// [scheduleId]는 정류장 목록과 하차 시각을 잡으려고 고른 가까운 회차일 뿐, 실제 탄 회차라는 뜻은 아니다.
class ShuttleRidingSession {
  const ShuttleRidingSession({
    required this.date,
    required this.routeId,
    required this.scheduleId,
    required this.stops,
    required this.boardingIndex,
    required this.alightingIndex,
    required this.startedAt,
    this.label,
    this.boardReportId,
    this.boardedAtOrigin = false,
  });

  final String date;
  final int routeId;
  final int scheduleId;
  final List<ScheduleStop> stops;
  final int boardingIndex;
  final int alightingIndex;
  final DateTime startedAt;

  /// "천캠→아캠" 같은 노선 이름
  final String? label;

  /// "탔어요"로 보낸 승차 정류장 도착 제보. 이걸 취소하면 탑승 중도 끝난다.
  final String? boardReportId;

  /// 기점에서 탔다. 출발은 아직 모르므로 승차 정류장부터 "출발했어요"로 받는다.
  final bool boardedAtOrigin;

  ScheduleStop get alightingStop => stops[alightingIndex];
}

/// [ShuttleDelayService.submit] 결과
typedef ShuttleSubmitResult = ({
  String clientReportId,
  List<int> routeIds,

  /// 연결이 안 돼 기기에 두고 다시 보내는 중이다.
  bool queued,
});

class _PendingReport {
  _PendingReport({
    required this.clientReportId,
    required this.routeIds,
    required this.stationId,
    required this.type,
    required this.mode,
    required this.pressedAt,
    this.waitedMinutes,
    this.full = false,
  });

  final String clientReportId;
  final List<int> routeIds;
  final int stationId;
  final ShuttleDelayReportType type;
  final ShuttleDelayReportMode mode;

  /// 기기 시계로 누른 시각
  final DateTime pressedAt;
  final int? waitedMinutes;
  final bool full;
}

/// 셔틀 지연 제보 상태. 시간표와 회차 상세가 함께 구독한다.
class ShuttleDelayService extends GetxService with WidgetsBindingObserver {
  ShuttleDelayService({
    ShuttleDelayRepository? repository,
    AppConfigRepository? appConfig,
    PreferencesService? preferences,
    Future<String> Function()? deviceId,
    ShuttleDelayAnalytics? analytics,
    DateTime Function()? clock,
  }) : _repository = repository ?? ShuttleDelayRepository(),
       _appConfig = appConfig ?? AppConfigRepository.shared,
       _preferences = preferences ?? PreferencesService(),
       _deviceId = deviceId ?? AnonymousDeviceId.shared.get,
       _analytics = analytics ?? _logFirebaseEvent,
       _clock = clock ?? DateTime.now;

  static const Duration pollInterval = Duration(seconds: 45);

  /// 연결이 안 되면 이 간격으로, 누른 뒤 [retryLimit]까지 다시 보낸다.
  static const Duration retryInterval = Duration(seconds: 15);
  static const Duration retryLimit = Duration(minutes: 10);

  /// 보낸 뒤 이 시간 안에는 취소할 수 있다(서버는 30초 더 봐준다).
  static const Duration undoWindow = Duration(minutes: 2);
  static const _enabledCacheKey = 'shuttle_delay_report_enabled';
  static const _myReportsKeyPrefix = 'shuttle_delay_my_reports_';

  final ShuttleDelayRepository _repository;
  final AppConfigRepository _appConfig;
  final PreferencesService _preferences;
  final Future<String> Function() _deviceId;
  final ShuttleDelayAnalytics _analytics;
  final DateTime Function() _clock;

  /// 서버 스위치. 꺼지면 [delays]를 비운다.
  final enabled = false.obs;

  /// 오늘 회차별 지연 상태 (schedule_id → 상태)
  final delays = <int, ShuttleRunDelay>{}.obs;

  /// 만차면 안 서고 직행하는 일이 잦은 정류장 (관리자 설정)
  final skipProneStops = <ShuttleSkipProneStop>[].obs;

  /// 오늘 정류장 실시간 ('노선:정류장' → 상태)
  final stopLive = <String, ShuttleStopLive>{}.obs;

  /// 오늘 이 기기에서 보낸 제보
  final myReports = <MyShuttleDelayReport>[].obs;

  /// 지금 타고 있다고 표시한 회차. 없으면 null.
  final ridingSession = Rxn<ShuttleRidingSession>();

  /// 서버 시각 − 기기 시각
  Duration serverOffset = Duration.zero;

  int _pollingRefs = 0;
  Timer? _pollTimer;
  bool _foreground = true;
  Future<void>? _refreshInFlight;
  String? _loadedReportsDate;
  final List<_PendingReport> _pending = [];
  Timer? _retryTimer;

  /// 기기 시계 오차를 보정한 지금 시각
  DateTime now() => _clock().add(serverOffset);

  String get today => DateFormat('yyyy-MM-dd').format(now());

  bool isToday(String? date) => date == null || date == today;

  /// 기기 시계. 누른 뒤 지난 시간을 잴 때 쓴다(서버 보정과 무관하다).
  DateTime deviceNow() => _clock();

  ShuttleStopLive? stopLiveFor(int routeId, int? stationId) =>
      stationId == null ? null : stopLive['$routeId:$stationId'];

  /// 지금 이 노선 정류장이 만차 직행이 잦은 시간대인지
  bool isSkipProne({required int routeId, required int? stationId}) {
    if (stationId == null) return false;
    final at = now();
    return skipProneStops.any(
      (item) => item.covers(routeId: routeId, stationId: stationId, at: at),
    );
  }

  Future<ShuttleDelayService> init() async {
    enabled.value = await _preferences.getBoolOrDefault(
      _enabledCacheKey,
      false,
    );
    WidgetsBinding.instance.addObserver(this);
    unawaited(refreshSwitch());
    unawaited(_loadMyReports());
    return this;
  }

  /// 앱 설정의 스위치만 다시 읽는다.
  Future<void> refreshSwitch() async {
    final value = (await _appConfig.fetch())?.shuttleDelayReportEnabled;
    if (value == null) return;
    await _setEnabled(value);
  }

  Future<void> _setEnabled(bool value) async {
    enabled.value = value;
    if (!value) {
      delays.clear();
      skipProneStops.clear();
      stopLive.clear();
    }
    await _preferences.setBool(_enabledCacheKey, value);
  }

  /// 화면이 보일 때 호출한다. 여러 화면이 불러도 타이머는 하나다.
  void startPolling() {
    _pollingRefs++;
    if (_pollingRefs == 1) {
      unawaited(refresh());
      _schedulePolling();
    }
  }

  void stopPolling() {
    if (_pollingRefs == 0) return;
    _pollingRefs--;
    if (_pollingRefs == 0) {
      _pollTimer?.cancel();
      _pollTimer = null;
    }
  }

  bool get isPolling => _pollTimer != null;

  void _schedulePolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
    if (_pollingRefs == 0 || !_foreground) return;
    _pollTimer = Timer.periodic(pollInterval, (_) => unawaited(refresh()));
  }

  /// 오늘 지연 상태를 다시 받는다. 동시에 불리면 하나로 합친다.
  Future<void> refresh() => _refreshInFlight ??= _refresh().whenComplete(
    () => _refreshInFlight = null,
  );

  Future<void> _refresh() async {
    try {
      final response = await _repository.fetchDelays(today);
      _applyServerTime(response.serverTime);
      if (response.enabled != enabled.value) {
        await _setEnabled(response.enabled);
      }
      if (!response.enabled) return;
      delays.assignAll({
        for (final item in response.items) item.scheduleId: item,
      });
      skipProneStops.assignAll(response.skipProneStops);
      stopLive.assignAll({for (final stop in response.stops) stop.key: stop});
    } catch (_) {
      // 오프라인이면 마지막 상태를 그대로 둔다.
    }
  }

  void _applyServerTime(DateTime? serverTime) {
    if (serverTime == null) return;
    serverOffset = serverTime.difference(_clock());
  }

  /// 제보를 보내고 바로 상태를 갱신한다.
  ///
  /// [pressedAt]은 버튼을 처음 누른 기기 시각([deviceNow])이다. 위치 확인으로 늦게 보내도
  /// 서버는 누른 시각을 관측 시각으로 쓴다. [stopOrders]는 노선별 정류장 순서로, 내 기록에만 쓴다.
  ///
  /// 연결이 안 되면 기기에 두고 다시 보내며 `queued: true`를 돌려준다.
  /// 서버가 거절하면 [ShuttleDelayReportException]을 던진다.
  Future<ShuttleSubmitResult> submit({
    required List<int> routeIds,
    required int stationId,
    required ShuttleDelayReportType type,
    required ShuttleDelayReportMode mode,
    Map<int, int> stopOrders = const {},
    int? waitedMinutes,
    bool full = false,
    DateTime? pressedAt,
    int? scheduleId,
    String source = 'unknown',
  }) async {
    final pending = _PendingReport(
      clientReportId: newTaxiUuid(),
      routeIds: List.unmodifiable(routeIds),
      stationId: stationId,
      type: type,
      mode: mode,
      pressedAt: pressedAt ?? _clock(),
      waitedMinutes: waitedMinutes,
      full: full,
    );
    String resultCode = 'OK';
    try {
      final result = await _send(pending);
      await _recordSent(
        pending,
        result.routeIds.isEmpty ? pending.routeIds : result.routeIds,
        stopOrders,
        scheduleId,
      );
      unawaited(refresh());
      return (
        clientReportId: pending.clientReportId,
        routeIds: result.routeIds,
        queued: false,
      );
    } on ShuttleDelayReportException catch (error) {
      resultCode = error.code;
      if (_isConnectionError(error)) {
        // 다시 보내는 동안에도 내 기록에 두어 탑승 중 다음 정류장이 넘어가게 한다.
        _pending.add(pending);
        _scheduleRetry();
        await _recordSent(pending, pending.routeIds, stopOrders, scheduleId);
        return (
          clientReportId: pending.clientReportId,
          routeIds: pending.routeIds,
          queued: true,
        );
      }
      // 이미 낸 제보면 기록해 둬서 버튼을 잠근다.
      if (error.code == 'ALREADY_REPORTED') {
        await _recordSent(pending, pending.routeIds, stopOrders, scheduleId);
      }
      rethrow;
    } catch (_) {
      resultCode = 'UNKNOWN';
      rethrow;
    } finally {
      logEvent('shuttle_delay_submit', {
        'type': type.code,
        'mode': mode.code,
        'source': source,
        'result_code': resultCode,
      });
    }
  }

  Future<ShuttleDelayReportResult> _send(_PendingReport report) async {
    final result = await _repository.submitReport(
      deviceId: await _deviceId(),
      routeIds: report.routeIds,
      stationId: report.stationId,
      type: report.type,
      mode: report.mode,
      clientReportId: report.clientReportId,
      waitedMinutes: report.waitedMinutes,
      full: report.full,
      elapsed: _clock().difference(report.pressedAt),
    );
    _applyServerTime(result.serverTime);
    return result;
  }

  static bool _isConnectionError(ShuttleDelayReportException error) =>
      error.code == 'NETWORK' || error.code == 'TIMEOUT';

  void _scheduleRetry() {
    if (_retryTimer != null || _pending.isEmpty) return;
    _retryTimer = Timer(retryInterval, () {
      _retryTimer = null;
      unawaited(_retryPending());
    });
  }

  Future<void> _retryPending() async {
    for (final report in List.of(_pending)) {
      if (!_foreground) break;
      if (_clock().difference(report.pressedAt) > retryLimit) {
        await _dropPending(report);
        continue;
      }
      try {
        await _send(report);
        _pending.remove(report);
        unawaited(refresh());
      } on ShuttleDelayReportException catch (error) {
        if (_isConnectionError(error)) break;
        // 서버가 거절했으면(시간 창 밖 등) 더 보내지 않는다.
        await _dropPending(report);
      } catch (_) {
        await _dropPending(report);
      }
    }
    _scheduleRetry();
  }

  Future<void> _dropPending(_PendingReport report) async {
    _pending.remove(report);
    await _removeMyReports(report.clientReportId);
  }

  /// 아직 서버에 닿지 못한 제보인지
  bool isPending(String clientReportId) =>
      _pending.any((item) => item.clientReportId == clientReportId);

  /// 방금 보낸 제보를 취소한다. "탔어요"를 취소하면 탑승 중도 끝낸다.
  ///
  /// 서버가 거절하면 [ShuttleDelayReportException]을 던진다.
  Future<void> withdraw(String clientReportId) async {
    final mine = myReports.firstWhereOrNull(
      (item) => item.clientReportId == clientReportId,
    );
    String resultCode = 'OK';
    try {
      final queued = _pending.indexWhere(
        (item) => item.clientReportId == clientReportId,
      );
      if (queued >= 0) {
        _pending.removeAt(queued);
      } else {
        await _repository.withdrawReport(
          deviceId: await _deviceId(),
          clientReportId: clientReportId,
        );
      }
      await _removeMyReports(clientReportId);
      if (ridingSession.value?.boardReportId == clientReportId) endRiding();
      unawaited(refresh());
    } on ShuttleDelayReportException catch (error) {
      resultCode = error.code;
      rethrow;
    } finally {
      logEvent('shuttle_delay_undo', {
        'type': mine?.type.code ?? 'UNKNOWN',
        'result_code': resultCode,
      });
    }
  }

  /// 아직 취소할 수 있는 내 마지막 제보. [where]로 좁힌다.
  MyShuttleDelayReport? undoableReport({
    bool Function(MyShuttleDelayReport report)? where,
  }) {
    final at = now();
    MyShuttleDelayReport? latest;
    for (final report in myReports) {
      if (report.clientReportId == null) continue;
      if (at.difference(report.reportedAt) >= undoWindow) continue;
      if (where != null && !where(report)) continue;
      if (latest == null || report.reportedAt.isAfter(latest.reportedAt)) {
        latest = report;
      }
    }
    return latest;
  }

  Future<void> _recordSent(
    _PendingReport report,
    List<int> routeIds,
    Map<int, int> stopOrders,
    int? scheduleId,
  ) async {
    // 누른 시각(서버 보정)으로 기록한다.
    final reportedAt = now().subtract(_clock().difference(report.pressedAt));
    await _recordMyReports([
      for (final routeId in routeIds)
        MyShuttleDelayReport(
          routeId: routeId,
          stationId: report.stationId,
          stopOrder: stopOrders[routeId] ?? 0,
          scheduleId: scheduleId,
          type: report.type,
          mode: report.mode,
          reportedAt: reportedAt,
          clientReportId: report.clientReportId,
          waitedMinutes: report.waitedMinutes,
          full: report.full,
        ),
    ]);
  }

  /// 이 회차를 타고 있다고 표시한다. 같은 회차면 하차 위치만 넓힌다.
  ///
  /// 인덱스가 정류장 목록과 맞지 않으면 무시한다.
  void startRiding({
    required int routeId,
    required int scheduleId,
    required List<ScheduleStop> stops,
    required int boardingIndex,
    int? alightingIndex,
    String? label,
    String? boardReportId,
    bool boardedAtOrigin = false,
  }) {
    final alighting = alightingIndex ?? stops.length - 1;
    if (stops.isEmpty ||
        boardingIndex < 0 ||
        alighting >= stops.length ||
        alighting < boardingIndex) {
      return;
    }
    final current = ridingSession.value;
    if (current != null &&
        current.scheduleId == scheduleId &&
        current.date == today) {
      if (alighting > current.alightingIndex) {
        ridingSession.value = ShuttleRidingSession(
          date: current.date,
          routeId: current.routeId,
          scheduleId: current.scheduleId,
          stops: current.stops,
          boardingIndex: current.boardingIndex,
          alightingIndex: alighting,
          startedAt: current.startedAt,
          label: current.label ?? label,
          boardReportId: current.boardReportId,
          boardedAtOrigin: current.boardedAtOrigin,
        );
      }
      return;
    }
    ridingSession.value = ShuttleRidingSession(
      date: today,
      routeId: routeId,
      scheduleId: scheduleId,
      stops: List.unmodifiable(stops),
      boardingIndex: boardingIndex,
      alightingIndex: alighting,
      // 승차 정류장에서 방금 낸 도착 제보도 이어 보도록 조금 앞당긴다.
      startedAt: now().subtract(const Duration(minutes: 2)),
      label: label,
      boardReportId: boardReportId,
      boardedAtOrigin: boardedAtOrigin,
    );
    logEvent('shuttle_delay_riding_start');
  }

  void endRiding() {
    if (ridingSession.value == null) return;
    ridingSession.value = null;
  }

  bool isRiding(int scheduleId) =>
      ridingSession.value?.scheduleId == scheduleId &&
      ridingSession.value?.date == today;

  void logEvent(String name, [Map<String, Object> parameters = const {}]) {
    try {
      _analytics(name, parameters);
    } catch (_) {}
  }

  Future<void> _loadMyReports() async {
    final date = today;
    if (_loadedReportsDate == date) return;
    final raw = await _preferences.getString('$_myReportsKeyPrefix$date');
    final parsed = <MyShuttleDelayReport>[];
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            final report = MyShuttleDelayReport.tryParse(item);
            if (report != null) parsed.add(report);
          }
        }
      } catch (_) {}
    }
    _loadedReportsDate = date;
    myReports.assignAll(parsed);
  }

  /// 날짜가 바뀌었으면 오늘 기록으로 다시 읽는다.
  Future<List<MyShuttleDelayReport>> loadMyReports() async {
    await _loadMyReports();
    return myReports.toList(growable: false);
  }

  Future<void> _recordMyReports(List<MyShuttleDelayReport> reports) async {
    await _loadMyReports();
    myReports.addAll(reports);
    await _saveMyReports();
  }

  Future<void> _removeMyReports(String clientReportId) async {
    await _loadMyReports();
    myReports.removeWhere((item) => item.clientReportId == clientReportId);
    await _saveMyReports();
  }

  Future<void> _saveMyReports() => _preferences.setString(
    '$_myReportsKeyPrefix$_loadedReportsDate',
    jsonEncode(myReports.map((item) => item.toJson()).toList()),
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground == _foreground) return;
    _foreground = foreground;
    if (foreground) {
      unawaited(refreshSwitch());
      if (_pollingRefs > 0) unawaited(refresh());
      if (_pending.isNotEmpty) unawaited(_retryPending());
    }
    _schedulePolling();
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
    _retryTimer?.cancel();
    _repository.close();
    super.onClose();
  }
}

void _logFirebaseEvent(String name, Map<String, Object> parameters) {
  unawaited(
    FirebaseAnalytics.instance
        .logEvent(name: name, parameters: parameters)
        .catchError((_) {}),
  );
}
