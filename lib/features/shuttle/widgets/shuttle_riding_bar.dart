// "탑승 중" 바. 타고 있는 회차의 다음 정류장을 한 번에 제보한다.
// 여정 화면은 위쪽에 펼친 모양, 홈은 아래쪽에 두 줄짜리 [compact] 모양으로 둔다.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/services/shuttle_delay_service.dart';
import 'package:hsro/features/shuttle/services/shuttle_report_location_checker.dart';
import 'package:hsro/features/shuttle/utils/shuttle_delay_logic.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_delay_report_sheet.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_delay_widgets.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_quick_report.dart';

class ShuttleRidingBar extends StatefulWidget {
  const ShuttleRidingBar({
    super.key,
    this.padding = EdgeInsets.zero,
    this.service,
    this.compact = false,
    this.locationChecker,
  });

  final EdgeInsetsGeometry padding;
  final ShuttleDelayService? service;

  /// 화면 아래에 띄우는 두 줄짜리 모양. 하단 안전 영역을 비우고,
  /// 폴더블처럼 넓은 화면에서는 가운데에 폭을 줄여 둔다.
  final bool compact;

  /// 테스트에서 위치 확인을 바꿔 끼운다.
  final ShuttleReportLocationChecker? locationChecker;

  @override
  State<ShuttleRidingBar> createState() => _ShuttleRidingBarState();
}

class _ShuttleRidingBarState extends State<ShuttleRidingBar> {
  ShuttleDelayService? _service;
  Worker? _sessionWorker;
  Timer? _ticker;
  bool _polling = false;

  /// 보내는 중인 제보 종류. 보내는 동안 다른 버튼은 막는다.
  ShuttleDelayReportType? _sending;

