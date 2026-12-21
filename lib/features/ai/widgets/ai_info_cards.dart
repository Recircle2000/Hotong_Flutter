import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/city_bus/view/grouped_bus_view.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/notice/view/notice_detail_view.dart';
import 'package:hsro/features/shuttle/view/shuttle_route_selection_view.dart';
import 'package:hsro/features/subway/view/subway_view.dart';
import 'package:hsro/features/weather/view/weather_view.dart';
import 'package:hsro/features/weather/widgets/animated_weather_icon.dart';
import 'package:hsro/features/weather/widgets/weather_hourly_card.dart';
import 'package:intl/intl.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

class AiInfoCardView extends StatelessWidget {
  const AiInfoCardView({
    super.key,
    required this.card,
    required this.onReverseShuttle,
  });

  final AiInfoCard card;
  final Future<void> Function(AiShuttleJourneyCard card) onReverseShuttle;

  @override
  Widget build(BuildContext context) {
    return switch (card) {
      AiShuttleJourneyCard c => _ShuttleJourneyCardWidget(
        card: c,
        onReverse: () => onReverseShuttle(c),
      ),
      AiShuttleDeparturesCard c => _ShuttleDeparturesCardWidget(card: c),
      AiCityBusCard c => _CityBusCardWidget(card: c),
      AiSubwayCard c => _SubwayCardWidget(card: c),
      AiWeatherCard c => _WeatherCardWidget(card: c),
      AiNoticesCard c => _NoticesCardWidget(card: c),
    };
  }
}

class _CardShell extends StatelessWidget {
  const _CardShell({
    required this.child,
    this.onTap,
  });

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final cardColor = UpcomingDepartureColors.card(context);
    final hairline = UpcomingDepartureColors.hairline(context);
    final content = Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: hairline),
      ),
      child: child,
    );

    if (onTap == null) return content;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () {
          HapticFeedback.lightImpact();
          onTap!();
        },
        child: content,
      ),
    );
  }
}

class _ShuttleJourneyCardWidget extends StatefulWidget {
  const _ShuttleJourneyCardWidget({
    required this.card,
    required this.onReverse,
  });

  final AiShuttleJourneyCard card;
  final Future<void> Function() onReverse;

  @override
  State<_ShuttleJourneyCardWidget> createState() =>
      _ShuttleJourneyCardWidgetState();
}

class _ShuttleJourneyCardWidgetState extends State<_ShuttleJourneyCardWidget> {
  bool _isReversing = false;

  Future<void> _handleReverse() async {
    if (_isReversing) return;
    HapticFeedback.selectionClick();
    setState(() => _isReversing = true);
    try {
      await widget.onReverse();
    } finally {
      if (mounted) setState(() => _isReversing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final mutedColor = UpcomingDepartureColors.muted(context);

    final footerParts = <String>[
      if (card.scheduleType.isNotEmpty) '${card.scheduleType} 시간표',
      '총 ${card.totalCount}편',
      if (card.afterTime != null && card.afterTime!.isNotEmpty)
        '${card.afterTime} 이후',
      if (card.arriveBy != null && card.arriveBy!.isNotEmpty)
        '${card.arriveBy} 이전 도착',
    ];

    return _CardShell(
      onTap: () => Get.to(() => const ShuttleRouteSelectionView()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                PhosphorIconsRegular.van,
                size: 18,
                color: Color(0xFFB83227),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '셔틀 · ${card.dateLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: secondaryColor,
                  ),
                ),
              ),
              Tooltip(
                message: '출발·도착 바꾸기',
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _handleReverse,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: _isReversing
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 1.8,
                              color: secondaryColor,
                            ),
                          )
                        : Icon(
                            PhosphorIconsRegular.arrowsLeftRight,
                            size: 18,
                            color: secondaryColor,
                          ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '${card.origin} → ${card.destination}',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 14),
          if (card.journeys.isEmpty)
            Text(
              card.lastDeparture == null
                  ? '직통 운행 편이 없어요'
                  : (card.arriveBy != null
                        ? '${card.arriveBy} 이전에 도착하는 편이 없어요'
                        : '조건에 맞는 편이 없어요 (막차 ${card.lastDeparture})'),
              style: TextStyle(fontSize: 14, color: secondaryColor),
            )
          else
            for (var i = 0; i < card.journeys.take(4).length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              _ShuttleJourneyRow(item: card.journeys[i]),
            ],
          if (footerParts.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              footerParts.join(' · '),
              style: TextStyle(
                fontSize: 12,
                color: mutedColor,
                fontFeatures: tabularFigures,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _ShuttleJourneyRow extends StatelessWidget {
  const _ShuttleJourneyRow({required this.item});

  final AiShuttleJourneyItem item;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final mutedColor = UpcomingDepartureColors.muted(context);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        SizedBox(
          width: 66,
          child: Text(
            item.departureTime,
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w600,
              color: titleColor,
              fontFeatures: tabularFigures,
            ),
          ),
        ),
        Text(
          '${item.arrivalTime} 도착',
          style: TextStyle(
            fontSize: 14,
            color: secondaryColor,
            fontFeatures: tabularFigures,
          ),
        ),
        const SizedBox(width: 10),
        if (item.minutesLeft != null)
          Expanded(
            child: Text(
              '${formatMinutesLeft(item.minutesLeft!)} 뒤',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                color: mutedColor,
                fontFeatures: tabularFigures,
              ),
            ),
          )
        else
          Expanded(
            child: Text(
              '약 ${item.durationMinutes}분',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                color: mutedColor,
                fontFeatures: tabularFigures,
              ),
            ),
          ),
      ],
    );
  }
}

