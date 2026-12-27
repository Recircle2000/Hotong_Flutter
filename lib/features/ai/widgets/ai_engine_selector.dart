import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/services/ai_service.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

/// 상단바 제목. 누르면 답변할 AI(클라우드/온디바이스)를 고르는 메뉴가 열린다.
class AiEngineSelector extends StatelessWidget {
  const AiEngineSelector({super.key, required this.viewModel});

  final AiChatViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      // 가용성 확인·한도 소진·엔진 변경을 부제목과 메뉴에 바로 반영한다.
      viewModel.isAvailable.value;
      viewModel.isInitialized.value;
      viewModel.isCheckingAvailability.value;
      viewModel.dailyQuota.value;
      final active = viewModel.activeEngine;
      final canChoose = viewModel.supportsEngineChoice;

      final title = _Title(
        subtitle: viewModel.engineSubtitle,
        showCaret: canChoose,
      );
      if (!canChoose) return title;

      return PopupMenuButton<AiEngine>(
        tooltip: '답변할 AI 선택',
        // 답변 도중에 바꾸면 한 답변이 두 AI에 걸치므로 끝난 뒤에만 고른다.
        enabled: !viewModel.isGenerating.value,
        position: PopupMenuPosition.under,
        offset: const Offset(-12, 4),
        elevation: 6,
        color: UpcomingDepartureColors.card(context),
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        constraints: const BoxConstraints(minWidth: 272, maxWidth: 300),
        borderRadius: BorderRadius.circular(12),
        onSelected: (engine) {
          HapticFeedback.selectionClick();
          viewModel.selectEngine(engine);
        },
        itemBuilder: (_) => [
          _item(
            engine: AiEngine.cloud,
            active: active,
            icon: PhosphorIconsRegular.cloud,
            label: '클라우드',
            description: '더 정확하고 요금·학교 안내도 답해요',
            blockedReason: viewModel.cloudBlockedReason,
          ),
          _item(
            engine: AiEngine.onDevice,
            active: active,
            icon: PhosphorIconsRegular.deviceMobile,
            label: '온디바이스',
            description: '기기 안에서 답하고 횟수 제한이 없어요',
            blockedReason: viewModel.onDeviceBlockedReason,
          ),
        ],
        child: title,
      );
    });
  }

  PopupMenuItem<AiEngine> _item({
    required AiEngine engine,
    required AiEngine active,
    required IconData icon,
    required String label,
    required String description,
    required String? blockedReason,
  }) {
    return PopupMenuItem<AiEngine>(
      value: engine,
      enabled: blockedReason == null,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: _EngineRow(
        icon: icon,
        label: label,
        description: blockedReason ?? description,
        selected: engine == active,
        enabled: blockedReason == null,
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title({required this.subtitle, required this.showCaret});

  final String subtitle;
  final bool showCaret;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 버튼에 밀려 자리가 모자랄 때만 줄어든다.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '호통 AI',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: UpcomingDepartureColors.title(context),
                  ),
                ),
                if (showCaret) ...[
                  const SizedBox(width: 4),
                  Icon(
                    PhosphorIconsRegular.caretDown,
                    size: 13,
                    color: UpcomingDepartureColors.secondary(context),
                  ),
                ],
              ],
            ),
          ),
          AnimatedSwitcher(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 360),
            // 앞 글자가 사라진 다음 새 글자가 나와 서로 겹쳐 보이지 않는다.
            switchInCurve: const Interval(0.45, 1, curve: Curves.easeOut),
            switchOutCurve: const Interval(0.55, 1, curve: Curves.easeOut),
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.centerLeft,
              children: [...previous, if (current != null) current],
            ),
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.35),
                  end: Offset.zero,
                ).animate(animation),
                child: child,
              ),
            ),
            child: Text(
              subtitle,
              key: ValueKey(subtitle),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: UpcomingDepartureColors.muted(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EngineRow extends StatelessWidget {
  const _EngineRow({
    required this.icon,
    required this.label,
    required this.description,
    required this.selected,
    required this.enabled,
  });

  final IconData icon;
  final String label;
  final String description;
  final bool selected;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    return Semantics(
      selected: selected,
      child: Row(
        children: [
          Opacity(
            opacity: enabled ? 1 : 0.4,
            child: Icon(icon, size: 20, color: titleColor),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Opacity(
                  opacity: enabled ? 1 : 0.4,
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: titleColor,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  description,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.35,
                    fontWeight: FontWeight.w400,
                    color: secondaryColor,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 18,
            child: selected
                ? Icon(PhosphorIconsBold.check, size: 18, color: titleColor)
                : null,
          ),
        ],
      ),
    );
  }
}
