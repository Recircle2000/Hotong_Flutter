import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/settings/viewmodel/settings_viewmodel.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:intl/intl.dart';

typedef AiThoughtStepCallback = void Function(AiThoughtStep step);
typedef AiInfoCardCallback = void Function(AiInfoCard card);
typedef AiSuggestionsCallback = void Function(List<AiSuggestion> suggestions);
typedef AiClarificationCallback = void Function(AiClarification clarification);

typedef AiToolTracer = Future<Map<String, dynamic>> Function({
  required String toolName,
  required Map<String, dynamic> arguments,
  required String runningLabel,
  required String doneLabel,
  String? runningDetail,
  required Future<Map<String, dynamic>> Function() action,
  String? Function(Map<String, dynamic> result)? detailBuilder,
});

/// 도구 실행의 시작·완료·실패·소요시간·디버그 JSON을 [AiThoughtStep]으로 방출하는 공용 트레이서.
AiToolTracer createAiToolTracer(AiThoughtStepCallback? onStep) {
  var traceSeq = 0;
  const prettyJson = JsonEncoder.withIndent('  ');

  return ({
    required String toolName,
    required Map<String, dynamic> arguments,
    required String runningLabel,
    required String doneLabel,
    String? runningDetail,
    required Future<Map<String, dynamic>> Function() action,
    String? Function(Map<String, dynamic> result)? detailBuilder,
  }) async {
    final id = 'tool_${++traceSeq}';
    final sw = Stopwatch()..start();
    final debugInput = '$toolName(\n${prettyJson.convert(arguments)}\n)';
    if (kDebugMode) {
      debugPrint('[HsroAI] tool call -> $toolName($arguments)');
    }
    onStep?.call(
      AiThoughtStep(
        id: id,
        label: runningLabel,
        detail: runningDetail,
        status: AiThoughtStatus.running,
        isTool: true,
        debugInput: debugInput,
      ),
    );
    try {
      final result = await action();
      sw.stop();
      final hasError = result['error'] != null;
      onStep?.call(
        AiThoughtStep(
          id: id,
          label: hasError ? '$doneLabel 실패' : doneLabel,
          status: hasError ? AiThoughtStatus.failed : AiThoughtStatus.done,
          detail: hasError
              ? result['error']?.toString()
              : detailBuilder?.call(result),
          elapsed: sw.elapsed,
          isTool: true,
          debugInput: debugInput,
          debugOutput: prettyJson.convert(result),
        ),
      );
      return result;
    } catch (e) {
      sw.stop();
      final errMap = {'error': '$doneLabel 중 오류가 발생했습니다: $e'};
      onStep?.call(
        AiThoughtStep(
          id: id,
          label: '$doneLabel 실패',
          status: AiThoughtStatus.failed,
          detail: e.toString(),
          elapsed: sw.elapsed,
          isTool: true,
          debugInput: debugInput,
          debugOutput: prettyJson.convert(errMap),
        ),
      );
      return errMap;
    }
  };
}

String formatAiDateLabel(DateTime target, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(target.year, target.month, target.day);
  final diff = day.difference(today).inDays;
  final md = '${target.month}월 ${target.day}일(${weekdayKorean(target.weekday)})';
  if (diff == 0) return '오늘 · $md';
  if (diff == 1) return '내일 · $md';
  return md;
}

/// [formatAiDateLabel]이 만든 '12월 28일(월)' 형태의 라벨에서 날짜를 되찾는다.
/// 라벨에는 연도가 없으므로 [now]에서 가장 가까운 해로 본다. 날짜가 없으면 null.
DateTime? parseAiDateLabel(String label, DateTime now) {
  final match = RegExp(r'(\d{1,2})월\s*(\d{1,2})일').firstMatch(label);
  if (match == null) return null;
  final month = int.parse(match.group(1)!);
  final day = int.parse(match.group(2)!);
  final today = DateTime(now.year, now.month, now.day);
  DateTime? closest;
  for (final year in [now.year - 1, now.year, now.year + 1]) {
    final date = DateTime(year, month, day);
    if (date.month != month || date.day != day) continue;
    if (closest == null ||
        date.difference(today).abs() < closest.difference(today).abs()) {
      closest = date;
    }
  }
  return closest;
}

String formatAiHm(DateTime value) => DateFormat('HH:mm').format(value);

String formatAiTemp(num value) => value < 0 ? '−${value.abs()}°' : '$value°';

String clipAiText(String text, int maxLength) =>
    text.length <= maxLength ? text : '${text.substring(0, maxLength)}…';

