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
  group('selectableReportStopIndexes', () {
    test('범위가 없으면 모든 정류장을 고를 수 있다', () {
      for (final mode in ShuttleDelayReportMode.values) {
        expect(selectableReportStopIndexes(stopCount: 4, mode: mode), [
          0,
          1,
          2,
          3,
        ]);
      }
    });

    test('여정 화면에서 대기는 승차 정류장만 고른다', () {
      expect(
        selectableReportStopIndexes(
          stopCount: 7,
          mode: ShuttleDelayReportMode.waiting,
          range: (boarding: 2, alighting: 5),
        ),
        [2],
      );
    });

    test('여정 화면에서 탑승은 승차~하차 구간만 고른다', () {
      expect(
        selectableReportStopIndexes(
          stopCount: 7,
          mode: ShuttleDelayReportMode.riding,
          range: (boarding: 2, alighting: 5),
        ),
        [2, 3, 4, 5],
      );
    });

    test('범위가 목록과 맞지 않으면 전체로 되돌린다', () {
      for (final range in [
        (boarding: -1, alighting: 3),
        (boarding: 3, alighting: 2),
        (boarding: 1, alighting: 9),
      ]) {
        expect(
          selectableReportStopIndexes(
            stopCount: 4,
            mode: ShuttleDelayReportMode.riding,
            range: range,
          ),
          [0, 1, 2, 3],
        );
      }
    });

    test('기본 위치가 범위 밖이면 가장 가까운 정류장으로 옮긴다', () {
      expect(clampToSelectableIndex(0, [2, 3, 4]), 2);
      expect(clampToSelectableIndex(6, [2, 3, 4]), 4);
      expect(clampToSelectableIndex(3, [2, 3, 4]), 3);
      expect(clampToSelectableIndex(1, const []), 1);
    });
  });
  group('boardingReportPhase', () {
    BoardingReportPhase phase(
      DateTime now, {
      ShuttleRunDelay? run,
      List<MyShuttleDelayReport> mine = const [],
    }) => boardingReportPhase(
      boardingTime: _today(8, 30),
      now: now,
      routeId: 1,
      scheduleId: 7,
      boardingStopOrder: 2,
      run: run,
      myReports: mine,
    );

    test('승차 5분 전부터 예정 시각까지는 도착 제보만 받는다', () {
      expect(phase(_today(8, 20)), BoardingReportPhase.none);
      expect(phase(_today(8, 26)), BoardingReportPhase.beforeDeparture);
    });

    test('예정 시각이 지나도 15분 동안은 도착 확인 전으로 본다', () {
      expect(phase(_today(8, 35)), BoardingReportPhase.awaiting);
      expect(phase(_today(8, 44)), BoardingReportPhase.awaiting);
      expect(phase(_today(8, 46)), BoardingReportPhase.none);
    });

    test('내 정류장이나 앞 정류장에 아직 안 왔다는 제보가 있으면 30분까지 기다린다', () {
      for (final stopOrder in [1, 2]) {
        final run = ShuttleRunDelay(
          scheduleId: 7,
          status: ShuttleRunDelayStatus.notYet,
          notYet: ShuttleNotYet(
            count: 2,
            stops: [ShuttleNotYetStop(stopOrder: stopOrder, count: 2)],
          ),
        );
        expect(phase(_today(8, 50), run: run), BoardingReportPhase.awaiting);
        expect(phase(_today(9, 1), run: run), BoardingReportPhase.none);
      }
    });

    test('뒤 정류장의 아직 안 왔다는 제보는 기다리는 시간을 늘리지 않는다', () {
      const run = ShuttleRunDelay(
        scheduleId: 7,
        status: ShuttleRunDelayStatus.notYet,
        notYet: ShuttleNotYet(
          count: 2,
          stops: [ShuttleNotYetStop(stopOrder: 3, count: 2)],
        ),
      );
      expect(phase(_today(8, 44), run: run), BoardingReportPhase.awaiting);
      expect(phase(_today(8, 50), run: run), BoardingReportPhase.none);
    });

    test('관리자 결행 회차는 바로 제보를 보여 주지 않는다', () {
      const run = ShuttleRunDelay(
        scheduleId: 7,
        status: ShuttleRunDelayStatus.cancelled,
      );
      expect(phase(_today(8, 35), run: run), BoardingReportPhase.none);
    });

    test('내가 승차 정류장이나 그 뒤 도착을 알렸으면 끝난다', () {
      expect(
        phase(_today(8, 35), mine: [_mine(stopOrder: 2, at: _today(8, 33))]),
        BoardingReportPhase.none,
      );
      expect(
        phase(_today(8, 35), mine: [_mine(stopOrder: 3, at: _today(8, 34))]),
        BoardingReportPhase.none,
      );
      // 앞 정류장 제보는 내 정류장 도착이 아니다.
      expect(
        phase(_today(8, 35), mine: [_mine(stopOrder: 1, at: _today(8, 31))]),
        BoardingReportPhase.awaiting,
      );
    });
  });

  group('shouldAskBoarded', () {
    MyShuttleDelayReport waitingArrival(int stopOrder, DateTime at) =>
        MyShuttleDelayReport(
          routeId: 1,
          stationId: 20,
          stopOrder: stopOrder,
          scheduleId: 7,
          type: ShuttleDelayReportType.arrived,
          mode: ShuttleDelayReportMode.waiting,
          reportedAt: at,
        );

    bool ask(DateTime now, List<MyShuttleDelayReport> mine) => shouldAskBoarded(
      now: now,
      routeId: 1,
      scheduleId: 7,
      boardingStopOrder: 2,
      myReports: mine,
    );

    test('승차 정류장 도착을 알린 뒤 20분 동안 묻는다', () {
      final mine = [waitingArrival(2, _today(8, 32))];
      expect(ask(_today(8, 34), mine), isTrue);
      expect(ask(_today(8, 53), mine), isFalse);
    });

    test('다른 정류장이나 탑승 모드 제보로는 묻지 않는다', () {
      expect(ask(_today(8, 34), [waitingArrival(3, _today(8, 32))]), isFalse);
      expect(
        ask(_today(8, 34), [_mine(stopOrder: 2, at: _today(8, 32))]),
        isFalse,
      );
    });
  });

  group('inferReportMode', () {
    ShuttleDelayReportMode infer(
      List<MyShuttleDelayReport> mine, {
      int? boardingStopOrder,
      bool riding = false,
      int scheduleId = 7,
    }) => inferReportMode(
      now: _today(9, 0),
      routeId: 1,
      scheduleId: scheduleId,
      myReports: mine,
      boardingStopOrder: boardingStopOrder,
      ridingThisRun: riding,
    );

    test('흔적이 없으면 기다려요', () {
      expect(infer(const []), ShuttleDelayReportMode.waiting);
    });

    test('탑승 중 표시나 최근 탑승 제보가 있으면 타고 있어요', () {
      expect(infer(const [], riding: true), ShuttleDelayReportMode.riding);
      expect(
        infer([_mine(stopOrder: 2, at: _today(8, 40))]),
        ShuttleDelayReportMode.riding,
      );
    });

    test('여정의 승차 정류장 도착을 알렸으면 타고 있어요', () {
      final mine = [
        MyShuttleDelayReport(
          routeId: 1,
          stationId: 20,
          stopOrder: 2,
          scheduleId: 7,
          type: ShuttleDelayReportType.arrived,
          mode: ShuttleDelayReportMode.waiting,
          reportedAt: _today(8, 40),
        ),
      ];
      expect(infer(mine, boardingStopOrder: 2), ShuttleDelayReportMode.riding);
      // 여정이 아니면(승차 정류장을 모르면) 구경만 했을 수도 있다.
      expect(infer(mine), ShuttleDelayReportMode.waiting);
    });

    test('오래된 제보나 다른 회차 제보는 보지 않는다', () {
      expect(
        infer([_mine(stopOrder: 2, at: _today(7, 0))]),
        ShuttleDelayReportMode.waiting,
      );
      expect(
        infer([_mine(stopOrder: 2, at: _today(8, 40))], scheduleId: 8),
        ShuttleDelayReportMode.waiting,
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

    int? next(List<MyShuttleDelayReport> mine, {DateTime? since}) =>
        ridingNextStopIndex(
          stops: stops,
          boardingIndex: 1,
          alightingIndex: 3,
          routeId: 1,
          scheduleId: 7,
          myReports: mine,
          since: since,
        );

    test('아직 지난 정류장이 없으면 승차 다음 정류장', () {
      expect(next(const []), 2);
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
