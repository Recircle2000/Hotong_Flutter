import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/view/ai_chat_view.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/shared/widgets/scale_button.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

/// OS 내장 AI 모델이 지원되는 기기에서만 표시되는 홈 AI 버튼.
/// 미지원 기기에서는 아예 자리를 차지하지 않는다.
class HomeAiButton extends StatelessWidget {
  const HomeAiButton({super.key, required this.viewModel});

  final AiChatViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!viewModel.isAvailable.value) {
        return const SizedBox.shrink();
      }

      final isDark = Theme.of(context).brightness == Brightness.dark;
      final bg = UpcomingDepartureColors.title(context);
      final fg = isDark ? const Color(0xFF16181D) : Colors.white;

      return Semantics(
        button: true,
        label: '호통 AI 열기',
        child: ScaleButton(
          onTap: () {
            HapticFeedback.lightImpact();
            Get.to(() => AiChatView(viewModel: viewModel));
          },
          child: Container(
            height: 48,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(PhosphorIconsRegular.chatCircleText, size: 20, color: fg),
                const SizedBox(width: 8),
                Text(
                  '호통 AI',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    });
  }
}
