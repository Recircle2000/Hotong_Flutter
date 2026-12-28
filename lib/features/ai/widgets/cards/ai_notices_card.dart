import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/widgets/cards/ai_card_parts.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/notice/view/emergency_notice_detail_view.dart';
import 'package:hsro/features/notice/view/notice_detail_view.dart';
import 'package:hsro/features/notice/view/notice_list_view.dart';
import 'package:hsro/features/notice/viewmodel/notice_viewmodel.dart';
import 'package:intl/intl.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

class AiNoticesCardWidget extends StatelessWidget {
  const AiNoticesCardWidget({super.key, required this.card});

  final AiNoticesCard card;

  String _noticeTypeLabel(String rawType) {
    return switch (rawType.toLowerCase()) {
      'shuttle' => '셔틀버스',
      'citybus' => '시내버스',
      'update' => '업데이트',
      _ => '앱',
    };
  }

  void _openNoticeList() {
    HapticFeedback.lightImpact();
    if (!Get.isRegistered<NoticeViewModel>()) {
      Get.put(NoticeViewModel());
    }
    Get.to(() => const NoticeListView());
  }

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);

    return AiCardShell(
      bottomPadding: card.notices.isEmpty ? 16 : 6,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _openNoticeList,
            child: AiCardHeader(
              icon: PhosphorIconsRegular.megaphoneSimple,
              color: UpcomingDepartureColors.secondary(context),
              label: card.keyword == null
                  ? '최근 공지사항'
                  : '"${card.keyword}" 공지사항',
              trailing: const AiCaret(label: '전체 보기'),
            ),
          ),
          for (final notice in card.emergencyNotices)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  HapticFeedback.lightImpact();
                  Get.to(() => EmergencyNoticeDetailView(notice: notice));
                },
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(
                      0xFFB42318,
                    ).withValues(alpha: isAiCardDark(context) ? 0.18 : 0.06),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      const AiMiniBadge(label: '긴급', isAlert: true),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          notice.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            height: 1.4,
                            color: titleColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      const AiCaret(),
                    ],
                  ),
                ),
              ),
            ),
          if (card.emergencyNotices.isNotEmpty && card.notices.isNotEmpty)
            const SizedBox(height: 4),
          for (final (i, notice) in card.notices.indexed) ...[
            if (i > 0) const AiRowDivider(),
            AiListRow(
              title: notice.title,
              titleMaxLines: 2,
              subtitle: [
                if (card.pinnedNoticeIds.contains(notice.id)) '고정',
                _noticeTypeLabel(notice.noticeType),
                DateFormat('yyyy.MM.dd').format(notice.createdAt.toLocal()),
              ].join(' · '),
              onTap: () {
                HapticFeedback.lightImpact();
                Get.to(() => NoticeDetailView(notice: notice));
              },
            ),
          ],
        ],
      ),
    );
  }
}
