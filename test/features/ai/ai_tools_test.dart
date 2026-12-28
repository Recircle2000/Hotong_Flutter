import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/core/repository/app_config_repository.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/server_ai_client.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/tools/city_bus_live_service.dart';
import 'package:hsro/features/ai/view/ai_chat_view.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/city_bus/models/bus_city_model.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;

import 'ai_test_fakes.dart';

void main() {
  setUpAiTest();

  test('get_shuttle은 destination 없이 afterTime으로 오후 전체 시간표를 필터링한다', () async {
    final traced = <AiThoughtStep>[];
    final tools = buildHsroAiTools(
      shuttleRepository: FakeShuttleRepository(),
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
            onDeviceClient: FakeAiClient(available: true),
          ),
          shuttleRepository: FakeShuttleRepository(),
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
      shuttleRepository: FakeShuttleRepository(),
      nowProvider: () => DateTime(2026, 12, 21, 7),
      onCard: cards.add,
    );
    expect(result.succeeded, isTrue);
    final card = cards.single as AiShuttleJourneyCard;
    expect((card.origin, card.destination), ('천안아산역(KTX)', '아산캠퍼스'));
  });

  test('get_shuttle은 destination 지정 시 별칭 매칭(아캠→KTX)과 카드 emit을 지원한다', () async {
    final cards = <AiInfoCard>[];
    final tools = buildHsroAiTools(
      shuttleRepository: FakeShuttleRepository(),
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

  test('get_subway는 천안아산역·KTX 요청을 아산역으로 변환하고 아산·천안 외 역은 안내한다', () async {
    final repo = FakeSubwayRepository();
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
      subwayRepository: FakeSubwayRepository(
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

  test('get_shuttle은 다음차에 첫차/막차를 숨기고, 도착마감 역산·요일 교차검증을 수행한다', () async {
    final repo = FakeShuttleRepository();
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
}
