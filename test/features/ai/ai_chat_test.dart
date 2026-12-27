import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/core/repository/app_config_repository.dart';
import 'package:hsro/core/services/app_check_service.dart';
import 'package:hsro/core/utils/status_bar_space.dart';
import 'package:hsro/features/ai/widgets/ai_quota_counter.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/ai_service.dart';
import 'package:hsro/features/ai/services/server_ai_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/tools/answer_grounding_verifier.dart';
import 'package:hsro/features/ai/tools/city_bus_live_service.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/ai/view/ai_chat_view.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/ai/widgets/ai_first_visit_intro.dart';
import 'package:hsro/features/ai/widgets/ai_info_cards.dart';
import 'package:hsro/features/ai/widgets/ai_aurora_backdrop.dart';
import 'package:hsro/features/ai/widgets/home_ai_button.dart';
import 'package:hsro/features/city_bus/models/bus_city_model.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:hsro/features/subway/models/subway_schedule_model.dart';
import 'package:hsro/features/subway/repository/subway_repository.dart';
import 'package:hsro/shared/widgets/app_top_bar.dart';

class _FakeAiClient extends HsroAiClient {
  _FakeAiClient({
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

class _FakeShuttleRepository extends ShuttleRepository {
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

class _FakeSubwayRepository extends SubwayRepository {
  _FakeSubwayRepository({this.departureTimes = const ['06:45:00']});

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

void main() {
  // 저장된 AI 선택을 읽는 동안 멈추지 않도록 빈 저장소를 준비한다.
  // 처음 들어올 때의 시작 연출은 전용 테스트에서만 재생한다.
  setUp(() => SharedPreferences.setMockInitialValues({'ai_intro_seen': true}));

  tearDown(() {
    AiDebugLocationOverride.clear();
    Get.reset();
  });

  testWidgets('OS 내장 AI 또는 Tool Calling 미지원 기기에서는 홈 AI 버튼이 보이지 않는다', (
    tester,
  ) async {
    final vm = Get.put(
      AiChatViewModel(client: _FakeAiClient(available: false)),
    );
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          floatingActionButton: HomeAiButton(viewModel: vm),
          body: const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byType(HomeAiButton)), Size.zero);
  });

  testWidgets('지원 기기에서는 생각 과정 접기/펼치기, 소요 시간, 답변 정리 단계가 동작한다', (tester) async {
    final client = _FakeAiClient(available: true);
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: _FakeShuttleRepository(),
      ),
    );
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          floatingActionButton: HomeAiButton(viewModel: vm),
          body: const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 글자 없이 아이콘만 있지만 화면 낭독기에는 이름을 알려준다.
    expect(find.text('호통 AI'), findsNothing);
    expect(find.bySemanticsLabel('호통 AI 열기'), findsOneWidget);
    expect(tester.getSize(find.byType(HomeAiButton)), const Size.square(48));

    await tester.tap(find.byType(HomeAiButton));
    await tester.pumpAndSettle();
    expect(find.byType(AiChatView), findsOneWidget);

    expect(find.text('무엇을 도와드릴까요?'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '곧 출발하는 셔틀 알려줘');
    await tester.testTextInput.receiveAction(TextInputAction.send);
    await tester.pumpAndSettle();

    // 목적지가 없으므로 3B 모델을 호출하기 전에 즉시 목적지 선택 버튼으로 역질문한다.
    expect(find.text('아산캠퍼스에서 어디로 가세요?'), findsOneWidget);
    expect(client.receivedPrompts, isEmpty);

    await tester.tap(find.text('천안역'));
    await tester.pumpAndSettle();
    expect(client.receivedPrompts.last, '곧 출발하는 셔틀 알려줘\n(아산캠퍼스에서 천안역 가는 셔틀)');
    expect(find.text('곧 출발하는 셔틀 알려줘'), findsOneWidget);
    expect(find.textContaining('아산캠퍼스'), findsWidgets);
    expect(find.text('아산캠퍼스 → 천안역'), findsOneWidget);
    expect(find.text('08:13 도착'), findsOneWidget);
    expect(find.text('1시간 47분 뒤'), findsOneWidget);

    // 카드의 출발·도착 바꾸기(⇄) 버튼을 누르면 LLM을 거치지 않고 카드가 즉시 반대 방향으로 뒤집힌다.
    final promptCountBefore = client.receivedPrompts.length;
    await tester.tap(find.byTooltip('출발·도착 바꾸기'));
    await tester.pumpAndSettle();
    expect(client.receivedPrompts.length, promptCountBefore);
    expect(find.text('천안역 → 아산캠퍼스'), findsOneWidget);

    final summaryFinder = find.textContaining('앱 정보 1건 확인').last;
    expect(summaryFinder, findsOneWidget);
    expect(find.text('아산캠퍼스 셔틀 시간표 확인'), findsNothing);

    await tester.tap(summaryFinder);
    await tester.pumpAndSettle();
    expect(find.text('질문 의도 파악 완료'), findsOneWidget);
    expect(find.text('아산캠퍼스 셔틀 시간표 확인'), findsOneWidget);
    expect(find.text('180ms'), findsOneWidget);
    expect(find.text('답변 정리 완료'), findsOneWidget);

    await tester.tap(find.byTooltip('대화 지우기'));
    await tester.pumpAndSettle();
    expect(client.resetCount, 1);
    // 대화를 지우면 인사 화면으로 돌아간다.
    expect(find.text('무엇을 도와드릴까요?'), findsOneWidget);
  });

  testWidgets('접은 iPhone Duo의 좁은 앱바에서도 제목이 버튼과 겹치지 않는다', (tester) async {
    addTearDown(tester.view.reset);
    addTearDown(() => StatusBarSpace.leading.value = 0);
    tester.view.devicePixelRatio = 1;
    final client =
        _FakeAiClient(
            available: true,
            fakeServerBacked: true,
            streamFactory: (_, __) => Stream.value('답변'),
          )
          ..fakeQuota = const AiDailyQuota(
            dailyLimit: 50,
            dailyUsed: 1,
            dailyRemaining: 49,
          );
    final vm = Get.put(AiChatViewModel(client: client));

    // (화면 크기, 상태바 왼쪽 빈 폭, 글자 배율, 버튼 폭)
    for (final (size, space, scale, buttonWidth) in [
      (const Size(466, 678), 266.0, 1.0, 40.0),
      (const Size(466, 678), 266.0, 1.4, 40.0),
      (const Size(393, 852), 0.0, 1.0, 48.0),
    ]) {
      tester.view.physicalSize = size;
      StatusBarSpace.leading.value = space;
      await tester.pumpWidget(
        GetMaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: StatusBarRowScope(child: child!),
          ),
          home: AiChatView(viewModel: vm),
        ),
      );
      await tester.pumpAndSettle();
      if (vm.messages.isEmpty) {
        await vm.sendMessage('안녕');
        await tester.pumpAndSettle();
      }
      final reason = '$size 배율 $scale';
      expect(tester.takeException(), isNull, reason: reason);
      final title = tester.getRect(find.text('호통 AI'));
      final pin = tester.getRect(
        find.ancestor(
          of: find.byTooltip('디버그 위치 설정'),
          matching: find.byType(IconButton),
        ),
      );
      final trash = tester.getRect(
        find.ancestor(
          of: find.byTooltip('대화 지우기'),
          matching: find.byType(IconButton),
        ),
      );
      expect(title.width, greaterThan(0), reason: reason);
      expect(title.right, lessThanOrEqualTo(pin.left), reason: reason);
      expect(pin.width, buttonWidth, reason: reason);
      expect(
        trash.right,
        lessThanOrEqualTo(space == 0 ? size.width : space),
        reason: reason,
      );
    }
  });

  testWidgets('입력창 밖을 누르면 키보드가 내려가고 보내기 버튼은 그대로 둔다', (tester) async {
    final client = _FakeAiClient(
      available: true,
      streamFactory: (_, __) => Stream.value('답변'),
    );
    final vm = Get.put(AiChatViewModel(client: client));
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
    await tester.pumpAndSettle();
    bool keyboardShown() => tester.testTextInput.isVisible;

    // 빈 화면을 누르면 내려가고, 쓰던 글은 남는다.
    await tester.enterText(find.byType(TextField), '안녕');
    await tester.pump();
    expect(keyboardShown(), isTrue);
    await tester.tapAt(const Offset(200, 200));
    await tester.pumpAndSettle();
    expect(keyboardShown(), isFalse);
    expect(find.text('안녕'), findsOneWidget);

    // 보내기 버튼을 누르면 키보드는 그대로이고 질문이 전송된다.
    await tester.showKeyboard(find.byType(TextField));
    await tester.tap(find.byTooltip('보내기'));
    await tester.pumpAndSettle();
    expect(vm.messages.first.text, '안녕');
    expect(keyboardShown(), isTrue);

    // 대화가 있는 화면을 눌러도 내려간다.
    await tester.tapAt(const Offset(200, 300));
    await tester.pumpAndSettle();
    expect(keyboardShown(), isFalse);
  });

  testWidgets('생성 중 중지 버튼을 누르면 네이티브 stopGeneration을 호출한다', (tester) async {
    final controller = StreamController<String>();
    final client = _FakeAiClient(
      available: true,
      streamFactory: (_, __) => controller.stream,
    );
    final vm = Get.put(AiChatViewModel(client: client));
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
    await tester.pump();

    unawaited(vm.sendMessage('질문'));
    await tester.pump();
    expect(find.byTooltip('응답 중지'), findsOneWidget);
    expect(find.text('질문 의도 파악 중'), findsAtLeastNWidgets(1));

    await tester.tap(find.byTooltip('응답 중지'));
    await tester.pumpAndSettle();
    expect(client.stopCount, 1);
    expect(vm.isGenerating.value, isFalse);
    unawaited(controller.close());
  });

  test('get_shuttle은 destination 없이 afterTime으로 오후 전체 시간표를 필터링한다', () async {
    final traced = <AiThoughtStep>[];
    final tools = buildHsroAiTools(
      shuttleRepository: _FakeShuttleRepository(),
      nowProvider: () => DateTime(2026, 12, 21, 6, 10),
      onStep: traced.add,
    );
    final shuttleTool = tools.firstWhere((t) => t.name == 'get_shuttle');
    final result =
        await shuttleTool.onCall({'origin': '아산', 'afterTime': '16:00'})
            as Map<String, dynamic>;

    expect(result['matchingCount'], 2);
    final upcoming = result['upcoming'] as List;
    expect((upcoming.first as Map)['departureTime'], '16:10');
    expect((upcoming.last as Map)['departureTime'], '17:50');
    expect(traced.last.elapsed, isNotNull);
  });

  test(
    'tryBuildPreClarification은 모호한 셔틀·시내버스·지하철 질문에 시간 조건을 유지한 역질문 버튼을 만든다',
    () async {
      final shuttlePre = await tryBuildPreClarification(
        '오후 4시 이후 셔틀 시간표좀',
        shuttleRepository: _FakeShuttleRepository(),
        nowProvider: () => DateTime(2026, 12, 21, 6, 10),
      );
      expect(shuttlePre, isNotNull);
      expect(shuttlePre!.clarification.question, '아산캠퍼스에서 어디로 가세요?');
      final labels = shuttlePre.clarification.suggestions
          .map((s) => s.label)
          .toList();
      expect(labels, containsAll(['천안캠퍼스', '천안아산역', '천안역', '전체 시간표']));
      final cheonanChip = shuttlePre.clarification.suggestions.firstWhere(
        (s) => s.label == '천안역',
      );
      expect(cheonanChip.prompt, '오후 4시 이후 셔틀 시간표좀\n(아산캠퍼스에서 천안역 가는 셔틀)');

      // 목적지나 '전체'가 명시되면 사전 역질문을 건너뛴다.
      expect(
        await tryBuildPreClarification(
          '아산캠퍼스 전체 셔틀 시간표 알려줘',
          shuttleRepository: _FakeShuttleRepository(),
        ),
        isNull,
      );
      expect(
        await tryBuildPreClarification(
          '천안역 가는 셔틀 알려줘',
          shuttleRepository: _FakeShuttleRepository(),
        ),
        isNull,
      );

      final busPre = await tryBuildPreClarification(
        '시내버스 시간표좀',
        shuttleRepository: _FakeShuttleRepository(),
      );
      expect(busPre, isNotNull);
      expect(busPre!.clarification.question, '아산캠퍼스 시내버스, 어느 방면을 찾으세요?');
      expect(
        busPre.clarification.suggestions.map((s) => s.label),
        containsAll(['천안아산역(KTX)', '온양온천·터미널', '전체 시간표']),
      );

      final subPre = await tryBuildPreClarification(
        '상행 지하철 시간표좀',
        shuttleRepository: _FakeShuttleRepository(),
      );
      expect(subPre, isNotNull);
      expect(subPre!.clarification.question, '어느 역 1호선 시간표를 볼까요?');
      expect(subPre.clarification.suggestions.map((s) => s.label).toList(), [
        '아산역 (천안아산)',
        '천안역',
      ]);
      final asanChip = subPre.clarification.suggestions.first;
      expect(asanChip.prompt, '상행 지하철 시간표좀\n(아산역 1호선 지하철)');
      expect(
        await tryBuildPreClarification(
          '천안아산역 지하철 알려줘',
          shuttleRepository: _FakeShuttleRepository(),
        ),
        isNull,
      );
    },
  );

  test('현재 위치 출발지 버튼은 답변 카드와 출발지가 다른 시간표 질문에만 만든다', () {
    const ktx = AiNearbyPlace(
      stationName: '천안아산역(KTX)',
      label: '천안아산역',
      distanceMeters: 120,
      isCampus: false,
      campus: '아산',
      supportsCityBus: true,
    );
    const asanCampus = AiNearbyPlace(
      stationName: '아산캠퍼스',
      label: '아산캠퍼스',
      distanceMeters: 50,
      isCampus: true,
      campus: '아산',
      supportsCityBus: true,
    );
    const cheonanCampus = AiNearbyPlace(
      stationName: '천안캠퍼스',
      label: '천안캠퍼스',
      distanceMeters: 50,
      isCampus: true,
      campus: '천안',
      supportsCityBus: true,
    );
    const cheonanStation = AiNearbyPlace(
      stationName: '천안역',
      label: '천안역',
      distanceMeters: 80,
      isCampus: false,
      campus: '천안',
      supportsCityBus: true,
    );
    const shuttle = AiShuttleDeparturesCard(
      campus: '아산',
      dateLabel: '오늘',
      scheduleType: '방학(월-금)',
      totalCount: 0,
      departures: [],
    );
    const bus = AiCityBusCard(
      campus: '아산',
      departureOrigin: '아산캠퍼스',
      departures: [],
    );
    const subway = AiSubwayCard(
      stationName: '아산',
      dayType: '평일',
      trainsByDirection: {},
    );
    List<String>? ask(String q, AiNearbyPlace? place, AiInfoCard card) {
      final offer = buildNearbyOriginOffer(
        q,
        nearbyPlace: place,
        answeredCard: card,
      );
      final chip = offer?.suggestions.single;
      return chip == null ? null : [chip.label, chip.prompt];
    }

    expect(ask('셔틀 시간표좀', ktx, shuttle), [
      '천안아산역 출발로 보기',
      '셔틀 시간표좀\n(천안아산역에서 출발하는 셔틀)',
    ]);
    // 목적지를 말한 질문은 목적지를 그대로 둔다.
    expect(ask('천캠 가는 셔틀 알려줘', ktx, shuttle), [
      '천안아산역 출발로 보기',
      '천안아산역에서 천캠 가는 셔틀 알려줘',
    ]);
    expect(ask('셔틀 막차 몇 시야?', cheonanCampus, shuttle), [
      '천안캠퍼스 출발로 보기',
      '셔틀 막차 몇 시야?\n(천안캠퍼스에서 출발하는 셔틀)',
    ]);
    // 시내버스는 서버 AI가 현재 위치가 필요한 질문을 앱에 넘기므로 버튼을 만들지 않는다.
    for (final q in ['시내버스 언제 와?', '아캠 가는 시내버스 알려줘']) {
      expect(ask(q, ktx, bus), isNull, reason: q);
    }
    expect(ask('지하철 언제 와?', cheonanStation, subway), [
      '천안역으로 보기',
      '지하철 언제 와?\n(천안역 1호선 지하철)',
    ]);

    // 위치가 없거나 기본 출발지와 같거나, 출발지를 이미 말했으면 만들지 않는다.
    expect(ask('셔틀 시간표좀', null, shuttle), isNull);
    expect(ask('셔틀 시간표좀', asanCampus, shuttle), isNull);
    expect(ask('아캠에서 천안역 가는 셔틀', ktx, shuttle), isNull);
    expect(ask('천안역 셔틀 시간표', ktx, shuttle), isNull);
    expect(ask('지하철 언제 와?', ktx, subway), isNull);
    for (final q in ['셔틀에 지갑 두고 내렸어', '셔틀 현금 돼?', '외부인도 셔틀 탈 수 있어?']) {
      expect(ask(q, ktx, shuttle), isNull, reason: q);
    }
  });

