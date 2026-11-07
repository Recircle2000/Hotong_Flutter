import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_delay_repository.dart';
import 'package:hsro/features/shuttle/services/shuttle_delay_service.dart';
import 'package:hsro/features/shuttle/utils/shuttle_delay_logic.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_delay_report_sheet.dart';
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
}) => MyShuttleDelayReport(
  routeId: 1,
  stationId: stationId,
  stopOrder: stopOrder,
  scheduleId: scheduleId,
  type: type,
  mode: ShuttleDelayReportMode.riding,
  reportedAt: at,
);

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

  group('defaultReportStopIndex', () {
    test('waiting picks stop closest to now', () {
      expect(
        defaultReportStopIndex(
          stops: _stops,
          mode: ShuttleDelayReportMode.waiting,
          now: _today(8, 43),
        ),
        1,
      );
      expect(
        defaultReportStopIndex(
          stops: _stops,
          mode: ShuttleDelayReportMode.waiting,
          now: _today(7, 0),
        ),
        0,
      );
    });

    test('riding picks stop after my last report on this run', () {
      final reports = [
        _mine(stopOrder: 1, at: _today(8, 31)),
        _mine(stopOrder: 2, at: _today(8, 46)),
        // 다른 회차 제보는 무시
        _mine(stopOrder: 3, at: _today(8, 50), scheduleId: 99),
      ];
      expect(
        defaultReportStopIndex(
          stops: _stops,
          mode: ShuttleDelayReportMode.riding,
          now: _today(8, 47),
          myReports: reports,
          scheduleId: 7,
          routeId: 1,
        ),
        2,
      );
    });

    test('riding without reports falls back to closest stop', () {
      expect(
        defaultReportStopIndex(
          stops: _stops,
          mode: ShuttleDelayReportMode.riding,
          now: _today(8, 59),
        ),
        2,
      );
    });
  });

  group('report window and server offset', () {
    test('opens 5 minutes before first stop until 60 after last', () {
      expect(isReportWindowOpen(_stops, _today(8, 24)), isFalse);
      expect(isReportWindowOpen(_stops, _today(8, 25)), isTrue);
      expect(isReportWindowOpen(_stops, _today(10, 0)), isTrue);
      expect(isReportWindowOpen(_stops, _today(10, 1)), isFalse);
      expect(isReportWindowOpen(const [], _today(8, 30)), isFalse);
    });

    test('confirmed delay extends the window', () {
      const run = ShuttleRunDelay(
        scheduleId: 7,
        status: ShuttleRunDelayStatus.delayed,
        delayMinutes: 10,
        confirmed: true,
      );
      expect(isReportWindowOpen(_stops, _today(10, 5), run: run), isTrue);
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
      final service = ShuttleDelayService(
        repository: ShuttleDelayRepository(
          baseUrl: 'https://example.com',
          client: MockClient((request) async {
            if (request.method == 'POST') {
              return http.Response(
                jsonEncode({'matched_schedule_id': 7, 'ambiguous': false}),
                200,
              );
            }
            return http.Response(
              jsonEncode({'date': 'x', 'enabled': true, 'items': []}),
              200,
            );
          }),
        ),
        analytics: (name, params) => events.add((name, params)),
        deviceId: () async => 'id',
      );

      final result = await service.submit(
        routeId: 1,
        stationId: 20,
        stopOrder: 2,
        type: ShuttleDelayReportType.arrived,
        mode: ShuttleDelayReportMode.waiting,
        hintScheduleId: 7,
      );

      expect(result.matchedScheduleId, 7);
      expect(events.single.$1, 'shuttle_delay_submit');
      expect(events.single.$2, {
        'type': 'ARRIVED',
        'mode': 'WAITING',
        'result_code': 'OK',
      });
      expect(service.myReports.single.stopOrder, 2);
    });
  });

  group('notYetButtonState', () {
    test('disabled before schedule time', () {
      expect(
        notYetButtonState(scheduledTime: '08:45:00', now: _today(8, 44)),
        NotYetButtonState.beforeSchedule,
      );
      expect(
        notYetButtonState(scheduledTime: '08:45:00', now: _today(8, 45)),
        NotYetButtonState.enabled,
      );
    });

    test('locked for 20 minutes after my report', () {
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

      expect(
        notYetButtonState(
          scheduledTime: '08:45:00',
          now: _today(9, 9),
          recentReport: recent(_today(9, 9)),
        ),
        NotYetButtonState.alreadyReported,
      );
      expect(recent(_today(9, 10)), isNull);
      // 다른 종류 제보는 막지 않는다.
      expect(
        recentRepeatReport(
          myReports: reports,
          routeId: 1,
          stationId: 20,
          type: ShuttleDelayReportType.passedBy,
          now: _today(8, 55),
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

  group('shuttleDelayResultMessage', () {
    String? label(int id) => {7: '08:30', 8: '08:45'}[id];

    test('matched opened run', () {
      expect(
        shuttleDelayResultMessage(
          matchedScheduleId: 7,
          ambiguous: false,
          openedScheduleId: 7,
          scheduleLabel: label,
        ),
        '08:30 회차로 반영했어요',
      );
    });

    test('matched other run', () {
      expect(
        shuttleDelayResultMessage(
          matchedScheduleId: 8,
          ambiguous: false,
          openedScheduleId: 7,
          scheduleLabel: label,
        ),
        '열어 둔 회차가 아니라 08:45 회차로 반영했어요',
      );
    });

    test('ambiguous', () {
      expect(
        shuttleDelayResultMessage(
          matchedScheduleId: null,
          ambiguous: true,
          openedScheduleId: 7,
        ),
        contains('회차를 특정하지 못했어요'),
      );
    });
  });
}
