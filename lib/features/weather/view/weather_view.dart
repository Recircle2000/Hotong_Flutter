import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hsro/core/utils/platform_utils.dart';
import 'package:hsro/features/home/widgets/home_campus_toggle.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/settings/viewmodel/settings_viewmodel.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/repository/weather_repository.dart';
import 'package:hsro/features/weather/viewmodel/weather_forecast_viewmodel.dart';
import 'package:hsro/features/weather/widgets/animated_weather_icon.dart';
import 'package:hsro/features/weather/widgets/weather_daily_card.dart';
import 'package:hsro/features/weather/widgets/weather_hourly_card.dart';
import 'package:hsro/shared/widgets/app_top_bar.dart';
import 'package:hsro/shared/widgets/skeleton.dart';

/// 캠퍼스 날씨 상세: 현재, 시간별 48시간, 요일별 7일
class WeatherView extends StatefulWidget {
  const WeatherView({super.key, this.repository, this.now});

  /// 테스트에서만 바꿔 넣는다.
  final WeatherRepository? repository;
  final DateTime Function()? now;

  @override
  State<WeatherView> createState() => _WeatherViewState();
}

class _WeatherViewState extends State<WeatherView> {
  late final WeatherForecastViewModel _viewModel;

  @override
  void initState() {
    super.initState();
    _viewModel = Get.put(
      WeatherForecastViewModel(
        settings: Get.find<SettingsViewModel>(),
        repository: widget.repository,
      ),
    );
  }

  @override
  void dispose() {
    Get.delete<WeatherForecastViewModel>();
    super.dispose();
  }