  bool get _busy => _sending != null;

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
    // 하차 시각이 지나면 저절로 사라지도록 가끔 다시 그린다.
    _ticker = Timer.periodic(const Duration(seconds: 30), (_) {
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

  String _short(String time) => time.length > 5 ? time.substring(0, 5) : time;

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
      );

  String? _scheduleLabel(ShuttleRidingSession session, int scheduleId) =>
      scheduleId == session.scheduleId && session.stops.isNotEmpty
      ? _short(session.stops.first.arrivalTime)
      : null;

  /// 다음 정류장을 지났다([ShuttleDelayReportType.arrived])거나
  /// 만차로 안 서고 지나갔다([ShuttleDelayReportType.passedBy])고 알린다.
  Future<void> _report(
    ShuttleDelayService service,
    ShuttleRidingSession session,
    int nextIndex,
    ShuttleDelayReportType type,
  ) async {
    if (_busy) return;
    HapticFeedback.lightImpact();
    setState(() => _sending = type);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final stop = session.stops[nextIndex];
    final skipped = type == ShuttleDelayReportType.passedBy;
    final sent = await submitQuickShuttleReport(
      context,
      service: service,
      routeId: session.routeId,
      scheduleId: session.scheduleId,
      stop: stop,
      type: type,
      mode: ShuttleDelayReportMode.riding,
      source: 'riding_bar',
      scheduleLabel: (id) => _scheduleLabel(session, id),
      locationChecker: widget.locationChecker,
      // 안 서고 지나가면 그 정류장에 가까이 가지 않을 수 있어 방금 떠난 정류장 근처도 받는다.
      nearStops: skipped && nextIndex > 0
          ? [session.stops[nextIndex - 1], stop]
          : null,
    );
    if (!mounted) return;
    setState(() => _sending = null);
    if (sent && _nextIndex(service, session) == null) {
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

  void _openSheet(ShuttleDelayService service, ShuttleRidingSession session) {
    HapticFeedback.lightImpact();
    showShuttleDelayReportSheet(
      context,
      routeId: session.routeId,
      scheduleId: session.scheduleId,
      stops: session.stops,
      scheduleLabel: (id) => _scheduleLabel(session, id),
      stopRange: (
        boarding: session.boardingIndex,
        alighting: session.alightingIndex,
      ),
      runLabel: session.label,
      initialMode: ShuttleDelayReportMode.riding,
      service: service,
    );
  }

  void _end(ShuttleDelayService service) {
    HapticFeedback.lightImpact();
    service.endRiding();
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
      final next = session.stops[nextIndex];
      // 다음 정류장이 만차 직행이 잦은 곳이면 "섰어요 / 안 섰어요"로 나눠 받는다.
      // 안 선 정류장을 "지났어요"로 받으면 오지 않을 버스가 그 정류장에 온 것으로 기록된다.
      service.skipProneStops.length;
      final skipProne =
          nextIndex > 0 &&
          service.isSkipProne(
            routeId: session.routeId,
            stationId: next.stationId,
          );
      final actions = _Actions(
        passed: () => _report(
          service,
          session,
          nextIndex,
          ShuttleDelayReportType.arrived,
        ),
        skipped: skipProne
            ? () => _report(
                service,
                session,
                nextIndex,
                ShuttleDelayReportType.passedBy,
              )
            : null,
      );
      if (!widget.compact) {
        return Padding(
          padding: widget.padding,
          child: _buildBar(service, session, next, run, actions),
        );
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
              child: _buildCompact(service, session, next, run, actions),
            ),
          ),
        ),
      );
    });
  }

  ({String name, bool isAlighting, String timeLabel}) _nextInfo(
    ShuttleRidingSession session,
    ScheduleStop next,
    ShuttleRunDelay? run,
  ) {
    final delay = displayedStopDelay(run, next.stopOrder);
    return (
      name: _shortName(next.stationName),
      isAlighting: next == session.alightingStop,
      timeLabel: delay == null
          ? '${_short(next.arrivalTime)} 예정'
          : '${adjustedTimeLabel(next.arrivalTime, delay) ?? _short(next.arrivalTime)} 예상',
    );
  }

  /// 다음 정류장 제보 버튼. 직행이 잦은 정류장이면 "섰어요 / 안 섰어요" 두 개다.
  List<Widget> _reportButtons(
    ({String name, bool isAlighting, String timeLabel}) info,
    _Actions actions, {
    required bool expandPrimary,
    required bool longLabel,
  }) {
    final skipped = actions.skipped;
    final String passedLabel;
    if (info.isAlighting) {
      passedLabel = '도착했어요';
    } else if (skipped != null) {
      passedLabel = '섰어요';
    } else {
      passedLabel = '지났어요';
    }
    final primary = ShuttleQuickReportButton(
      key: const ValueKey('riding-bar-passed'),
      label: longLabel ? '${info.name} $passedLabel' : passedLabel,
      semanticLabel: '${info.name} $passedLabel',
      primary: true,
      loading: _sending == ShuttleDelayReportType.arrived,
      onPressed: _busy ? null : actions.passed,
    );
    return [
      if (expandPrimary) Expanded(child: primary) else primary,
      if (skipped != null) ...[
        const SizedBox(width: 6),
        ShuttleQuickReportButton(
          key: const ValueKey('riding-bar-skipped'),
          label: '안 섰어요',
          semanticLabel: '${info.name}에 안 서고 지나갔어요',
          loading: _sending == ShuttleDelayReportType.passedBy,
          onPressed: _busy ? null : skipped,
        ),
      ],
    ];
  }

  // 홈 하단용. 다음 정류장과 예상 시각 두 줄에, 바로 제보와 끝내기 버튼만 둔다.
  // 왼쪽을 누르면 다른 제보 시트가 열린다.
  Widget _buildCompact(
    ShuttleDelayService service,
    ShuttleRidingSession session,
    ScheduleStop next,
    ShuttleRunDelay? run,
    _Actions actions,
  ) {
    final theme = Theme.of(context);
    final red = shuttleDelayRed(context);
    final info = _nextInfo(session, next, run);
    final title = '다음 ${info.name}${info.isAlighting ? ' (하차)' : ''}';
    final runLabel = session.label == null ? '' : ' ${session.label}';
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
                onTap: _busy ? null : () => _openSheet(service, session),
                child: Semantics(
                  label: '탑승 중$runLabel, $title, ${info.timeLabel}',
                  hint: '눌러서 다른 제보 열기',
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
            ..._reportButtons(
              info,
              actions,
              expandPrimary: false,
              longLabel: false,
            ),
            IconButton(
              key: const ValueKey('riding-bar-close'),
              tooltip: '탑승 중 끝내기',
              onPressed: _busy ? null : () => _end(service),
              icon: Icon(Icons.close_rounded, size: 20, color: theme.hintColor),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBar(
    ShuttleDelayService service,
    ShuttleRidingSession session,
    ScheduleStop next,
    ShuttleRunDelay? run,
    _Actions actions,
  ) {
    final theme = Theme.of(context);
    final red = shuttleDelayRed(context);
    final info = _nextInfo(session, next, run);
    final timeLabel = info.timeLabel;
    final title = session.label == null ? '탑승 중' : '탑승 중 · ${session.label}';
    final nextName = info.name;
    final isAlighting = info.isAlighting;

    return Container(
      key: const ValueKey('shuttle-riding-bar'),
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
      decoration: BoxDecoration(
        color: red.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: red.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.directions_bus_rounded, size: 20, color: red),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  label:
                      '$title, 다음 정류장 $nextName${isAlighting ? ' 하차' : ''}, $timeLabel',
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: red,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '다음 $nextName${isAlighting ? ' (하차)' : ''} · $timeLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: theme.hintColor),
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: '탑승 중 끝내기',
                visualDensity: VisualDensity.compact,
                onPressed: _busy ? null : () => _end(service),
                icon: Icon(
                  Icons.close_rounded,
                  size: 20,
                  color: theme.hintColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Row(
              children: [
                ..._reportButtons(
                  info,
                  actions,
                  expandPrimary: true,
                  // 두 버튼이 같이 있으면 정류장 이름은 위 줄에만 둔다.
                  longLabel: actions.skipped == null,
                ),
                const SizedBox(width: 8),
                ShuttleQuickReportButton(
                  key: const ValueKey('riding-bar-more'),
                  label: '다른 제보',
                  onPressed: _busy ? null : () => _openSheet(service, session),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 탑승 중 바의 제보 동작. [skipped]가 있으면 "안 섰어요"도 보여 준다.
class _Actions {
  const _Actions({required this.passed, this.skipped});

  final VoidCallback passed;
  final VoidCallback? skipped;
}
