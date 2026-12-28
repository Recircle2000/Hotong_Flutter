import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:hsro/features/notice/widgets/notice_markdown_style.dart';
import 'package:hsro/shared/widgets/auto_scroll_text.dart';
import 'package:insta_image_viewer/insta_image_viewer.dart';
import 'package:url_launcher/url_launcher.dart';

/// 제목 아래에 놓는 정보 한 줄 (예: 게시 시각).
typedef NoticeMeta = ({IconData icon, String text});

/// 제목 옆에 놓는 공지 종류 배지.
typedef NoticeBadge = ({String label, Color color, Color textColor});

/// 일반 공지와 긴급 공지 상세 화면이 함께 쓰는 본문.
///
/// 스크롤하면 제목이 한 줄로 접혀 위에 남는다. 두 화면이 다르게 보이는 부분만 값으로 받는다.
class NoticeDetailLayout extends StatelessWidget {
  const NoticeDetailLayout({
    super.key,
    required this.title,
    required this.titleStyle,
    required this.metas,
    required this.metaStyle,
    required this.badge,
    required this.content,
    required this.paragraphStyle,
  });

  final String title;
  final TextStyle titleStyle;

  /// 첫 줄 오른쪽에는 [badge]가 함께 놓인다.
  final List<NoticeMeta> metas;
  final TextStyle? metaStyle;
  final NoticeBadge badge;

  /// 마크다운 본문.
  final String content;
  final TextStyle? paragraphStyle;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => CustomScrollView(
        slivers: [
          SliverPersistentHeader(
            pinned: true,
            delegate: _NoticeHeaderDelegate(
              title: title,
              titleStyle: titleStyle,
              metas: metas,
              metaStyle: metaStyle,
              badge: badge,
              expandedExtent: _measureExpandedHeader(
                context,
                constraints.maxWidth,
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
              child: MarkdownBody(
                data: content,
                // 관리자 페이지의 Toast UI 에디터는 Enter 한 번도 줄바꿈으로 보여주므로
                // 앱에서도 같은 줄바꿈을 살린다.
                softLineBreak: true,
                styleSheet: noticeMarkdownStyleSheet(
                  Theme.of(context),
                  paragraph: paragraphStyle,
                ),
                onTapLink: (text, href, title) => _openLink(href),
                sizedImageBuilder: (config) => _NoticeMarkdownImage(
                  imageUrl: config.uri.toString(),
                  width: config.width,
                  height: config.height,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openLink(String? href) async {
    final uri = href == null ? null : Uri.tryParse(href);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  /// 제목이 몇 줄인지에 따라 달라지는 펼친 머리글의 높이.
  double _measureExpandedHeader(BuildContext context, double availableWidth) {
    final titlePainter =
        TextPainter(
          text: TextSpan(text: title, style: titleStyle),
          maxLines: 3,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(
          maxWidth: availableWidth > 40 ? availableWidth - 40 : availableWidth,
        );

    const verticalPadding = 33.0;
    const titleToMetaGap = 12.0;
    const badgeRowHeight = 28.0;
    const metaRowHeight = 20.0;
    const dividerHeight = 1.0;
    const layoutBuffer = 2.0;
    final extent =
        verticalPadding +
        titlePainter.height +
        titleToMetaGap +
        badgeRowHeight +
        (metas.length - 1) *
            (_NoticeHeaderDelegate.metaRowGap + metaRowHeight) +
        dividerHeight +
        layoutBuffer;
    const minExtent = _NoticeHeaderDelegate.collapsedExtent + 36;
    return extent < minExtent ? minExtent : extent.ceilToDouble();
  }
}

class _NoticeHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _NoticeHeaderDelegate({
    required this.title,
    required this.titleStyle,
    required this.metas,
    required this.metaStyle,
    required this.badge,
    required this.expandedExtent,
  });

  static const double collapsedExtent = 64;
  static const double metaRowGap = 6;

  final String title;
  final TextStyle titleStyle;
  final List<NoticeMeta> metas;
  final TextStyle? metaStyle;
  final NoticeBadge badge;
  final double expandedExtent;

  @override
  double get minExtent => collapsedExtent;

  @override
  double get maxExtent => expandedExtent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final theme = Theme.of(context);
    final denominator = maxExtent - minExtent;
    final collapseProgress = denominator <= 0
        ? 1.0
        : (shrinkOffset / denominator).clamp(0.0, 1.0).toDouble();
    final expandedOpacity = (1 - collapseProgress * 1.35)
        .clamp(0.0, 1.0)
        .toDouble();
    final compactOpacity = ((collapseProgress - 0.4) / 0.6)
        .clamp(0.0, 1.0)
        .toDouble();

    return Material(
      color: theme.scaffoldBackgroundColor,
      child: Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned(
            top: -shrinkOffset * 0.18,
            left: 0,
            right: 0,
            height: maxExtent,
            child: Opacity(
              opacity: expandedOpacity,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 17),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: titleStyle,
                    ),
                    const SizedBox(height: 12),
                    for (final (index, meta) in metas.indexed) ...[
                      if (index > 0) const SizedBox(height: metaRowGap),
                      _buildMetaRow(theme, meta, showsBadge: index == 0),
                    ],
                  ],
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: Opacity(
              opacity: compactOpacity,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 11),
                child: Row(
                  children: [
                    Expanded(
                      child: AutoScrollText(
                        text: title,
                        style:
                            theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                            ) ??
                            const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              height: 1.25,
                            ),
                        height: 24,
                        scrollDuration: const Duration(seconds: 5),
                      ),
                    ),
                    const SizedBox(width: 10),
                    _NoticeBadgeChip(badge, compact: true),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Divider(
              height: 1,
              thickness: 1,
              color: theme.colorScheme.surfaceContainerHighest,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMetaRow(
    ThemeData theme,
    NoticeMeta meta, {
    required bool showsBadge,
  }) {
    final color = theme.colorScheme.onSurfaceVariant;
    return Row(
      children: [
        Icon(meta.icon, size: 16, color: color),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            meta.text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: metaStyle?.copyWith(color: color),
          ),
        ),
        if (showsBadge) ...[const SizedBox(width: 12), _NoticeBadgeChip(badge)],
      ],
    );
  }

  @override
  bool shouldRebuild(covariant _NoticeHeaderDelegate oldDelegate) {
    return title != oldDelegate.title ||
        titleStyle != oldDelegate.titleStyle ||
        !listEquals(metas, oldDelegate.metas) ||
        metaStyle != oldDelegate.metaStyle ||
        badge != oldDelegate.badge ||
        expandedExtent != oldDelegate.expandedExtent;
  }
}

class _NoticeBadgeChip extends StatelessWidget {
  const _NoticeBadgeChip(this.badge, {this.compact = false});

  final NoticeBadge badge;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: compact ? 96 : 128),
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compact ? 8 : 10,
          vertical: compact ? 5 : 6,
        ),
        decoration: BoxDecoration(
          color: badge.color,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          badge.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: badge.textColor,
            fontSize: compact ? 11 : 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _NoticeMarkdownImage extends StatelessWidget {
  const _NoticeMarkdownImage({required this.imageUrl, this.width, this.height});

  final String imageUrl;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return InstaImageViewer(
      // 이미지 탭 시 확대/드래그 뷰어 제공
      imageUrl: imageUrl,
      backgroundColor: Colors.black,
      backgroundIsTransparent: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Image.network(
            imageUrl,
            width: width,
            height: height,
            fit: BoxFit.contain,
            loadingBuilder: (context, child, loadingProgress) {
              if (loadingProgress == null) {
                return child;
              }

              // 로딩 중에는 공통 플레이스홀더 표시
              return _NoticeImageLoadingPlaceholder(
                loadingProgress: loadingProgress,
                minHeight: height ?? 180,
                backgroundColor: colorScheme.surfaceContainerHighest,
                textColor: colorScheme.onSurfaceVariant,
                width: width,
              );
            },
            errorBuilder: (context, error, stackTrace) {
              // 이미지 실패 시 오류 플레이스홀더 표시
              return _NoticeImageErrorPlaceholder(
                minHeight: height ?? 180,
                backgroundColor: colorScheme.surfaceContainerHighest,
                iconColor: colorScheme.error,
                textColor: colorScheme.onSurfaceVariant,
                width: width,
              );
            },
          ),
        ),
      ),
    );
  }
}

class _NoticeImageLoadingPlaceholder extends StatelessWidget {
  const _NoticeImageLoadingPlaceholder({
    required this.loadingProgress,
    required this.minHeight,
    required this.backgroundColor,
    required this.textColor,
    this.width,
  });

  final ImageChunkEvent loadingProgress;
  final double minHeight;
  final Color backgroundColor;
  final Color textColor;
  final double? width;

  double? get _progressValue {
    // 총 바이트 수가 있으면 진행률 계산
    final expectedTotalBytes = loadingProgress.expectedTotalBytes;
    if (expectedTotalBytes == null || expectedTotalBytes == 0) {
      return null;
    }

    return loadingProgress.cumulativeBytesLoaded / expectedTotalBytes;
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width ?? double.infinity,
      constraints: BoxConstraints(minHeight: minHeight),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 플랫폼에 맞는 로딩 인디케이터 사용
          _AdaptiveImageLoadingIndicator(progress: _progressValue),
          const SizedBox(height: 12),
          Text(
            '이미지 불러오는 중',
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: textColor),
          ),
        ],
      ),
    );
  }
}