  Future<void> _refresh() async {
    final succeeded = await _viewModel.load();
    if (!mounted || succeeded || _viewModel.forecast.value == null) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('날씨를 새로 불러오지 못했어요')),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 앱바가 상태바 줄로 올라가면 토글은 현재 날씨 오른쪽에 세로로 세운다.
    final isInStatusBarRow = StatusBarRowScope.widthOf(context) != null;
    return Scaffold(
      appBar: AppTopBar(
        centerTitle: false,
        title: const Text(
          '캠퍼스 날씨',
          style: TextStyle(fontWeight: FontWeight.w600),
        ),
        actions: [
          if (!isInStatusBarRow)
            HomeCampusToggle(settingsViewModel: _viewModel.settings),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            20,
            12,
            20,
            24 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            Stack(
              children: [
                Obx(() {
                  final forecast = _viewModel.forecast.value;
                  if (forecast == null) {
                    return _viewModel.hasError.value
                        ? _Notice(
                            text: '날씨를 불러오지 못했어요',
                            onRetry: _viewModel.load,
                          )
                        : const _WeatherSkeleton();
                  }
                  if (!forecast.available) {
                    return const _Notice(text: '지금은 날씨를 볼 수 없어요');
                  }
                  return _Forecast(
                    // 캠퍼스를 바꾸면 시간별 목록을 처음부터 보여준다.
                    key: ValueKey(_viewModel.settings.selectedCampus.value),
                    forecast: forecast,
                    now: (widget.now ?? DateTime.now)(),
                    headerRightGap: isInStatusBarRow ? 76 : 0,
                  );
                }),
                if (isInStatusBarRow)
                  Positioned(
                    top: 0,
                    right: 0,
                    child: HomeCampusToggle(
                      settingsViewModel: _viewModel.settings,
                      axis: Axis.vertical,
                      rightGap: 0,
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Forecast extends StatelessWidget {
  const _Forecast({
    super.key,
    required this.forecast,
    required this.now,
    required this.headerRightGap,
  });

  /// 현재 날씨 오른쪽에 세로 토글이 들어갈 자리
  final double headerRightGap;
  final WeatherForecast forecast;
  final DateTime now;

  static String _clock(DateTime value) {
    final time = toKst(value);
    return '${time.hour.toString().padLeft(2, '0')}:'
        '${time.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final current = forecast.current;
    final observedAt = forecast.observedAt;
    final issuedAt = forecast.shortTermIssuedAt;
    final caption = TextStyle(
      fontSize: 12,
      height: 1.5,
      color: UpcomingDepartureColors.secondary(context),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (current != null)
          Padding(
            padding: EdgeInsets.only(right: headerRightGap),
            child: _Current(
              current: current,
              today: forecast.daily.isEmpty ? null : forecast.daily.first,
            ),
          ),
        if (forecast.hourly.isNotEmpty) ...[
          const _SectionTitle('시간별 예보'),
          WeatherHourlyCard(hours: forecast.hourly, now: now),
        ],
        const SizedBox(height: 12),
        if (forecast.isStale) Text('업데이트가 늦어지고 있어요', style: caption),
        _SourceInfoRow(
          forecast: forecast,
          updatedAt: observedAt ?? issuedAt,
          clock: _clock,
          style: caption,
        ),
        if (forecast.daily.isNotEmpty) ...[
          const _SectionTitle('요일별 예보'),
          WeatherDailyCard(days: forecast.daily, now: now),
        ],
      ],
    );
  }
}

class _SourceInfoRow extends StatelessWidget {
  const _SourceInfoRow({
    required this.forecast,
    required this.updatedAt,
    required this.clock,
    required this.style,
  });

  final WeatherForecast forecast;
  final DateTime? updatedAt;
  final String Function(DateTime) clock;
  final TextStyle style;

  Future<void> _showDetail(BuildContext context) async {
    final observedAt = forecast.observedAt;
    final issuedAt = forecast.shortTermIssuedAt;
    final lines = [
      '출처: ${forecast.source}',
      if (observedAt != null) '현재 날씨: ${clock(observedAt)} 관측',
      if (issuedAt != null) '예보 발표: ${clock(issuedAt)} 발표',
      '',
      '현재 날씨는 매 정시에 관측되고, 시간별·요일별 예보는 3시간마다 발표됩니다.',
      if (forecast.isStale) '현재 업데이트가 평소보다 늦어지고 있어요.',
    ];

    final didShowNativeDialog = await PlatformUtils.showIOSNativeAlertDialog(
      title: '날씨 정보 안내',
      message: lines.join('\n'),
    );
    if (didShowNativeDialog || !context.mounted) {
      return;
    }

    final labelStyle = TextStyle(
      fontSize: 13,
      color: UpcomingDepartureColors.secondary(context),
    );
    final valueStyle = TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w500,
      color: UpcomingDepartureColors.title(context),
      fontFeatures: tabularFigures,
    );

    Widget detailRow(String label, String value) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          SizedBox(width: 72, child: Text(label, style: labelStyle)),
          Expanded(child: Text(value, style: valueStyle)),
        ],
      ),
    );

    showDialog<void>(
      context: context,
      builder: (context) {
        final titleColor = UpcomingDepartureColors.title(context);
        return AlertDialog(
          backgroundColor: UpcomingDepartureColors.card(context),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: UpcomingDepartureColors.hairline(context)),
          ),
          titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
          contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          title: Text(
            '날씨 정보 안내',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: titleColor,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              detailRow('출처', forecast.source),
              if (observedAt != null)
                detailRow('현재 날씨', '${clock(observedAt)} 관측'),
              if (issuedAt != null) detailRow('예보 발표', '${clock(issuedAt)} 발표'),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Divider(
                  height: 1,
                  thickness: 1,
                  color: UpcomingDepartureColors.hairline(context),
                ),
              ),
              Text(
                '현재 날씨는 매 정시에 관측되고, 시간별·요일별 예보는 3시간마다 발표됩니다.',
                style: labelStyle.copyWith(height: 1.5),
              ),
              if (forecast.isStale) ...[
                const SizedBox(height: 8),
                Text(
                  '현재 업데이트가 평소보다 늦어지고 있어요.',
                  style: labelStyle.copyWith(height: 1.5),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              style: TextButton.styleFrom(
                foregroundColor: titleColor,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
              ),
              child: const Text(
                '확인',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final label = [
      forecast.source,
      if (updatedAt != null) '${clock(updatedAt!)} 업데이트',
    ].join(' · ');

    return Semantics(
      button: true,
      label: '$label, 자세히 보기',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _showDetail(context),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: Text(label, style: style)),
              const SizedBox(width: 2),
              Icon(
                Icons.chevron_right,
                size: 16,
                color: UpcomingDepartureColors.muted(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24, bottom: 12),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        color: UpcomingDepartureColors.title(context),
      ),
    ),
  );
}

class _Current extends StatelessWidget {
  const _Current({required this.current, required this.today});

  final WeatherNow current;
  final WeatherDay? today;

  @override
  Widget build(BuildContext context) {
    final secondary = TextStyle(
      fontSize: 14,
      height: 1.5,
      color: UpcomingDepartureColors.secondary(context),
      fontFeatures: tabularFigures,
    );
    final min = today?.minTemperature;
    final max = today?.maxTemperature;
    final details = [
      if (current.humidity != null) '습도 ${current.humidity}%',
      if (current.windSpeed != null)
        '바람 ${current.windSpeed!.toStringAsFixed(1)}m/s',
    ];
    // 글자를 크게 키워 한 줄에 못 들어가면 설명을 아래로 내린다.
    return Wrap(
      spacing: 16,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedWeatherIcon(
                condition: current.condition,
                isDay: current.isDay,
                size: 60,
                interactive: true,
              ),
              const SizedBox(width: 16),
              Text(
                temperatureText(current.temperature),
                style: TextStyle(
                  fontSize: 44,
                  fontWeight: FontWeight.w600,
                  color: UpcomingDepartureColors.title(context),
                  fontFeatures: tabularFigures,
                ),
              ),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              current.condition.label,
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: UpcomingDepartureColors.title(context),
              ),
            ),
            if (min != null || max != null)
              Text(
                '최저 ${temperatureText(min)} · 최고 ${temperatureText(max)}',
                style: secondary,
              ),
            if (details.isNotEmpty) Text(details.join(' · '), style: secondary),
          ],
        ),
      ],
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text, this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 120),
    child: Column(
      children: [
        Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 15,
            color: UpcomingDepartureColors.secondary(context),
          ),
        ),
        if (onRetry != null) ...[
          const SizedBox(height: 8),
          TextButton(onPressed: onRetry, child: const Text('다시 시도')),
        ],
      ],
    ),
  );
}

class _WeatherSkeleton extends StatelessWidget {
  const _WeatherSkeleton();

  @override
  Widget build(BuildContext context) => Semantics(
    label: '날씨를 불러오는 중',
    child: const SkeletonShimmer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonBox(width: 220, height: 56),
          SizedBox(height: 32),
          SkeletonBox(width: 88, height: 20),
          SizedBox(height: 12),
          SkeletonBox(width: double.infinity, height: 160, radius: 16),
          SizedBox(height: 28),
          SkeletonBox(width: 88, height: 20),
          SizedBox(height: 12),
          SkeletonBox(width: double.infinity, height: 420, radius: 16),
        ],
      ),
    ),
  );
}
