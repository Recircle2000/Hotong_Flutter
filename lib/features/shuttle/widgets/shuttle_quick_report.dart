// 시트 없이 바로 보내는 셔틀 지연 제보 (기다리는 중 바, 탑승 중 바)
import 'package:flutter/material.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_delay_repository.dart';
import 'package:hsro/features/shuttle/services/shuttle_delay_service.dart';
import 'package:hsro/features/shuttle/services/shuttle_report_location_checker.dart';
import 'package:hsro/features/shuttle/widgets/shuttle_delay_widgets.dart';

/// 정류장 근처인지 기기 안에서만 확인한다. [stationIds] 중 하나 근처면 된다.
///
/// 버튼을 처음 누를 때 시작해 두면 칩을 고르는 동안 끝난다.
Future<ShuttleReportLocationResult> checkShuttleReportLocation(
  BuildContext context, {
  required List<int> stationIds,
  required ShuttleDelayReportMode mode,
  ShuttleReportLocationChecker? checker,
}) async {
  final locationChecker = checker ?? ShuttleReportLocationChecker();
  var location = ShuttleReportLocationResult.unavailable;
  for (final id in stationIds) {
    if (!context.mounted) return ShuttleReportLocationResult.unavailable;
    location = await locationChecker.check(context, stationId: id, mode: mode);
    // 멀어서 실패했을 때만 다음 정류장으로 다시 본다.
    if (location != ShuttleReportLocationResult.tooFar) break;
  }
  return location;
}

/// 위치를 확인한 뒤 제보를 보내고 결과를 SnackBar로 알린다. 보냈으면 결과, 아니면 null.
///
/// [source]는 Analytics 구분용(wait_bar, riding_bar, riding_picker)이고 정류장·노선 정보는 넣지 않는다.
/// [location]을 주면 미리 시작한 위치 확인 결과를 쓴다. 없으면 [stationId] 근처인지 지금 본다.
/// [acceptAlreadyReported]면 이미 낸 제보도 보낸 것으로 본다("탔어요" 다시 누르기).
Future<ShuttleSubmitResult?> submitQuickShuttleReport(
  BuildContext context, {
  required ShuttleDelayService service,
  required List<int> routeIds,
  required int stationId,
  required ShuttleDelayReportType type,
  required ShuttleDelayReportMode mode,
  required String source,
  Map<int, int> stopOrders = const {},
  int? waitedMinutes,
  bool full = false,
  int? scheduleId,
  DateTime? pressedAt,
  Future<ShuttleReportLocationResult>? location,
  ShuttleReportLocationChecker? locationChecker,
  String successMessage = '알렸어요. 고마워요',
  bool acceptAlreadyReported = false,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final pressed = pressedAt ?? service.deviceNow();
  final checked =
      await (location ??
          checkShuttleReportLocation(
            context,
            stationIds: [stationId],
            mode: mode,
            checker: locationChecker,
          ));
  if (checked != ShuttleReportLocationResult.ok) {
    service.logEvent('shuttle_delay_location_fail', {
      'reason': checked.reasonCode,
    });
    final canOpenSettings =
        checked == ShuttleReportLocationResult.deniedForever ||
        checked == ShuttleReportLocationResult.serviceDisabled;
    _show(
      messenger,
      checked.message,
      action: canOpenSettings
          ? SnackBarAction(
              label: '설정 열기',
              onPressed: () =>
                  ShuttleReportLocationChecker.openSettingsFor(checked),
            )
          : null,
    );
    return null;
  }

  try {
    final result = await service.submit(
      routeIds: routeIds,
      stationId: stationId,
      stopOrders: stopOrders,
      type: type,
      mode: mode,
      waitedMinutes: waitedMinutes,
      full: full,
      pressedAt: pressed,
      scheduleId: scheduleId,
      source: source,
    );
    _show(messenger, result.queued ? '연결이 안 돼요. 연결되면 바로 보낼게요' : successMessage);
    return result;
  } on ShuttleDelayReportException catch (error) {
    if (acceptAlreadyReported && error.code == 'ALREADY_REPORTED') {
      return (clientReportId: '', routeIds: routeIds, queued: false);
    }
    _show(messenger, error.message);
  } catch (_) {
    _show(messenger, '제보를 보내지 못했어요. 다시 시도해주세요.');
  }
  return null;
}

/// 방금 보낸 제보를 취소하고 결과를 알린다. 취소했으면 true.
Future<bool> withdrawQuickShuttleReport(
  BuildContext context, {
  required ShuttleDelayService service,
  required String clientReportId,
  String message = '취소했어요',
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    await service.withdraw(clientReportId);
    _show(messenger, message);
    return true;
  } on ShuttleDelayReportException catch (error) {
    _show(messenger, error.message);
  } catch (_) {
    _show(messenger, '취소하지 못했어요. 다시 시도해주세요.');
  }
  return false;
}

void _show(
  ScaffoldMessengerState? messenger,
  String message, {
  SnackBarAction? action,
}) {
  if (messenger == null || message.isEmpty) return;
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

/// 기다리는 중 바·탑승 중 바에서 쓰는 44pt 높이 제보 버튼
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
