import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_delay_repository.dart';
import 'package:hsro/features/shuttle/services/shuttle_delay_service.dart';
import 'package:hsro/features/shuttle/services/shuttle_report_location_checker.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_stop_live_widgets.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_waiting_bar.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _now = DateTime(2026, 11, 9, 8, 50);

/// 제보를 받는 서버 흉내. POST body와 DELETE ID를 모은다.
class _Server {
  final posts = <Map<String, dynamic>>[];
  final deletes = <String>[];

  http.Client get client => MockClient((request) async {
    if (request.method == 'POST') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      posts.add(body);
      return http.Response(
        jsonEncode({
          'client_report_id': body['client_report_id'],
          'report_ids': [posts.length],
          'route_ids': body['route_ids'],
        }),
        200,
      );
    }
    if (request.method == 'DELETE') {
      deletes.add(request.url.pathSegments.last);
      return http.Response('', 204);
    }
    return http.Response('{}', 500);
  });
}

class _FakeChecker extends ShuttleReportLocationChecker {
  final checks = <(int, ShuttleDelayReportMode)>[];

  @override
  Future<ShuttleReportLocationResult> check(
    BuildContext context, {
    required int stationId,
    required ShuttleDelayReportMode mode,
  }) async {
    checks.add((stationId, mode));
    return ShuttleReportLocationResult.ok;
  }
}

ShuttleDelayService _service(_Server server, {DateTime? at}) {
  final service = ShuttleDelayService(
    repository: ShuttleDelayRepository(
      baseUrl: 'https://example.com',
      client: server.client,
    ),
    analytics: (_, _) {},
    deviceId: () async => 'id',
    clock: () => at ?? _now,
  );
  service.enabled.value = true;
  return service;
}

ShuttleJourney _journey(
  int scheduleId,
  String time, {
  int routeId = 1,
  String name = '천캠 → 아캠',
  int? stationId,
}) => ShuttleJourney(
  scheduleId: scheduleId,
  routeId: routeId,
  routeName: name,
  originStationId: stationId,
  originArrivalTime: time,
  destinationArrivalTime: '09:30:00',
  originStopOrder: 2,
  destinationStopOrder: 3,
  durationMinutes: 30,
  intermediateStopCount: 0,
);

List<ScheduleStop> _stops(String boarding) => [
  ScheduleStop(
    stationName: '아산캠퍼스',
    arrivalTime: '08:30:00',
    stopOrder: 1,
    stationId: 10,
  ),
  ScheduleStop(
    stationName: '천안아산역 [천캠방향]',
    arrivalTime: boarding,
    stopOrder: 2,
    stationId: 20,
  ),
  ScheduleStop(
    stationName: '천안캠퍼스',
    arrivalTime: '09:30:00',
    stopOrder: 3,
    stationId: 30,
  ),
];

String _name(int id) => switch (id) {
  10 => '아산캠퍼스',
  20 => '천안아산역',
  30 => '천안캠퍼스',
  _ => '정류장$id',
};

