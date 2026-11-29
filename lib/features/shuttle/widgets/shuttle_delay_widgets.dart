// 셔틀 지연 제보 표시 위젯 (회차 배지, 정류장 시간 칸, 섹션 캡션)
import 'package:flutter/material.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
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
/// 서버는 결행과, 앞뒤 회차와 멀리 떨어진 회차의 지연만 보낸다.
({String label, bool emphasized})? shuttleDelayBadgeContent(
  ShuttleRunDelay? run,
) {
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
  });

  final ShuttleRunDelay? run;

  /// 운행이 끝난 회차는 흐리게 보여 준다.
  final bool finished;

  @override
  Widget build(BuildContext context) {
    final content = shuttleDelayBadgeContent(run);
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

/// 회차 결행·지연 요약. 정류장별 실시간은 [ShuttleLiveSummaryCard]가 보여 준다.
List<ShuttleDelayCaptionLine> shuttleDelayCaptionLines(ShuttleRunDelay? run) {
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

  return lines;
}

/// 정류장 목록 위에 붙는 지연 요약 문구
class ShuttleDelayCaption extends StatelessWidget {
  const ShuttleDelayCaption({
    super.key,
    required this.run,
    this.padding = EdgeInsets.zero,
  });

  final ShuttleRunDelay? run;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final lines = shuttleDelayCaptionLines(run);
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
