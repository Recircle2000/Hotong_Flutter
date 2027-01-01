import 'package:flutter/material.dart';
import 'package:hsro/app/theme/upcoming_departure_colors.dart';
import 'package:hsro/features/ai/services/ai_error_report_service.dart';
import 'package:hsro/features/ai/widgets/ai_chat_surface.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

typedef AiErrorReportSubmitter = Future<void> Function(
  AiErrorReportReason reason,
  String? comment,
);

/// 사용자 동의를 받아 AI 대화 오류를 제보하는 바텀시트를 표시한다.
/// 전송에 성공하면 `true`를 반환한다.
Future<bool> showAiErrorReportSheet(
  BuildContext context, {
  required AiErrorReportSubmitter onSubmit,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (context) => _AiErrorReportSheet(onSubmit: onSubmit),
  );
  return result == true;
}

class _AiErrorReportSheet extends StatefulWidget {
  const _AiErrorReportSheet({required this.onSubmit});

  final AiErrorReportSubmitter onSubmit;

  @override
  State<_AiErrorReportSheet> createState() => _AiErrorReportSheetState();
}

class _AiErrorReportSheetState extends State<_AiErrorReportSheet> {
  final _commentController = TextEditingController();
  AiErrorReportReason? _selectedReason;
  bool _consented = false;
  bool _isSubmitting = false;
  String? _errorMessage;

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  bool get _canSubmit =>
      _selectedReason != null && _consented && !_isSubmitting;

  Future<void> _handleSubmit() async {
    final reason = _selectedReason;
    if (reason == null || !_consented || _isSubmitting) return;

    setState(() {
      _isSubmitting = true;
      _errorMessage = null;
    });

    try {
      await widget.onSubmit(reason, _commentController.text.trim());
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on AiErrorReportException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isSubmitting = false;
        _errorMessage = '제보를 전송하지 못했어요. 잠시 후 다시 시도해 주세요.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = AiChatSurface.solid(context);
    final insetBg = AiChatSurface.inset(context);
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final mutedColor = UpcomingDepartureColors.muted(context);
    final hairline = UpcomingDepartureColors.hairline(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return PopScope(
      canPop: !_isSubmitting,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: BoxDecoration(
          color: sheetBg,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(top: BorderSide(color: hairline)),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: mutedColor.withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '대화 오류 제보',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: titleColor,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '어떤 부분이 잘못되었는지 알려주시면 개선에 참고할게요.',
                          style: TextStyle(fontSize: 13, color: secondaryColor),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _isSubmitting
                        ? null
                        : () => Navigator.of(context).pop(false),
                    icon: Icon(
                      PhosphorIconsRegular.x,
                      size: 20,
                      color: mutedColor,
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final reason in AiErrorReportReason.values)
                    _ReasonChip(
                      label: reason.label,
                      selected: _selectedReason == reason,
                      onTap: _isSubmitting
                          ? null
                          : () => setState(() => _selectedReason = reason),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _commentController,
                enabled: !_isSubmitting,
                minLines: 2,
                maxLines: 4,
                maxLength: 500,
                style: TextStyle(fontSize: 14, color: titleColor),
                decoration: InputDecoration(
                  hintText: '자세한 내용이 있다면 적어주세요 (선택)',
                  hintStyle: TextStyle(fontSize: 14, color: mutedColor),
                  filled: true,
                  fillColor: insetBg,
                  counterStyle: TextStyle(fontSize: 11, color: mutedColor),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: hairline),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(color: hairline),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(14),
                    borderSide: BorderSide(
                      color: titleColor.withValues(alpha: 0.45),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Material(
                color: insetBg,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  onTap: _isSubmitting
                      ? null
                      : () => setState(() => _consented = !_consented),
                  borderRadius: BorderRadius.circular(14),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 11, 14, 11),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 22,
                          height: 22,
                          child: Checkbox(
                            value: _consented,
                            onChanged: _isSubmitting
                                ? null
                                : (v) => setState(() => _consented = v == true),
                            activeColor: titleColor,
                            checkColor: isDark
                                ? const Color(0xFF16181D)
                                : Colors.white,
                            side: BorderSide(color: mutedColor),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(5),
                            ),
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '이 답변과 직전 대화 일부, 조회 과정 정보를 오류 개선 목적으로 서버에 전송하는 데 동의합니다. (개인정보는 입력하지 말아 주세요)',
                            style: TextStyle(
                              fontSize: 12,
                              height: 1.45,
                              color: secondaryColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_errorMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorMessage!,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: isDark
                        ? const Color(0xFFF87171)
                        : const Color(0xFFDC2626),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  onPressed: _canSubmit ? _handleSubmit : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: titleColor,
                    foregroundColor: isDark
                        ? const Color(0xFF16181D)
                        : Colors.white,
                    disabledBackgroundColor: titleColor.withValues(alpha: 0.14),
                    disabledForegroundColor: mutedColor,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: _isSubmitting
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: isDark
                                ? const Color(0xFF16181D)
                                : Colors.white,
                          ),
                        )
                      : const Text(
                          '동의하고 제보하기',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

class _ReasonChip extends StatelessWidget {
  const _ReasonChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final insetBg = AiChatSurface.inset(context);
    final hairline = UpcomingDepartureColors.hairline(context);

    return Semantics(
      button: true,
      selected: selected,
      enabled: onTap != null,
      child: Material(
        color: selected ? titleColor : insetBg,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: selected ? titleColor : hairline,
              ),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected
                    ? (isDark ? const Color(0xFF16181D) : Colors.white)
                    : secondaryColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
