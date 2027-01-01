import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hsro/app/theme/upcoming_departure_colors.dart';
import 'package:hsro/features/ai/view/ai_chat_view.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/ai/widgets/ai_aurora_backdrop.dart';
import 'package:hsro/features/ai/widgets/hotong_ai_logo.dart';
import 'package:hsro/shared/widgets/scale_button.dart';

/// OS 내장 AI 모델이 지원되는 기기에서만 표시되는 홈 AI 버튼.
/// 미지원 기기에서는 아예 자리를 차지하지 않는다.
class HomeAiButton extends StatelessWidget {
  const HomeAiButton({super.key, required this.viewModel, this.afterglow});

  final AiChatViewModel viewModel;
  final AiAuroraAfterglow? afterglow;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!viewModel.isAvailable.value) {
        return const SizedBox.shrink();
      }

      final isDark = Theme.of(context).brightness == Brightness.dark;
      final theme = Theme.of(context);
      final bg = UpcomingDepartureColors.title(context);

      return Semantics(
        button: true,
        excludeSemantics: true,
        label: '호통 AI 열기 (베타)',
        child: ScaleButton(
          onTap: () {
            HapticFeedback.lightImpact();
            Get.to(
              () => AiChatView(viewModel: viewModel, afterglow: afterglow),
            );
          },
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 48,
                height: 48,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: bg,
                  borderRadius: BorderRadius.circular(16),
                ),
                // 버튼 바탕은 화면 테마와 반대라 로고 색도 반대로 고른다.
                child: HotongAiLogo(size: 26, animated: false, onDark: !isDark),
              ),
              Positioned(
                top: -5,
                right: -6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 5,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: theme.scaffoldBackgroundColor,
                      width: 1.5,
                    ),
                  ),
                  child: Text(
                    'BETA',
                    style: TextStyle(
                      fontSize: 8.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.3,
                      height: 1.0,
                      color: theme.colorScheme.onPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}