Future<void> _pump(
  WidgetTester tester,
  ShuttleDelayService service,
  List<ShuttleJourney> journeys, {
  _FakeChecker? checker,
  int originIndex = 1,
  List<int>? loaded,
}) {
  return tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: const SizedBox.expand(),
        bottomNavigationBar: ShuttleJourneyBottomBar(
          service: service,
          journeys: journeys,
          stationId: originIndex == 0 ? 10 : 20,
          stationName: _name,
          locationChecker: checker ?? _FakeChecker(),
          loadStops: (journey) async {
            loaded?.add(journey.scheduleId);
            return (_stops(journey.originArrivalTime), originIndex, 2);
          },
        ),
      ),
    ),
  );
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('ShuttleJourneyBottomBar', () {
    testWidgets('승차 예정 10분 전~30분 뒤에만 보인다', (tester) async {
      final service = _service(_Server());
      await _pump(tester, service, [_journey(1, '09:05:00')]);
      expect(find.byKey(const ValueKey('shuttle-waiting-bar')), findsNothing);

      await _pump(tester, service, [_journey(1, '08:55:00')]);
      expect(find.byKey(const ValueKey('shuttle-waiting-bar')), findsOneWidget);
      expect(
        find.text('천안아산역 · 다음 버스 08:55 예정', findRichText: true),
        findsOneWidget,
      );
      // 예정 시각 전에는 "안 와요"를 누를 수 없다.
      final notYet = tester.widget<OutlinedButton>(
        find.descendant(
          of: find.byKey(const ValueKey('waiting-bar-not-yet')),
          matching: find.byType(OutlinedButton),
        ),
      );
      expect(notYet.onPressed, isNull);
    });

    testWidgets('안 와요 → 기다린 시간 → 노선 모두에 보내고 2분 안에 취소', (tester) async {
      final server = _Server();
      final service = _service(server);
      final checker = _FakeChecker();
      await _pump(tester, service, [
        _journey(1, '08:45:00', routeId: 1),
        _journey(2, '08:47:00', routeId: 2, name: '천캠 → KTX'),
      ], checker: checker);

      await tester.tap(find.byKey(const ValueKey('waiting-bar-not-yet')));
      await tester.pump();
      expect(find.text('얼마나 기다렸어요?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('waiting-bar-waited-10')));
      await _settle(tester);

      final body = server.posts.single;
      expect(body['route_ids'], [1, 2]);
      expect(body['station_id'], 20);
      expect(body['report_type'], 'NOT_YET');
      expect(body['mode'], 'WAITING');
      expect(body['waited_minutes'], 10);
      // 기다리는 사람은 200m 기준으로 확인한다.
      expect(checker.checks, [(20, ShuttleDelayReportMode.waiting)]);
      expect(find.byKey(const ValueKey('waiting-bar-sent')), findsOneWidget);
      expect(find.text('안 왔다고 알렸어요 · 08:50'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('waiting-bar-undo')));
      await _settle(tester);
      expect(server.deletes, [body['client_report_id']]);
      expect(service.myReports, isEmpty);
      expect(find.byKey(const ValueKey('waiting-bar-sent')), findsNothing);
    });

    testWidgets('묶인 정류장은 노선마다 실제 승차 정류장으로 읽고 보낸다', (tester) async {
      // 천안아산역처럼 검색한 정류장(20) 안에 방향별 정류장(20, 21)이 묶인 경우
      final server = _Server();
      final service = _service(server);
      final checker = _FakeChecker();
      service.stopLive.assignAll({
        '2:21': ShuttleStopLive(
          routeId: 2,
          stationId: 21,
          notYet: ShuttleStopNotYet(
            since: DateTime(2026, 11, 9, 8, 40),
            count: 2,
            asOf: DateTime(2026, 11, 9, 8, 49),
          ),
        ),
      });
      await _pump(tester, service, [
        _journey(1, '08:45:00', routeId: 1, stationId: 20),
        _journey(2, '08:47:00', routeId: 2, name: '아캠 → KTX', stationId: 21),
      ], checker: checker);
      // 안 왔다는 제보는 회차 카드가 보여 주고, 바 첫 줄에는 쓰지 않는다.
      expect(
        find.text('천안아산역 · 셔틀을 기다리는 중', findRichText: true),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('waiting-bar-not-yet')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('waiting-bar-waited-5')));
      await _settle(tester);

      expect(
        [
          for (final body in server.posts)
            (body['station_id'], '${body['route_ids']}'),
        ],
        [(20, '[1]'), (21, '[2]')],
      );
      // 둘 중 가까운 정류장 하나면 된다.
      expect(checker.checks.first.$1, 20);
      expect(find.byKey(const ValueKey('waiting-bar-sent')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('waiting-bar-undo')));
      await _settle(tester);
      expect(server.deletes.toSet(), {
        for (final body in server.posts) body['client_report_id'],
      });
      expect(service.myReports, isEmpty);
    });

    testWidgets('기다린 시간 고르기는 닫을 수 있다', (tester) async {
      final server = _Server();
      final service = _service(server);
      await _pump(tester, service, [_journey(1, '08:45:00')]);
      await tester.tap(find.byKey(const ValueKey('waiting-bar-not-yet')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('waiting-bar-cancel-step')));
      await tester.pump();
      expect(find.text('얼마나 기다렸어요?'), findsNothing);
      expect(server.posts, isEmpty);
    });

    testWidgets('탔어요 → 노선 고르기 → 도착 제보 후 탑승 중 바, 취소하면 돌아온다', (tester) async {
      final server = _Server();
      final service = _service(server);
      final checker = _FakeChecker();
      final loaded = <int>[];
      await _pump(
        tester,
        service,
        [
          _journey(1, '08:40:00', routeId: 1),
          _journey(2, '08:48:00', routeId: 1),
          _journey(3, '08:47:00', routeId: 2, name: '천캠 → KTX'),
        ],
        checker: checker,
        loaded: loaded,
      );

      await tester.tap(find.byKey(const ValueKey('waiting-bar-board')));
      await tester.pump();
      expect(find.text('어느 버스예요?'), findsOneWidget);
      expect(find.text('천캠→아캠'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('waiting-bar-route-1')));
      await _settle(tester);

      // 지금과 가장 가까운 08:48 회차의 정류장으로 시작한다.
      expect(loaded, [2]);
      final body = server.posts.single;
      expect(body['route_ids'], [1]);
      expect(body['report_type'], 'ARRIVED');
      expect(body['mode'], 'RIDING');
      // 이미 출발했을 수 있어 탑승 반경(500m)으로 확인한다.
      expect(checker.checks.single.$2, ShuttleDelayReportMode.riding);
      final session = service.ridingSession.value!;
      expect(session.boardReportId, body['client_report_id']);
      expect(session.label, '천캠→아캠');
      expect(find.byKey(const ValueKey('shuttle-riding-bar')), findsOneWidget);
      expect(find.text('다음 천안캠퍼스 (하차)'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('riding-bar-undo')));
      await _settle(tester);
      expect(server.deletes, [body['client_report_id']]);
      expect(service.ridingSession.value, isNull);
      expect(find.byKey(const ValueKey('shuttle-waiting-bar')), findsOneWidget);
    });

    testWidgets('기점에서 탔어요는 제보 없이 출발했어요부터 받는다', (tester) async {
      final server = _Server();
      final service = _service(server);
      await _pump(tester, service, [_journey(1, '08:55:00')], originIndex: 0);

      await tester.tap(find.byKey(const ValueKey('waiting-bar-board')));
      await _settle(tester);

      expect(server.posts, isEmpty);
      expect(service.ridingSession.value!.boardedAtOrigin, isTrue);
      expect(find.text('출발했어요'), findsOneWidget);
    });

    testWidgets('⋯ 메뉴의 만차라 못 탔어요는 버스가 온 것으로 보낸다', (tester) async {
      final server = _Server();
      final service = _service(server);
      await _pump(tester, service, [_journey(1, '08:48:00')]);

      await tester.tap(find.byKey(const ValueKey('waiting-bar-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('만차라 못 탔어요'));
      await _settle(tester);

      final body = server.posts.single;
      expect(body['report_type'], 'ARRIVED');
      expect(body['mode'], 'WAITING');
      expect(body['full'], isTrue);
      expect(find.text('만차라 못 탔다고 알렸어요 · 08:50'), findsOneWidget);
      expect(service.ridingSession.value, isNull);
    });

    testWidgets('첫 줄은 정류장 실시간을 우선순위대로 보여 준다', (tester) async {
      final service = _service(_Server());
      service.stopLive.assignAll({
        '1:20': ShuttleStopLive(
          routeId: 1,
          stationId: 20,
          lastBus: ShuttleStopBus(at: DateTime(2026, 11, 9, 8, 41)),
          notYet: ShuttleStopNotYet(
            since: DateTime(2026, 11, 9, 8, 41),
            count: 2,
            asOf: DateTime(2026, 11, 9, 8, 49),
          ),
        ),
      });
      await _pump(tester, service, [_journey(1, '08:45:00')]);
      expect(
        find.text('천안아산역 · 마지막 버스 08:41 (제보 1명)', findRichText: true),
        findsOneWidget,
      );

      service.stopLive['1:20'] = ShuttleStopLive(
        routeId: 1,
        stationId: 20,
        approaching: ShuttleStopApproaching(
          fromStationId: 10,
          seenAt: DateTime(2026, 11, 9, 8, 48),
          eta: DateTime(2026, 11, 9, 8, 54),
          rider: true,
        ),
      );
      await tester.pump();
      expect(
        find.text('천안아산역 · 아산캠퍼스 08:48 지남 → 약 08:54 (탑승자)', findRichText: true),
        findsOneWidget,
      );

      // 앞 정류장 "안 와요"는 회차 카드가 알리고, 바 첫 줄에는 쓰지 않는다.
      service.stopLive['1:20'] = ShuttleStopLive(
        routeId: 1,
        stationId: 20,
        upstreamNotYet: ShuttleStopUpstreamNotYet(
          stationId: 10,
          since: DateTime(2026, 11, 9, 8, 40),
          count: 2,
          asOf: DateTime(2026, 11, 9, 8, 49),
        ),
      );
      await tester.pump();
      expect(
        find.text('천안아산역 · 셔틀을 기다리는 중', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('앞 정류장', findRichText: true), findsNothing);
    });

    testWidgets('좁은 폰에서도 넘치지 않는다', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      final service = _service(_Server());
      await _pump(tester, service, [
        _journey(1, '08:45:00', name: '천안캠퍼스 → 아산캠퍼스 아주 긴 노선 이름'),
        _journey(2, '08:47:00', routeId: 2, name: 'KTX 순환 아주 긴 노선 이름'),
      ]);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('waiting-bar-board')));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('ShuttleLiveSummaryCard', () {
    const stations = [
      (id: 10, name: '아산캠퍼스'),
      (id: 20, name: '천안아산역'),
      (id: 30, name: '천안캠퍼스'),
    ];

    testWidgets('사실이 있는 정류장만 노선 순서로, 없으면 숨긴다', (tester) async {
      final service = _service(_Server());
      Future<void> pump() => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ShuttleLiveSummaryCard(
              routeId: 1,
              stations: stations,
              service: service,
            ),
          ),
        ),
      );
      await pump();
      expect(find.byKey(const ValueKey('shuttle-live-summary')), findsNothing);

      service.stopLive.assignAll({
        '1:30': ShuttleStopLive(
          routeId: 1,
          stationId: 30,
          notYet: ShuttleStopNotYet(
            since: DateTime(2026, 11, 9, 8, 38),
            count: 2,
            asOf: DateTime(2026, 11, 9, 8, 49),
          ),
        ),
        '1:10': ShuttleStopLive(
          routeId: 1,
          stationId: 10,
          lastBus: ShuttleStopBus(
            at: DateTime(2026, 11, 9, 8, 46),
            rider: true,
          ),
        ),
        // 다른 노선은 보이지 않는다.
        '2:20': ShuttleStopLive(
          routeId: 2,
          stationId: 20,
          lastBus: ShuttleStopBus(at: DateTime(2026, 11, 9, 8, 47)),
        ),
      });
      await tester.pump();
      expect(find.text('지금 버스 · 이용자 제보'), findsOneWidget);
      final texts = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('shuttle-live-summary')),
              matching: find.byType(Text),
            ),
          )
          .map((e) => e.data)
          .toList();
      expect(
        texts,
        containsAllInOrder([
          '아산캠퍼스 08:46 지남 (탑승자)',
          '천안캠퍼스 안 왔다는 제보 2명 · 12분째',
        ]),
      );
      expect(texts.any((e) => e?.contains('천안아산역') ?? false), isFalse);
    });
  });
}
