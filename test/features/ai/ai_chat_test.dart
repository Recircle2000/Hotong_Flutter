import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/ai_service.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/tools/answer_grounding_verifier.dart';
import 'package:hsro/features/ai/tools/city_bus_live_service.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';
import 'package:hsro/features/ai/view/ai_chat_view.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/ai/widgets/ai_info_cards.dart';
import 'package:hsro/features/ai/widgets/home_ai_button.dart';
import 'package:hsro/features/city_bus/models/bus_city_model.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:hsro/features/subway/models/subway_schedule_model.dart';
import 'package:hsro/features/subway/repository/subway_repository.dart';

class _FakeAiClient extends HsroAiClient {
  _FakeAiClient({
    required this.available,
    this.streamFactory,
  });

  final bool available;
  final Stream<String> Function(String prompt, AiThoughtStepCallback? onStep)?
  streamFactory;
  AiThoughtStepCallback? _onStep;
  AiInfoCardCallback? _onCard;
  AiClarificationCallback? _onClarification;
  final List<String> receivedPrompts = [];
  final List<String> compactSummaries = [];
  int resetCount = 0;
  int stopCount = 0;
  int disposeCount = 0;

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
    if (originStationId == 5 && destinationStationId == 1) {
      return ShuttleJourneySearchResult(
        scheduleType: 'Vacation',
        scheduleTypeName: '방학',
        date: date,
        originStationId: originStationId,
        originStationName: '천안역',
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
          SubwayScheduleItem(
            trainNo: 'K101',
            arrivalStation: '청량리',
            departureTime: '06:45:00',
            isExpress: false,
          ),
        ],
      },
    );
  }
}

