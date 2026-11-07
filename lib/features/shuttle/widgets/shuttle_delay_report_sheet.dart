// 셔틀 지연 제보 바텀시트 (펼친 시간표, 회차 상세에서 연다)
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_delay_repository.dart';
import 'package:hsro/features/shuttle/services/shuttle_delay_service.dart';
import 'package:hsro/features/shuttle/services/shuttle_report_location_checker.dart';
import 'package:hsro/features/shuttle/utils/shuttle_delay_logic.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_delay_widgets.dart';
import 'package:hsro/shared/widgets/scale_button.dart';

/// 회차 ID로 "08:30" 같은 출발 시각을 찾는다. 모르면 null.
typedef ShuttleScheduleLabel = String? Function(int scheduleId);

/// 열어 둔 회차의 정류장으로 제보 시트를 띄운다.
Future<void> showShuttleDelayReportSheet(
  BuildContext context, {
  required int routeId,
  required int scheduleId,
  required List<ScheduleStop> stops,
  ShuttleScheduleLabel? scheduleLabel,
  ShuttleDelayService? service,
  ShuttleReportLocationChecker? locationChecker,
}) {
  final delayService = service ?? Get.find<ShuttleDelayService>();
  delayService.logEvent('shuttle_delay_sheet_open');
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => ShuttleDelayReportSheet(
      routeId: routeId,
      scheduleId: scheduleId,
      stops: stops,
      scheduleLabel: scheduleLabel,
      service: delayService,
      locationChecker: locationChecker ?? ShuttleReportLocationChecker(),
    ),
  );
}

/// 시트 결과 문구. 매칭 회차가 열어 둔 회차와 다르면 알려 준다.
String shuttleDelayResultMessage({
  required int? matchedScheduleId,
  required bool ambiguous,
  required int openedScheduleId,
  ShuttleScheduleLabel? scheduleLabel,
}) {
  if (ambiguous) {
    return '제보 고마워요. 비슷한 시간대 버스가 많아 회차를 특정하지 못했어요';
  }
  if (matchedScheduleId == null) return '제보 고마워요';
  final label = scheduleLabel?.call(matchedScheduleId);
  if (matchedScheduleId == openedScheduleId) {
    return label == null ? '이 회차로 반영했어요' : '$label 회차로 반영했어요';
  }
  return label == null
      ? '열어 둔 회차가 아니라 다른 회차로 반영했어요'
      : '열어 둔 회차가 아니라 $label 회차로 반영했어요';
}

class ShuttleDelayReportSheet extends StatefulWidget {
  const ShuttleDelayReportSheet({
    super.key,
    required this.routeId,
    required this.scheduleId,
    required this.stops,
    required this.service,
    required this.locationChecker,
    this.scheduleLabel,
  });

  final int routeId;
  final int scheduleId;
  final List<ScheduleStop> stops;
  final ShuttleDelayService service;
  final ShuttleReportLocationChecker locationChecker;
  final ShuttleScheduleLabel? scheduleLabel;

  @override
  State<ShuttleDelayReportSheet> createState() =>
      _ShuttleDelayReportSheetState();
}

class _ShuttleDelayReportSheetState extends State<ShuttleDelayReportSheet> {
  ShuttleDelayReportMode _mode = ShuttleDelayReportMode.waiting;
  int _selectedIndex = 0;
  ShuttleDelayReportType? _submittingType;
  String? _message;
  String? _error;
  ShuttleReportLocationResult? _locationFailure;
  bool _suggestRiding = false;

  ShuttleDelayService get _service => widget.service;
  List<ScheduleStop> get _stops => widget.stops;
  ScheduleStop get _selected => _stops[_selectedIndex];
  bool get _busy => _submittingType != null;

  @override
  void initState() {
    super.initState();
    _selectedIndex = _defaultIndex(_mode);
    unawaited(
      _service.loadMyReports().then((_) {
        if (mounted) setState(() => _selectedIndex = _defaultIndex(_mode));
      }),
    );
  }

