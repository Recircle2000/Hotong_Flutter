import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hsro/core/constants/app_links.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/ai/widgets/ai_chat_surface.dart';
import 'package:hsro/features/auth/view/taxi_auth_gate_view.dart';
import 'package:hsro/features/city_bus/view/grouped_bus_view.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/notice/view/emergency_notice_detail_view.dart';
import 'package:hsro/features/notice/view/notice_detail_view.dart';
import 'package:hsro/features/notice/view/notice_list_view.dart';
import 'package:hsro/features/notice/viewmodel/notice_viewmodel.dart';
import 'package:hsro/features/shuttle/view/naver_map_station_detail_view.dart';
import 'package:hsro/features/shuttle/view/shuttle_route_selection_view.dart';
import 'package:hsro/features/shuttle/view/shuttle_station_map_view.dart';
import 'package:hsro/features/shuttle/viewmodel/shuttle_viewmodel.dart';
import 'package:hsro/features/subway/view/subway_view.dart';
import 'package:hsro/features/taxi/models/taxi_models.dart';
import 'package:hsro/features/taxi/widgets/taxi_theme.dart';
import 'package:hsro/features/weather/view/weather_view.dart';
import 'package:hsro/features/weather/widgets/animated_weather_icon.dart';
import 'package:hsro/features/weather/widgets/weather_hourly_card.dart';
import 'package:intl/intl.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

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
      AiCityBusCard c when c.isFromCurrentLocation => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CityBusCardWidget(card: c),
          const _OnDeviceLocationNotice(),
        ],
      ),
      AiCityBusCard c => _CityBusCardWidget(card: c),
      AiSubwayCard c => _SubwayCardWidget(card: c),
      AiTrainCard c => _TrainCardWidget(card: c),
      AiWeatherCard c => _WeatherCardWidget(card: c),
      AiNoticesCard c => _NoticesCardWidget(card: c),
      AiShuttleStationsCard c => _ShuttleStationsCardWidget(card: c),
      AiTaxiPartyCard c => _TaxiPartyCardWidget(card: c),
    };
  }
}

bool _isDark(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark;

// 교통수단을 구분하는 색. 다크에서는 어두운 면 위에서도 읽히게 밝힌다.
Color _shuttleColor(BuildContext context) =>
    _isDark(context) ? const Color(0xFFF0756A) : const Color(0xFFB83227);
Color _busColor(BuildContext context) =>
    _isDark(context) ? const Color(0xFF6BB5FF) : const Color(0xFF1A7FDB);
Color _subwayColor(BuildContext context) =>
    _isDark(context) ? const Color(0xFF7FA9FF) : const Color(0xFF0052A4);

Color _trainColor(BuildContext context) =>
    _isDark(context) ? const Color(0xFF5CCDBB) : const Color(0xFF0B7568);

class _CardShell extends StatelessWidget {
  const _CardShell({
    required this.child,
    this.onTap,
    this.bottomPadding = 16,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// 자체 여백이 있는 목록 줄로 끝나는 카드는 줄여서 쓴다.
  final double bottomPadding;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: EdgeInsets.fromLTRB(16, 10, 16, bottomPadding),
      child: SizedBox(width: double.infinity, child: child),
    );
    return Material(
      color: AiChatSurface.card(context),
      clipBehavior: Clip.antiAlias,
      borderRadius: BorderRadius.circular(AiChatSurface.radius),
      child: onTap == null
          ? content
          : InkWell(
              onTap: () {
                HapticFeedback.lightImpact();
                onTap!();
              },
              child: content,
            ),
    );
  }
}

/// 모든 카드의 첫 줄. 무엇에 대한 카드인지와 오른쪽 동작을 같은 자리에 둔다.
class _CardHeader extends StatelessWidget {
  const _CardHeader({
    required this.icon,
    required this.color,
    required this.label,
    this.trailing = const _Caret(),
  });

  final IconData icon;
  final Color color;
  final String label;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 32),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: UpcomingDepartureColors.secondary(context),
                fontFeatures: tabularFigures,
              ),
            ),
          ),
          const SizedBox(width: 8),
          trailing,
        ],
      ),
    );
  }
}

