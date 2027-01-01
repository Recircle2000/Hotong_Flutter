import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hsro/features/settings/viewmodel/settings_viewmodel.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/repository/weather_repository.dart';
import 'package:hsro/features/weather/viewmodel/weather_forecast_viewmodel.dart';
import 'package:hsro/features/weather/viewmodel/weather_viewmodel.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

Map<String, dynamic> _current(int temperature) => {
  'available': true,
  'observed_at': '2026-12-19T10:00:00+09:00',
  'temperature': temperature,
  'condition': 'cloudy',
  'is_day': true,
  'message': '흐림',
};

WeatherRepository _repository(
  Future<http.Response> Function(http.Request) handler,
) => WeatherRepository(
  client: MockClient(handler),
  baseUrl: 'https://api.example.com/',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('모델', () {
    test('강수 예보가 있어도 아이콘은 현재 날씨 상태를 유지한다', () {
      final weather = CurrentWeather.fromJson({
        ..._current(6),
        'precipitation': {'is_now': false, 'type': 'rain'},
        'message': '15시부터 비 · 우산을 챙기세요',
      });
      expect(weather.precipitation, WeatherCondition.rain);
      expect(weather.displayCondition, WeatherCondition.cloudy);
      expect(weather.displayMessage, '15시부터 비 · 우산을 챙기세요');
    });

    test('모르는 값과 null을 견디고, 문구가 없으면 상태 이름을 쓴다', () {
      final weather = CurrentWeather.fromJson({
        ..._current(1),
        'condition': 'hail',
        'precipitation': {'type': null},
        'message': null,
      });
      expect(weather.condition, WeatherCondition.unknown);
      expect(weather.precipitation, isNull);
      expect(weather.displayMessage, WeatherCondition.unknown.label);

      final forecast = WeatherForecast.fromJson({
        'available': true,
        'current': null,
        'hourly': [
          {'time': null},
          {'time': '2026-12-19T15:00:00+09:00'},
        ],
        'daily': [
          {'date': '2026-12-25', 'source_type': null},
        ],
      });
      expect(forecast.current, isNull);
      expect(forecast.hourly.single.temperature, isNull);
      expect(forecast.daily.single.amCondition, WeatherCondition.unknown);
    });

    test('시각을 기기 시간대와 무관하게 한국 시각으로 바꾼다', () {
      final midnight = toKst(DateTime.parse('2026-12-20T00:00:00+09:00'));
      expect((midnight.day, midnight.hour), (20, 0));
      final before = toKst(DateTime.parse('2026-12-19T23:00:00+09:00'));
      expect((before.day, before.hour), (19, 23));
    });

    test('3시간이 지난 관측과 쓸 수 없는 응답은 숨긴다', () {
      final weather = CurrentWeather.fromJson(_current(3));
      expect(
        weather.canShowAt(DateTime.parse('2026-12-19T13:00:00+09:00')),
        isTrue,
      );
      expect(
        weather.canShowAt(DateTime.parse('2026-12-19T13:00:01+09:00')),
        isFalse,
      );
      expect(
        const CurrentWeather(available: false).canShowAt(DateTime.now()),
        isFalse,
      );
    });
  });

  group('저장소', () {
    test('캠퍼스 이름을 서버 코드로 바꿔 보낸다', () async {
      final urls = <String>[];
      final repository = _repository((request) async {
        urls.add(request.url.toString());
        return _json(_current(1));
      });
      await repository.fetchCurrent('아산');
      await repository.fetchForecast('천안');
      expect(urls, [
        'https://api.example.com/weather/current?campus=asan',
        'https://api.example.com/weather/forecast?campus=cheonan',
      ]);
    });

    test('오류 응답, 깨진 본문, 연결 실패는 null이다', () async {
      for (final handler in <Future<http.Response> Function(http.Request)>[
        (_) async => _json({}, 422),
        (_) async => _json({}, 500),
        (_) async => http.Response('<html>', 200),
        (_) async => throw http.ClientException('offline'),
      ]) {
        expect(await _repository(handler).fetchCurrent('아산'), isNull);
      }
    });

    testWidgets('5초 안에 답이 없으면 null이다', (tester) async {
      final result = _repository(
        (_) => Completer<http.Response>().future,
      ).fetchCurrent('아산');
      await tester.pump(const Duration(seconds: 6));
      expect(await result, isNull);
    });
  });

  group('홈 뷰모델', () {
    late DateTime now;
    late SettingsViewModel settings;
    setUp(() {
      now = DateTime.parse('2026-12-19T10:10:00+09:00');
      settings = SettingsViewModel();
    });

    WeatherViewModel start(
      Future<http.Response> Function(http.Request) handler,
    ) {
      final viewModel = WeatherViewModel(
        settings: settings,
        repository: _repository(handler),
        now: () => now,
      )..onInit();
      addTearDown(viewModel.onClose);
      return viewModel;
    }

    test('늦게 온 다른 캠퍼스 응답이 화면을 덮지 않는다', () async {
      final asan = Completer<http.Response>();
      final viewModel = start(
        (request) => request.url.query.contains('asan')
            ? asan.future
            : Future.value(_json(_current(7))),
      );
      settings.selectedCampus.value = '천안';
      await pumpEventQueue();
      expect(viewModel.visible.value?.temperature, 7);

      asan.complete(_json(_current(-1)));
      await pumpEventQueue();
      expect(viewModel.visible.value?.temperature, 7);

      // 되돌아오면 받아 둔 값을 바로 보여준다.
      settings.selectedCampus.value = '아산';
      await pumpEventQueue();
      expect(viewModel.visible.value?.temperature, -1);
    });

    test('10분 안에는 다시 받지 않고, 실패하면 3시간까지 유지한다', () async {
      var calls = 0;
      final viewModel = start((_) async {
        calls++;
        return calls == 1 ? _json(_current(3)) : _json({}, 500);
      });
      await pumpEventQueue();
      now = now.add(const Duration(minutes: 9));
      await viewModel.refreshIfNeeded();
      expect(calls, 1);

      now = now.add(const Duration(minutes: 1));
      await viewModel.refreshIfNeeded();
      expect(calls, 2);
      expect(viewModel.visible.value?.temperature, 3);

      now = now.add(const Duration(hours: 3));
      await viewModel.refreshIfNeeded();
      expect(viewModel.visible.value, isNull);
    });
  });

  test('상세 뷰모델: 실패해도 받은 예보를 지우지 않는다', () async {
    var fail = false;
    final viewModel = WeatherForecastViewModel(
      settings: SettingsViewModel(),
      repository: _repository(
        (_) async => fail ? _json({}, 500) : _json({'available': true}),
      ),
    )..onInit();
    addTearDown(viewModel.onClose);
    await pumpEventQueue();
    fail = true;
    expect(await viewModel.load(), isFalse);
    expect(viewModel.forecast.value, isNotNull);
    expect(viewModel.hasError.value, isFalse);

    viewModel.settings.selectedCampus.value = '천안';
    await pumpEventQueue();
    expect(viewModel.forecast.value, isNull);
    expect(viewModel.hasError.value, isTrue);
  });

  test('눈만 오는 시간에는 눈을 녹인 강수량을 보여주지 않는다', () {
    WeatherHour hour(String condition) => WeatherHour.tryParse({
      'time': '2026-12-19T22:00:00+09:00',
      'condition': condition,
      'precipitation_amount_text': '2mm',
      'snow_amount_text': '1cm',
    })!;

    expect(hour('snow').visibleRainText, isNull);
    expect(hour('snow').snowText, '1cm');
    expect(hour('sleet').visibleRainText, '2mm');
    expect(hour('sleet').snowText, '1cm');
  });
}
