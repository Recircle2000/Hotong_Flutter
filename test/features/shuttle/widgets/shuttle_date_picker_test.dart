import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_date_picker.dart';

void main() {
  final today = DateUtils.dateOnly(DateTime.now());

  test('날짜를 고르지 않았거나 읽을 수 없으면 오늘로 본다', () {
    expect(parseShuttleDateOrToday(''), today);
    expect(parseShuttleDateOrToday('날짜 아님'), today);
    expect(parseShuttleDateOrToday('2026-02-28'), DateTime(2026, 2, 28));
  });

  test('화면에 요일까지 보여주고, 읽을 수 없는 글자는 그대로 둔다', () {
    expect(formatShuttleDateLabel('2026-12-28'), '2026년 12월 28일 (월)');
    expect(formatShuttleDateLabel('2026-12-27'), '2026년 12월 27일 (일)');
    expect(formatShuttleDateLabel('날짜 아님'), '날짜 아님');
  });

  test('앞뒤로 1년까지만 옮길 수 있다', () {
    String shifted(int days) =>
        formatShuttleDate(today.add(Duration(days: days)));
    expect(shiftShuttleDate('', 1), shifted(1));
    expect(shiftShuttleDate(formatShuttleDate(today), -1), shifted(-1));
    final first = formatShuttleDate(minimumShuttleDate);
    final last = formatShuttleDate(maximumShuttleDate);
    expect(shiftShuttleDate(first, -1), isNull);
    expect(shiftShuttleDate(first, 1), isNotNull);
    expect(shiftShuttleDate(last, 1), isNull);
    expect(shiftShuttleDate(last, -1), isNotNull);
  });

  testWidgets('범위를 벗어난 날짜에서도 날짜 선택 창이 열린다', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final picked = showShuttleDatePicker(context, '2001-01-01');
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(await picked, minimumShuttleDate);
  });
}