class _Caret extends StatelessWidget {
  const _Caret({this.label});

  /// 화살표 앞에 붙는 짧은 안내 (예: 지도 보기).
  final String? label;

  @override
  Widget build(BuildContext context) {
    final color = UpcomingDepartureColors.muted(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null) ...[
          Text(label!, style: TextStyle(fontSize: 13, color: color)),
          const SizedBox(width: 2),
        ],
        Icon(PhosphorIconsRegular.caretRight, size: 16, color: color),
      ],
    );
  }
}

class _CardTitle extends StatelessWidget {
  const _CardTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 17,
      height: 1.35,
      fontWeight: FontWeight.w600,
      color: UpcomingDepartureColors.title(context),
    ),
  );
}

/// 보여줄 편이 없을 때의 안내.
class _CardMessage extends StatelessWidget {
  const _CardMessage(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: 15,
      height: 1.4,
      color: UpcomingDepartureColors.secondary(context),
    ),
  );
}

/// 시간표 종류·총 편수처럼 참고로만 보는 마지막 줄.
class _CardFooter extends StatelessWidget {
  const _CardFooter(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 13,
        height: 1.4,
        color: UpcomingDepartureColors.muted(context),
        fontFeatures: tabularFigures,
      ),
    ),
  );
}

/// 교통 카드가 함께 쓰는 한 줄. 시각(또는 노선) · 설명 · 남은 시간의 자리를 맞춘다.
class _TransitRow extends StatelessWidget {
  const _TransitRow({
    required this.lead,
    this.leadColor,
    this.route,
    this.routeColor,
    this.label,
    this.badge,
    this.trailing,
    this.trailingColor,
  });

  /// 왼쪽 고정폭 칸. [leadColor]가 있으면 시각 대신 노선명으로 본다.
  final String lead;
  final Color? leadColor;
  final String? route;
  final Color? routeColor;
  final String? label;
  final _MiniBadge? badge;
  final String? trailing;

  /// 값이 있으면 오른쪽 글을 강조한다. 바로 다음 편·곧 도착할 버스에 쓴다.
  final Color? trailingColor;

  /// 글씨 크기를 감안한 폭이 이보다 좁으면 오른쪽 글을 아랫줄로 내린다.
  static const _stackBelowWidth = 250.0;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scaler = MediaQuery.textScalerOf(context);
      final stacked = constraints.maxWidth < scaler.scale(_stackBelowWidth);
      final trailingText = trailing == null
          ? null
          : Text(
              trailing!,
              style: TextStyle(
                fontSize: 13,
                fontWeight: trailingColor == null
                    ? FontWeight.w400
                    : FontWeight.w600,
                color: trailingColor ?? UpcomingDepartureColors.muted(context),
                fontFeatures: tabularFigures,
              ),
            );
      final description = _buildDescription(context);

      return Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          SizedBox(
            width: scaler.scale(70),
            child: Text(
              lead,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: leadColor == null ? 21 : 17,
                height: 1.25,
                fontWeight: FontWeight.w600,
                color: leadColor ?? UpcomingDepartureColors.title(context),
                fontFeatures: tabularFigures,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: stacked && trailingText != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [description, trailingText],
                  )
                : description,
          ),
          if (!stacked && trailingText != null) ...[
            const SizedBox(width: 8),
            trailingText,
          ],
        ],
      );
    },
  );

  Widget _buildDescription(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.baseline,
    textBaseline: TextBaseline.alphabetic,
    children: [
      if (route != null) ...[
        Text(
          route!,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: routeColor,
          ),
        ),
        const SizedBox(width: 6),
      ],
      if (label != null)
        Flexible(
          child: Text(
            label!,
            maxLines: '\n'.allMatches(label!).length + 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              color: UpcomingDepartureColors.secondary(context),
              fontFeatures: tabularFigures,
            ),
          ),
        ),
      if (badge != null) ...[
        if (label != null) const SizedBox(width: 6),
        // 작은 글씨라 기준선만 맞추면 처져 보여 살짝 올린다.
        Transform.translate(offset: const Offset(0, -1), child: badge),
      ],
    ],
  );
}