  int _defaultIndex(ShuttleDelayReportMode mode) => defaultReportStopIndex(
    stops: _stops,
    mode: mode,
    now: _service.now(),
    myReports: _service.myReports,
    scheduleId: widget.scheduleId,
    routeId: widget.routeId,
  );

  void _setMode(ShuttleDelayReportMode mode) {
    if (_busy || mode == _mode) return;
    setState(() {
      _mode = mode;
      _selectedIndex = _defaultIndex(mode);
      _suggestRiding = false;
      _clearFeedback();
    });
  }

  void _clearFeedback() {
    _message = null;
    _error = null;
    _locationFailure = null;
  }

  Future<void> _submit(ShuttleDelayReportType type) async {
    if (_busy) return;
    final stop = _selected;
    final stationId = stop.stationId;
    if (stationId == null) return;
    // 직행 예고는 출발한(바로 앞) 정류장 근처에서 확인한다.
    final checkStationId = type == ShuttleDelayReportType.passedBy
        ? _stops[_selectedIndex - 1].stationId
        : stationId;
    if (checkStationId == null) return;

    final mode = _mode;
    setState(() {
      _submittingType = type;
      _suggestRiding = false;
      _clearFeedback();
    });

    final location = await widget.locationChecker.check(
      context,
      stationId: checkStationId,
      mode: mode,
    );
    if (!mounted) return;
    if (location != ShuttleReportLocationResult.ok) {
      _service.logEvent('shuttle_delay_location_fail', {
        'reason': location.reasonCode,
      });
      setState(() {
        _submittingType = null;
        _locationFailure = location;
        _error = location.message;
      });
      return;
    }

    try {
      final result = await _service.submit(
        routeId: widget.routeId,
        stationId: stationId,
        stopOrder: stop.stopOrder,
        type: type,
        mode: mode,
        hintScheduleId: widget.scheduleId,
      );
      if (!mounted) return;
      setState(() {
        _message = shuttleDelayResultMessage(
          matchedScheduleId: result.matchedScheduleId,
          ambiguous: result.ambiguous,
          openedScheduleId: widget.scheduleId,
          scheduleLabel: widget.scheduleLabel,
        );
        if (type == ShuttleDelayReportType.arrived) {
          if (mode == ShuttleDelayReportMode.waiting) {
            _suggestRiding = _selectedIndex < _stops.length - 1;
          } else {
            // 탑승 중이면 다음 정류장으로 넘겨 둔다.
            _selectedIndex = _defaultIndex(mode);
          }
        }
      });
    } on ShuttleDelayReportException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) {
        setState(() => _error = '제보를 보내지 못했어요. 다시 시도해주세요.');
      }
    } finally {
      if (mounted) setState(() => _submittingType = null);
    }
  }

  void _continueRiding() {
    setState(() {
      _mode = ShuttleDelayReportMode.riding;
      _selectedIndex = _defaultIndex(ShuttleDelayReportMode.riding);
      _suggestRiding = false;
      _clearFeedback();
    });
  }

  MyShuttleDelayReport? _recent(
    ShuttleDelayReportType type,
    ScheduleStop stop,
  ) {
    final stationId = stop.stationId;
    if (stationId == null) return null;
    return recentRepeatReport(
      myReports: _service.myReports,
      routeId: widget.routeId,
      stationId: stationId,
      type: type,
      now: _service.now(),
    );
  }

  // 오늘 이 회차 정류장에 낸 마지막 제보 시각
  DateTime? _reportedAt(ScheduleStop stop) {
    DateTime? latest;
    for (final report in _service.myReports) {
      if (report.routeId != widget.routeId ||
          report.stationId != stop.stationId ||
          (report.scheduleId != null &&
              report.scheduleId != widget.scheduleId)) {
        continue;
      }
      if (latest == null || report.reportedAt.isAfter(latest)) {
        latest = report.reportedAt;
      }
    }
    return latest;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.hintColor;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '지연 제보',
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '지금 본 것만 알려주세요. 위치는 정류장 근처인지 확인하는 데만 쓰고 보내지 않아요.',
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
          const SizedBox(height: 16),
          SegmentedButton<ShuttleDelayReportMode>(
            segments: const [
              ButtonSegment(
                value: ShuttleDelayReportMode.waiting,
                label: Text('기다려요'),
              ),
              ButtonSegment(
                value: ShuttleDelayReportMode.riding,
                label: Text('타고 있어요'),
              ),
            ],
            selected: {_mode},
            showSelectedIcon: false,
            onSelectionChanged: (selection) => _setMode(selection.first),
          ),
          const SizedBox(height: 12),
          Text(
            _mode == ShuttleDelayReportMode.waiting ? '기다리는 정류장' : '지금 지나는 정류장',
            style: theme.textTheme.labelLarge?.copyWith(color: muted),
          ),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 240),
            child: Obx(() {
              // 내 제보 기록이 바뀌면 체크 표시를 다시 그린다.
              _service.myReports.length;
              return ListView.builder(
                shrinkWrap: true,
                itemCount: _stops.length,
                itemBuilder: (context, index) => _buildStopTile(index),
              );
            }),
          ),
          const SizedBox(height: 12),
          ..._buildActions(theme),
          if (_error != null) ...[
            const SizedBox(height: 12),
            _buildError(theme),
          ],
          if (_message != null) ...[
            const SizedBox(height: 12),
            _buildMessage(theme),
          ],
          const SizedBox(height: 12),
          Text(
            kShuttleDelayFootnote,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: muted),
          ),
        ],
      ),
    );
  }

  Widget _buildStopTile(int index) {
    final theme = Theme.of(context);
    final stop = _stops[index];
    final selected = index == _selectedIndex;
    final reportedAt = _reportedAt(stop);
    final accent = shuttleDelayRed(context);
    return InkWell(
      key: ValueKey('delay-stop-${stop.stopOrder}'),
      borderRadius: BorderRadius.circular(12),
      onTap: _busy || stop.stationId == null
          ? null
          : () => setState(() {
              _selectedIndex = index;
              _suggestRiding = false;
              _clearFeedback();
            }),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.10) : null,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 18,
              color: selected ? accent : theme.hintColor,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                stop.stationName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            ),
            if (reportedAt != null) ...[
              Icon(Icons.check_rounded, size: 14, color: theme.hintColor),
              const SizedBox(width: 2),
              Text(
                '제보함 ${formatClock(reportedAt)}',
                style: TextStyle(fontSize: 11, color: theme.hintColor),
              ),
              const SizedBox(width: 8),
            ],
            Text(
              stop.arrivalTime.length > 5
                  ? stop.arrivalTime.substring(0, 5)
                  : stop.arrivalTime,
              style: TextStyle(
                fontSize: 13,
                color: theme.hintColor,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildActions(ThemeData theme) {
    if (_stops.isEmpty) return const [];
    final stop = _selected;
    final isOrigin = _selectedIndex == 0;
    final now = _service.now();
    final hasStation = stop.stationId != null;
    final notYet = notYetButtonState(
      scheduledTime: stop.arrivalTime,
      now: now,
      recentReport: _recent(ShuttleDelayReportType.notYet, stop),
    );
    final notYetLabel = switch (notYet) {
      NotYetButtonState.alreadyReported =>
        '제보함 ${formatClock(_recent(ShuttleDelayReportType.notYet, stop)!.reportedAt)}',
      _ => _mode == ShuttleDelayReportMode.riding ? '아직 출발 안 했어요' : '아직 안 왔어요',
    };

    final actions = <Widget>[];
    if (_mode == ShuttleDelayReportMode.waiting) {
      actions.add(
        _actionButton(
          key: 'delay-arrived',
          label: isOrigin ? '방금 출발했어요' : '방금 왔어요',
          type: ShuttleDelayReportType.arrived,
          primary: true,
          enabled: hasStation,
        ),
      );
      actions.add(
        _actionButton(
          key: 'delay-not-yet',
          label: notYetLabel,
          type: ShuttleDelayReportType.notYet,
          enabled: hasStation && notYet == NotYetButtonState.enabled,
          helper: notYet == NotYetButtonState.beforeSchedule
              ? '예정 시각이 지나면 누를 수 있어요'
              : null,
        ),
      );
    } else {
      actions.add(
        _actionButton(
          key: 'delay-passed',
          label: '방금 지났어요',
          type: ShuttleDelayReportType.arrived,
          primary: true,
          enabled: hasStation,
        ),
      );
      if (isOrigin) {
        actions.add(
          _actionButton(
            key: 'delay-not-departed',
            label: notYetLabel,
            type: ShuttleDelayReportType.notYet,
            enabled: hasStation && notYet == NotYetButtonState.enabled,
            helper: notYet == NotYetButtonState.beforeSchedule
                ? '출발 시각이 지나면 누를 수 있어요'
                : null,
          ),
        );
      } else {
        final recentSkip = _recent(ShuttleDelayReportType.passedBy, stop);
        actions.add(
          _actionButton(
            key: 'delay-skip',
            label: recentSkip == null
                ? '다음 정류장 안 서요'
                : '제보함 ${formatClock(recentSkip.reportedAt)}',
            type: ShuttleDelayReportType.passedBy,
            enabled:
                hasStation &&
                recentSkip == null &&
                _stops[_selectedIndex - 1].stationId != null,
            helper: '만차라 ${_shortName(stop.stationName)}에 안 서고 직행할 때 알려주세요',
          ),
        );
      }
    }
    return actions;
  }

  String _shortName(String raw) =>
      raw.replaceFirst(RegExp(r'\s*\[.*\]\s*$'), '');

  Widget _actionButton({
    required String key,
    required String label,
    required ShuttleDelayReportType type,
    bool primary = false,
    bool enabled = true,
    String? helper,
  }) {
    final theme = Theme.of(context);
    final accent = shuttleDelayRed(context);
    final canTap = enabled && !_busy;
    final loading = _submittingType == type;
    final child = loading
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator.adaptive(strokeWidth: 2.2),
          )
        : Text(label);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
    );
    final textStyle = theme.textTheme.labelLarge?.copyWith(
      fontSize: 16,
      fontWeight: FontWeight.bold,
    );
    final button = primary
        ? FilledButton(
            key: ValueKey(key),
            onPressed: canTap ? () => _submit(type) : null,
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.white,
              textStyle: textStyle,
              shape: shape,
            ),
            child: child,
          )
        : OutlinedButton(
            key: ValueKey(key),
            onPressed: canTap ? () => _submit(type) : null,
            style: OutlinedButton.styleFrom(
              foregroundColor: accent,
              textStyle: textStyle,
              shape: shape,
            ),
            child: child,
          );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ScaleButton(
            onTap: canTap ? () => _submit(type) : null,
            child: AbsorbPointer(child: SizedBox(height: 50, child: button)),
          ),
          if (helper != null)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                helper,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: theme.hintColor),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildError(ThemeData theme) {
    final failure = _locationFailure;
    final canOpenSettings =
        failure == ShuttleReportLocationResult.deniedForever ||
        failure == ShuttleReportLocationResult.serviceDisabled;
    return Row(
      children: [
        Expanded(
          child: Text(
            _error!,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
          ),
        ),
        if (canOpenSettings)
          TextButton(
            onPressed: () =>
                ShuttleReportLocationChecker.openSettingsFor(failure!),
            child: const Text('설정 열기'),
          ),
      ],
    );
  }

  Widget _buildMessage(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_message!, style: theme.textTheme.bodyMedium),
          if (_suggestRiding) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                const Expanded(child: Text('이 버스 타셨나요?')),
                TextButton(
                  key: const ValueKey('delay-continue-riding'),
                  onPressed: _continueRiding,
                  child: const Text('탑승 모드로 계속'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