void main() {
  tearDown(() {
    AiDebugLocationOverride.clear();
    Get.reset();
  });

  testWidgets('OS 내장 AI 또는 Tool Calling 미지원 기기에서는 홈 AI 버튼이 보이지 않는다', (
    tester,
  ) async {
    final vm = Get.put(AiChatViewModel(client: _FakeAiClient(available: false)));
    await tester.pumpWidget(
      GetMaterialApp(
        home: Scaffold(
          floatingActionButton: HomeAiButton(viewModel: vm),
          body: const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('호통 AI'), findsNothing);
    expect(tester.getSize(find.byType(HomeAiButton)), Size.zero);
  });

  testWidgets('지원 기기에서는 생각 과정 접기/펼치기, 소요 시간, 답변 정리 단계가 동작한다', (
    tester,
  ) async {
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

    expect(find.text('호통 AI'), findsOneWidget);

    await tester.tap(find.text('호통 AI'));
    await tester.pumpAndSettle();
    expect(find.byType(AiChatView), findsOneWidget);

    await tester.tap(find.text('곧 출발하는 셔틀 알려줘'));
    await tester.pumpAndSettle();

    // 목적지가 없으므로 3B 모델을 호출하기 전에 즉시 목적지 선택 버튼으로 역질문한다.
    expect(find.text('아산캠퍼스에서 어디로 가세요?'), findsOneWidget);
    expect(client.receivedPrompts, isEmpty);

    await tester.tap(find.text('천안역'));
    await tester.pumpAndSettle();
    expect(client.receivedPrompts.last, '아산캠퍼스에서 천안역 가는 셔틀 알려줘');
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
    expect(find.text('무엇을 찾아볼까요?'), findsOneWidget);
  });

  testWidgets('생성 중 중지 버튼을 누르면 네이티브 stopGeneration을 호출한다', (tester) async {
    final controller = StreamController<String>();
    final client = _FakeAiClient(
      available: true,
      streamFactory: (_, __) => controller.stream,
    );
    final vm = Get.put(AiChatViewModel(client: client));
    await tester.pumpWidget(
      GetMaterialApp(home: AiChatView(viewModel: vm)),
    );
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
        await shuttleTool.onCall({
              'origin': '아산',
              'afterTime': '16:00',
            })
            as Map<String, dynamic>;

    expect(result['matchingCount'], 2);
    final upcoming = result['upcoming'] as List;
    expect((upcoming.first as Map)['departureTime'], '16:10');
    expect((upcoming.last as Map)['departureTime'], '17:50');
    expect(traced.last.elapsed, isNotNull);
  });

  test('tryBuildPreClarification은 모호한 셔틀·시내버스·지하철 질문에 시간 조건을 유지한 역질문 버튼을 만든다', () async {
    final shuttlePre = await tryBuildPreClarification(
      '오후 4시 이후 셔틀 시간표좀',
      shuttleRepository: _FakeShuttleRepository(),
      nowProvider: () => DateTime(2026, 12, 21, 6, 10),
    );
    expect(shuttlePre, isNotNull);
    expect(shuttlePre!.clarification.question, '아산캠퍼스에서 어디로 가세요?');
    final labels =
        shuttlePre.clarification.suggestions.map((s) => s.label).toList();
    expect(labels, containsAll(['천안캠퍼스', '천안아산역', '천안역', '전체 시간표']));
    final cheonanChip = shuttlePre.clarification.suggestions.firstWhere(
      (s) => s.label == '천안역',
    );
    expect(cheonanChip.prompt, '아산캠퍼스에서 천안역 가는 16:00 이후 셔틀 알려줘');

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
    expect(
      subPre.clarification.suggestions.map((s) => s.label).toList(),
      ['아산역 (천안아산)', '천안역'],
    );
    final asanChip = subPre.clarification.suggestions.first;
    expect(asanChip.prompt, '아산역 상행 1호선 지하철 시간표 알려줘');
    expect(
      await tryBuildPreClarification(
        '천안아산역 지하철 알려줘',
        shuttleRepository: _FakeShuttleRepository(),
      ),
      isNull,
    );
  });

  testWidgets('역질문은 채팅 대신 입력창 위에 뜨고, 선택하거나 짧게 입력하면 완성된 문맥이 전달된다', (tester) async {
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
    await tester.pumpWidget(
      GetMaterialApp(home: AiChatView(viewModel: vm)),
    );
    await tester.pumpAndSettle();

    await vm.sendMessage('셔틀 시간표좀');
    await tester.pumpAndSettle();

    // 역질문은 채팅 메시지 목록에 추가되지 않고 입력창 위 pendingClarification으로 표시된다.
    expect(find.text('아산캠퍼스에서 어디로 가세요?'), findsOneWidget);
    expect(vm.messages.length, 1);
    expect(vm.pendingClarification.value?.question, '아산캠퍼스에서 어디로 가세요?');
    expect(client.receivedPrompts, isEmpty);

    await tester.tap(find.text('천안역'));
    await tester.pumpAndSettle();

    expect(vm.pendingClarification.value, isNull);
    expect(vm.messages.first.text, '아산캠퍼스에서 천안역 가는 셔틀 알려줘');
    expect(client.receivedPrompts.last, '아산캠퍼스에서 천안역 가는 셔틀 알려줘');

    // 역질문 창이 열려 있을 때 직접 '천캠'이라고 짧게 타이핑해도 완성 프롬프트로 확장된다.
    await vm.sendMessage('셔틀 시간표좀');
    await tester.pumpAndSettle();
    expect(vm.pendingClarification.value, isNotNull);
    await vm.sendMessage('천캠');
    expect(vm.pendingClarification.value, isNull);
    expect(client.receivedPrompts.last, '아산캠퍼스에서 천안캠퍼스 가는 셔틀 알려줘');

    // 닫기 버튼을 누르면 역질문 창과 미완료 질문 말풍선이 함께 정리된다.
    final countBefore = vm.messages.length;
    await vm.sendMessage('셔틀 시간표좀');
    await tester.pumpAndSettle();
    expect(vm.messages.length, countBefore + 1);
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

  test('get_city_bus는 캠퍼스행(_UP) 요청 시 실시간 위치 모드로 동작하고, 시간표 조건 0건이면 빈 카드를 emit하지 않는다', () async {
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
  });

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
          body: AiInfoCardView(
            card: liveCard,
            onReverseShuttle: (_) async {},
          ),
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
    expect(
      withOffset,
      '정류장까지 15분 걸리는데 천안역 가는 다음 차\n(계산 기준: 16:01 이후 출발)',
    );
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
        await subwayTool.onCall({'stationName': '배방역'})
            as Map<String, dynamic>;
    expect(unsupported['supported'], isFalse);
    expect(cards, isEmpty);
    expect(repo.requestedStations.length, 4);
    expect(suggestions.map((s) => s.label).toList(), ['아산역 (천안아산)', '천안역']);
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
    await tester.pumpWidget(
      GetMaterialApp(home: AiChatView(viewModel: vm)),
    );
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
    expect(find.text('오전 7시 40분에 출발하는 셔틀이 있어요.'), findsOneWidget);
    expect(find.text('아산캠퍼스 → 천안역'), findsNothing);

    // 3) 텍스트 스트리밍이 완료되면 그제야 카드가 표시된다.
    await controller.close();
    await tester.pumpAndSettle();
    expect(find.text('아산캠퍼스 → 천안역'), findsOneWidget);
  });

  test('resolveKoreanDate와 parseShuttleConstraints가 요일·상대시각·도착마감을 정확히 계산한다', () {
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
  });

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

  test('verifyAnswerAgainstCards는 정확한 LLM 답변은 유지하고 환각·불일치 시각은 카드 기준으로 교정한다', () {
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
  });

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

  test('detectAiToolDomains는 실시간 도메인을 구분하고 일반 인사·날짜 오인식을 피한다', () {
    expect(detectAiToolDomains('안녕하세요'), isEmpty);
    expect(detectAiToolDomains('고마워'), isEmpty);
    expect(detectAiToolDomains('너 뭐 할 수 있어?'), isEmpty);

    expect(
      detectAiToolDomains('아산캠퍼스에서 천안아산역 가는 다음 셔틀'),
      [AiToolDomain.shuttle],
    );
    expect(
      detectAiToolDomains('12월 24일 천안역 가는 셔틀 알려줘'),
      [AiToolDomain.shuttle],
    );
    expect(
      detectAiToolDomains('정류장까지 15분 걸리는데 천안역 가는 다음 차'),
      [AiToolDomain.shuttle],
    );
    expect(
      detectAiToolDomains('천안터미널 81번 위치좀'),
      [AiToolDomain.cityBus],
    );
    expect(
      detectAiToolDomains('천안아산역 1호선 상행 시간표'),
      [AiToolDomain.subway],
    );
    expect(
      detectAiToolDomains('오늘 아산캠퍼스 비 와?'),
      [AiToolDomain.weather],
    );
    expect(
      detectAiToolDomains('방학 셔틀 공지 알려줘'),
      [AiToolDomain.notices],
    );
    expect(
      detectAiToolDomains('천안역 가는 셔틀이랑 오늘 날씨 알려줘'),
      [AiToolDomain.shuttle, AiToolDomain.weather],
    );

    final shuttleArgs = inferShuttleFallbackArgs(
      '아산캠퍼스에서 오후 4시 이후 천안역 가는 셔틀',
    );
    expect(shuttleArgs['origin'], '아산캠퍼스');
    expect(shuttleArgs['destination'], '천안역');
  });

  testWidgets('모델이 도구 호출 없이 환각 답변을 뱉어도 스트리밍을 숨기고 직접 조회해 복구한다', (
    tester,
  ) async {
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

  test('resolveNearbyAiPlace와 applyNearbyOriginIfNeeded는 반경 2km 내에서만 안전하게 동작한다', () {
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
  });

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

    // 1) 첫 화면에 현재 위치 배지와 천안아산역 맞춤 추천 질문이 표시된다.
    expect(find.textContaining('현재 위치 · 천안아산역'), findsOneWidget);
    expect(find.text('천안아산역에서 아산캠퍼스 가는 다음 셔틀 알려줘'), findsOneWidget);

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

  testWidgets('디버그 위치 시트에서 프리셋을 고르면 현재 위치와 추천 질문이 즉시 바뀐다', (
    tester,
  ) async {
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
    expect(find.text('곧 출발하는 셔틀 알려줘'), findsOneWidget);

    await tester.tap(find.byTooltip('디버그 위치 설정'));
    await tester.pumpAndSettle();
    expect(find.text('디버그 위치 설정'), findsOneWidget);

    // 천안터미널 프리셋 선택 → 즉시 현재 위치 배지와 추천 질문이 바뀐다.
    await tester.tap(find.text('천안터미널'));
    await tester.pumpAndSettle();
    expect(vm.debugLocationLabel.value, '천안터미널');
    expect(find.textContaining('현재 위치 · 천안터미널'), findsOneWidget);
    expect(find.text('천안터미널에서 천안캠퍼스 가는 시내버스 위치 알려줘'), findsOneWidget);

    // 서울역(반경 2km 밖) 선택 → nearbyPlace는 null로 돌아가고 기본 추천 질문이 표시된다.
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
    expect(find.text('곧 출발하는 셔틀 알려줘'), findsOneWidget);
  });
}
