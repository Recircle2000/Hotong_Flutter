// 시트 없이 바로 보내는 셔틀 지연 제보 (여정 카드, 탑승 중 바)
import 'package:flutter/material.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_delay_repository.dart';
import 'package:hsro/features/shuttle/services/shuttle_delay_service.dart';
import 'package:hsro/features/shuttle/services/shuttle_report_location_checker.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_delay_report_sheet.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_delay_widgets.dart';

/// 정류장 근처인지 확인한 뒤 제보를 보내고 결과를 SnackBar로 알린다. 보냈으면 true.
///
/// [source]는 Analytics 구분용(journey, riding_bar)이고 정류장·회차 정보는 넣지 않는다.
///
/// 위치는 [stop] 근처인지 본다. [nearStops]를 주면 그 정류장들 중 하나 근처면 된다
/// (안 서고 지나간 정류장은 방금 떠난 정류장 근처에서도 받는다).
Future<bool> submitQuickShuttleReport(
  BuildContext context, {
  required ShuttleDelayService service,
  required int routeId,
  required int scheduleId,
  required ScheduleStop stop,
  required ShuttleDelayReportType type,
  required ShuttleDelayReportMode mode,
  required String source,
  ShuttleScheduleLabel? scheduleLabel,
  ShuttleReportLocationChecker? locationChecker,
  List<ScheduleStop>? nearStops,
}) async {
  final stationId = stop.stationId;
  if (stationId == null) return false;
  final messenger = ScaffoldMessenger.maybeOf(context);
  service.logEvent('shuttle_delay_quick_report', {
    'source': source,
    'type': type.code,
    'mode': mode.code,
  });

  final checker = locationChecker ?? ShuttleReportLocationChecker();
  final checkIds = [
    for (final item in nearStops ?? [stop])
      if (item.stationId != null) item.stationId!,
  ];
  var location = ShuttleReportLocationResult.unavailable;
  for (final id in checkIds) {
    if (!context.mounted) return false;
    location = await checker.check(context, stationId: id, mode: mode);
    // 멀어서 실패했을 때만 다음 정류장으로 다시 본다.
    if (location != ShuttleReportLocationResult.tooFar) break;
  }
  if (location != ShuttleReportLocationResult.ok) {
    service.logEvent('shuttle_delay_location_fail', {
      'reason': location.reasonCode,
    });
    final canOpenSettings =
        location == ShuttleReportLocationResult.deniedForever ||
        location == ShuttleReportLocationResult.serviceDisabled;
    _show(
      messenger,
      location.message,
      action: canOpenSettings
          ? SnackBarAction(
              label: '설정 열기',
              onPressed: () =>
                  ShuttleReportLocationChecker.openSettingsFor(location),
            )
          : null,
    );
    return false;
  }

  try {
    final result = await service.submit(
      routeId: routeId,
      stationId: stationId,
      stopOrder: stop.stopOrder,
      type: type,
      mode: mode,
      hintScheduleId: scheduleId,
    );
    _show(
      messenger,
      shuttleDelayResultMessage(
        matchedScheduleId: result.matchedScheduleId,
        ambiguous: result.ambiguous,
        openedScheduleId: scheduleId,
        scheduleLabel: scheduleLabel,
      ),
    );
    return true;
  } on ShuttleDelayReportException catch (error) {
    _show(messenger, error.message);
  } catch (_) {
    _show(messenger, '제보를 보내지 못했어요. 다시 시도해주세요.');
  }
  return false;
}

void _show(
  ScaffoldMessengerState? messenger,
  String message, {
  SnackBarAction? action,
}) {
  if (messenger == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        action: action,
        behavior: SnackBarBehavior.floating,
      ),
    );
}

/// 여정 카드·탑승 중 바에서 쓰는 44pt 높이 제보 버튼
class ShuttleQuickReportButton extends StatelessWidget {
  const ShuttleQuickReportButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.loading = false,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final bool loading;

  /// 짧은 문구만 보일 때 화면 읽기에 들려줄 전체 문구
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final accent = shuttleDelayRed(context);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
    );
    const textStyle = TextStyle(fontSize: 14, fontWeight: FontWeight.w700);
    final child = loading
        ? const SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator.adaptive(strokeWidth: 2),
          )
        : Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            semanticsLabel: semanticLabel,
          );
    final button = primary
        ? FilledButton(
            onPressed: onPressed,
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              foregroundColor: Colors.white,
              textStyle: textStyle,
              shape: shape,
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            child: child,
          )
        : OutlinedButton(
            onPressed: onPressed,
            style: OutlinedButton.styleFrom(
              foregroundColor: accent,
              side: BorderSide(color: accent.withValues(alpha: 0.5)),
              textStyle: textStyle,
              shape: shape,
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            child: child,
          );
    return SizedBox(height: 44, child: button);
  }
}
