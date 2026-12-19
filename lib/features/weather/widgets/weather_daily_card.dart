import 'package:flutter/material.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/widgets/weather_hourly_card.dart';
import 'package:hsro/features/weather/widgets/weather_icon.dart';

/// 요일별 예보. 오전과 오후를 나눠 보여준다.
class WeatherDailyCard extends StatelessWidget {
  const WeatherDailyCard({super.key, required this.days, required this.now});

  final List<WeatherDay> days;
  final DateTime now;

  static const _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

  @override
  Widget build(BuildContext context) {
    final small = TextStyle(
      fontSize: 12,
      color: UpcomingDepartureColors.secondary(context),
      fontFeatures: tabularFigures,
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      decoration: BoxDecoration(
        color: UpcomingDepartureColors.card(context),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          _row(
            day: const SizedBox.shrink(),
            am: Text('오전', style: small),
            pm: Text('오후', style: small),
            temperature: Text('최저 / 최고', style: small),
          ),
          for (final day in days) ...[
            Divider(
              height: 1,
              thickness: 1,
              color: UpcomingDepartureColors.hairline(context),
            ),
            _dayRow(context, day, small),
          ],
        ],
      ),
    );
  }

  Widget _dayRow(BuildContext context, WeatherDay day, TextStyle small) {
    final today = toKst(now);
    final isToday =
        day.date.year == today.year &&
        day.date.month == today.month &&
        day.date.day == today.day;
    final strong = TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      color: UpcomingDepartureColors.title(context),
      fontFeatures: tabularFigures,
    );
    return _row(
      day: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(isToday ? '오늘' : _weekdays[day.date.weekday - 1], style: strong),
          Text('${day.date.month}/${day.date.day}', style: small),
        ],
      ),
      am: _half(day.amCondition, day.amProbability, small),
      pm: _half(day.pmCondition, day.pmProbability, small),
      temperature: Text.rich(
        TextSpan(
          text: '${temperatureText(day.minTemperature)} / ',
          style: strong.copyWith(
            fontWeight: FontWeight.w400,
            color: UpcomingDepartureColors.secondary(context),
          ),
          children: [
            TextSpan(text: temperatureText(day.maxTemperature), style: strong),
          ],
        ),
      ),
    );
  }

  Widget _half(WeatherCondition condition, int? probability, TextStyle small) {
    if (condition == WeatherCondition.unknown) return Text('-', style: small);
    return Column(
      children: [
        WeatherIcon(condition: condition),
        const SizedBox(height: 2),
        Text(percentText(probability), style: small),
      ],
    );
  }

  Widget _row({
    required Widget day,
    required Widget am,
    required Widget pm,
    required Widget temperature,
  }) {
    // 글자를 크게 키워도 칸을 넘지 않게 줄인다.
    Widget cell(int flex, Alignment alignment, Widget child) => Expanded(
      flex: flex,
      child: Align(
        alignment: alignment,
        child: FittedBox(fit: BoxFit.scaleDown, child: child),
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          cell(3, Alignment.centerLeft, day),
          cell(3, Alignment.center, am),
          cell(3, Alignment.center, pm),
          cell(5, Alignment.centerRight, temperature),
        ],
      ),
    );
  }
}
