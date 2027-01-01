import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/widgets/animated_weather_icon.dart';

void main() {
  Widget app(
    WeatherCondition condition, {
    bool still = false,
    bool day = true,
    double size = 24,
    bool interactive = false,
  }) => MaterialApp(
    home: MediaQuery(
      data: MediaQueryData(disableAnimations: still),
      child: Center(
        child: AnimatedWeatherIcon(
          condition: condition,
          isDay: day,
          size: size,
          interactive: interactive,
        ),
      ),
    ),
  );

  testWidgets('모든 날씨를 낮과 밤에 작은 크기와 큰 크기로 오류 없이 그리고 이름을 읽어준다', (
    tester,
  ) async {
    for (final size in [24.0, 60.0]) {
      for (final condition in WeatherCondition.values) {
        for (final day in [true, false]) {
          await tester.pumpWidget(app(condition, day: day, size: size));
          await tester.pump(const Duration(milliseconds: 700));
          expect(tester.takeException(), isNull);
          expect(find.bySemanticsLabel(condition.label), findsOneWidget);
        }
      }
    }
  });

  testWidgets('상세 크기에서 탭 인터랙션이 오류 없이 동작하고 동작 줄이기에서는 멈춘다', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(WeatherCondition.rain, size: 60, interactive: true),
    );
    await tester.tap(find.byType(AnimatedWeatherIcon));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      app(WeatherCondition.rain, size: 60, interactive: true, still: true),
    );
    await tester.pump();
    await tester.tap(find.byType(AnimatedWeatherIcon));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('동작 줄이기를 켜면 멈추고, 끄면 다시 움직인다', (tester) async {
    await tester.pumpWidget(app(WeatherCondition.clear));
    expect(tester.hasRunningAnimations, isTrue);

    await tester.pumpWidget(app(WeatherCondition.clear, still: true));
    await tester.pump();
    expect(tester.hasRunningAnimations, isFalse);

    await tester.pumpWidget(app(WeatherCondition.clear));
    await tester.pump();
    expect(tester.hasRunningAnimations, isTrue);
  });
}
