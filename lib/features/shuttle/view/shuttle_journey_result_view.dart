import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/services/shuttle_delay_service.dart';
import 'package:hsro/features/shuttle/utils/shuttle_delay_logic.dart';
import 'package:hsro/features/shuttle/view/naver_map_station_detail_view.dart';
import 'package:hsro/features/shuttle/viewmodel/shuttle_viewmodel.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_delay_report_sheet.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_delay_widgets.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_quick_report.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_riding_bar.dart';
import 'package:hsro/shared/widgets/ios_platform_fields.dart';
import 'package:intl/intl.dart';
import 'package:hsro/core/services/link_share_service.dart';
import 'package:hsro/core/utils/transport_share_links.dart';
import 'package:hsro/shared/widgets/link_share_button.dart';
import 'package:hsro/shared/widgets/skeleton.dart';

class ShuttleJourneyResultView extends StatefulWidget {
  final ShuttleJourneySearchResult initialResult;

  const ShuttleJourneyResultView({super.key, required this.initialResult});

  @override
  State<ShuttleJourneyResultView> createState() =>
      _ShuttleJourneyResultViewState();
}

class _ShuttleJourneyResultViewState extends State<ShuttleJourneyResultView> {
  static const Color _shuttleColor = Color(0xFFB83227);
  static const double _journeyCardExtent = 108;
  static const double _headerTransitionHeight = 12;
  final ShuttleViewModel _viewModel = Get.find<ShuttleViewModel>();
  late ShuttleJourneySearchResult _result;
  // 날짜 표시는 고르는 즉시 바꾸고, 목록은 불러온 뒤 _result로 바꾼다.
  late String _displayDate;
  late final ScrollController _journeyScrollController;
  final Map<int, GlobalKey> _journeyCardKeys = <int, GlobalKey>{};
  final Map<int, List<ScheduleStop>> _scheduleStopsCache =
      <int, List<ScheduleStop>>{};
  final Set<int> _loadingScheduleIds = <int>{};
  final Set<int> _noScheduleStopIds = <int>{};
  int? _expandedScheduleId;
  Timer? _clockTimer;
  int _pendingReloads = 0;
  // 날짜를 바꿔 다시 불러오는 동안만 스켈레톤 카드를 보여준다.
  int _dateReloads = 0;
  bool _showSkeleton = false;
  Timer? _skeletonDelayTimer;
  // 지연 제보 상태. 앱 시작 때 등록하지만 테스트처럼 없을 수도 있다.
  final ShuttleDelayService? _delayService =
      Get.isRegistered<ShuttleDelayService>()
      ? Get.find<ShuttleDelayService>()
      : null;
  bool _delayPolling = false;
  final List<Worker> _delayWorkers = <Worker>[];
  final Map<int, Future<List<ScheduleStop>?>> _stopRequests =
      <int, Future<List<ScheduleStop>?>>{};
  // 카드에서 바로 제보를 보내는 중인 회차
  final Set<int> _quickBusyIds = <int>{};
  // "이 버스 타셨나요?"에 아니라고 답한 회차
  final Set<int> _boardPromptDismissedIds = <int>{};

  @override
  void initState() {
    super.initState();
    _result = widget.initialResult;
    _displayDate = _result.date;
    final delayService = _delayService;
    if (delayService != null) {
      void rebuild(_) {
        if (mounted) setState(() {});
      }

      _delayWorkers
        ..add(ever(delayService.delays, rebuild))
        ..add(ever(delayService.enabled, rebuild))
        ..add(ever(delayService.myReports, rebuild))
        ..add(ever(delayService.ridingSession, rebuild));
    }
    _syncDelayPolling();
    _journeyScrollController = ScrollController(
      initialScrollOffset: _initialJourneyScrollOffset(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToNextJourney());
    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted || !_isToday(_result.date)) return;
      setState(() {});
      if (_areAllJourneysCompletedToday) _scrollToNextJourney();
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _skeletonDelayTimer?.cancel();
    for (final worker in _delayWorkers) {
      worker.dispose();
    }
    if (_delayPolling) _delayService?.stopPolling();
    _journeyScrollController.dispose();
    super.dispose();
  }

  // 오늘 여정을 볼 때만 지연 상태를 주기적으로 받는다.
  void _syncDelayPolling() {
    final shouldPoll = _delayService != null && _isToday(_result.date);
    if (shouldPoll == _delayPolling) return;
    _delayPolling = shouldPoll;
    if (shouldPoll) {
      _delayService.startPolling();
    } else {
      _delayService?.stopPolling();
    }
  }

  /// 오늘이고 서버 스위치가 켜져 있을 때만 지연을 보여 준다.
  bool get _isDelayActive =>
      _delayService != null &&
      _delayService.enabled.value &&
      _isToday(_result.date);

  ShuttleRunDelay? _delayFor(int scheduleId) =>
      _isDelayActive ? _delayService!.delays[scheduleId] : null;

  // 서버 시각으로 보정한 지금
  DateTime _now() => _delayService?.now() ?? DateTime.now();

  // 검색한 여정 기준으로 대기는 승차 정류장만, 탑승은 승차~하차 구간만 고르게 한다.
  void _openDelayReport(ShuttleJourney journey, List<ScheduleStop> stops) {
    HapticFeedback.lightImpact();
    showShuttleDelayReportSheet(
      context,
      routeId: journey.routeId,
      scheduleId: journey.scheduleId,
      stops: stops,
      scheduleLabel: _scheduleStartLabel,
      stopRange: _stopRange(journey, stops),
      runLabel: _runLabel(journey),
      service: _delayService,
    );
  }

  ShuttleReportStopRange? _stopRange(
    ShuttleJourney journey,
    List<ScheduleStop> stops,
  ) {
    final (originIndex, destinationIndex) = _journeyStopIndexes(journey, stops);
    return originIndex >= 0 && destinationIndex > originIndex
        ? (boarding: originIndex, alighting: destinationIndex)
        : null;
  }

  /// "10:00 아캠→천캠"
  String _runLabel(ShuttleJourney journey) {
    final start =
        _scheduleStartLabel(journey.scheduleId) ??
        _shortTime(journey.originArrivalTime);
    return '$start ${journey.routeName.replaceAll(RegExp(r'\s'), '')}';
  }

  /// 승차 정류장 예정 시각 + 확정 지연
  DateTime? _boardingTime(ShuttleJourney journey) {
    final scheduled = timeOnDate(journey.originArrivalTime, _now());
    if (scheduled == null) return null;
    final delay = displayedStopDelay(
      _delayFor(journey.scheduleId),
      journey.originStopOrder,
    );
    return scheduled.add(Duration(minutes: delay ?? 0));
  }

