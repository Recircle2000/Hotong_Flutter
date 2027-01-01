import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hsro/app/theme/upcoming_departure_colors.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/widgets/cards/ai_card_parts.dart';
import 'package:hsro/features/city_bus/view/grouped_bus_view.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

/// 현재 위치를 써서 기기 안에서 만든 답변임을 카드 바로 아래에 알리고, 누르면 이유를 펼친다.
class AiOnDeviceLocationNotice extends StatefulWidget {
  const AiOnDeviceLocationNotice({super.key});

  @override
  State<AiOnDeviceLocationNotice> createState() =>
      _OnDeviceLocationNoticeState();
}

class _OnDeviceLocationNoticeState extends State<AiOnDeviceLocationNotice> {
  bool _showsReason = false;

  @override
  Widget build(BuildContext context) {
    final color = UpcomingDepartureColors.secondary(context);
    final style = TextStyle(fontSize: 13, height: 1.4, color: color);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(PhosphorIconsRegular.deviceMobile, size: 16, color: color),
              const SizedBox(width: 6),
              Expanded(child: Text('현재 위치로 기기에서 직접 답했어요', style: style)),
            ],
          ),
          Semantics(
            button: true,
            expanded: _showsReason,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _showsReason = !_showsReason),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 10, 8, 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        '왜 클라우드에서 답변하지 않나요?',
                        style: style.copyWith(
                          fontWeight: FontWeight.w600,
                          color: UpcomingDepartureColors.description(context),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _showsReason
                          ? PhosphorIconsRegular.caretUp
                          : PhosphorIconsRegular.caretDown,
                      size: 14,
                      color: color,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_showsReason)
            Padding(
              padding: const EdgeInsets.only(left: 22, right: 8, bottom: 4),
              child: Text(
                '호통은 개인정보 보호를 위해 현재 위치 좌표를 서버로 전송하지 않아요. '
                '그래서 가까운 정류장을 찾고 답변하는 일은 기기 안에서 했어요.',
                style: style.copyWith(height: 1.5),
              ),
            ),
        ],
      ),
    );
  }
}

class AiCityBusCardWidget extends StatelessWidget {
  const AiCityBusCardWidget({super.key, required this.card});

  final AiCityBusCard card;

  bool get _hasReferenceStop =>
      card.referenceStopName != null && card.referenceStopName!.isNotEmpty;

  bool get _hasDestinationFilter =>
      card.destinationFilter != null && card.destinationFilter!.isNotEmpty;

  /// 목적지를 정해 물어 한 방향뿐이면 카드 제목으로 충분하다.
  bool get _showsDirectionTitles =>
      !_hasDestinationFilter || card.directions.length > 1;