String? _leftLabel(int? minutes) =>
    minutes == null ? null : '${formatMinutesLeft(minutes)} 뒤';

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

  _MiniBadge? _badgeFor(int index) {
    final card = widget.card;
    if (card.journeys[index].isLastBus) {
      return const _MiniBadge(label: '막차', isAlert: true);
    }
    if (index != 0) return null;
    if (card.intent == ShuttleQueryIntent.first) {
      return const _MiniBadge(label: '첫차');
    }
    if (card.intent == ShuttleQueryIntent.arriveBy &&
        card.journeys.length > 1) {
      return const _MiniBadge(label: '추천');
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

    return _CardShell(
      onTap: () => Get.to(() => const ShuttleRouteSelectionView()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeader(
            icon: PhosphorIconsRegular.van,
            color: _shuttleColor(context),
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
                    _CardTitle('${card.origin} → ${card.destination}'),
                    const SizedBox(height: 12),
                    if (journeys.isEmpty)
                      _CardMessage(
                        card.lastDeparture == null
                            ? '직통 운행 편이 없어요'
                            : (card.arriveBy != null
                                  ? '${card.arriveBy} 이전에 도착하는 편이 없어요'
                                  : '조건에 맞는 편이 없어요 (막차 ${card.lastDeparture})'),
                      )
                    else
                      for (final (i, item) in journeys.indexed) ...[
                        if (i > 0) const SizedBox(height: 10),
                        _TransitRow(
                          lead: item.departureTime,
                          label: '${item.arrivalTime} 도착',
                          badge: _badgeFor(i),
                          trailing:
                              _leftLabel(item.minutesLeft) ??
                              '약 ${item.durationMinutes}분',
                          trailingColor: i == 0 && item.minutesLeft != null
                              ? UpcomingDepartureColors.title(context)
                              : null,
                        ),
                      ],
                    if (footerParts.isNotEmpty)
                      _CardFooter(footerParts.join(' · ')),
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

class _ShuttleDeparturesCardWidget extends StatelessWidget {
  const _ShuttleDeparturesCardWidget({required this.card});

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

    return _CardShell(
      onTap: () => Get.to(() => const ShuttleRouteSelectionView()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeader(
            icon: PhosphorIconsRegular.van,
            color: _shuttleColor(context),
            label: '셔틀 · ${card.dateLabel}',
          ),
          const SizedBox(height: 4),
          _CardTitle(
            '${card.campus}캠퍼스 출발${hasAfterTime ? ' · ${card.afterTime} 이후' : ''}',
          ),
          const SizedBox(height: 12),
          if (card.departures.isEmpty)
            _CardMessage(
              card.lastDeparture == null
                  ? '운행 예정인 셔틀이 없어요'
                  : '해당 시간에 출발하는 셔틀이 없어요 (막차 ${card.lastDeparture})',
            )
          else
            for (final (i, item) in card.departures.take(4).indexed) ...[
              if (i > 0) const SizedBox(height: 10),
              _TransitRow(
                lead: item.departureTime,
                label: item.routeName,
                badge: item.isLastBus
                    ? const _MiniBadge(label: '막차', isAlert: true)
                    : null,
                trailing: _leftLabel(item.minutesLeft),
                trailingColor: i == 0
                    ? UpcomingDepartureColors.title(context)
                    : null,
              ),
            ],
          if (footerParts.isNotEmpty) _CardFooter(footerParts.join(' · ')),
        ],
      ),
    );
  }
}

/// 현재 위치를 써서 기기 안에서 만든 답변임을 카드 바로 아래에 알리고, 누르면 이유를 펼친다.
class _OnDeviceLocationNotice extends StatefulWidget {
  const _OnDeviceLocationNotice();

  @override
  State<_OnDeviceLocationNotice> createState() =>
      _OnDeviceLocationNoticeState();
}

class _OnDeviceLocationNoticeState extends State<_OnDeviceLocationNotice> {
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
                '호통은 개인정보 보호를 위해 개인 위치정보를 서버로 전송하지 않아요. '
                '그래서 가까운 정류장을 찾고 답변하는 일은 기기 안에서 했어요.',
                style: style.copyWith(height: 1.5),
              ),
            ),
        ],
      ),
    );
  }
}