class _ShuttleDeparturesCardWidget extends StatelessWidget {
  const _ShuttleDeparturesCardWidget({required this.card});

  final AiShuttleDeparturesCard card;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final mutedColor = UpcomingDepartureColors.muted(context);

    final footerParts = <String>[
      if (card.scheduleType.isNotEmpty) '${card.scheduleType} 시간표',
      '총 ${card.totalCount}편',
      if (card.lastDeparture != null) '막차 ${card.lastDeparture}',
    ];

    return _CardShell(
      onTap: () => Get.to(() => const ShuttleRouteSelectionView()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                PhosphorIconsRegular.van,
                size: 18,
                color: Color(0xFFB83227),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '셔틀 · ${card.dateLabel}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: secondaryColor,
                  ),
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: mutedColor),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '${card.campus}캠퍼스 출발${card.afterTime != null && card.afterTime!.isNotEmpty ? ' · ${card.afterTime} 이후' : ''}',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 14),
          if (card.departures.isEmpty)
            Text(
              card.lastDeparture == null
                  ? '운행 예정인 셔틀이 없어요'
                  : '해당 시간에 출발하는 셔틀이 없어요 (막차 ${card.lastDeparture})',
              style: TextStyle(fontSize: 14, color: secondaryColor),
            )
          else
            for (var i = 0; i < card.departures.take(4).length; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  SizedBox(
                    width: 66,
                    child: Text(
                      card.departures[i].departureTime,
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w600,
                        color: titleColor,
                        fontFeatures: tabularFigures,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      card.departures[i].routeName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 14, color: secondaryColor),
                    ),
                  ),
                  if (card.departures[i].minutesLeft != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      '${formatMinutesLeft(card.departures[i].minutesLeft!)} 뒤',
                      style: TextStyle(
                        fontSize: 13,
                        color: mutedColor,
                        fontFeatures: tabularFigures,
                      ),
                    ),
                  ],
                  if (card.departures[i].isLastBus) ...[
                    const SizedBox(width: 6),
                    const _MiniBadge(label: '막차', isAlert: true),
                  ],
                ],
              ),
            ],
          if (footerParts.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              footerParts.join(' · '),
              style: TextStyle(
                fontSize: 12,
                color: mutedColor,
                fontFeatures: tabularFigures,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _CityBusCardWidget extends StatelessWidget {
  const _CityBusCardWidget({required this.card});

  final AiCityBusCard card;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final mutedColor = UpcomingDepartureColors.muted(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final busBlue = isDark ? const Color(0xFF6BB5FF) : const Color(0xFF1A7FDB);

    final headerSubtitle = card.locationMode
        ? (card.referenceStopName != null && card.referenceStopName!.isNotEmpty
              ? '시내버스 실시간 · ${card.referenceStopName} 기준'
              : '시내버스 실시간 위치')
        : '시내버스 · ${card.departureOrigin}';
    final titleText = card.isHeadingToCampus
        ? '${card.departureOrigin} → ${card.campus}캠퍼스'
        : (card.destinationFilter != null && card.destinationFilter!.isNotEmpty
              ? '${card.campus}캠퍼스 → ${card.destinationFilter}'
              : '${card.campus}캠퍼스 시내버스');

    return _CardShell(
      onTap: () => Get.to(() => CityBusGroupedView(forcedCampus: card.campus)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(PhosphorIconsRegular.bus, size: 18, color: busBlue),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  headerSubtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: secondaryColor,
                  ),
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: mutedColor),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            titleText,
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 14),
          if (card.locationMode) ...[
            if (card.livePositions.isEmpty)
              Text(
                card.referenceStopName != null &&
                        card.referenceStopName!.isNotEmpty
                    ? '현재 ${card.referenceStopName} 정류장으로 접근 중인 버스가 없어요'
                    : '현재 접근 중인 실시간 버스가 없어요',
                style: TextStyle(fontSize: 14, color: secondaryColor),
              )
            else
              for (var i = 0; i < card.livePositions.take(4).length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                _CityBusLiveRow(
                  item: card.livePositions[i],
                  busBlue: busBlue,
                ),
              ],
            if (card.departures.isNotEmpty &&
                card.departures.first.isTerminusDeparture) ...[
              const SizedBox(height: 12),
              Text(
                '기점(${card.departures.first.origin ?? card.departureOrigin}) 다음 출발: '
                '${card.departures.first.routeName} ${card.departures.first.departureTime}',
                style: TextStyle(
                  fontSize: 12,
                  color: mutedColor,
                  fontFeatures: tabularFigures,
                ),
              ),
            ],
            if (card.routeNote != null && card.routeNote!.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                card.routeNote!,
                style: TextStyle(fontSize: 12, color: mutedColor),
              ),
            ],
          ] else ...[
            if (card.departures.isEmpty)
              Text(
                card.lastDeparture == null
                    ? '조건에 맞는 시내버스가 없어요'
                    : '해당 시간에 출발하는 버스가 없어요 (막차 ${card.lastDeparture})',
                style: TextStyle(fontSize: 14, color: secondaryColor),
              )
            else
              for (var i = 0; i < card.departures.take(4).length; i++) ...[
                if (i > 0) const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    SizedBox(
                      width: 66,
                      child: Text(
                        card.departures[i].departureTime,
                        style: TextStyle(
                          fontSize: 21,
                          fontWeight: FontWeight.w600,
                          color: titleColor,
                          fontFeatures: tabularFigures,
                        ),
                      ),
                    ),
                    Text(
                      card.departures[i].routeName,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: busBlue,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        card.departures[i].minutesLeft != null
                            ? '${formatMinutesLeft(card.departures[i].minutesLeft!)} 뒤'
                            : card.departures[i].destination,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          color: mutedColor,
                          fontFeatures: tabularFigures,
                        ),
                      ),
                    ),
                    if (card.departures[i].isLastBus) ...[
                      const SizedBox(width: 6),
                      const _MiniBadge(label: '막차', isAlert: true),
                    ],
                  ],
                ),
              ],
            if (card.lastDeparture != null || card.realtimeCount > 0) ...[
              const SizedBox(height: 14),
              Text(
                [
                  if (card.lastDeparture != null) '막차 ${card.lastDeparture}',
                  if (card.realtimeCount > 0)
                    '운행 중 ${card.realtimeCount}대',
                ].join(' · '),
                style: TextStyle(
                  fontSize: 12,
                  color: mutedColor,
                  fontFeatures: tabularFigures,
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _CityBusLiveRow extends StatelessWidget {
  const _CityBusLiveRow({
    required this.item,
    required this.busBlue,
  });

  final AiCityBusLiveItem item;
  final Color busBlue;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final mutedColor = UpcomingDepartureColors.muted(context);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          constraints: const BoxConstraints(minWidth: 48),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: busBlue.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Text(
            item.routeName,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: busBlue,
              fontFeatures: tabularFigures,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.currentStation,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                item.targetStopName != null && item.targetStopName!.isNotEmpty
                    ? '${item.targetStopName} 접근 중'
                    : item.statusLabel,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: secondaryColor,
                  fontFeatures: tabularFigures,
                ),
              ),
            ],
          ),
        ),
        if (item.stopsUntilTarget != null) ...[
          const SizedBox(width: 8),
          Text(
            item.stopsUntilTarget == 0
                ? '곧 도착'
                : '${item.stopsUntilTarget}정거장 전',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: item.stopsUntilTarget! <= 2 ? busBlue : mutedColor,
              fontFeatures: tabularFigures,
            ),
          ),
        ],
      ],
    );
  }
}

