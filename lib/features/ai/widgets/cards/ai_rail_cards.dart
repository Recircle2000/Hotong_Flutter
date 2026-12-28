import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hsro/core/constants/app_links.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/ai/widgets/ai_chat_surface.dart';
import 'package:hsro/features/ai/widgets/cards/ai_card_parts.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/subway/view/subway_view.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

class AiSubwayCardWidget extends StatelessWidget {
  const AiSubwayCardWidget({super.key, required this.card});

  final AiSubwayCard card;

  String _formatDirectionLabel(String dir) {
    final trimmed = dir.trim();
    if (trimmed == '상행') return '상행 · 서울·광운대 방면';
    if (trimmed == '하행') return '하행 · 신창 방면';
    return trimmed;
  }

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final mutedColor = UpcomingDepartureColors.muted(context);
    final lineColor = aiSubwayColor(context);

    final directions = card.trainsByDirection.entries
        .where((e) => e.value.isNotEmpty)
        .toList();
    final maxPerDir = directions.length == 1 ? 3 : 2;
    final headerParts = <String>[
      '1호선 · ${card.dayType}',
      if (card.afterTime != null && card.afterTime!.isNotEmpty)
        '${card.afterTime} 이후',
      if (card.beforeTime != null && card.beforeTime!.isNotEmpty)
        '${card.beforeTime} 이전',
    ];

    return AiCardShell(
      onTap: () => Get.to(() => SubwayView(stationName: card.stationName)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AiCardHeader(
            icon: PhosphorIconsRegular.trainSimple,
            color: lineColor,
            label: headerParts.join(' · '),
          ),
          const SizedBox(height: 4),
          AiCardTitle('${card.stationName}역'),
          const SizedBox(height: 12),
          if (card.realtimeArrivals.isNotEmpty) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AiChatSurface.inset(context),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  for (final (i, item)
                      in card.realtimeArrivals.take(2).indexed) ...[
                    if (i > 0) const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            item.trainLine.isNotEmpty
                                ? item.trainLine
                                : item.direction,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: titleColor),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          item.message,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: lineColor,
                            fontFeatures: tabularFigures,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          if (directions.isEmpty)
            const AiCardMessage('조건에 맞는 열차가 없어요')
          else
            for (final (d, direction) in directions.indexed) ...[
              if (d > 0) const SizedBox(height: 14),
              Text(
                _formatDirectionLabel(direction.key),
                style: TextStyle(fontSize: 13, color: mutedColor),
              ),
              const SizedBox(height: 6),
              for (final (i, train)
                  in direction.value.take(maxPerDir).indexed) ...[
                if (i > 0) const SizedBox(height: 10),
                AiTransitRow(
                  lead: train.departureTime,
                  label: '${train.destination}행',
                  badge: train.isExpress
                      ? const AiMiniBadge(label: '급행', isAlert: true)
                      : null,
                  trailing: aiMinutesLeftLabel(train.minutesLeft),
                  trailingColor: i == 0 ? titleColor : null,
                ),
              ],
            ],
        ],
      ),
    );
  }
}

class AiTrainCardWidget extends StatelessWidget {
  const AiTrainCardWidget({super.key, required this.card});

  final AiTrainCard card;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final isKtxOnly = card.trainType == 'KTX';
    final condition = switch (card.intent) {
      ShuttleQueryIntent.first => '첫차',
      ShuttleQueryIntent.last => '막차',
      _ when card.arriveBy != null => '${card.arriveBy}까지 도착',
      _ when card.afterTime != null => '${card.afterTime} 이후',
      _ => null,
    };
    final tourist = card.stations
        .expand((s) => s.trains)
        .where((t) => t.isTourist)
        .firstOrNull;
    final notes = [
      if (card.shuttleArrival != null)
        '셔틀이 ${card.shuttleArrival}에 도착해 ${card.transferMinutes ?? 5}분 여유를 뒀어요.',
      if (tourist != null) '${tourist.kind}는 관광열차라 요금이 다를 수 있어요.',
      '요금·지연·남은 좌석은 코레일+ 앱에서 확인해 주세요.',
    ];

    return AiCardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AiCardHeader(
            icon: PhosphorIconsRegular.train,
            color: aiTrainColor(context),
            label: [
              card.trainType == '전체' ? '기차' : card.trainType,
              card.dateLabel,
              if (condition != null) condition,
            ].join(' · '),
            trailing: const SizedBox.shrink(),
          ),
          const SizedBox(height: 4),
          AiCardTitle(
            card.stations.length == 1
                ? '${card.stations.single.station} → ${card.destinations.join('·')}'
                : '${card.destinations.join('·')} 가는 기차',
          ),
          const SizedBox(height: 12),
          for (final (s, group) in card.stations.indexed) ...[
            if (s > 0) const SizedBox(height: 14),
            if (card.stations.length > 1) ...[
              Text(
                '${group.station}역 출발',
                style: TextStyle(
                  fontSize: 13,
                  color: UpcomingDepartureColors.muted(context),
                ),
              ),
              const SizedBox(height: 6),
            ],
            for (final (i, train) in group.trains.indexed) ...[
              if (i > 0) const SizedBox(height: 10),
              AiTransitRow(
                lead: train.departureTime,
                label: card.destinations.length == 1
                    ? '${train.arrivalTime} 도착'
                    : [
                        '${train.destination} ${train.arrivalTime} 도착',
                        for (final stop in train.laterStops)
                          '${stop.station} ${stop.arrivalTime} 도착',
                      ].join('\n'),
                badge: train.isTourist
                    ? const AiMiniBadge(label: '관광열차', isAlert: true)
                    : isKtxOnly
                    ? null
                    : AiMiniBadge(label: train.kind),
                // 한 시간이 넘으면 글이 길어져 도착 시각을 가린다.
                trailing: (train.minutesLeft ?? 60) < 60
                    ? aiMinutesLeftLabel(train.minutesLeft)
                    : null,
                trailingColor: i == 0 ? titleColor : null,
              ),
            ],
          ],
          AiCardFooter(notes.join('\n')),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => _openKorailApp(context),
              style: OutlinedButton.styleFrom(
                foregroundColor: titleColor,
                side: BorderSide(
                  color: UpcomingDepartureColors.hairline(context),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text(
                '스토어에서 코레일+ 열기',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openKorailApp(BuildContext context) async {
    final url = defaultTargetPlatform == TargetPlatform.iOS
        ? korailAppStoreUrl
        : korailPlayStoreUrl;
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } on PlatformException {
      // 열 수 있는 앱이 없으면 아래에서 알린다.
    }
    if (opened || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('스토어를 열지 못했어요. 코레일+ 앱을 직접 열어 주세요.')),
    );
  }
}
