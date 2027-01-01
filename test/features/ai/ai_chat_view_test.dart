import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/core/utils/status_bar_space.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/view/ai_chat_view.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/ai/widgets/home_ai_button.dart';
import 'package:hsro/shared/widgets/app_top_bar.dart';

import 'ai_test_fakes.dart';

void main() {
  setUpAiTest();

  testWidgets('OS 내장 AI 또는 Tool Calling 미지원 기기에서는 홈 AI 버튼이 보이지 않는다', (
    tester,
  ) async {
    final vm = Get.put(AiChatViewModel(client: FakeAiClient(available: false)));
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
    final client = FakeAiClient(available: true);
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: FakeShuttleRepository(),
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
    expect(find.bySemanticsLabel('호통 AI 열기 (베타)'), findsOneWidget);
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
        FakeAiClient(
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
    final client = FakeAiClient(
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
    final client = FakeAiClient(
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

  testWidgets('디버그 뷰는 전체 입력 프롬프트·전체 출력·입출력 토큰 수를 표시한다', (tester) async {
    final client = FakeAiClient(
      available: true,
      fakeSystemInstructions: '너는 호통 AI야.',
      fakeToolsSchema: 'get_shuttle: 셔틀 시간표 조회',
      fakeTokenLimit: 4096,
      fakeExactTokens: true,
    );
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: FakeShuttleRepository(),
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
}
