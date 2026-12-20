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
          condition: hour == 1 ? WeatherCondition.sleet : WeatherCondition.snow,
          precipitationProbability: 60,
          rainText: hour < 2 ? '2mm' : null,
          snowText: switch (hour) {
            0 => '1cm 미만',
            1 => '3cm',
            _ => null,
          },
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
    expect(find.text('최저 −5° · 최고 -'), findsOneWidget);
    expect(find.text('습도 80% · 바람 2.0m/s'), findsOneWidget);
    expect(find.text('내일'), findsOneWidget);
    // 자정 칸은 '0시' 대신 날짜를 적고, 고정된 날짜와 같은 줄에 놓인다.
    expect(find.text('0시'), findsNothing);
    expect(
      tester.getCenter(find.text('내일')).dy,
      closeTo(tester.getCenter(find.text('23시')).dy, 0.5),
    );
    // 비와 눈이 섞인 시간은 같은 칸의 강수량·적설량 줄에 나란히 보인다.
    double y(String text) => tester.getCenter(find.text(text)).dy;
    expect(find.text('1cm 미만'), findsOneWidget);
    expect(find.text('2mm'), findsOneWidget);
    expect(y('강수량'), closeTo(y('2mm'), 0.5));
    expect(y('적설량'), closeTo(y('3cm'), 0.5));
    expect(y('기온'), closeTo(y('0°'), 0.5));
    expect(
      tester.getCenter(find.text('2mm')).dx,
      closeTo(tester.getCenter(find.text('3cm')).dx, 0.5),
    );

    // 옆으로 밀어도 안내 칸은 그대로 있다.
    final labelX = tester.getTopLeft(find.text('강수확률')).dx;
    final hourX = tester.getTopLeft(find.text('1시')).dx;
    await tester.drag(find.text('1시'), const Offset(-40, 0));
    await tester.pump();
    expect(tester.getTopLeft(find.text('강수확률')).dx, labelX);
    expect(tester.getTopLeft(find.text('1시')).dx, lessThan(hourX));
    expect(find.text('일'), findsOneWidget);
    expect(find.text('업데이트가 늦어지고 있어요'), findsOneWidget);
    expect(find.text('기상청 · 22:00 업데이트'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('기상청 · 22:00 업데이트')).dy,
      lessThan(tester.getTopLeft(find.text('요일별 예보')).dy),
    );
    await tester.tap(find.text('기상청 · 22:00 업데이트'));
    await tester.pumpAndSettle();
    expect(find.text('날씨 정보 안내'), findsOneWidget);
    expect(find.text('22:00 관측'), findsOneWidget);
    expect(find.text('20:00 발표'), findsOneWidget);
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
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

  testWidgets('비나 눈 예보가 없으면 강수량과 적설량 줄을 뺀다', (tester) async {
    await pump(
      tester,
      _FakeRepository(
        (_) async => WeatherForecast(
          available: true,
          hourly: [
            WeatherHour(time: now, condition: WeatherCondition.clear),
          ],
        ),
      ),
    );
    expect(find.text('강수확률'), findsOneWidget);
    expect(find.text('강수량'), findsNothing);
    expect(find.text('적설량'), findsNothing);
  });

  testWidgets('안내 칸의 날짜는 보이는 첫 시간을 따라 바뀐다', (tester) async {
    await pump(
      tester,
      _FakeRepository(
        (_) async => WeatherForecast(
          available: true,
          hourly: [
            for (var hour = 0; hour < 48; hour++)
              WeatherHour(
                time: DateTime.parse(
                  '2026-12-19T22:00:00+09:00',
                ).add(Duration(hours: hour)),
              ),
          ],
        ),
      ),
    );
    final labelX = tester.getTopLeft(find.text('강수확률')).dx;
    // 자정 칸에도 같은 글자가 있으므로 안내 칸 위치에 있는 것만 본다.
    bool isPinned(String day) => find
        .text(day)
        .evaluate()
        .any((e) => (e.renderObject! as RenderBox)
                .localToGlobal(Offset.zero).dx == labelX);

    final scroll = tester
        .widget<SingleChildScrollView>(find.byType(SingleChildScrollView))
        .controller!;
    expect(isPinned('오늘'), isTrue);
    scroll.jumpTo(56 * 10);
    await tester.pump();
    expect(isPinned('내일'), isTrue);
    expect(isPinned('오늘'), isFalse);
    scroll.jumpTo(56 * 27);
    await tester.pump();
    expect(isPinned('모레'), isTrue);
    scroll.jumpTo(0);
    await tester.pump();
    expect(isPinned('오늘'), isTrue);
  });
}
