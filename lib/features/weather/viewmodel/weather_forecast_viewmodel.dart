import 'package:get/get.dart';
import 'package:hsro/features/settings/viewmodel/settings_viewmodel.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/repository/weather_repository.dart';

/// 날씨 상세 화면. 들어올 때와 캠퍼스를 바꿀 때 예보를 받는다.
class WeatherForecastViewModel extends GetxController {
  WeatherForecastViewModel({
    required this.settings,
    WeatherRepository? repository,
  }) : _repository = repository ?? WeatherRepository();

  final SettingsViewModel settings;
  final WeatherRepository _repository;

  final forecast = Rxn<WeatherForecast>();
  final hasError = false.obs;

  final Map<String, WeatherForecast> _cache = {};
  late final Worker _campusWorker;

  @override
  void onInit() {
    super.onInit();
    _campusWorker = ever(settings.selectedCampus, (_) => load());
    load();
  }

  /// 새로 받았으면 true. 실패해도 이미 받은 예보가 있으면 그대로 보여준다.
  Future<bool> load() async {
    final campus = settings.selectedCampus.value;
    forecast.value = _cache[campus];
    hasError.value = false;

    final result = await _repository.fetchForecast(campus);
    if (isClosed) return true;
    if (result != null) _cache[campus] = result;
    // 기다리는 동안 캠퍼스를 바꿨으면 화면은 건드리지 않는다.
    if (campus != settings.selectedCampus.value) return true;
    forecast.value = _cache[campus];
    hasError.value = forecast.value == null;
    return result != null;
  }

  @override
  void onClose() {
    _campusWorker.dispose();
    _repository.close();
    super.onClose();
  }
}
