import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/core/repository/app_config_repository.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/server_ai_client.dart';
import 'package:hsro/features/ai/tools/answer_grounding_verifier.dart';
import 'package:hsro/features/ai/view/ai_chat_view.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;

import 'ai_test_fakes.dart';

void main() {
  setUpAiTest();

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
    late final FakeAiClient client;
    client = FakeAiClient(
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
    late final FakeAiClient client;
    client = FakeAiClient(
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

  testWidgets('모델이 도구 호출 없이 환각 답변을 뱉어도 스트리밍을 숨기고 직접 조회해 복구한다', (tester) async {
    final controller = StreamController<String>();
    final client = FakeAiClient(
      available: true,
      streamFactory: (_, __) => controller.stream,
    );
    final subwayRepo = FakeSubwayRepository();
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: FakeShuttleRepository(),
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
    final chatClient = FakeAiClient(
      available: true,
      streamFactory: (_, __) => chatController.stream,
    );
    final chatVm = AiChatViewModel(
      client: chatClient,
      shuttleRepository: FakeShuttleRepository(),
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
    final subClient = FakeAiClient(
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
          onDeviceClient: FakeAiClient(available: false),
        ),
        shuttleRepository: FakeShuttleRepository(),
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
}
