import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_delay_widgets.dart';

// 안드로이드와 iOS에서 각각 확인한다.
final _variant = TargetPlatformVariant({
  TargetPlatform.android,
  TargetPlatform.iOS,
});

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Brightness brightness = Brightness.light,
}) {
  return tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: Scaffold(body: Center(child: child)),
    ),
  );
}

const _confirmed = ShuttleRunDelay(
  scheduleId: 1,
  status: ShuttleRunDelayStatus.delayed,
  delayMinutes: 8,
  confirmed: true,
  reporterCount: 3,
  stopDelays: [
    ShuttleStopDelay(stopOrder: 2, delayMinutes: 6),
    ShuttleStopDelay(stopOrder: 3, delayMinutes: 8),
  ],
);

TextStyle? _styleOf(WidgetTester tester, String text) =>
    tester.widget<Text>(find.text(text)).style;

void main() {
  group('ShuttleDelayBadge', () {
    final cases = <(ShuttleRunDelay, String, bool)>[
      (_confirmed, '8분 지연', true),
      (
        const ShuttleRunDelay(
          scheduleId: 1,
          status: ShuttleRunDelayStatus.delayed,
          delayMinutes: 8,
          reporterCount: 1,
        ),
        '지연 제보 1명',
        false,
      ),
      (
        const ShuttleRunDelay(
          scheduleId: 1,
          status: ShuttleRunDelayStatus.notYet,
          notYet: ShuttleNotYet(count: 2),
        ),
        '미도착 제보 2명',
        false,
      ),
      (
        const ShuttleRunDelay(
          scheduleId: 1,
          status: ShuttleRunDelayStatus.suspectedCancelled,
        ),
        '운행 안 함 의심',
        false,
      ),
      (
        const ShuttleRunDelay(
          scheduleId: 1,
          status: ShuttleRunDelayStatus.cancelled,
        ),
        '운행 안 함',
        true,
      ),
    ];

    for (final (run, label, red) in cases) {
      testWidgets('${run.status.name} → $label', (tester) async {
        await _pump(tester, ShuttleDelayBadge(run: run));
        expect(find.text(label), findsOneWidget);
        final color = _styleOf(tester, label)?.color;
        if (red) {
          expect(color, kShuttleRed);
        } else {
          expect(color, isNot(kShuttleRed));
        }
      }, variant: _variant);
    }

    test('boarding stop counts only not-yet reports at or before it', () {
      const run = ShuttleRunDelay(
        scheduleId: 1,
        status: ShuttleRunDelayStatus.notYet,
        notYet: ShuttleNotYet(
          count: 3,
          stops: [ShuttleNotYetStop(stopOrder: 3, count: 2)],
        ),
      );
      expect(shuttleDelayBadgeContent(run)?.label, '미도착 제보 3명');
      expect(shuttleDelayBadgeContent(run, boardingStopOrder: 2), isNull);
      expect(
        shuttleDelayBadgeContent(run, boardingStopOrder: 3)?.label,
        '미도착 제보 2명',
      );
      expect(
        shuttleDelayBadgeContent(run, boardingStopOrder: 5)?.label,
        '미도착 제보 2명',
      );
    });

    testWidgets('dark mode uses redAccent', (tester) async {
      await _pump(
        tester,
        const ShuttleDelayBadge(run: _confirmed),
        brightness: Brightness.dark,
      );
      expect(_styleOf(tester, '8분 지연')?.color, Colors.redAccent);
    }, variant: _variant);

    testWidgets('finished run is dimmed', (tester) async {
      await _pump(
        tester,
        const ShuttleDelayBadge(run: _confirmed, finished: true),
      );
      final opacity = tester.widget<Opacity>(
        find.byKey(const ValueKey('shuttle-delay-badge')),
      );
      expect(opacity.opacity, lessThan(1));
    }, variant: _variant);

    testWidgets('small or missing delay shows nothing', (tester) async {
      await _pump(
        tester,
        const ShuttleDelayBadge(
          run: ShuttleRunDelay(
            scheduleId: 1,
            status: ShuttleRunDelayStatus.delayed,
            delayMinutes: 2,
            confirmed: true,
          ),
        ),
      );
      expect(find.byKey(const ValueKey('shuttle-delay-badge')), findsNothing);
      await _pump(tester, const ShuttleDelayBadge(run: null));
      expect(find.byKey(const ValueKey('shuttle-delay-badge')), findsNothing);
    }, variant: _variant);
  });

  group('ShuttleDelayedTime', () {
    Widget time(
      String scheduled,
      int order,
      ShuttleRunDelay? run, {
      bool vertical = false,
    }) => ShuttleDelayedTime(
      scheduledTime: scheduled,
      stopOrder: order,
      run: run,
      vertical: vertical,
      style: const TextStyle(fontSize: 15),
    );

    testWidgets('confirmed delay strikes original and shows adjusted', (
      tester,
    ) async {
      await _pump(tester, time('08:45', 2, _confirmed));
      expect(_styleOf(tester, '08:45')?.decoration, TextDecoration.lineThrough);
      expect(find.text('08:51'), findsOneWidget);
      expect(
        tester.getSemantics(find.byType(ShuttleDelayedTime)),
        matchesSemantics(label: '원래 08:45, 예상 08:51'),
      );
    }, variant: _variant);

    testWidgets('vertical layout stacks adjusted above original', (
      tester,
    ) async {
      await _pump(tester, time('09:00', 3, _confirmed, vertical: true));
      final adjusted = tester.getTopLeft(find.text('09:08'));
      final original = tester.getTopLeft(find.text('09:00'));
      expect(adjusted.dy, lessThan(original.dy));
    }, variant: _variant);

    testWidgets('stop before first observation keeps original', (tester) async {
      await _pump(tester, time('08:30', 1, _confirmed));
      expect(
        _styleOf(tester, '08:30')?.decoration,
        isNot(TextDecoration.lineThrough),
      );
    }, variant: _variant);

    testWidgets('early or unconfirmed delay keeps original', (tester) async {
      const early = ShuttleRunDelay(
        scheduleId: 1,
        status: ShuttleRunDelayStatus.delayed,
        delayMinutes: -4,
        confirmed: true,
        stopDelays: [ShuttleStopDelay(stopOrder: 2, delayMinutes: -4)],
      );
      await _pump(tester, time('08:45', 2, early));
      expect(find.text('08:41'), findsNothing);
      expect(
        _styleOf(tester, '08:45')?.decoration,
        isNot(TextDecoration.lineThrough),
      );
    }, variant: _variant);

    testWidgets('cancelled strikes original only', (tester) async {
      const cancelled = ShuttleRunDelay(
        scheduleId: 1,
        status: ShuttleRunDelayStatus.cancelled,
      );
      await _pump(tester, time('08:45', 2, cancelled));
      expect(_styleOf(tester, '08:45')?.decoration, TextDecoration.lineThrough);
      expect(
        tester.getSemantics(find.byType(ShuttleDelayedTime)),
        matchesSemantics(label: '원래 08:45, 운행 안 함'),
      );
    }, variant: _variant);

    testWidgets('confirmed skip vs unconfirmed skip', (tester) async {
      const confirmedSkip = ShuttleRunDelay(
        scheduleId: 1,
        status: ShuttleRunDelayStatus.skipped,
        skippedStops: [
          ShuttleSkippedStop(stopOrder: 2, count: 2, confirmed: true),
        ],
      );
      await _pump(tester, time('08:45', 2, confirmedSkip));
      expect(_styleOf(tester, '08:45')?.decoration, TextDecoration.lineThrough);
      expect(find.text('안 서고 직행 · 제보 2명'), findsOneWidget);

      const unconfirmedSkip = ShuttleRunDelay(
        scheduleId: 1,
        status: ShuttleRunDelayStatus.skipped,
        skippedStops: [
          ShuttleSkippedStop(stopOrder: 2, count: 1, confirmed: false),
        ],
      );
      await _pump(tester, time('08:45', 2, unconfirmedSkip));
      expect(
        _styleOf(tester, '08:45')?.decoration,
        isNot(TextDecoration.lineThrough),
      );
      expect(find.text('직행 제보 1명'), findsOneWidget);
    }, variant: _variant);
  });

  group('ShuttleDelayCaption', () {
    final stops = [
      ScheduleStop(stationName: '천안역', arrivalTime: '08:30:00', stopOrder: 1),
      ScheduleStop(
        stationName: '천안아산역 [천캠방향]',
        arrivalTime: '08:45:00',
        stopOrder: 2,
      ),
    ];

    testWidgets('confirmed delay caption is red with footnote', (tester) async {
      final run = ShuttleRunDelay(
        scheduleId: 1,
        status: ShuttleRunDelayStatus.delayed,
        delayMinutes: 8,
        confirmed: true,
        reporterCount: 3,
        asOf: DateTime(2026, 11, 7, 8, 38),
      );
      await _pump(tester, ShuttleDelayCaption(run: run));
      const text = '8분 지연 예상 · 3명 제보 · 08:38 기준';
      expect(find.text(text), findsOneWidget);
      expect(_styleOf(tester, text)?.color, kShuttleRed);
      expect(find.text(kShuttleDelayFootnote), findsOneWidget);
    }, variant: _variant);

    testWidgets('not yet, suspected and cancelled captions', (tester) async {
      await _pump(
        tester,
        ShuttleDelayCaption(
          stops: stops,
          run: ShuttleRunDelay(
            scheduleId: 1,
            status: ShuttleRunDelayStatus.notYet,
            notYet: ShuttleNotYet(
              count: 2,
              asOf: DateTime(2026, 11, 7, 8, 38),
              stops: [
                ShuttleNotYetStop(
                  stopOrder: 1,
                  count: 2,
                  asOf: DateTime(2026, 11, 7, 8, 38),
                ),
              ],
            ),
          ),
        ),
      );
      expect(find.text('천안역에서 아직 출발 안 했다는 제보 2명 · 08:38 기준'), findsOneWidget);

      await _pump(
        tester,
        ShuttleDelayCaption(
          stops: stops,
          run: const ShuttleRunDelay(
            scheduleId: 1,
            status: ShuttleRunDelayStatus.notYet,
            notYet: ShuttleNotYet(
              count: 2,
              stops: [
                ShuttleNotYetStop(stopOrder: 2, count: 2, skipPossible: true),
              ],
            ),
            skipPossible: true,
          ),
        ),
      );
      expect(
        find.text('천안아산역에서 아직 안 왔다는 제보 2명 · 만차로 직행했을 수 있어요'),
        findsOneWidget,
      );

      await _pump(
        tester,
        const ShuttleDelayCaption(
          run: ShuttleRunDelay(
            scheduleId: 1,
            status: ShuttleRunDelayStatus.suspectedCancelled,
            cancelReporterCount: 2,
          ),
        ),
      );
      const suspected = '운행하지 않은 것 같아요 · 제보 2명';
      expect(find.text(suspected), findsOneWidget);
      expect(_styleOf(tester, suspected)?.color, isNot(kShuttleRed));

      await _pump(
        tester,
        const ShuttleDelayCaption(
          run: ShuttleRunDelay(
            scheduleId: 1,
            status: ShuttleRunDelayStatus.cancelled,
          ),
        ),
      );
      expect(_styleOf(tester, '운행하지 않아요')?.color, kShuttleRed);
    }, variant: _variant);

    testWidgets('not yet caption follows the boarding stop', (tester) async {
      final run = ShuttleRunDelay(
        scheduleId: 1,
        status: ShuttleRunDelayStatus.notYet,
        notYet: ShuttleNotYet(
          count: 3,
          stops: [
            ShuttleNotYetStop(
              stopOrder: 1,
              count: 1,
              asOf: DateTime(2026, 11, 7, 8, 32),
            ),
            ShuttleNotYetStop(
              stopOrder: 2,
              count: 2,
              asOf: DateTime(2026, 11, 7, 8, 47),
            ),
          ],
        ),
      );
      const atFirst = '천안역에서 아직 출발 안 했다는 제보 1명 · 08:32 기준';
      const atSecond = '천안아산역에서 아직 안 왔다는 제보 2명 · 08:47 기준';

      // 회차 전체를 보면 정류장마다 보여 준다.
      await _pump(tester, ShuttleDelayCaption(run: run, stops: stops));
      expect(find.text(atFirst), findsOneWidget);
      expect(find.text(atSecond), findsOneWidget);

      // 천안역에서 타면 뒤 정류장 제보는 내 정류장 얘기가 아니다.
      await _pump(
        tester,
        ShuttleDelayCaption(run: run, stops: stops, boardingStopOrder: 1),
      );
      expect(find.text(atFirst), findsOneWidget);
      expect(find.text(atSecond), findsNothing);

      // 천안아산역에서 타면 가장 가까운 제보 하나만 보여 준다.
      await _pump(
        tester,
        ShuttleDelayCaption(run: run, stops: stops, boardingStopOrder: 2),
      );
      expect(find.text(atFirst), findsNothing);
      expect(find.text(atSecond), findsOneWidget);
    }, variant: _variant);

    testWidgets('skip caption names the station', (tester) async {
      await _pump(
        tester,
        ShuttleDelayCaption(
          stops: stops,
          run: const ShuttleRunDelay(
            scheduleId: 1,
            status: ShuttleRunDelayStatus.skipped,
            skippedStops: [
              ShuttleSkippedStop(stopOrder: 2, count: 2, confirmed: true),
            ],
          ),
        ),
      );
      const text = '만차로 천안아산역에 안 서고 직행해요';
      expect(find.text(text), findsOneWidget);
      expect(_styleOf(tester, text)?.color, kShuttleRed);
    }, variant: _variant);

    testWidgets('no run shows nothing', (tester) async {
      await _pump(tester, const ShuttleDelayCaption(run: null));
      expect(find.text(kShuttleDelayFootnote), findsNothing);
    }, variant: _variant);
  });
}