class _SubwayCardWidget extends StatelessWidget {
  const _SubwayCardWidget({required this.card});

  final AiSubwayCard card;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final mutedColor = UpcomingDepartureColors.muted(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final lineBlue = isDark ? const Color(0xFF6B9EFF) : const Color(0xFF0052A4);

    final nonEmptyDirs = card.trainsByDirection.entries
        .where((e) => e.value.isNotEmpty)
        .toList();

    return _CardShell(
      onTap: () => Get.to(() => SubwayView(stationName: card.stationName)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(PhosphorIconsRegular.trainSimple, size: 18, color: lineBlue),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '1호선 · ${card.dayType}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: secondaryColor,
                  ),
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: mutedColor),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            '${card.stationName}역',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: titleColor,
            ),
          ),
          const SizedBox(height: 12),
          if (nonEmptyDirs.isEmpty)
            Text(
              '조건에 맞는 열차가 없어요',
              style: TextStyle(fontSize: 14, color: secondaryColor),
            )
          else
            for (var dIdx = 0; dIdx < nonEmptyDirs.length; dIdx++) ...[
              if (dIdx > 0) const SizedBox(height: 12),
              Text(
                nonEmptyDirs[dIdx].key,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: mutedColor,
                ),
              ),
              const SizedBox(height: 6),
              for (var i = 0; i < nonEmptyDirs[dIdx].value.take(2).length; i++) ...[
                if (i > 0) const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    SizedBox(
                      width: 66,
                      child: Text(
                        nonEmptyDirs[dIdx].value[i].departureTime,
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                          color: titleColor,
                          fontFeatures: tabularFigures,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        '${nonEmptyDirs[dIdx].value[i].destination}행',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 14, color: secondaryColor),
                      ),
                    ),
                    if (nonEmptyDirs[dIdx].value[i].isExpress) ...[
                      const SizedBox(width: 6),
                      const _MiniBadge(label: '급행', isAlert: true),
                    ],
                  ],
                ),
              ],
            ],
        ],
      ),
    );
  }
}