class _TaxiPartyCardWidget extends StatelessWidget {
  const _TaxiPartyCardWidget({required this.card});

  final AiTaxiPartyCard card;

  void _open({String? partyId, TaxiPartyDraft? draft}) {
    HapticFeedback.lightImpact();
    Get.to(() => TaxiAuthGateView(partyId: partyId, draft: draft));
  }

  @override
  Widget build(BuildContext context) {
    final myPartyId = card.myPartyId;
    final (buttonLabel, onPressed) = card.needsLogin
        ? ('로그인하기', () => _open())
        : myPartyId != null
        ? ('내 택시팟 보기', () => _open(partyId: myPartyId))
        : ('이 조건으로 만들기', () => _open(draft: card.draft));
    // 참여할 팟이 있으면 만들기는 보조 동작이다.
    final isSecondary = card.parties.isNotEmpty && !card.isOtherTime;
    const padding = EdgeInsets.symmetric(horizontal: 16, vertical: 12);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    final label = Text(
      buttonLabel,
      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    );

    return _CardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CardHeader(
            icon: PhosphorIconsRegular.taxi,
            color: taxiAccentText(context),
            label: card.needsLogin ? card.label : '택시팟 · ${card.label}',
            trailing: const SizedBox.shrink(),
          ),
          const SizedBox(height: 4),
          _CardTitle(card.title),
          if (!card.needsLogin) ...[
            const SizedBox(height: 8),
            if (card.isOtherTime) const _CardMessage('다른 시간에 출발하는 팟이에요'),
            if (card.parties.isEmpty) const _CardMessage('조건에 맞는 팟이 아직 없어요'),
            for (final party in card.parties)
              Semantics(
                button: true,
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => _open(partyId: party.id),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: _TransitRow(
                            lead: DateFormat('HH:mm').format(party.departureAt),
                            label: card.hasFullRoute
                                ? party.departureSummary
                                : '${party.departureLocation.name} → '
                                      '${party.destinationLocation.name}',
                            trailing: '${party.remainingSeats}자리 남음',
                          ),
                        ),
                        const SizedBox(width: 4),
                        const _Caret(),
                      ],
                    ),
                  ),
                ),
              ),
          ],
          const SizedBox(height: 12),
          if (isSecondary)
            OutlinedButton(
              onPressed: onPressed,
              style: OutlinedButton.styleFrom(
                foregroundColor: UpcomingDepartureColors.title(context),
                side: BorderSide(color: UpcomingDepartureColors.hairline(context)),
                padding: padding,
                shape: shape,
              ),
              child: label,
            )
          else
            FilledButton(
              onPressed: onPressed,
              style: FilledButton.styleFrom(
                backgroundColor: taxiAccent,
                foregroundColor: taxiAccentForeground,
                padding: padding,
                shape: shape,
              ),
              child: label,
            ),
        ],
      ),
    );
  }
}

class _CityBusCardWidget extends StatelessWidget {
  const _CityBusCardWidget({required this.card});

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

