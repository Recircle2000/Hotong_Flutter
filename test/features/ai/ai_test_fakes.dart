import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/ai_service.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:hsro/features/subway/models/subway_schedule_model.dart';
import 'package:hsro/features/subway/repository/subway_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// AI 테스트가 함께 쓰는 준비와 정리. 각 파일의 `main` 맨 앞에서 부른다.
void setUpAiTest() {
  // 저장된 AI 선택을 읽는 동안 멈추지 않도록 빈 저장소를 준비한다.
  // 처음 들어올 때의 시작 연출은 전용 테스트에서만 재생한다.
  setUp(() => SharedPreferences.setMockInitialValues({'ai_intro_seen': true}));

  tearDown(() {
    AiDebugLocationOverride.clear();
    Get.reset();
  });
}

class FakeAiClient extends HsroAiClient {
  FakeAiClient({
    required this.available,
    this.streamFactory,
    this.fakeSystemInstructions = '',
    this.fakeToolsSchema = '',
    this.fakeTokenLimit,
    this.fakeExactTokens = false,
    this.fakeServerBacked = false,
  });

  final bool available;
  final Stream<String> Function(String prompt, AiThoughtStepCallback? onStep)?
  streamFactory;
  final String fakeSystemInstructions;
  final String fakeToolsSchema;
  final int? fakeTokenLimit;
  final bool fakeExactTokens;
  final bool fakeServerBacked;
  AiDailyQuota? fakeQuota;
  AiThoughtStepCallback? _onStep;
  AiInfoCardCallback? _onCard;
  AiClarificationCallback? _onClarification;
  final List<String> receivedPrompts = [];
  final List<String> compactSummaries = [];
  List<({String role, String text})> lastSyncedHistory = const [];
  int resetCount = 0;
  int stopCount = 0;
  int disposeCount = 0;

  @override
  bool get isServerBacked => fakeServerBacked;

  @override
  AiDailyQuota? get latestQuota => fakeQuota;

  @override
  Future<AiDailyQuota?> fetchDailyQuota() async => fakeQuota;

  String? lastSyncedRecentContext;

  @override
  void syncConversationHistory(
    List<({String role, String text})> history, {
    String? recentContext,
  }) {
    lastSyncedHistory = List<({String role, String text})>.from(history);
    lastSyncedRecentContext = recentContext;
  }

  @override
  String get systemInstructions => fakeSystemInstructions;

  @override
  String get toolsSchemaSummary => fakeToolsSchema;

  @override
  Future<({int count, bool isExact})> countTokens(String text) async {
    if (text.isEmpty) return (count: 0, isExact: fakeExactTokens);
    return (count: (text.length / 4).ceil(), isExact: fakeExactTokens);
  }

  @override
  Future<int?> getTokenLimit() async => fakeTokenLimit;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<void> initialize({
    AiThoughtStepCallback? onStep,
    AiInfoCardCallback? onCard,
    AiSuggestionsCallback? onSuggestions,
    AiClarificationCallback? onClarification,
  }) async {
    if (onStep != null) _onStep = onStep;
    if (onCard != null) _onCard = onCard;
    if (onClarification != null) _onClarification = onClarification;
  }

  void emitClarification(AiClarification clarification) {
    _onClarification?.call(clarification);
  }

  void emitCard(AiInfoCard card) {
    _onCard?.call(card);
  }

  @override
  Stream<String> generateStream(String prompt) {
    receivedPrompts.add(prompt);
    if (streamFactory != null) return streamFactory!(prompt, _onStep);
    return (() async* {
      _onStep?.call(
        const AiThoughtStep(
          id: 'tool_1',
          label: '아산캠퍼스 셔틀 시간표 조회 중',
          status: AiThoughtStatus.running,
          isTool: true,
        ),
      );
      _onCard?.call(
        const AiShuttleJourneyCard(
          origin: '아산캠퍼스',
          destination: '천안역',
          dateLabel: '오늘 · 12월 21일(월)',
          scheduleType: '방학(월-금)',
          totalCount: 11,
          journeys: [
            AiShuttleJourneyItem(
              departureTime: '07:40',
              arrivalTime: '08:13',
              routeName: '천안역 방면',
              durationMinutes: 33,
              minutesLeft: 107,
            ),
          ],
        ),
      );
      _onStep?.call(
        const AiThoughtStep(
          id: 'tool_1',
          label: '아산캠퍼스 셔틀 시간표 확인',
          status: AiThoughtStatus.done,
          detail: '방학 시간표 · 07:40(아캠→천캠), 08:30(아캠→천캠) · 2편',
          elapsed: Duration(milliseconds: 180),
          isTool: true,
        ),
      );
      yield '**아산캠퍼스** ';
      yield '다음 셔틀은 07:40이에요.';
    })();
  }

  @override
  Future<void> stopGeneration() async {
    stopCount++;
  }

  @override
  Future<bool> compact(String summary) async {
    compactSummaries.add(summary);
    return true;
  }

  @override
  Future<void> reset() async {
    resetCount++;
  }

  @override
  Future<void> dispose() async {
    disposeCount++;
  }
}

class FakeShuttleRepository extends ShuttleRepository {
  final List<String> requestedJourneyDates = [];

