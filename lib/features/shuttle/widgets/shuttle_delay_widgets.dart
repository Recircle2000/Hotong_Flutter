// 셔틀 지연 제보 표시 위젯 (회차 배지, 정류장 시간 칸, 섹션 캡션)
import 'package:flutter/material.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/utils/shuttle_delay_logic.dart';

const Color kShuttleRed = Color(0xFFB83227);
const String kShuttleDelayFootnote = '이용자 제보 기반 예상이에요';

/// 셔틀 빨강. 다크 모드에서는 밝은 톤으로 대비를 맞춘다.
Color shuttleDelayRed(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? Colors.redAccent
    : kShuttleRed;

Color _muted(BuildContext context) => Theme.of(context).hintColor;

/// 배지 문구와 강조 여부. 보여 줄 게 없으면 null.
///
/// [boardingStopOrder]를 주면 그 정류장이나 앞 정류장의 "아직 안 왔어요"만 센다.
({String label, bool emphasized})? shuttleDelayBadgeContent(
  ShuttleRunDelay? run, {
  int? boardingStopOrder,
}) {
  if (run == null) return null;
  switch (run.status) {
    case ShuttleRunDelayStatus.cancelled:
      return (label: '운행 안 함', emphasized: true);
    case ShuttleRunDelayStatus.suspectedCancelled:
      return (label: '운행 안 함 의심', emphasized: false);
    case ShuttleRunDelayStatus.delayed:
      final delay = confirmedRunDelay(run);
      if (delay != null) return (label: '$delay분 지연', emphasized: true);
      if (run.confirmed) return null;
      return (label: '지연 제보 ${run.reporterCount}명', emphasized: false);
    case ShuttleRunDelayStatus.notYet:
      final count = boardingStopOrder == null
          ? run.notYet?.count ?? 0
          : run.notYet?.forStop(boardingStopOrder)?.count ?? 0;
      if (count <= 0) return null;
      return (label: '미도착 제보 $count명', emphasized: false);
    case ShuttleRunDelayStatus.skipped:
      if (run.skippedStops.isEmpty) return null;
      final confirmed = run.skippedStops.any((stop) => stop.confirmed);
      if (confirmed) return (label: '만차 직행', emphasized: true);
      final count = run.skippedStops
          .map((stop) => stop.count)
          .fold<int>(0, (a, b) => a > b ? a : b);
      return (label: '직행 제보 $count명', emphasized: false);
    case ShuttleRunDelayStatus.unknown:
      return null;
  }
}

/// 시간표 회차 행 배지
class ShuttleDelayBadge extends StatelessWidget {
  const ShuttleDelayBadge({
    super.key,
    required this.run,
    this.finished = false,
    this.boardingStopOrder,
  });

  final ShuttleRunDelay? run;

  /// 운행이 끝난 회차는 흐리게 보여 준다.
  final bool finished;

  /// 여정처럼 타는 정류장이 정해진 화면에서 넘긴다.
  final int? boardingStopOrder;

  @override
  Widget build(BuildContext context) {
    final content = shuttleDelayBadgeContent(
      run,
      boardingStopOrder: boardingStopOrder,
    );
    if (content == null) return const SizedBox.shrink();
    final color = content.emphasized
        ? shuttleDelayRed(context)
        : _muted(context);
    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        content.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
    return Opacity(
      key: const ValueKey('shuttle-delay-badge'),
      opacity: finished ? 0.45 : 1,
      child: badge,
    );
  }
}

/// 정류장 시간 칸에 그릴 내용
class ShuttleDelayedTimeContent {
  const ShuttleDelayedTimeContent({
    required this.original,
    this.adjusted,
    this.note,
    this.noteEmphasized = false,
    this.strike = false,
  });

  final String original;
  final String? adjusted;
  final String? note;
  final bool noteEmphasized;
  final bool strike;

  String get semanticsLabel {
    if (adjusted != null) return '원래 $original, 예상 $adjusted';
    if (strike && note != null) return '원래 $original, $note';
    if (note != null) return '$original, $note';
    return original;
  }
}

ShuttleDelayedTimeContent shuttleDelayedTimeContent({
  required String scheduledTime,
  required int stopOrder,
  ShuttleRunDelay? run,
  bool compact = false,
}) {
  final original = scheduledTime.length > 5
      ? scheduledTime.substring(0, 5)
      : scheduledTime;
  if (run == null) return ShuttleDelayedTimeContent(original: original);

  // 만차 직행 예고
  final skipped = run.skippedAt(stopOrder);
  if (skipped != null && !run.isCancelledOrSuspected) {
    if (skipped.confirmed) {
      return ShuttleDelayedTimeContent(
        original: original,
        strike: true,
        note: compact ? '직행' : '안 서고 직행 · 제보 ${skipped.count}명',
        noteEmphasized: true,
      );
    }
    return ShuttleDelayedTimeContent(
      original: original,
      note: compact ? '직행 제보' : '직행 제보 ${skipped.count}명',
    );
  }

  if (run.isCancelledOrSuspected) {
    return ShuttleDelayedTimeContent(
      original: original,
      strike: true,
      note: '운행 안 함',
      noteEmphasized: run.isCancelled,
    );
  }

  final delay = displayedStopDelay(run, stopOrder);
  if (delay != null) {
    return ShuttleDelayedTimeContent(
      original: original,
      adjusted: adjustedTimeLabel(scheduledTime, delay),
      strike: true,
    );
  }
  return ShuttleDelayedTimeContent(original: original);
}

/// 정류장 시간 칸. 확정 지연이면 원래 시간 취소선 + 보정 시간.
///
/// [vertical]이면 보정 시간(굵게)과 원래 시간(작게)을 두 줄로 쌓는다.
class ShuttleDelayedTime extends StatelessWidget {
  const ShuttleDelayedTime({
    super.key,
    required this.scheduledTime,
    required this.stopOrder,
    required this.style,
    this.run,
    this.vertical = false,
  });

  final String scheduledTime;
  final int stopOrder;
  final ShuttleRunDelay? run;
  final TextStyle style;
  final bool vertical;

  @override
  Widget build(BuildContext context) {
    final content = shuttleDelayedTimeContent(
      scheduledTime: scheduledTime,
      stopOrder: stopOrder,
      run: run,
      compact: vertical,
    );
    final red = shuttleDelayRed(context);
    final muted = _muted(context);
    final small = (style.fontSize ?? 14) - 3;

    final originalText = Text(
      content.original,
      style: content.strike
          ? style.copyWith(
              decoration: TextDecoration.lineThrough,
              decorationColor: muted,
              color: muted,
              fontWeight: FontWeight.w400,
              fontSize: content.adjusted != null || vertical ? small : null,
            )
          : style,
    );

    final children = <Widget>[];
    if (content.adjusted != null) {
      final adjusted = Text(
        content.adjusted!,
        style: style.copyWith(color: red, fontWeight: FontWeight.w700),
      );
      if (vertical) {
        children
          ..add(adjusted)
          ..add(originalText);
      } else {
        children
          ..add(originalText)
          ..add(const SizedBox(width: 4))
          ..add(adjusted);
      }
    } else {
      children.add(originalText);
      if (content.note != null) {
        final note = Text(
          content.note!,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: vertical ? 10 : 11,
            fontWeight: FontWeight.w600,
            color: content.noteEmphasized ? red : muted,
          ),
        );
        if (vertical) {
          children.add(note);
        } else {
          children
            ..add(const SizedBox(width: 4))
            ..add(Flexible(child: note));
        }
      }
    }

    final body = vertical
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          )
        : Row(mainAxisSize: MainAxisSize.min, children: children);

    return Semantics(
      label: content.semanticsLabel,
      excludeSemantics: true,
      child: body,
    );
  }
}

