import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_delay_repository.dart';
import 'package:hsro/features/shuttle/services/shuttle_delay_service.dart';
import 'package:hsro/features/shuttle/utils/shuttle_delay_logic.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

ScheduleStop _stop(int order, String time, {int? stationId}) => ScheduleStop(
  stationName: '정류장$order',
  arrivalTime: time,
  stopOrder: order,
  stationId: stationId ?? order * 10,
);

final _stops = [
  _stop(1, '08:30:00'),
  _stop(2, '08:45:00'),
  _stop(3, '09:00:00'),
];

Schedule _schedule(int id, int hour, int minute) {
  final now = DateTime.now();
  final start = DateTime(now.year, now.month, now.day, hour, minute);
  return Schedule(
    id: id,
    routeId: 1,
    scheduleType: 'Weekday',
    startTime: start,
    endTime: start.add(const Duration(minutes: 48)),
    round: id,
  );
}

DateTime _today(int hour, int minute) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day, hour, minute);
}

MyShuttleDelayReport _mine({
  required int stopOrder,
  required DateTime at,
  ShuttleDelayReportType type = ShuttleDelayReportType.arrived,
  int stationId = 20,
  int? scheduleId = 7,
  bool full = false,
}) => MyShuttleDelayReport(
  routeId: 1,
  stationId: stationId,
  stopOrder: stopOrder,
  scheduleId: scheduleId,
  type: type,
  mode: ShuttleDelayReportMode.riding,
  reportedAt: at,
  full: full,
);

ShuttleJourney _journey(
  int scheduleId,
  String time, {
  int routeId = 1,
  int? stationId,
}) => ShuttleJourney(
  scheduleId: scheduleId,
  routeId: routeId,
  originStationId: stationId,
  routeName: '노선$routeId',
  originArrivalTime: time,
  destinationArrivalTime: '23:59:00',
  originStopOrder: 2,
  destinationStopOrder: 5,
  durationMinutes: 20,
  intermediateStopCount: 2,
);

ShuttleStopLive _live({
  int routeId = 1,
  int stationId = 20,
  ShuttleStopBus? lastBus,
  ShuttleStopPassedEstimate? passedEstimate,
  ShuttleStopNotYet? notYet,
  ShuttleStopApproaching? approaching,
  ShuttleStopUpstreamNotYet? upstreamNotYet,
  ShuttleStopSkipped? skipped,
}) => ShuttleStopLive(
  routeId: routeId,
  stationId: stationId,
  lastBus: lastBus,
  passedEstimate: passedEstimate,
  notYet: notYet,
  approaching: approaching,
  upstreamNotYet: upstreamNotYet,
  skipped: skipped,
);

ShuttleStopPassedEstimate _passed(int hour, int minute, {bool rider = true}) =>
    ShuttleStopPassedEstimate(
      at: _today(hour, minute),
      fromStationId: 30,
      seenAt: _today(hour, minute + 10),
      rider: rider,
    );

/// 제보 요청을 기록하는 서비스. [submitStatus]가 0이면 연결 실패로 본다.
class _FakeServer {
  _FakeServer({this.submitStatus = 200});

  int submitStatus;
  final posts = <Map<String, dynamic>>[];
  final deletes = <String>[];

  http.Client get client => MockClient((request) async {
    if (request.method == 'POST') {
      if (submitStatus == 0) throw http.ClientException('down');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      posts.add(body);
      if (submitStatus != 200) {
        return http.Response(
          jsonEncode({
            'detail': {'code': 'NO_RUN_NEARBY', 'message': '없어요'},
          }),
          submitStatus,
        );
      }
      return http.Response(
        jsonEncode({
          'client_report_id': body['client_report_id'],
          'report_ids': [1],
          'route_ids': body['route_ids'],
        }),
        200,
      );
    }
    if (request.method == 'DELETE') {
      deletes.add(request.url.pathSegments.last);
      return http.Response('', 204);
    }
    return http.Response(
      jsonEncode({'date': 'x', 'enabled': true, 'items': []}),
      200,
    );
  });
}

