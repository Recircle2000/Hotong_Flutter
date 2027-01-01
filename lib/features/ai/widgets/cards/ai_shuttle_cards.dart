import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hsro/app/theme/upcoming_departure_colors.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/ai/widgets/ai_chat_surface.dart';
import 'package:hsro/features/ai/widgets/cards/ai_card_parts.dart';
import 'package:hsro/features/shuttle/view/naver_map_station_detail_view.dart';
import 'package:hsro/features/shuttle/view/shuttle_journey_result_view.dart';
import 'package:hsro/features/shuttle/view/shuttle_route_selection_view.dart';
import 'package:hsro/features/shuttle/view/shuttle_station_map_view.dart';
import 'package:hsro/features/shuttle/viewmodel/shuttle_viewmodel.dart';
import 'package:intl/intl.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

class AiShuttleJourneyCardWidget extends StatefulWidget {
  const AiShuttleJourneyCardWidget({
    super.key,
    required this.card,
    required this.onReverse,
  });

  final AiShuttleJourneyCard card;
  final Future<void> Function() onReverse;

  @override
  State<AiShuttleJourneyCardWidget> createState() =>
      _ShuttleJourneyCardWidgetState();
}

class _ShuttleJourneyCardWidgetState extends State<AiShuttleJourneyCardWidget> {
  bool _isReversing = false;
  bool _isOpening = false;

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

