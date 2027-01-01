import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:hsro/core/services/app_check_service.dart';
import 'package:hsro/core/utils/env_config.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AiErrorReportReason {
  wrongTimetable('wrong_timetable', '시간표·정보가 틀림'),
  misunderstood('misunderstood', '질문을 못 알아들음'),
  wrongGuide('wrong_guide', '엉뚱한 안내'),
  other('other', '기타');

  const AiErrorReportReason(this.apiValue, this.label);

  final String apiValue;
  final String label;
}

class AiErrorReportException implements Exception {
  const AiErrorReportException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 사용자 동의 하에 호통 AI 대화 오류를 서버(`POST /api/ai/report`)로 전송한다.
///
/// Firebase App Check 토큰과 `X-Install-Id` 헤더를 첨부하며,
/// 만료된 App Check 토큰으로 401(`app_check_required`)이 돌아오면 강제 갱신 후 1회 재시도한다.
class AiErrorReportService {
  AiErrorReportService({http.Client? httpClient, String? baseUrl})
    : _httpClient = httpClient ?? http.Client(),
      _ownsHttpClient = httpClient == null,
      _baseUrl = baseUrl;

  static const _installIdPrefKey = 'hsro_ai_install_id';

  final http.Client _httpClient;
  final bool _ownsHttpClient;
  final String? _baseUrl;

  void dispose() {
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }

  String get _resolvedBaseUrl {
    final raw = (_baseUrl ?? EnvConfig.baseUrl).trim();
    return raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
  }

