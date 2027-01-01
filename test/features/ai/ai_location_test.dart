import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/view/ai_chat_view.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';

import 'ai_test_fakes.dart';

void main() {
  setUpAiTest();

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
    final client = FakeAiClient(available: true);
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: FakeShuttleRepository(),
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
    final client = FakeAiClient(available: true);
    final vm = Get.put(
      AiChatViewModel(
        client: client,
        shuttleRepository: FakeShuttleRepository(),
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
}