  test('서버로 보내는 1호선 기본 역은 위치가 아니라 설정값을 쓴다', () {
    expect(buildDefaultSubwayStationHint('지하철 막차 몇 시야?'), '아산역 1호선 지하철');
    for (final q in [
      '천안역 지하철 언제 와?',
      '서울역 가는 지하철 언제 와?',
      '지하철에 가방 두고 내렸어',
      '지하철 환승 할인 돼?',
    ]) {
      expect(buildDefaultSubwayStationHint(q), isNull, reason: q);
    }
  });

  for (final quotaExhausted in [false, true]) {
    testWidgets('현재 위치는 AI 서버로 보내지 않고, 출발지 버튼은 앱이 직접 답한다'
        '${quotaExhausted ? ' (한도 소진)' : ''}', (tester) async {
      final sent = <String>[];
      final mockHttp = http_testing.MockClient((request) async {
        if (request.url.path == '/api/app-config') {
          return http.Response(jsonEncode({'ai_enabled': true}), 200);
        }
        if (request.url.path == '/api/ai/quota') {
          return http.Response(
            jsonEncode({
              'daily_limit': 100,
              'daily_used': quotaExhausted ? 100 : 1,
              'daily_remaining': quotaExhausted ? 0 : 99,
            }),
            200,
          );
        }
        sent.add('${request.url} ${request.headers} ${request.body}');
        // 서버가 거절하면 기기 내 AI가 기본 출발지로 답한다.
        return http.Response(
          jsonEncode({
            'detail': {'code': 'daily_limit', 'fallback_hint': 'on_device'},
          }),
          429,
        );
      });
      final vm = Get.put(
        AiChatViewModel(
          client: HybridHsroAiClient(
            serverClient: ServerHsroAiClient(
              httpClient: mockHttp,
              appConfigRepository: AppConfigRepository(
                client: mockHttp,
                baseUrl: 'http://127.0.0.1:8000',
              ),
              baseUrl: 'http://127.0.0.1:8000',
              installIdProvider: () async => 'test-install-uuid',
              campusProvider: () => '아산',
            ),
            onDeviceClient: _FakeAiClient(available: true),
          ),
          shuttleRepository: _FakeShuttleRepository(),
          nowProvider: () => DateTime(2026, 12, 21, 7),
          positionProvider: () async =>
              (latitude: 36.7945, longitude: 127.1044),
        ),
      );
      await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
      await tester.pumpAndSettle();
      expect(vm.isOnDeviceFallbackActive, quotaExhausted);

      // 누르면 그대로 전송되는 추천 질문에도 현재 위치를 넣지 않는다.
      expect(vm.nearbyPlace.value?.label, '천안아산역');
      expect(find.textContaining('천안아산역'), findsNothing);

      if (quotaExhausted) {
        // 되묻는 선택지도 현재 위치가 아니라 기본 캠퍼스를 쓴다.
        await vm.sendMessage('셔틀 시간표좀');
        await tester.pumpAndSettle();
        expect(vm.pendingClarification.value?.question, '아산캠퍼스에서 어디로 가세요?');
        vm.dismissClarification();
      }

      await vm.sendMessage('아캠 가는 셔틀 알려줘');
      await tester.pumpAndSettle();
      expect(sent.length, 1);

      await tester.tap(find.text('천안아산역 출발로 보기'));
      await tester.pumpAndSettle();
      expect(sent.length, 1);
      final card = vm.messages.last.cards.single as AiShuttleJourneyCard;
      expect(card.origin, '천안아산역(KTX)');
      expect(card.destination, '아산캠퍼스');
      expect(vm.messages.last.text, contains('08:20'));
      expect(vm.messages.last.steps.first.label, '앱에서 직접 조회');

      // 이어서 물어도 버튼으로 본 내용은 기록·문맥에 실리지 않는다.
      await vm.sendMessage('막차는?');
      await tester.pumpAndSettle();
      expect(sent.length, 2);
      for (final request in sent) {
        expect(request.contains('천안아산'), isFalse, reason: request);
        expect(request.contains('KTX'), isFalse, reason: request);
        expect(request.contains('36.79'), isFalse, reason: request);
      }
      expect(sent.last, contains('아캠 가는 셔틀 알려줘'));
    });
  }

  test('목적지 없이 역에서 출발하는 셔틀은 그 역에서 갈 수 있는 캠퍼스를 보여 준다', () async {
    final cards = <AiInfoCard>[];
    final result = await executeDirectToolFallback(
      userMessage: '셔틀 시간표좀\n(천안아산역에서 출발하는 셔틀)',
      domains: const [AiToolDomain.shuttle],
      knownArgs: const {'origin': '천안아산역(KTX)'},
      shuttleRepository: _FakeShuttleRepository(),
      nowProvider: () => DateTime(2026, 12, 21, 7),
      onCard: cards.add,
    );
    expect(result.succeeded, isTrue);
    final card = cards.single as AiShuttleJourneyCard;
    expect((card.origin, card.destination), ('천안아산역(KTX)', '아산캠퍼스'));
  });

  testWidgets('서버 AI가 되물으면 선택지를 띄우고 고른 조건을 원래 질문에 붙여 보낸다', (tester) async {
    late final _FakeAiClient server;
    server = _FakeAiClient(
      available: true,
      fakeServerBacked: true,
      streamFactory: (prompt, onStep) {
        if (prompt == '막차 몇 시야?') {
          onStep?.call(
            const AiThoughtStep(
              id: 'tool_1',
              label: '질문 내용 확인',
              status: AiThoughtStatus.done,
              isTool: true,
            ),
          );
          server.emitClarification(
            const AiClarification(
              question: '어떤 막차를 찾으세요?',
              suggestions: [
                AiSuggestion(label: '셔틀', prompt: '막차 몇 시야?\n(셔틀)'),
                AiSuggestion(label: '시내버스', prompt: '막차 몇 시야?\n(시내버스)'),
              ],
            ),
          );
          return Stream.value('어떤 막차를 찾으세요?');
        }
        return Stream.value('안내할게요.');
      },
    );
    final vm = Get.put(
      AiChatViewModel(
        client: server,
        shuttleRepository: _FakeShuttleRepository(),
      ),
    );
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
    await tester.pumpAndSettle();

    await vm.sendMessage('막차 몇 시야?');
    await tester.pumpAndSettle();
    expect(find.text('어떤 막차를 찾으세요?'), findsOneWidget);

    // 되묻기까지의 과정도 생각 과정 창에서 볼 수 있다.
    expect(vm.messages.length, 2);
    expect(vm.messages.last.text, isEmpty);
    await tester.tap(find.textContaining('추가 질문 1회'));
    await tester.pumpAndSettle();
    expect(find.text('질문 내용 확인'), findsOneWidget);
    expect(find.text('되물은 질문: 어떤 막차를 찾으세요?'), findsOneWidget);
    expect(find.text('선택지: 셔틀 · 시내버스'), findsOneWidget);

    await tester.tap(find.text('셔틀'));
    await tester.pumpAndSettle();
    // 고르면 되물은 과정과 고른 답이 최종 답변의 생각 과정 앞에 합쳐진다.
    expect(vm.messages.length, 2);
    expect(vm.messages.last.text, '안내할게요.');
    final asked = vm.messages.last.steps.where((s) => s.isClarification);
    expect(asked.single.detail, '선택지: 셔틀 · 시내버스\n선택: 셔틀');
    expect(vm.messages.last.steps.first.id, startsWith('asked_'));
    expect(find.textContaining('추가 질문 1회'), findsOneWidget);
    // 화면에만 남기고 서버 대화 기록에는 싣지 않는다.
    expect(server.lastSyncedHistory, isEmpty);
    expect(server.receivedPrompts.last, '막차 몇 시야?\n(셔틀)');
    expect(vm.messages.first.text, '막차 몇 시야?');
    expect(vm.pendingClarification.value, isNull);
  });

  testWidgets('역질문은 채팅 대신 입력창 위에 뜨고, 선택하거나 짧게 입력하면 완성된 문맥이 전달된다', (
    tester,
  ) async {
    final client = _FakeAiClient(
      available: true,
      streamFactory: (_, __) => Stream.value('오전 7시 40분 출발이에요.'),
    );
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: _FakeShuttleRepository(),
      ),
    );
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
    await tester.pumpAndSettle();

    await vm.sendMessage('셔틀 시간표좀');
    await tester.pumpAndSettle();

    // 역질문은 입력창 위에 뜨고, 채팅에는 본문 없이 생각 과정만 남는다.
    expect(find.text('아산캠퍼스에서 어디로 가세요?'), findsOneWidget);
    expect(vm.messages.length, 2);
    expect(vm.messages.last.text, isEmpty);
    expect(vm.messages.last.steps.last.isClarification, isTrue);
    expect(vm.pendingClarification.value?.question, '아산캠퍼스에서 어디로 가세요?');
    expect(client.receivedPrompts, isEmpty);

    await tester.tap(find.text('천안역'));
    await tester.pumpAndSettle();

    expect(vm.pendingClarification.value, isNull);
    // A안: 사용자가 입력한 원래 말풍선은 그대로 유지하고, 전송 프롬프트에만 선택 조건을 결합한다.
    expect(vm.messages.first.text, '셔틀 시간표좀');
    expect(client.receivedPrompts.last, '셔틀 시간표좀\n(아산캠퍼스에서 천안역 가는 셔틀)');

    // 새 대화에서 복잡한 시간 조건이 포함된 질문도 원문을 그대로 보존하고 5시간 뒤 오프셋까지 계산된다.
    await vm.clearConversation();
    await tester.pumpAndSettle();
    await vm.sendMessage('나 5시간 뒤에 수업 끝나는데 그 이후 셔틀 있어?');
    await tester.pumpAndSettle();
    expect(vm.pendingClarification.value, isNotNull);
    await tester.tap(find.text('천안역'));
    await tester.pumpAndSettle();
    expect(
      vm.messages.any((m) => m.text == '나 5시간 뒤에 수업 끝나는데 그 이후 셔틀 있어?'),
      isTrue,
    );
    expect(
      client.receivedPrompts.last,
      contains('나 5시간 뒤에 수업 끝나는데 그 이후 셔틀 있어?\n(아산캠퍼스에서 천안역 가는 셔틀)'),
    );

    // 새 대화에서 역질문 창이 열려 있을 때 직접 '천캠'이라고 짧게 타이핑해도 원래 말풍선은 유지되고 선택 조건이 결합된다.
    await vm.clearConversation();
    await tester.pumpAndSettle();
    await vm.sendMessage('셔틀 시간표좀');
    await tester.pumpAndSettle();
    expect(vm.pendingClarification.value, isNotNull);
    await vm.sendMessage('천캠');
    expect(vm.pendingClarification.value, isNull);
    expect(client.receivedPrompts.last, '셔틀 시간표좀\n(아산캠퍼스에서 천안캠퍼스 가는 셔틀)');

