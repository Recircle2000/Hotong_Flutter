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
            'matched_schedule_id': 42,
            'ambiguous': false,
            'item': {
              'schedule_id': 42,
              'route_id': 3,
              'status': 'delayed',
              'delay_minutes': 8,
              'confirmed': true,
              'reporter_count': 2,
            },
            'server_time': '2026-11-07T08:40:00',
          });
        }),
      );

      final result = await repository.submitReport(
        deviceId: '11111111-2222-4333-8444-555555555555',
        routeId: 3,
        stationId: 15,
        stopOrderHint: 2,
        hintScheduleId: 41,
        type: ShuttleDelayReportType.arrived,
        mode: ShuttleDelayReportMode.waiting,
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
        'route_id': 3,
        'station_id': 15,
        'stop_order_hint': 2,
        'hint_schedule_id': 41,
        'report_type': 'ARRIVED',
        'mode': 'WAITING',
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
      expect(result.matchedScheduleId, 42);
      expect(result.ambiguous, isFalse);
      expect(result.item?.delayMinutes, 8);
      expect(result.serverTime, DateTime(2026, 11, 7, 8, 40));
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
          routeId: 1,
          stationId: 1,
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
          routeId: 1,
          stationId: 1,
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
          routeId: 1,
          stationId: 1,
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
          routeId: 1,
          stationId: 1,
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
    test('requests date and parses every status and negative delay', () async {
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
                'not_yet': null,
                'cancel_reporter_count': 0,
                'skipped_stops': [],
                'skip_possible': false,
              },
              {
                'schedule_id': 2,
                'status': 'not_yet',
                'delay_minutes': -2,
                'not_yet': {
                  'count': 2,
                  'as_of': '2026-11-07T08:39:00',
                  // 순서가 뒤섞여 와도 정류장 순서로 정리한다.
                  'stops': [
                    {
                      'stop_order': 4,
                      'count': 1,
                      'as_of': '2026-11-07T08:39:00',
                      'skip_possible': true,
                    },
                    {
                      'stop_order': 2,
                      'count': 1,
                      'as_of': '2026-11-07T08:31:00',
                    },
                  ],
                },
                'skip_possible': true,
              },
              {
                'schedule_id': 3,
                'status': 'suspected_cancelled',
                'cancel_reporter_count': 2,
              },
              {'schedule_id': 4, 'status': 'cancelled'},
              {
                'schedule_id': 5,
                'status': 'skipped',
                'skipped_stops': [
                  {'stop_order': 3, 'count': 1, 'confirmed': false},
                ],
              },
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
          });
        }),
      );

      final response = await repository.fetchDelays('2026-11-07');

      expect(requested.path, '/shuttle/delays');
      expect(requested.queryParameters, {'date': '2026-11-07'});
      expect(response.enabled, isTrue);
      expect(response.serverTime!.isUtc, isFalse);
      expect(response.serverTime!.toUtc(), DateTime.utc(2026, 11, 6, 23, 40));
      // 모르는 상태는 버린다.
      expect(response.items.map((e) => e.scheduleId), [1, 2, 3, 4, 5]);

      final delayed = response.items[0];
      expect(delayed.status, ShuttleRunDelayStatus.delayed);
      expect(delayed.delayAtStop(3), 9);
      expect(delayed.delayAtStop(1), isNull);
      expect(delayed.asOf, DateTime(2026, 11, 7, 8, 38));

      final notYet = response.items[1];
      expect(notYet.status, ShuttleRunDelayStatus.notYet);
      expect(notYet.delayMinutes, -2);
      expect(notYet.notYet?.count, 2);
      expect(notYet.skipPossible, isTrue);
      final stops = notYet.notYet!.stops;
      expect(stops.map((e) => e.stopOrder), [2, 4]);
      expect(stops.last.skipPossible, isTrue);
      expect(stops.first.skipPossible, isFalse);
      expect(stops.first.asOf, DateTime(2026, 11, 7, 8, 31));
      // 그 정류장이나 앞 정류장 제보 중 가장 가까운 것
      expect(notYet.notYet!.forStop(1), isNull);
      expect(notYet.notYet!.forStop(3)?.stopOrder, 2);
      expect(notYet.notYet!.forStop(4)?.stopOrder, 4);
      expect(notYet.notYet!.forStop(6)?.stopOrder, 4);

      expect(
        response.items[2].status,
        ShuttleRunDelayStatus.suspectedCancelled,
      );
      expect(response.items[2].cancelReporterCount, 2);
      expect(response.items[3].status, ShuttleRunDelayStatus.cancelled);
      expect(response.items[4].skippedAt(3)?.confirmed, isFalse);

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
