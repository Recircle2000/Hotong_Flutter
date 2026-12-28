import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/server_ai_client.dart';
import 'package:hsro/features/ai/tools/answer_grounding_verifier.dart';
import 'package:hsro/features/ai/widgets/ai_info_cards.dart';

import 'ai_test_fakes.dart';

void main() {
  setUpAiTest();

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
            train(
              '18:21',
              '19:27',
              destination: '용산',
              kind: '서해금빛열차',
              tourist: true,
            ),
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

  testWidgets(
    '열차 카드의 버튼은 기기에 맞는 스토어의 코레일 앱 페이지를 연다',
    (tester) async {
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
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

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
}
