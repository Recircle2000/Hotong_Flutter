// "탑승 중" 바. 화면 아래에 두 줄로 다음 정류장을 띄우고 한 번에 제보한다.
// 홈과 셔틀버스 찾기(여정) 화면 아래에 둔다.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/services/shuttle_delay_service.dart';
import 'package:hsro/features/shuttle/services/shuttle_report_location_checker.dart';
import 'package:hsro/features/shuttle/utils/shuttle_delay_logic.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_delay_widgets.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_quick_report.dart';

class ShuttleRidingBar extends StatefulWidget {
  const ShuttleRidingBar({
    super.key,
    this.padding = EdgeInsets.zero,
    this.service,
    this.locationChecker,
  });

  final EdgeInsetsGeometry padding;
  final ShuttleDelayService? service;

  /// 테스트에서 위치 확인을 바꿔 끼운다.
  final ShuttleReportLocationChecker? locationChecker;

  @override
  State<ShuttleRidingBar> createState() => _ShuttleRidingBarState();
}

/// 정류장 하나에 대한 탑승 중 제보 버튼 문구
String ridingPassedLabel({
  required bool departure,
  required bool alighting,
  required bool skipProne,
}) {
  if (departure) return '출발했어요';
  if (alighting) return '도착했어요';
  if (skipProne) return '섰어요';
  return '지났어요';
}

typedef _StopInfo = ({
  String name,
  bool isAlighting,
  bool isDeparture,
  String timeLabel,
});

class _ShuttleRidingBarState extends State<ShuttleRidingBar> {
  ShuttleDelayService? _service;
  Worker? _sessionWorker;
  Timer? _ticker;
  bool _polling = false;

  /// 보내는 중. 보내는 동안 다른 버튼은 막는다.
  ShuttleDelayReportType? _sending;
  bool _undoing = false;

  bool get _busy => _sending != null || _undoing;

