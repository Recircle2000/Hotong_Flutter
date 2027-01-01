import 'package:flutter/material.dart';

/// 호통 AI 화면의 카드·역질문 창·입력창이 함께 쓰는 면 색.
///
/// 앱 공통 카드 색은 중립 회색이라 붉은 보랏빛 배경 위에서 따로 떠 보인다.
class AiChatSurface {
  AiChatSurface._();

  static const double radius = 20;

  static bool _isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  /// 떠 있는 창처럼 뒤가 비치면 안 되는 면.
  static Color solid(BuildContext context) =>
      _isDark(context) ? const Color(0xFF231C27) : Colors.white;

  /// 배경빛이 은은하게 스며드는 카드 면. 테두리 없이 밝기 차이만으로 배경과 구분한다.
  static Color card(BuildContext context) => _isDark(context)
      ? const Color(0xFF372B3D).withValues(alpha: 0.64)
      : Colors.white.withValues(alpha: 0.82);

  /// 떠 있는 창의 테두리.
  static Color border(BuildContext context) => _isDark(context)
      ? const Color(0xFFF0CDE4).withValues(alpha: 0.10)
      : const Color(0xFFC2408F).withValues(alpha: 0.10);

  /// 카드 안에서 한 단계 도드라지는 부분.
  static Color inset(BuildContext context) => _isDark(context)
      ? const Color(0xFFF0CDE4).withValues(alpha: 0.08)
      : const Color(0xFFC2408F).withValues(alpha: 0.06);
}