/// 캡션 한 줄
class ShuttleDelayCaptionLine {
  const ShuttleDelayCaptionLine(this.text, {this.emphasized = false});

  final String text;
  final bool emphasized;
}

/// [boardingStopOrder]를 주면 "아직 안 왔어요"는 그 정류장이나 앞 정류장 제보 중
/// 가장 가까운 것 하나만 보여 준다. 없으면 회차 전체를 보는 화면이라 정류장마다 보여 준다.
List<ShuttleDelayCaptionLine> shuttleDelayCaptionLines(
  ShuttleRunDelay? run, {
  List<ScheduleStop> stops = const [],
  int? boardingStopOrder,
}) {
  if (run == null) return const [];
  if (run.isCancelled) {
    return const [ShuttleDelayCaptionLine('운행하지 않아요', emphasized: true)];
  }
  if (run.isSuspectedCancelled) {
    return [
      ShuttleDelayCaptionLine('운행하지 않은 것 같아요 · 제보 ${run.cancelReporterCount}명'),
    ];
  }

  final lines = <ShuttleDelayCaptionLine>[];
  final asOf = run.asOf == null ? null : formatClock(run.asOf!);
  final delay = confirmedRunDelay(run);
  if (delay != null) {
    lines.add(
      ShuttleDelayCaptionLine(
        [
          '$delay분 지연 예상',
          '${run.reporterCount}명 제보',
          if (asOf != null) '$asOf 기준',
        ].join(' · '),
        emphasized: true,
      ),
    );
  } else if (run.status == ShuttleRunDelayStatus.delayed && !run.confirmed) {
    lines.add(
      ShuttleDelayCaptionLine(
        [
          '지연 제보 ${run.reporterCount}명',
          if (asOf != null) '$asOf 기준',
        ].join(' · '),
      ),
    );
  }

  for (final skipped in run.skippedStops) {
    final name = _stationNameAt(stops, skipped.stopOrder);
    final where = name ?? '다음 정류장';
    lines.add(
      ShuttleDelayCaptionLine(
        skipped.confirmed
            ? '만차로 $where에 안 서고 직행해요'
            : '만차로 $where에 안 서고 직행한다는 제보 ${skipped.count}명',
        emphasized: skipped.confirmed,
      ),
    );
  }

  final notYet = run.notYet;
  if (notYet != null) {
    final nearest = boardingStopOrder == null
        ? null
        : notYet.forStop(boardingStopOrder);
    final relevant = boardingStopOrder == null
        ? notYet.stops.where((item) => item.count > 0)
        : [if (nearest != null) nearest];
    for (final item in relevant) {
      lines.add(ShuttleDelayCaptionLine(_notYetLine(item, stops)));
    }
  }
  return lines;
}

