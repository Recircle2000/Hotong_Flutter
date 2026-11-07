// 제보 전 정류장 근처인지 기기 안에서만 확인한다.
// 위치와 거리, 판정 결과는 서버나 Analytics로 보내지 않는다.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:get/get.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/utils/shuttle_delay_logic.dart';
import 'package:hsro/features/shuttle/viewmodel/shuttle_viewmodel.dart';

enum ShuttleReportLocationResult {
  ok,
  serviceDisabled,
  denied,
  deniedForever,
  tooFar,
  mocked,
  unavailable;

  /// 시트에 보여 줄 안내 문구
  String get message => switch (this) {
    ok => '',
    serviceDisabled => '위치 서비스를 켜야 제보할 수 있어요.',
    denied => '정류장 근처인지 확인하려면 위치 권한이 필요해요.',
    deniedForever => '기기 설정에서 위치 권한을 허용해야 제보할 수 있어요.',
    tooFar => '정류장 근처에서만 제보할 수 있어요.',
    mocked => '가짜 위치로는 제보할 수 없어요.',
    unavailable => '현재 위치를 확인하지 못했어요. 잠시 후 다시 시도해주세요.',
  };

  /// Analytics `reason` 값. 위치에서 나온 숫자는 넣지 않는다.
  String get reasonCode => name;
}

class ShuttleReportLocationChecker {
  ShuttleReportLocationChecker({ShuttleViewModel? viewModel})
    : _viewModel =
          viewModel ??
          (Get.isRegistered<ShuttleViewModel>()
              ? Get.find<ShuttleViewModel>()
              : null);

  final ShuttleViewModel? _viewModel;

  /// [stationId] 정류장 근처인지 확인한다. 권한이 없으면 안내 후 요청한다.
  Future<ShuttleReportLocationResult> check(
    BuildContext context, {
    required int stationId,
    required ShuttleDelayReportMode mode,
  }) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return ShuttleReportLocationResult.serviceDisabled;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        if (!context.mounted) return ShuttleReportLocationResult.denied;
        final accepted = await _confirmRationale(context);
        if (!accepted) return ShuttleReportLocationResult.denied;
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        return ShuttleReportLocationResult.deniedForever;
      }
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        return ShuttleReportLocationResult.denied;
      }

      final station = await _station(stationId);
      if (station == null) return ShuttleReportLocationResult.unavailable;

      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 10),
      );
      if (position.isMocked) return ShuttleReportLocationResult.mocked;

      final distance = Geolocator.distanceBetween(
        position.latitude,
        position.longitude,
        station.latitude,
        station.longitude,
      );
      return isWithinReportRadius(distance, position.accuracy, mode)
          ? ShuttleReportLocationResult.ok
          : ShuttleReportLocationResult.tooFar;
    } catch (_) {
      return ShuttleReportLocationResult.unavailable;
    }
  }

  Future<ShuttleStation?> _station(int stationId) async {
    final viewModel = _viewModel;
    if (viewModel == null) return null;
    final cached = viewModel.stationById(stationId);
    if (cached != null) return cached;
    // 정류장 목록이 아직 없으면 한 번만 받아 본다.
    await viewModel.fetchStations();
    return viewModel.stationById(stationId);
  }

  Future<bool> _confirmRationale(BuildContext context) async {
    final accepted = await showAdaptiveDialog<bool>(
      context: context,
      builder: (context) => AlertDialog.adaptive(
        title: const Text('위치 권한이 필요해요'),
        content: const Text('정류장 근처인지 확인하는 데만 쓰고, 위치는 서버로 보내지 않아요.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('계속'),
          ),
        ],
      ),
    );
    return accepted ?? false;
  }

  /// 결과에 맞는 설정 화면을 연다. 열 화면이 없으면 false.
  static bool openSettingsFor(ShuttleReportLocationResult result) {
    switch (result) {
      case ShuttleReportLocationResult.deniedForever:
        unawaited(Geolocator.openAppSettings());
        return true;
      case ShuttleReportLocationResult.serviceDisabled:
        unawaited(Geolocator.openLocationSettings());
        return true;
      default:
        return false;
    }
  }
}
