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

  /// 첫 App Attest 인증은 Apple·Firebase를 차례로 거쳐 몇 초가 걸릴 수 있다.
  static const Duration _tokenTimeout = Duration(seconds: 10);
  static const int _warmUpAttempts = 3;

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
      unawaited(_warmUpToken());
    } catch (error) {
      debugPrint('Firebase App Check 초기화 실패: $error');
    }
  }

  /// 첫 AI 질문이 토큰 발급을 기다리지 않도록 앱 시작 때 미리 받아 둔다.
  ///
  /// iOS SDK는 [initialize]가 프로바이더를 지정하기 전에 기본값(DeviceCheck)으로
  /// 자동 갱신을 시작한다. 그 요청이 실패하면 함께 묶인 첫 조회도 실패하고
  /// 다음 자동 갱신은 30초 뒤이므로, 짧은 간격으로 직접 다시 시도한다.
  static Future<void> _warmUpToken() async {
    for (var attempt = 1; attempt <= _warmUpAttempts; attempt++) {
      if (await getToken() != null) return;
      if (attempt < _warmUpAttempts) {
        await Future<void>.delayed(Duration(seconds: attempt * 2));
      }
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
          .timeout(_tokenTimeout);
      final trimmed = token?.trim();
      return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    } catch (error) {
      debugPrint('Firebase App Check 토큰 조회 실패: $error');
      return null;
    }
  }
}
