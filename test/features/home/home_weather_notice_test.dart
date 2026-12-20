import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/features/home/widgets/home_notice_section.dart';
import 'package:hsro/features/notice/models/notice_model.dart';
import 'package:hsro/features/notice/repository/notice_repository.dart';
import 'package:hsro/features/notice/view/notice_detail_view.dart';
import 'package:hsro/features/notice/view/notice_list_view.dart';
import 'package:hsro/features/notice/viewmodel/notice_viewmodel.dart';
import 'package:hsro/features/settings/viewmodel/settings_viewmodel.dart';
import 'package:hsro/features/weather/models/weather_models.dart';
import 'package:hsro/features/weather/viewmodel/weather_viewmodel.dart';
import 'package:hsro/features/weather/widgets/home_weather_row.dart';

class _FakeNoticeRepository extends NoticeRepository {
  final notice = Notice(
    id: 1,
    title: '동계방학 안내',
    content: '본문',
    noticeType: 'shuttle',
    createdAt: DateTime(2026, 12, 19),
  );

  @override
  Future<Notice> fetchLatestNotice() async => notice;

  @override
  Future<List<Notice>> fetchAllNotices() async => [notice];
}

void main() {
  tearDown(Get.reset);

  testWidgets('날씨가 없으면 자리를 비우고, 있으면 한 줄로 보여준다', (tester) async {
    final viewModel = WeatherViewModel(settings: SettingsViewModel());
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(body: Column(children: [HomeWeatherRow(viewModel: viewModel)])),
      ),
    );
    expect(tester.getSize(find.byType(HomeWeatherRow)).height, 0);

    viewModel.visible.value = const CurrentWeather(
      available: true,
      temperature: 6,
      condition: WeatherCondition.cloudy,
    );
    // 아이콘이 계속 움직이므로 pumpAndSettle을 쓰지 않는다.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('6°'), findsOneWidget);
    expect(find.text('흐림'), findsOneWidget);
    expect(
      tester.getSize(find.byType(HomeWeatherRow)).height,
      greaterThanOrEqualTo(44),
    );
  });

  testWidgets('공지 제목을 누르면 원문으로 가고 오른쪽 화살표를 누르면 목록으로 간다', (tester) async {
    final viewModel = Get.put(
      NoticeViewModel(noticeRepository: _FakeNoticeRepository()),
    );
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(body: HomeNoticeSection(noticeViewModel: viewModel)),
      ),
    );
    await tester.pump();
    expect(find.text('공지'), findsNothing);
    expect(find.text('전체보기'), findsNothing);
    expect(find.text('동계방학 안내'), findsOneWidget);

    await tester.tap(find.text('동계방학 안내'));
    await tester.pumpAndSettle();
    expect(find.byType(NoticeDetailView), findsOneWidget);

    Get.back();
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pumpAndSettle();
    expect(find.byType(NoticeListView), findsOneWidget);
  });
}