class _NoticeImageErrorPlaceholder extends StatelessWidget {
  const _NoticeImageErrorPlaceholder({
    required this.minHeight,
    required this.backgroundColor,
    required this.iconColor,
    required this.textColor,
    this.width,
  });

  final double minHeight;
  final Color backgroundColor;
  final Color iconColor;
  final Color textColor;
  final double? width;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width ?? double.infinity,
      constraints: BoxConstraints(minHeight: minHeight),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 이미지 로드 실패 안내
          Icon(Icons.broken_image_outlined, size: 34, color: iconColor),
          const SizedBox(height: 12),
          Text(
            '이미지를 불러올 수 없습니다.',
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: textColor),
          ),
        ],
      ),
    );
  }
}

class _AdaptiveImageLoadingIndicator extends StatelessWidget {
  const _AdaptiveImageLoadingIndicator({this.progress});

  final double? progress;

  @override
  Widget build(BuildContext context) {
    final platform = Theme.of(context).platform;

    // Apple 플랫폼은 Cupertino 인디케이터 사용
    if (platform == TargetPlatform.iOS || platform == TargetPlatform.macOS) {
      return const CupertinoActivityIndicator(radius: 12);
    }

    // 그 외 플랫폼은 Material 인디케이터 사용
    return SizedBox(
      width: 26,
      height: 26,
      child: CircularProgressIndicator(value: progress, strokeWidth: 2.6),
    );
  }
}
