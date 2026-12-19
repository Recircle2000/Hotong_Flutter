import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/view/weather_view.dart';
import 'package:hsro/features/weather/viewmodel/weather_viewmodel.dart';
import 'package:hsro/features/weather/widgets/animated_weather_icon.dart';
import 'package:hsro/shared/widgets/scale_button.dart';

/// 홈 앱바 아래 날씨 한 줄. 보여줄 값이 없으면 자리도 차지하지 않는다.
class HomeWeatherRow extends StatelessWidget {
  const HomeWeatherRow({super.key, required this.viewModel});

  final WeatherViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      alignment: Alignment.topCenter,
      child: Obx(() {
        final weather = viewModel.visible.value;
        if (weather == null) return const SizedBox(width: double.infinity);
        return _WeatherRow(weather: weather);
      }),
    );
  }
}

class _WeatherRow extends StatelessWidget {
  const _WeatherRow({required this.weather});

  final CurrentWeather weather;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: ScaleButton(
        onTap: () => Get.to(() => const WeatherView()),
        // 빈 곳을 눌러도 반응하도록 투명 바탕을 깐다.
        child: Container(
          color: Colors.transparent,
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.only(left: 20, right: 32),
          child: Row(
            children: [
              AnimatedWeatherIcon(
                condition: weather.displayCondition,
                isDay: weather.isDay,
              ),
              const SizedBox(width: 8),
              Text(
                '${weather.temperature}°',
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  color: UpcomingDepartureColors.title(context),
                  fontFeatures: tabularFigures,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  weather.displayMessage,
                  // 보통은 한 줄이고, 글자를 크게 키웠을 때만 두 줄이 된다.
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    color: UpcomingDepartureColors.secondary(context),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right,
                size: 20,
                color: UpcomingDepartureColors.muted(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
