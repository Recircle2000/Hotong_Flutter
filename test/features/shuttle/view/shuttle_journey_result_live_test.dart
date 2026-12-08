import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_delay_repository.dart';
import 'package:hsro/features/shuttle/services/shuttle_delay_service.dart';
import 'package:hsro/features/shuttle/view/shuttle_journey_result_view.dart';
import 'package:hsro/features/shuttle/viewmodel/shuttle_viewmodel.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/intl.dart';

class _ViewModel extends ShuttleViewModel {
  // 이 화면 테스트에서는 네트워크·설정 초기화를 건너뛴다.
  @override
  // ignore: must_call_super
  void onInit() {}
}

ShuttleJourney _journey(int scheduleId, String time, {int routeId = 1}) =>
    ShuttleJourney(
      scheduleId: scheduleId,
      routeId: routeId,
      routeName: routeId == 1 ? '아캠 → 천캠' : '아캠 → KTX',
      originStationId: 20,
      originArrivalTime: time,
      destinationArrivalTime: '09:40:00',
      originStopOrder: 2,
      destinationStopOrder: 3,
      durationMinutes: 30,
      intermediateStopCount: 0,
    );

void main() {
  tearDown(Get.reset);

  testWidgets('앞 정류장 안 와요는 해당될 수 있는 첫 회차 카드에만, 바 첫 줄에는 없다', (tester) async {
    Get.testMode = true;
    final today = DateTime.now();
    final now = DateTime(today.year, today.month, today.day, 8, 50);
    final vm = Get.put<ShuttleViewModel>(_ViewModel());
    vm.stations.assignAll([
      ShuttleStation(id: 10, name: '아산캠퍼스', latitude: 0, longitude: 0),
      ShuttleStation(id: 20, name: '천안아산역 [천캠방향]', latitude: 0, longitude: 0),
    ]);
    final service = ShuttleDelayService(
      repository: ShuttleDelayRepository(
        baseUrl: 'https://example.com',
        client: MockClient((_) async => http.Response('{}', 500)),
      ),
      analytics: (_, _) {},
      deviceId: () async => 'id',
      clock: () => now,
    );
    service.enabled.value = true;
    Get.put<ShuttleDelayService>(service);

    await tester.pumpWidget(
      GetMaterialApp(
        home: ShuttleJourneyResultView(
          initialResult: ShuttleJourneySearchResult(
            scheduleType: 'Weekday',
            scheduleTypeName: '평일',
            date: DateFormat('yyyy-MM-dd').format(today),
            originStationId: 20,
            originStationName: '천안아산역',
            destinationStationId: 30,
            destinationStationName: '천안캠퍼스',
            journeys: [
              // 이미 떠난 회차, 앞 정류장을 일찍 지난 다음 회차, 그다음 회차, 앞 정류장 제보가 없는 다른 노선
              _journey(1, '08:35:00'),
              _journey(2, '08:55:00'),
              _journey(3, '09:10:00'),
              _journey(4, '09:00:00', routeId: 2),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    service.stopLive.assignAll({
      '1:20': ShuttleStopLive(
        routeId: 1,
        stationId: 20,
        upstreamNotYet: ShuttleStopUpstreamNotYet(
          stationId: 10,
          since: DateTime(now.year, now.month, now.day, 8, 38),
          count: 2,
          asOf: DateTime(now.year, now.month, now.day, 8, 49),
          // 08:55 회차는 08:40에 앞 정류장을 지나 08:38부터 기다린 사람들 얘기가 아니다.
          travelMinutes: 15,
        ),
      ),
    });
    await tester.pump();

    const line = '앞 정류장 아산캠퍼스 · 안 왔다는 제보 2명 · 12분째';
    expect(find.text(line), findsOneWidget);
    expect(find.byKey(const ValueKey('journey-upstream-3')), findsOneWidget);
    expect(find.byKey(const ValueKey('journey-upstream-1')), findsNothing);
    expect(find.byKey(const ValueKey('journey-upstream-2')), findsNothing);
    expect(find.byKey(const ValueKey('journey-upstream-4')), findsNothing);
    // 기다리는 중 바 첫 줄에는 앞 정류장 알림을 쓰지 않는다.
    expect(
      find.text('천안아산역 · 다음 버스 08:55 예정', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('앞 정류장', findRichText: true), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
