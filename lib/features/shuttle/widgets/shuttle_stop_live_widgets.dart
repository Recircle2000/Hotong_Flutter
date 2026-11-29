// 시간표·회차 상세 위의 '지금 버스' 요약. 정류장마다 이용자가 본 사실을 보여 준다(보기만).
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hsro/features/shuttle/services/shuttle_delay_service.dart';
import 'package:hsro/features/shuttle/utils/shuttle_delay_logic.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_delay_widgets.dart';

/// 요약 카드에 넣을 정류장 줄. [stations]는 노선 순서의 (정류장 ID, 이름)이다.
List<StopLiveLine> shuttleLiveSummaryLines({
  required ShuttleDelayService service,
  required int routeId,
  required List<({int id, String name})> stations,
  int maxLines = 4,
}) {
  final now = service.now();
  String nameOf(int stationId) =>
      stations.firstWhereOrNull((item) => item.id == stationId)?.name ??
      '앞 정류장';
  final lines = <StopLiveLine>[];
  final seen = <int>{};
  for (final station in stations) {
    // 순환 노선은 같은 정류장이 두 번 나온다.
    if (!seen.add(station.id)) continue;
    final live = service.stopLiveFor(routeId, station.id);
    if (live == null) continue;
    final line = stopLiveSummaryLine(
      live,
      now: now,
      name: station.name,
      stationName: nameOf,
    );
    if (line != null) lines.add(line);
  }
  if (lines.length <= maxLines) return lines;
  // 노선 뒤쪽(지금 버스가 있는 쪽) 정류장을 남긴다.
  return lines.sublist(lines.length - maxLines);
}

/// '지금 버스 · 이용자 제보' 카드. 최근 60분 안에 사실이 있는 정류장만 보여 주고, 없으면 숨긴다.
class ShuttleLiveSummaryCard extends StatelessWidget {
  const ShuttleLiveSummaryCard({
    super.key,
    required this.routeId,
    required this.stations,
    this.service,
    this.padding = EdgeInsets.zero,
  });

  final int routeId;

  /// 노선 순서의 (정류장 ID, 짧은 이름)
  final List<({int id, String name})> stations;
  final ShuttleDelayService? service;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final delayService =
        service ??
        (Get.isRegistered<ShuttleDelayService>()
            ? Get.find<ShuttleDelayService>()
            : null);
    if (delayService == null) return const SizedBox.shrink();
    return Obx(() {
      delayService.stopLive.length;
      if (!delayService.enabled.value) return const SizedBox.shrink();
      final lines = shuttleLiveSummaryLines(
        service: delayService,
        routeId: routeId,
        stations: stations,
      );
      if (lines.isEmpty) return const SizedBox.shrink();
      final theme = Theme.of(context);
      final red = shuttleDelayRed(context);
      return Padding(
        padding: padding,
        child: Container(
          key: const ValueKey('shuttle-live-summary'),
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(
            color: red.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: red.withValues(alpha: 0.2)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(Icons.directions_bus_rounded, size: 16, color: red),
                  const SizedBox(width: 6),
                  Text(
                    '지금 버스 · 이용자 제보',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: red,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              for (final line in lines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    line.text,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: line.strong
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: line.strong
                          ? theme.colorScheme.onSurface
                          : theme.hintColor,
                    ),
                  ),
                ),
              const SizedBox(height: 2),
              Text(
                kShuttleDelayFootnote,
                style: TextStyle(fontSize: 11, color: theme.hintColor),
              ),
            ],
          ),
        ),
      );
    });
  }
}
