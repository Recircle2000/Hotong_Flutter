import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/features/settings/viewmodel/settings_viewmodel.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/repository/weather_repository.dart';
import 'package:hsro/features/weather/view/weather_view.dart';
import 'package:hsro/features/weather/widgets/weather_icon.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRepository extends WeatherRepository {
  _FakeRepository(this.handler);

  Future<WeatherForecast?> Function(String campus) handler;

  @override
  Future<WeatherForecast?> fetchForecast(String campus) => handler(campus);
}

void main() {
  final now = DateTime.parse('2026-12-19T22:10:00+09:00');
  final forecast = WeatherForecast(
    available: true,
    isStale: true,
    observedAt: DateTime.parse('2026-12-19T22:00:00+09:00'),
    shortTermIssuedAt: DateTime.parse('2026-12-19T20:00:00+09:00'),
    current: const WeatherNow(
      temperature: -3,
      condition: WeatherCondition.snow,
      humidity: 80,
      windSpeed: 2,
    ),
    hourly: [
      for (var hour = 0; hour < 4; hour++)
        WeatherHour(
          time: DateTime.parse(
            '2026-12-19T22:00:00+09:00',
          ).add(Duration(hours: hour)),
          temperature: hour,
          condition: WeatherCondition.snow,
          precipitationProbability: 60,
          amountText: hour == 0 ? '1cm 미만' : null,
        ),
    ],
    daily: [
      WeatherDay(date: DateTime(2026, 12, 19), minTemperature: -5),
      for (var day = 20; day < 26; day++)
        WeatherDay(
          date: DateTime(2026, 12, day),
          minTemperature: -12,
          maxTemperature: -10,
          amCondition: WeatherCondition.clear,
          pmCondition: WeatherCondition.sleet,
          amProbability: 10,
          pmProbability: 100,
        ),
    ],
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Get.put(SettingsViewModel());
  });
  tearDown(Get.reset);

  Future<void> pump(
    WidgetTester tester,
    _FakeRepository repository, {
    double textScale = 1,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      GetMaterialApp(
        theme: ThemeData(brightness: brightness),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            disableAnimations: true,
          ),
          child: child!,
        ),
        home: WeatherView(repository: repository, now: () => now),
      ),
    );
    await tester.pump();
  }

  testWidgets('현재·시간별·요일별 예보와 출처를 보여준다', (tester) async {
    await pump(tester, _FakeRepository((_) async => forecast));
    expect(find.text('최저 -5° · 최고 -'), findsOneWidget);
    expect(find.text('습도 80% · 바람 2.0m/s'), findsOneWidget);
    expect(find.text('내일'), findsOneWidget);
    expect(find.text('0시'), findsOneWidget);
    expect(find.text('1cm 미만'), findsOneWidget);
    expect(find.text('일'), findsOneWidget);
    expect(find.text('업데이트가 늦어지고 있어요'), findsOneWidget);
    expect(find.text('기상청 · 22:00 관측 · 20:00 예보 발표'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('큰 글자와 다크 모드에서도 넘치지 않는다', (tester) async {
    await pump(
      tester,
      _FakeRepository((_) async => forecast),
      textScale: 2,
      brightness: Brightness.dark,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('관측이 없으면 현재 날씨만 숨긴다', (tester) async {
    await pump(
      tester,
      _FakeRepository(
        (_) async => WeatherForecast(available: true, daily: forecast.daily),
      ),
    );
    expect(find.textContaining('습도'), findsNothing);
    expect(find.text('시간별 예보'), findsNothing);
    expect(find.text('요일별 예보'), findsOneWidget);
  });

  testWidgets('로딩, 실패, 다시 시도, 이용 불가를 구분한다', (tester) async {
    final pending = Completer<WeatherForecast?>();
    final repository = _FakeRepository((_) => pending.future);
    await pump(tester, repository);
    expect(find.bySemanticsLabel('날씨를 불러오는 중'), findsOneWidget);

    pending.complete(null);
    await tester.pump();
    await tester.pump();
    expect(find.text('날씨를 불러오지 못했어요'), findsOneWidget);

    repository.handler = (_) async => const WeatherForecast(available: false);
    await tester.tap(find.text('다시 시도'));
    await tester.pump();
    await tester.pump();
    expect(find.text('지금은 날씨를 볼 수 없어요'), findsOneWidget);
  });

  test('밤에는 달 아이콘을 쓰고 모든 상태에 아이콘이 있다', () {
    expect(
      WeatherIcon.iconOf(WeatherCondition.clear, isDay: false),
      PhosphorIconsRegular.moon,
    );
    expect(
      WeatherIcon.iconOf(WeatherCondition.snow),
      PhosphorIconsRegular.snowflake,
    );
  });
}