  @override
  Future<List<ShuttleStation>> fetchStations({int? stationId}) async {
    return [
      ShuttleStation(id: 1, name: '아산캠퍼스 [출발]', latitude: 0, longitude: 0),
      ShuttleStation(id: 99, name: '아산캠퍼스 [도착]', latitude: 0, longitude: 0),
      ShuttleStation(id: 14, name: '천안캠퍼스 [출발]', latitude: 0, longitude: 0),
      ShuttleStation(id: 7, name: '천안아산역(KTX)', latitude: 0, longitude: 0),
      ShuttleStation(id: 5, name: '천안역', latitude: 0, longitude: 0),
    ];
  }

  @override
  Future<List<JourneyDestination>> fetchJourneyDestinations({
    required int originStationId,
    required String date,
  }) async {
    if (originStationId == 5 || originStationId == 7) {
      return const [
        JourneyDestination(stationId: 1, stationName: '아산캠퍼스 [도착]'),
      ];
    }
    return const [
      JourneyDestination(stationId: 14, stationName: '천안캠퍼스 [출발]'),
      JourneyDestination(stationId: 7, stationName: '천안아산역(KTX)'),
      JourneyDestination(stationId: 5, stationName: '천안역'),
    ];
  }

  @override
  Future<ShuttleJourneySearchResult> fetchJourneys({
    required int originStationId,
    required int destinationStationId,
    required String date,
  }) async {
    requestedJourneyDates.add(date);
    if ((originStationId == 5 || originStationId == 7) &&
        destinationStationId == 1) {
      return ShuttleJourneySearchResult(
        scheduleType: 'Vacation',
        scheduleTypeName: '방학',
        date: date,
        originStationId: originStationId,
        originStationName: originStationId == 5 ? '천안역' : '천안아산역(KTX)',
        destinationStationId: destinationStationId,
        destinationStationName: '아산캠퍼스 [도착]',
        journeys: const [
          ShuttleJourney(
            scheduleId: 201,
            routeId: 3,
            routeName: '아산캠퍼스행',
            originArrivalTime: '08:20:00',
            destinationArrivalTime: '08:55:00',
            originStopOrder: 1,
            destinationStopOrder: 5,
            durationMinutes: 35,
            intermediateStopCount: 3,
          ),
        ],
      );
    }
    return ShuttleJourneySearchResult(
      scheduleType: 'Vacation',
      scheduleTypeName: '방학',
      date: date,
      originStationId: originStationId,
      originStationName: '아산캠퍼스 [출발]',
      destinationStationId: destinationStationId,
      destinationStationName: '천안아산역(KTX)',
      journeys: const [
        ShuttleJourney(
          scheduleId: 101,
          routeId: 2,
          routeName: 'KTX 순환',
          originArrivalTime: '08:00:00',
          destinationArrivalTime: '08:25:00',
          originStopOrder: 1,
          destinationStopOrder: 4,
          durationMinutes: 25,
          intermediateStopCount: 2,
        ),
        ShuttleJourney(
          scheduleId: 103,
          routeId: 2,
          routeName: 'KTX 순환',
          originArrivalTime: '14:20:00',
          destinationArrivalTime: '14:45:00',
          originStopOrder: 1,
          destinationStopOrder: 4,
          durationMinutes: 25,
          intermediateStopCount: 2,
        ),
        ShuttleJourney(
          scheduleId: 104,
          routeId: 2,
          routeName: 'KTX 순환',
          originArrivalTime: '14:50:00',
          destinationArrivalTime: '15:15:00',
          originStopOrder: 1,
          destinationStopOrder: 4,
          durationMinutes: 25,
          intermediateStopCount: 2,
        ),
        ShuttleJourney(
          scheduleId: 102,
          routeId: 2,
          routeName: 'KTX 순환',
          originArrivalTime: '16:30:00',
          destinationArrivalTime: '16:55:00',
          originStopOrder: 1,
          destinationStopOrder: 4,
          durationMinutes: 25,
          intermediateStopCount: 2,
        ),
      ],
    );
  }

  @override
  Future<Map<String, dynamic>> fetchStationSchedulesByDate({
    required int stationId,
    required String date,
  }) async {
    return {
      'schedule_type_name': '방학',
      'schedules': [
        {'route_id': 1, 'arrival_time': '07:40:00'},
        {'route_id': 1, 'arrival_time': '08:30:00'},
        {'route_id': 1, 'arrival_time': '16:10:00'},
        {'route_id': 1, 'arrival_time': '17:50:00'},
      ],
    };
  }

  @override
  Future<String?> fetchRouteName(int routeId) async => '아캠→천캠';
}

class FakeSubwayRepository extends SubwayRepository {
  FakeSubwayRepository({this.departureTimes = const ['06:45:00']});

  final List<String> departureTimes;
  final List<String> requestedStations = [];

  @override
  Future<SubwaySchedule> fetchSchedule(
    String stationName,
    String dayType,
  ) async {
    requestedStations.add(stationName);
    return SubwaySchedule(
      dayType: dayType,
      stationName: stationName,
      timetable: {
        '상행': [
          for (final time in departureTimes)
            SubwayScheduleItem(
              trainNo: 'K101',
              arrivalStation: '청량리',
              departureTime: time,
              isExpress: false,
            ),
        ],
      },
    );
  }
}
