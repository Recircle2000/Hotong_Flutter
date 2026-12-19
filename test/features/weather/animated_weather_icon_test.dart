import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/widgets/animated_weather_icon.dart';

void main() {
  Widget app(WeatherCondition condition, {bool still = false, bool day = true}) =>
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: Center(
            child: AnimatedWeatherIcon(condition: condition, isDay: day),
          ),
        ),
      );

  testWidgets('모든 날씨를 낮과 밤에 오류 없이 그리고 이름을 읽어준다', (tester) async {
    for (final condition in WeatherCondition.values) {
      for (final day in [true, false]) {
        await tester.pumpWidget(app(condition, day: day));
        await tester.pump(const Duration(milliseconds: 700));
        expect(tester.takeException(), isNull);
        expect(find.bySemanticsLabel(condition.label), findsOneWidget);
      }
    }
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
