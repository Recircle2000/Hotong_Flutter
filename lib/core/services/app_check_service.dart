import 'dart:async';

import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:hsro/core/utils/env_config.dart';

/// Firebase App Check 초기화 및 토큰 조회 래퍼.
///
/// - 릴리즈 빌드: Android Play Integrity / iOS App Attest(미지원 기기는 DeviceCheck 폴백)
/// - 디버그 빌드: Debug Provider 사용 (선택적으로 `APP_CHECK_DEBUG_TOKEN` 주입 가능)
/// - 테스트·미초기화 환경에서는 예외를 던지지 않고 `null`을 반환한다.
class AppCheckService {
  AppCheckService._();

  static bool _isActivated = false;

  /// Firebase가 초기화된 직후 1회 호출한다. 실패해도 앱 기동을 막지 않는다.
  static Future<void> initialize() async {
    if (_isActivated) return;
    if (Firebase.apps.isEmpty) return;

    try {
      final debugToken = kDebugMode ? EnvConfig.appCheckDebugToken : null;
      await FirebaseAppCheck.instance.activate(
        providerAndroid: kDebugMode
            ? AndroidDebugProvider(debugToken: debugToken)
            : const AndroidPlayIntegrityProvider(),
        providerApple: kDebugMode
            ? AppleDebugProvider(debugToken: debugToken)
            : const AppleAppAttestWithDeviceCheckFallbackProvider(),
      );
      await FirebaseAppCheck.instance.setTokenAutoRefreshEnabled(true);
      _isActivated = true;
    } catch (error) {
      debugPrint('Firebase App Check 초기화 실패: $error');
    }
  }

  /// 현재 유효한 App Check JWT 토큰을 반환한다.
  ///
  /// [forceRefresh]가 true이면 캐시된 토큰 대신 새 토큰 발급을 요청한다.
  static Future<String?> getToken({bool forceRefresh = false}) async {
    if (Firebase.apps.isEmpty) return null;
    if (!_isActivated) {
      await initialize();
      if (!_isActivated) return null;
    }

    try {
      final token = await FirebaseAppCheck.instance
          .getToken(forceRefresh)
          .timeout(const Duration(seconds: 4));
      final trimmed = token?.trim();
      return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    } catch (error) {
      debugPrint('Firebase App Check 토큰 조회 실패: $error');
      return null;
    }
  }
}
