// 셔틀버스 찾기(여정) 화면 아래 바.
// 타고 있으면 탑승 중 바, 승차 정류장에서 기다릴 시간대면 기다리는 중 바를 띄운다.
// 회차를 고르지 않고 "이 정류장에 이 노선 버스가 왔다 / 몇 분째 안 왔다"만 받는다.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/services/shuttle_delay_service.dart';
import 'package:hsro/features/shuttle/services/shuttle_report_location_checker.dart';
import 'package:hsro/features/shuttle/utils/shuttle_delay_logic.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_delay_widgets.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_quick_report.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_riding_bar.dart';

/// 여정 회차의 정류장 목록과 그 안의 승차·하차 위치. 못 찾으면 null.
typedef ShuttleJourneyStopsLoader =
    Future<(List<ScheduleStop>, int, int)?> Function(ShuttleJourney journey);

/// 여정 화면 `bottomNavigationBar`. 오늘이고 서버 스위치가 켜져 있을 때만 둔다.
class ShuttleJourneyBottomBar extends StatelessWidget {
  const ShuttleJourneyBottomBar({
    super.key,
    required this.service,
    required this.journeys,
    required this.stationId,
    required this.stationName,
    required this.loadStops,
    this.locationChecker,
  });

  final ShuttleDelayService service;
  final List<ShuttleJourney> journeys;

  /// 검색한 승차 정류장. 이름 표시에 쓰고, 회차에 승차 정류장이 없을 때 대신 쓴다.
  final int stationId;

  /// 정류장 ID → 짧은 이름
  final String Function(int stationId) stationName;
  final ShuttleJourneyStopsLoader loadStops;
  final ShuttleReportLocationChecker? locationChecker;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!service.enabled.value) return const SizedBox.shrink();
      if (service.ridingSession.value != null) {
        return ShuttleRidingBar(
          service: service,
          locationChecker: locationChecker,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        );
      }
      return ShuttleWaitingBar(
        service: service,
        journeys: journeys,
        stationId: stationId,
        stationName: stationName,
        loadStops: loadStops,
        locationChecker: locationChecker,
      );
    });
  }
}

enum _Step { idle, waited, route }

enum _Action { board, notYet, full }

/// 기다리는 중 바. 여정 회차 중 승차 예정 10분 전~30분 뒤인 회차가 있을 때만 보인다.
class ShuttleWaitingBar extends StatefulWidget {
  const ShuttleWaitingBar({
    super.key,
    required this.service,
    required this.journeys,
    required this.stationId,
    required this.stationName,
    required this.loadStops,
    this.locationChecker,
  });

  final ShuttleDelayService service;
  final List<ShuttleJourney> journeys;
  final int stationId;
  final String Function(int stationId) stationName;
  final ShuttleJourneyStopsLoader loadStops;
  final ShuttleReportLocationChecker? locationChecker;

  @override
  State<ShuttleWaitingBar> createState() => _ShuttleWaitingBarState();
}

class _ShuttleWaitingBarState extends State<ShuttleWaitingBar> {
  Timer? _ticker;
  _Step _step = _Step.idle;
  _Action? _action;
  _Action? _sending;
  bool _undoing = false;
  DateTime? _pressedAt;
  Future<ShuttleReportLocationResult>? _location;

  ShuttleDelayService get _service => widget.service;
  bool get _busy => _sending != null || _undoing;