String? argString(Map<String, dynamic> arguments, String key) {
  final value = arguments[key];
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

bool isShowAllKeyword(String? text) {
  if (text == null || text.trim().isEmpty) return false;
  final norm = normalizeAiPlace(text);
  return norm == '전체' ||
      norm == '모두' ||
      norm == '전부' ||
      norm.contains('전체시간표') ||
      norm.contains('전체노선');
}

String resolveAiCampus(Object? raw) {
  final text = raw?.toString().trim() ?? '';
  if (text.contains('천안') || text.contains('천캠')) return '천안';
  if (text.contains('아산') || text.contains('아캠')) return '아산';
  if (Get.isRegistered<SettingsViewModel>()) {
    return Get.find<SettingsViewModel>().selectedCampus.value;
  }
  return '아산';
}

String resolveAiSubwayStation() {
  if (Get.isRegistered<SettingsViewModel>()) {
    return Get.find<SettingsViewModel>().selectedSubwayStation.value;
  }
  return '아산';
}

/// 1호선 지하철 역명 정규화.
/// KTX 천안아산역은 1호선 아산역과 환승 연계되어 있으므로 '아산'으로 매핑한다.
String normalizeSubwayStationName(String? raw) {
  final source = (raw == null || raw.trim().isEmpty)
      ? resolveAiSubwayStation()
      : raw.trim();
  final norm = normalizeAiPlace(source);
  if (norm.contains('천안아산') || norm.contains('ktx')) {
    return '아산';
  }
  final cleaned = source
      .replaceAll(RegExp(r'\s*[\(\[].*?[\)\]]\s*'), '')
      .trim()
      .replaceFirst(RegExp(r'역$'), '');
  return cleaned.isEmpty ? resolveAiSubwayStation() : cleaned;
}

const Set<String> supportedSubwayStations = {'아산', '천안'};

final RegExp _stationDirectionSuffixPattern = RegExp(
  r'\s*[\[(]\s*(?:천캠|아캠|천안|아산)방향\s*[\])]\s*$',
);

const Map<String, String> _stationLogicalNameAliases = {
  '아산캠퍼스 [출발]': '아산캠퍼스',
  '아산캠퍼스 [도착]': '아산캠퍼스',
  '천안캠퍼스 [출발]': '천안캠퍼스',
  '천안캠퍼스 [도착]': '천안캠퍼스',
  '천안 충무병원': '천안 충무병원',
  '천안 충무병원 맞은편': '천안 충무병원',
};

/// ShuttleViewModel.logicalStationName과 동일한 논리 정류장 이름 정규화.
String logicalShuttleStationName(String name) {
  final trimmed = name.trim();
  return _stationLogicalNameAliases[trimmed] ??
      trimmed
          .replaceFirst(_stationDirectionSuffixPattern, '')
          .replaceAll(RegExp(r'\s*\[(출발|도착|하차|승차)\]'), '')
          .trim();
}

/// ShuttleViewModel.logicalJourneyStations와 동일하게 같은 논리 정류장은
/// 가장 작은 stationId를 대표로 묶는다(서버 /shuttle/journeys 400 방지).
List<ShuttleStation> buildLogicalShuttleStations(
  List<ShuttleStation> stations,
) {
  final grouped = <String, ShuttleStation>{};
  for (final s in stations) {
    final logicalName = logicalShuttleStationName(s.name);
    final existing = grouped[logicalName];
    if (existing == null || s.id < existing.id) {
      grouped[logicalName] = ShuttleStation(
        id: s.id,
        name: logicalName,
        latitude: s.latitude,
        longitude: s.longitude,
        description: s.description,
        imageUrl: s.imageUrl,
      );
    }
  }
  return grouped.values.toList();
}

const List<String> _preferredShuttleDestOrder = [
  '천안캠퍼스',
  '아산캠퍼스',
  '천안아산역',
  '천안역',
  '천안터미널',
  '터미널',
  '온양온천역',
  '온양온천',
  '배방역',
];

String shuttleChipLabel(String logicalName) {
  final cleaned = logicalName.replaceAll(RegExp(r'\s*\(KTX\)'), '').trim();
  return cleaned.isEmpty ? logicalName : cleaned;
}

List<String> prioritizeShuttleDestinations(
  Iterable<String> rawNames, {
  required String excludeOrigin,
  int limit = 4,
}) {
  final originNorm = normalizeAiPlace(excludeOrigin);
  final seen = <String>{};
  final unique = <String>[];
  for (final raw in rawNames) {
    final logical = logicalShuttleStationName(raw);
    final norm = normalizeAiPlace(logical);
    if (norm.isEmpty || norm == originNorm || !seen.add(norm)) continue;
    unique.add(logical);
  }

  int rankOf(String name) {
    final norm = normalizeAiPlace(name);
    for (var i = 0; i < _preferredShuttleDestOrder.length; i++) {
      if (norm.contains(normalizeAiPlace(_preferredShuttleDestOrder[i]))) {
        return i;
      }
    }
    return _preferredShuttleDestOrder.length;
  }

  unique.sort((a, b) => rankOf(a).compareTo(rankOf(b)));
  return unique.take(limit).toList();
}

List<AiSuggestion> buildShuttleDestinationSuggestions({
  required String originName,
  required List<String> destinations,
  required String dateStr,
  required DateTime now,
  String? afterStr,
  String? beforeStr,
  bool includeShowAll = true,
}) {
  final parts = <String>[];
  final todayStr = DateFormat('yyyy-MM-dd').format(now);
  if (dateStr.isNotEmpty && dateStr != todayStr) parts.add(dateStr);
  if (afterStr != null && afterStr.isNotEmpty) parts.add('$afterStr 이후');
  if (beforeStr != null && beforeStr.isNotEmpty) parts.add('$beforeStr 이전');
  final qualifier = parts.isEmpty ? '' : '${parts.join(' ')} ';

  return [
    for (final dest in destinations)
      AiSuggestion(
        label: shuttleChipLabel(dest),
        prompt: '$originName에서 ${shuttleChipLabel(dest)} 가는 $qualifier셔틀 알려줘',
      ),
    if (includeShowAll)
      AiSuggestion(
        label: '전체 시간표',
        prompt: '$originName $qualifier전체 셔틀 시간표 알려줘',
      ),
  ];
}

/// 학생이 자주 쓰는 캠퍼스/정류장 줄임말을 공식 정류장 키워드로 확장한다.
List<String> stationAliases(String query) {
  final norm = normalizeAiPlace(query);
  final candidates = <String>[norm];
  const aliasMap = <String, List<String>>{
    '아캠': ['아산캠퍼스', '아산캠'],
    '아산캠': ['아산캠퍼스'],
    '호대': ['아산캠퍼스'],
    '호서대': ['아산캠퍼스'],
    '천캠': ['천안캠퍼스', '천안캠'],
    '천안캠': ['천안캠퍼스'],
    'ktx': ['천안아산역', 'ktx', '아산역'],
    'ktx역': ['천안아산역', 'ktx', '아산역'],
    '천안아산': ['천안아산역', 'ktx', '아산역'],
    '천안아산역': ['천안아산역', 'ktx', '아산역'],
    '아산역': ['천안아산역', '아산역', 'ktx'],
    '터미널': ['터미널', '천안터미널', '종합터미널'],
    '종합터미널': ['천안터미널', '종합터미널', '터미널'],
    '고속터미널': ['천안터미널', '터미널'],
    '천안터미널': ['천안터미널', '터미널'],
    '충무병원': ['천안 충무병원', '충무병원'],
    '온양': ['온양온천', '온양'],
    '온양온천': ['온양온천역', '온양온천', '온양'],
    '온양온천역': ['온양온천역', '온양온천'],
    '천안역': ['천안역'],
    '배방': ['배방역', '배방'],
    '배방역': ['배방역', '배방'],
    '탕정': ['탕정역', '탕정', '지중해마을'],
  };

  aliasMap.forEach((key, values) {
    if (norm == key || norm.contains(key)) {
      candidates.addAll(values.map(normalizeAiPlace));
    }
  });
  return candidates.toSet().toList();
}

ShuttleStation? matchShuttleStation(
  List<ShuttleStation> stations,
  String query, {
  bool preferDeparture = false,
}) {
  final aliases = stationAliases(query);
  ShuttleStation? best;
  var bestScore = 0;

  for (final station in stations) {
    final nameNorm = normalizeAiPlace(station.name);
    var score = 0;
    for (var i = 0; i < aliases.length; i++) {
      final alias = aliases[i];
      if (alias.isEmpty) continue;
      if (nameNorm == alias) {
        score = i == 0 ? 100 : 90;
        break;
      }
      if (nameNorm.contains(alias)) {
        final candidateScore = i == 0 ? 75 : 65;
        if (candidateScore > score) score = candidateScore;
      } else if (alias.contains(nameNorm) && nameNorm.length >= 2) {
        if (50 > score) score = 50;
      }
    }
    if (score > 0 && preferDeparture && station.name.contains('출발')) {
      score += 5;
    }
    if (score > bestScore) {
      bestScore = score;
      best = station;
    }
  }
  return best;
}

/// 시내버스 노선별 주요 경유지 키워드 (목적지·탑승지 검색 보조용)
const Map<String, List<String>> _cityBusKnownStops = {
  '순환5': ['천안아산역', '아산역', 'ktx', '배방', '배방역', '탕정', '지중해마을'],
  '1000': ['천안아산역', '아산역', 'ktx', '탕정', '탕정역', '지중해마을'],
  '810': ['배방', '온양', '온양온천', '온양온천역', '아산터미널', '터미널'],
  '820': ['배방', '온양', '온양온천', '온양온천역', '아산터미널', '터미널'],
  '821': ['배방', '온양', '온양온천', '온양온천역', '아산터미널', '터미널'],
  '822': ['배방', '온양', '온양온천', '온양온천역', '아산터미널', '터미널'],
  '24': ['천안터미널', '터미널', '천안역', '차암'],
  '81': ['천안터미널', '터미널', '두정동', '두정역', '동우아파트'],
};

bool cityBusMatchesPlace(
  String routeNumber,
  String endpoint,
  String query,
) {
  final aliases = stationAliases(query);
  final endpointNorm = normalizeAiPlace(endpoint);
  final stops = (_cityBusKnownStops[routeNumber] ?? const [])
      .map(normalizeAiPlace)
      .toList();

  for (final alias in aliases) {
    if (alias.isEmpty) continue;
    if (endpointNorm.contains(alias)) return true;
    if (stops.any((s) => s.contains(alias) || alias.contains(s))) return true;
  }
  return false;
}