  bool _isRidingRun(ShuttleJourney journey) =>
      _isDelayActive && _delayService!.isRiding(journey.scheduleId);

  /// 카드에서 승차 정류장 바로 제보를 보여 줄 단계
  BoardingReportPhase _boardingPhase(ShuttleJourney journey) {
    if (!_isDelayActive || _isRidingRun(journey)) {
      return BoardingReportPhase.none;
    }
    final boardingTime = _boardingTime(journey);
    if (boardingTime == null) return BoardingReportPhase.none;
    return boardingReportPhase(
      boardingTime: boardingTime,
      now: _now(),
      routeId: journey.routeId,
      scheduleId: journey.scheduleId,
      boardingStopOrder: journey.originStopOrder,
      run: _delayFor(journey.scheduleId),
      myReports: _delayService!.myReports,
    );
  }

  /// 예정 시각은 지났지만 승차 정류장에서 버스를 아직 확인하지 못한 회차
  bool _isAwaiting(ShuttleJourney journey) =>
      _boardingPhase(journey) == BoardingReportPhase.awaiting;

  /// 방금 승차 정류장 도착을 알렸으니 "이 버스 타셨나요?"를 물을지.
  /// 하차 정류장 도착 예상이 지나 운행 완료로 보이는 회차는 묻지 않는다.
  bool _shouldAskBoarded(ShuttleJourney journey) =>
      _isDelayActive &&
      !_hasArrived(journey) &&
      !_isRidingRun(journey) &&
      !_boardPromptDismissedIds.contains(journey.scheduleId) &&
      shouldAskBoarded(
        now: _now(),
        routeId: journey.routeId,
        scheduleId: journey.scheduleId,
        boardingStopOrder: journey.originStopOrder,
        myReports: _delayService!.myReports,
      );

  /// 회차 정류장을 한 번만 받아 둔다. 펼치기와 카드 바로 제보가 같이 쓴다.
  Future<List<ScheduleStop>?> _ensureStops(int scheduleId) {
    final cached = _scheduleStopsCache[scheduleId];
    if (cached != null) return Future.value(cached);
    if (_noScheduleStopIds.contains(scheduleId)) return Future.value(null);
    return _stopRequests[scheduleId] ??= _fetchStops(
      scheduleId,
    ).whenComplete(() => _stopRequests.remove(scheduleId));
  }

  Future<List<ScheduleStop>?> _fetchStops(int scheduleId) async {
    if (mounted) setState(() => _loadingScheduleIds.add(scheduleId));
    final stops = await _viewModel.fetchScheduleStopsForInline(scheduleId);
    final found = stops == null || stops.isEmpty ? null : stops;
    if (mounted) {
      setState(() {
        _loadingScheduleIds.remove(scheduleId);
        if (found == null) {
          _noScheduleStopIds.add(scheduleId);
        } else {
          _scheduleStopsCache[scheduleId] = found;
        }
      });
    }
    return found;
  }

  // 정류장 목록에서 이 여정의 승차 정류장을 찾는다. 못 찾으면 안내하고 null.
  Future<(List<ScheduleStop>, int, int)?> _journeyStopsFor(
    ShuttleJourney journey,
  ) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final stops = await _ensureStops(journey.scheduleId);
    final (originIndex, destinationIndex) = stops == null
        ? (-1, -1)
        : _journeyStopIndexes(journey, stops);
    if (stops == null || originIndex < 0) {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('정류장 정보를 불러오지 못했어요. 잠시 후 다시 시도해주세요.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return null;
    }
    return (stops, originIndex, destinationIndex);
  }

  /// 카드에서 바로 승차 정류장 제보를 보낸다 (대기 모드).
  Future<void> _quickReport(
    ShuttleJourney journey,
    ShuttleDelayReportType type,
  ) async {
    final service = _delayService;
    final scheduleId = journey.scheduleId;
    if (service == null || _quickBusyIds.contains(scheduleId)) return;
    HapticFeedback.lightImpact();
    setState(() => _quickBusyIds.add(scheduleId));
    try {
      final found = await _journeyStopsFor(journey);
      if (found == null || !mounted) return;
      final (stops, originIndex, _) = found;
      await submitQuickShuttleReport(
        context,
        service: service,
        routeId: journey.routeId,
        scheduleId: scheduleId,
        stop: stops[originIndex],
        type: type,
        mode: ShuttleDelayReportMode.waiting,
        source: 'journey',
        scheduleLabel: _scheduleStartLabel,
      );
    } finally {
      if (mounted) setState(() => _quickBusyIds.remove(scheduleId));
    }
  }

  /// "네, 타고 있어요" → 위에 탑승 중 바를 띄운다.
  Future<void> _startRiding(ShuttleJourney journey) async {
    final service = _delayService;
    if (service == null) return;
    HapticFeedback.lightImpact();
    final found = await _journeyStopsFor(journey);
    if (found == null || !mounted) return;
    final (stops, originIndex, destinationIndex) = found;
    service.startRiding(
      routeId: journey.routeId,
      scheduleId: journey.scheduleId,
      stops: stops,
      boardingIndex: originIndex,
      alightingIndex: destinationIndex > originIndex ? destinationIndex : null,
      label: _runLabel(journey),
    );
  }