// "천안역에서 아직 안 왔다는 제보 2명 · 08:38 기준"
String _notYetLine(ShuttleNotYetStop item, List<ScheduleStop> stops) {
  final name = _stationNameAt(stops, item.stopOrder);
  final asOf = item.asOf == null ? null : formatClock(item.asOf!);
  // 기점에서는 버스가 "오는" 게 아니라 "떠나는" 것이다.
  final isOrigin = stops.isNotEmpty && stops.first.stopOrder == item.stopOrder;
  final status = isOrigin ? '아직 출발 안 했다는' : '아직 안 왔다는';
  return [
    '${name == null ? '' : '$name에서 '}$status 제보 ${item.count}명',
    if (item.skipPossible) '만차로 직행했을 수 있어요' else if (asOf != null) '$asOf 기준',
  ].join(' · ');
}

// "천안아산역 [천캠방향]"에서 괄호 앞 이름만 쓴다.
String? _stationNameAt(List<ScheduleStop> stops, int stopOrder) {
  for (final stop in stops) {
    if (stop.stopOrder == stopOrder) {
      return stop.stationName.replaceFirst(RegExp(r'\s*\[.*\]\s*$'), '');
    }
  }
  return null;
}

/// 정류장 목록 위에 붙는 지연 요약 문구
class ShuttleDelayCaption extends StatelessWidget {
  const ShuttleDelayCaption({
    super.key,
    required this.run,
    this.stops = const [],
    this.padding = EdgeInsets.zero,
    this.boardingStopOrder,
  });

  final ShuttleRunDelay? run;
  final List<ScheduleStop> stops;
  final EdgeInsetsGeometry padding;

  /// 여정처럼 타는 정류장이 정해진 화면에서 넘긴다.
  final int? boardingStopOrder;

  @override
  Widget build(BuildContext context) {
    final lines = shuttleDelayCaptionLines(
      run,
      stops: stops,
      boardingStopOrder: boardingStopOrder,
    );
    if (lines.isEmpty) return const SizedBox.shrink();
    final red = shuttleDelayRed(context);
    final muted = _muted(context);
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                line.text,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: line.emphasized ? red : muted,
                ),
              ),
            ),
          const SizedBox(height: 2),
          Text(
            kShuttleDelayFootnote,
            style: TextStyle(fontSize: 11, color: muted),
          ),
        ],
      ),
    );
  }
}