    // 새 대화에서 닫기 버튼을 누르면 역질문 창과 미완료 질문 말풍선이 함께 정리된다.
    await vm.clearConversation();
    await tester.pumpAndSettle();
    final countBefore = vm.messages.length;
    await vm.sendMessage('셔틀 시간표좀');
    await tester.pumpAndSettle();
    expect(vm.messages.length, countBefore + 2);
    await tester.tap(find.byTooltip('닫기'));
    await tester.pumpAndSettle();
    expect(vm.pendingClarification.value, isNull);
    expect(vm.messages.length, countBefore);
  });

  test('get_shuttle은 destination 지정 시 별칭 매칭(아캠→KTX)과 카드 emit을 지원한다', () async {
    final cards = <AiInfoCard>[];
    final tools = buildHsroAiTools(
      shuttleRepository: _FakeShuttleRepository(),
      nowProvider: () => DateTime(2026, 12, 21, 6, 10),
      onCard: cards.add,
    );
    final shuttleTool = tools.firstWhere((t) => t.name == 'get_shuttle');
    final result =
        await shuttleTool.onCall({
              'origin': '아캠',
              'destination': 'KTX역',
              'afterTime': '오후 4시',
            })
            as Map<String, dynamic>;

    expect(result['matched'], isTrue);
    expect(result['matchingCount'], 1);
    final journeys = result['journeys'] as List;
    final first = journeys.first as Map;
    expect(first['departureTime'], '16:30');
    expect(first['arrivalTime'], '16:55');
    expect(first['durationMinutes'], 25);
    expect(cards.single, isA<AiShuttleJourneyCard>());
    final card = cards.single as AiShuttleJourneyCard;
    expect(card.origin, '아산캠퍼스');
    expect(card.destination, '천안아산역(KTX)');
    expect(card.journeys.single.departureTime, '16:30');
  });

  test('get_city_bus는 목적지(KTX)와 오후 시간 필터를 함께 적용한다', () async {
    final tools = buildHsroAiTools(
      busTimesLoader: () async => {
        '순환5_DOWN': {
          '출발지': '호서대학교 기점',
          '종점': '천안아산역',
          '시간표': ['07:00', '16:45'],
        },
        '1000_DOWN': {
          '출발지': '호서대학교 기점',
          '종점': '탕정면사무소 지중해마을',
          '시간표': ['07:30', '17:10'],
        },
        '810_DOWN': {
          '출발지': '호서대학교 기점',
          '종점': '아산고속버스터미널',
          '시간표': ['16:30'],
        },
      },
      nowProvider: () => DateTime(2026, 12, 21, 6, 10),
    );
    final busTool = tools.firstWhere((t) => t.name == 'get_city_bus');
    final result =
        await busTool.onCall({
              'campus': '아산',
              'destination': 'KTX',
              'afterTime': '16:00',
            })
            as Map<String, dynamic>;

    final upcoming = result['upcoming'] as List;
    expect(upcoming.length, 2);
    expect((upcoming[0] as Map)['routeName'], '순환5');
    expect((upcoming[0] as Map)['departureTime'], '16:45');
    expect((upcoming[1] as Map)['routeName'], '1000');
    expect((upcoming[1] as Map)['departureTime'], '17:10');
  });

  test('2턴이 누적되면 3번째 질문 전 자동으로 compact를 호출해 오래된 도구 기록을 정리한다', () async {
    final client = _FakeAiClient(available: true);
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: _FakeShuttleRepository(),
      ),
    );
    await vm.checkAvailability();

    await vm.sendMessage('첫 번째 질문');
    await vm.sendMessage('두 번째 질문');
    expect(client.compactSummaries, isEmpty);

    await vm.sendMessage('세 번째 질문');
    expect(client.compactSummaries.length, 1);
    expect(client.compactSummaries.single, contains('첫 번째 질문'));
    expect(client.compactSummaries.single, contains('두 번째 질문'));

    final lastAssistant = vm.messages.last;
    expect(
      lastAssistant.steps.any((s) => s.label == '이전 대화 메모리 정리 완료'),
      isTrue,
    );
  });

  test(
    'get_city_bus는 캠퍼스행(_UP) 요청 시 실시간 위치 모드로 동작하고, 시간표 조건 0건이면 빈 카드를 emit하지 않는다',
    () async {
      final cards = <AiInfoCard>[];
      var currentPrompt = '천안아산역에서 아캠 가는 시내버스 알려줘';
      final tools = buildHsroAiTools(
        busTimesLoader: () async => {
          '순환5_UP': {
            '출발지': '천안아산역',
            '종점': '호서대학교 종점 건너',
            '시간표': ['07:20', '16:30'],
          },
          '1000_UP': {
            '출발지': '탕정면사무소 지중해마을',
            '종점': '호서대학교종점 건너',
            '시간표': ['07:00', '16:00'],
          },
          '810_UP': {
            '출발지': '아산시외버스터미널(환승정류장)',
            '종점': '호서대학교종점 건너',
            '시간표': ['08:40'],
          },
        },
        cityBusLiveFetcher: () async => {
          '순환5_UP': [
            Bus(
              vehicleNo: '충남70자1001',
              latitude: 0,
              longitude: 0,
              stationName: '천안아산역',
              nodeOrd: 1,
            ),
          ],
          '1000_UP': [
            // 아산역 건너(index 2, nodeOrd 18) 전인 불당중흥2차프라디움(index 0, nodeOrd 15) -> 2정거장 전 (15->17->18 결번 무시)
            Bus(
              vehicleNo: '충남70자2001',
              latitude: 0,
              longitude: 0,
              stationName: '불당중흥2차프라디움',
              nodeOrd: 15,
            ),
            // 이미 아산역 건너를 지나친 버스는 제외되어야 한다.
            Bus(
              vehicleNo: '충남70자2002',
              latitude: 0,
              longitude: 0,
              stationName: '한국표준협회',
              nodeOrd: 19,
            ),
          ],
        },
        cityBusStopsLoader: (routeKey) async {
          if (routeKey == '순환5_UP') {
            return const [
              CityBusStopInfo(name: '천안아산역', nodeOrd: 1),
              CityBusStopInfo(name: '패션1광장', nodeOrd: 2),
              CityBusStopInfo(name: '호서대학교종점 건너', nodeOrd: 42),
            ];
          }
          return const [
            CityBusStopInfo(name: '불당중흥2차프라디움', nodeOrd: 15),
            CityBusStopInfo(name: '호수공원', nodeOrd: 17),
            CityBusStopInfo(name: '아산역 건너', nodeOrd: 18),
            CityBusStopInfo(name: '한국표준협회', nodeOrd: 19),
            CityBusStopInfo(name: '호서대학교종점 건너', nodeOrd: 39),
          ];
        },
        nowProvider: () => DateTime(2026, 12, 21, 6, 10),
        onCard: cards.add,
        currentUserMessageProvider: () => currentPrompt,
      );
      final busTool = tools.firstWhere((t) => t.name == 'get_city_bus');

      // 모델이 origin/destination을 누락해도 원본 문장("천안아산역에서 아캠")으로 복원한다.
      final liveRes = await busTool.onCall({}) as Map<String, dynamic>;
      expect(liveRes['mode'], 'live_location');
      expect(liveRes['direction'], '캠퍼스행');
      expect(liveRes['liveCount'], 2);
      final liveBuses = liveRes['liveBuses'] as List;
      expect((liveBuses[0] as Map)['routeName'], '순환5');
      expect((liveBuses[0] as Map)['stopsUntilTarget'], 0);
      expect((liveBuses[1] as Map)['routeName'], '1000');
      expect((liveBuses[1] as Map)['stopsUntilTarget'], 2);
      expect((liveBuses[1] as Map)['status'], '아산역 건너까지 2정거장 전');

      // 카드에도 실시간 위치 모드와 정방향 헤더용 필드가 담긴다.
      final card = cards.single as AiCityBusCard;
      expect(card.locationMode, isTrue);
      expect(card.isHeadingToCampus, isTrue);
      expect(card.departureOrigin, '천안아산역');
      expect(card.livePositions.length, 2);

      // 명시적 시간표 질의("afterTime: 16:00")에서는 시간표 모드로 동작하고 first/last 방해 필드가 없다.
      currentPrompt = '천안아산역에서 아캠 가는 오후 4시 이후 시내버스';
      cards.clear();
      final timeRes =
          await busTool.onCall({
                'origin': '천안아산역',
                'destination': '아산캠퍼스',
                'afterTime': '16:00',
              })
              as Map<String, dynamic>;
      expect(timeRes.containsKey('firstDeparture'), isFalse);
      expect(timeRes.containsKey('lastDeparture'), isFalse);
      expect((timeRes['selected'] as Map)['routeName'], '순환5');
      expect((timeRes['selected'] as Map)['departureTime'], '16:30');
      expect(cards.length, 1);

      // 0건인 시간표 조건에서는 카드를 추가로 emit하지 않는다.
      cards.clear();
      currentPrompt = '천안아산역에서 아캠 가는 23:00 이후 시내버스';
      await busTool.onCall({
        'origin': '천안아산역',
        'destination': '아산캠퍼스',
        'afterTime': '23:00',
      });
      expect(cards, isEmpty);
    },
  );

  testWidgets('시내버스 실시간 위치 카드는 출발지→캠퍼스 헤더와 정거장 수를 표시하고 환각을 교정한다', (
    tester,
  ) async {
    const liveCard = AiCityBusCard(
      campus: '아산',
      departureOrigin: '천안아산역',
      destinationFilter: '아산캠퍼스',
      isHeadingToCampus: true,
      locationMode: true,
      referenceStopName: '아산역 건너',
      departures: [
        AiCityBusItem(
          routeName: '순환5',
          destination: '호서대학교 종점 건너',
          departureTime: '16:30',
          origin: '천안아산역',
          isTerminusDeparture: true,
        ),
      ],
      livePositions: [
        AiCityBusLiveItem(
          routeName: '1000',
          currentStation: '탕정역',
          statusLabel: '아산역 건너까지 4정거장 전',
          destination: '호서대학교종점 건너',
          targetStopName: '아산역 건너',
          stopsUntilTarget: 4,
        ),
      ],
      routeNote: '기점 출발 시간표만 제공돼 실시간 위치를 우선 표시해요.',
    );

    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: AiInfoCardView(card: liveCard, onReverseShuttle: (_) async {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('시내버스 실시간 · 아산역 건너 기준'), findsOneWidget);
    expect(find.text('천안아산역 → 아산캠퍼스'), findsOneWidget);
    expect(find.text('탕정역'), findsOneWidget);
    expect(find.text('4정거장 전'), findsOneWidget);
    expect(find.textContaining('기점(천안아산역) 다음 출발: 순환5 16:30'), findsOneWidget);

    // 검증기: 노선명과 현재 정류장이 모두 맞으면 유지한다.
    final ok = verifyAnswerAgainstCards(
      modelText: '지금 1000번 버스가 탕정역(4정거장 전)에 있어요.',
      cards: const [liveCard],
    );
    expect(ok.corrected, isFalse);

    // 노선 번호 누락 + "다음 정류장" 오출력(4정거장 전인데) 모두 교정한다.
    final missingRoute = verifyAnswerAgainstCards(
      modelText: '현재 위치는 탕정역이며, 다음 정류장은 아산역 건너입니다.',
      cards: const [liveCard],
    );
    expect(missingRoute.corrected, isTrue);
    expect(missingRoute.text, contains('1000번'));
    expect(missingRoute.text, contains('4정거장 전'));

    final bad = verifyAnswerAgainstCards(
      modelText: '오후 3시 12분에 출발하는 버스가 있어요.',
      cards: const [liveCard],
    );
    expect(bad.corrected, isTrue);
    expect(bad.text, contains('1000번'));
    expect(bad.text, contains('탕정역'));
  });

  test('시내버스 실시간 위치는 종점이 아닌 물어본 정류장(종합터미널·호서대(천안)) 기준으로 계산한다', () async {
    final cards = <AiInfoCard>[];
    var currentPrompt = '천안터미널 시내버스 위치좀';
    final tools = buildHsroAiTools(
      busTimesLoader: () async => {
        '24_UP': {
          '출발지': '동우아파트',
          '종점': '각원사 회차지',
          '시간표': ['16:10'],
        },
        '24_DOWN': {
          '출발지': '각원사 회차지',
          '종점': '동우아파트',
          '시간표': ['16:23'],
        },
        '81_UP': {
          '출발지': '차암2통',
          '종점': '각원사 회차지',
          '시간표': ['16:10'],
        },
        '81_DOWN': {
          '출발지': '각원사 회차지',
          '종점': '차암2통',
          '시간표': ['16:30'],
        },
      },
      cityBusLiveFetcher: () async => {
        '24_UP': [
          // 종합터미널(ord 20) 1정거장 전: 방죽안오거리(ord 19) -> 포함
          Bus(
            vehicleNo: '24U1',
            latitude: 0,
            longitude: 0,
            stationName: '방죽안오거리',
            nodeOrd: 19,
          ),
          // 종합터미널을 이미 지난 버스(호서대(천안), ord 24) -> 제외!
          Bus(
            vehicleNo: '24U2',
            latitude: 0,
            longitude: 0,
            stationName: '호서대(천안)',
            nodeOrd: 24,
          ),
        ],
        '81_UP': [
          Bus(
            vehicleNo: '81U1',
            latitude: 0,
            longitude: 0,
            stationName: '신부우방아파트',
            nodeOrd: 22,
          ),
        ],
        '24_DOWN': [
          // 호서대(천안)(ord 7) 5정거장 전: 각원사(ord 2) -> 캠퍼스 출발 시 포함
          Bus(
            vehicleNo: '24D1',
            latitude: 0,
            longitude: 0,
            stationName: '각원사',
            nodeOrd: 2,
          ),
          // 이미 호서대(천안)를 지난 버스(종합터미널, ord 12) -> 캠퍼스 출발 시 제외!
          Bus(
            vehicleNo: '24D2',
            latitude: 0,
            longitude: 0,
            stationName: '종합터미널',
            nodeOrd: 12,
          ),
        ],
        '81_DOWN': [
          // 이미 호서대(천안)(ord 4)를 한참 지난 에드워드(ord 28) -> 절대 나오면 안 됨!
          Bus(
            vehicleNo: '81D1',
            latitude: 0,
            longitude: 0,
            stationName: '에드워드',
            nodeOrd: 28,
          ),
        ],
      },
      cityBusStopsLoader: (routeKey) async {
        return switch (routeKey) {
          '24_UP' => const [
            CityBusStopInfo(name: '동우아파트', nodeOrd: 1),
            CityBusStopInfo(name: '방죽안오거리', nodeOrd: 19),
            CityBusStopInfo(name: '종합터미널', nodeOrd: 20),
            CityBusStopInfo(name: '호서대(천안)', nodeOrd: 24),
            CityBusStopInfo(name: '각원사회차지', nodeOrd: 30),
          ],
          '81_UP' => const [
            CityBusStopInfo(name: '차암2통', nodeOrd: 1),
            CityBusStopInfo(name: '신부우방아파트', nodeOrd: 22),
            CityBusStopInfo(name: '신부청광아파트', nodeOrd: 23),
            CityBusStopInfo(name: '종합터미널', nodeOrd: 24),
            CityBusStopInfo(name: '호서대(천안)', nodeOrd: 28),
            CityBusStopInfo(name: '각원사회차지', nodeOrd: 31),
          ],
          '24_DOWN' => const [
            CityBusStopInfo(name: '각원사회차지', nodeOrd: 1),
            CityBusStopInfo(name: '각원사', nodeOrd: 2),
            CityBusStopInfo(name: '신안25통', nodeOrd: 3),
            CityBusStopInfo(name: '안서코아루', nodeOrd: 4),
            CityBusStopInfo(name: '호서대(천안)', nodeOrd: 7),
            CityBusStopInfo(name: '종합터미널', nodeOrd: 12),
            CityBusStopInfo(name: '동우아파트', nodeOrd: 30),
          ],
          '81_DOWN' => const [
            CityBusStopInfo(name: '각원사회차지', nodeOrd: 1),
            CityBusStopInfo(name: '호서대(천안)', nodeOrd: 4),
            CityBusStopInfo(name: '고속터미널', nodeOrd: 9),
            CityBusStopInfo(name: '에드워드', nodeOrd: 28),
            CityBusStopInfo(name: '차암2통', nodeOrd: 30),
          ],
          _ => const [],
        };
      },
      nowProvider: () => DateTime(2026, 12, 21, 16, 20),
      onCard: cards.add,
      currentUserMessageProvider: () => currentPrompt,
    );
    final busTool = tools.firstWhere((t) => t.name == 'get_city_bus');

    // 1) "천안터미널 시내버스 위치좀" -> 모델이 destination:'천안터미널'로 넘겨도 종합터미널 기준 접근 버스만 표시!
    final termRes =
        await busTool.onCall({'campus': '천안', 'destination': '천안터미널'})
            as Map<String, dynamic>;
    expect(termRes['mode'], 'live_location');
    expect(termRes['referenceStop'], '종합터미널');
    final termBuses = termRes['liveBuses'] as List;
    expect(termBuses.length, 2);
    expect((termBuses[0] as Map)['routeName'], '24');
    expect((termBuses[0] as Map)['currentStation'], '방죽안오거리');
    expect((termBuses[0] as Map)['stopsUntilTarget'], 1);
    expect((termBuses[0] as Map)['status'], '종합터미널까지 1정거장 전');
    expect((termBuses[1] as Map)['routeName'], '81');
    expect((termBuses[1] as Map)['stopsUntilTarget'], 2);

    // 2) "천캠에서 천안터미널 가는 시내버스 위치" -> 호서대(천안) 기준 접근 버스(각원사)만 표시, 에드워드·종합터미널은 제외!
    currentPrompt = '천캠에서 천안터미널 가는 시내버스 위치';
    cards.clear();
    final downRes =
        await busTool.onCall({'campus': '천안', 'destination': '천안터미널'})
            as Map<String, dynamic>;
    expect(downRes['referenceStop'], '호서대(천안)');
    final downBuses = downRes['liveBuses'] as List;
    expect(downBuses.length, 1);
    expect((downBuses[0] as Map)['routeName'], '24');
    expect((downBuses[0] as Map)['currentStation'], '각원사');
    expect((downBuses[0] as Map)['targetStop'], '호서대(천안)');
    expect((downBuses[0] as Map)['stopsUntilTarget'], 3);

    // 3) 노선 번호 필터("81번 시내버스 위치") -> 81번만 조회
    currentPrompt = '천안터미널 81번 시내버스 위치';
    final r81Res =
        await busTool.onCall({'campus': '천안', 'destination': '천안터미널'})
            as Map<String, dynamic>;
    final r81Buses = r81Res['liveBuses'] as List;
    expect(r81Buses.length, 1);
    expect((r81Buses.single as Map)['routeName'], '81');
  });

  test('buildHsroTurnPrompt는 평소엔 원문을 유지하고 날짜·산술 조건은 계산된 값으로 붙인다', () {
    final plain = buildHsroTurnPrompt(
      '천안역 다음 지하철 알려줘',
      nowProvider: () => DateTime(2026, 12, 21, 6, 15),
    );
    expect(plain, '천안역 다음 지하철 알려줘');

    final withDate = buildHsroTurnPrompt(
      '내일 첫차 셔틀 몇 시야?',
      nowProvider: () => DateTime(2026, 12, 21, 6, 15),
    );
    expect(withDate, '내일 첫차 셔틀 몇 시야?\n(조회 날짜: 2026-12-22(화))');

    final withWeekday = buildHsroTurnPrompt(
      '토요일 천안아산역 가는 셔틀',
      nowProvider: () => DateTime(2026, 12, 21, 15, 46),
    );
    expect(withWeekday, '토요일 천안아산역 가는 셔틀\n(조회 날짜: 2026-12-26(토))');

    final withOffset = buildHsroTurnPrompt(
      '정류장까지 15분 걸리는데 천안역 가는 다음 차',
      nowProvider: () => DateTime(2026, 12, 21, 15, 46),
    );
    expect(withOffset, '정류장까지 15분 걸리는데 천안역 가는 다음 차\n(계산 기준: 16:01 이후 출발)');
  });

  test('get_subway는 천안아산역·KTX 요청을 아산역으로 변환하고 아산·천안 외 역은 안내한다', () async {
    final repo = _FakeSubwayRepository();
    final cards = <AiInfoCard>[];
    final suggestions = <AiSuggestion>[];
    final tools = buildHsroAiTools(
      subwayRepository: repo,
      nowProvider: () => DateTime(2026, 12, 21, 6, 10),
      onCard: cards.add,
      onSuggestions: suggestions.addAll,
    );
    final subwayTool = tools.firstWhere((t) => t.name == 'get_subway');

    for (final query in ['천안아산역', '천안아산', '천안아산역(KTX)', 'KTX역']) {
      cards.clear();
      final result =
          await subwayTool.onCall({'stationName': query})
              as Map<String, dynamic>;
      expect(result['station'], '아산');
      expect(result['note'], contains('아산역'));
      expect(cards.single, isA<AiSubwayCard>());
      expect((cards.single as AiSubwayCard).stationName, '아산');
    }

    expect(repo.requestedStations, ['아산', '아산', '아산', '아산']);
    expect(normalizeSubwayStationName('천안역'), '천안');

    // 아산·천안 외 역 요청 시 서버를 호출하지 않고 지원 역 선택 버튼을 제시한다.
    cards.clear();
    final unsupported =
        await subwayTool.onCall({'stationName': '배방역'}) as Map<String, dynamic>;
    expect(unsupported['supported'], isFalse);
    expect(cards, isEmpty);
    expect(repo.requestedStations.length, 4);
    expect(suggestions.map((s) => s.label).toList(), ['아산역 (천안아산)', '천안역']);
  });

  test('get_subway는 자정을 넘긴 열차를 그날 운행의 막차로 본다', () async {
    var now = DateTime(2026, 12, 21, 14);
    final cards = <AiInfoCard>[];
    final tool = buildHsroAiTools(
      subwayRepository: _FakeSubwayRepository(
        departureTimes: const ['00:01:00', '05:16:00', '18:00:00', '23:33:00'],
      ),
      nowProvider: () => now,
      onCard: cards.add,
    ).firstWhere((t) => t.name == 'get_subway');

    Future<List<AiSubwayTrainItem>> trains(
      DateTime at, [
      Map<String, dynamic> args = const {},
    ]) async {
      now = at;
      cards.clear();
      await tool.onCall({'stationName': '아산', ...args});
      return (cards.single as AiSubwayCard).trainsByDirection['상행']!;
    }

    List<String> times(List<AiSubwayTrainItem> items) =>
        items.map((t) => t.departureTime).toList();

    final afternoon = DateTime(2026, 12, 21, 14);
    expect(times(await trains(afternoon)), ['18:00', '23:33', '00:01']);
    // 시간을 말하지 않았을 때 모델이 채운 00:00은 지금 이후로 본다.
    expect(times(await trains(afternoon, {'afterTime': '00:00'})), [
      '18:00',
      '23:33',
      '00:01',
    ]);
    expect(times(await trains(afternoon, {'afterTime': '22:00'})), [
      '23:33',
      '00:01',
    ]);
    expect(
      times(
        await trains(afternoon, {'afterTime': '17:00', 'beforeTime': '23:40'}),
      ),
      ['18:00', '23:33'],
    );

    // 막차 전 밤에는 곧 올 열차로 보여 준다.
    final night = await trains(DateTime(2026, 12, 21, 23, 50));
    expect(times(night), ['00:01']);
    expect(night.single.minutesLeft, 11);

    // 자정 직후에는 오늘 새벽 열차가 먼저 나온다.
    expect(times(await trains(DateTime(2026, 12, 22))), [
      '00:01',
      '05:16',
      '18:00',
      '23:33',
    ]);
    expect(times(await trains(DateTime(2026, 12, 22, 0, 30))).first, '05:16');
  });

  testWidgets('정보 카드는 답변 텍스트 정리가 끝난 뒤에야 화면에 표시된다', (tester) async {
    final controller = StreamController<String>();
    late final _FakeAiClient client;
    client = _FakeAiClient(
      available: true,
      streamFactory: (_, __) => controller.stream,
    );
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: _FakeShuttleRepository(),
      ),
    );
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
    await tester.pump();

    unawaited(vm.sendMessage('아산캠퍼스에서 천안역 가는 셔틀 알려줘'));
    await tester.pump();

    // 1) 도구 실행 직후(아직 답변 정리 중)에는 카드가 먼저 뜨지 않는다.
    client.emitCard(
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
    await tester.pump();
    expect(find.text('아산캠퍼스 → 천안역'), findsNothing);

    // 2) 텍스트 스트리밍이 진행 중일 때도 카드가 먼저 뜨지 않는다.
    controller.add('오전 7시 40분에 출발하는 셔틀이 있어요.');
    await tester.pump();
    // 생각 과정이 접히는 동안에는 답변을 띄우지 않고, 그 뒤 짧게 흘려 채운다.
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('오전 7시'), findsNothing);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('오전 7시 40분에 출발하는 셔틀이 있어요.'), findsOneWidget);
    expect(find.text('아산캠퍼스 → 천안역'), findsNothing);

    // 3) 텍스트 스트리밍이 완료되면 그제야 카드가 표시된다.
    await controller.close();
    await tester.pumpAndSettle();
    expect(find.text('아산캠퍼스 → 천안역'), findsOneWidget);
  });

  test(
    'resolveKoreanDate와 parseShuttleConstraints가 요일·상대시각·도착마감을 정확히 계산한다',
    () {
      final monday = DateTime(2026, 12, 21, 13, 0); // 월요일 13:00

      // 요일 계산: 월요일 기준 토요일=12/26, 다음 주 수요일=12/30
      expect(resolveKoreanDate('토요일 셔틀', monday)?.dateStr, '2026-12-26');
      expect(resolveKoreanDate('이번 주 토요일', monday)?.dateStr, '2026-12-26');
      expect(resolveKoreanDate('다음 주 수요일', monday)?.dateStr, '2026-12-30');
      expect(resolveKoreanDate('모레 첫차', monday)?.dateStr, '2026-12-23');
      expect(resolveKoreanDate('1월 2일 셔틀', monday)?.dateStr, '2027-01-02');

      // 구어체 시각("2시 반", "세 시")
      expect(
        parseKoreanClock(monday, '2시 반', now: monday, inferCampusAmPm: true),
        DateTime(2026, 12, 21, 14, 30),
      );
      expect(
        parseKoreanClock(monday, '세 시', now: monday, inferCampusAmPm: true),
        DateTime(2026, 12, 21, 15, 0),
      );

      // "15분 걸리는데", "75분 수업 끝나고", "2시 수업 75분짜리 끝나고"
      final walk = parseShuttleConstraints('정류장까지 15분 걸리는데 다음 차 언제야?', monday);
      expect(walk.afterTime, '13:15');
      expect(walk.intent, ShuttleQueryIntent.next);

      final classEnd = parseShuttleConstraints('75분 수업 끝나고 천안역 가는 셔틀', monday);
      expect(classEnd.afterTime, '14:15');

      final scheduledClass = parseShuttleConstraints(
        '2시 수업 75분짜리 끝나고 천안아산역 가는 차',
        monday,
      );
      expect(scheduledClass.afterTime, '15:15');

      // 도착 마감("3시까지 도착", "2시 반 KTX 10분 전까지 도착")
      final arrive3 = parseShuttleConstraints(
        '3시까지 천안아산역 도착하려면 몇 시 차 타야 돼?',
        monday,
      );
      expect(arrive3.intent, ShuttleQueryIntent.arriveBy);
      expect(arrive3.arriveBy, '15:00');

      final ktxBuf = parseShuttleConstraints(
        '2시 반 KTX 타야 하는데 10분 전까지 도착하려면?',
        monday,
      );
      expect(ktxBuf.intent, ShuttleQueryIntent.arriveBy);
      expect(ktxBuf.arriveBy, '14:20');
    },
  );

  test('get_shuttle은 다음차에 첫차/막차를 숨기고, 도착마감 역산·요일 교차검증을 수행한다', () async {
    final repo = _FakeShuttleRepository();
    var currentPrompt = '천안아산역 가는 다음 셔틀 언제야?';
    final cards = <AiInfoCard>[];
    final tools = buildHsroAiTools(
      shuttleRepository: repo,
      nowProvider: () => DateTime(2026, 12, 21, 13, 0),
      onCard: cards.add,
      currentUserMessageProvider: () => currentPrompt,
    );
    final shuttleTool = tools.firstWhere((t) => t.name == 'get_shuttle');

    // 1) "다음 차" 요청: firstDeparture/lastDeparture 방해 필드가 없고 selected=14:20만 강조됨
    final nextRes =
        await shuttleTool.onCall({'origin': '아캠', 'destination': '천안아산역'})
            as Map<String, dynamic>;
    expect(nextRes.containsKey('firstDeparture'), isFalse);
    expect(nextRes.containsKey('lastDeparture'), isFalse);
    expect((nextRes['selected'] as Map)['departureTime'], '14:20');

    // 2) "3시까지 도착": 14:50(15:15 도착)은 제외되고 14:20(14:45 도착)이 1순위로 선택됨
    currentPrompt = '3시까지 천안아산역 도착하려면 몇 시 차 타야 돼?';
    cards.clear();
    final arriveRes =
        await shuttleTool.onCall({'origin': '아캠', 'destination': '천안아산역'})
            as Map<String, dynamic>;
    expect(arriveRes['intent'], 'arriveBy');
    expect(arriveRes['arriveBy'], '15:00');
    expect((arriveRes['selected'] as Map)['departureTime'], '14:20');
    expect((arriveRes['selected'] as Map)['arrivalTime'], '14:45');
    expect((cards.single as AiShuttleJourneyCard).arriveBy, '15:00');

    // 3) "막차": 막차 16:30 1건만 반환
    currentPrompt = '천안아산역 막차 몇 시야?';
    final lastRes =
        await shuttleTool.onCall({'origin': '아캠', 'destination': '천안아산역'})
            as Map<String, dynamic>;
    expect(lastRes['intent'], 'last');
    expect((lastRes['selected'] as Map)['departureTime'], '16:30');
    expect((lastRes['journeys'] as List).length, 1);

    // 4) 요일 교차 검증: 질문은 "토요일"인데 모델이 수요일(2026-12-23)을 넘겨도 토요일(2026-12-26)로 교정
    currentPrompt = '토요일 천안아산역 첫차 알려줘';
    repo.requestedJourneyDates.clear();
    final satRes =
        await shuttleTool.onCall({
              'origin': '아캠',
              'destination': '천안아산역',
              'date': '2026-12-23',
            })
            as Map<String, dynamic>;
    expect(repo.requestedJourneyDates.single, '2026-12-26');
    expect(satRes['intent'], 'first');
    expect((satRes['selected'] as Map)['departureTime'], '08:00');
  });

  test('운행이 없는 이유를 설명한 답변은 고정 문구로 덮어쓰지 않는다', () {
    const noShuttle = AiShuttleDeparturesCard(
      campus: '아산',
      dateLabel: '내일 · 12월 25일(금)',
      scheduleType: '방학',
      totalCount: 0,
      departures: [],
    );
    const noJourney = AiShuttleJourneyCard(
      origin: '아산캠퍼스',
      destination: '천안역',
      dateLabel: '내일 · 12월 25일(금)',
      scheduleType: '방학',
      totalCount: 0,
      journeys: [],
    );
    const noBus = AiCityBusCard(
      campus: '아산',
      departureOrigin: '아산캠퍼스',
      departures: [],
    );
    for (final card in <AiInfoCard>[noShuttle, noJourney, noBus]) {
      for (final answer in [
        '내일은 공휴일(크리스마스)이라서 셔틀버스가 운행하지 않아요.',
        '공휴일이라 안 다녀요.',
        '내일은 휴무예요.',
      ]) {
        final result = verifyAnswerAgainstCards(
          modelText: answer,
          cards: [card],
        );
        expect(result.corrected, isFalse, reason: answer);
        expect(result.text, answer);
      }
      // 운행이 없는데 다닌다고 하면 계속 고친다.
      for (final answer in ['네, 내일도 정상 운행해요.', '내일 9시에 출발해요.']) {
        expect(
          verifyAnswerAgainstCards(modelText: answer, cards: [card]).corrected,
          isTrue,
          reason: answer,
        );
      }
    }
  });

  test(
    'verifyAnswerAgainstCards는 정확한 LLM 답변은 유지하고 환각·불일치 시각은 카드 기준으로 교정한다',
    () {
      const card = AiShuttleJourneyCard(
        origin: '아산캠퍼스',
        destination: '천안역',
        dateLabel: '오늘 · 12월 21일(월)',
        scheduleType: '방학(월-금)',
        totalCount: 11,
        lastDeparture: '21:30',
        journeys: [
          AiShuttleJourneyItem(
            departureTime: '07:40',
            arrivalTime: '08:13',
            routeName: '천안역 방면',
            durationMinutes: 33,
          ),
          AiShuttleJourneyItem(
            departureTime: '09:00',
            arrivalTime: '09:33',
            routeName: '천안역 방면',
            durationMinutes: 33,
          ),
        ],
      );

      // 1) 자연스럽고 정확한 답변은 원문 유지
      final ok = verifyAnswerAgainstCards(
        modelText: '오전 7시 40분에 출발해서 8시 13분에 도착해요.',
        cards: const [card],
      );
      expect(ok.corrected, isFalse);
      expect(ok.text, '오전 7시 40분에 출발해서 8시 13분에 도착해요.');

      // 2) 조회 결과에 없는 환각 시각(07:25)은 자동 교정
      final hallucinated = verifyAnswerAgainstCards(
        modelText: '오전 7시 25분에 출발하는 셔틀을 타세요.',
        cards: const [card],
      );
      expect(hallucinated.corrected, isTrue);
      expect(hallucinated.text, contains('07:40'));
      expect(hallucinated.text, contains('08:13'));

      // 3) 다음 차(07:40) 대신 막차(21:30)를 말한 경우도 자동 교정
      final wrongLast = verifyAnswerAgainstCards(
        modelText: '21:30에 출발하는 셔틀이 있어요.',
        cards: const [card],
      );
      expect(wrongLast.corrected, isTrue);
      expect(wrongLast.text, contains('07:40'));

      // 4) 오전/오후를 반대로 말한 경우도 자동 교정
      final wrongAmPm = verifyAnswerAgainstCards(
        modelText: '오후 7시 40분에 출발해요.',
        cards: const [card],
      );
      expect(wrongAmPm.corrected, isTrue);
      expect(wrongAmPm.text, contains('07:40'));
    },
  );

  testWidgets('ViewModel은 모델이 환각 시각을 스트리밍해도 완료 시 카드 시각과 일치하도록 교정한다', (
    tester,
  ) async {
    late final _FakeAiClient client;
    client = _FakeAiClient(
      available: true,
      streamFactory: (_, __) => (() async* {
        client.emitCard(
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
              ),
            ],
          ),
        );
        yield '오전 7시 15분에 출발해요.'; // 카드(07:40)에 없는 환각 시각
      })(),
    );
    final vm = Get.put(AiChatViewModel(client: client));
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));

    await vm.sendMessage('아산캠퍼스에서 천안역 가는 셔틀 알려줘');
    await tester.pumpAndSettle();

    expect(find.textContaining('07:40'), findsWidgets);
    expect(find.textContaining('7시 15분'), findsNothing);
  });

  testWidgets('서버 답은 카드에 없는 열차 시각이 있어도 그대로 보여 주고, 기기 내 AI로 전환되면 검사한다', (
    tester,
  ) async {
    const answer = '10:00 셔틀을 타면 10:13에 도착하고, 11:06 KTX를 탈 수 있어요.';
    late final _FakeAiClient client;
    client = _FakeAiClient(
      available: true,
      fakeServerBacked: true,
      streamFactory: (prompt, onStep) => (() async* {
        if (prompt.contains('전환')) {
          onStep?.call(
            const AiThoughtStep(
              id: 'server_fallback',
              label: '기기 내 AI로 전환',
              status: AiThoughtStatus.done,
            ),
          );
        }
        client.emitCard(
          const AiShuttleJourneyCard(
            origin: '아산캠퍼스',
            destination: '천안아산역',
            dateLabel: '내일 · 12월 28일(월)',
            scheduleType: '방학(월-금)',
            totalCount: 11,
            journeys: [
              AiShuttleJourneyItem(
                departureTime: '10:00',
                arrivalTime: '10:13',
                routeName: '아캠 → 천캠',
                durationMinutes: 13,
              ),
            ],
          ),
        );
        yield answer;
      })(),
    );
    final vm = Get.put(AiChatViewModel(client: client));
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));

    await vm.sendMessage('내일 10시 셔틀 타면 몇 시 KTX 탈 수 있어?');
    await tester.pumpAndSettle();
    expect(vm.messages.last.text, answer);

    await vm.sendMessage('내일 10시 셔틀 타면 몇 시 KTX 탈 수 있어? 전환');
    await tester.pumpAndSettle();
    expect(vm.messages.last.text, isNot(contains('11:06')));
    expect(vm.messages.last.text, contains('10:00'));
  });

  testWidgets('서버가 이해한 조건이 생각 과정의 첫 단계에 남는다', (tester) async {
    const understood = '셔틀 · 내일 · 아산캠퍼스 → 천안역 · 막차';
    final client = _FakeAiClient(
      available: true,
      fakeServerBacked: true,
      streamFactory: (prompt, onStep) => (() async* {
        onStep?.call(
          const AiThoughtStep(
            id: 'analyze_intent',
            label: '질문 의도 파악 완료',
            detail: understood,
            elapsed: Duration(milliseconds: 420),
            status: AiThoughtStatus.done,
          ),
        );
        for (final status in [AiThoughtStatus.running, AiThoughtStatus.done]) {
          onStep?.call(
            AiThoughtStep(
              id: 'tool_1',
              label: '셔틀 시간표 확인',
              status: status,
              isTool: true,
            ),
          );
        }
        yield '내일 막차는 18:30에 출발해요.';
      })(),
    );
    final vm = Get.put(AiChatViewModel(client: client));
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));

    await vm.sendMessage('막차는?');
    await tester.pumpAndSettle();

    final steps = vm.messages.last.steps;
    expect(steps.map((s) => s.id).take(2), ['analyze_intent', 'tool_1']);
    expect(steps.first.detail, understood);
    expect(steps.first.elapsed, const Duration(milliseconds: 420));
    expect(steps.every((s) => s.status == AiThoughtStatus.done), isTrue);
  });

  testWidgets('열차 카드는 출발역별 열차와 갈아타는 여유·관광열차 안내를 보여 준다', (tester) async {
    Future<void> show(Map<String, dynamic> map) async {
      await tester.pumpWidget(
        GetMaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AiInfoCardView(
                card: parseServerAiInfoCard(map)!,
                onReverseShuttle: (_) async {},
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    }

    Map<String, dynamic> train(
      String departure,
      String arrival, {
      String destination = '서울',
      String kind = 'KTX',
      bool tourist = false,
      int? left,
      List<Map<String, String>>? laterStops,
    }) => {
      'departureTime': departure,
      'arrivalTime': arrival,
      'destination': destination,
      'kind': kind,
      'isTourist': tourist,
      if (left != null) 'minutesLeft': left,
      if (laterStops != null) 'laterStops': laterStops,
    };

    await show({
      'type': 'train',
      'trainType': '전체',
      'dateLabel': '오늘 · 12월 28일(월)',
      'destinations': ['서울', '용산'],
      'intent': 'next',
      'stations': [
        {
          'station': '천안아산',
          'trains': [
            train('17:00', '17:50', left: 30),
            train(
              '17:39',
              '18:16',
              destination: '용산',
              laterStops: [
                {'station': '서울', 'arrivalTime': '18:23'},
              ],
              left: 69,
            ),
            train('18:12', '18:56', left: 102),
          ],
        },
        {
          'station': '천안',
          'trains': [
            train('18:21', '19:27', destination: '용산', kind: '서해금빛열차', tourist: true),
          ],
        },
      ],
    });
    expect(find.text('기차 · 오늘 · 12월 28일(월)'), findsOneWidget);
    expect(find.text('서울·용산 가는 기차'), findsOneWidget);
    expect(find.text('천안아산역 출발'), findsOneWidget);
    expect(find.text('천안역 출발'), findsOneWidget);
    expect(find.text('서울 17:50 도착'), findsOneWidget);
    expect(find.text('용산 18:16 도착\n서울 18:23 도착'), findsOneWidget);
    expect(find.text('30분 뒤'), findsOneWidget);
    expect(find.textContaining('42분 뒤'), findsNothing);
    expect(find.text('관광열차'), findsOneWidget);
    expect(find.textContaining('서해금빛열차는 관광열차라'), findsOneWidget);
    expect(find.textContaining('코레일+ 앱에서 확인'), findsOneWidget);

    await show({
      'type': 'train',
      'trainType': 'KTX',
      'dateLabel': '내일 · 12월 28일(월)',
      'destinations': ['서울'],
      'intent': 'next',
      'shuttleArrival': '10:13',
      'transferMinutes': 5,
      'stations': [
        {
          'station': '천안아산',
          'trains': [train('11:06', '11:49')],
        },
      ],
    });
    expect(find.text('천안아산 → 서울'), findsOneWidget);
    expect(find.text('11:49 도착'), findsOneWidget);
    expect(find.text('KTX'), findsNothing);
    expect(find.textContaining('10:13에 도착해 5분 여유'), findsOneWidget);

    expect(parseServerAiInfoCard({'type': 'train', 'stations': []}), isNull);
  });

  testWidgets('열차 카드의 버튼은 기기에 맞는 스토어의 코레일 앱 페이지를 연다', (tester) async {
    const channel = MethodChannel('plugins.flutter.io/url_launcher');
    final messenger = tester.binding.defaultBinaryMessenger;
    final opened = <String>[];
    var succeeds = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'launch') {
        opened.add((call.arguments as Map)['url'] as String);
      }
      return succeeds;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: AiInfoCardView(
            card: const AiTrainCard(
              trainType: 'KTX',
              dateLabel: '오늘 · 12월 28일(월)',
              destinations: ['서울'],
              stations: [
                (
                  station: '천안아산',
                  trains: [
                    AiTrainItem(
                      departureTime: '17:00',
                      arrivalTime: '17:50',
                      destination: '서울',
                      kind: 'KTX',
                    ),
                  ],
                ),
              ],
            ),
            onReverseShuttle: (_) async {},
          ),
        ),
      ),
    );
    final button = find.text('스토어에서 코레일+ 열기');
    await tester.tap(button);
    await tester.pump();
    expect(
      opened.single,
      defaultTargetPlatform == TargetPlatform.iOS
          ? contains('id1000558562')
          : contains('com.korail.talk'),
    );

    succeeds = false;
    await tester.tap(button);
    await tester.pump();
    expect(find.textContaining('스토어를 열지 못했어요'), findsOneWidget);
  }, variant: const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android}));

  testWidgets('서버 AI에 보내는 기차 질문에는 앞 셔틀 카드의 경로를 붙이지 않는다', (tester) async {
    late final _FakeAiClient client;
    client = _FakeAiClient(
      available: true,
      fakeServerBacked: true,
      streamFactory: (_, __) => (() async* {
        client.emitCard(
          const AiShuttleJourneyCard(
            origin: '아산캠퍼스',
            destination: '천안역',
            dateLabel: '오늘 · 12월 28일(월)',
            scheduleType: '방학(월-금)',
            totalCount: 0,
            journeys: [],
          ),
        );
        yield '답변';
      })(),
    );
    final vm = Get.put(AiChatViewModel(client: client));
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));

    for (final (question, attached) in [
      ('셔틀 막차', false),
      ('서울 가는 기차 언제 있어?', false),
      ('첫차는 언제야?', true),
    ]) {
      await vm.sendMessage(question);
      await tester.pumpAndSettle();
      expect(
        client.receivedPrompts.last.contains('천안역 가는 셔틀'),
        attached,
        reason: question,
      );
    }
  });

  test('detectAiToolDomains는 실시간 도메인을 구분하고 일반 인사·날짜 오인식을 피한다', () {
    expect(detectAiToolDomains('안녕하세요'), isEmpty);
    expect(detectAiToolDomains('고마워'), isEmpty);
    expect(detectAiToolDomains('너 뭐 할 수 있어?'), isEmpty);

    expect(detectAiToolDomains('아산캠퍼스에서 천안아산역 가는 다음 셔틀'), [
      AiToolDomain.shuttle,
    ]);
    expect(detectAiToolDomains('12월 24일 천안역 가는 셔틀 알려줘'), [
      AiToolDomain.shuttle,
    ]);
    expect(detectAiToolDomains('정류장까지 15분 걸리는데 천안역 가는 다음 차'), [
      AiToolDomain.shuttle,
    ]);
    expect(detectAiToolDomains('천안터미널 81번 위치좀'), [AiToolDomain.cityBus]);
    expect(detectAiToolDomains('천안아산역 1호선 상행 시간표'), [AiToolDomain.subway]);
    expect(detectAiToolDomains('오늘 아산캠퍼스 비 와?'), [AiToolDomain.weather]);
    expect(detectAiToolDomains('방학 셔틀 공지 알려줘'), [AiToolDomain.notices]);
    expect(detectAiToolDomains('천안역 가는 셔틀이랑 오늘 날씨 알려줘'), [
      AiToolDomain.shuttle,
      AiToolDomain.weather,
    ]);

    final shuttleArgs = inferShuttleFallbackArgs('아산캠퍼스에서 오후 4시 이후 천안역 가는 셔틀');
    expect(shuttleArgs['origin'], '아산캠퍼스');
    expect(shuttleArgs['destination'], '천안역');
  });

  testWidgets('모델이 도구 호출 없이 환각 답변을 뱉어도 스트리밍을 숨기고 직접 조회해 복구한다', (tester) async {
    final controller = StreamController<String>();
    final client = _FakeAiClient(
      available: true,
      streamFactory: (_, __) => controller.stream,
    );
    final subwayRepo = _FakeSubwayRepository();
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: _FakeShuttleRepository(),
        subwayRepository: subwayRepo,
        nowProvider: () => DateTime(2026, 12, 21, 13, 0),
      ),
    );
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
    await tester.pump();

    // 1) 셔틀 질문에서 모델이 도구 호출 없이 환각 시각을 스트리밍
    unawaited(vm.sendMessage('아산캠퍼스에서 천안아산역 가는 다음 셔틀 알려줘'));
    await tester.pump();

    controller.add('오전 9시 55분에 출발하는 셔틀이 있어요.');
    await tester.pump();

    // 스트리밍 게이팅: 도구 호출 전 환각 문장은 화면에 단 1프레임도 노출되지 않는다.
    expect(find.textContaining('9시 55분'), findsNothing);
    expect(vm.messages.last.isThinking, isTrue);

    await controller.close();
    await tester.pumpAndSettle();

    // 완료 후 Dart가 get_shuttle을 직접 실행해 실제 14:20 결과와 카드로 복구한다.
    expect(find.textContaining('9시 55분'), findsNothing);
    expect(find.textContaining('14:20'), findsWidgets);
    expect(find.text('아산캠퍼스 → 천안아산역(KTX)'), findsOneWidget);
    expect(vm.messages.last.cards.single, isA<AiShuttleJourneyCard>());
    expect(
      vm.messages.last.steps.any(
        (s) => s.debugOutput?.contains('도구 미호출 감지 → 직접 조회 복구') ?? false,
      ),
      isTrue,
    );

    // 2) 일반 인사는 게이팅 없이 즉시 스트리밍된다.
    final chatController = StreamController<String>();
    final chatClient = _FakeAiClient(
      available: true,
      streamFactory: (_, __) => chatController.stream,
    );
    final chatVm = AiChatViewModel(
      client: chatClient,
      shuttleRepository: _FakeShuttleRepository(),
      subwayRepository: subwayRepo,
      nowProvider: () => DateTime(2026, 12, 21, 6, 10),
    );
    await chatVm.checkAvailability();

    unawaited(chatVm.sendMessage('안녕하세요'));
    await tester.pump();
    chatController.add('안녕하세요! 무엇을 도와드릴까요?');
    await tester.pump();
    expect(chatVm.messages.last.text, '안녕하세요! 무엇을 도와드릴까요?');
    expect(chatVm.messages.last.isThinking, isFalse);
    await chatController.close();

    // 3) 지하철 질문 미호출 시에도 get_subway로 직접 복구한다.
    final subClient = _FakeAiClient(
      available: true,
      streamFactory: (_, __) => Stream.value('1호선은 10분마다 있어요.'),
    );
    final subVm = AiChatViewModel(
      client: subClient,
      subwayRepository: subwayRepo,
      nowProvider: () => DateTime(2026, 12, 21, 6, 10),
    );
    await subVm.checkAvailability();

    await subVm.sendMessage('천안아산역 1호선 상행 시간표 알려줘');
    expect(subwayRepo.requestedStations, ['아산']);
    expect(subVm.messages.last.cards.single, isA<AiSubwayCard>());
    expect(subVm.messages.last.text, contains('06:45'));
    expect(subVm.messages.last.text, isNot(contains('10분마다')));
  });

  test(
    'resolveNearbyAiPlace와 applyNearbyOriginIfNeeded는 반경 2km 내에서만 안전하게 동작한다',
    () {
      // 1) 천안아산역(KTX) 근처 (~100m)
      final nearKtx = resolveNearbyAiPlace(
        latitude: 36.7950,
        longitude: 127.1044,
      );
      expect(nearKtx, isNotNull);
      expect(nearKtx!.label, '천안아산역');
      expect(nearKtx.campus, '아산');
      expect(nearKtx.supportsCityBus, isTrue);

      // 2) 반경 2km 밖(서울)에서는 null 반환
      final inSeoul = resolveNearbyAiPlace(
        latitude: 37.5665,
        longitude: 126.9780,
      );
      expect(inSeoul, isNull);

      // 3) 위치 맞춤 추천 질문
      final ktxPrompts = buildLocationAwareQuickPrompts(nearKtx);
      expect(ktxPrompts.first, '천안아산역에서 아산캠퍼스 가는 다음 셔틀 알려줘');
      expect(buildLocationAwareQuickPrompts(null).first, '곧 출발하는 셔틀 알려줘');

      // 4) 목적지만 있는 질문은 현재 정류장 자동 대입, 이미 출발지가 있거나 같은 장소면 유지
      final rewritten = applyNearbyOriginIfNeeded('아캠 가는 셔틀 알려줘', nearKtx);
      expect(rewritten?.rewrittenPrompt, '천안아산역에서 아캠 가는 셔틀 알려줘');
      expect(applyNearbyOriginIfNeeded('천안역에서 아캠 가는 셔틀', nearKtx), isNull);
      expect(applyNearbyOriginIfNeeded('천안아산역 가는 셔틀', nearKtx), isNull);
      expect(applyNearbyOriginIfNeeded('아캠 가는 셔틀 알려줘', null), isNull);
    },
  );

  testWidgets('현재 위치 반경 내에서는 추천 질문과 역질문 출발지가 자동 반영되고 1탭으로 전환된다', (
    tester,
  ) async {
    final client = _FakeAiClient(available: true);
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: _FakeShuttleRepository(),
        positionProvider: () async => (latitude: 36.7945, longitude: 127.1044),
      ),
    );
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
    await tester.pumpAndSettle();

    // 1) 천안아산역을 현재 위치로 잡고 맞춤 추천 질문을 만든다. (첫 화면에는 띄우지 않는다)
    expect(vm.nearbyPlace.value?.badgeText, contains('천안아산역'));
    expect(vm.quickPrompts, contains('천안아산역에서 아산캠퍼스 가는 다음 셔틀 알려줘'));

    // 2) 모호한 질문 시 천안아산역 출발로 역질문이 뜨고, 1탭으로 아산캠퍼스 출발로 전환된다.
    await vm.sendMessage('셔틀 시간표좀');
    await tester.pumpAndSettle();
    expect(find.text('천안아산역에서 어디로 가세요?'), findsOneWidget);
    expect(find.text('아산캠퍼스로 변경'), findsOneWidget);

    await tester.tap(find.text('아산캠퍼스로 변경'));
    await tester.pumpAndSettle();
    expect(find.text('아산캠퍼스에서 어디로 가세요?'), findsOneWidget);
    expect(find.text('현재 위치(천안아산역)'), findsOneWidget);

    // 닫고 목적지만 있는 질문("아캠 가는 셔틀 알려줘")을 보내면 천안아산역이 자동 대입된다.
    await tester.tap(find.byTooltip('닫기'));
    await tester.pumpAndSettle();

    await vm.sendMessage('아캠 가는 셔틀 알려줘');
    await tester.pumpAndSettle();
    expect(client.receivedPrompts.last, '천안아산역에서 아캠 가는 셔틀 알려줘');
  });

  testWidgets('디버그 위치 시트에서 프리셋을 고르면 현재 위치와 추천 질문이 즉시 바뀐다', (tester) async {
    final client = _FakeAiClient(available: true);
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: _FakeShuttleRepository(),
      ),
    );
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
    await tester.pumpAndSettle();

    expect(find.byTooltip('디버그 위치 설정'), findsOneWidget);
    expect(vm.quickPrompts, contains('곧 출발하는 셔틀 알려줘'));

    await tester.tap(find.byTooltip('디버그 위치 설정'));
    await tester.pumpAndSettle();
    expect(find.text('디버그 위치 설정'), findsOneWidget);

    // 천안터미널 프리셋 선택 → 즉시 현재 위치와 추천 질문이 바뀐다.
    await tester.ensureVisible(find.text('천안터미널'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('천안터미널'));
    await tester.pumpAndSettle();
    expect(vm.debugLocationLabel.value, '천안터미널');
    expect(vm.nearbyPlace.value?.badgeText, contains('천안터미널'));
    expect(vm.quickPrompts, contains('천안터미널에서 천안캠퍼스 가는 시내버스 위치 알려줘'));

    // 서울역(반경 2km 밖) 선택 → nearbyPlace는 null로 돌아가고 기본 추천 질문을 쓴다.
    await tester.tap(find.byTooltip('디버그 위치 설정'));
    await tester.pumpAndSettle();
    final seoulFinder = find.text('서울역 (반경 2km 밖)');
    await tester.scrollUntilVisible(
      seoulFinder,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(seoulFinder);
    await tester.pumpAndSettle();
    expect(vm.nearbyPlace.value, isNull);
    expect(vm.quickPrompts, contains('곧 출발하는 셔틀 알려줘'));
  });

  testWidgets('디버그 뷰는 전체 입력 프롬프트·전체 출력·입출력 토큰 수를 표시한다', (tester) async {
    final client = _FakeAiClient(
      available: true,
      fakeSystemInstructions: '너는 호통 AI야.',
      fakeToolsSchema: 'get_shuttle: 셔틀 시간표 조회',
      fakeTokenLimit: 4096,
      fakeExactTokens: true,
    );
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: _FakeShuttleRepository(),
      ),
    );
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
    await tester.pumpAndSettle();

    await vm.sendMessage('아산캠퍼스에서 천안역 가는 다음 셔틀 알려줘');
    await tester.pumpAndSettle();

    final lastMsg = vm.messages.last;
    final analyzeStep = lastMsg.steps.firstWhere(
      (s) => s.id == 'analyze_intent',
    );
    expect(analyzeStep.debugInput, contains('=== USER TURN PROMPT ==='));
    expect(analyzeStep.debugOutput, contains('모델 도구 호출 결정'));

    final composeStep = lastMsg.steps.firstWhere(
      (s) => s.id == 'compose_answer',
    );
    expect(composeStep.debugInput, contains('=== SYSTEM INSTRUCTION ==='));
    expect(composeStep.debugInput, contains('너는 호통 AI야.'));
    expect(composeStep.debugInput, contains('=== REGISTERED TOOLS ==='));
    expect(composeStep.debugInput, contains('get_shuttle: 셔틀 시간표 조회'));
    expect(composeStep.debugInput, contains('=== USER TURN PROMPT ==='));
    expect(composeStep.debugInput, contains('아산캠퍼스에서 천안역 가는 다음 셔틀 알려줘'));
    expect(composeStep.debugInput, contains('=== TOOL CALLS & RESULTS ==='));
    expect(composeStep.debugOutput, contains('07:40'));
    expect(composeStep.tokenUsage, isNotNull);
    expect(composeStep.tokenUsage!.isExact, isTrue);
    expect(composeStep.tokenUsage!.tokenLimit, 4096);
    expect(composeStep.tokenUsage!.inputTokens, greaterThan(0));
    expect(composeStep.tokenUsage!.outputTokens, greaterThan(0));

    // 생각 과정 펼치기 → 컴팩트 토큰 배지 확인 → 답변 정리 단계 탭 → 전체 프롬프트/출력/토큰 요약 확인
    await tester.tap(find.textContaining('앱 정보 1건 확인').last);
    await tester.pumpAndSettle();
    expect(find.text(composeStep.tokenUsage!.formatCompact()), findsOneWidget);

    await tester.tap(find.text('답변 정리 완료'));
    await tester.pumpAndSettle();
    expect(find.text('DEBUG PROMPT / OUTPUT'), findsOneWidget);
    expect(find.text(composeStep.tokenUsage!.formatSummary()), findsOneWidget);
    expect(find.textContaining('[FULL INPUT PROMPT]'), findsOneWidget);
    expect(find.textContaining('[FULL OUTPUT]'), findsOneWidget);
  });

  test('ServerHsroAiClient는 위치 좌표 없이 요청하고 카드·실측 토큰을 파싱한다', () async {
    Map<String, dynamic>? capturedBody;
    String? capturedInstallId;

    final mockHttp = http_testing.MockClient((request) async {
      if (request.url.path == '/api/app-config') {
        return http.Response(
          jsonEncode({'taxi_enabled': false, 'ai_enabled': true}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (request.url.path == '/api/ai/chat/stream') {
        capturedInstallId = request.headers['X-Install-Id'];
        capturedBody =
            jsonDecode(utf8.decode(request.bodyBytes)) as Map<String, dynamic>;
        final sseBody = [
          'event: step',
          'data: ${jsonEncode({'id': 'tool_1', 'label': '셔틀 시간표 확인 중', 'status': 'running', 'is_tool': true})}',
          '',
          'event: card',
          'data: ${jsonEncode({
            'type': 'shuttle_journey',
            'origin': '아산캠퍼스',
            'destination': '천안역',
            'dateLabel': '오늘 · 12월 24일(목)',
            'scheduleType': '방학',
            'totalCount': 5,
            'journeys': [
              {'departureTime': '14:20', 'arrivalTime': '14:45', 'routeName': '천안역 방면', 'durationMinutes': 25, 'minutesLeft': 15},
            ],
          })}',
          '',
          'event: step',
          'data: ${jsonEncode({'id': 'tool_1', 'label': '셔틀 시간표 확인', 'status': 'done', 'elapsed_ms': 12, 'is_tool': true})}',
          '',
          'event: delta',
          'data: ${jsonEncode({'text': '아산캠퍼스에서 천안역 가는 '})}',
          '',
          'event: delta',
          'data: ${jsonEncode({'text': '다음 셔틀은 14:20 출발이에요.'})}',
          '',
          'event: done',
          'data: ${jsonEncode({
            'text': '아산캠퍼스에서 천안역 가는 다음 셔틀은 14:20 출발이에요.',
            'corrected': false,
            'usage': {'input_tokens': 780, 'cached_input_tokens': 200, 'output_tokens': 42, 'total_tokens': 822, 'estimated_cost_krw': 0.35, 'cache_hit': false, 'model': 'gemini-3.1-flash-lite'},
            'quota': {'daily_limit': 30, 'daily_used': 1, 'daily_remaining': 29},
            'fallback_hint': 'none',
          })}',
          '',
        ].join('\n');
        return http.Response.bytes(
          utf8.encode(sseBody),
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        );
      }
      return http.Response('not found', 404);
    });

    final appConfig = AppConfigRepository(
      client: mockHttp,
      baseUrl: 'http://127.0.0.1:8000',
    );
    final serverClient = ServerHsroAiClient(
      httpClient: mockHttp,
      appConfigRepository: appConfig,
      baseUrl: 'http://127.0.0.1:8000',
      installIdProvider: () async => 'test-install-uuid',
      campusProvider: () => '아산',
    );

    expect(await serverClient.isAvailable(), isTrue);

    final cards = <AiInfoCard>[];
    final steps = <AiThoughtStep>[];
    await serverClient.initialize(onCard: cards.add, onStep: steps.add);
    final text = await serverClient.generateStream('천안역 다음 셔틀 알려줘').join();

    expect(capturedInstallId, 'test-install-uuid');
    expect(capturedBody, isNotNull);
    expect(capturedBody!.containsKey('location'), isFalse);
    expect(capturedBody!.containsKey('latitude'), isFalse);
    expect(capturedBody!.containsKey('longitude'), isFalse);
    expect(text, contains('14:20'));
    expect(cards.single, isA<AiShuttleJourneyCard>());
    expect(steps.any((s) => s.status == AiThoughtStatus.running), isTrue);
    expect(steps.last.isTool, isTrue);
    expect(steps.last.status, AiThoughtStatus.done);

    final usage = serverClient.consumeLastTurnUsage();
    expect(usage, isNotNull);
    expect(usage!.isExact, isTrue);
    expect(usage.inputTokens, 780);
    expect(usage.outputTokens, 42);
    expect(usage.formatSummary(), contains('약 0.35원'));
  });

  test('HybridHsroAiClient는 서버 예산 초과(429) 시 온디바이스 3B로 자동 폴백한다', () async {
    final mockHttp = http_testing.MockClient((request) async {
      if (request.url.path == '/api/app-config') {
        return http.Response(
          jsonEncode({'taxi_enabled': false, 'ai_enabled': true}),
          200,
        );
      }
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'detail': {
              'code': 'monthly_budget_exceeded',
              'message': '이번 달 호통 AI 사용 한도에 도달했어요.',
              'fallback_hint': 'on_device',
            },
          }),
        ),
        429,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    final serverClient = ServerHsroAiClient(
      httpClient: mockHttp,
      appConfigRepository: AppConfigRepository(
        client: mockHttp,
        baseUrl: 'http://127.0.0.1:8000',
      ),
      baseUrl: 'http://127.0.0.1:8000',
      installIdProvider: () async => 'dev-hybrid',
      campusProvider: () => '아산',
    );
    final onDevice = _FakeAiClient(
      available: true,
      streamFactory: (_, __) => Stream.value('온디바이스 3B 폴백 응답이에요.'),
    );
    final hybrid = HybridHsroAiClient(
      serverClient: serverClient,
      onDeviceClient: onDevice,
    );

    expect(await hybrid.isAvailable(), isTrue);
    final steps = <AiThoughtStep>[];
    await hybrid.initialize(onStep: steps.add);

    final output = await hybrid.generateStream('안녕').join();
    expect(output, '온디바이스 3B 폴백 응답이에요.');
    expect(steps.any((s) => s.id == 'server_fallback'), isTrue);
  });

  testWidgets('카드 없는 안내 답변도 서버가 고친 본문으로 바꿔 보여 준다', (tester) async {
    var corrected = true;
    final mockHttp = http_testing.MockClient((request) async {
      if (request.url.path == '/api/app-config') {
        return http.Response(
          jsonEncode({'taxi_enabled': false, 'ai_enabled': true}),
          200,
        );
      }
      final sseBody = [
        'event: delta',
        'data: ${jsonEncode({'text': '셔틀 요금은 1,500원이에요.'})}',
        '',
        'event: done',
        'data: ${jsonEncode({'text': '모든 노선 요금은 1,300원입니다.', 'corrected': corrected})}',
        '',
      ].join('\n');
      return http.Response.bytes(
        utf8.encode(sseBody),
        200,
        headers: {'content-type': 'text/event-stream; charset=utf-8'},
      );
    });
    final vm = Get.put(
      AiChatViewModel(
        client: HybridHsroAiClient(
          serverClient: ServerHsroAiClient(
            httpClient: mockHttp,
            appConfigRepository: AppConfigRepository(
              client: mockHttp,
              baseUrl: 'http://127.0.0.1:8000',
            ),
            baseUrl: 'http://127.0.0.1:8000',
            installIdProvider: () async => 'test-install-uuid',
            campusProvider: () => '아산',
          ),
          onDeviceClient: _FakeAiClient(available: false),
        ),
        shuttleRepository: _FakeShuttleRepository(),
      ),
    );
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
    await tester.pumpAndSettle();

    await vm.sendMessage('셔틀 요금 얼마야?');
    await tester.pumpAndSettle();
    expect(vm.messages.last.text, '모든 노선 요금은 1,300원입니다.');

    // 교정하지 않은 턴에는 스트리밍한 본문을 그대로 두고, 이전 교정문이 남지 않는다.
    corrected = false;
    await vm.sendMessage('셔틀 요금 다시 알려줘');
    await tester.pumpAndSettle();
    expect(vm.messages.last.text, '셔틀 요금은 1,500원이에요.');
  });

  testWidgets('직전 3턴 내 같은 도메인 카드가 있으면 후속 질문에서 역질문을 생략하고 경로 문맥을 이어받는다', (
    tester,
  ) async {
    final serverFake = _FakeAiClient(available: true, fakeServerBacked: true);
    final vm = Get.put(
      AiChatViewModel(
        client: serverFake,
        shuttleRepository: _FakeShuttleRepository(),
      ),
    );
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
    await tester.pumpAndSettle();

    // 1턴: 서버 AI는 목적지 없는 첫 셔틀 질문에도 되묻지 않고 바로 답한다 -> 아산캠퍼스→천안역 카드 생성
    await vm.sendMessage('곧 출발하는 셔틀 알려줘');
    await tester.pumpAndSettle();
    expect(serverFake.receivedPrompts, ['곧 출발하는 셔틀 알려줘']);
    expect(vm.pendingClarification.value, isNull);
    expect(find.text('아산캠퍼스 → 천안역'), findsOneWidget);

    // 2턴: 목적지 없이 4시 이후 셔틀을 물어보면 역질문 없이 원래 말풍선 유지 + 직전 경로 자동 결합
    await vm.sendMessage('나 수업이 4시에 끝나는데 그 이후에도 셔틀 있어?');
    await tester.pumpAndSettle();
    expect(vm.pendingClarification.value, isNull);
    expect(
      vm.messages.any((m) => m.text == '나 수업이 4시에 끝나는데 그 이후에도 셔틀 있어?'),
      isTrue,
    );
    expect(
      serverFake.receivedPrompts.last,
      '나 수업이 4시에 끝나는데 그 이후에도 셔틀 있어?\n(아산캠퍼스에서 천안역 가는 셔틀)',
    );
    expect(serverFake.lastSyncedHistory.length, lessThanOrEqualTo(6));

    // 3턴: "셔틀" 단어조차 생략한 순수 후속 질문("수업이 4시에 끝나는데 그 이후는?")도 직전 경로를 그대로 이어받는다.
    await vm.sendMessage('수업이 4시에 끝나는데 그 이후는?');
    await tester.pumpAndSettle();
    expect(vm.pendingClarification.value, isNull);
    expect(
      serverFake.receivedPrompts.last,
      '수업이 4시에 끝나는데 그 이후는?\n(아산캠퍼스에서 천안역 가는 셔틀)',
    );

    // 반대로 돌아오는 질문에는 직전 구간을 반전(도착지→출발지)해 자연스럽게 이어받는다.
    await vm.sendMessage('반대로 돌아오는 건?');
    await tester.pumpAndSettle();
    expect(serverFake.receivedPrompts.last, '반대로 돌아오는 건?\n(천안역에서 아산캠퍼스 가는 셔틀)');
    expect(serverFake.lastSyncedRecentContext, contains('셔틀 아산캠퍼스→천안역'));

    // 단독 새 주제(지하철)는 되묻지 않고 설정에서 고른 기본 역으로 바로 묻는다.
    await vm.sendMessage('지하철 시간표좀');
    await tester.pumpAndSettle();
    expect(vm.pendingClarification.value, isNull);
    expect(serverFake.receivedPrompts.last, '지하철 시간표좀\n(아산역 1호선 지하철)');

    // 반대로 "내려서 지하철은?" 같은 교차 도메인 연결 질문은 직전 목적지(천안역)를 이어받는다.
    await vm.sendMessage('내려서 지하철은?');
    await tester.pumpAndSettle();
    expect(vm.pendingClarification.value, isNull);
    expect(serverFake.receivedPrompts.last, '내려서 지하철은?\n(천안역 1호선 지하철)');
  });

  testWidgets('서버 AI 모드에서는 상단 우측에 남은 일일 호출 한도 배지가 표시되고 호출 후 갱신된다', (
    tester,
  ) async {
    final mockHttp = http_testing.MockClient((request) async {
      if (request.url.path == '/api/app-config') {
        return http.Response(
          jsonEncode({'taxi_enabled': false, 'ai_enabled': true}),
          200,
        );
      }
      if (request.url.path == '/api/ai/quota') {
        return http.Response(
          jsonEncode({
            'daily_limit': 30,
            'daily_used': 2,
            'daily_remaining': 28,
          }),
          200,
        );
      }
      if (request.url.path == '/api/ai/chat' ||
          request.url.path == '/api/ai/chat/stream') {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'text': '안녕하세요!',
              'cards': [],
              'steps': [],
              'usage': {
                'input_tokens': 120,
                'output_tokens': 15,
                'total_tokens': 135,
                'estimated_cost_krw': 0.08,
                'cache_hit': false,
                'model': 'gemini-3.1-flash-lite',
              },
              'quota': {
                'daily_limit': 30,
                'daily_used': 3,
                'daily_remaining': 27,
              },
              'fallback_hint': 'none',
            }),
          ),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('not found', 404);
    });

    final serverClient = ServerHsroAiClient(
      httpClient: mockHttp,
      appConfigRepository: AppConfigRepository(
        client: mockHttp,
        baseUrl: 'http://127.0.0.1:8000',
      ),
      baseUrl: 'http://127.0.0.1:8000',
      installIdProvider: () async => 'dev-quota-ui',
      campusProvider: () => '아산',
    );
    final vm = Get.put(
      AiChatViewModel(
        client: serverClient,
        shuttleRepository: _FakeShuttleRepository(),
      ),
    );
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
    await tester.pumpAndSettle();

    Finder inCounter(String text) => find.descendant(
      of: find.byType(AiQuotaCounter),
      matching: find.text(text),
    );
    expect(inCounter('2'), findsOneWidget);
    expect(inCounter('8'), findsOneWidget);
    expect(inCounter('/30'), findsOneWidget);

    await vm.sendMessage('안녕');
    await tester.pumpAndSettle();

    expect(inCounter('2'), findsOneWidget);
    expect(inCounter('8'), findsNothing);
    expect(inCounter('7'), findsOneWidget);

    // 누르면 초기화 안내로 바뀌었다가 잠시 뒤 횟수로 돌아온다.
    await tester.tap(find.byType(AiQuotaCounter));
    await tester.pumpAndSettle();
    expect(inCounter('자정에 초기화'), findsOneWidget);
    expect(inCounter('/30'), findsNothing);
    await tester.pump(const Duration(milliseconds: 2300));
    await tester.pumpAndSettle();
    expect(inCounter('자정에 초기화'), findsNothing);
    expect(inCounter('7'), findsOneWidget);
  });

  testWidgets('일일 한도가 0이 되면 온디바이스 지원 기기는 상단바와 안내 배너에 전환 상태를 표시한다', (
    tester,
  ) async {
    final mockHttp = http_testing.MockClient((request) async {
      if (request.url.path == '/api/app-config') {
        return http.Response(
          jsonEncode({'taxi_enabled': false, 'ai_enabled': true}),
          200,
        );
      }
      if (request.url.path == '/api/ai/quota') {
        return http.Response(
          jsonEncode({
            'daily_limit': 30,
            'daily_used': 30,
            'daily_remaining': 0,
          }),
          200,
        );
      }
      return http.Response('not found', 404);
    });

    final hybrid = HybridHsroAiClient(
      serverClient: ServerHsroAiClient(
        httpClient: mockHttp,
        appConfigRepository: AppConfigRepository(
          client: mockHttp,
          baseUrl: 'http://127.0.0.1:8000',
        ),
        baseUrl: 'http://127.0.0.1:8000',
        installIdProvider: () async => 'dev-quota-zero',
        campusProvider: () => '아산',
      ),
      onDeviceClient: _FakeAiClient(available: true),
    );
    final vm = Get.put(
      AiChatViewModel(
        client: hybrid,
        shuttleRepository: _FakeShuttleRepository(),
      ),
    );
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
    await tester.pumpAndSettle();

    expect(find.text('온디바이스'), findsOneWidget);
    expect(find.text('일일 한도 초과로 온디바이스 AI로 전환됐어요'), findsOneWidget);
  });

  test('parseAiDateLabel은 카드 날짜를 가장 가까운 해의 날짜로 되돌린다', () {
    final now = DateTime(2026, 12, 25, 7);
    expect(parseAiDateLabel('12월 28일(월)', now), DateTime(2026, 12, 28));
    expect(parseAiDateLabel('오늘 · 12월 25일(금)', now), DateTime(2026, 12, 25));
    expect(parseAiDateLabel('1월 2일(토)', now), DateTime(2027, 1, 2));
    expect(
      parseAiDateLabel('12월 31일(목)', DateTime(2027, 1, 1)),
      DateTime(2026, 12, 31),
    );
    expect(parseAiDateLabel('오늘', now), isNull);
  });

  testWidgets('좁은 화면에서 글씨를 키워도 교통 카드 줄이 넘치지 않는다', (tester) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const cards = <AiInfoCard>[
      AiShuttleDeparturesCard(
        campus: '아산',
        dateLabel: '오늘 · 12월 21일(월)',
        scheduleType: '방학(월-금)',
        totalCount: 24,
        lastDeparture: '21:10',
        departures: [
          AiShuttleDepartureItem(
            departureTime: '21:10',
            routeName: '천안캠퍼스 방면',
            minutesLeft: 242,
            isLastBus: true,
          ),
        ],
      ),
      AiCityBusCard(
        campus: '아산',
        departureOrigin: '호서대',
        lastDeparture: '22:20',
        departures: [
          AiCityBusItem(
            routeName: '81',
            destination: '탕정면사무소 지중해마을',
            departureTime: '22:20',
            minutesLeft: 312,
            isLastBus: true,
          ),
        ],
      ),
    ];

    await tester.pumpWidget(
      GetMaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.4)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            children: [
              for (final card in cards)
                AiInfoCardView(card: card, onReverseShuttle: (_) async {}),
            ],
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.text('4시간 2분 뒤'), findsOneWidget);
    expect(find.text('5시간 12분 뒤'), findsOneWidget);
  });

  testWidgets('창을 닫으면 배경빛이 홈 뒤에 남았다가 서서히 사라진다', (tester) async {
    final vm = Get.put(
      AiChatViewModel(
        client: _FakeAiClient(available: true),
        shuttleRepository: _FakeShuttleRepository(),
      ),
    );
    await vm.ensureInitialized();
    final afterglow = AiAuroraAfterglow();
    await tester.pumpWidget(
      GetMaterialApp(
        home: Stack(
          fit: StackFit.expand,
          children: [
            AiAuroraAfterglowLayer(afterglow: afterglow),
            Scaffold(
              backgroundColor: Colors.transparent,
              floatingActionButton: HomeAiButton(
                viewModel: vm,
                afterglow: afterglow,
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(afterglow.simulation, isNull);

    await tester.tap(find.byType(HomeAiButton));
    await tester.pumpAndSettle();
    expect(find.byType(AiChatView), findsOneWidget);
    expect(afterglow.isFading, isFalse);

    Get.back<void>();
    await tester.pump();
    for (var i = 0; i < 11; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(AiChatView), findsNothing);
    expect(afterglow.isFading, isTrue);
    final midway = afterglow.simulation!.visibility;
    expect(midway, inExclusiveRange(0.3, 1.0));

    await tester.pump(const Duration(milliseconds: 300));
    expect(afterglow.simulation!.visibility, lessThan(midway));

    await tester.pumpAndSettle();
    expect(afterglow.simulation, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('덜 차오른 빛은 그 밝기에서부터 걷힌다', (tester) async {
    final afterglow = AiAuroraAfterglow();
    await tester.pumpWidget(
      MaterialApp(home: AiAuroraAfterglowLayer(afterglow: afterglow)),
    );
    afterglow
      ..hold(AiAuroraSimulation()..visibility = 0.4)
      ..release();
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(afterglow.simulation!.visibility, lessThanOrEqualTo(0.4));
    }
    expect(afterglow.simulation!.visibility, inExclusiveRange(0.0, 0.4));

    await tester.pumpAndSettle();
    expect(afterglow.simulation, isNull);
  });

  group('처음 들어올 때의 시작 연출', () {
    Future<AiChatViewModel> open(
      WidgetTester tester, {
      bool reduceMotion = false,
    }) async {
      final vm = Get.put(
        AiChatViewModel(
          client: _FakeAiClient(available: true),
          shuttleRepository: _FakeShuttleRepository(),
        ),
      );
      await vm.checkAvailability();
      await tester.pumpWidget(
        GetMaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: reduceMotion),
            child: child!,
          ),
          home: AiChatView(viewModel: vm),
        ),
      );
      await tester.pump();
      return vm;
    }

    double inputOpacity(WidgetTester tester) => tester
        .widget<Opacity>(
          find
              .ancestor(
                of: find.byType(TextField),
                matching: find.byType(Opacity),
              )
              .first,
        )
        .opacity;

    testWidgets('처음 한 번만 재생하고 끝나면 바로 입력할 수 있다', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final vm = await open(tester);
      expect(find.byType(AiFirstVisitIntroLayer), findsOneWidget);
      expect(inputOpacity(tester), 0);

      for (var i = 0; i < 35; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
      }
      expect(find.byType(AiFirstVisitIntroLayer), findsNothing);
      expect(inputOpacity(tester), 1);
      await tester.enterText(find.byType(TextField), '막차 몇 시야?');
      await tester.pump();
      expect(find.text('막차 몇 시야?'), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('ai_intro_seen'), isTrue);
      await vm.checkAvailability();
      expect(vm.consumeFirstVisit(), isFalse);
    });

    testWidgets('누르면 건너뛰고, 도중에 창을 닫아도 오류가 없다', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await open(tester);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.tapAt(const Offset(200, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.byType(AiFirstVisitIntroLayer), findsNothing);
      expect(inputOpacity(tester), 1);

      Get.reset();
      await tester.pumpWidget(const SizedBox());
      SharedPreferences.setMockInitialValues({});
      await open(tester);
      await tester.pump(const Duration(milliseconds: 2400));
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });

    testWidgets('이미 봤거나 동작 줄이기를 켰으면 재생하지 않는다', (tester) async {
      await open(tester);
      expect(find.byType(AiFirstVisitIntroLayer), findsNothing);

      Get.reset();
      await tester.pumpWidget(const SizedBox());
      SharedPreferences.setMockInitialValues({});
      await open(tester, reduceMotion: true);
      expect(find.byType(AiFirstVisitIntroLayer), findsNothing);
      expect(inputOpacity(tester), 1);
    });
  });

  group('대화 화면의 움직임', () {
    const mondayCard = AiShuttleJourneyCard(
      origin: '아산캠퍼스',
      destination: '천안역',
      dateLabel: '12월 28일(월)',
      scheduleType: '방학(월-금)',
      totalCount: 1,
      journeys: [
        AiShuttleJourneyItem(
          departureTime: '07:40',
          arrivalTime: '08:13',
          routeName: '천안역 방면',
          durationMinutes: 33,
        ),
      ],
    );

    AiChatMessage message(int i, {List<AiInfoCard> cards = const []}) =>
        AiChatMessage(
          id: 'old_$i',
          role: cards.isEmpty ? AiMessageRole.user : AiMessageRole.assistant,
          text: '지난 말 $i',
          cards: cards,
          createdAt: DateTime(2026, 12, 25),
        );

    double opacityOf(WidgetTester tester, String text) => tester
        .widgetList<Opacity>(
          find.ancestor(of: find.text(text), matching: find.byType(Opacity)),
        )
        .fold(1, (value, widget) => value * widget.opacity);

    testWidgets('카드를 뒤집으면 카드에 적힌 날짜로 조회하고 카드 틀은 그대로 남는다', (tester) async {
      final repository = _FakeShuttleRepository();
      final vm = AiChatViewModel(
        client: _FakeAiClient(available: true),
        shuttleRepository: repository,
        nowProvider: () => DateTime(2026, 12, 25, 7),
      );
      vm.messages.add(message(0, cards: [mondayCard]));
      await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
      await tester.pumpAndSettle();

      final cardElement = tester.element(find.byType(AiInfoCardView));
      await tester.tap(find.byTooltip('출발·도착 바꾸기'));
      await tester.pump();
      await tester.pump();
      expect(opacityOf(tester, '셔틀 · 12월 28일(월)'), 1);
      await tester.pumpAndSettle();

      expect(repository.requestedJourneyDates.last, '2026-12-28');
      expect(find.text('천안역 → 아산캠퍼스'), findsOneWidget);
      expect(tester.element(find.byType(AiInfoCardView)), same(cardElement));
    });

    testWidgets('지난 대화로 올라가도 말풍선이 다시 등장하지 않는다', (tester) async {
      final vm = AiChatViewModel(
        client: _FakeAiClient(available: true),
        shuttleRepository: _FakeShuttleRepository(),
      );
      vm.messages.addAll([for (var i = 0; i < 40; i++) message(i)]);
      await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
      await tester.pumpAndSettle();
      expect(find.text('지난 말 39'), findsOneWidget);
      expect(find.text('지난 말 12'), findsNothing);

      await tester.drag(
        find.byKey(const ValueKey('chat_list')),
        const Offset(0, 1500),
      );
      await tester.pump();
      final visible = [
        for (var i = 0; i < 30; i++)
          if (find.text('지난 말 $i').evaluate().isNotEmpty) '지난 말 $i',
      ];
      expect(visible, isNotEmpty);
      for (final text in visible) {
        expect(opacityOf(tester, text), 1, reason: text);
      }
    });

    testWidgets('위를 읽는 동안에는 답변이 이어져도 끌려 내려가지 않는다', (tester) async {
      final controller = StreamController<String>();
      final vm = AiChatViewModel(
        client: _FakeAiClient(
          available: true,
          streamFactory: (_, __) => controller.stream,
        ),
        shuttleRepository: _FakeShuttleRepository(),
      );
      await vm.checkAvailability();
      vm.messages.addAll([for (var i = 0; i < 40; i++) message(i)]);
      await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
      await tester.pump(const Duration(seconds: 1));

      Future<void> settle() async {
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      final list = find.byKey(const ValueKey('chat_list'));
      ScrollPosition position() => tester
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position;

      unawaited(vm.sendMessage('안녕'));
      await settle();
      controller.add('첫 줄\n\n둘째 줄\n\n셋째 줄\n\n');
      await settle();
      expect(find.textContaining('셋째 줄'), findsOneWidget);
      expect(position().extentAfter, lessThan(2));

      await tester.drag(list, const Offset(0, 600));
      await settle();
      final readingAt = position().pixels;
      controller.add('넷째 줄\n\n다섯째 줄\n\n여섯째 줄');
      await settle();
      expect(position().pixels, readingAt);

      // 맨 아래로 돌아오면 다시 따라간다.
      await tester.drag(list, const Offset(0, -3000));
      await settle();
      controller.add('\n\n일곱째 줄\n\n여덟째 줄\n\n아홉째 줄');
      await settle();
      expect(find.textContaining('아홉째 줄'), findsOneWidget);
      expect(position().extentAfter, lessThan(2));

      await controller.close();
      await settle();
    });
  });

  group('상단바에서 답변할 AI 고르기', () {
    late List<String> requestedPaths;

    HybridHsroAiClient buildHybrid(_FakeAiClient onDevice) {
      requestedPaths = [];
      final mockHttp = http_testing.MockClient((request) async {
        requestedPaths.add(request.url.path);
        if (request.url.path == '/api/app-config') {
          return http.Response(
            jsonEncode({'taxi_enabled': false, 'ai_enabled': true}),
            200,
          );
        }
        if (request.url.path == '/api/ai/quota') {
          return http.Response(
            jsonEncode({
              'daily_limit': 30,
              'daily_used': 1,
              'daily_remaining': 29,
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });
      return HybridHsroAiClient(
        serverClient: ServerHsroAiClient(
          httpClient: mockHttp,
          appConfigRepository: AppConfigRepository(
            client: mockHttp,
            baseUrl: 'http://127.0.0.1:8000',
          ),
          baseUrl: 'http://127.0.0.1:8000',
          installIdProvider: () async => 'dev-engine-choice',
          campusProvider: () => '아산',
        ),
        onDeviceClient: onDevice,
      );
    }

    Future<AiChatViewModel> openChat(
      WidgetTester tester,
      _FakeAiClient onDevice,
    ) async {
      final vm = Get.put(
        AiChatViewModel(
          client: buildHybrid(onDevice),
          shuttleRepository: _FakeShuttleRepository(),
        ),
      );
      await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
      await tester.pumpAndSettle();
      return vm;
    }

    testWidgets('온디바이스를 고르면 질문을 서버로 보내지 않고 선택을 저장한다', (tester) async {
      final onDevice = _FakeAiClient(
        available: true,
        streamFactory: (_, __) => Stream.value('기기에서 답했어요.'),
      );
      final vm = await openChat(tester, onDevice);
      expect(find.text('클라우드'), findsOneWidget);
      expect(find.byType(AiQuotaCounter), findsOneWidget);

      await tester.tap(find.text('호통 AI'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('온디바이스'));
      await tester.pumpAndSettle();

      expect(vm.activeEngine, AiEngine.onDevice);
      expect(find.text('온디바이스'), findsOneWidget);
      expect(find.byType(AiQuotaCounter), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('ai_preferred_engine'), 'onDevice');

      requestedPaths.clear();
      await vm.sendMessage('안녕');
      await tester.pumpAndSettle();
      expect(onDevice.receivedPrompts, hasLength(1));
      expect(requestedPaths, isNot(contains(startsWith('/api/ai/'))));

      await tester.tap(find.text('호통 AI').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('클라우드'));
      await tester.pumpAndSettle();
      expect(vm.activeEngine, AiEngine.cloud);
      expect(find.byType(AiQuotaCounter), findsOneWidget);
    });

    testWidgets('AI를 바꾸면 할당량이 자리를 열고 닫으며 서서히 나타나고 사라진다', (tester) async {
      final vm = await openChat(tester, _FakeAiClient(available: true));
      final slot = find.byType(AiQuotaCounterSlot);
      final fullWidth = tester.getSize(slot).width;

      await vm.selectEngine(AiEngine.onDevice);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      // 한도는 이미 비었지만 캡슐은 마지막 값을 든 채 줄어드는 중이다.
      expect(vm.dailyQuota.value, isNull);
      expect(find.byType(AiQuotaCounter), findsOneWidget);
      expect(tester.getSize(slot).width, inExclusiveRange(0, fullWidth));
      await tester.pumpAndSettle();
      expect(find.byType(AiQuotaCounter), findsNothing);
      expect(tester.getSize(slot).width, 0);

      // 나타나는 도중에 되돌려도 튀지 않고 다시 닫힌다.
      await vm.selectEngine(AiEngine.cloud);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final opening = tester.getSize(slot).width;
      expect(opening, inExclusiveRange(0, fullWidth));
      await vm.selectEngine(AiEngine.onDevice);
      await tester.pump();
      expect(tester.getSize(slot).width, closeTo(opening, 1));
      await tester.pumpAndSettle();
      expect(find.byType(AiQuotaCounter), findsNothing);

      await vm.selectEngine(AiEngine.cloud);
      await tester.pumpAndSettle();
      expect(tester.getSize(slot).width, fullWidth);
      expect(tester.takeException(), isNull);
    });

    testWidgets('저장된 온디바이스 선택은 다음 실행에도 유지된다', (tester) async {
      SharedPreferences.setMockInitialValues({
        'ai_intro_seen': true,
        'ai_preferred_engine': 'onDevice',
      });
      final vm = await openChat(tester, _FakeAiClient(available: true));
      expect(vm.activeEngine, AiEngine.onDevice);
      expect(requestedPaths, isNot(contains('/api/ai/quota')));

      // 한도 없이 시작한 창에서 처음 클라우드로 바꿔도 서서히 나타난다.
      final slot = find.byType(AiQuotaCounterSlot);
      expect(tester.getSize(slot).width, 0);
      await vm.selectEngine(AiEngine.cloud);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final opening = tester.getSize(slot).width;
      await tester.pumpAndSettle();
      expect(opening, inExclusiveRange(0, tester.getSize(slot).width));
    });

    testWidgets('온디바이스 미지원 기기에서는 이유를 보여주고 고를 수 없다', (tester) async {
      final vm = await openChat(tester, _FakeAiClient(available: false));
      await tester.tap(find.text('호통 AI'));
      await tester.pumpAndSettle();
      expect(find.text('이 기기에서는 지원하지 않아요'), findsOneWidget);
      await tester.tap(find.text('온디바이스'));
      await tester.pumpAndSettle();
      expect(vm.activeEngine, AiEngine.cloud);
    });
  });

  test('parseAiInlineCardSegments는 마커 위치에 카드를 끼워 넣고 스트리밍 미완성 마커를 숨긴다', () {
    const shuttleCard = AiShuttleJourneyCard(
      origin: '아산캠퍼스',
      destination: '천안아산역',
      dateLabel: '오늘',
      scheduleType: '방학',
      totalCount: 1,
      journeys: [
        AiShuttleJourneyItem(
          departureTime: '16:10',
          arrivalTime: '16:23',
          routeName: '아캠→천캠',
          durationMinutes: 13,
        ),
      ],
    );
    const cityBusCard = AiCityBusCard(
      campus: '아산',
      departureOrigin: '아산캠퍼스',
      departures: [],
    );

    final interleaved = parseAiInlineCardSegments(
      '셔틀은 16:10 출발이에요.\n[[card:shuttle]]\n\n시내버스도 탈 수 있어요!\n[[card:city_bus]]',
      const [shuttleCard, cityBusCard],
    );
    expect(interleaved.segments.length, 4);
    expect(interleaved.segments[0], isA<AiInlineTextSegment>());
    expect(interleaved.segments[1], isA<AiInlineCardSegment>());
    expect(interleaved.segments[2], isA<AiInlineTextSegment>());
    expect(interleaved.segments[3], isA<AiInlineCardSegment>());
    expect(interleaved.trailingCards, isEmpty);

    // 스트리밍 중 끝에 걸린 불완전 마커(`[[card:city`)는 노출하지 않는다.
    final streaming = parseAiInlineCardSegments(
      '셔틀은 16:10 출발이에요.\n[[card:shuttle]]\n\n시내버스도 있어요[[card:city',
      const [shuttleCard, cityBusCard],
    );
    expect(streaming.segments.length, 3);
    expect((streaming.segments[2] as AiInlineTextSegment).text, '시내버스도 있어요');
    expect(streaming.trailingCards, [cityBusCard]);

    // 같은 타입(셔틀) 카드 2개(천안역 vs 천안아산역)도 각각 논리 키가 달라 순서대로 배치된다.
    const cheonanShuttle = AiShuttleJourneyCard(
      origin: '아산캠퍼스',
      destination: '천안역',
      dateLabel: '오늘',
      scheduleType: '방학',
      totalCount: 1,
      journeys: [],
    );
    expect(
      aiCardIdentityKey(cheonanShuttle) != aiCardIdentityKey(shuttleCard),
      isTrue,
    );
    final twoShuttles = parseAiInlineCardSegments(
      '천안역행입니다.\n[[card:shuttle]]\n\n천안아산역행입니다.\n[[card:shuttle]]',
      const [cheonanShuttle, shuttleCard],
    );
    expect(twoShuttles.segments.length, 4);
    expect(
      ((twoShuttles.segments[1] as AiInlineCardSegment).card
              as AiShuttleJourneyCard)
          .destination,
      '천안역',
    );
    expect(
      ((twoShuttles.segments[3] as AiInlineCardSegment).card
              as AiShuttleJourneyCard)
          .destination,
      '천안아산역',
    );
    expect(twoShuttles.trailingCards, isEmpty);
  });

  testWidgets('안내·요금·학사일정·정류장 위치 질문은 역질문을 우회하고 정류장 카드는 기본 5곳만 보여준다', (
    tester,
  ) async {
    final fakeShuttleRepo = _FakeShuttleRepository();
    for (final q in ['셔틀버스는 얼마야?', '개강 셔틀 언제 운행해?', '모든 셔틀 정류장 위치 알려줘']) {
      final pre = await tryBuildPreClarification(
        q,
        shuttleRepository: fakeShuttleRepo,
      );
      expect(pre, isNull, reason: '사전 역질문이 뜨면 안 됨: $q');
      expect(detectAiToolDomains(q), isEmpty, reason: '직접 조회 폴백 오인식 방지: $q');
    }

    final parsedCard = parseServerAiInfoCard({
      'type': 'shuttle_stations',
      'totalCount': 7,
      'stations': [
        for (var i = 1; i <= 7; i++)
          {'id': i, 'name': '정류장 $i', 'description': '설명 $i'},
      ],
    });
    expect(parsedCard, isA<AiShuttleStationsCard>());

    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: AiInfoCardView(
              card: parsedCard!,
              onReverseShuttle: (_) async {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('셔틀 정류장 위치 · 7곳'), findsOneWidget);
    expect(find.text('정류장 5'), findsOneWidget);
    expect(find.text('정류장 6'), findsNothing);
    expect(find.text('정류장 2곳 더 보기'), findsOneWidget);

    await tester.tap(find.text('정류장 2곳 더 보기'));
    await tester.pumpAndSettle();
    expect(find.text('정류장 6'), findsOneWidget);
    expect(find.text('정류장 7'), findsOneWidget);
    expect(find.text('접기'), findsOneWidget);
  });

  test(
    'AppCheckService는 Firebase 미초기화 시 안전하게 null을 반환하고 ServerHsroAiClient는 토큰 헤더를 첨부한다',
    () async {
      expect(await AppCheckService.getToken(), isNull);

      final capturedHeaders = <Map<String, String>>[];
      final mockHttp = http_testing.MockClient.streaming((
        request,
        bodyStream,
      ) async {
        capturedHeaders.add(Map<String, String>.from(request.headers));
        const sse =
            'event: delta\ndata: {"text":"안녕하세요"}\n\n'
            'event: done\ndata: {"text":"안녕하세요","corrected":false}\n\n';
        return http.StreamedResponse(
          Stream.value(utf8.encode(sse)),
          200,
          headers: {'content-type': 'text/event-stream'},
        );
      });

      final clientWithToken = ServerHsroAiClient(
        httpClient: mockHttp,
        baseUrl: 'https://example.test',
        installIdProvider: () async => 'install-1',
        appCheckTokenProvider: () async => '  test-app-check-jwt  ',
      );
      final chunks = await clientWithToken.generateStream('안녕').toList();
      expect(chunks.join(), '안녕하세요');
      expect(
        capturedHeaders.single['X-Firebase-AppCheck'],
        'test-app-check-jwt',
      );

      capturedHeaders.clear();
      final clientWithoutToken = ServerHsroAiClient(
        httpClient: mockHttp,
        baseUrl: 'https://example.test',
        installIdProvider: () async => 'install-1',
      );
      await clientWithoutToken.generateStream('안녕').toList();
      expect(
        capturedHeaders.single.containsKey('X-Firebase-AppCheck'),
        isFalse,
      );
    },
  );
}