  String _resolveIsoDate(String dateLabel) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (dateLabel.startsWith('오늘')) {
      return DateFormat('yyyy-MM-dd').format(today);
    }
    if (dateLabel.startsWith('내일')) {
      return DateFormat('yyyy-MM-dd').format(today.add(const Duration(days: 1)));
    }
    final match = RegExp(r'(\d{1,2})월\s*(\d{1,2})일').firstMatch(dateLabel);
    if (match != null) {
      final month = int.parse(match.group(1)!);
      final day = int.parse(match.group(2)!);
      var target = DateTime(today.year, month, day);
      if (target.difference(today).inDays < -30) {
        target = DateTime(today.year + 1, month, day);
      }
      return DateFormat('yyyy-MM-dd').format(target);
    }
    return DateFormat('yyyy-MM-dd').format(today);
  }

  Future<void> _handleOpenTimetable() async {
    if (_isOpening) return;
    HapticFeedback.selectionClick();
    setState(() => _isOpening = true);
    try {
      final viewModel = Get.isRegistered<ShuttleViewModel>()
          ? Get.find<ShuttleViewModel>()
          : Get.put(ShuttleViewModel());
      if (viewModel.stations.isEmpty) {
        await viewModel.fetchStations();
      }
      final card = widget.card;
      final originCandidates = viewModel.stationsForLogicalName(card.origin);
      final destCandidates = viewModel.stationsForLogicalName(card.destination);
      if (originCandidates.isNotEmpty && destCandidates.isNotEmpty) {
        viewModel.selectDate(_resolveIsoDate(card.dateLabel));
        await viewModel.selectOriginStation(originCandidates.first);
        await viewModel.selectDestinationStation(destCandidates.first);
        final result = await viewModel.searchJourneys();
        if (!mounted) return;
        if (result != null) {
          Get.to(() => ShuttleJourneyResultView(initialResult: result));
          return;
        }
      }
      if (!mounted) return;
      Get.to(() => const ShuttleRouteSelectionView());
    } finally {
      if (mounted) setState(() => _isOpening = false);
    }
  }

  AiMiniBadge? _badgeFor(int index) {
    final card = widget.card;
    if (card.journeys[index].isLastBus) {
      return const AiMiniBadge(label: '막차', isAlert: true);
    }
    if (index != 0) return null;
    if (card.intent == ShuttleQueryIntent.first) {
      return const AiMiniBadge(label: '첫차');
    }
    if (card.intent == ShuttleQueryIntent.arriveBy &&
        card.journeys.length > 1) {
      return const AiMiniBadge(label: '추천');
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final journeys = card.journeys.take(4).toList();
    final hasExtraMatches =
        card.matchingCount != null && card.matchingCount! > journeys.length;
    final footerParts = <String>[
      if (card.totalCount == 0) ...[
        // 운행이 없는 날에는 '시간표 · 총 0편' 대신 운행 구분만 적는다.
        if (card.scheduleType.isNotEmpty) card.scheduleType,
      ] else ...[
        if (card.scheduleType.isNotEmpty) '${card.scheduleType} 시간표',
        if (card.afterTime != null && card.afterTime!.isNotEmpty)
          hasExtraMatches
              ? '${card.afterTime} 이후 ${card.matchingCount}편'
              : '${card.afterTime} 이후'
        else if (hasExtraMatches && card.matchingCount! < card.totalCount)
          '남은 ${card.matchingCount}편',
        '총 ${card.totalCount}편',
      ],
      if (card.arriveBy != null && card.arriveBy!.isNotEmpty)
        '${card.arriveBy} 이전 도착',
      if (card.lastDeparture != null && card.lastDeparture!.isNotEmpty)
        '막차 ${card.lastDeparture}',
    ];
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final swapDuration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 280);

    return AiCardShell(
      onTap: _handleOpenTimetable,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AiCardHeader(
            icon: PhosphorIconsRegular.van,
            color: aiShuttleColor(context),
            label: '셔틀 · ${card.dateLabel}',
            trailing: Tooltip(
              message: '출발·도착 바꾸기',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _handleReverse,
                child: Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AiChatSurface.inset(context),
                    shape: BoxShape.circle,
                  ),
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
                          size: 16,
                          color: secondaryColor,
                        ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          // 카드 틀은 그대로 두고 노선과 시간만 겹쳐 바꾸며, 높이도 이어서 변한다.
          AnimatedSize(
            duration: swapDuration,
            curve: Curves.easeInOutCubic,
            alignment: Alignment.topCenter,
            child: AnimatedSwitcher(
              duration: swapDuration,
              switchInCurve: const Interval(0.35, 1, curve: Curves.easeOut),
              switchOutCurve: const Interval(0.5, 1, curve: Curves.easeIn),
              layoutBuilder: (currentChild, previousChildren) => Stack(
                children: [
                  for (final previous in previousChildren)
                    Positioned(top: 0, left: 0, right: 0, child: previous),
                  if (currentChild != null) currentChild,
                ],
              ),
              child: SizedBox(
                key: ValueKey('${card.origin}>${card.destination}'),
                width: double.infinity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AiCardTitle('${card.origin} → ${card.destination}'),
                    const SizedBox(height: 12),
                    if (card.previousJourney case final prev?) ...[
                      AiTransitRow(
                        lead: prev.departureTime,
                        label: '${prev.arrivalTime} 도착',
                        badge: const AiMiniBadge(label: '직전 셔틀'),
                        trailing:
                            aiMinutesLeftLabel(prev.minutesLeft) ??
                            '약 ${prev.durationMinutes}분',
                        isMuted: true,
                      ),
                      const SizedBox(height: 6),
                    ],
                    if (journeys.isEmpty)
                      AiCardMessage(
                        card.lastDeparture == null
                            ? '직통 운행 편이 없어요'
                            : (card.arriveBy != null
                                  ? '${card.arriveBy} 이전에 도착하는 편이 없어요'
                                  : '조건에 맞는 편이 없어요 (막차 ${card.lastDeparture})'),
                      )
                    else
                      for (final (i, item) in journeys.indexed) ...[
                        if (i > 0) SizedBox(height: i == 1 ? 6 : 10),
                        AiTransitRow(
                          lead: item.departureTime,
                          label: '${item.arrivalTime} 도착',
                          badge: _badgeFor(i),
                          trailing:
                              aiMinutesLeftLabel(item.minutesLeft) ??
                              '약 ${item.durationMinutes}분',
                          trailingColor: i == 0 && item.minutesLeft != null
                              ? UpcomingDepartureColors.title(context)
                              : null,
                          isHighlighted: i == 0,
                        ),
                      ],
                    if (footerParts.isNotEmpty)
                      AiCardFooter(footerParts.join(' · ')),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class AiShuttleDeparturesCardWidget extends StatelessWidget {
  const AiShuttleDeparturesCardWidget({super.key, required this.card});

  final AiShuttleDeparturesCard card;

  @override
  Widget build(BuildContext context) {
    final hasAfterTime = card.afterTime != null && card.afterTime!.isNotEmpty;
    final footerParts = <String>[
      if (card.totalCount == 0) ...[
        if (card.scheduleType.isNotEmpty) card.scheduleType,
      ] else ...[
        if (card.scheduleType.isNotEmpty) '${card.scheduleType} 시간표',
        '총 ${card.totalCount}편',
      ],
      if (card.lastDeparture != null) '막차 ${card.lastDeparture}',
    ];

    return AiCardShell(
      onTap: () => Get.to(() => const ShuttleRouteSelectionView()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AiCardHeader(
            icon: PhosphorIconsRegular.van,
            color: aiShuttleColor(context),
            label: '셔틀 · ${card.dateLabel}',
          ),
          const SizedBox(height: 4),
          AiCardTitle(
            '${card.campus}캠퍼스 출발${hasAfterTime ? ' · ${card.afterTime} 이후' : ''}',
          ),
          const SizedBox(height: 12),
          if (card.previousDeparture case final prev?) ...[
            AiTransitRow(
              lead: prev.departureTime,
              label: prev.routeName,
              badge: const AiMiniBadge(label: '직전 셔틀'),
              trailing: aiMinutesLeftLabel(prev.minutesLeft),
              isMuted: true,
            ),
            const SizedBox(height: 6),
          ],
          if (card.departures.isEmpty)
            AiCardMessage(
              card.lastDeparture == null
                  ? '운행 예정인 셔틀이 없어요'
                  : '해당 시간에 출발하는 셔틀이 없어요 (막차 ${card.lastDeparture})',
            )
          else
            for (final (i, item) in card.departures.take(4).indexed) ...[
              if (i > 0) SizedBox(height: i == 1 ? 6 : 10),
              AiTransitRow(
                lead: item.departureTime,
                label: item.routeName,
                badge: item.isLastBus
                    ? const AiMiniBadge(label: '막차', isAlert: true)
                    : null,
                trailing: aiMinutesLeftLabel(item.minutesLeft),
                trailingColor: i == 0
                    ? UpcomingDepartureColors.title(context)
                    : null,
                isHighlighted: i == 0,
              ),
            ],
          if (footerParts.isNotEmpty) AiCardFooter(footerParts.join(' · ')),
        ],
      ),
    );
  }
}

class AiShuttleStationsCardWidget extends StatefulWidget {
  const AiShuttleStationsCardWidget({super.key, required this.card});

  final AiShuttleStationsCard card;

  @override
  State<AiShuttleStationsCardWidget> createState() =>
      _ShuttleStationsCardWidgetState();
}

class _ShuttleStationsCardWidgetState
    extends State<AiShuttleStationsCardWidget> {
  static const int _initialVisibleCount = 5;
  bool _expanded = false;

  void _ensureShuttleViewModel() {
    if (!Get.isRegistered<ShuttleViewModel>()) {
      Get.put(ShuttleViewModel());
    }
  }

  void _openStationDetail(int stationId) {
    if (stationId <= 0) return;
    HapticFeedback.lightImpact();
    _ensureShuttleViewModel();
    Get.to(() => NaverMapStationDetailView(stationId: stationId));
  }

  void _openAllStationsMap() {
    HapticFeedback.lightImpact();
    _ensureShuttleViewModel();
    Get.to(() => const ShuttleStationMapView());
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    if (card.stations.length == 1) return _buildSingle(card.stations.first);

    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final total = card.totalCount ?? card.stations.length;
    final hasMore = card.stations.length > _initialVisibleCount;
    final hiddenCount = card.stations.length - _initialVisibleCount;
    final visibleStations = hasMore && !_expanded
        ? card.stations.take(_initialVisibleCount)
        : card.stations;

    return AiCardShell(
      bottomPadding: hasMore ? 16 : 6,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _openAllStationsMap,
            child: AiCardHeader(
              icon: PhosphorIconsRegular.mapPin,
              color: aiShuttleColor(context),
              label: '셔틀 정류장 위치 · $total곳',
              trailing: const AiCaret(label: '지도 보기'),
            ),
          ),
          for (final (i, station) in visibleStations.indexed) ...[
            if (i > 0) const AiRowDivider(),
            AiListRow(
              title: station.name,
              subtitle: station.description?.trim().isNotEmpty == true
                  ? station.description
                  : null,
              onTap: () => _openStationDetail(station.id),
            ),
          ],
          if (hasMore) ...[
            const AiRowDivider(),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _expanded = !_expanded);
              },
              child: Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      _expanded ? '접기' : '정류장 $hiddenCount곳 더 보기',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: secondaryColor,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _expanded
                          ? PhosphorIconsRegular.caretUp
                          : PhosphorIconsRegular.caretDown,
                      size: 14,
                      color: secondaryColor,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSingle(AiShuttleStationItem station) {
    return AiCardShell(
      onTap: station.id > 0 ? () => _openStationDetail(station.id) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AiCardHeader(
            icon: PhosphorIconsRegular.mapPin,
            color: aiShuttleColor(context),
            label: '셔틀 정류장 위치',
            trailing: station.id > 0
                ? const AiCaret(label: '지도 보기')
                : const SizedBox.shrink(),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AiCardTitle(station.name),
                    const SizedBox(height: 6),
                    AiCardMessage(
                      station.description?.trim().isNotEmpty == true
                          ? station.description!
                          : '탭하면 지도에서 정확한 탑승 위치를 확인할 수 있어요.',
                    ),
                  ],
                ),
              ),
              if (station.imageUrl?.trim().isNotEmpty == true) ...[
                const SizedBox(width: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: Image.network(
                    station.imageUrl!,
                    width: 68,
                    height: 68,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
