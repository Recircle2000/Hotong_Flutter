import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hsro/features/notice/view/notice_list_view.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:hsro/features/notice/viewmodel/notice_viewmodel.dart';
import 'package:hsro/shared/widgets/auto_scroll_text.dart';
import 'package:hsro/shared/widgets/scale_button.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

class HomeNoticeSection extends StatelessWidget {
  const HomeNoticeSection({
    super.key,
    required this.noticeViewModel,
    this.rightGap = 20,
  });

  final NoticeViewModel noticeViewModel;
  final double rightGap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, rightGap, 0),
      child: ScaleButton(
        // 전체보기 버튼이 따로 없으므로 지난 공지도 볼 수 있게 목록으로 보낸다.
        onTap: () {
          noticeViewModel.fetchAllNotices();
          Get.to(() => const NoticeListView());
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          decoration: BoxDecoration(
            color: Theme.of(context).cardColor,
            borderRadius: BorderRadius.circular(16),
          ),
          padding: const EdgeInsets.only(left: 16, right: 12),
          child: Row(
            children: [
              Icon(
                PhosphorIconsFill.warningCircle,
                size: 20,
                color: UpcomingDepartureColors.title(context),
              ),
              const SizedBox(width: 6),
              Text(
                '공지',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: UpcomingDepartureColors.title(context),
                ),
              ),
              Container(
                width: 1,
                height: 14,
                margin: const EdgeInsets.symmetric(horizontal: 10),
                color: UpcomingDepartureColors.title(
                  context,
                ).withValues(alpha: 0.2),
              ),
              Expanded(
                child: Obx(() {
                  if (noticeViewModel.isLoading.value) {
                    // 공지 로딩 중
                    return Text(
                      '서버에 연결 중',
                      style: TextStyle(
                        fontSize: 15,
                        color: UpcomingDepartureColors.muted(context),
                      ),
                    );
                  }

                  final notice = noticeViewModel.notice.value;
                  final title = notice?.title ?? '새로운 공지사항이 없습니다';
                  // 공지 제목이 길면 옆으로 흘려 끝까지 보여준다.
                  return AutoScrollText(
                    // 공지가 바뀌면 스크롤을 처음부터 다시 시작
                    key: ValueKey(title),
                    text: title,
                    style: TextStyle(
                      fontSize: 15,
                      color: UpcomingDepartureColors.secondary(context),
                    ),
                    height: MediaQuery.textScalerOf(context).scale(20),
                    pauseDuration: const Duration(milliseconds: 1200),
                    scrollDuration: const Duration(seconds: 4),
                  );
                }),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.chevron_right,
                size: 20,
                color: UpcomingDepartureColors.muted(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