  Future<String?> _readInstallId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getString(_installIdPrefKey)?.trim();
      return (existing != null && existing.isNotEmpty) ? existing : null;
    } catch (_) {
      return null;
    }
  }

  Future<String?> _readAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      final version = info.version.trim();
      final build = info.buildNumber.trim();
      if (version.isEmpty) return null;
      return build.isEmpty ? version : '$version+$build';
    } catch (_) {
      return null;
    }
  }

  String _currentPlatform() {
    if (kIsWeb) return 'other';
    if (Platform.isIOS) return 'ios';
    if (Platform.isAndroid) return 'android';
    return 'other';
  }

  String _truncate(String text, int maxLen) {
    final trimmed = text.trim();
    if (trimmed.length <= maxLen) return trimmed;
    return trimmed.substring(0, maxLen);
  }

  Map<String, dynamic> _summarizeCard(AiInfoCard card) {
    return switch (card) {
      AiShuttleJourneyCard() => {
        'type': 'shuttle_journey',
        'title': _truncate('${card.origin} → ${card.destination}', 120),
        'subtitle': _truncate(
          '${card.dateLabel} · ${card.journeys.length}편',
          160,
        ),
      },
      AiShuttleDeparturesCard() => {
        'type': 'shuttle_departures',
        'title': _truncate('${card.campus} 셔틀 출발', 120),
        'subtitle': _truncate(
          '${card.dateLabel} · ${card.departures.length}편',
          160,
        ),
      },
      AiCityBusCard() => {
        'type': 'city_bus',
        'title': _truncate('${card.campus} 시내버스', 120),
        'subtitle': _truncate(
          card.directions.isNotEmpty
              ? '${card.directions.length}개 방향'
              : '${card.departureOrigin} · ${card.departures.length}편',
          160,
        ),
      },
      AiSubwayCard() => {
        'type': 'subway',
        'title': _truncate('${card.stationName}역 1호선', 120),
        'subtitle': _truncate(
          '${card.dayType} · ${card.trainsByDirection.keys.join('/')}',
          160,
        ),
      },
      AiTrainCard() => {
        'type': 'train',
        'title': _truncate(
          '${card.stations.map((s) => s.station).join('/')} → ${card.destinations.join('·')}',
          120,
        ),
        'subtitle': _truncate('${card.dateLabel} · ${card.trainType}', 160),
      },
      AiWeatherCard() => {
        'type': 'weather',
        'title': _truncate('${card.campus} 날씨', 120),
        'subtitle': _truncate(
          '${card.temperature ?? '-'}°C · ${card.condition.name}',
          160,
        ),
      },
      AiNoticesCard() => {
        'type': 'notices',
        'title': '공지사항',
        'subtitle': _truncate('${card.notices.length}건', 160),
      },
      AiShuttleStationsCard() => {
        'type': 'shuttle_stations',
        'title': '셔틀 정류장 안내',
        'subtitle': _truncate('${card.stations.length}개 정류장', 160),
      },
      AiTaxiPartyCard() => {
        'type': 'taxi_party',
        'title': _truncate(card.title, 120),
        'subtitle': _truncate('${card.label} · ${card.parties.length}건', 160),
      },
    };
  }

  Map<String, dynamic>? _tryDecodeMap(List<int> bodyBytes) {
    try {
      final decoded = jsonDecode(utf8.decode(bodyBytes));
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> submitReport({
    required AiErrorReportReason reason,
    String? comment,
    required String userMessage,
    required String aiAnswer,
    required List<({String role, String text})> history,
    required List<AiThoughtStep> steps,
    required List<AiInfoCard> cards,
    String? campus,
  }) async {
    final installId = await _readInstallId();
    final appVersion = await _readAppVersion();

    final safeUserMessage = _truncate(
      userMessage.trim().isEmpty ? '(질문 없음)' : userMessage,
      500,
    );
    final safeAiAnswer = _truncate(
      aiAnswer.trim().isEmpty ? '(답변 없음)' : aiAnswer,
      2000,
    );
    final trimmedComment = comment?.trim();

    final trimmedHistory = history.length > 6
        ? history.sublist(history.length - 6)
        : history;

    final body = <String, dynamic>{
      'consent': true,
      'reason': reason.apiValue,
      if (trimmedComment != null && trimmedComment.isNotEmpty)
        'comment': _truncate(trimmedComment, 500),
      'user_message': safeUserMessage,
      'ai_answer': safeAiAnswer,
      'history': [
        for (final h in trimmedHistory)
          if (h.text.trim().isNotEmpty)
            {'role': h.role, 'text': _truncate(h.text, 300)},
      ],
      'steps': [
        for (final step in steps.take(20))
          {
            'id': _truncate(step.id, 64),
            'label': _truncate(step.label, 120),
            'status': step.status.name,
            if (step.detail != null && step.detail!.trim().isNotEmpty)
              'detail': _truncate(step.detail!, 200),
            if (step.elapsed != null)
              'elapsed_ms': step.elapsed!.inMilliseconds.clamp(0, 600000),
            'is_tool': step.isTool,
          },
      ],
      'cards': [for (final c in cards.take(8)) _summarizeCard(c)],
      if (campus == '아산' || campus == '천안') 'campus': campus,
      if (appVersion != null) 'app_version': _truncate(appVersion, 40),
      'platform': _currentPlatform(),
      if (installId != null) 'install_id': _truncate(installId, 128),
    };
    final encodedBody = jsonEncode(body);

    Future<http.Response> send({required bool forceRefreshToken}) async {
      final appCheckToken = await AppCheckService.getToken(
        forceRefresh: forceRefreshToken,
      );
      final headers = <String, String>{
        'Content-Type': 'application/json',
        if (installId != null) 'X-Install-Id': installId,
        if (appCheckToken != null && appCheckToken.trim().isNotEmpty)
          'X-Firebase-AppCheck': appCheckToken.trim(),
      };
      try {
        return await _httpClient
            .post(
              Uri.parse('$_resolvedBaseUrl/api/ai/report'),
              headers: headers,
              body: encodedBody,
            )
            .timeout(const Duration(seconds: 12));
      } catch (_) {
        throw const AiErrorReportException(
          '서버에 연결하지 못했어요. 네트워크 상태를 확인해 주세요.',
        );
      }
    }

    var resp = await send(forceRefreshToken: false);

    if (resp.statusCode == 401) {
      final decoded = _tryDecodeMap(resp.bodyBytes);
      final detail = decoded?['detail'];
      final code = detail is Map ? detail['code']?.toString() : null;
      if (code == 'app_check_required') {
        resp = await send(forceRefreshToken: true);
      }
    }

    if (resp.statusCode == 201 || resp.statusCode == 200) {
      return;
    }

    final decoded = _tryDecodeMap(resp.bodyBytes);
    final detail = decoded?['detail'];
    final serverMessage = detail is Map
        ? detail['message']?.toString()
        : (detail is String ? detail : null);
    throw AiErrorReportException(
      serverMessage ?? '제보를 전송하지 못했어요. 잠시 후 다시 시도해 주세요.',
    );
  }
}
