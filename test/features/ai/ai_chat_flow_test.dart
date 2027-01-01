import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/server_ai_client.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/view/ai_chat_view.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/ai/widgets/ai_info_cards.dart';

import 'ai_test_fakes.dart';

void main() {
  setUpAiTest();

  testWidgets('서버 AI가 되물으면 선택지를 띄우고 고른 조건을 원래 질문에 붙여 보낸다', (tester) async {
    late final FakeAiClient server;
    server = FakeAiClient(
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
        shuttleRepository: FakeShuttleRepository(),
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
    final client = FakeAiClient(
      available: true,
      streamFactory: (_, __) => Stream.value('오전 7시 40분 출발이에요.'),
    );
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: FakeShuttleRepository(),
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

  test('2턴이 누적되면 3번째 질문 전 자동으로 compact를 호출해 오래된 도구 기록을 정리한다', () async {
    final client = FakeAiClient(available: true);
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: FakeShuttleRepository(),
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

  testWidgets('정보 카드는 답변 텍스트 정리가 끝난 뒤에야 화면에 표시된다', (tester) async {
    final controller = StreamController<String>();
    late final FakeAiClient client;
    client = FakeAiClient(
      available: true,
      streamFactory: (_, __) => controller.stream,
    );
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: FakeShuttleRepository(),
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

  testWidgets('서버가 이해한 조건이 생각 과정의 첫 단계에 남는다', (tester) async {
    const understood = '셔틀 · 내일 · 아산캠퍼스 → 천안역 · 막차';
    final client = FakeAiClient(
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

  testWidgets('서버 AI에 보내는 기차 질문에는 앞 셔틀 카드의 경로를 붙이지 않는다', (tester) async {
    late final FakeAiClient client;
    client = FakeAiClient(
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

  testWidgets('직전 3턴 내 같은 도메인 카드가 있으면 후속 질문에서 역질문을 생략하고 경로 문맥을 이어받는다', (
    tester,
  ) async {
    final serverFake = FakeAiClient(available: true, fakeServerBacked: true);
    final vm = Get.put(
      AiChatViewModel(
        client: serverFake,
        shuttleRepository: FakeShuttleRepository(),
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

  testWidgets('안내·요금·학사일정·정류장 위치 질문은 역질문을 우회하고 정류장 카드는 기본 5곳만 보여준다', (
    tester,
  ) async {
    final fakeShuttleRepo = FakeShuttleRepository();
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
}