    return _CardShell(
      onTap: () => Get.to(() => CityBusGroupedView(forcedCampus: card.campus)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeader(
            icon: PhosphorIconsRegular.bus,
            color: _busColor(context),
            label: headerSubtitle,
          ),
          const SizedBox(height: 4),
          _CardTitle(titleText),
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
        _CardMessage(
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
        _CardFooter(
          '기점(${next.origin?.isNotEmpty == true ? next.origin : card.departureOrigin}) 다음 출발: '
          '${next.routeName} ${next.departureTime}'
          '${next.minutesLeft != null ? ' (${formatMinutesLeft(next.minutesLeft!)} 뒤)' : ''}'
          '${card.routeNote?.isNotEmpty == true ? '\n${card.routeNote}' : ''}',
        )
      else if (card.routeNote?.isNotEmpty == true)
        _CardFooter(card.routeNote!),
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
        _CardMessage(
          card.lastDeparture == null
              ? '조건에 맞는 시내버스가 없어요'
              : '해당 시간에 출발하는 버스가 없어요 (막차 ${card.lastDeparture})',
        )
      else
        for (final (i, item) in card.departures.take(4).indexed) ...[
          if (i > 0) const SizedBox(height: 10),
          _TransitRow(
            lead: item.departureTime,
            route: item.routeName,
            routeColor: _busColor(context),
            // 목적지를 정해 물었으면 제목에 이미 있으니 줄마다 되풀이하지 않는다.
            label:
                item.destination.isNotEmpty &&
                    (!_hasDestinationFilter || item.minutesLeft == null)
                ? item.destination
                : null,
            badge: item.isLastBus
                ? const _MiniBadge(label: '막차', isAlert: true)
                : null,
            trailing: _leftLabel(item.minutesLeft),
            trailingColor: i == 0
                ? UpcomingDepartureColors.title(context)
                : null,
          ),
        ],
      if (footerParts.isNotEmpty) _CardFooter(footerParts.join(' · ')),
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
            _TransitRow(
              lead: item.departureTime,
              route: item.routeName,
              routeColor: _busColor(context),
              label: showsDestinations ? item.destination : null,
              badge: item.isLastBus
                  ? const _MiniBadge(label: '막차', isAlert: true)
                  : null,
              trailing: _leftLabel(item.minutesLeft),
              trailingColor: i == 0
                  ? UpcomingDepartureColors.title(context)
                  : null,
            ),
          ]
        else
          _CardMessage(
            next == null ? '지금 오는 버스와 오늘 남은 출발이 없어요' : '지금 오는 버스가 없어요',
          ),
        if (next != null && (live.isNotEmpty || !boardsAtTerminus))
          _CardFooter(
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
    final busColor = _busColor(context);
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
        _TransitRow(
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

class _SubwayCardWidget extends StatelessWidget {
  const _SubwayCardWidget({required this.card});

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
    final lineColor = _subwayColor(context);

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

    return _CardShell(
      onTap: () => Get.to(() => SubwayView(stationName: card.stationName)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeader(
            icon: PhosphorIconsRegular.trainSimple,
            color: lineColor,
            label: headerParts.join(' · '),
          ),
          const SizedBox(height: 4),
          _CardTitle('${card.stationName}역'),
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
            const _CardMessage('조건에 맞는 열차가 없어요')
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
                _TransitRow(
                  lead: train.departureTime,
                  label: '${train.destination}행',
                  badge: train.isExpress
                      ? const _MiniBadge(label: '급행', isAlert: true)
                      : null,
                  trailing: _leftLabel(train.minutesLeft),
                  trailingColor: i == 0 ? titleColor : null,
                ),
              ],
            ],
        ],
      ),
    );
  }
}

class _TrainCardWidget extends StatelessWidget {
  const _TrainCardWidget({required this.card});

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

    return _CardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeader(
            icon: PhosphorIconsRegular.train,
            color: _trainColor(context),
            label: [
              card.trainType == '전체' ? '기차' : card.trainType,
              card.dateLabel,
              if (condition != null) condition,
            ].join(' · '),
            trailing: const SizedBox.shrink(),
          ),
          const SizedBox(height: 4),
          _CardTitle(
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
              _TransitRow(
                lead: train.departureTime,
                label: card.destinations.length == 1
                    ? '${train.arrivalTime} 도착'
                    : [
                        '${train.destination} ${train.arrivalTime} 도착',
                        for (final stop in train.laterStops)
                          '${stop.station} ${stop.arrivalTime} 도착',
                      ].join('\n'),
                badge: train.isTourist
                    ? const _MiniBadge(label: '관광열차', isAlert: true)
                    : isKtxOnly
                    ? null
                    : _MiniBadge(label: train.kind),
                // 한 시간이 넘으면 글이 길어져 도착 시각을 가린다.
                trailing: (train.minutesLeft ?? 60) < 60
                    ? _leftLabel(train.minutesLeft)
                    : null,
                trailingColor: i == 0 ? titleColor : null,
              ),
            ],
          ],
          _CardFooter(notes.join('\n')),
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

class _WeatherCardWidget extends StatelessWidget {
  const _WeatherCardWidget({required this.card});

  final AiWeatherCard card;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);

