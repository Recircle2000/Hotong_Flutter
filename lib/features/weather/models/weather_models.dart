/// 캠퍼스 날씨 API(`/weather/current`, `/weather/forecast`) 응답 모델.
/// 서버가 모르는 값을 null로 주므로 숫자와 시각은 모두 null을 허용한다.
library;

enum WeatherCondition {
  clear('맑음'),
  partlyCloudy('구름 많음'),
  cloudy('흐림'),
  rain('비'),
  sleet('비 또는 눈'),
  snow('눈'),
  shower('소나기'),
  unknown('날씨 정보 없음');

  const WeatherCondition(this.label);

  final String label;

  static WeatherCondition parse(Object? value) => switch (value) {
    'clear' => clear,
    'partly_cloudy' => partlyCloudy,
    'cloudy' => cloudy,
    'rain' => rain,
    'sleet' => sleet,
    'snow' => snow,
    'shower' => shower,
    _ => unknown,
  };
}

/// 기기 시간대와 상관없이 한국 시각의 연·월·일·시를 읽을 수 있게 옮긴다.
/// 표시와 날짜 비교에만 쓰고, 시간 차이 계산에는 원래 값을 쓴다.
DateTime toKst(DateTime value) => value.toUtc().add(const Duration(hours: 9));

int? _int(Object? value) => value is num ? value.round() : null;
double? _double(Object? value) => value is num ? value.toDouble() : null;
String? _text(Object? value) {
  if (value is! String) return null;
  final text = value.trim();
  return text.isEmpty ? null : text;
}

DateTime? _time(Object? value) =>
    value is String ? DateTime.tryParse(value) : null;

Iterable<Map<String, dynamic>> _maps(Object? value) =>
    value is List ? value.whereType<Map<String, dynamic>>() : const [];

/// 홈 한 줄용 현재 날씨
class CurrentWeather {
  const CurrentWeather({
    required this.available,
    this.observedAt,
    this.temperature,
    this.condition = WeatherCondition.unknown,
    this.isDay = true,
    this.precipitation,
    this.message,
  });

  final bool available;
  final DateTime? observedAt;
  final int? temperature;
  final WeatherCondition condition;
  final bool isDay;

  /// 지금 내리거나 오늘 안에 시작할 강수. 없으면 null
  final WeatherCondition? precipitation;
  final String? message;

  /// 서버가 실황을 버리는 기준과 같다.
  static const maxAge = Duration(hours: 3);

  /// 문구가 강수를 알리면 아이콘도 강수로 맞춘다.
  WeatherCondition get displayCondition => precipitation ?? condition;

  String get displayMessage => message ?? condition.label;

  bool canShowAt(DateTime now) {
    final observed = observedAt;
    return available &&
        temperature != null &&
        observed != null &&
        now.difference(observed) <= maxAge;
  }

  factory CurrentWeather.fromJson(Map<String, dynamic> json) {
    final precipitation = json['precipitation'];
    final type = precipitation is Map<String, dynamic>
        ? WeatherCondition.parse(precipitation['type'])
        : WeatherCondition.unknown;
    return CurrentWeather(
      available: json['available'] == true,
      observedAt: _time(json['observed_at']),
      temperature: _int(json['temperature']),
      condition: WeatherCondition.parse(json['condition']),
      isDay: json['is_day'] != false,
      precipitation: type == WeatherCondition.unknown ? null : type,
      message: _text(json['message']),
    );
  }
}

/// 상세 화면의 현재 날씨
class WeatherNow {
  const WeatherNow({
    this.temperature,
    this.condition = WeatherCondition.unknown,
    this.isDay = true,
    this.humidity,
    this.windSpeed,
  });

  final int? temperature;
  final WeatherCondition condition;
  final bool isDay;
  final int? humidity;
  final double? windSpeed;

  factory WeatherNow.fromJson(Map<String, dynamic> json) => WeatherNow(
    temperature: _int(json['temperature']),
    condition: WeatherCondition.parse(json['condition']),
    isDay: json['is_day'] != false,
    humidity: _int(json['humidity']),
    windSpeed: _double(json['wind_speed']),
  );
}

class WeatherHour {
  const WeatherHour({
    required this.time,
    this.temperature,
    this.condition = WeatherCondition.unknown,
    this.isDay = true,
    this.precipitationProbability,
    this.rainText,
    this.snowText,
  });

  final DateTime time;
  final int? temperature;
  final WeatherCondition condition;
  final bool isDay;
  final int? precipitationProbability;

  /// 강수량과 적설량을 화면에 그대로 쓸 문자열. 없거나 모르면 null
  final String? rainText;
  final String? snowText;

  /// 시간별 예보에 보여줄 강수량. 눈만 오면 눈을 녹인 값이라 보여주지 않는다.
  String? get visibleRainText =>
      condition == WeatherCondition.snow ? null : rainText;

  static WeatherHour? tryParse(Map<String, dynamic> json) {
    final time = _time(json['time']);
    if (time == null) return null;
    return WeatherHour(
      time: time,
      temperature: _int(json['temperature']),
      condition: WeatherCondition.parse(json['condition']),
      isDay: json['is_day'] != false,
      precipitationProbability: _int(json['precipitation_probability']),
      rainText: _text(json['precipitation_amount_text']),
      snowText: _text(json['snow_amount_text']),
    );
  }
}

class WeatherDay {
  const WeatherDay({
    required this.date,
    this.minTemperature,
    this.maxTemperature,
    this.amCondition = WeatherCondition.unknown,
    this.pmCondition = WeatherCondition.unknown,
    this.amProbability,
    this.pmProbability,
  });

  /// 한국 날짜. 시각은 의미가 없다.
  final DateTime date;
  final int? minTemperature;
  final int? maxTemperature;
  final WeatherCondition amCondition;
  final WeatherCondition pmCondition;
  final int? amProbability;
  final int? pmProbability;

  static WeatherDay? tryParse(Map<String, dynamic> json) {
    final date = _time(json['date']);
    if (date == null) return null;
    return WeatherDay(
      date: date,
      minTemperature: _int(json['min_temperature']),
      maxTemperature: _int(json['max_temperature']),
      amCondition: WeatherCondition.parse(json['am_condition']),
      pmCondition: WeatherCondition.parse(json['pm_condition']),
      amProbability: _int(json['am_precipitation_probability']),
      pmProbability: _int(json['pm_precipitation_probability']),
    );
  }
}

class WeatherForecast {
  const WeatherForecast({
    required this.available,
    this.isStale = false,
    this.source = '기상청',
    this.observedAt,
    this.shortTermIssuedAt,
    this.current,
    this.hourly = const [],
    this.daily = const [],
  });

  final bool available;
  final bool isStale;
  final String source;
  final DateTime? observedAt;
  final DateTime? shortTermIssuedAt;
  final WeatherNow? current;
  final List<WeatherHour> hourly;
  final List<WeatherDay> daily;

  factory WeatherForecast.fromJson(Map<String, dynamic> json) {
    final current = json['current'];
    return WeatherForecast(
      available: json['available'] == true,
      isStale: json['is_stale'] == true,
      source: _text(json['source']) ?? '기상청',
      observedAt: _time(json['observed_at']),
      shortTermIssuedAt: _time(json['short_term_issued_at']),
      current: current is Map<String, dynamic>
          ? WeatherNow.fromJson(current)
          : null,
      hourly: _maps(
        json['hourly'],
      ).map(WeatherHour.tryParse).whereType<WeatherHour>().toList(),
      daily: _maps(
        json['daily'],
      ).map(WeatherDay.tryParse).whereType<WeatherDay>().toList(),
    );
  }
}