void main() {
  group('isWithinReportRadius', () {
    test('waiting 200m plus accuracy', () {
      expect(
        isWithinReportRadius(190, 0, ShuttleDelayReportMode.waiting),
        isTrue,
      );
      expect(
        isWithinReportRadius(250, 0, ShuttleDelayReportMode.waiting),
        isFalse,
      );
      expect(
        isWithinReportRadius(250, 60, ShuttleDelayReportMode.waiting),
        isTrue,
      );
    });

    test('riding 500m and accuracy capped at 300m', () {
      expect(
        isWithinReportRadius(500, 0, ShuttleDelayReportMode.riding),
        isTrue,
      );
      expect(
        isWithinReportRadius(800, 1000, ShuttleDelayReportMode.riding),
        isTrue,
      );
      expect(
        isWithinReportRadius(801, 1000, ShuttleDelayReportMode.riding),
        isFalse,
      );
      expect(
        isWithinReportRadius(501, 1000, ShuttleDelayReportMode.waiting),
        isFalse,
      );
    });
  });

  group('adjustedTimeLabel', () {
    test('adds delay', () {
      expect(adjustedTimeLabel('08:30:00', 8), '08:38');
      expect(adjustedTimeLabel('08:55', 10), '09:05');
    });

    test('wraps past midnight', () {
      expect(adjustedTimeLabel('23:55:00', 10), '00:05');
      expect(adjustedTimeLabel('00:02', -5), '23:57');
    });

    test('invalid time gives null', () {
      expect(adjustedTimeLabel('', 5), isNull);
    });
  });

  group('run finish and server offset', () {
    test('confirmed delay extends the run', () {
      const run = ShuttleRunDelay(
        scheduleId: 7,
        status: ShuttleRunDelayStatus.delayed,
        delayMinutes: 10,
        confirmed: true,
      );
      expect(isRunFinished(_stops, _today(9, 5), run: run), isFalse);
      expect(isRunFinished(_stops, _today(9, 11), run: run), isTrue);
    });

    test('service now() follows server_time', () async {
      SharedPreferences.setMockInitialValues({});
      final deviceNow = _today(8, 0);
      final service = ShuttleDelayService(
        repository: ShuttleDelayRepository(
          baseUrl: 'https://example.com',
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'date': 'x',
                'enabled': true,
                'server_time': _today(8, 3).toIso8601String(),
                'items': [
                  {'schedule_id': 7, 'status': 'cancelled'},
                ],
              }),
              200,
            ),
          ),
        ),
        clock: () => deviceNow,
        analytics: (_, _) {},
        deviceId: () async => 'id',
      );

      await service.refresh();

      expect(service.serverOffset, const Duration(minutes: 3));
      expect(service.now(), _today(8, 3));
      expect(service.enabled.value, isTrue);
      expect(service.delays[7]?.isCancelled, isTrue);
    });

    test('switch off clears delays', () async {
      SharedPreferences.setMockInitialValues({});
      var enabled = true;
      final service = ShuttleDelayService(
        repository: ShuttleDelayRepository(
          baseUrl: 'https://example.com',
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'date': 'x',
                'enabled': enabled,
                'items': [
                  {'schedule_id': 7, 'status': 'cancelled'},
                ],
              }),
              200,
            ),
          ),
        ),
        analytics: (_, _) {},
        deviceId: () async => 'id',
      );
      await service.refresh();
      expect(service.delays, isNotEmpty);
      enabled = false;
      await service.refresh();
      expect(service.enabled.value, isFalse);
      expect(service.delays, isEmpty);
    });

    test('submit logs analytics without route, station or time', () async {
      SharedPreferences.setMockInitialValues({});
      final events = <(String, Map<String, Object>)>[];
      final server = _FakeServer();
      final service = ShuttleDelayService(
        repository: ShuttleDelayRepository(
          baseUrl: 'https://example.com',
          client: server.client,
        ),
        analytics: (name, params) => events.add((name, params)),
        deviceId: () async => 'id',
        clock: () => _today(8, 50),
      );

      final result = await service.submit(
        routeIds: [1, 2],
        stationId: 20,
        stopOrders: {1: 2, 2: 4},
        type: ShuttleDelayReportType.notYet,
        mode: ShuttleDelayReportMode.waiting,
        waitedMinutes: 10,
        pressedAt: _today(8, 50).subtract(const Duration(seconds: 8)),
        source: 'wait_bar',
      );

      expect(result.queued, isFalse);
      expect(result.routeIds, [1, 2]);
      expect(server.posts.single['elapsed_seconds'], 8);
      expect(server.posts.single['client_report_id'], result.clientReportId);
      expect(events.single.$1, 'shuttle_delay_submit');
      expect(events.single.$2, {
        'type': 'NOT_YET',
        'mode': 'WAITING',
        'source': 'wait_bar',
        'result_code': 'OK',
      });
      // 노선마다 기록하고, 누른 시각으로 남긴다.
      expect(service.myReports.map((e) => (e.routeId, e.stopOrder)), [
        (1, 2),
        (2, 4),
      ]);
      expect(
        service.myReports.first.reportedAt,
        _today(8, 50).subtract(const Duration(seconds: 8)),
      );
      expect(service.myReports.first.waitedMinutes, 10);
    });

    test('연결이 안 되면 기기에 두고 같은 ID로 다시 보낸다', () async {
      SharedPreferences.setMockInitialValues({});
      final server = _FakeServer(submitStatus: 0);
      var clock = _today(8, 50);
      final service = ShuttleDelayService(
        repository: ShuttleDelayRepository(
          baseUrl: 'https://example.com',
          client: server.client,
        ),
        analytics: (_, _) {},
        deviceId: () async => 'id',
        clock: () => clock,
      );

      final result = await service.submit(
        routeIds: [1],
        stationId: 20,
        type: ShuttleDelayReportType.arrived,
        mode: ShuttleDelayReportMode.riding,
      );
      expect(result.queued, isTrue);
      expect(service.isPending(result.clientReportId), isTrue);
      // 다시 보내는 동안에도 탑승 중 다음 정류장이 넘어가도록 기록해 둔다.
      expect(service.myReports.single.clientReportId, result.clientReportId);

      server.submitStatus = 200;
      clock = clock.add(const Duration(seconds: 20));
      service.didChangeAppLifecycleState(AppLifecycleState.paused);
      service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(server.posts.single['client_report_id'], result.clientReportId);
      expect(server.posts.single['elapsed_seconds'], 20);
      expect(service.isPending(result.clientReportId), isFalse);
    });

    test('취소하면 서버에 지우고 내 기록과 탑승 중을 지운다', () async {
      SharedPreferences.setMockInitialValues({});
      final server = _FakeServer();
      final events = <(String, Map<String, Object>)>[];
      final service = ShuttleDelayService(
        repository: ShuttleDelayRepository(
          baseUrl: 'https://example.com',
          client: server.client,
        ),
        analytics: (name, params) => events.add((name, params)),
        deviceId: () async => 'id',
        clock: () => _today(8, 50),
      );
      final result = await service.submit(
        routeIds: [1],
        stationId: 20,
        stopOrders: {1: 2},
        type: ShuttleDelayReportType.arrived,
        mode: ShuttleDelayReportMode.riding,
      );
      service.startRiding(
        routeId: 1,
        scheduleId: 7,
        stops: _stops,
        boardingIndex: 1,
        boardReportId: result.clientReportId,
      );
      expect(service.undoableReport()?.clientReportId, result.clientReportId);

      await service.withdraw(result.clientReportId);

      expect(server.deletes, [result.clientReportId]);
      expect(service.myReports, isEmpty);
      expect(service.ridingSession.value, isNull);
      expect(events.last.$1, 'shuttle_delay_undo');
      expect(events.last.$2, {'type': 'ARRIVED', 'result_code': 'OK'});
    });
  });

  group('recentRepeatReport', () {
    test('같은 정류장 같은 종류는 5분 동안 막는다', () {
      final reports = [
        _mine(
          stopOrder: 2,
          at: _today(8, 50),
          type: ShuttleDelayReportType.notYet,
        ),
      ];
      MyShuttleDelayReport? recent(DateTime now) => recentRepeatReport(
        myReports: reports,
        routeId: 1,
        stationId: 20,
        type: ShuttleDelayReportType.notYet,
        now: now,
      );
      expect(recent(_today(8, 54)), isNotNull);
      expect(recent(_today(8, 55)), isNull);
      // 다른 종류 제보는 막지 않는다.
      expect(
        recentRepeatReport(
          myReports: reports,
          routeId: 1,
          stationId: 20,
          type: ShuttleDelayReportType.passedBy,
          now: _today(8, 52),
        ),
        isNull,
      );
    });
  });

  group('waitingJourneys', () {
    final journeys = [
      _journey(1, '08:20:00'),
      _journey(2, '08:40:00'),
      _journey(3, '09:00:00'),
    ];

    test('승차 예정 10분 전부터 30분 뒤까지', () {
      List<int> ids(DateTime now) =>
          waitingJourneys(journeys, now).map((e) => e.scheduleId).toList();
      expect(ids(_today(8, 9)), isEmpty);
      expect(ids(_today(8, 10)), [1]);
      expect(ids(_today(8, 45)), [1, 2]);
      expect(ids(_today(8, 50)), [1, 2, 3]);
      expect(ids(_today(8, 51)), [2, 3]);
      expect(ids(_today(9, 31)), isEmpty);
    });

    test('관리자 결행 회차는 빼고, 확정 지연만큼 늦춘다', () {
      const cancelled = ShuttleRunDelay(
        scheduleId: 2,
        status: ShuttleRunDelayStatus.cancelled,
      );
      expect(
        waitingJourneys(
          journeys,
          _today(8, 45),
          delays: {2: cancelled},
        ).map((e) => e.scheduleId),
        [1],
      );
      const late = ShuttleRunDelay(
        scheduleId: 1,
        status: ShuttleRunDelayStatus.delayed,
        confirmed: true,
        delayMinutes: 10,
        stopDelays: [ShuttleStopDelay(stopOrder: 2, delayMinutes: 10)],
      );
      expect(
        waitingJourneys(
          journeys,
          _today(8, 59),
          delays: {1: late},
        ).map((e) => e.scheduleId),
        [1, 2, 3],
      );
    });

    test('안 와요는 승차 예정이 지난 회차가 있을 때만', () {
      final waiting = waitingJourneys(journeys, _today(8, 12));
      expect(canReportNotYet(waiting, _today(8, 12)), isFalse);
      expect(canReportNotYet(waiting, _today(8, 20)), isTrue);
    });

    test('노선은 순서대로 한 번씩', () {
      expect(
        waitingRouteIds([
          _journey(1, '08:20:00', routeId: 4),
          _journey(2, '08:22:00', routeId: 2),
          _journey(3, '08:30:00', routeId: 4),
        ]),
        [4, 2],
      );
    });

    test('노선별 승차 정류장은 회차 것, 없으면 검색한 정류장', () {
      expect(
        waitingRouteStations([
          _journey(1, '08:20:00', routeId: 4, stationId: 21),
          _journey(2, '08:22:00', routeId: 2),
          _journey(3, '08:30:00', routeId: 4, stationId: 22),
        ], 20),
        {4: 21, 2: 20},
      );
    });
  });

  group('mergeStopLive', () {
    test('마지막 버스는 가장 최근, 안 와요는 그 뒤 것만, 예상은 가장 이른 것', () {
      final merged = mergeStopLive([
        _live(
          routeId: 1,
          lastBus: ShuttleStopBus(at: _today(8, 41)),
          approaching: ShuttleStopApproaching(
            fromStationId: 10,
            seenAt: _today(8, 50),
            eta: _today(8, 58),
          ),
        ),
        _live(
          routeId: 2,
          lastBus: ShuttleStopBus(at: _today(8, 30)),
          notYet: ShuttleStopNotYet(
            since: _today(8, 35),
            count: 2,
            asOf: _today(8, 52),
          ),
          approaching: ShuttleStopApproaching(
            fromStationId: 11,
            seenAt: _today(8, 49),
            eta: _today(8, 55),
          ),
        ),
        _live(
          routeId: 3,
          notYet: ShuttleStopNotYet(
            since: _today(8, 36),
            count: 1,
            asOf: _today(8, 40),
          ),
        ),
        null,
      ]);
      expect(merged.lastBus!.at, _today(8, 41));
      expect(merged.lastBusRouteId, 1);
      // 08:41 버스 뒤로도 안 왔다는 제보만 남고, since는 그 버스 뒤로 당겨진다.
      expect(merged.notYet!.since, _today(8, 41));
      expect(merged.notYet!.count, 2);
      expect(merged.approaching!.eta, _today(8, 55));
      expect(merged.approachingRouteId, 2);
    });

    test('뒤 정류장 제보로 짐작한 통과도 안 와요 기준이 되고, 앞 정류장 알림은 가장 이른 것', () {
      final merged = mergeStopLive([
        _live(
          routeId: 1,
          lastBus: ShuttleStopBus(at: _today(8, 30)),
          notYet: ShuttleStopNotYet(
            since: _today(8, 40),
            count: 2,
            asOf: _today(8, 52),
          ),
          upstreamNotYet: ShuttleStopUpstreamNotYet(
            stationId: 11,
            since: _today(8, 47),
            count: 1,
            asOf: _today(8, 50),
          ),
        ),
        _live(
          routeId: 2,
          // 다른 노선 버스가 08:45쯤 지나갔다.
          passedEstimate: _passed(8, 45),
          notYet: ShuttleStopNotYet(
            since: _today(8, 41),
            count: 3,
            asOf: _today(8, 44),
          ),
          upstreamNotYet: ShuttleStopUpstreamNotYet(
            stationId: 12,
            since: _today(8, 43),
            count: 2,
            asOf: _today(8, 51),
          ),
        ),
      ]);
      expect(merged.passedEstimate!.at, _today(8, 45));
      // 08:44 제보는 그 버스 전이라 빠지고, 남은 제보의 since는 08:45로 잘린다.
      expect(merged.notYet!.since, _today(8, 45));
      expect(merged.notYet!.count, 2);
      expect(merged.upstreamNotYet!.stationId, 12);

      // 마지막 버스보다 이른 통과 짐작은 쓰지 않는다.
      final older = mergeStopLive([
        _live(
          lastBus: ShuttleStopBus(at: _today(8, 50)),
          passedEstimate: _passed(8, 45),
        ),
      ]);
      expect(older.passedEstimate, isNull);
    });

    test('비어 있으면 isEmpty', () {
      expect(mergeStopLive(const []).isEmpty, isTrue);
    });
  });

  group('stopLiveHeadline', () {
    String name(int id) => '정류장$id';

    StopLiveLine? headline(
      MergedStopLive live,
      DateTime now, {
      DateTime? next,
    }) => stopLiveHeadline(
      live,
      now: now,
      stationName: name,
      nextScheduled: next,
    );

    test('앞 정류장 통과가 가장 먼저이고, 탑승자면 진하게', () {
      final live = MergedStopLive(
        approaching: ShuttleStopApproaching(
          fromStationId: 10,
          seenAt: _today(8, 50),
          eta: _today(8, 54),
          rider: true,
        ),
        notYet: ShuttleStopNotYet(
          since: _today(8, 40),
          count: 2,
          asOf: _today(8, 51),
        ),
      );
      expect(
        headline(live, _today(8, 51)),
        const StopLiveLine('정류장10 08:50 지남 → 약 08:54 (탑승자)', strong: true),
      );
      // 예상이 3분 넘게 지나면 흐리게
      expect(
        headline(MergedStopLive(approaching: live.approaching), _today(8, 58)),
        const StopLiveLine('정류장10 08:50 지남 · 약 08:54 예상이었어요 (탑승자)'),
      );
    });

    test('안 왔다는 제보는 첫 줄에 쓰지 않고, 예상이 지났으면 예상이었어요', () {
      final live = MergedStopLive(
        approaching: ShuttleStopApproaching(
          fromStationId: 10,
          seenAt: _today(8, 50),
          eta: _today(8, 54),
          rider: true,
        ),
        notYet: ShuttleStopNotYet(
          since: _today(8, 45),
          count: 2,
          asOf: _today(8, 58),
        ),
      );
      expect(
        headline(live, _today(8, 58)),
        const StopLiveLine('정류장10 08:50 지남 · 약 08:54 예상이었어요 (탑승자)'),
      );
      final onlyNotYet = MergedStopLive(
        lastBus: ShuttleStopBus(at: _today(8, 41)),
        notYet: ShuttleStopNotYet(
          since: _today(8, 41),
          count: 2,
          asOf: _today(8, 52),
        ),
      );
      expect(
        headline(onlyNotYet, _today(8, 53)),
        const StopLiveLine('마지막 버스 08:41 (제보 1명)'),
      );
      final single = MergedStopLive(
        notYet: ShuttleStopNotYet(
          since: _today(8, 45),
          count: 1,
          asOf: _today(8, 52),
        ),
      );
      expect(headline(single, _today(8, 52)), isNull);
      expect(
        headline(single, _today(8, 52), next: _today(8, 55)),
        const StopLiveLine('다음 버스 08:55 예정'),
      );
    });

    test('뒤 정류장 제보로 짐작한 통과', () {
      expect(
        headline(
          MergedStopLive(
            lastBus: ShuttleStopBus(at: _today(8, 30)),
            passedEstimate: _passed(8, 42),
            notYet: ShuttleStopNotYet(
              since: _today(8, 42),
              count: 1,
              asOf: _today(8, 50),
            ),
          ),
          _today(8, 50),
        ),
        const StopLiveLine('08:42쯤 지나갔을 수 있어요 · 정류장30 탑승자 기준', strong: true),
      );
      expect(
        headline(
          MergedStopLive(passedEstimate: _passed(8, 42, rider: false)),
          _today(8, 50),
        ),
        const StopLiveLine('08:42쯤 지나갔을 수 있어요 · 정류장30 제보 기준'),
      );
    });

    test('앞 정류장 안 와요는 첫 줄에 쓰지 않는다', () {
      final live = MergedStopLive(
        lastBus: ShuttleStopBus(at: _today(8, 20)),
        upstreamNotYet: ShuttleStopUpstreamNotYet(
          stationId: 11,
          since: _today(8, 38),
          count: 2,
          asOf: _today(8, 49),
        ),
      );
      expect(
        headline(live, _today(8, 50), next: _today(8, 52)),
        const StopLiveLine('마지막 버스 08:20 (제보 1명)'),
      );
    });

    test('직행, 마지막 버스, 다음 예정 순서', () {
      expect(
        headline(
          MergedStopLive(
            lastBus: ShuttleStopBus(at: _today(8, 30)),
            skipped: ShuttleStopSkipped(at: _today(8, 47)),
          ),
          _today(8, 50),
        ),
        const StopLiveLine('08:47쯤 만차로 안 서고 지나갔어요', strong: true),
      );
      expect(
        headline(
          MergedStopLive(lastBus: ShuttleStopBus(at: _today(8, 41))),
          _today(8, 50),
        ),
        const StopLiveLine('마지막 버스 08:41 (제보 1명)'),
      );
      expect(
        headline(
          MergedStopLive(
            lastBus: ShuttleStopBus(
              at: _today(8, 41),
              reporters: 3,
              full: true,
            ),
          ),
          _today(8, 50),
        ),
        const StopLiveLine('마지막 버스 08:41 (3명) · 만차', strong: true),
      );
      expect(
        headline(const MergedStopLive(), _today(8, 50), next: _today(8, 53)),
        const StopLiveLine('다음 버스 08:53 예정'),
      );
      expect(headline(const MergedStopLive(), _today(8, 50)), isNull);
    });
  });

  group('앞 정류장 안 와요 회차 카드 줄', () {
    final upstream = ShuttleStopUpstreamNotYet(
      stationId: 11,
      since: _today(8, 38),
      count: 2,
      asOf: _today(8, 49),
    );

    test('시각 없이 n분째, 오래됐으면 기준 시각', () {
      expect(
        upstreamNotYetLine(
          upstream,
          now: _today(8, 50),
          stationName: (id) => '정류장$id',
        ),
        const StopLiveLine('앞 정류장 정류장11 · 안 왔다는 제보 2명 · 12분째', strong: true),
      );
      expect(
        upstreamNotYetLine(
          upstream,
          now: _today(8, 53),
          stationName: (id) => '정류장$id',
        ).text,
        '앞 정류장 정류장11 · 안 왔다는 제보 2명 · 08:49 기준',
      );
    });

    test('앞 정류장에 닿을 예정이 기다리기 시작한 시각 + 3분 이후인 회차만 해당', () {
      bool concerns(int hour, int minute, {int travel = 0}) =>
          upstreamNotYetMayConcern(
            boardingTime: _today(hour, minute),
            upstream: ShuttleStopUpstreamNotYet(
              stationId: 11,
              since: _today(8, 38),
              count: 2,
              asOf: _today(8, 49),
              travelMinutes: travel,
            ),
          );
      expect(concerns(8, 40), isFalse);
      expect(concerns(8, 41), isTrue);
      // 앞 정류장에서 20분 걸리면 08:41 회차는 08:21에 앞 정류장을 지났다.
      expect(concerns(8, 41, travel: 20), isFalse);
      expect(concerns(9, 0, travel: 20), isFalse);
      expect(concerns(9, 1, travel: 20), isTrue);
    });
  });

  group('stopLiveSummaryLine', () {
    String name(int id) => '정류장$id';

    test('정류장 이름을 앞에 붙이고 안 왔다는 제보가 가장 먼저', () {
      final now = _today(8, 53);
      expect(
        stopLiveSummaryLine(
          _live(
            lastBus: ShuttleStopBus(at: _today(8, 30)),
            notYet: ShuttleStopNotYet(
              since: _today(8, 41),
              count: 2,
              asOf: _today(8, 52),
            ),
          ),
          now: now,
          name: '천안역',
          stationName: name,
        ),
        const StopLiveLine('천안역 안 왔다는 제보 2명 · 12분째', strong: true),
      );
      expect(
        stopLiveSummaryLine(
          _live(
            lastBus: ShuttleStopBus(at: _today(8, 30)),
            passedEstimate: _passed(8, 42),
          ),
          now: now,
          name: '천안역',
          stationName: name,
        ),
        const StopLiveLine('천안역 08:42쯤 지난 듯 (추정)'),
      );
      expect(
        stopLiveSummaryLine(
          _live(lastBus: ShuttleStopBus(at: _today(8, 50), rider: true)),
          now: now,
          name: '천안역',
          stationName: name,
        ),
        const StopLiveLine('천안역 08:50 지남 (탑승자)', strong: true),
      );
      expect(
        stopLiveSummaryLine(
          _live(
            approaching: ShuttleStopApproaching(
              fromStationId: 10,
              seenAt: _today(8, 50),
              eta: _today(8, 56),
            ),
          ),
          now: now,
          name: '천안역',
          stationName: name,
        ),
        const StopLiveLine('천안역 약 08:56 도착 예상 (제보 1명)'),
      );
    });
  });

  group('reportedNotComeCount', () {
    final live = MergedStopLive(
      notYet: ShuttleStopNotYet(
        since: _today(8, 36),
        count: 2,
        asOf: _today(8, 50),
      ),
    );

    test('승차 예정이 지났고 예정보다 3분 넘게 먼저부터 안 왔을 때만', () {
      // 예정 2분 전부터 기다렸으면 버스가 조금 일찍 떠났을 수 있다.
      expect(
        reportedNotComeCount(
          boardingTime: _today(8, 38),
          live: live,
          now: _today(8, 50),
        ),
        isNull,
      );
      expect(
        reportedNotComeCount(
          boardingTime: _today(8, 40),
          live: live,
          now: _today(8, 50),
        ),
        2,
      );
      // 예정 전
      expect(
        reportedNotComeCount(
          boardingTime: _today(8, 55),
          live: live,
          now: _today(8, 50),
        ),
        isNull,
      );
      // 예정 뒤부터 기다린 사람의 제보는 이 회차가 안 왔다는 뜻이 아니다.
      expect(
        reportedNotComeCount(
          boardingTime: _today(8, 30),
          live: live,
          now: _today(8, 50),
        ),
        isNull,
      );
      expect(
        reportedNotComeCount(
          boardingTime: _today(8, 40),
          live: const MergedStopLive(),
          now: _today(8, 50),
        ),
        isNull,
      );
    });
  });

  group('emphasizedScheduleId', () {
    final schedules = [
      _schedule(1, 8, 30),
      _schedule(2, 8, 45),
      _schedule(3, 9, 0),
    ];

    test('without delays picks next departure', () {
      expect(emphasizedScheduleId(schedules: schedules, now: _today(8, 31)), 2);
    });

    test('confirmed delay keeps run emphasized after scheduled time', () {
      final delays = {
        1: const ShuttleRunDelay(
          scheduleId: 1,
          status: ShuttleRunDelayStatus.delayed,
          delayMinutes: 8,
          confirmed: true,
        ),
      };
      expect(
        emphasizedScheduleId(
          schedules: schedules,
          now: _today(8, 35),
          delays: delays,
        ),
        1,
      );
    });

    test('unconfirmed or small delay is ignored', () {
      final delays = {
        1: const ShuttleRunDelay(
          scheduleId: 1,
          status: ShuttleRunDelayStatus.delayed,
          delayMinutes: 8,
        ),
      };
      expect(
        emphasizedScheduleId(
          schedules: schedules,
          now: _today(8, 35),
          delays: delays,
        ),
        2,
      );
    });

    test('cancelled and suspected runs are skipped', () {
      final delays = {
        2: const ShuttleRunDelay(
          scheduleId: 2,
          status: ShuttleRunDelayStatus.cancelled,
        ),
        3: const ShuttleRunDelay(
          scheduleId: 3,
          status: ShuttleRunDelayStatus.suspectedCancelled,
        ),
      };
      expect(
        emphasizedScheduleId(
          schedules: schedules,
          now: _today(8, 31),
          delays: delays,
        ),
        isNull,
      );
    });
  });

  group('ridingNextStopIndex', () {
    final stops = [
      _stop(1, '08:30:00'),
      _stop(2, '08:43:00'),
      _stop(3, '08:48:00'),
      _stop(4, '08:53:00'),
      _stop(5, '09:03:00'),
    ];

    int? next(
      List<MyShuttleDelayReport> mine, {
      DateTime? since,
      bool origin = false,
    }) => ridingNextStopIndex(
      stops: stops,
      boardingIndex: 1,
      alightingIndex: 3,
      routeId: 1,
      scheduleId: 7,
      myReports: mine,
      since: since,
      boardedAtOrigin: origin,
    );

    test('아직 지난 정류장이 없으면 승차 다음 정류장', () {
      expect(next(const []), 2);
    });

    test('기점에서 탔으면 승차 정류장 출발부터', () {
      expect(next(const [], origin: true), 1);
      expect(next([_mine(stopOrder: 2, at: _today(8, 44))], origin: true), 2);
    });

    test('만차라 못 탄 제보는 지난 것으로 보지 않는다', () {
      expect(next([_mine(stopOrder: 3, at: _today(8, 49), full: true)]), 2);
    });

    test('마지막으로 지난 정류장의 다음으로 넘어간다', () {
      expect(next([_mine(stopOrder: 2, at: _today(8, 44))]), 2);
      expect(next([_mine(stopOrder: 3, at: _today(8, 49))]), 3);
    });

    test('하차 정류장까지 알렸으면 null', () {
      expect(next([_mine(stopOrder: 4, at: _today(8, 54))]), isNull);
    });

    test('안 서고 지나간 정류장도 지난 것으로 본다', () {
      final skipped = _mine(
        stopOrder: 3,
        at: _today(8, 47),
        type: ShuttleDelayReportType.passedBy,
      );
      expect(next([skipped]), 3);
    });

    test('아직 안 왔어요는 지난 것으로 보지 않는다', () {
      final notYet = _mine(
        stopOrder: 3,
        at: _today(8, 49),
        type: ShuttleDelayReportType.notYet,
      );
      expect(next([notYet]), 2);
    });

    test('탑승 뒤 제보는 서버가 다른 회차로 맞춰도 이어 간다', () {
      final other = [_mine(stopOrder: 3, at: _today(8, 49), scheduleId: 8)];
      expect(next(other), 2);
      expect(next(other, since: _today(8, 40)), 3);
    });

    test('구간이 목록과 맞지 않으면 null', () {
      expect(
        ridingNextStopIndex(
          stops: stops,
          boardingIndex: 3,
          alightingIndex: 1,
          routeId: 1,
          scheduleId: 7,
        ),
        isNull,
      );
    });
  });

  group('ridingEtaLabel', () {
    final stops = [
      _stop(1, '08:30:00'),
      _stop(2, '08:43:00'),
      _stop(3, '08:48:00'),
    ];

    test('내 마지막 제보 + 시간표 소요', () {
      expect(
        ridingEtaLabel(
          stops: stops,
          nextIndex: 2,
          lastPassed: _mine(stopOrder: 2, at: _today(8, 52)),
        ),
        '약 08:57',
      );
    });

    test('제보가 없으면 시간표', () {
      expect(ridingEtaLabel(stops: stops, nextIndex: 2), '08:48 예정');
      expect(
        ridingEtaLabel(stops: stops, nextIndex: 0, departure: true),
        '08:30 출발 예정',
      );
    });
  });

  group('ShuttleSkipProneStop', () {
    test('노선·정류장·시간대가 맞을 때만 해당한다', () {
      final stop = ShuttleSkipProneStop.tryParse({
        'route_id': 2,
        'station_id': 6,
        'start': '07:30',
        'end': '09:30',
      })!;
      expect(stop.covers(routeId: 2, stationId: 6, at: _today(8, 0)), isTrue);
      expect(stop.covers(routeId: 2, stationId: 6, at: _today(9, 31)), isFalse);
      expect(stop.covers(routeId: 1, stationId: 6, at: _today(8, 0)), isFalse);
      expect(stop.covers(routeId: 2, stationId: 5, at: _today(8, 0)), isFalse);
    });

    test('자정을 넘는 시간대와 잘못된 형식', () {
      final night = ShuttleSkipProneStop.tryParse({
        'route_id': 1,
        'station_id': 1,
        'start': '23:00',
        'end': '01:00',
      })!;
      expect(night.covers(routeId: 1, stationId: 1, at: _today(0, 30)), isTrue);
      expect(
        night.covers(routeId: 1, stationId: 1, at: _today(12, 0)),
        isFalse,
      );
      expect(
        ShuttleSkipProneStop.tryParse({'route_id': 1, 'station_id': 'x'}),
        isNull,
      );
    });
  });

  group('isRidingSessionOver', () {
    bool over(DateTime now, {String date = 'd', ShuttleRunDelay? run}) =>
        isRidingSessionOver(
          sessionDate: date,
          today: 'd',
          now: now,
          alightingTime: '09:00:00',
          run: run,
          alightingStopOrder: 3,
        );

    test('하차 예정 30분 뒤에 끝난다', () {
      expect(over(_today(9, 29)), isFalse);
      expect(over(_today(9, 31)), isTrue);
    });

    test('확정 지연만큼 늦게 끝난다', () {
      const run = ShuttleRunDelay(
        scheduleId: 7,
        status: ShuttleRunDelayStatus.delayed,
        confirmed: true,
        delayMinutes: 10,
        stopDelays: [ShuttleStopDelay(stopOrder: 3, delayMinutes: 10)],
      );
      expect(over(_today(9, 35), run: run), isFalse);
      expect(over(_today(9, 41), run: run), isTrue);
    });

    test('날짜가 바뀌면 끝난다', () {
      expect(over(_today(9, 0), date: 'yesterday'), isTrue);
    });
  });

  group('ShuttleDelayService riding session', () {
    ShuttleDelayService service() => ShuttleDelayService(
      repository: ShuttleDelayRepository(
        baseUrl: 'https://example.com',
        client: MockClient((_) async => http.Response('{}', 500)),
      ),
      analytics: (_, _) {},
      deviceId: () async => 'id',
      clock: () => _today(8, 40),
    );

    test('구간이 맞으면 탑승 중으로 표시하고 끝낼 수 있다', () {
      final delay = service();
      delay.startRiding(
        routeId: 1,
        scheduleId: 7,
        stops: _stops,
        boardingIndex: 0,
        alightingIndex: 1,
        label: '08:30 아캠→천캠',
      );
      expect(delay.isRiding(7), isTrue);
      expect(delay.ridingSession.value!.alightingIndex, 1);

      // 같은 회차를 다시 시작하면 하차 위치만 넓힌다.
      delay.startRiding(
        routeId: 1,
        scheduleId: 7,
        stops: _stops,
        boardingIndex: 1,
        alightingIndex: 2,
      );
      expect(delay.ridingSession.value!.boardingIndex, 0);
      expect(delay.ridingSession.value!.alightingIndex, 2);
      expect(delay.ridingSession.value!.label, '08:30 아캠→천캠');

      delay.endRiding();
      expect(delay.isRiding(7), isFalse);
    });

    test('구간이 목록과 맞지 않으면 무시한다', () {
      final delay = service();
      delay.startRiding(
        routeId: 1,
        scheduleId: 7,
        stops: _stops,
        boardingIndex: 2,
        alightingIndex: 1,
      );
      expect(delay.ridingSession.value, isNull);
    });
  });
}