  @override
  void initState() {
    super.initState();
    _service =
        widget.service ??
        (Get.isRegistered<ShuttleDelayService>()
            ? Get.find<ShuttleDelayService>()
            : null);
    final service = _service;
    if (service != null) {
      _sessionWorker = ever(service.ridingSession, (_) => _syncPolling());
      _syncPolling();
    }
    // 하차 시각과 취소 가능 시간이 지나면 저절로 바뀌도록 가끔 다시 그린다.
    _ticker = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) setState(() {});
    });
  }

  // 타고 있는 동안만 지연 상태를 받는다. 홈처럼 늘 떠 있는 화면에서 불필요한 요청을 막는다.
  void _syncPolling() {
    final service = _service;
    if (service == null) return;
    final shouldPoll = service.ridingSession.value != null;
    if (shouldPoll == _polling) return;
    _polling = shouldPoll;
    if (shouldPoll) {
      service.startPolling();
    } else {
      service.stopPolling();
    }
  }

  @override
  void dispose() {
    _sessionWorker?.dispose();
    _ticker?.cancel();
    if (_polling) _service?.stopPolling();
    super.dispose();
  }

  String _shortName(String raw) =>
      raw.replaceFirst(RegExp(r'\s*\[.*\]\s*$'), '');

  int? _nextIndex(ShuttleDelayService service, ShuttleRidingSession session) =>
      ridingNextStopIndex(
        stops: session.stops,
        boardingIndex: session.boardingIndex,
        alightingIndex: session.alightingIndex,
        routeId: session.routeId,
        scheduleId: session.scheduleId,
        myReports: service.myReports,
        since: session.startedAt,
        boardedAtOrigin: session.boardedAtOrigin,
      );

  bool _isSkipProne(
    ShuttleDelayService service,
    ShuttleRidingSession session,
    int index,
  ) =>
      index > session.boardingIndex &&
      service.isSkipProne(
        routeId: session.routeId,
        stationId: session.stops[index].stationId,
      );

  /// [index] 정류장을 지났다([ShuttleDelayReportType.arrived])거나
  /// 만차로 안 서고 지나갔다([ShuttleDelayReportType.passedBy])고 알린다.
  Future<void> _report(
    ShuttleDelayService service,
    ShuttleRidingSession session,
    int index,
    ShuttleDelayReportType type, {
    String source = 'riding_bar',
  }) async {
    final stop = session.stops[index];
    final stationId = stop.stationId;
    if (_busy || stationId == null) return;
    HapticFeedback.lightImpact();
    final pressedAt = service.deviceNow();
    setState(() => _sending = type);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final skipped = type == ShuttleDelayReportType.passedBy;
    // 안 서고 지나가면 그 정류장에 가까이 가지 않을 수 있어 방금 떠난 정류장 근처도 받는다.
    final previousId = index > 0 ? session.stops[index - 1].stationId : null;
    final nearIds = [if (skipped && previousId != null) previousId, stationId];
    final result = await submitQuickShuttleReport(
      context,
      service: service,
      routeIds: [session.routeId],
      stationId: stationId,
      stopOrders: {session.routeId: stop.stopOrder},
      type: type,
      mode: ShuttleDelayReportMode.riding,
      source: source,
      scheduleId: session.scheduleId,
      pressedAt: pressedAt,
      location: checkShuttleReportLocation(
        context,
        stationIds: nearIds,
        mode: ShuttleDelayReportMode.riding,
        checker: widget.locationChecker,
      ),
    );
    if (!mounted) return;
    setState(() => _sending = null);
    if (result != null && _nextIndex(service, session) == null) {
      service.endRiding();
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('하차 정류장까지 알려줘서 고마워요'),
            behavior: SnackBarBehavior.floating,
          ),
        );
    }
  }

  Future<void> _undo(
    ShuttleDelayService service,
    MyShuttleDelayReport report,
  ) async {
    final id = report.clientReportId;
    if (_busy || id == null) return;
    HapticFeedback.lightImpact();
    setState(() => _undoing = true);
    final boarding = service.ridingSession.value?.boardReportId == id;
    await withdrawQuickShuttleReport(
      context,
      service: service,
      clientReportId: id,
      message: boarding ? '탔다는 제보를 취소했어요' : '취소했어요',
    );
    if (mounted) setState(() => _undoing = false);
  }

  void _end(ShuttleDelayService service) {
    HapticFeedback.lightImpact();
    service.endRiding();
  }

  /// 내 마지막 탑승 중 제보. 2분 안이면 닫기 대신 "취소"를 보여 준다.
  MyShuttleDelayReport? _undoable(
    ShuttleDelayService service,
    ShuttleRidingSession session,
  ) => service.undoableReport(
    where: (report) =>
        report.mode == ShuttleDelayReportMode.riding &&
        report.routeId == session.routeId &&
        !report.reportedAt.isBefore(session.startedAt),
  );

  _StopInfo _stopInfo(
    ShuttleDelayService service,
    ShuttleRidingSession session,
    int index,
  ) {
    final stop = session.stops[index];
    final departure = index == session.boardingIndex;
    final lastPassed = ridingLastPassed(
      stops: session.stops,
      boardingIndex: session.boardingIndex,
      alightingIndex: session.alightingIndex,
      routeId: session.routeId,
      scheduleId: session.scheduleId,
      myReports: service.myReports,
      since: session.startedAt,
    );
    return (
      name: _shortName(stop.stationName),
      isAlighting: index == session.alightingIndex,
      isDeparture: departure,
      timeLabel: ridingEtaLabel(
        stops: session.stops,
        nextIndex: index,
        lastPassed: lastPassed,
        departure: departure,
      ),
    );
  }

  Future<void> _openPicker(
    ShuttleDelayService service,
    ShuttleRidingSession session,
    int nextIndex,
  ) async {
    HapticFeedback.lightImpact();
    final picked = await showModalBottomSheet<(int, ShuttleDelayReportType)>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheetContext) => _RidingStopPicker(
        session: session,
        fromIndex: nextIndex,
        infoFor: (index) => _stopInfo(service, session, index),
        skipProneAt: (index) => _isSkipProne(service, session, index),
      ),
    );
    if (picked == null || !mounted) return;
    await _report(
      service,
      session,
      picked.$1,
      picked.$2,
      source: 'riding_picker',
    );
  }

  @override
  Widget build(BuildContext context) {
    final service = _service;
    if (service == null) return const SizedBox.shrink();
    return Obx(() {
      final session = service.ridingSession.value;
      // 제보·지연이 바뀌면 다음 정류장과 예상 시각을 다시 계산한다.
      service.myReports.length;
      service.delays.length;
      service.skipProneStops.length;
      if (session == null || !service.enabled.value) {
        return const SizedBox.shrink();
      }
      final now = service.now();
      final run = service.delays[session.scheduleId];
      final over = isRidingSessionOver(
        sessionDate: session.date,
        today: service.today,
        now: now,
        alightingTime: session.alightingStop.arrivalTime,
        run: run,
        alightingStopOrder: session.alightingStop.stopOrder,
      );
      final nextIndex = _nextIndex(service, session);
      if (over || nextIndex == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (service.ridingSession.value == session) service.endRiding();
        });
        return const SizedBox.shrink();
      }
      return SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 12),
        child: Padding(
          padding: widget.padding,
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: _buildBar(service, session, nextIndex),
            ),
          ),
        ),
      );
    });
  }

  Widget _buildBar(
    ShuttleDelayService service,
    ShuttleRidingSession session,
    int nextIndex,
  ) {
    final theme = Theme.of(context);
    final red = shuttleDelayRed(context);
    final info = _stopInfo(service, session, nextIndex);
    // 다음 정류장이 만차 직행이 잦은 곳이면 "섰어요 / 안 섰어요"로 나눠 받는다.
    // 안 선 정류장을 "지났어요"로 받으면 오지 않을 버스가 그 정류장에 온 것으로 기록된다.
    final skipProne = _isSkipProne(service, session, nextIndex);
    final title = info.isDeparture
        ? '${info.name} 출발 전'
        : '다음 ${info.name}${info.isAlighting ? ' (하차)' : ''}';
    final runLabel = session.label == null ? '' : ' ${session.label}';
    final undoable = _undoable(service, session);
    final passedLabel = ridingPassedLabel(
      departure: info.isDeparture,
      alighting: info.isAlighting,
      skipProne: skipProne,
    );
    const radius = Radius.circular(16);

    return Container(
      key: const ValueKey('shuttle-riding-bar'),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: const BorderRadius.all(radius),
        border: Border.all(color: red.withValues(alpha: 0.35)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Row(
          children: [
            Expanded(
              child: InkWell(
                key: const ValueKey('riding-bar-more'),
                borderRadius: const BorderRadius.horizontal(left: radius),
                onTap: _busy
                    ? null
                    : () => _openPicker(service, session, nextIndex),
                child: Semantics(
                  label: '탑승 중$runLabel, $title, ${info.timeLabel}',
                  hint: '눌러서 남은 정류장 고르기',
                  excludeSemantics: true,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 10, 2, 10),
                    child: Row(
                      children: [
                        Icon(
                          Icons.directions_bus_rounded,
                          size: 20,
                          color: red,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: theme.colorScheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text.rich(
                                TextSpan(
                                  children: [
                                    TextSpan(
                                      text: '탑승 중',
                                      style: TextStyle(
                                        color: red,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    TextSpan(text: ' · ${info.timeLabel}'),
                                  ],
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.hintColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: theme.hintColor,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            ShuttleQuickReportButton(
              key: const ValueKey('riding-bar-passed'),
              label: passedLabel,
              semanticLabel: '${info.name} $passedLabel',
              primary: true,
              loading: _sending == ShuttleDelayReportType.arrived,
              onPressed: _busy
                  ? null
                  : () => _report(
                      service,
                      session,
                      nextIndex,
                      ShuttleDelayReportType.arrived,
                    ),
            ),
            if (skipProne) ...[
              const SizedBox(width: 6),
              ShuttleQuickReportButton(
                key: const ValueKey('riding-bar-skipped'),
                label: '안 섰어요',
                semanticLabel: '${info.name}에 안 서고 지나갔어요',
                loading: _sending == ShuttleDelayReportType.passedBy,
                onPressed: _busy
                    ? null
                    : () => _report(
                        service,
                        session,
                        nextIndex,
                        ShuttleDelayReportType.passedBy,
                      ),
              ),
            ],
            if (undoable != null)
              TextButton(
                key: const ValueKey('riding-bar-undo'),
                onPressed: _busy ? null : () => _undo(service, undoable),
                style: TextButton.styleFrom(
                  foregroundColor: theme.hintColor,
                  minimumSize: const Size(48, 44),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: _undoing
                    ? const SizedBox.square(
                        dimension: 16,
                        child: CircularProgressIndicator.adaptive(
                          strokeWidth: 2,
                        ),
                      )
                    : const Text(
                        '취소',
                        semanticsLabel: '방금 제보 취소',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
              )
            else
              IconButton(
                key: const ValueKey('riding-bar-close'),
                tooltip: '탑승 중 끝내기',
                onPressed: _busy ? null : () => _end(service),
                icon: Icon(
                  Icons.close_rounded,
                  size: 20,
                  color: theme.hintColor,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 남은 정류장 고르기. 못 누르고 지나친 정류장을 건너뛰어 알린다.
/// 고른 정류장과 제보 종류를 돌려준다.
class _RidingStopPicker extends StatelessWidget {
  const _RidingStopPicker({
    required this.session,
    required this.fromIndex,
    required this.infoFor,
    required this.skipProneAt,
  });

  final ShuttleRidingSession session;
  final int fromIndex;
  final _StopInfo Function(int index) infoFor;
  final bool Function(int index) skipProneAt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final indexes = [
      for (var index = fromIndex; index <= session.alightingIndex; index++)
        index,
    ];
    void pick(int index, ShuttleDelayReportType type) =>
        Navigator.of(context).pop((index, type));
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text(
                session.label == null
                    ? '지금 어디쯤이에요?'
                    : '${session.label} · 지금 어디쯤이에요?',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text(
                '방금 지난 정류장을 누르면 그 앞 정류장은 건너뛰어요',
                style: TextStyle(fontSize: 13, color: theme.hintColor),
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: indexes.length,
                itemBuilder: (context, position) {
                  final index = indexes[position];
                  final info = infoFor(index);
                  final skipProne = skipProneAt(index);
                  final label = ridingPassedLabel(
                    departure: info.isDeparture,
                    alighting: info.isAlighting,
                    skipProne: skipProne,
                  );
                  return Padding(
                    key: ValueKey('riding-picker-$index'),
                    padding: const EdgeInsets.fromLTRB(20, 6, 16, 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${info.name}${info.isAlighting ? ' (하차)' : ''}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                info.timeLabel,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: theme.hintColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                        ShuttleQuickReportButton(
                          key: ValueKey('riding-picker-passed-$index'),
                          label: label,
                          semanticLabel: '${info.name} $label',
                          primary: position == 0,
                          onPressed: () =>
                              pick(index, ShuttleDelayReportType.arrived),
                        ),
                        if (skipProne) ...[
                          const SizedBox(width: 6),
                          ShuttleQuickReportButton(
                            label: '안 섰어요',
                            semanticLabel: '${info.name}에 안 서고 지나갔어요',
                            onPressed: () =>
                                pick(index, ShuttleDelayReportType.passedBy),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
