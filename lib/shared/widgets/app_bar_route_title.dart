import 'package:flutter/material.dart';
import 'package:hsro/shared/widgets/app_top_bar.dart';

/// 앱바에 쓰는 '출발 → 도착' 제목.
///
/// 앱바가 상태바 줄로 올라가 자리가 좁으면 도착지가 잘리지 않게 두 줄로 나눈다.
class AppBarRouteTitle extends StatelessWidget {
  const AppBarRouteTitle({
    super.key,
    required this.origin,
    required this.destination,
    required this.singleLine,
  });

  final String origin;
  final String destination;

  /// 자리가 충분할 때 보여줄 한 줄 제목
  final Widget singleLine;

  static const style = TextStyle(fontSize: 16, fontWeight: FontWeight.w600);

  @override
  Widget build(BuildContext context) {
    if (StatusBarRowScope.widthOf(context) == null) return singleLine;
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: '$origin → $destination',
            style: DefaultTextStyle.of(context).style.merge(style),
          ),
          textDirection: TextDirection.ltr,
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        // 화살표 양옆 여백을 조금 더 둔 제목도 있어 여유를 둔다.
        final fits = painter.width + 12 <= constraints.maxWidth;
        painter.dispose();
        if (fits) return singleLine;
        return Text(
          '$origin →\n$destination',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: style.copyWith(fontSize: 13, height: 1.25),
        );
      },
    );
  }
}
