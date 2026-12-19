import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 상태바 왼쪽에 비어 있는 폭. 빈자리가 없거나 알 수 없으면 0이다.
///
/// iPhone Duo는 시계와 와이파이가 오른쪽에 모여 있어 왼쪽에 앱 버튼을 둘 수 있다.
/// 다른 기기는 시계가 왼쪽에 있어 0으로 남는다. 값은 iOS가 알려주는 실제
/// 상태바 자리로 계산하므로 기종을 따로 구분하지 않는다.
class StatusBarSpace {
  StatusBarSpace._();

  static const _channel = MethodChannel('hsro/ios_status_bar_space');

  static final ValueNotifier<double> leading = ValueNotifier(0);

  static Future<void> init() async {
    if (!Platform.isIOS) return;
    // 기기를 접거나 펴면 iOS가 새 값을 보낸다.
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _update(call.arguments);
    });
    try {
      _update(await _channel.invokeMethod<double>('get'));
    } on PlatformException {
      // 값을 못 받으면 기본 배치를 그대로 쓴다.
    } on MissingPluginException {
      // 위와 같다.
    }
  }

  static void _update(Object? value) {
    leading.value = value is num ? value.toDouble() : 0;
  }
}
