import 'package:flutter/material.dart';
import 'package:hsro/shared/widgets/ios_platform_fields.dart';
import 'package:intl/intl.dart';

// 셔틀 화면들이 함께 쓰는 운행 날짜 계산과 선택기.
// 화면과 서버는 날짜를 'yyyy-MM-dd' 글자로 주고받고, 아직 고르지 않았으면 빈 글자다.

final _apiFormat = DateFormat('yyyy-MM-dd');

/// 고를 수 있는 가장 이른 날짜. 오늘부터 1년 전이다.
DateTime get minimumShuttleDate =>
    DateUtils.dateOnly(DateTime.now().subtract(const Duration(days: 365)));

/// 고를 수 있는 가장 늦은 날짜. 오늘부터 1년 뒤다.
DateTime get maximumShuttleDate =>
    DateUtils.dateOnly(DateTime.now().add(const Duration(days: 365)));

String formatShuttleDate(DateTime date) => _apiFormat.format(date);

/// 비었거나 날짜로 읽을 수 없으면 오늘을 돌려준다.
DateTime parseShuttleDateOrToday(String value) =>
    _tryParse(value) ?? DateUtils.dateOnly(DateTime.now());

/// '2026년 12월 28일 (월)'. 날짜로 읽을 수 없으면 받은 글자를 그대로 돌려준다.
String formatShuttleDateLabel(String value) {
  final date = _tryParse(value);
  if (date == null) return value;
  return '${DateFormat('yyyy년 MM월 dd일').format(date)} (${shuttleWeekday(date)})';
}

String shuttleWeekday(DateTime date) =>
    const ['월', '화', '수', '목', '금', '토', '일'][date.weekday - 1];

/// [value]에서 [days]일 옮긴 날짜. 고를 수 있는 범위를 벗어나면 null.
String? shiftShuttleDate(String value, int days) {
  final next = parseShuttleDateOrToday(value).add(Duration(days: days));
  if (next.isBefore(minimumShuttleDate) || next.isAfter(maximumShuttleDate)) {
    return null;
  }
  return formatShuttleDate(next);
}

DateTime? _tryParse(String value) {
  try {
    return _apiFormat.parse(value);
  } on FormatException {
    return null;
  }
}

/// Android 날짜 선택 창을 띄운다. 고르지 않고 닫으면 null.
Future<DateTime?> showShuttleDatePicker(BuildContext context, String current) {
  final firstDate = minimumShuttleDate;
  final lastDate = maximumShuttleDate;
  final date = parseShuttleDateOrToday(current);
  return showDatePicker(
    context: context,
    initialDate: date.isBefore(firstDate)
        ? firstDate
        : date.isAfter(lastDate)
        ? lastDate
        : date,
    firstDate: firstDate,
    lastDate: lastDate,
    builder: (context, child) => Theme(
      data: Theme.of(context).copyWith(
        colorScheme: const ColorScheme.light(primary: Color(0xFFB83227)),
      ),
      child: child!,
    ),
  );
}

/// 가운데에 iOS 날짜 선택기를, 오른쪽 끝에 요일을 놓는다.
class ShuttleIOSDateField extends StatelessWidget {
  const ShuttleIOSDateField({
    super.key,
    required this.date,
    required this.onChanged,
    required this.weekdayStyle,
    this.weekdayInset = 0,
  });

  /// 'yyyy-MM-dd' 또는 빈 글자.
  final String date;
  final ValueChanged<String> onChanged;
  final TextStyle weekdayStyle;
  final double weekdayInset;

  @override
  Widget build(BuildContext context) {
    final selectedDate = parseShuttleDateOrToday(date);
    return LayoutBuilder(
      builder: (context, constraints) {
        // 오른쪽 요일과 겹치지 않을 만큼만 넓힌다.
        final availableWidth = constraints.maxWidth - 44;
        return Stack(
          children: [
            Center(
              child: SizedBox(
                width: availableWidth <= 0
                    ? constraints.maxWidth
                    : availableWidth.clamp(0.0, 210.0),
                child: IOSCompactDatePickerField(
                  key: ValueKey(date),
                  initialDate: selectedDate,
                  minimumDate: minimumShuttleDate,
                  maximumDate: maximumShuttleDate,
                  onDateChanged: (date) => onChanged(formatShuttleDate(date)),
                ),
              ),
            ),
            Positioned(
              right: weekdayInset,
              top: 0,
              bottom: 0,
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  '(${shuttleWeekday(selectedDate)})',
                  style: weekdayStyle,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
