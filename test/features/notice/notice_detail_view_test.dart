import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/features/notice/models/emergency_notice_model.dart';
import 'package:hsro/features/notice/models/notice_model.dart';
import 'package:hsro/features/notice/view/emergency_notice_detail_view.dart';
import 'package:hsro/features/notice/view/notice_detail_view.dart';
import 'package:hsro/features/notice/viewmodel/notice_viewmodel.dart';

class _NoticeViewModel extends NoticeViewModel {
  // 화면만 확인하므로 공지를 불러오지 않는다.
  @override
  // ignore: must_call_super
  void onInit() {}
}

void main() {
  tearDown(Get.reset);

  final longContent = List.generate(60, (i) => '본문 $i줄').join('\n\n');

  testWidgets('일반 공지는 종류와 게시 시각을 보여준다', (tester) async {
    Get.put<NoticeViewModel>(_NoticeViewModel());
    await tester.pumpWidget(
      GetMaterialApp(
        home: NoticeDetailView(
          notice: Notice(
            id: 1,
            title: '동계방학 셔틀 안내',
            content: longContent,
            noticeType: 'shuttle',
            createdAt: DateTime(2026, 12, 19, 9, 5),
          ),
        ),
      ),
    );
    expect(find.text('2026-12-19 09:05:00'), findsOneWidget);
    expect(find.text('셔틀버스'), findsWidgets);
    expect(find.textContaining('유효 :'), findsNothing);
  });

  testWidgets('긴급 공지는 게시·유효 시각을 보여주고, 내리면 제목이 위에 남는다', (tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: EmergencyNoticeDetailView(
          notice: EmergencyNotice(
            id: 1,
            category: 'cheonan_citybus',
            title: '24번 우회 운행',
            content: longContent,
            createdAt: DateTime(2026, 12, 19, 9, 5),
            endAt: DateTime(2026, 12, 20, 23),
          ),
        ),
      ),
    );
    expect(find.text('게시 : 2026-12-19 09:05'), findsOneWidget);
    expect(find.text('유효 : 2026-12-20 23:00'), findsOneWidget);
    expect(find.text('천안 버스'), findsWidgets);
    final header = find.byType(SliverPersistentHeader);
    final expanded = tester.renderObject(header).paintBounds.height;

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -600));
    await tester.pump();
    expect(expanded, greaterThan(64));
    expect(tester.renderObject(header).paintBounds.height, 64);
    expect(tester.takeException(), isNull);
  });
}