  // 회차는 기점 출발 시각으로 부른다. 정류장을 아직 안 받았으면 이 여정의 승차 시각을 쓴다.
  String? _scheduleStartLabel(int scheduleId) {
    final stops = _scheduleStopsCache[scheduleId];
    if (stops != null && stops.isNotEmpty) {
      return _shortTime(stops.first.arrivalTime);
    }
    final journey = _result.journeys.firstWhereOrNull(
      (item) => item.scheduleId == scheduleId,
    );
    return journey == null ? null : _shortTime(journey.originArrivalTime);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Semantics(
          label:
              '${_result.originStationName}에서 '
              '${_result.destinationStationName}',
          excludeSemantics: true,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: _result.originStationName),
                const WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(Icons.arrow_forward_rounded, size: 16),
                  ),
                ),
                TextSpan(text: _result.destinationStationName),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
        actions: [
          LinkShareButton(
            enabled: _pendingReloads == 0,
            content: () => LinkShareContent(
              title:
                  '${_result.originStationName} → '
                  '${_result.destinationStationName} 셔틀 시간표',
              uri: TransportShareLinks.shuttleJourney(
                originStationId: _result.originStationId,
                destinationStationId: _result.destinationStationId,
                date: _result.date,
              ),
            ),
          ),
          Obx(
            () => IconButton(
              tooltip: _viewModel.isSelectedJourneyFavorite
                  ? '즐겨찾기 해제'
                  : '즐겨찾기 저장',
              onPressed: _viewModel.toggleSelectedJourneyFavorite,
              icon: Icon(
                _viewModel.isSelectedJourneyFavorite
                    ? Icons.star_rounded
                    : Icons.star_border_rounded,
                color: _viewModel.isSelectedJourneyFavorite
                    ? Colors.amber.shade700
                    : null,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // 타고 있는 회차가 있으면 맨 위에서 다음 정류장을 바로 알린다.
            const ShuttleRidingBar(padding: EdgeInsets.fromLTRB(16, 8, 16, 0)),
            _buildJourneyHeader(context),
            Expanded(
              child: Stack(
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 200),
                    child: _showSkeleton
                        ? _buildSkeletonList(context)
                        : KeyedSubtree(
                            key: ValueKey('journeys_${_result.date}'),
                            child: _buildJourneyList(context),
                          ),
                  ),
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: IgnorePointer(
                      child: _buildHeaderTransition(context),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildJourneyList(BuildContext context) {
    if (_result.journeys.isEmpty) {
      return RefreshIndicator(
        onRefresh: _reload,
        color: _shuttleColor,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            16,
            _headerTransitionHeight,
            16,
            16,
          ),
          children: [_buildEmptyState(context)],
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final allJourneysCompleted = _areAllJourneysCompletedToday;
        final bottomPadding = allJourneysCompleted
            ? 16.0
            : constraints.maxHeight > _journeyCardExtent
            ? constraints.maxHeight - _journeyCardExtent
            : 16.0;
        return RefreshIndicator(
          onRefresh: _reload,
          color: _shuttleColor,
          child: ListView.builder(
            controller: _journeyScrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              16,
              _headerTransitionHeight,
              16,
              bottomPadding,
            ),
            itemCount: _result.journeys.length + (allJourneysCompleted ? 1 : 0),
            itemBuilder: (context, index) {
              if (index == _result.journeys.length) {
                return _buildAllJourneysEnded(context);
              }
              return _buildJourneyCard(context, _result.journeys[index]);
            },
          ),
        );
      },
    );
  }

  Widget _buildSkeletonList(BuildContext context) {
    return Semantics(
      key: const ValueKey('journeys_skeleton'),
      label: '시간표 불러오는 중',
      liveRegion: true,
      child: ExcludeSemantics(
        child: ListView.builder(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(
            16,
            _headerTransitionHeight,
            16,
            16,
          ),
          itemCount: 8,
          itemBuilder: (context, _) => _buildSkeletonCard(context),
        ),
      ),
    );
  }

  // 실제 시간 카드와 같은 크기·배치로 막대만 그려, 불러온 뒤 자리가 흔들리지 않게 한다.
  Widget _buildSkeletonCard(BuildContext context) {
    return Container(
      height: _journeyCardExtent - 12,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: const SkeletonShimmer(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SkeletonBox(width: 76, height: 20),
            SizedBox(height: 7),
            Row(
              children: [
                SkeletonBox(width: 72, height: 26),
                SizedBox(width: 30),
                SkeletonBox(width: 72, height: 26),
                SizedBox(width: 8),
                SkeletonBox(width: 30, height: 14),
              ],
            ),
            SizedBox(height: 6),
            Row(
              children: [
                SkeletonBox(width: 58, height: 12, radius: 4),
                SizedBox(width: 44),
                SkeletonBox(width: 58, height: 12, radius: 4),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderTransition(BuildContext context) {
    final cardColor = Theme.of(context).scaffoldBackgroundColor;
    return Container(
      height: _headerTransitionHeight,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            cardColor,
            cardColor.withValues(alpha: 0.8),
            cardColor.withValues(alpha: 0.25),
            cardColor.withValues(alpha: 0),
          ],
          stops: const [0, 0.25, 0.75, 1],
        ),
      ),
    );
  }

  Widget _buildJourneyHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 16, 4),
      child: Row(
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Platform.isIOS
                  ? _buildIOSDateSelector(context)
                  : _buildAndroidDateSelector(context),
            ),
          ),
          const SizedBox(width: 8),
          if (_showSkeleton)
            const SkeletonShimmer(
              child: Row(
                children: [
                  SkeletonBox(width: 92, height: 16, radius: 4),
                  SizedBox(width: 8),
                  SkeletonBox(width: 42, height: 16, radius: 4),
                ],
              ),
            )
          else ...[
            // 운행 유형 표시는 기존 모양 그대로 둔다.
            const Icon(Icons.schedule, color: _shuttleColor, size: 16),
            const SizedBox(width: 6),
            Text(
              _result.scheduleTypeName,
              style: const TextStyle(
                color: _shuttleColor,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '총 ${_result.journeys.length}회',
              style: TextStyle(
                color: Theme.of(context).hintColor,
                fontSize: 13,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildAndroidDateSelector(BuildContext context) {
    return Semantics(
      button: true,
      label: '탑승일 ${_formatDate(_displayDate)}, 날짜 변경',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _selectDate,
        child: _buildDateLabelRow(context),
      ),
    );
  }

  Widget _buildIOSDateSelector(BuildContext context) {
    final current = DateFormat('yyyy-MM-dd').parse(_displayDate);
    // 글자는 Flutter가 그리고, 그 위에 투명한 iOS 날짜 선택기를 줄 전체 크기로
    // 덮어 아이콘·요일·화살표 어디를 눌러도 달력이 열리게 한다.
    return Semantics(
      label: '탑승일 ${_formatDate(_displayDate)}',
      child: Stack(
        children: [
          ExcludeSemantics(child: _buildDateLabelRow(context)),
          Positioned.fill(
            child: IOSCompactDatePickerField(
              key: ValueKey('journey_date_$_displayDate'),
              initialDate: current,
              minimumDate: _minimumSelectableDate(),
              maximumDate: _maximumSelectableDate(),
              onDateChanged: _applySelectedDate,
              fillTapArea: true,
              height: 44,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDateLabelRow(BuildContext context) {
    final date = DateFormat('yyyy-MM-dd').parse(_displayDate);
    final hintColor = Theme.of(context).hintColor;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.calendar_today_outlined, size: 18, color: hintColor),
            const SizedBox(width: 6),
            Flexible(
              child: Text.rich(
                TextSpan(
                  text: DateFormat('M월 d일 ').format(date),
                  children: [
                    TextSpan(
                      text: '(${_weekday(date)})',
                      style: TextStyle(
                        fontWeight: FontWeight.w500,
                        color: hintColor,
                      ),
                    ),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.expand_more_rounded, size: 18, color: hintColor),
          ],
        ),
      ),
    );
  }

  Widget _buildJourneyCard(BuildContext context, ShuttleJourney journey) {
    final nextScheduleId = _nextJourney()?.scheduleId;
    final departed = _hasDeparted(journey);
    // 출발 후 도착 정류장에 닿기 전까지는 운행 중, 닿은 뒤에는 운행 완료
    final arrived = _hasArrived(journey);
    // 예정 시각이 지났어도 승차 정류장에서 버스를 확인하기 전이면 아직 탈 수 있는 회차로 둔다.
    final awaiting = !arrived && _isAwaiting(journey);
    final riding = _isRidingRun(journey);
    final running = departed && !arrived && !awaiting && !riding;
    final isNext = journey.scheduleId == nextScheduleId;
    final isExpanded = _expandedScheduleId == journey.scheduleId;
    final hintColor = Theme.of(context).hintColor;
    final delay = _delayFor(journey.scheduleId);
    // 뒤 정류장의 "아직 안 왔어요"는 내 승차 정류장 얘기가 아니라 세지 않는다.
    final delayBadge = shuttleDelayBadgeContent(
      delay,
      boardingStopOrder: journey.originStopOrder,
    );
    final quickReport = _buildQuickReport(journey);
    // 운행 중인 셔틀은 탈 수 없지만 아직 달리고 있어 조금만 흐리게 둔다.
    // 지연 안내와 제보 버튼은 흐리게 하지 않는다.
    final dimOpacity = riding
        ? 1.0
        : arrived
        ? 0.45
        : running
        ? 0.7
        : 1.0;
    final cardKey = _journeyCardKeys.putIfAbsent(
      journey.scheduleId,
      GlobalKey.new,
    );
    return KeyedSubtree(
      key: cardKey,
      child: AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(16),
            border: isNext
                ? Border.all(color: _shuttleColor.withValues(alpha: 0.35))
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Opacity(
                opacity: dimOpacity,
                child: Semantics(
                  button: true,
                  expanded: isExpanded,
                  label:
                      '${journey.routeName} 노선, '
                      '${_spokenTime(journey.originArrivalTime)} '
                      '${_result.originStationName} 출발, '
                      '${_spokenTime(journey.destinationArrivalTime)} '
                      '${_result.destinationStationName} 도착, '
                      '${journey.durationMinutes}분 소요'
                      '${isNext ? ', 다음 셔틀' : ''}'
                      '${running ? ', 운행 중' : ''}'
                      '${awaiting ? ', 도착 확인 전' : ''}'
                      '${riding ? ', 탑승 중' : ''}'
                      '${arrived ? ', 운행 완료' : ''}'
                      '${delayBadge == null ? '' : ', ${delayBadge.label}'}',
                  excludeSemantics: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _toggleJourneyExpansion(journey),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        minHeight: _journeyCardExtent - 12,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      Flexible(
                                        child: _buildRouteBadge(journey),
                                      ),
                                      if (isNext && !riding)
                                        _buildStatusChip(
                                          '다음 셔틀',
                                          // 다크 모드에서는 셔틀 색이 어두워 밝은 빨강을 쓴다.
                                          Theme.of(context).brightness ==
                                                  Brightness.dark
                                              ? Colors.redAccent
                                              : _shuttleColor,
                                        ),
                                      // 다음 셔틀(빨강)과 헷갈리지 않게 회색 계열로,
                                      // 운행 완료(회색)보다는 조금 진하게 둔다
                                      if (running)
                                        _buildStatusChip(
                                          '운행 중',
                                          Theme.of(context).brightness ==
                                                  Brightness.dark
                                              ? Colors.blueGrey.shade200
                                              : Colors.blueGrey.shade600,
                                        ),
                                      // 예정은 지났지만 승차 정류장 도착을 아무도 확인하지 않음
                                      if (awaiting)
                                        _buildStatusChip(
                                          '도착 확인 전',
                                          Theme.of(context).brightness ==
                                                  Brightness.dark
                                              ? Colors.amber.shade300
                                              : Colors.orange.shade800,
                                        ),
                                      if (riding)
                                        _buildStatusChip(
                                          '탑승 중',
                                          Theme.of(context).brightness ==
                                                  Brightness.dark
                                              ? Colors.redAccent
                                              : _shuttleColor,
                                        ),
                                      if (arrived)
                                        _buildStatusChip('운행 완료', Colors.grey),
                                      if (delayBadge != null)
                                        Flexible(
                                          child: Padding(
                                            padding: const EdgeInsets.only(
                                              left: 8,
                                            ),
                                            child: ShuttleDelayBadge(
                                              run: delay,
                                              finished: arrived,
                                              boardingStopOrder:
                                                  journey.originStopOrder,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  isExpanded
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded,
                                  size: 20,
                                  color: hintColor,
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                _buildJourneyTime(
                                  context,
                                  time: journey.originArrivalTime,
                                  stationName: _result.originStationName,
                                  run: delay,
                                  stopOrder: journey.originStopOrder,
                                ),
                                SizedBox(
                                  width: 30,
                                  height: 30,
                                  child: Center(
                                    child: Icon(
                                      Icons.arrow_forward_rounded,
                                      color: hintColor,
                                      size: 17,
                                    ),
                                  ),
                                ),
                                _buildJourneyTime(
                                  context,
                                  time: journey.destinationArrivalTime,
                                  stationName: _result.destinationStationName,
                                  run: delay,
                                  stopOrder: journey.destinationStopOrder,
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  height: 30,
                                  child: Align(
                                    alignment: Alignment.bottomLeft,
                                    child: Padding(
                                      padding: const EdgeInsets.only(bottom: 3),
                                      child: Text(
                                        '${journey.durationMinutes}분',
                                        style: TextStyle(
                                          color: hintColor,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              ?quickReport,
              if (isExpanded)
                _buildExpandedSchedule(
                  context,
                  journey,
                  dimOpacity: dimOpacity,
                ),
            ],
          ),
        ),
      ),
    );
  }

  // 정규 노선(아캠 → 천캠, 천캠 → 아캠, 온양방향)은 빨간 배지, 나머지 노선은 파란
  // 테두리 배지로 구분해 같은 정류장에 노선이 섞여도 한눈에 알아보게 한다.
  static const _regularRouteNames = {'아캠→천캠', '천캠→아캠', '온양방향'};

  Widget _buildRouteBadge(ShuttleJourney journey) {
    final isRegularRoute = _regularRouteNames.contains(
      journey.routeName.replaceAll(RegExp(r'\s'), ''),
    );
    final outlineColor = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF7FA6FF)
        : const Color(0xFF1D4ED8);
    return Container(
      constraints: const BoxConstraints(maxWidth: 180),
      padding: EdgeInsets.symmetric(
        horizontal: isRegularRoute ? 7 : 6,
        vertical: isRegularRoute ? 2 : 1,
      ),
      decoration: BoxDecoration(
        color: isRegularRoute ? _shuttleColor : Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(4),
        border: isRegularRoute
            ? null
            : Border.all(color: outlineColor, width: 1.5),
      ),
      child: Text(
        journey.routeName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: isRegularRoute ? Colors.white : outlineColor,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildJourneyTime(
    BuildContext context, {
    required String time,
    required String stationName,
    ShuttleRunDelay? run,
    int? stopOrder,
  }) {
    const timeStyle = TextStyle(
      fontSize: 26,
      height: 1.15,
      fontWeight: FontWeight.w600,
      fontFeatures: [FontFeature.tabularFigures()],
    );
    final hintColor = Theme.of(context).hintColor;
    final delayed = stopOrder == null
        ? null
        : shuttleDelayedTimeContent(
            scheduledTime: time,
            stopOrder: stopOrder,
            run: run,
            compact: true,
          );
    // 확정 지연이면 큰 시각을 예상 시각(빨강)으로 바꾸고, 원래 시각은 아래 줄에 취소선으로 둔다.
    final adjusted = delayed?.adjusted;
    // 결행·만차 직행 확정이면 시각에 취소선을 긋고 아래 줄에 사유를 쓴다.
    final struck = adjusted == null && (delayed?.strike ?? false);
    final formattedTime = adjusted ?? _shortTime(time);
    // 정류장 이름이 길어도 시각 폭을 넘지 않도록 시각 너비에 맞춘다.
    final timePainter = TextPainter(
      text: TextSpan(text: formattedTime, style: timeStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    var timeWidth = timePainter.width.ceilToDouble() + 1;
    timePainter.dispose();
    // 지연이면 아래 줄에 원래 시각이 붙어 길어지므로, 정류장 이름이 잘리지 않게 조금 넓힌다.
    if (adjusted != null) {
      final subPainter = TextPainter(
        text: TextSpan(
          text: '${_shortTime(time)} $stationName',
          style: DefaultTextStyle.of(
            context,
          ).style.merge(const TextStyle(fontSize: 13)),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final subWidth = subPainter.width.ceilToDouble() + 2;
      subPainter.dispose();
      if (subWidth > timeWidth) {
        timeWidth = subWidth < timeWidth + 64 ? subWidth : timeWidth + 64;
      }
    }

    final red = shuttleDelayRed(context);
    final subStyle = TextStyle(color: hintColor, fontSize: 13);
    final Widget subLine;
    if (adjusted != null) {
      subLine = Text.rich(
        TextSpan(
          children: [
            TextSpan(
              text: _shortTime(time),
              style: const TextStyle(decoration: TextDecoration.lineThrough),
            ),
            TextSpan(text: ' $stationName'),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: subStyle,
      );
    } else if (struck && delayed?.note != null) {
      subLine = Text(
        delayed!.note!,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: subStyle.copyWith(
          color: delayed.noteEmphasized ? red : hintColor,
          fontWeight: FontWeight.w600,
        ),
      );
    } else {
      subLine = Text(
        stationName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: subStyle,
      );
    }

    return Semantics(
      label: '${delayed?.semanticsLabel ?? formattedTime}, $stationName',
      excludeSemantics: true,
      child: SizedBox(
        width: timeWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              formattedTime,
              maxLines: 1,
              softWrap: false,
              style: adjusted != null
                  ? timeStyle.copyWith(color: red)
                  : struck
                  ? timeStyle.copyWith(
                      color: hintColor,
                      decoration: TextDecoration.lineThrough,
                      decorationColor: hintColor,
                    )
                  : timeStyle,
            ),
            subLine,
          ],
        ),
      ),
    );
  }

  // [dimOpacity]는 운행 중·완료 회차의 정류장 목록에만 적용한다. 지연 안내와 제보 버튼은 또렷하게 둔다.
  Widget _buildExpandedSchedule(
    BuildContext context,
    ShuttleJourney journey, {
    double dimOpacity = 1,
  }) {
    final isLoading = _loadingScheduleIds.contains(journey.scheduleId);
    final stops = _scheduleStopsCache[journey.scheduleId];
    final hasNoStops = _noScheduleStopIds.contains(journey.scheduleId);

    Widget body;
    if (isLoading) {
      body = const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator.adaptive(strokeWidth: 2),
          ),
        ),
      );
    } else if (hasNoStops || stops == null || stops.isEmpty) {
      body = Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Text(
          '정류장별 시간표가 없습니다',
          style: TextStyle(color: Theme.of(context).hintColor),
        ),
      );
    } else {
      final (originIndex, destinationIndex) = _journeyStopIndexes(
        journey,
        stops,
      );
      final delay = _delayFor(journey.scheduleId);
      final canReport =
          _isDelayActive && isReportWindowOpen(stops, _now(), run: delay);
      final hasCaption = shuttleDelayCaptionLines(
        delay,
        stops: stops,
        boardingStopOrder: journey.originStopOrder,
      ).isNotEmpty;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (hasCaption)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: ShuttleDelayCaption(
                run: delay,
                stops: stops,
                boardingStopOrder: journey.originStopOrder,
              ),
            ),
          if (canReport)
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 4),
              child: _buildDelayReportButton(journey, stops),
            ),
          Opacity(
            opacity: dimOpacity,
            child: Column(
              children: [
                for (var index = 0; index < stops.length; index++)
                  _buildScheduleStopRow(
                    context,
                    stops[index],
                    index: index,
                    lastIndex: stops.length - 1,
                    originIndex: originIndex,
                    destinationIndex: destinationIndex,
                    run: delay,
                  ),
              ],
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 16, right: 12),
          child: Divider(
            height: 1,
            color: Theme.of(
              context,
            ).colorScheme.onSurface.withValues(alpha: 0.08),
          ),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(16, 4, 12, 12), child: body),
      ],
    );
  }

  // 정류장 목록에서 이번 여정의 승차·하차 위치를 찾는다. 같은 정류장을 두 번
  // 지나는 노선이 있어 순번을 먼저 보고, 순번이 없으면 이름으로 찾는다.
  (int, int) _journeyStopIndexes(
    ShuttleJourney journey,
    List<ScheduleStop> stops,
  ) {
    var originIndex = stops.indexWhere(
      (stop) => stop.stopOrder == journey.originStopOrder,
    );
    var destinationIndex = stops.indexWhere(
      (stop) => stop.stopOrder == journey.destinationStopOrder,
    );
    if (originIndex < 0) {
      originIndex = stops.indexWhere(
        (stop) =>
            stop.stationId == _result.originStationId ||
            _viewModel.logicalStationName(stop.stationName) ==
                _result.originStationName,
      );
    }
    if (destinationIndex < 0) {
      destinationIndex = stops.lastIndexWhere(
        (stop) =>
            stop.stationId == _result.destinationStationId ||
            _viewModel.logicalStationName(stop.stationName) ==
                _result.destinationStationName,
      );
    }
    return (originIndex, destinationIndex);
  }

  Widget _buildScheduleStopRow(
    BuildContext context,
    ScheduleStop stop, {
    required int index,
    required int lastIndex,
    required int originIndex,
    required int destinationIndex,
    ShuttleRunDelay? run,
  }) {
    final isOrigin = index == originIndex;
    final isDestination = index == destinationIndex;
    final isJourneyStop = isOrigin || isDestination;
    final isTerminal = index == lastIndex && !isJourneyStop;
    final onRide = originIndex >= 0 && destinationIndex > originIndex;
    final hintColor = Theme.of(context).hintColor;
    final mutedLine = Theme.of(context).dividerColor.withValues(alpha: 0.6);
    // 승차~하차 구간의 선만 셔틀 색으로 칠한다.
    final topLineColor = index == 0
        ? null
        : (onRide && index > originIndex && index <= destinationIndex
              ? _shuttleColor
              : mutedLine);
    final bottomLineColor = index == lastIndex
        ? null
        : (onRide && index >= originIndex && index < destinationIndex
              ? _shuttleColor
              : mutedLine);
    final stationId = stop.stationId;
    final timeContent = shuttleDelayedTimeContent(
      scheduledTime: stop.arrivalTime,
      stopOrder: stop.stopOrder,
      run: run,
    );
    final (stopName, direction) = _splitStopName(stop.stationName);
    final role = isOrigin
        ? '승차'
        : isDestination
        ? '하차'
        : isTerminal
        ? '종점'
        : null;

    // 정류장을 누르면 정류장 정보(지도·사진) 화면으로 이동
    return Semantics(
      button: stationId != null,
      label:
          '$stopName${direction == null ? '' : ' $direction'}'
          '${role == null ? '' : ', $role'}, '
          '${_spokenTime(stop.arrivalTime)}'
          '${timeContent.adjusted == null ? '' : ', 예상 ${_spokenTime(timeContent.adjusted!)}'}'
          '${timeContent.note == null ? '' : ', ${timeContent.note}'}',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: stationId == null
            ? null
            : () {
                HapticFeedback.lightImpact();
                Get.to(() => NaverMapStationDetailView(stationId: stationId));
              },
        child: SizedBox(
          height: 40,
          child: Row(
            children: [
              SizedBox(
                width: 12,
                child: Column(
                  children: [
                    Expanded(
                      child: Container(
                        width: 2,
                        color: topLineColor ?? Colors.transparent,
                      ),
                    ),
                    // 승차·하차는 크게 채우고, 중간 정류장은 작은 고리로 지나가는 선과
                    // 같은 색을 써서 선 위에 다른 색 점이 얹혀 보이지 않게 한다.
                    Container(
                      width: isJourneyStop ? 12 : 8,
                      height: isJourneyStop ? 12 : 8,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isJourneyStop
                            ? _shuttleColor
                            : Theme.of(context).cardColor,
                        border: isJourneyStop
                            ? null
                            : Border.all(
                                color:
                                    onRide &&
                                        index > originIndex &&
                                        index < destinationIndex
                                    ? _shuttleColor
                                    : hintColor.withValues(alpha: 0.5),
                                width: 2,
                              ),
                      ),
                    ),
                    Expanded(
                      child: Container(
                        width: 2,
                        color: bottomLineColor ?? Colors.transparent,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        stopName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: isJourneyStop ? 16 : 15,
                          fontWeight: isJourneyStop
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: isJourneyStop ? null : hintColor,
                        ),
                      ),
                    ),
                    if (direction != null) ...[
                      const SizedBox(width: 6),
                      Text(
                        direction,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isJourneyStop
                              ? FontWeight.w500
                              : FontWeight.normal,
                          color: hintColor,
                        ),
                      ),
                    ],
                    if (role != null) ...[
                      const SizedBox(width: 6),
                      _buildStopRoleChip(
                        context,
                        role,
                        emphasized: !isTerminal,
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // 확정 지연이면 원래 시각 취소선 + 예상 시각
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: ShuttleDelayedTime(
                  scheduledTime: stop.arrivalTime,
                  stopOrder: stop.stopOrder,
                  run: run,
                  style: TextStyle(
                    fontSize: isJourneyStop ? 16 : 15,
                    fontWeight: isJourneyStop
                        ? FontWeight.w600
                        : FontWeight.w500,
                    color: isJourneyStop
                        ? (Theme.of(context).brightness == Brightness.dark
                              ? Colors.redAccent
                              : _shuttleColor)
                        : hintColor,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              SizedBox(
                width: 20,
                child: stationId == null
                    ? null
                    : Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: hintColor.withValues(alpha: 0.6),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // 서버 정류장 이름 끝의 [출발]·[천캠방향] 같은 꼬리표를 떼어 낸다.
  // [출발]·[도착]은 승차·하차 칩과 뜻이 겹쳐 버리고, 방향은 이름 옆 작은 글자로 쓰도록 따로 돌려준다.
  (String, String?) _splitStopName(String rawName) {
    final match = RegExp(r'^(.*?)\s*\[([^\]]+)\]\s*$').firstMatch(rawName);
    if (match == null) return (rawName, null);
    final name = match.group(1)!.trim();
    final tag = match.group(2)!.trim();
    if (name.isEmpty) return (rawName, null);
    if (tag == '출발' || tag == '도착') return (name, null);
    // "천캠방향" → "천캠 방향"
    return (
      name,
      tag.replaceAllMapped(RegExp(r'(\S)방향$'), (m) => '${m[1]} 방향'),
    );
  }

  Widget _buildStopRoleChip(
    BuildContext context,
    String label, {
    required bool emphasized,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: emphasized
            ? _shuttleColor.withValues(alpha: isDark ? 0.25 : 0.1)
            : Theme.of(context).scaffoldBackgroundColor,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: emphasized
              ? (isDark ? Colors.redAccent : _shuttleColor)
              : Theme.of(context).hintColor,
        ),
      ),
    );
  }

  Future<void> _toggleJourneyExpansion(ShuttleJourney journey) async {
    final scheduleId = journey.scheduleId;
    if (_expandedScheduleId == scheduleId) {
      setState(() => _expandedScheduleId = null);
      return;
    }

    setState(() => _expandedScheduleId = scheduleId);
    _ensureExpandedCardVisible(scheduleId);
    if (_scheduleStopsCache.containsKey(scheduleId) ||
        _noScheduleStopIds.contains(scheduleId)) {
      return;
    }
    await _ensureStops(scheduleId);
    if (!mounted) return;
    _ensureExpandedCardVisible(scheduleId);
  }

  void _ensureExpandedCardVisible(int scheduleId) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _expandedScheduleId != scheduleId) return;
      final cardContext = _journeyCardKeys[scheduleId]?.currentContext;
      if (cardContext == null) return;
      Scrollable.ensureVisible(
        cardContext,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  // 펼친 회차의 제보 버튼. 손가락으로 누르기 쉽게 44pt 높이로 둔다.
  Widget _buildDelayReportButton(
    ShuttleJourney journey,
    List<ScheduleStop> stops,
  ) {
    final color = shuttleDelayRed(context);
    return SizedBox(
      height: 44,
      child: OutlinedButton.icon(
        key: const ValueKey('shuttle-delay-report-button'),
        onPressed: () => _openDelayReport(journey, stops),
        icon: Icon(Icons.campaign_outlined, size: 18, color: color),
        label: const Text('이 회차 지연 제보하기'),
        style: OutlinedButton.styleFrom(
          foregroundColor: color,
          side: BorderSide(color: color.withValues(alpha: 0.5)),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );
  }

  /// 카드 아래 바로 제보 영역. 승차 정류장 기준으로 지금 필요한 버튼만 보여 준다.
  ///
  /// - 방금 승차 정류장 도착을 알렸으면: "이 버스 타셨나요?" → 탑승 중 바
  /// - 승차 예정 5분 전 ~ 예정 시각: "방금 왔어요"
  /// - 예정 시각이 지났지만 도착 확인 전: "방금 왔어요" + "아직 안 왔어요"
  Widget? _buildQuickReport(ShuttleJourney journey) {
    if (!_isDelayActive) return null;
    final scheduleId = journey.scheduleId;
    final busy = _quickBusyIds.contains(scheduleId);

    if (_shouldAskBoarded(journey)) {
      return _buildQuickShell(
        key: ValueKey('journey-board-prompt-$scheduleId'),
        message: '이 버스 타셨나요? 타고 가면서 지나는 정류장을 한 번에 알려줄 수 있어요',
        buttons: [
          Expanded(
            child: ShuttleQuickReportButton(
              key: const ValueKey('journey-board-yes'),
              label: '네, 타고 있어요',
              primary: true,
              onPressed: () => _startRiding(journey),
            ),
          ),
          const SizedBox(width: 8),
          ShuttleQuickReportButton(
            key: const ValueKey('journey-board-no'),
            label: '아니요',
            onPressed: () =>
                setState(() => _boardPromptDismissedIds.add(scheduleId)),
          ),
        ],
      );
    }

    final phase = _boardingPhase(journey);
    if (phase == BoardingReportPhase.none) return null;

    // 버튼을 누르자마자 보낼 수 있게 정류장을 미리 받아 둔다.
    if (!_scheduleStopsCache.containsKey(scheduleId) &&
        !_noScheduleStopIds.contains(scheduleId) &&
        !_stopRequests.containsKey(scheduleId)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_ensureStops(scheduleId));
      });
    }

    final stops = _scheduleStopsCache[scheduleId];
    final isRouteOrigin =
        stops != null &&
        stops.isNotEmpty &&
        stops.first.stopOrder == journey.originStopOrder;
    final arrivedLabel = isRouteOrigin ? '방금 출발했어요' : '방금 왔어요';
    final stationName = _result.originStationName;

    final notYetButton = () {
      if (phase != BoardingReportPhase.awaiting) return null;
      final (originIndex, _) = stops == null
          ? (-1, -1)
          : _journeyStopIndexes(journey, stops);
      final stationId = originIndex >= 0 ? stops![originIndex].stationId : null;
      final recent = stationId == null
          ? null
          : recentRepeatReport(
              myReports: _delayService!.myReports,
              routeId: journey.routeId,
              stationId: stationId,
              type: ShuttleDelayReportType.notYet,
              now: _now(),
            );
      return ShuttleQuickReportButton(
        key: const ValueKey('journey-quick-not-yet'),
        label: recent == null
            ? (isRouteOrigin ? '아직 출발 안 했어요' : '아직 안 왔어요')
            : '제보함 ${formatClock(recent.reportedAt)}',
        onPressed: busy || recent != null
            ? null
            : () => _quickReport(journey, ShuttleDelayReportType.notYet),
      );
    }();

    return _buildQuickShell(
      key: ValueKey('journey-quick-report-$scheduleId'),
      message: phase == BoardingReportPhase.awaiting
          ? '$stationName에 버스가 왔나요? 지금 상황을 알려주세요'
          : '$stationName에 버스가 오면 알려주세요',
      buttons: [
        Expanded(
          child: ShuttleQuickReportButton(
            key: const ValueKey('journey-quick-arrived'),
            label: arrivedLabel,
            primary: true,
            loading: busy,
            onPressed: busy
                ? null
                : () => _quickReport(journey, ShuttleDelayReportType.arrived),
          ),
        ),
        if (notYetButton != null) ...[
          const SizedBox(width: 8),
          Expanded(child: notYetButton),
        ],
      ],
    );
  }

  Widget _buildQuickShell({
    required Key key,
    required String message,
    required List<Widget> buttons,
  }) {
    final hintColor = Theme.of(context).hintColor;
    return Padding(
      key: key,
      padding: const EdgeInsets.fromLTRB(16, 0, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            message,
            style: TextStyle(fontSize: 13, color: hintColor, height: 1.35),
          ),
          const SizedBox(height: 8),
          Row(children: buttons),
        ],
      ),
    );
  }

  Widget _buildStatusChip(String label, Color color) {
    return Container(
      margin: const EdgeInsets.only(left: 8),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        children: [
          Icon(Icons.event_busy, size: 44, color: Theme.of(context).hintColor),
          const SizedBox(height: 12),
          const Text('선택한 날짜에 운행하는 셔틀이 없습니다', textAlign: TextAlign.center),
          const SizedBox(height: 12),
          if (Platform.isIOS)
            Text(
              '상단에서 다른 날짜를 선택해주세요',
              style: TextStyle(
                color: Theme.of(context).hintColor,
                fontSize: 12,
              ),
            )
          else
            TextButton(onPressed: _selectDate, child: const Text('다른 날짜 선택')),
        ],
      ),
    );
  }

  Widget _buildAllJourneysEnded(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
      child: Column(
        children: [
          Text(
            '오늘 탈 수 있는 셔틀이 더 없어요.\n다음 날짜를 조회할까요?',
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).hintColor),
          ),
          const SizedBox(height: 4),
          TextButton(onPressed: _searchNextDate, child: const Text('조회하기')),
        ],
      ),
    );
  }

  // 결행(확정·의심) 회차는 다음 셔틀로 고르지 않는다.
  ShuttleJourney? _nextJourney() {
    if (!_isToday(_result.date)) return null;
    for (final journey in _result.journeys) {
      if (_delayFor(journey.scheduleId)?.isCancelledOrSuspected ?? false) {
        continue;
      }
      if (!_hasDeparted(journey)) return journey;
    }
    return null;
  }

  bool get _areAllJourneysCompletedToday =>
      _isToday(_result.date) &&
      _result.journeys.isNotEmpty &&
      _result.journeys.every(_hasDeparted);

  int _nextJourneyIndex() {
    if (!_isToday(_result.date)) return 0;
    // 도착 확인 전인 회차가 있으면 그 카드부터 보여 준다.
    final index = _result.journeys.indexWhere(
      (journey) => !_hasDeparted(journey) || _isAwaiting(journey),
    );
    return index < 0 ? 0 : index;
  }

  double _initialJourneyScrollOffset() {
    return _nextJourneyIndex() * _journeyCardExtent;
  }

  void _scrollToNextJourney() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_journeyScrollController.hasClients) return;
      final target =
          (_areAllJourneysCompletedToday
                  ? _journeyScrollController.position.maxScrollExtent
                  : _initialJourneyScrollOffset())
              .clamp(
                _journeyScrollController.position.minScrollExtent,
                _journeyScrollController.position.maxScrollExtent,
              );
      _journeyScrollController.jumpTo(target);
    });
  }

  // 확정 지연(3분 이상)이 있으면 그만큼 늦춘 시각으로 판단한다.
  bool _hasDeparted(ShuttleJourney journey) => _hasPassed(
    journey.originArrivalTime,
    delayMinutes: displayedStopDelay(
      _delayFor(journey.scheduleId),
      journey.originStopOrder,
    ),
  );

  // 도착 정류장 도착 시각이 지났는지 (운행 완료)
  bool _hasArrived(ShuttleJourney journey) => _hasPassed(
    journey.destinationArrivalTime,
    delayMinutes: displayedStopDelay(
      _delayFor(journey.scheduleId),
      journey.destinationStopOrder,
    ),
  );

  // 오늘 날짜에서 "HH:mm[:ss]" 시각(+지연)이 지났는지
  bool _hasPassed(String time, {int? delayMinutes}) {
    if (!_isToday(_result.date)) return false;
    final now = _now();
    final parts = time.split(':');
    final at = DateTime(
      now.year,
      now.month,
      now.day,
      int.parse(parts[0]),
      int.parse(parts[1]),
      parts.length > 2 ? int.parse(parts[2].split('.').first) : 0,
    ).add(Duration(minutes: delayMinutes ?? 0));
    return !at.isAfter(now);
  }

  bool _isToday(String date) {
    final parsed = DateFormat('yyyy-MM-dd').parse(date);
    final now = DateTime.now();
    return parsed.year == now.year &&
        parsed.month == now.month &&
        parsed.day == now.day;
  }

  String _shortTime(String value) {
    final parts = value.split(':');
    return parts.length >= 2 ? '${parts[0]}:${parts[1]}' : value;
  }

  String _weekday(DateTime date) =>
      const ['월', '화', '수', '목', '금', '토', '일'][date.weekday - 1];

  // 화면 읽기 프로그램이 "09:15"를 시각으로 읽도록 바꾼다.
  String _spokenTime(String value) {
    final parts = value.split(':');
    if (parts.length < 2) return value;
    return '${int.tryParse(parts[0]) ?? parts[0]}시 '
        '${int.tryParse(parts[1]) ?? parts[1]}분';
  }

  String _formatDate(String value) {
    final date = DateFormat('yyyy-MM-dd').parse(value);
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
    return '${DateFormat('yyyy년 MM월 dd일').format(date)} '
        '(${weekdays[date.weekday - 1]})';
  }

  // [showSkeleton]은 날짜를 바꿀 때만 켠다. 당겨서 새로고침은 기존 표시만 쓴다.
  Future<void> _reload({bool showSkeleton = false}) async {
    setState(() {
      _pendingReloads++;
      if (showSkeleton) _dateReloads++;
    });
    if (showSkeleton) {
      // 응답이 아주 빠르면 스켈레톤이 깜빡이기만 하므로 잠시 기다렸다 띄운다.
      _skeletonDelayTimer?.cancel();
      _skeletonDelayTimer = Timer(const Duration(milliseconds: 150), () {
        if (mounted && _dateReloads > 0) setState(() => _showSkeleton = true);
      });
    }
    // 당겨서 새로고침하면 지연 상태도 함께 받는다.
    final delayRefresh = _isToday(_displayDate)
        ? _delayService?.refresh()
        : null;
    try {
      final result = await _viewModel.searchJourneys();
      await delayRefresh;
      if (result != null && mounted) {
        setState(() => _result = result);
        _syncDelayPolling();
        _scrollToNextJourney();
      }
    } finally {
      if (mounted) {
        setState(() {
          _pendingReloads--;
          if (showSkeleton) _dateReloads--;
          if (_dateReloads == 0) {
            _skeletonDelayTimer?.cancel();
            _showSkeleton = false;
            // 불러오지 못했으면 날짜 표시도 지금 보이는 목록의 날짜로 되돌린다.
            _displayDate = _result.date;
          }
        });
      }
    }
  }

  Future<void> _selectDate() async {
    final current = DateFormat('yyyy-MM-dd').parse(_displayDate);
    final selected = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: _minimumSelectableDate(),
      lastDate: _maximumSelectableDate(),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(primary: _shuttleColor),
        ),
        child: child!,
      ),
    );
    if (selected == null) return;
    await _applySelectedDate(selected);
  }

  DateTime _minimumSelectableDate() {
    final date = DateTime.now().subtract(const Duration(days: 365));
    return DateTime(date.year, date.month, date.day);
  }

  DateTime _maximumSelectableDate() {
    final date = DateTime.now().add(const Duration(days: 365));
    return DateTime(date.year, date.month, date.day);
  }

  Future<void> _applySelectedDate(DateTime selected) async {
    final date = DateFormat('yyyy-MM-dd').format(selected);
    setState(() => _displayDate = date);
    _viewModel.selectDate(date);
    await _reload(showSkeleton: true);
  }

  Future<void> _searchNextDate() async {
    final current = DateFormat('yyyy-MM-dd').parse(_displayDate);
    await _applySelectedDate(current.add(const Duration(days: 1)));
  }
}