    final hasRange = card.minTemp != null || card.maxTemp != null;
    final isRangeHeadline = card.temperature == null && hasRange;
    final headlineTemp = isRangeHeadline
        ? '${temperatureText(card.minTemp)} / ${temperatureText(card.maxTemp)}'
        : temperatureText(card.temperature);
    final meta = <String>[
      if (!isRangeHeadline && hasRange)
        '최저 ${temperatureText(card.minTemp)} · 최고 ${temperatureText(card.maxTemp)}',
      if (card.rainProbability != null) '강수확률 ${card.rainProbability}%',
      if (card.humidity != null) '습도 ${card.humidity}%',
    ];
    final description = card.message != null && card.message!.isNotEmpty
        ? card.message!
        : meta.join(' · ');

    return _CardShell(
      onTap: () => Get.to(() => const WeatherView()),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeader(
            icon: PhosphorIconsRegular.thermometerSimple,
            color: secondaryColor,
            label: card.targetLabel != null && card.targetLabel!.isNotEmpty
                ? '${card.campus}캠퍼스 · ${card.targetLabel}'
                : '${card.campus}캠퍼스 날씨',
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.end,
                      spacing: 8,
                      children: [
                        Text(
                          headlineTemp,
                          style: TextStyle(
                            fontSize: 30,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                            color: titleColor,
                            fontFeatures: tabularFigures,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            card.condition.label,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: titleColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          height: 1.4,
                          color: secondaryColor,
                          fontFeatures: tabularFigures,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              AnimatedWeatherIcon(
                condition: card.condition,
                isDay: card.isDay,
                size: 48,
              ),
            ],
          ),
          if (card.hourlyItems.isNotEmpty) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                for (final item in card.hourlyItems.take(5))
                  Expanded(child: _WeatherHour(item: item)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _WeatherHour extends StatelessWidget {
  const _WeatherHour({required this.item});

  final AiWeatherHourlyItem item;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final mutedColor = UpcomingDepartureColors.muted(context);

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
      decoration: item.isTarget
          ? BoxDecoration(
              color: AiChatSurface.inset(context),
              borderRadius: BorderRadius.circular(12),
            )
          : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            item.time,
            style: TextStyle(
              fontSize: 12,
              fontWeight: item.isTarget ? FontWeight.w600 : FontWeight.w400,
              color: item.isTarget ? titleColor : mutedColor,
              fontFeatures: tabularFigures,
            ),
          ),
          const SizedBox(height: 6),
          AnimatedWeatherIcon(
            condition: item.condition,
            isDay: item.isDay,
            size: 20,
          ),
          const SizedBox(height: 6),
          Text(
            temperatureText(item.temperature),
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: titleColor,
              fontFeatures: tabularFigures,
            ),
          ),
          if (item.rainProbability != null) ...[
            const SizedBox(height: 2),
            Text(
              '${item.rainProbability}%',
              style: TextStyle(
                fontSize: 12,
                color: item.rainProbability! >= 40
                    ? _busColor(context)
                    : mutedColor,
                fontFeatures: tabularFigures,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 공지·정류장 목록이 함께 쓰는 한 줄.
class _ListRow extends StatelessWidget {
  const _ListRow({
    required this.title,
    required this.onTap,
    this.subtitle,
    this.titleMaxLines = 1,
  });

  final String title;
  final String? subtitle;
  final int titleMaxLines;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: titleMaxLines,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      height: 1.4,
                      fontWeight: FontWeight.w500,
                      color: UpcomingDepartureColors.title(context),
                    ),
                  ),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: UpcomingDepartureColors.muted(context),
                        fontFeatures: tabularFigures,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            const _Caret(),
          ],
        ),
      ),
    );
  }
}

class _NoticesCardWidget extends StatelessWidget {
  const _NoticesCardWidget({required this.card});

  final AiNoticesCard card;

  String _noticeTypeLabel(String rawType) {
    return switch (rawType.toLowerCase()) {
      'shuttle' => '셔틀버스',
      'citybus' => '시내버스',
      'update' => '업데이트',
      _ => '앱',
    };
  }

