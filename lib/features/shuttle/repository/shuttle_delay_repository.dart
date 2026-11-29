import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:hsro/core/utils/env_config.dart';
import 'package:hsro/features/shuttle/models/shuttle_delay_models.dart';

/// 서버가 돌려준 제보 오류. [code]는 서버 오류 코드(ALREADY_REPORTED 등)다.
class ShuttleDelayReportException implements Exception {
  const ShuttleDelayReportException(this.statusCode, this.code, this.message);

  final int statusCode;
  final String code;
  final String message;

  @override
  String toString() => 'ShuttleDelayReportException($statusCode, $code)';
}

class ShuttleDelayRepository {
  ShuttleDelayRepository({http.Client? client, String? baseUrl})
    : _client = client ?? http.Client(),
      _baseUrl = baseUrl;

  static const Duration timeout = Duration(seconds: 10);

  final http.Client _client;
  final String? _baseUrl;

  String get baseUrl =>
      (_baseUrl ?? EnvConfig.baseUrl).replaceFirst(RegExp(r'/$'), '');

  /// 날짜(yyyy-MM-dd)의 회차별 지연 상태
  Future<ShuttleDelaysResponse> fetchDelays(String date) async {
    final response = await _send(
      () => _client.get(
        Uri.parse(
          '$baseUrl/shuttle/delays',
        ).replace(queryParameters: {'date': date}),
        headers: const {'Accept': 'application/json; charset=utf-8'},
      ),
    );
    if (response.statusCode != 200) throw _toException(response);
    return ShuttleDelaysResponse.fromJson(_decodeMap(response));
  }

  /// 익명 제보. 위치는 보내지 않는다.
  ///
  /// [elapsed]는 버튼을 누른 뒤 지난 시간이다. 서버는 받은 시각에서 이만큼 뺀 시각을 관측 시각으로 쓴다.
  /// 같은 [clientReportId]로 다시 보내면 서버는 한 번만 저장한다.
  Future<ShuttleDelayReportResult> submitReport({
    required String deviceId,
    required List<int> routeIds,
    required int stationId,
    required ShuttleDelayReportType type,
    required ShuttleDelayReportMode mode,
    required String clientReportId,
    int? waitedMinutes,
    bool full = false,
    Duration elapsed = Duration.zero,
  }) async {
    final response = await _send(
      () => _client.post(
        Uri.parse('$baseUrl/shuttle/delay-reports'),
        headers: {
          'Content-Type': 'application/json; charset=utf-8',
          'Accept': 'application/json; charset=utf-8',
          'X-Device-Id': deviceId,
        },
        body: jsonEncode({
          'route_ids': routeIds,
          'station_id': stationId,
          'report_type': type.code,
          'mode': mode.code,
          'waited_minutes': ?waitedMinutes,
          if (full) 'full': true,
          'elapsed_seconds': elapsed.inSeconds.clamp(0, 600),
          'client_report_id': clientReportId,
        }),
      ),
    );
    if (response.statusCode != 200 && response.statusCode != 201) {
      throw _toException(response);
    }
    return ShuttleDelayReportResult.fromJson(_decodeMap(response));
  }

  /// 방금 보낸 제보를 취소한다. 받은 지 2분이 지나면 서버가 거절한다.
  Future<void> withdrawReport({
    required String deviceId,
    required String clientReportId,
  }) async {
    final response = await _send(
      () => _client.delete(
        Uri.parse(
          '$baseUrl/shuttle/delay-reports/${Uri.encodeComponent(clientReportId)}',
        ),
        headers: {
          'Accept': 'application/json; charset=utf-8',
          'X-Device-Id': deviceId,
        },
      ),
    );
    if (response.statusCode != 204 && response.statusCode != 200) {
      throw _toException(response);
    }
  }

  void close() => _client.close();

  Future<http.Response> _send(Future<http.Response> Function() request) async {
    try {
      return await request().timeout(timeout);
    } on TimeoutException {
      throw const ShuttleDelayReportException(
        0,
        'TIMEOUT',
        '응답이 늦어요. 잠시 후 다시 시도해주세요.',
      );
    } on http.ClientException {
      throw const ShuttleDelayReportException(0, 'NETWORK', '인터넷 연결을 확인해주세요.');
    }
  }

  Map<String, dynamic> _decodeMap(http.Response response) {
    final decoded = jsonDecode(utf8.decode(response.bodyBytes));
    if (decoded is! Map<String, dynamic>) {
      throw ShuttleDelayReportException(
        response.statusCode,
        'INVALID_RESPONSE',
        '응답을 읽지 못했어요.',
      );
    }
    return decoded;
  }

  // `{"detail": {"code", "message"}}`와 `{"code", "message"}` 둘 다 읽는다.
  ShuttleDelayReportException _toException(http.Response response) {
    var code = 'HTTP_${response.statusCode}';
    var message = _defaultMessage(response.statusCode);
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map) {
        final detail = decoded['detail'];
        final source = detail is Map ? detail : decoded;
        final rawCode = source['code'];
        final rawMessage = source['message'];
        if (rawCode is String && rawCode.isNotEmpty) code = rawCode;
        if (rawMessage is String && rawMessage.isNotEmpty) {
          message = rawMessage;
        } else if (detail is String && detail.isNotEmpty) {
          message = detail;
        }
      }
    } catch (_) {
      // 본문이 JSON이 아니면 기본 문구를 쓴다.
    }
    return ShuttleDelayReportException(response.statusCode, code, message);
  }

  static String _defaultMessage(int statusCode) => switch (statusCode) {
    409 => '이미 제보했어요.',
    429 => '제보가 너무 잦아요. 잠시 후 다시 시도해주세요.',
    403 => '지금은 제보할 수 없어요.',
    503 => '지금은 지연 제보를 받지 않아요.',
    _ => '제보를 보내지 못했어요. 다시 시도해주세요.',
  };
}