  @override
  Widget build(BuildContext context) {
    final headerSubtitle = card.isFromCurrentLocation
        // 구역마다 정류장을 적을 때는 머리글에서 되풀이하지 않는다.
        ? (_showsDirectionTitles
              ? '현재 위치 기준'
              : '현재 위치 · ${card.referenceStopName}')
        : card.locationMode
        ? (_hasReferenceStop
              ? '시내버스 실시간 · ${card.referenceStopName} 기준'
              : '시내버스 실시간 위치')
        : '시내버스 · ${card.departureOrigin}';
    final titleText = card.isFromCurrentLocation
        ? (_hasDestinationFilter
              ? '${card.destinationFilter} 가는 시내버스'
              : '가까운 정류장 시내버스')
        : card.isHeadingToCampus
        ? '${card.departureOrigin} → ${card.campus}캠퍼스'
        : (_hasDestinationFilter
              ? '${card.campus}캠퍼스 → ${card.destinationFilter}'
              : '${card.campus}캠퍼스 시내버스');

    return AiCardShell(
      onTap: () => Get.to(() => CityBusGroupedView(forcedCampus: card.campus)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AiCardHeader(
            icon: PhosphorIconsRegular.bus,
            color: aiBusColor(context),
            label: headerSubtitle,
          ),
          const SizedBox(height: 4),
          AiCardTitle(titleText),
          const SizedBox(height: 12),
          if (card.isFromCurrentLocation)
            for (final (i, direction) in card.directions.indexed) ...[
              if (i > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Divider(
                    height: 1,
                    thickness: 1,
                    color: UpcomingDepartureColors.hairline(context),
                  ),
                ),
              _CityBusDirectionSection(
                direction: direction,
                showsTitle: _showsDirectionTitles,
              ),
            ]
          else if (card.locationMode)
            ..._buildLive(context)
          else
            ..._buildSchedule(context),
        ],
      ),
    );
  }

  List<Widget> _buildLive(BuildContext context) {
    final next = card.departures.firstOrNull;
    return [
      if (card.livePositions.isEmpty)
        AiCardMessage(
          _hasReferenceStop
              ? '현재 ${card.referenceStopName} 정류장으로 접근 중인 버스가 없어요'
              : '현재 접근 중인 실시간 버스가 없어요',
        )
      else
        for (final (i, item) in card.livePositions.take(4).indexed) ...[
          if (i > 0) const SizedBox(height: 10),
          _CityBusLiveRow(
            item: item,
            referenceStopName: card.referenceStopName,
          ),
        ],
      if (next != null)
        AiCardFooter(
          '기점(${next.origin?.isNotEmpty == true ? next.origin : card.departureOrigin}) 다음 출발: '
          '${next.routeName} ${next.departureTime}'
          '${next.minutesLeft != null ? ' (${formatMinutesLeft(next.minutesLeft!)} 뒤)' : ''}'
          '${card.routeNote?.isNotEmpty == true ? '\n${card.routeNote}' : ''}',
        )
      else if (card.routeNote?.isNotEmpty == true)
        AiCardFooter(card.routeNote!),
    ];
  }

  List<Widget> _buildSchedule(BuildContext context) {
    final footerParts = <String>[
      if (card.afterTime != null && card.afterTime!.isNotEmpty)
        (card.matchingCount != null && card.matchingCount! > 4)
            ? '${card.afterTime} 이후 ${card.matchingCount}편'
            : '${card.afterTime} 이후',
      if (card.lastDeparture != null) '막차 ${card.lastDeparture}',
      if (card.realtimeCount > 0) '운행 중 ${card.realtimeCount}대',
    ];
    return [
      if (card.departures.isEmpty)
        AiCardMessage(
          card.lastDeparture == null
              ? '조건에 맞는 시내버스가 없어요'
              : '해당 시간에 출발하는 버스가 없어요 (막차 ${card.lastDeparture})',
        )
      else
        for (final (i, item) in card.departures.take(4).indexed) ...[
          if (i > 0) const SizedBox(height: 10),
          AiTransitRow(
            lead: item.departureTime,
            route: item.routeName,
            routeColor: aiBusColor(context),
            // 목적지를 정해 물었으면 제목에 이미 있으니 줄마다 되풀이하지 않는다.
            label:
                item.destination.isNotEmpty &&
                    (!_hasDestinationFilter || item.minutesLeft == null)
                ? item.destination
                : null,
            badge: item.isLastBus
                ? const AiMiniBadge(label: '막차', isAlert: true)
                : null,
            trailing: aiMinutesLeftLabel(item.minutesLeft),
            trailingColor: i == 0
                ? UpcomingDepartureColors.title(context)
                : null,
          ),
        ],
      if (footerParts.isNotEmpty) AiCardFooter(footerParts.join(' · ')),
    ];
  }
}

/// 현재 위치 카드에서 한 방향의 타는 곳과 오는 버스를 묶어 보여 주는 구역.
class _CityBusDirectionSection extends StatelessWidget {
  const _CityBusDirectionSection({
    required this.direction,
    required this.showsTitle,
  });

