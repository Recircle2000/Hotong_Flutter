import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_delay_repository.dart';
import 'package:hsro/features/shuttle/services/shuttle_delay_service.dart';
import 'package:hsro/features/shuttle/services/shuttle_report_location_checker.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_riding_bar.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

ShuttleDelayService _service() {
  final service = ShuttleDelayService(
    repository: ShuttleDelayRepository(
      baseUrl: 'https://example.com',
      client: MockClient((_) async => http.Response('{}', 500)),
    ),
    analytics: (_, _) {},
    deviceId: () async => 'id',
    clock: () => DateTime(2026, 11, 9, 8, 40),
  );
  service.enabled.value = true;
  return service;
}

List<ScheduleStop> _stops({String middle = '천안터미널 [천캠방향]'}) => [
  ScheduleStop(
    stationName: '천안역 [천캠방향]',
    arrivalTime: '08:30:00',
    stopOrder: 1,
    stationId: 1,
  ),
  ScheduleStop(
    stationName: middle,
    arrivalTime: '08:40:00',
    stopOrder: 2,
    stationId: 2,
  ),
  ScheduleStop(
    stationName: '천안캠퍼스 [도착]',
    arrivalTime: '08:50:00',
    stopOrder: 3,
    stationId: 3,
  ),
];

Future<void> _pump(
  WidgetTester tester,
  ShuttleDelayService service, {
  ShuttleReportLocationChecker? checker,
}) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: const SizedBox.expand(),
        bottomNavigationBar: ShuttleRidingBar(
          compact: true,
          service: service,
          locationChecker: checker,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
        ),
      ),
    ),
  );
}

// 2번 정류장(천안터미널, stationId 2)이 직행이 잦은 정류장이다.
const _skipProneJson = [
  {'route_id': 1, 'station_id': 2, 'start': '07:00', 'end': '10:00'},
];

/// 제보를 받는 서버 흉내. 보낸 제보 body를 [posted]에 모은다.
ShuttleDelayService _skipProneService(List<Map<String, dynamic>> posted) {
  final service = ShuttleDelayService(
    repository: ShuttleDelayRepository(
      baseUrl: 'https://example.com',
      client: MockClient((request) async {
        if (request.method == 'POST') {
          posted.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response(
            jsonEncode({'matched_schedule_id': 7, 'ambiguous': false}),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'date': '2026-11-09',
            'enabled': true,
            'items': [],
            'skip_prone_stops': _skipProneJson,
          }),
          200,
        );
      }),
    ),
    analytics: (_, _) {},
    deviceId: () async => 'id',
    clock: () => DateTime(2026, 11, 9, 8, 40),
  );
  service.enabled.value = true;
  service.skipProneStops.assignAll(
    _skipProneJson.map((e) => ShuttleSkipProneStop.tryParse(e)!),
  );
  return service;
}

class _FakeChecker extends ShuttleReportLocationChecker {
  _FakeChecker(this.results);

  /// stationId → 결과. 없으면 ok.
  final Map<int, ShuttleReportLocationResult> results;
  final checked = <int>[];

  @override
  Future<ShuttleReportLocationResult> check(
    BuildContext context, {
    required int stationId,
    required ShuttleDelayReportMode mode,
  }) async {
    checked.add(stationId);
    return results[stationId] ?? ShuttleReportLocationResult.ok;
  }
}

