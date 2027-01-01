import 'package:flutter/material.dart';
import 'package:hsro/features/notice/models/emergency_notice_model.dart';
import 'package:hsro/features/notice/widgets/notice_detail_layout.dart';
import 'package:hsro/shared/widgets/app_top_bar.dart';
import 'package:intl/intl.dart';

class EmergencyNoticeDetailView extends StatelessWidget {
  const EmergencyNoticeDetailView({super.key, required this.notice});

  final EmergencyNotice notice;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;

    return Scaffold(
      appBar: const AppTopBar(title: Text('공지사항'), centerTitle: true),
      body: NoticeDetailLayout(
        title: notice.title,
        titleStyle: (textTheme.titleLarge ?? const TextStyle(fontSize: 22))
            .copyWith(fontWeight: FontWeight.bold, height: 1.35),
        metas: [
          (
            icon: Icons.schedule,
            text: '게시 : ${_formatDateTime(notice.createdAt)}',
          ),
          (
            icon: Icons.event_busy,
            text: '유효 : ${_formatDateTime(notice.endAt)}',
          ),
        ],
        metaStyle: textTheme.bodySmall,
        badge: (
          label: _categoryLabel(notice.category),
          color: theme.colorScheme.error,
          textColor: theme.colorScheme.onError,
        ),
        content: notice.content,
        paragraphStyle: textTheme.bodyLarge?.copyWith(height: 1.6),
      ),
    );
  }
}

String _formatDateTime(DateTime value) =>
    DateFormat('yyyy-MM-dd HH:mm').format(value.toLocal());

String _categoryLabel(String category) => switch (category) {
  'shuttle' => '셔틀',
  'asan_citybus' => '아산 버스',
  'cheonan_citybus' => '천안 버스',
  'subway' => '지하철',
  _ => '긴급',
};
