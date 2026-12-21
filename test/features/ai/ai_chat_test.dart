import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/ai_service.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/view/ai_chat_view.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/ai/widgets/home_ai_button.dart';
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
  tearDown(Get.reset);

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

  testWidgets('역질문 버튼을 누르거나 짧게 입력하면 말풍선엔 짧은 라벨이 뜨고 모델엔 완성된 문맥이 전달된다', (tester) async {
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

    expect(find.text('아산캠퍼스에서 어디로 가세요?'), findsOneWidget);
    expect(client.receivedPrompts, isEmpty);

    await tester.tap(find.text('천안역'));
    await tester.pumpAndSettle();

    expect(vm.messages[2].text, '천안역');
    expect(client.receivedPrompts.last, '아산캠퍼스에서 천안역 가는 셔틀 알려줘');

    // 역질문 상태에서 직접 '천캠'이라고 짧게 타이핑해도 완성 프롬프트로 확장된다.
    await vm.sendMessage('셔틀 시간표좀');
    await vm.sendMessage('천캠');
    expect(client.receivedPrompts.last, '아산캠퍼스에서 천안캠퍼스 가는 셔틀 알려줘');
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

  test('get_city_bus는 캠퍼스행(_UP) 방향을 조회하고, 0건이면 빈 카드를 emit하지 않는다', () async {
    final cards = <AiInfoCard>[];
    final tools = buildHsroAiTools(
      busTimesLoader: () async => {
        '순환5_UP': {
          '출발지': '천안아산역',
          '종점': '호서대학교 종점 건너',
          '시간표': ['07:20', '16:30'],
        },
        '810_UP': {
          '출발지': '아산시외버스터미널(환승정류장)',
          '종점': '호서대학교종점 건너',
          '시간표': ['08:40'],
        },
      },
      nowProvider: () => DateTime(2026, 12, 21, 6, 10),
      onCard: cards.add,
    );
    final busTool = tools.firstWhere((t) => t.name == 'get_city_bus');
    final result =
        await busTool.onCall({
              'origin': '천안아산역',
              'destination': '아산캠퍼스',
            })
            as Map<String, dynamic>;

    final upcoming = result['upcoming'] as List;
    expect(upcoming.length, 2);
    expect((upcoming.first as Map)['routeName'], '순환5');
    expect(cards.length, 1);

    // 0건인 조건에서는 카드를 추가로 emit하지 않는다.
    cards.clear();
    await busTool.onCall({
      'origin': '천안아산역',
      'destination': '아산캠퍼스',
      'afterTime': '23:00',
    });
    expect(cards, isEmpty);
  });

  test('buildHsroTurnPrompt는 평소엔 원문을 그대로 두고 상대 날짜가 있을 때만 오늘 날짜를 붙인다', () {
    final plain = buildHsroTurnPrompt(
      '천안역 다음 지하철 알려줘',
      nowProvider: () => DateTime(2026, 12, 21, 6, 15),
    );
    expect(plain, '천안역 다음 지하철 알려줘');

    final withDate = buildHsroTurnPrompt(
      '내일 첫차 셔틀 몇 시야?',
      nowProvider: () => DateTime(2026, 12, 21, 6, 15),
    );
    expect(withDate, '내일 첫차 셔틀 몇 시야?\n(오늘: 2026-12-21(월) 06:15)');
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
}