void main() {
  group('ShuttleRidingBar compact', () {
    testWidgets('다음 정류장과 예정 시각을 두 줄로 보이고 X로 끝낸다', (tester) async {
      final service = _service();
      service.startRiding(
        routeId: 1,
        scheduleId: 7,
        stops: _stops(),
        boardingIndex: 0,
        alightingIndex: 2,
        label: '08:30 아캠→천캠',
      );
      await _pump(tester, service);

      expect(find.text('다음 천안터미널'), findsOneWidget);
      expect(find.text('탑승 중 · 08:40 예정', findRichText: true), findsOneWidget);
      expect(find.text('지났어요'), findsOneWidget);
      // 화면 읽기에는 정류장 이름까지 들려준다.
      expect(find.bySemanticsLabel('천안터미널 지났어요'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('riding-bar-close')));
      await tester.pump();
      expect(service.ridingSession.value, isNull);
      expect(find.byKey(const ValueKey('shuttle-riding-bar')), findsNothing);
    });

    testWidgets('하차 정류장이 다음이면 도착했어요로 바꾼다', (tester) async {
      final service = _service();
      service.startRiding(
        routeId: 1,
        scheduleId: 7,
        stops: _stops(),
        boardingIndex: 1,
        alightingIndex: 2,
      );
      await _pump(tester, service);

      expect(find.text('다음 천안캠퍼스 (하차)'), findsOneWidget);
      expect(find.text('도착했어요'), findsOneWidget);
    });

    testWidgets('직행이 잦은 정류장이 다음이 아니면 안 섰어요를 보이지 않는다', (tester) async {
      final service = _skipProneService([]);
      service.startRiding(
        routeId: 1,
        scheduleId: 7,
        stops: _stops(),
        boardingIndex: 1,
        alightingIndex: 2,
      );
      await _pump(tester, service, checker: _FakeChecker({}));
      await tester.pump();

      expect(find.text('다음 천안캠퍼스 (하차)'), findsOneWidget);
      expect(find.byKey(const ValueKey('riding-bar-skipped')), findsNothing);
    });

    testWidgets('직행이 잦은 정류장이면 섰어요 / 안 섰어요로 나누고 안 섰어요는 건너뛴다', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final posted = <Map<String, dynamic>>[];
      final service = _skipProneService(posted);
      final checker = _FakeChecker({});
      service.startRiding(
        routeId: 1,
        scheduleId: 7,
        stops: _stops(),
        boardingIndex: 0,
        alightingIndex: 2,
      );
      await _pump(tester, service, checker: checker);
      await tester.pump();

      expect(find.text('다음 천안터미널'), findsOneWidget);
      expect(find.text('섰어요'), findsOneWidget);
      expect(find.text('안 섰어요'), findsOneWidget);
      expect(find.bySemanticsLabel('천안터미널에 안 서고 지나갔어요'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('riding-bar-skipped')));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(posted.single['report_type'], 'PASSED_BY');
      expect(posted.single['mode'], 'RIDING');
      expect(posted.single['station_id'], 2);
      // 방금 떠난 천안역 근처면 바로 통과한다.
      expect(checker.checked, [1]);
      // 안 선 정류장을 건너뛰고 하차 정류장으로 넘어간다.
      expect(find.text('다음 천안캠퍼스 (하차)'), findsOneWidget);
      expect(find.byKey(const ValueKey('riding-bar-skipped')), findsNothing);
    });

    testWidgets('안 섰어요는 떠난 정류장에서 멀면 그 정류장 근처인지도 본다', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final posted = <Map<String, dynamic>>[];
      final service = _skipProneService(posted);
      final checker = _FakeChecker({
        1: ShuttleReportLocationResult.tooFar,
        2: ShuttleReportLocationResult.tooFar,
      });
      service.startRiding(
        routeId: 1,
        scheduleId: 7,
        stops: _stops(),
        boardingIndex: 0,
        alightingIndex: 2,
      );
      await _pump(tester, service, checker: checker);
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('riding-bar-skipped')));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(checker.checked, [1, 2]);
      expect(posted, isEmpty);
      expect(find.text('정류장 근처에서만 제보할 수 있어요.'), findsOneWidget);
      expect(find.text('다음 천안터미널'), findsOneWidget);
    });

    testWidgets('좁은 폰에서도 넘치지 않고 넓은 화면에서는 폭을 줄인다', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;

      final service = _service();
      service.startRiding(
        routeId: 1,
        scheduleId: 7,
        stops: _stops(middle: '천안 충무병원 맞은편 아주 긴 정류장 이름'),
        boardingIndex: 0,
        alightingIndex: 2,
      );

      tester.view.physicalSize = const Size(320, 640);
      await _pump(tester, service);
      expect(tester.takeException(), isNull);

      // 두 버튼(섰어요 / 안 섰어요)이 같이 있어도 넘치지 않는다.
      final skipService = _skipProneService([]);
      skipService.startRiding(
        routeId: 1,
        scheduleId: 7,
        stops: _stops(middle: '천안 충무병원 맞은편 아주 긴 정류장 이름'),
        boardingIndex: 0,
        alightingIndex: 2,
      );
      // 바는 처음 만들 때 받은 서비스를 계속 쓰므로 새로 그린다.
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, skipService, checker: _FakeChecker({}));
      await tester.pump();
      expect(find.text('안 섰어요'), findsOneWidget);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(900, 700);
      await _pump(tester, service);
      final width = tester
          .getSize(find.byKey(const ValueKey('shuttle-riding-bar')))
          .width;
      expect(width, lessThanOrEqualTo(560));
    });
  });
}