  @override
  void initState() {
    super.initState();
    // 시간대·취소 가능 시간·"n분째"가 바뀌도록 가끔 다시 그린다.
    _ticker = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  void _reset() {
    _step = _Step.idle;
    _action = null;
    _pressedAt = null;
    _location = null;
  }

  // 버튼을 누르는 순간 위치 확인을 시작해 칩을 고르는 동안 끝나게 한다.
  void _begin(_Action action, ShuttleDelayReportMode mode) {
    _pressedAt = _service.deviceNow();
    _action = action;
    _location = checkShuttleReportLocation(
      context,
      stationIds: _stations(_waiting()).values.toSet().toList(),
      mode: mode,
      checker: widget.locationChecker,
    );
  }

  void _onBoard(List<int> routes) {
    if (_busy) return;
    HapticFeedback.lightImpact();
    _begin(_Action.board, ShuttleDelayReportMode.riding);
    if (routes.length > 1) {
      setState(() => _step = _Step.route);
      return;
    }
    unawaited(_board(routes.single));
  }

  void _onNotYet() {
    if (_busy) return;
    HapticFeedback.lightImpact();
    _begin(_Action.notYet, ShuttleDelayReportMode.waiting);
    setState(() => _step = _Step.waited);
  }

  void _onFull(List<int> routes) {
    if (_busy) return;
    _begin(_Action.full, ShuttleDelayReportMode.waiting);
    if (routes.length > 1) {
      setState(() => _step = _Step.route);
      return;
    }
    unawaited(_sendFull(routes.single));
  }

  void _onRoute(int routeId) {
    HapticFeedback.lightImpact();
    switch (_action) {
      case _Action.board:
        unawaited(_board(routeId));
      case _Action.full:
        unawaited(_sendFull(routeId));
      case _Action.notYet:
      case null:
        break;
    }
  }

  void _cancelStep() {
    HapticFeedback.lightImpact();
    setState(_reset);
  }

  /// 노선의 바 회차 중 승차 예정이 지금과 가장 가까운 회차
  ShuttleJourney? _nearestJourney(List<ShuttleJourney> waiting, int routeId) {
    final now = _service.now();
    ShuttleJourney? best;
    Duration? bestGap;
    for (final journey in waiting) {
      if (journey.routeId != routeId) continue;
      final boarding = journeyBoardingTime(
        journey,
        now,
        run: _service.delays[journey.scheduleId],
      );
      if (boarding == null) continue;
      final gap = boarding.difference(now).abs();
      if (bestGap == null || gap < bestGap) {
        best = journey;
        bestGap = gap;
      }
    }
    return best;
  }

  Future<void> _board(int routeId) async {
    final journey = _nearestJourney(_waiting(), routeId);
    if (journey == null) return setState(_reset);
    setState(() => _sending = _Action.board);
    final found = await widget.loadStops(journey);
    if (!mounted) return;
    if (found == null) {
      setState(() {
        _sending = null;
        _reset();
      });
      return;
    }
    final (stops, originIndex, destinationIndex) = found;
    final origin = stops[originIndex];
    final alighting = destinationIndex > originIndex ? destinationIndex : null;
    final label = journey.routeName.replaceAll(RegExp(r'\s'), '');
    if (originIndex == 0) {
      // 기점에서는 버스가 오는 게 아니라 떠난다. 출발은 탑승 중 바에서 받는다.
      _service.startRiding(
        routeId: journey.routeId,
        scheduleId: journey.scheduleId,
        stops: stops,
        boardingIndex: originIndex,
        alightingIndex: alighting,
        label: label,
        boardedAtOrigin: true,
      );
      _service.logEvent('shuttle_delay_quick_report', {
        'source': 'wait_bar',
        'type': 'BOARD_ORIGIN',
        'mode': ShuttleDelayReportMode.riding.code,
      });
    } else if (origin.stationId != null) {
      final result = await submitQuickShuttleReport(
        context,
        service: _service,
        routeIds: [journey.routeId],
        stationId: origin.stationId!,
        stopOrders: {journey.routeId: origin.stopOrder},
        type: ShuttleDelayReportType.arrived,
        mode: ShuttleDelayReportMode.riding,
        source: 'wait_bar',
        scheduleId: journey.scheduleId,
        pressedAt: _pressedAt,
        location: _location,
        successMessage: '탔다고 알렸어요. 내릴 때까지 정류장을 알려 주세요',
        acceptAlreadyReported: true,
      );
      if (result != null) {
        _service.startRiding(
          routeId: journey.routeId,
          scheduleId: journey.scheduleId,
          stops: stops,
          boardingIndex: originIndex,
          alightingIndex: alighting,
          label: label,
          boardReportId: result.clientReportId.isEmpty
              ? null
              : result.clientReportId,
        );
      }
    }
    if (!mounted) return;
    setState(() {
      _sending = null;
      _reset();
    });
  }

  Future<void> _sendNotYet(int waitedMinutes) async {
    HapticFeedback.lightImpact();
    final waiting = _waiting();
    final stations = _stations(waiting);
    if (stations.isEmpty) return setState(_reset);
    setState(() => _sending = _Action.notYet);
    // 노선마다 서는 정류장이 다를 수 있어(천안아산역 아캠·천캠방향) 정류장별로 보낸다.
    final routesByStation = <int, List<int>>{};
    stations.forEach(
      (routeId, stationId) =>
          routesByStation.putIfAbsent(stationId, () => []).add(routeId),
    );
    for (final MapEntry(key: stationId, value: routeIds)
        in routesByStation.entries) {
      if (!mounted) return;
      await submitQuickShuttleReport(
        context,
        service: _service,
        routeIds: routeIds,
        stationId: stationId,
        stopOrders: {
          for (final journey in waiting.reversed)
            if (routeIds.contains(journey.routeId))
              journey.routeId: journey.originStopOrder,
        },
        type: ShuttleDelayReportType.notYet,
        mode: ShuttleDelayReportMode.waiting,
        waitedMinutes: waitedMinutes,
        source: 'wait_bar',
        pressedAt: _pressedAt,
        location: _location,
        successMessage: '안 왔다고 알렸어요. 고마워요',
      );
    }
    if (!mounted) return;
    setState(() {
      _sending = null;
      _reset();
    });
  }

  Future<void> _sendFull(int routeId) async {
    final journey = _nearestJourney(_waiting(), routeId);
    setState(() => _sending = _Action.full);
    await submitQuickShuttleReport(
      context,
      service: _service,
      routeIds: [routeId],
      stationId: journey == null
          ? widget.stationId
          : journeyStationId(journey, widget.stationId),
      stopOrders: {if (journey != null) routeId: journey.originStopOrder},
      type: ShuttleDelayReportType.arrived,
      mode: ShuttleDelayReportMode.waiting,
      full: true,
      source: 'wait_bar',
      pressedAt: _pressedAt,
      location: _location,
      successMessage: '만차라 못 탔다고 알렸어요',
    );
    if (!mounted) return;
    setState(() {
      _sending = null;
      _reset();
    });
  }

  Future<void> _undo(MyShuttleDelayReport report) async {
    if (_busy || report.clientReportId == null) return;
    HapticFeedback.lightImpact();
    setState(() => _undoing = true);
    // 한 번 누른 "안 와요"가 정류장별로 나뉘어 갔으면 함께 취소한다.
    final ids = <String>{
      for (final item in _service.myReports)
        if (item.clientReportId case final id?)
          if (item.mode == report.mode &&
              item.type == report.type &&
              item.full == report.full &&
              item.reportedAt == report.reportedAt)
            id,
    };
    for (final id in ids) {
      if (!mounted) return;
      final ok = await withdrawQuickShuttleReport(
        context,
        service: _service,
        clientReportId: id,
      );
      if (!ok) break;
    }
    if (mounted) setState(() => _undoing = false);
  }

  List<ShuttleJourney> _waiting() =>
      waitingJourneys(widget.journeys, _service.now(), delays: _service.delays);

  /// 노선 → 그 노선이 서는 승차 정류장
  Map<int, int> _stations(List<ShuttleJourney> waiting) =>
      waitingRouteStations(waiting, widget.stationId);

  String _routeName(List<ShuttleJourney> waiting, int routeId) {
    final journey = waiting.firstWhere((item) => item.routeId == routeId);
    return journey.routeName.replaceAll(RegExp(r'\s'), '');
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      // 상태가 바뀌면 다시 그린다.
      _service.delays.length;
      _service.stopLive.length;
      _service.myReports.length;
      final now = _service.now();
      final waiting = _waiting();
      if (waiting.isEmpty) return const SizedBox.shrink();
      final routes = waitingRouteIds(waiting);
      final stations = _stations(waiting);
      final live = mergeStopLive(
        routes.map(
          (routeId) => _service.stopLiveFor(routeId, stations[routeId]),
        ),
      );
      DateTime? nextScheduled;
      for (final journey in waiting) {
        final boarding = journeyBoardingTime(
          journey,
          now,
          run: _service.delays[journey.scheduleId],
        );
        if (boarding == null || boarding.isBefore(now)) continue;
        if (nextScheduled == null || boarding.isBefore(nextScheduled)) {
          nextScheduled = boarding;
        }
      }
      final headline = stopLiveHeadline(
        live,
        now: now,
        stationName: widget.stationName,
        nextScheduled: nextScheduled,
      );
      final undoable = _service.undoableReport(
        where: (report) =>
            report.mode == ShuttleDelayReportMode.waiting &&
            stations[report.routeId] == report.stationId,
      );
      MyShuttleDelayReport? recentNotYet;
      for (final routeId in routes) {
        final report = recentRepeatReport(
          myReports: _service.myReports,
          routeId: routeId,
          stationId: stations[routeId]!,
          type: ShuttleDelayReportType.notYet,
          now: now,
        );
        if (report != null &&
            (recentNotYet == null ||
                report.reportedAt.isAfter(recentNotYet.reportedAt))) {
          recentNotYet = report;
        }
      }
      return SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: _buildCard(
                waiting: waiting,
                routes: routes,
                headline: headline,
                undoable: _step == _Step.idle ? undoable : null,
                recentNotYet: recentNotYet,
                canNotYet: canReportNotYet(
                  waiting,
                  now,
                  delays: _service.delays,
                ),
              ),
            ),
          ),
        ),
      );
    });
  }

  Widget _buildCard({
    required List<ShuttleJourney> waiting,
    required List<int> routes,
    required StopLiveLine? headline,
    required MyShuttleDelayReport? undoable,
    required MyShuttleDelayReport? recentNotYet,
    required bool canNotYet,
  }) {
    final theme = Theme.of(context);
    final red = shuttleDelayRed(context);
    final station = widget.stationName(widget.stationId);
    final headlineText = headline?.text ?? '셔틀을 기다리는 중';
    final headlineColor = headline?.strong ?? false
        ? theme.colorScheme.onSurface
        : theme.hintColor;

    final Widget actions;
    if (undoable != null) {
      actions = _buildSent(undoable);
    } else {
      actions = switch (_step) {
        _Step.idle => _buildButtons(routes, recentNotYet, canNotYet),
        _Step.waited => _buildChoices(
          title: '얼마나 기다렸어요?',
          choices: [
            for (final minutes in const [5, 10, 15])
              (
                key: 'waited-$minutes',
                label: minutes == 15 ? '15분 넘게' : '$minutes분째',
                onTap: () => _sendNotYet(minutes),
              ),
          ],
        ),
        _Step.route => _buildChoices(
          title: _action == _Action.board ? '어느 버스예요?' : '어느 버스였어요?',
          choices: [
            for (final routeId in routes)
              (
                key: 'route-$routeId',
                label: _routeName(waiting, routeId),
                onTap: () => _onRoute(routeId),
              ),
          ],
        ),
      };
    }

    return Container(
      key: const ValueKey('shuttle-waiting-bar'),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: theme.dividerColor.withValues(alpha: 0.6)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  Icon(Icons.directions_bus_rounded, size: 18, color: red),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: station,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                          TextSpan(
                            text: ' · $headlineText',
                            style: TextStyle(
                              color: headlineColor,
                              fontWeight: headline?.strong ?? false
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                      key: const ValueKey('waiting-bar-headline'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, height: 1.35),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          actions,
        ],
      ),
    );
  }

  Widget _buildButtons(
    List<int> routes,
    MyShuttleDelayReport? recentNotYet,
    bool canNotYet,
  ) {
    final theme = Theme.of(context);
    final String notYetLabel;
    final VoidCallback? onNotYet;
    if (recentNotYet != null) {
      notYetLabel = '제보함 ${formatClock(recentNotYet.reportedAt)}';
      onNotYet = null;
    } else {
      notYetLabel = '안 와요';
      onNotYet = _busy || !canNotYet ? null : _onNotYet;
    }
    return Row(
      children: [
        Expanded(
          child: ShuttleQuickReportButton(
            key: const ValueKey('waiting-bar-board'),
            label: '탔어요',
            semanticLabel: '버스 탔어요',
            primary: true,
            loading: _sending == _Action.board,
            onPressed: _busy ? null : () => _onBoard(routes),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: ShuttleQuickReportButton(
            key: const ValueKey('waiting-bar-not-yet'),
            label: notYetLabel,
            semanticLabel: recentNotYet != null
                ? '안 왔다고 ${formatClock(recentNotYet.reportedAt)}에 제보했어요'
                : canNotYet
                ? '버스가 안 와요'
                : '예정 시각이 지나면 안 왔다고 알릴 수 있어요',
            loading: _sending == _Action.notYet,
            onPressed: onNotYet,
          ),
        ),
        PopupMenuButton<String>(
          key: const ValueKey('waiting-bar-more'),
          tooltip: '다른 제보',
          enabled: !_busy,
          icon: Icon(Icons.more_horiz_rounded, color: theme.hintColor),
          onSelected: (value) {
            if (value == 'full') _onFull(routes);
          },
          itemBuilder: (context) => const [
            PopupMenuItem(
              key: ValueKey('waiting-bar-full'),
              value: 'full',
              child: Text('만차라 못 탔어요'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildChoices({
    required String title,
    required List<({String key, String label, VoidCallback onTap})> choices,
  }) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: TextStyle(fontSize: 12, color: theme.hintColor),
              ),
              const SizedBox(height: 4),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final choice in choices) ...[
                      ShuttleQuickReportButton(
                        key: ValueKey('waiting-bar-${choice.key}'),
                        label: choice.label,
                        loading: false,
                        onPressed: _busy ? null : choice.onTap,
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.all(12),
            child: SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator.adaptive(strokeWidth: 2),
            ),
          )
        else
          IconButton(
            key: const ValueKey('waiting-bar-cancel-step'),
            tooltip: '닫기',
            onPressed: _cancelStep,
            icon: Icon(Icons.close_rounded, size: 20, color: theme.hintColor),
          ),
      ],
    );
  }

  Widget _buildSent(MyShuttleDelayReport report) {
    final theme = Theme.of(context);
    final what = switch (report) {
      MyShuttleDelayReport(full: true) => '만차라 못 탔다고 알렸어요',
      MyShuttleDelayReport(type: ShuttleDelayReportType.notYet) => '안 왔다고 알렸어요',
      _ => '알렸어요',
    };
    final pending =
        report.clientReportId != null &&
        _service.isPending(report.clientReportId!);
    return Row(
      key: const ValueKey('waiting-bar-sent'),
      children: [
        Icon(
          pending ? Icons.cloud_off_rounded : Icons.check_circle_rounded,
          size: 18,
          color: theme.hintColor,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            '$what · ${formatClock(report.reportedAt)}${pending ? ' · 보내는 중' : ''}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, color: theme.colorScheme.onSurface),
          ),
        ),
        TextButton(
          key: const ValueKey('waiting-bar-undo'),
          onPressed: _busy ? null : () => _undo(report),
          style: TextButton.styleFrom(minimumSize: const Size(48, 44)),
          child: _undoing
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator.adaptive(strokeWidth: 2),
                )
              : const Text(
                  '취소',
                  semanticsLabel: '방금 제보 취소',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
        ),
      ],
    );
  }
}
