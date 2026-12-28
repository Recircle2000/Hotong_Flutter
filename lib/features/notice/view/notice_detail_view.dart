import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:hsro/features/notice/models/notice_model.dart';
import 'package:hsro/features/notice/viewmodel/notice_viewmodel.dart';
import 'package:hsro/features/notice/widgets/notice_detail_layout.dart';
import 'package:hsro/shared/widgets/app_top_bar.dart';

class NoticeDetailView extends StatelessWidget {
  final Notice notice;

  const NoticeDetailView({super.key, required this.notice});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final noticeViewModel = Get.find<NoticeViewModel>();

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      appBar: AppTopBar(
        title: Text('공지사항', style: theme.appBarTheme.titleTextStyle),
        centerTitle: true,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: theme.scaffoldBackgroundColor,
        leading: IconButton(
          icon: Icon(
            Icons.arrow_back_ios,
            color: theme.appBarTheme.iconTheme?.color,
            size: 20,
          ),
          onPressed: () => Get.back(),
        ),
      ),
      body: NoticeDetailLayout(
        title: notice.title,
        titleStyle: (textTheme.headlineSmall ?? const TextStyle(fontSize: 24))
            .copyWith(fontWeight: FontWeight.bold, height: 1.4),
        metas: [
          (
            icon: Icons.access_time,
            text: notice.createdAt.toLocal().toString().split('.')[0],
          ),
        ],
        metaStyle: textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w500),
        badge: (
          label: noticeViewModel.getNoticeTypeDisplayName(notice.noticeType),
          color: noticeViewModel.getNoticeTypeColor(notice.noticeType),
          textColor: Colors.white,
        ),
        content: notice.content,
        paragraphStyle: textTheme.bodyLarge?.copyWith(
          fontSize: (textTheme.bodyLarge?.fontSize ?? 16) - 1,
          height: 1.7,
          letterSpacing: 0.6,
        ),
      ),
    );
  }
}
