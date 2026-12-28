import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/widgets/ai_chat_surface.dart';
import 'package:hsro/features/ai/widgets/cards/ai_card_parts.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/weather/view/weather_view.dart';
import 'package:hsro/features/weather/widgets/animated_weather_icon.dart';
import 'package:hsro/features/weather/widgets/weather_hourly_card.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

class AiWeatherCardWidget extends StatelessWidget {
  const AiWeatherCardWidget({super.key, required this.card});

  final AiWeatherCard card;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);

    final hasRange = card.minTemp != null || card.maxTemp != null;
    final isRangeHeadline = card.temperature == null && hasRange;
    final headlineTemp = isRangeHeadline
        ? '${temperatureText(card.minTemp)} / ${temperatureText(card.maxTemp)}'
        : temperatureText(card.temperature);
    final meta = <String>[
      if (!isRangeHeadline && hasRange)
        '최저 ${temperatureText(card.minTemp)} · 최고 ${temperatureText(card.maxTemp)}',
      if (card.rainProbability != null) '강수확률 ${card.rainProbability}%',
      if (card.humidity != null) '습도 ${card.humidity}%',
    ];
    final description = card.message != null && card.message!.isNotEmpty
        ? card.message!
        : meta.join(' · ');

    return AiCardShell(
      onTap: () => Get.to(() => const WeatherView()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AiCardHeader(
            icon: PhosphorIconsRegular.thermometerSimple,
            color: secondaryColor,
            label: card.targetLabel != null && card.targetLabel!.isNotEmpty
                ? '${card.campus}캠퍼스 · ${card.targetLabel}'
                : '${card.campus}캠퍼스 날씨',
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.end,
                      spacing: 8,
                      children: [
                        Text(
                          headlineTemp,
                          style: TextStyle(
                            fontSize: 30,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                            color: titleColor,
                            fontFeatures: tabularFigures,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            card.condition.label,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: titleColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: secondaryColor,
                          fontFeatures: tabularFigures,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              AnimatedWeatherIcon(
                condition: card.condition,
                isDay: card.isDay,
                size: 48,
              ),
            ],
          ),
          if (card.hourlyItems.isNotEmpty) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                for (final item in card.hourlyItems.take(5))
                  Expanded(child: _WeatherHour(item: item)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _WeatherHour extends StatelessWidget {
  const _WeatherHour({required this.item});

  final AiWeatherHourlyItem item;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final mutedColor = UpcomingDepartureColors.muted(context);

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
      decoration: item.isTarget
          ? BoxDecoration(
              color: AiChatSurface.inset(context),
              borderRadius: BorderRadius.circular(12),
            )
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            item.time,
            style: TextStyle(
              fontSize: 12,
              fontWeight: item.isTarget ? FontWeight.w600 : FontWeight.w400,
              color: item.isTarget ? titleColor : mutedColor,
              fontFeatures: tabularFigures,
            ),
          ),
          const SizedBox(height: 6),
          AnimatedWeatherIcon(
            condition: item.condition,
            isDay: item.isDay,
            size: 20,
          ),
          const SizedBox(height: 6),
          Text(
            temperatureText(item.temperature),
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: titleColor,
              fontFeatures: tabularFigures,
            ),
          ),
          if (item.rainProbability != null) ...[
            const SizedBox(height: 2),
            Text(
              '${item.rainProbability}%',
              style: TextStyle(
                fontSize: 12,
                color: item.rainProbability! >= 40
                    ? aiBusColor(context)
                    : mutedColor,
                fontFeatures: tabularFigures,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
