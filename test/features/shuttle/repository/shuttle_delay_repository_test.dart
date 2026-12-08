import 'dart:convert';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_delay_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  setUp(() {
    dotenv.testLoad(fileInput: 'BASE_URL=https://example.com');
  });

  group('ShuttleDelayRepository.submitReport', () {
    test('posts body with device id header and no location', () async {
      late http.Request captured;
      final repository = ShuttleDelayRepository(
        client: MockClient((request) async {
          captured = request;
          return _json({
            'client_report_id': 'abc',
            'report_ids': [7, 8],
            'route_ids': [3, 4],
            'server_time': '2026-11-07T08:40:00',
          });
        }),
      );

      final result = await repository.submitReport(
        deviceId: '11111111-2222-4333-8444-555555555555',
        routeIds: [3, 4],
        stationId: 15,
        type: ShuttleDelayReportType.notYet,
        mode: ShuttleDelayReportMode.waiting,
        clientReportId: 'abc',
        waitedMinutes: 10,
        elapsed: const Duration(seconds: 7, milliseconds: 600),
      );

      expect(captured.method, 'POST');
      expect(
        captured.url.toString(),
        'https://example.com/shuttle/delay-reports',
      );
      expect(
        captured.headers['X-Device-Id'],
        '11111111-2222-4333-8444-555555555555',
      );
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body, {
        'route_ids': [3, 4],
        'station_id': 15,
        'report_type': 'NOT_YET',
        'mode': 'WAITING',
        'waited_minutes': 10,
        'elapsed_seconds': 7,
        'client_report_id': 'abc',
      });
      // 위치 관련 값은 절대 보내지 않는다.
      for (final key in body.keys) {
        expect(
          key,
          isNot(
            anyOf(
              contains('lat'),
              contains('lng'),
              contains('lon'),
              contains('distance'),
              contains('accuracy'),
            ),
          ),
        );
      }
      expect(result.clientReportId, 'abc');
      expect(result.reportIds, [7, 8]);
      expect(result.routeIds, [3, 4]);
      expect(result.serverTime, DateTime(2026, 11, 7, 8, 40));
    });

    test('sends full only when set and caps elapsed at 10 minutes', () async {
      late Map<String, dynamic> body;
      final repository = ShuttleDelayRepository(
        client: MockClient((request) async {
          body = jsonDecode(request.body) as Map<String, dynamic>;
          return _json({'client_report_id': 'x'});
        }),
      );
      await repository.submitReport(
        deviceId: 'id',
        routeIds: [1],
        stationId: 1,
        type: ShuttleDelayReportType.arrived,
        mode: ShuttleDelayReportMode.waiting,
        clientReportId: 'x',
        full: true,
        elapsed: const Duration(minutes: 30),
      );
      expect(body['full'], isTrue);
      expect(body.containsKey('waited_minutes'), isFalse);
      expect(body['elapsed_seconds'], 600);
    });

    test('withdraw sends DELETE with device id', () async {
      late http.Request captured;
      final repository = ShuttleDelayRepository(
        client: MockClient((request) async {
          captured = request;
          return http.Response('', 204);
        }),
      );
      await repository.withdrawReport(deviceId: 'dev', clientReportId: 'abc');
      expect(captured.method, 'DELETE');
      expect(
        captured.url.toString(),
        'https://example.com/shuttle/delay-reports/abc',
      );
      expect(captured.headers['X-Device-Id'], 'dev');

      final expired = ShuttleDelayRepository(
        client: MockClient(
          (_) async => _json({
            'detail': {'code': 'UNDO_EXPIRED', 'message': '2분이 지났어요.'},
          }, 409),
        ),
      );
      await expectLater(
        expired.withdrawReport(deviceId: 'dev', clientReportId: 'abc'),
        throwsA(
          isA<ShuttleDelayReportException>().having(
            (e) => e.code,
            'code',
            'UNDO_EXPIRED',
          ),
        ),
      );
    });

    test('maps detail code and message to exception', () async {
      final repository = ShuttleDelayRepository(
        client: MockClient(
          (_) async => _json({
            'detail': {'code': 'ALREADY_REPORTED', 'message': '이미 제보했어요.'},
          }, 409),
        ),
      );

      await expectLater(
        repository.submitReport(
          deviceId: 'id',
          routeIds: const [1],
          stationId: 1,
          clientReportId: 'c',
          type: ShuttleDelayReportType.notYet,
          mode: ShuttleDelayReportMode.waiting,
        ),
        throwsA(
          isA<ShuttleDelayReportException>()
              .having((e) => e.statusCode, 'status', 409)
              .having((e) => e.code, 'code', 'ALREADY_REPORTED')
              .having((e) => e.message, 'message', '이미 제보했어요.'),
        ),
      );
    });

    test('maps top-level code and falls back to default message', () async {
      final topLevel = ShuttleDelayRepository(
        client: MockClient(
          (_) async =>
              _json({'code': 'NO_RUN_NEARBY', 'message': '근처 회차가 없어요.'}, 400),
        ),
      );
      await expectLater(
        topLevel.submitReport(
          deviceId: 'id',
          routeIds: const [1],
          stationId: 1,
          clientReportId: 'c',
          type: ShuttleDelayReportType.arrived,
          mode: ShuttleDelayReportMode.riding,
        ),
        throwsA(
          isA<ShuttleDelayReportException>().having(
            (e) => e.code,
            'code',
            'NO_RUN_NEARBY',
          ),
        ),
      );

      final plain = ShuttleDelayRepository(
        client: MockClient((_) async => http.Response('busy', 429)),
      );
      await expectLater(
        plain.submitReport(
          deviceId: 'id',
          routeIds: const [1],
          stationId: 1,
          clientReportId: 'c',
          type: ShuttleDelayReportType.arrived,
          mode: ShuttleDelayReportMode.riding,
        ),
        throwsA(
          isA<ShuttleDelayReportException>()
              .having((e) => e.code, 'code', 'HTTP_429')
              .having((e) => e.message, 'message', contains('잠시 후')),
        ),
      );
    });

    test('network failure becomes NETWORK exception', () async {
      final repository = ShuttleDelayRepository(
        client: MockClient((_) async => throw http.ClientException('down')),
      );
      await expectLater(
        repository.submitReport(
          deviceId: 'id',
          routeIds: const [1],
          stationId: 1,
          clientReportId: 'c',
          type: ShuttleDelayReportType.arrived,
          mode: ShuttleDelayReportMode.waiting,
        ),
        throwsA(
          isA<ShuttleDelayReportException>().having(
            (e) => e.code,
            'code',
            'NETWORK',
          ),
        ),
      );
    });
  });

  group('ShuttleDelayRepository.fetchDelays', () {
    test('requests date and parses statuses and stop live', () async {
      late Uri requested;
      final repository = ShuttleDelayRepository(
        client: MockClient((request) async {
          requested = request.url;
          return _json({
            'date': '2026-11-07',
            'enabled': true,
            'server_time': '2026-11-07T08:40:00+09:00',
            'items': [
              {
                'schedule_id': 1,
                'route_id': 3,
                'status': 'delayed',
                'delay_minutes': 9,
                'as_of': '2026-11-07T08:38:00',
                'confirmed': true,
                'reporter_count': 3,
                'stop_delays': [
                  {'stop_order': 2, 'delay_minutes': 7},
                  {'stop_order': 3, 'delay_minutes': 9},
                ],
                'cancel_reporter_count': 0,
              },
              {
                'schedule_id': 3,
                'status': 'suspected_cancelled',
                'cancel_reporter_count': 2,
              },
              {'schedule_id': 4, 'status': 'cancelled'},
              // 예전 서버가 보내던 상태는 버린다.
              {'schedule_id': 5, 'status': 'not_yet'},
              {'schedule_id': 6, 'status': 'brand_new_status'},
            ],
            'skip_prone_stops': [
              {
                'route_id': 2,
                'station_id': 6,
                'start': '07:30',
                'end': '09:30',
              },
              {'route_id': 2},
            ],
            'stops': [
              {
                'route_id': 3,
                'station_id': 15,
                'last_bus': {
                  'at': '2026-11-07T08:31:00',
                  'reporters': 2,
                  'rider': false,
                  'full': true,
                },
                'not_yet': {
                  'since': '2026-11-07T08:32:00',
                  'count': 1,
                  'as_of': '2026-11-07T08:39:00',
                },
                'approaching': {
                  'from_station_id': 14,
                  'seen_at': '2026-11-07T08:36:00',
                  'eta': '2026-11-07T08:44:00',
                  'reporters': 1,
                  'rider': true,
                },
                'passed_estimate': {
                  'at': '2026-11-07T08:33:00',
                  'from_station_id': 16,
                  'seen_at': '2026-11-07T08:41:00',
                  'reporters': 1,
                  'rider': true,
                },
                'upstream_not_yet': {
                  'station_id': 13,
                  'since': '2026-11-07T08:30:00',
                  'count': 2,
                  'as_of': '2026-11-07T08:38:00',
                  'travel_minutes': 10,
                },
                'skipped': null,
                'skip_possible': true,
              },
              // 비어 있거나 형식이 틀리면 버린다.
              {'route_id': 3, 'station_id': 16},
              {'route_id': 3},
            ],
          });
        }),
      );

      final response = await repository.fetchDelays('2026-11-07');

      expect(requested.path, '/shuttle/delays');
      expect(requested.queryParameters, {'date': '2026-11-07'});
      expect(response.enabled, isTrue);
      expect(response.serverTime!.isUtc, isFalse);
      expect(response.serverTime!.toUtc(), DateTime.utc(2026, 11, 6, 23, 40));
      expect(response.items.map((e) => e.scheduleId), [1, 3, 4]);

      final delayed = response.items[0];
      expect(delayed.status, ShuttleRunDelayStatus.delayed);
      expect(delayed.delayAtStop(3), 9);
      expect(delayed.delayAtStop(1), isNull);
      expect(delayed.asOf, DateTime(2026, 11, 7, 8, 38));
      expect(
        response.items[1].status,
        ShuttleRunDelayStatus.suspectedCancelled,
      );
      expect(response.items[1].cancelReporterCount, 2);
      expect(response.items[2].status, ShuttleRunDelayStatus.cancelled);

      final live = response.stops.single;
      expect(live.key, '3:15');
      expect(live.lastBus!.at, DateTime(2026, 11, 7, 8, 31));
      expect(live.lastBus!.trusted, isTrue);
      expect(live.lastBus!.full, isTrue);
      expect(live.notYet!.since, DateTime(2026, 11, 7, 8, 32));
      expect(live.notYet!.trusted, isFalse);
      expect(live.approaching!.fromStationId, 14);
      expect(live.approaching!.eta, DateTime(2026, 11, 7, 8, 44));
      expect(live.approaching!.trusted, isTrue);
      expect(live.passedEstimate!.at, DateTime(2026, 11, 7, 8, 33));
      expect(live.passedEstimate!.fromStationId, 16);
      expect(live.passedEstimate!.rider, isTrue);
      expect(live.upstreamNotYet!.stationId, 13);
      expect(live.upstreamNotYet!.since, DateTime(2026, 11, 7, 8, 30));
      expect(live.upstreamNotYet!.trusted, isTrue);
      expect(live.upstreamNotYet!.travelMinutes, 10);
      expect(live.skipped, isNull);
      expect(live.skipPossible, isTrue);

      // 형식이 틀린 직행 가능 정류장은 버린다.
      final skipProne = response.skipProneStops.single;
      expect(skipProne.routeId, 2);
      expect(skipProne.stationId, 6);
      expect(skipProne.startMinutes, 7 * 60 + 30);
      expect(skipProne.endMinutes, 9 * 60 + 30);
    });

    test('non-200 throws', () async {
      final repository = ShuttleDelayRepository(
        client: MockClient((_) async => http.Response('', 500)),
      );
      expect(
        repository.fetchDelays('2026-11-07'),
        throwsA(isA<ShuttleDelayReportException>()),
      );
    });
  });
}
