import 'package:flutter/material.dart';

// 홈·호통 AI·날씨 화면의 카드와 글자에 공통으로 쓰는 색상
class UpcomingDepartureColors {
  UpcomingDepartureColors._();

  static bool _isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  // 공지·교통 메뉴 카드와 같은 면 색을 쓴다.
  static Color card(BuildContext context) => Theme.of(context).cardColor;
  static Color title(BuildContext context) =>
      _isDark(context) ? Colors.white : const Color(0xFF16181D);
  static Color secondary(BuildContext context) =>
      _isDark(context) ? Colors.grey[400]! : const Color(0xFF5B616E);
  static Color description(BuildContext context) =>
      _isDark(context) ? Colors.grey[300]! : const Color(0xFF3A3F4A);
  static Color muted(BuildContext context) =>
      _isDark(context) ? Colors.grey[500]! : const Color(0xFF8A909C);
  // 카드 안 줄 구분선: 제목 색을 아주 옅게
  static Color hairline(BuildContext context) =>
      title(context).withValues(alpha: 0.08);
}

// 시각·남은 분처럼 자리가 바뀌는 숫자는 고정폭으로 맞춘다.
const List<FontFeature> tabularFigures = [FontFeature.tabularFigures()];
