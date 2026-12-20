import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hsro/features/notice/view/notice_detail_view.dart';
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

  void _openNoticeList() {
    noticeViewModel.fetchAllNotices();
    Get.to(() => const NoticeListView());
  }

  void _openLatestNotice() {
    if (noticeViewModel.isLoading.value) {
      return;
    }

    final notice = noticeViewModel.notice.value;
    if (notice != null) {
      Get.to(() => NoticeDetailView(notice: notice));
      return;
    }

    _openNoticeList();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, rightGap, 0),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          children: [
            Expanded(
              child: ScaleButton(
                scale: 0.98,
                onTap: _openLatestNotice,
                child: Container(
                  constraints: const BoxConstraints(minHeight: 48),
                  color: Colors.transparent,
                  padding: const EdgeInsets.only(left: 16, right: 4),
                  child: Row(
                    children: [
                      Icon(
                        PhosphorIconsFill.warningCircle,
                        size: 20,
                        color: UpcomingDepartureColors.title(context),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Obx(() {
                          final textStyle = TextStyle(
                            fontSize: 15,
                            height: 1.2,
                            leadingDistribution: TextLeadingDistribution.even,
                            color: noticeViewModel.isLoading.value
                                ? UpcomingDepartureColors.muted(context)
                                : UpcomingDepartureColors.secondary(context),
                          );
                          if (noticeViewModel.isLoading.value) {
                            // 공지 로딩 중
                            return Text(
                              '서버에 연결 중',
                              style: textStyle,
                              textHeightBehavior: const TextHeightBehavior(
                                applyHeightToFirstAscent: false,
                                applyHeightToLastDescent: false,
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
                            style: textStyle,
                            height: MediaQuery.textScalerOf(context).scale(22),
                            pauseDuration: const Duration(milliseconds: 1200),
                            scrollDuration: const Duration(seconds: 4),
                          );
                        }),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Semantics(
              button: true,
              label: '전체 공지 보기',
              child: ScaleButton(
                scale: 0.9,
                onTap: _openNoticeList,
                child: Container(
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 48,
                  ),
                  color: Colors.transparent,
                  padding: const EdgeInsets.only(left: 12, right: 12),
                  alignment: Alignment.center,
                  child: Icon(
                    Icons.chevron_right,
                    size: 20,
                    color: UpcomingDepartureColors.muted(context),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
