import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:hsro/core/utils/env_config.dart';
import 'package:hsro/features/weather/models/weather_models.dart';

/// 캠퍼스 날씨 조회. 위치는 보내지 않고 사용자가 고른 캠퍼스만 보낸다.
class WeatherRepository {
  WeatherRepository({http.Client? client, String? baseUrl})
    : _client = client ?? http.Client(),
      _baseUrl = baseUrl;

  final http.Client _client;
  final String? _baseUrl;

  String get _root =>
      (_baseUrl ?? EnvConfig.baseUrl).replaceFirst(RegExp(r'/$'), '');

  /// [campus]는 설정에 저장된 이름(아산·천안)이다. 실패하면 null.
  Future<CurrentWeather?> fetchCurrent(String campus) async {
    final json = await _get('current', campus);
    return json == null ? null : CurrentWeather.fromJson(json);
  }

  /// [campus]는 설정에 저장된 이름(아산·천안)이다. 실패하면 null.
  Future<WeatherForecast?> fetchForecast(String campus) async {
    final json = await _get('forecast', campus);
    return json == null ? null : WeatherForecast.fromJson(json);
  }

  Future<Map<String, dynamic>?> _get(String path, String campus) async {
    final code = campus == '천안' ? 'cheonan' : 'asan';
    try {
      final response = await _client
          .get(Uri.parse('$_root/weather/$path?campus=$code'))
          .timeout(const Duration(seconds: 5));
      if (response.statusCode != 200) return null;
      final body = jsonDecode(utf8.decode(response.bodyBytes));
      return body is Map<String, dynamic> ? body : null;
    } catch (_) {
      return null;
    }
  }

  void close() => _client.close();
}
