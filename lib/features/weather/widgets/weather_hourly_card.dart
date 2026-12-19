import 'package:flutter/material.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/widgets/weather_icon.dart';

/// 시간별 예보. 옆으로 밀어 48시간까지 본다.
class WeatherHourlyCard extends StatelessWidget {
  const WeatherHourlyCard({super.key, required this.hours, required this.now});

  final List<WeatherHour> hours;
  final DateTime now;

  // 목록의 첫 칸과 자정에만 날짜를 알린다.
  String _dayLabel(int index) {
    final time = toKst(hours[index].time);
    if (index > 0 && toKst(hours[index - 1].time).day == time.day) return '';
    final today = toKst(now);
    final days = DateTime.utc(
      time.year,
      time.month,
      time.day,
    ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
    return switch (days) {
      0 => '오늘',
      1 => '내일',
      2 => '모레',
      _ => '${time.month}/${time.day}',
    };
  }

  @override
  Widget build(BuildContext context) {
    final small = TextStyle(
      fontSize: 12,
      color: UpcomingDepartureColors.secondary(context),
      fontFeatures: tabularFigures,
    );
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: UpcomingDepartureColors.card(context),
        borderRadius: BorderRadius.circular(16),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (index, hour) in hours.indexed)
              ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 56),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Column(
                    children: [
                      Text(
                        _dayLabel(index),
                        // 빈 칸도 글자가 있는 칸과 높이가 같아야 아래 줄이 맞는다.
                        strutStyle: const StrutStyle(
                          fontSize: 12,
                          height: 1.3,
                          forceStrutHeight: true,
                        ),
                        style: small.copyWith(
                          fontWeight: FontWeight.w600,
                          color: UpcomingDepartureColors.title(context),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text('${toKst(hour.time).hour}시', style: small),
                      const SizedBox(height: 8),
                      WeatherIcon(
                        condition: hour.condition,
                        isDay: hour.isDay,
                        size: 24,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        temperatureText(hour.temperature),
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: UpcomingDepartureColors.title(context),
                          fontFeatures: tabularFigures,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        percentText(hour.precipitationProbability),
                        style: small,
                      ),
                      if (hour.amountText != null) ...[
                        const SizedBox(height: 4),
                        Text(hour.amountText!, style: small),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String temperatureText(int? value) => value == null ? '-' : '$value°';

String percentText(int? value) => value == null ? '-' : '$value%';
