import 'package:flutter/material.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

/// 날씨 상태 아이콘. 화면에서 색은 여기에만 쓴다.
class WeatherIcon extends StatelessWidget {
  const WeatherIcon({
    super.key,
    required this.condition,
    this.isDay = true,
    this.size = 22,
  });

  final WeatherCondition condition;
  final bool isDay;
  final double size;

  static IconData iconOf(WeatherCondition condition, {bool isDay = true}) =>
      switch (condition) {
        WeatherCondition.clear =>
          isDay ? PhosphorIconsRegular.sun : PhosphorIconsRegular.moon,
        WeatherCondition.partlyCloudy =>
          isDay
              ? PhosphorIconsRegular.cloudSun
              : PhosphorIconsRegular.cloudMoon,
        WeatherCondition.cloudy => PhosphorIconsRegular.cloud,
        WeatherCondition.rain ||
        WeatherCondition.shower => PhosphorIconsRegular.cloudRain,
        WeatherCondition.sleet => PhosphorIconsRegular.cloudSnow,
        WeatherCondition.snow => PhosphorIconsRegular.snowflake,
        WeatherCondition.unknown => PhosphorIconsRegular.question,
      };

  static Color colorOf(
    BuildContext context,
    WeatherCondition condition, {
    bool isDay = true,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return switch (condition) {
      WeatherCondition.clear || WeatherCondition.partlyCloudy when isDay =>
        isDark ? const Color(0xFFF5B946) : const Color(0xFFD98A0B),
      WeatherCondition.clear || WeatherCondition.partlyCloudy =>
        isDark ? const Color(0xFFB3BCEB) : const Color(0xFF5B68B0),
      WeatherCondition.rain ||
      WeatherCondition.shower ||
      WeatherCondition.sleet ||
      WeatherCondition.snow =>
        isDark ? const Color(0xFF6BB5FF) : const Color(0xFF1A7FDB),
      WeatherCondition.cloudy ||
      WeatherCondition.unknown => UpcomingDepartureColors.muted(context),
    };
  }

  @override
  Widget build(BuildContext context) => Icon(
    iconOf(condition, isDay: isDay),
    size: size,
    color: colorOf(context, condition, isDay: isDay),
    semanticLabel: condition.label,
  );
}