class _WeatherCardWidget extends StatelessWidget {
  const _WeatherCardWidget({required this.card});

  final AiWeatherCard card;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final mutedColor = UpcomingDepartureColors.muted(context);

    final meta = <String>[
      if (card.minTemp != null || card.maxTemp != null)
        '최저 ${temperatureText(card.minTemp)} · 최고 ${temperatureText(card.maxTemp)}',
      if (card.rainProbability != null) '강수확률 ${card.rainProbability}%',
      if (card.humidity != null) '습도 ${card.humidity}%',
    ];

    return _CardShell(
      onTap: () => Get.to(() => const WeatherView()),
      child: Row(
        children: [
          AnimatedWeatherIcon(
            condition: card.condition,
            isDay: card.isDay,
            size: 40,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${card.campus}캠퍼스 날씨',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: mutedColor,
                  ),
                ),
                const SizedBox(height: 2),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(
                      temperatureText(card.temperature),
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w600,
                        color: titleColor,
                        fontFeatures: tabularFigures,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      card.condition.label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: titleColor,
                      ),
                    ),
                  ],
                ),
                if (meta.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    meta.join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: secondaryColor,
                      fontFeatures: tabularFigures,
                    ),
                  ),
                ] else if (card.message != null && card.message!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    card.message!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: secondaryColor),
                  ),
                ],
              ],
            ),
          ),
          Icon(Icons.chevron_right, size: 18, color: mutedColor),
        ],
      ),
    );
  }
}

class _NoticesCardWidget extends StatelessWidget {
  const _NoticesCardWidget({required this.card});

  final AiNoticesCard card;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final mutedColor = UpcomingDepartureColors.muted(context);
    final hairline = UpcomingDepartureColors.hairline(context);

    return _CardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                PhosphorIconsFill.warningCircle,
                size: 18,
                color: titleColor,
              ),
              const SizedBox(width: 6),
              Text(
                card.keyword == null
                    ? '최근 공지사항'
                    : '"${card.keyword}" 공지사항',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: secondaryColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < card.notices.length; i++) ...[
            if (i > 0)
              Divider(height: 16, thickness: 1, color: hairline),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.lightImpact();
                Get.to(() => NoticeDetailView(notice: card.notices[i]));
              },
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          card.notices[i].title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            height: 1.4,
                            color: titleColor,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          DateFormat(
                            'yyyy.MM.dd',
                          ).format(card.notices[i].createdAt.toLocal()),
                          style: TextStyle(
                            fontSize: 12,
                            color: mutedColor,
                            fontFeatures: tabularFigures,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.chevron_right, size: 18, color: mutedColor),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.label, this.isAlert = false});

  final String label;
  final bool isAlert;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isAlert
        ? (isDark
              ? const Color(0xFFB42318).withValues(alpha: 0.25)
              : const Color(0xFFFDECEA))
        : (isDark
              ? Colors.white.withValues(alpha: 0.12)
              : const Color(0xFFEEF0F3));
    final fg = isAlert
        ? (isDark ? const Color(0xFFFF8A80) : const Color(0xFFB42318))
        : UpcomingDepartureColors.title(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          height: 1.2,
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }
}
