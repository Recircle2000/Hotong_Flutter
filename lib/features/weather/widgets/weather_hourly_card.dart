import 'package:flutter/material.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/widgets/weather_icon.dart';

/// 시간별 예보. 옆으로 밀어 48시간까지 본다.
class WeatherHourlyCard extends StatefulWidget {
  const WeatherHourlyCard({super.key, required this.hours, required this.now});

  final List<WeatherHour> hours;
  final DateTime now;

  @override
  State<WeatherHourlyCard> createState() => _WeatherHourlyCardState();
}

class _WeatherHourlyCardState extends State<WeatherHourlyCard> {
  final _scrollController = ScrollController();
  final _viewportKey = GlobalKey();

  /// 화면에 보이는 첫 칸. 안내 칸의 날짜를 정한다.
  final _firstVisible = ValueNotifier(0);
  late List<GlobalKey> _hourKeys = _createKeys();

  List<WeatherHour> get hours => widget.hours;

  List<GlobalKey> _createKeys() => [for (final _ in hours) GlobalKey()];

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_updateFirstVisible);
  }

  @override
  void didUpdateWidget(WeatherHourlyCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.hours.length != hours.length) _hourKeys = _createKeys();
    // 새 예보는 시작 시각이 달라 같은 위치라도 날짜가 바뀔 수 있다.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _updateFirstVisible();
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _firstVisible.dispose();
    super.dispose();
  }

  // 강수량 글자 길이에 따라 칸 너비가 달라 실제 위치로 찾는다.
  void _updateFirstVisible() {
    final viewport = _viewportKey.currentContext?.findRenderObject();
    if (viewport is! RenderBox) return;
    final index = _hourKeys.indexWhere((key) {
      final box = key.currentContext?.findRenderObject();
      if (box is! RenderBox) return false;
      // 절반 넘게 가려진 칸은 지나간 것으로 본다.
      final center = box.size.center(Offset.zero);
      return box.localToGlobal(center, ancestor: viewport).dx >= 0;
    });
    if (index >= 0) _firstVisible.value = index;
  }

  /// 하루가 바뀌는 칸. '0시' 대신 '내일'처럼 날짜를 적어 줄을 아낀다.
  bool _startsDay(int index) =>
      index > 0 &&
      toKst(hours[index - 1].time).day != toKst(hours[index].time).day;

  String _dayLabel(int index) {
    final time = toKst(hours[index].time);
    final today = toKst(widget.now);
    final days = DateTime.utc(
      time.year,
      time.month,
      time.day,
    ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
    return switch (days) {
      0 => '오늘',
      1 => '내일',
      2 => '모레',
      3 => '글피',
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
    final strong = TextStyle(
      fontSize: 15,
      fontWeight: FontWeight.w600,
      color: UpcomingDepartureColors.title(context),
      fontFeatures: tabularFigures,
    );
    final dayStyle = small.copyWith(
      fontWeight: FontWeight.w600,
      color: UpcomingDepartureColors.title(context),
    );
    final label = small.copyWith(fontSize: 11);
    // 비나 눈 예보가 없으면 빈 줄만 길게 이어지므로 줄을 아예 뺀다.
    final showRain = hours.any((hour) => hour.visibleRainText != null);
    final showSnow = hours.any((hour) => hour.snowText != null);

    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: UpcomingDepartureColors.card(context),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 옆으로 밀어도 그대로 있는 안내 칸
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
            child: _HourColumn(
              alignment: CrossAxisAlignment.start,
              time: ValueListenableBuilder<int>(
                valueListenable: _firstVisible,
                builder: (_, index, _) => _line(
                  index < hours.length ? _dayLabel(index) : '',
                  dayStyle,
                ),
              ),
              icon: const SizedBox.shrink(),
              temperature: _line('기온', label, strutSize: 15),
              probability: _line('강수확률', label),
              rain: showRain ? _line('강수량', label) : null,
              snow: showSnow ? _line('적설량', label) : null,
            ),
          ),
          Expanded(
            child: Container(
              // 고정된 안내 칸과 밀리는 시간을 나누는 선
              margin: const EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                border: Border(
                  left: BorderSide(
                    color: UpcomingDepartureColors.hairline(context),
                  ),
                ),
              ),
              child: SingleChildScrollView(
                key: _viewportKey,
                controller: _scrollController,
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.only(right: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (index, hour) in hours.indexed)
                      ConstrainedBox(
                        key: _hourKeys[index],
                        constraints: const BoxConstraints(minWidth: 56),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          child: _HourColumn(
                            time: _startsDay(index)
                                ? _line(_dayLabel(index), dayStyle)
                                : _line('${toKst(hour.time).hour}시', small),
                            icon: WeatherIcon(
                              condition: hour.condition,
                              isDay: hour.isDay,
                              size: 24,
                            ),
                            temperature: _line(
                              temperatureText(hour.temperature),
                              strong,
                              strutSize: 15,
                            ),
                            probability: _line(
                              percentText(hour.precipitationProbability),
                              small,
                            ),
                            rain: showRain
                                ? _line(hour.visibleRainText ?? '-', small)
                                : null,
                            snow: showSnow
                                ? _line(hour.snowText ?? '-', small)
                                : null,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 글자 크기나 내용이 달라도 같은 줄끼리 높이가 같아야 안내 칸과 맞는다.
  static Widget _line(String text, TextStyle style, {double strutSize = 12}) =>
      Text(
        text,
        maxLines: 1,
        style: style,
        strutStyle: StrutStyle(
          fontSize: strutSize,
          height: 1.3,
          forceStrutHeight: true,
        ),
      );
}

/// 안내 칸과 시간별 칸이 함께 쓰는 세로 배치
class _HourColumn extends StatelessWidget {
  const _HourColumn({
    required this.time,
    required this.icon,
    required this.temperature,
    required this.probability,
    this.rain,
    this.snow,
    this.alignment = CrossAxisAlignment.center,
  });

  final Widget time;
  final Widget icon;
  final Widget temperature;
  final Widget probability;
  final Widget? rain;
  final Widget? snow;
  final CrossAxisAlignment alignment;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: alignment,
    children: [
      time,
      const SizedBox(height: 8),
      SizedBox(height: 24, child: icon),
      const SizedBox(height: 8),
      temperature,
      const SizedBox(height: 4),
      probability,
      for (final amount in [?rain, ?snow]) ...[
        const SizedBox(height: 4),
        amount,
      ],
    ],
  );
}

String temperatureText(int? value) =>
    value == null ? '-' : (value < 0 ? '−${-value}°' : '$value°');

String percentText(int? value) => value == null ? '-' : '$value%';
