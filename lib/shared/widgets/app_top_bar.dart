import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hsro/core/utils/status_bar_space.dart';

/// 앱바가 상태바와 같은 줄을 쓸 수 있는지 앱 전체에 알려준다.
///
/// iPhone Duo처럼 상태바 왼쪽이 넓게 비면 위쪽 여백을 줄여 모든 화면의 앱바를
/// 그 줄로 올린다. 다른 기기에서는 아무것도 바꾸지 않는다. 앱의 맨 위에 한 번만 둔다.
class StatusBarRowScope extends StatelessWidget {
  const StatusBarRowScope({super.key, required this.child});

  /// 뒤로가기와 짧은 제목이 들어가는 폭. 이보다 좁으면 기본 배치를 쓴다.
  static const _minWidth = 180.0;

  /// 시계와 와이파이의 세로 중심. iPhone Duo는 접었을 때와 폈을 때가 같다.
  static const _statusBarCenter = 48.0;

  final Widget child;

  /// 상태바 줄에서 앱바가 쓸 수 있는 폭. 그 줄을 쓰지 않으면 null이다.
  static double? widthOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_StatusBarRow>()?.width;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: StatusBarSpace.leading,
      child: child,
      builder: (context, space, child) {
        final media = MediaQuery.of(context);
        final width = space >= _minWidth && space <= media.size.width
            ? space
            : null;
        // 앱바의 가운데가 시계 가운데와 맞도록 남길 위쪽 여백.
        // 실제 상태바 높이가 필요한 곳은 viewPadding을 쓴다.
        final top = width == null
            ? media.padding.top
            : math.min(
                media.padding.top,
                _statusBarCenter - kToolbarHeight / 2,
              );
        return _StatusBarRow(
          width: width,
          child: MediaQuery(
            data: media.copyWith(padding: media.padding.copyWith(top: top)),
            child: child!,
          ),
        );
      },
    );
  }
}

class _StatusBarRow extends InheritedWidget {
  const _StatusBarRow({required this.width, required super.child});

  final double? width;

  @override
  bool updateShouldNotify(_StatusBarRow oldWidget) => oldWidget.width != width;
}

/// 앱의 모든 화면이 쓰는 앱바. [AppBar] 대신 사용한다.
///
/// 상태바와 같은 줄에 놓일 때는 제목과 버튼을 시계 왼쪽 빈자리 안에만 배치하고,
/// 그 밖에는 [AppBar]와 똑같다.
class AppTopBar extends StatelessWidget implements PreferredSizeWidget {
  const AppTopBar({
    super.key,
    this.leading,
    this.leadingWidth,
    this.title,
    this.titleSpacing,
    this.centerTitle,
    this.actions,
    this.backgroundColor,
    this.surfaceTintColor,
    this.elevation,
    this.scrolledUnderElevation,
    this.systemOverlayStyle,
    this.toolbarHeight = kToolbarHeight,
  });

  final Widget? leading;
  final double? leadingWidth;
  final Widget? title;
  final double? titleSpacing;
  final bool? centerTitle;
  final List<Widget>? actions;
  final Color? backgroundColor;
  final Color? surfaceTintColor;
  final double? elevation;
  final double? scrolledUnderElevation;
  final SystemUiOverlayStyle? systemOverlayStyle;
  final double toolbarHeight;

  @override
  Size get preferredSize => Size.fromHeight(toolbarHeight);

  @override
  Widget build(BuildContext context) {
    final rowWidth = StatusBarRowScope.widthOf(context);
    final isInStatusBarRow = rowWidth != null;
    final appBar = AppBar(
      leading: leading,
      leadingWidth: leadingWidth,
      title: title,
      // 좁은 자리를 아끼려고 제목을 버튼 바로 옆에 붙인다.
      titleSpacing: isInStatusBarRow ? 0 : titleSpacing,
      centerTitle: isInStatusBarRow ? false : centerTitle,
      actions: actions,
      backgroundColor: backgroundColor,
      surfaceTintColor: surfaceTintColor,
      elevation: elevation,
      scrolledUnderElevation: scrolledUnderElevation,
      systemOverlayStyle: systemOverlayStyle,
      toolbarHeight: toolbarHeight,
    );
    if (rowWidth == null) return appBar;

    // AppBar는 좌우 여백만큼 내용을 안쪽에 두고 배경은 끝까지 칠한다.
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: media.copyWith(
        padding: media.padding.copyWith(
          right: math.max(media.padding.right, media.size.width - rowWidth),
        ),
      ),
      child: appBar,
    );
  }
}
