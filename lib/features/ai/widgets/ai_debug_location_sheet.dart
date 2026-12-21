import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/home/widgets/upcoming_departure_card.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

/// 디버그 빌드(`kDebugMode`) 전용 위치 커스텀 시트.
/// 시뮬레이터에서 주요 정류장 프리셋 또는 직접 위도·경도를 1탭으로 적용한다.
class AiDebugLocationSheet extends StatefulWidget {
  const AiDebugLocationSheet({super.key, required this.viewModel});

  final AiChatViewModel viewModel;

  @override
  State<AiDebugLocationSheet> createState() => _AiDebugLocationSheetState();
}

class _AiDebugLocationSheetState extends State<AiDebugLocationSheet> {
  late final TextEditingController _latController;
  late final TextEditingController _lngController;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    final current = AiDebugLocationOverride.current;
    _latController = TextEditingController(
      text: current?.latitude.toStringAsFixed(4) ?? '36.7944',
    );
    _lngController = TextEditingController(
      text: current?.longitude.toStringAsFixed(4) ?? '127.1044',
    );
  }

  @override
  void dispose() {
    _latController.dispose();
    _lngController.dispose();
    super.dispose();
  }

  Future<void> _applyCustomCoords() async {
    final lat = double.tryParse(_latController.text.trim());
    final lng = double.tryParse(_lngController.text.trim());
    if (lat == null ||
        lng == null ||
        lat < -90 ||
        lat > 90 ||
        lng < -180 ||
        lng > 180) {
      setState(() => _errorText = '올바른 위도(-90~90)·경도(-180~180)를 입력해 주세요.');
      return;
    }
    setState(() => _errorText = null);
    await widget.viewModel.setDebugLocation(latitude: lat, longitude: lng);
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _selectPreset(AiDebugLocationPreset preset) async {
    HapticFeedback.selectionClick();
    if (preset.isRealGps) {
      await widget.viewModel.clearDebugLocation();
    } else {
      await widget.viewModel.setDebugLocation(
        latitude: preset.latitude!,
        longitude: preset.longitude!,
        label: preset.label,
      );
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleColor = UpcomingDepartureColors.title(context);
    final secondaryColor = UpcomingDepartureColors.secondary(context);
    final mutedColor = UpcomingDepartureColors.muted(context);
    final cardColor = UpcomingDepartureColors.card(context);
    final hairline = UpcomingDepartureColors.hairline(context);
    final viewInsets = MediaQuery.viewInsetsOf(context);
    final bottomPadding = MediaQuery.paddingOf(context).bottom;
    final activeLabel = widget.viewModel.debugLocationLabel.value;

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets.bottom),
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        decoration: BoxDecoration(
          color: theme.scaffoldBackgroundColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(top: 10, bottom: 8),
                  decoration: BoxDecoration(
                    color: hairline,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 14, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '디버그 위치 설정',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: titleColor,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            activeLabel == null
                                ? '현재 적용: 실제 GPS · Debug 빌드 전용'
                                : '현재 적용: $activeLabel (가상 위치)',
                            style: TextStyle(
                              fontSize: 12,
                              color: activeLabel == null
                                  ? mutedColor
                                  : const Color(0xFF2563EB),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '닫기',
                      icon: Icon(Icons.close, size: 20, color: mutedColor),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + bottomPadding),
                  children: [
                    for (final preset in kAiDebugLocationPresets) ...[
                      Builder(
                        builder: (context) {
                          final selected = preset.isRealGps
                              ? activeLabel == null
                              : activeLabel == preset.label;
                          return Material(
                            color: cardColor,
                            borderRadius: BorderRadius.circular(14),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => _selectPreset(preset),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: selected
                                        ? const Color(0xFF2563EB)
                                        : hairline,
                                    width: selected ? 1.4 : 1,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      preset.isRealGps
                                          ? PhosphorIconsRegular.crosshairSimple
                                          : PhosphorIconsRegular.mapPin,
                                      size: 18,
                                      color: selected
                                          ? const Color(0xFF2563EB)
                                          : secondaryColor,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            preset.label,
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                              color: titleColor,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            preset.subtitle,
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: mutedColor,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (selected)
                                      const Icon(
                                        Icons.check_circle,
                                        size: 18,
                                        color: Color(0xFF2563EB),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 8),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      '직접 좌표 입력',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: secondaryColor,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: _CoordField(
                            controller: _latController,
                            label: '위도 (lat)',
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _CoordField(
                            controller: _lngController,
                            label: '경도 (lng)',
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          height: 46,
                          child: ElevatedButton(
                            onPressed: _applyCustomCoords,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: titleColor,
                              foregroundColor:
                                  theme.brightness == Brightness.dark
                                      ? const Color(0xFF16181D)
                                      : Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: const Text(
                              '적용',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_errorText != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        _errorText!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFFB42318),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CoordField extends StatelessWidget {
  const _CoordField({required this.controller, required this.label});

  final TextEditingController controller;
  final String label;

  @override
  Widget build(BuildContext context) {
    final titleColor = UpcomingDepartureColors.title(context);
    final mutedColor = UpcomingDepartureColors.muted(context);
    final cardColor = UpcomingDepartureColors.card(context);
    final hairline = UpcomingDepartureColors.hairline(context);

    return Container(
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: hairline),
      ),
      child: TextField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(
          decimal: true,
          signed: true,
        ),
        style: TextStyle(
          fontSize: 13.5,
          color: titleColor,
          fontFeatures: tabularFigures,
        ),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(fontSize: 11.5, color: mutedColor),
          border: InputBorder.none,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 8,
          ),
        ),
      ),
    );
  }
}
