import 'dart:async';
import 'dart:convert';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:hsro/core/repository/app_config_repository.dart';
import 'package:hsro/core/services/anonymous_device_id.dart';
import 'package:hsro/core/services/preferences_service.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_delay_repository.dart';
import 'package:intl/intl.dart';

/// Analytics 이벤트 기록. 정류장·노선·회차·시각·위치는 파라미터에 넣지 않는다.
typedef ShuttleDelayAnalytics =
    void Function(String name, Map<String, Object> parameters);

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

  /// 오늘 이 기기에서 보낸 제보
  final myReports = <MyShuttleDelayReport>[].obs;

  /// 서버 시각 − 기기 시각
  Duration serverOffset = Duration.zero;

  int _pollingRefs = 0;
  Timer? _pollTimer;
  bool _foreground = true;
  Future<void>? _refreshInFlight;
  String? _loadedReportsDate;

  /// 기기 시계 오차를 보정한 지금 시각
  DateTime now() => _clock().add(serverOffset);

  String get today => DateFormat('yyyy-MM-dd').format(now());

  bool isToday(String? date) => date == null || date == today;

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
    if (!value) delays.clear();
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
  /// 실패하면 [ShuttleDelayReportException]을 던진다.
  Future<({int? matchedScheduleId, bool ambiguous})> submit({
    required int routeId,
    required int stationId,
    required int stopOrder,
    required ShuttleDelayReportType type,
    required ShuttleDelayReportMode mode,
    int? hintScheduleId,
  }) async {
    String resultCode = 'OK';
    try {
      final result = await _repository.submitReport(
        deviceId: await _deviceId(),
        routeId: routeId,
        stationId: stationId,
        stopOrderHint: stopOrder,
        hintScheduleId: hintScheduleId,
        type: type,
        mode: mode,
      );
      _applyServerTime(result.serverTime);
      final item = result.item;
      if (item != null) delays[item.scheduleId] = item;
      await _recordMyReport(
        MyShuttleDelayReport(
          routeId: routeId,
          stationId: stationId,
          stopOrder: stopOrder,
          scheduleId: result.matchedScheduleId ?? hintScheduleId,
          type: type,
          mode: mode,
          reportedAt: now(),
        ),
      );
      unawaited(refresh());
      return (
        matchedScheduleId: result.matchedScheduleId,
        ambiguous: result.ambiguous,
      );
    } on ShuttleDelayReportException catch (error) {
      resultCode = error.code;
      // 이미 낸 제보면 기록해 둬서 버튼을 잠근다.
      if (error.code == 'ALREADY_REPORTED') {
        await _recordMyReport(
          MyShuttleDelayReport(
            routeId: routeId,
            stationId: stationId,
            stopOrder: stopOrder,
            scheduleId: hintScheduleId,
            type: type,
            mode: mode,
            reportedAt: now(),
          ),
        );
      }
      rethrow;
    } catch (_) {
      resultCode = 'UNKNOWN';
      rethrow;
    } finally {
      logEvent('shuttle_delay_submit', {
        'type': type.code,
        'mode': mode.code,
        'result_code': resultCode,
      });
    }
  }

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

  Future<void> _recordMyReport(MyShuttleDelayReport report) async {
    await _loadMyReports();
    myReports.add(report);
    await _preferences.setString(
      '$_myReportsKeyPrefix$_loadedReportsDate',
      jsonEncode(myReports.map((item) => item.toJson()).toList()),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;
    if (foreground == _foreground) return;
    _foreground = foreground;
    if (foreground) {
      unawaited(refreshSwitch());
      if (_pollingRefs > 0) unawaited(refresh());
    }
    _schedulePolling();
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    _pollTimer?.cancel();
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
