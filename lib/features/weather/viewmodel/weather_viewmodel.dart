import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:hsro/features/settings/viewmodel/settings_viewmodel.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/repository/weather_repository.dart';

/// 홈 날씨 한 줄. 설정의 캠퍼스를 따라가고, 보여줄 값이 없으면 null로 둔다.
class WeatherViewModel extends GetxController with WidgetsBindingObserver {
  WeatherViewModel({
    required SettingsViewModel settings,
    WeatherRepository? repository,
    DateTime Function()? now,
  }) : _settings = settings,
       _repository = repository ?? WeatherRepository(),
       _now = now ?? DateTime.now;

  static const refreshInterval = Duration(minutes: 10);

  final SettingsViewModel _settings;
  final WeatherRepository _repository;
  final DateTime Function() _now;

  /// 지금 홈에 보여줄 날씨. null이면 줄을 숨긴다.
  final visible = Rxn<CurrentWeather>();

  // 캠퍼스별로 따로 보관해, 늦게 온 응답이 다른 캠퍼스를 덮지 않게 한다.
  final Map<String, ({CurrentWeather weather, DateTime fetchedAt})> _cache = {};
  final Map<String, Future<void>> _inFlight = {};
  late final Worker _campusWorker;
  Timer? _timer;

  @override
  void onInit() {
    super.onInit();
    WidgetsBinding.instance.addObserver(this);
    _campusWorker = ever(_settings.selectedCampus, (_) => refreshIfNeeded());
    _start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _start();
    } else if (state == AppLifecycleState.paused) {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _start() {
    _timer?.cancel();
    _timer = Timer.periodic(refreshInterval, (_) => refreshIfNeeded());
    unawaited(refreshIfNeeded());
  }

  /// 받아 둔 값을 먼저 보여주고, 10분이 지났을 때만 다시 받는다.
  Future<void> refreshIfNeeded() {
    final campus = _settings.selectedCampus.value;
    _publish();
    final cached = _cache[campus];
    if (cached != null &&
        _now().difference(cached.fetchedAt) < refreshInterval) {
      return Future.value();
    }
    return _inFlight[campus] ??= _fetch(campus).whenComplete(() {
      // remove가 돌려주는 Future를 반환하면 자기 자신을 기다리게 된다.
      _inFlight.remove(campus);
    });
  }

  Future<void> _fetch(String campus) async {
    final weather = await _repository.fetchCurrent(campus);
    if (isClosed) return;
    // 실패하면 마지막 값을 유지한다. 너무 오래된 값은 _publish에서 숨긴다.
    if (weather != null) {
      _cache[campus] = (weather: weather, fetchedAt: _now());
    }
    _publish();
  }

  void _publish() {
    final weather = _cache[_settings.selectedCampus.value]?.weather;
    visible.value = weather != null && weather.canShowAt(_now())
        ? weather
        : null;
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    _campusWorker.dispose();
    _timer?.cancel();
    _repository.close();
    super.onClose();
  }
}
