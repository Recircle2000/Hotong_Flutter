import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/core/repository/app_config_repository.dart';
import 'package:hsro/core/services/app_check_service.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/ai_service.dart';
import 'package:hsro/features/ai/services/server_ai_client.dart';
import 'package:hsro/features/ai/view/ai_chat_view.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/ai/widgets/ai_quota_counter.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_test_fakes.dart';

void main() {
  setUpAiTest();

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
    final onDevice = FakeAiClient(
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
        shuttleRepository: FakeShuttleRepository(),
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
      onDeviceClient: FakeAiClient(available: true),
    );
    final vm = Get.put(
      AiChatViewModel(
        client: hybrid,
        shuttleRepository: FakeShuttleRepository(),
      ),
    );
    await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
    await tester.pumpAndSettle();

    expect(find.text('온디바이스'), findsOneWidget);
    expect(find.text('일일 한도 초과로 온디바이스 AI로 전환됐어요'), findsOneWidget);
  });

  group('상단바에서 답변할 AI 고르기', () {
    late List<String> requestedPaths;

    HybridHsroAiClient buildHybrid(FakeAiClient onDevice) {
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
      FakeAiClient onDevice,
    ) async {
      final vm = Get.put(
        AiChatViewModel(
          client: buildHybrid(onDevice),
          shuttleRepository: FakeShuttleRepository(),
        ),
      );
      await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
      await tester.pumpAndSettle();
      return vm;
    }

    testWidgets('온디바이스를 고르면 질문을 서버로 보내지 않고 선택을 저장한다', (tester) async {
      final onDevice = FakeAiClient(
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
      final vm = await openChat(tester, FakeAiClient(available: true));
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
      final vm = await openChat(tester, FakeAiClient(available: true));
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
      final vm = await openChat(tester, FakeAiClient(available: false));
      await tester.tap(find.text('호통 AI'));
      await tester.pumpAndSettle();
      expect(find.text('이 기기에서는 지원하지 않아요'), findsOneWidget);
      await tester.tap(find.text('온디바이스'));
      await tester.pumpAndSettle();
      expect(vm.activeEngine, AiEngine.cloud);
    });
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