  void _openNoticeList() {
    HapticFeedback.lightImpact();
    if (!Get.isRegistered<NoticeViewModel>()) {
      Get.put(NoticeViewModel());
    }
    Get.to(() => const NoticeListView());
  }

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);

    return _CardShell(
      bottomPadding: card.notices.isEmpty ? 16 : 6,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _openNoticeList,
            child: _CardHeader(
              icon: PhosphorIconsRegular.megaphoneSimple,
              color: UpcomingDepartureColors.secondary(context),
              label: card.keyword == null
                  ? '최근 공지사항'
                  : '"${card.keyword}" 공지사항',
              trailing: const _Caret(label: '전체 보기'),
            ),
          ),
          for (final notice in card.emergencyNotices)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.lightImpact();
                  Get.to(() => EmergencyNoticeDetailView(notice: notice));
                },
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFB42318).withValues(
                      alpha: _isDark(context) ? 0.18 : 0.06,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const _MiniBadge(label: '긴급', isAlert: true),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          notice.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            height: 1.4,
                            color: titleColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      const _Caret(),
                    ],
                  ),
                ),
              ),
            ),
          if (card.emergencyNotices.isNotEmpty && card.notices.isNotEmpty)
            const SizedBox(height: 4),
          for (final (i, notice) in card.notices.indexed) ...[
            if (i > 0) const _RowDivider(),
            _ListRow(
              title: notice.title,
              titleMaxLines: 2,
              subtitle: [
                if (card.pinnedNoticeIds.contains(notice.id)) '고정',
                _noticeTypeLabel(notice.noticeType),
                DateFormat('yyyy.MM.dd').format(notice.createdAt.toLocal()),
              ].join(' · '),
              onTap: () {
                HapticFeedback.lightImpact();
                Get.to(() => NoticeDetailView(notice: notice));
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _RowDivider extends StatelessWidget {
  const _RowDivider();

  @override
  Widget build(BuildContext context) => Divider(
    height: 1,
    thickness: 1,
    color: UpcomingDepartureColors.hairline(context),
  );
}

class _ShuttleStationsCardWidget extends StatefulWidget {
  const _ShuttleStationsCardWidget({required this.card});

  final AiShuttleStationsCard card;

  @override
  State<_ShuttleStationsCardWidget> createState() =>
      _ShuttleStationsCardWidgetState();
}

class _ShuttleStationsCardWidgetState
    extends State<_ShuttleStationsCardWidget> {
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

    return _CardShell(
      bottomPadding: hasMore ? 16 : 6,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _openAllStationsMap,
            child: _CardHeader(
              icon: PhosphorIconsRegular.mapPin,
              color: _shuttleColor(context),
              label: '셔틀 정류장 위치 · $total곳',
              trailing: const _Caret(label: '지도 보기'),
            ),
          ),
          for (final (i, station) in visibleStations.indexed) ...[
            if (i > 0) const _RowDivider(),
            _ListRow(
              title: station.name,
              subtitle: station.description?.trim().isNotEmpty == true
                  ? station.description
                  : null,
              onTap: () => _openStationDetail(station.id),
            ),
          ],
          if (hasMore) ...[
            const _RowDivider(),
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
    return _CardShell(
      onTap: station.id > 0 ? () => _openStationDetail(station.id) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _CardHeader(
            icon: PhosphorIconsRegular.mapPin,
            color: _shuttleColor(context),
            label: '셔틀 정류장 위치',
            trailing: station.id > 0
                ? const _Caret(label: '지도 보기')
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
                    _CardTitle(station.name),
                    const SizedBox(height: 6),
                    _CardMessage(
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

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.label, this.isAlert = false});

  final String label;
  final bool isAlert;

  @override
  Widget build(BuildContext context) {
    final isDark = _isDark(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: isAlert
            ? (isDark
                  ? const Color(0xFFF0756A).withValues(alpha: 0.18)
                  : const Color(0xFFFDECEA))
            : AiChatSurface.inset(context),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          height: 1.2,
          fontWeight: FontWeight.w600,
          color: isAlert
              ? (isDark ? const Color(0xFFFF8A80) : const Color(0xFFB42318))
              : UpcomingDepartureColors.secondary(context),
        ),
      ),
    );
  }
}
