import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hsro/app/theme/upcoming_departure_colors.dart';
import 'package:hsro/features/ai/widgets/ai_chat_surface.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

bool isAiCardDark(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark;

// 교통수단을 구분하는 색. 다크에서는 어두운 면 위에서도 읽히게 밝힌다.
Color aiShuttleColor(BuildContext context) =>
    isAiCardDark(context) ? const Color(0xFFF0756A) : const Color(0xFFB83227);

Color aiBusColor(BuildContext context) =>
    isAiCardDark(context) ? const Color(0xFF6BB5FF) : const Color(0xFF1A7FDB);

Color aiSubwayColor(BuildContext context) =>
    isAiCardDark(context) ? const Color(0xFF7FA9FF) : const Color(0xFF0052A4);

Color aiTrainColor(BuildContext context) =>
    isAiCardDark(context) ? const Color(0xFF5CCDBB) : const Color(0xFF0B7568);

class AiCardShell extends StatelessWidget {
  const AiCardShell({
    super.key,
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
class AiCardHeader extends StatelessWidget {
  const AiCardHeader({
    super.key,
    required this.icon,
    required this.color,
    required this.label,
    this.trailing = const AiCaret(),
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

class AiCaret extends StatelessWidget {
  const AiCaret({super.key, this.label});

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

class AiCardTitle extends StatelessWidget {
  const AiCardTitle(this.text, {super.key});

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
class AiCardMessage extends StatelessWidget {
  const AiCardMessage(this.text, {super.key});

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
class AiCardFooter extends StatelessWidget {
  const AiCardFooter(this.text, {super.key});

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
class AiTransitRow extends StatelessWidget {
  const AiTransitRow({
    super.key,
    required this.lead,
    this.leadColor,
    this.route,
    this.routeColor,
    this.label,
    this.badge,
    this.trailing,
    this.trailingColor,
    this.isMuted = false,
    this.isHighlighted = false,
  });

  /// 왼쪽 고정폭 칸. [leadColor]가 있으면 시각 대신 노선명으로 본다.
  final String lead;
  final Color? leadColor;
  final String? route;
  final Color? routeColor;
  final String? label;
  final AiMiniBadge? badge;
  final String? trailing;

  /// 값이 있으면 오른쪽 글을 강조한다. 바로 다음 편·곧 도착할 버스에 쓴다.
  final Color? trailingColor;

  /// 직전 셔틀처럼 참고용으로 보여주는 흐린 줄.
  final bool isMuted;

  /// 사용자가 찾은 핵심 편을 무채색 인셋 배경과 타이포그래피 대비로 차분하게 강조한다.
  final bool isHighlighted;

  /// 글씨 크기를 감안한 폭이 이보다 좁으면 오른쪽 글을 아랫줄로 내린다.
  static const _stackBelowWidth = 250.0;

  @override
  Widget build(BuildContext context) {
    final row = LayoutBuilder(
      builder: (context, constraints) {
        final scaler = MediaQuery.textScalerOf(context);
        final stacked = constraints.maxWidth < scaler.scale(_stackBelowWidth);
        final effectiveLeadColor =
            leadColor ??
            (isMuted
                ? UpcomingDepartureColors.muted(context)
                : UpcomingDepartureColors.title(context));
        final trailingText = trailing == null
            ? null
            : Text(
                trailing!,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isHighlighted || trailingColor != null
                      ? FontWeight.w600
                      : FontWeight.w400,
                  color: isMuted
                      ? UpcomingDepartureColors.muted(context)
                      : (trailingColor ??
                            (isHighlighted
                                ? UpcomingDepartureColors.title(context)
                                : UpcomingDepartureColors.muted(context))),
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
                  fontWeight: isHighlighted
                      ? FontWeight.w700
                      : (isMuted ? FontWeight.w500 : FontWeight.w600),
                  color: effectiveLeadColor,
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

    if (isHighlighted) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
              left: -10,
              right: -10,
              top: -8,
              bottom: -8,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: AiChatSurface.inset(context),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
            row,
          ],
        ),
      );
    }
    return isMuted ? Opacity(opacity: 0.5, child: row) : row;
  }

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
              fontWeight: isHighlighted ? FontWeight.w500 : FontWeight.w400,
              color: isMuted
                  ? UpcomingDepartureColors.muted(context)
                  : (isHighlighted
                        ? UpcomingDepartureColors.title(context)
                        : UpcomingDepartureColors.secondary(context)),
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

String? aiMinutesLeftLabel(int? minutes) =>
    minutes == null ? null : '${formatMinutesLeft(minutes)} 뒤';

/// 공지·정류장 목록이 함께 쓰는 한 줄.
class AiListRow extends StatelessWidget {
  const AiListRow({
    super.key,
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
            const AiCaret(),
          ],
        ),
      ),
    );
  }
}

class AiMiniBadge extends StatelessWidget {
  const AiMiniBadge({super.key, required this.label, this.isAlert = false});

  final String label;
  final bool isAlert;

  @override
  Widget build(BuildContext context) {
    final isDark = isAiCardDark(context);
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

class AiRowDivider extends StatelessWidget {
  const AiRowDivider({super.key});

  @override
  Widget build(BuildContext context) => Divider(
    height: 1,
    thickness: 1,
    color: UpcomingDepartureColors.hairline(context),
  );
}