  final AiCityBusDirection direction;
  final bool showsTitle;

  @override
  Widget build(BuildContext context) {
    final live = direction.livePositions;
    final next = direction.departures.firstOrNull;
    final boardsAtTerminus = next?.isTerminusDeparture ?? false;
    final minutesLeft = next?.minutesLeft;
    // 목적지를 정해 물은 카드에 노선별 종점을 적으면 다른 곳으로 가는 버스처럼 보인다.
    final showsDestinations = showsTitle && direction.hasMixedDestinations;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showsTitle) ...[
          Text(
            direction.title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: UpcomingDepartureColors.title(context),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${direction.stopName} 정류장',
            style: TextStyle(
              fontSize: 13,
              color: UpcomingDepartureColors.muted(context),
            ),
          ),
          const SizedBox(height: 10),
        ],
        if (live.isNotEmpty)
          for (final (i, item) in live.indexed) ...[
            if (i > 0) const SizedBox(height: 10),
            _CityBusLiveRow(
              item: item,
              referenceStopName: direction.stopName,
              showsDirection: showsDestinations,
            ),
          ]
        else if (boardsAtTerminus)
          for (final (i, item) in direction.departures.indexed) ...[
            if (i > 0) const SizedBox(height: 10),
            AiTransitRow(
              lead: item.departureTime,
              route: item.routeName,
              routeColor: aiBusColor(context),
              label: showsDestinations ? item.destination : null,
              badge: item.isLastBus
                  ? const AiMiniBadge(label: '막차', isAlert: true)
                  : null,
              trailing: aiMinutesLeftLabel(item.minutesLeft),
              trailingColor: i == 0
                  ? UpcomingDepartureColors.title(context)
                  : null,
            ),
          ]
        else
          AiCardMessage(
            next == null ? '지금 오는 버스와 오늘 남은 출발이 없어요' : '지금 오는 버스가 없어요',
          ),
        if (next != null && (live.isNotEmpty || !boardsAtTerminus))
          AiCardFooter(
            '${boardsAtTerminus ? next.origin : '기점(${next.origin})'} 다음 출발: '
            '${next.routeName} ${next.departureTime}'
            '${minutesLeft == null ? '' : ' (${formatMinutesLeft(minutesLeft)} 뒤)'}',
          ),
      ],
    );
  }
}

class _CityBusLiveRow extends StatelessWidget {
  const _CityBusLiveRow({
    required this.item,
    this.referenceStopName,
    this.showsDirection = false,
  });

  final AiCityBusLiveItem item;
  final String? referenceStopName;

  /// 종점이 다른 노선이 섞인 구역에서 줄마다 어느 방면인지 표시한다.
  final bool showsDirection;

  @override
  Widget build(BuildContext context) {
    final busColor = aiBusColor(context);
    final target = item.targetStopName;
    final hasTarget = target != null && target.isNotEmpty;
    final stops = item.stopsUntilTarget;
    // 머리글의 기준 정류장과 같으면 '○○ 접근 중'을 줄마다 되풀이하지 않는다.
    final approach = hasTarget
        ? (target == referenceStopName && stops != null ? '' : '$target 접근 중')
        : item.statusLabel;
    final note = [
      if (showsDirection) '${item.destination} 방면',
      if (approach.isNotEmpty) approach,
    ].join(' · ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AiTransitRow(
          lead: item.routeName,
          leadColor: busColor,
          label: item.currentStation,
          trailing: stops == null
              ? null
              : (stops == 0 ? '곧 도착' : '$stops정거장 전'),
          trailingColor: stops != null && stops <= 2 ? busColor : null,
        ),
        if (note.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(
              left: MediaQuery.textScalerOf(context).scale(70) + 4,
              top: 2,
            ),
            child: Text(
              note,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                color: UpcomingDepartureColors.muted(context),
                fontFeatures: tabularFigures,
              ),
            ),
          ),
      ],
    );
  }
}
