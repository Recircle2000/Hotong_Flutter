import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/core/repository/app_config_repository.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/ai_service.dart';
import 'package:hsro/features/ai/services/server_ai_client.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/tools/city_bus_live_service.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/ai/widgets/ai_info_cards.dart';
import 'package:hsro/features/city_bus/models/bus_city_model.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:shared_preferences/shared_preferences.dart';

/// 앱에 실제로 들어 있는 정류장 순서와 좌표.
Future<List<CityBusStopInfo>> _bundledStops(String routeKey) async {
  final data = jsonDecode(
    File('assets/bus_stops/$routeKey.json').readAsStringSync(),
  );
  final items = data['response']['body']['items']['item'] as List;
  return [
    for (final item in items)
      CityBusStopInfo(
        name: item['nodenm'].toString().trim(),
        nodeOrd: int.parse('${item['nodeord']}'),
        latitude: double.parse('${item['gpslati']}'),
        longitude: double.parse('${item['gpslong']}'),
      ),
  ]..sort((a, b) => a.nodeOrd.compareTo(b.nodeOrd));
}

const _times = {
  'version': '1',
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
  '순환5_DOWN': {
    '출발지': '호서대학교 기점',
    '종점': '천안아산역',
    '시간표': ['08:05'],
  },
  '1000_DOWN': {
    '출발지': '호서대학교 기점',
    '종점': '탕정면사무소 지중해마을',
    '시간표': ['08:00'],
  },
  '24_UP': {
    '출발지': '동우아파트',
    '종점': '각원사 회차지',
    '시간표': ['06:30', '22:00'],
  },
  '24_DOWN': {
    '출발지': '각원사 회차지',
    '종점': '동우아파트',
    '시간표': ['06:40'],
  },
};

const _terminal = (latitude: 36.8195, longitude: 127.1563); // 천안터미널 앞
const _asanStation = (latitude: 36.7944, longitude: 127.1044);
const _seoul = (latitude: 37.5547, longitude: 126.9707);

Future<int> _nearestIndex(
  String routeKey,
  ({double latitude, double longitude}) position,
) async {
  final stops = await _bundledStops(routeKey);
  var best = 0;
  double distance(int i) => calculateDistanceMeters(
    position.latitude,
    position.longitude,
    stops[i].latitude!,
    stops[i].longitude!,
  );
  for (var i = 1; i < stops.length - 1; i++) {
    if (distance(i) < distance(best)) best = i;
  }
  return best;
}

Future<Bus> _busBefore(
  String routeKey,
  ({double latitude, double longitude}) position,
  int stopsAway,
) async {
  final stops = await _bundledStops(routeKey);
  final stop = stops[await _nearestIndex(routeKey, position) - stopsAway];
  return Bus(
    vehicleNo: '$routeKey-$stopsAway',
    latitude: 0,
    longitude: 0,
    stationName: stop.name,
    nodeOrd: stop.nodeOrd,
  );
}

class _NoShuttle extends ShuttleRepository {
  @override
  Future<List<ShuttleStation>> fetchStations({int? stationId}) async => const [];
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(Get.reset);

  Future<({AiCityBusCard card, String text})?> lookup(
    ({double latitude, double longitude}) position, {
    AiNearbyCityBusQuery query = const AiNearbyCityBusQuery(),
    Map<String, List<Bus>> live = const {},
    DateTime? now,
  }) => lookupNearbyCityBus(
    position: position,
    query: query,
    loadBusTimes: () async => _times,
    fetchLiveBuses: () async => live,
    loadBusStops: _bundledStops,
    now: now ?? DateTime(2026, 12, 21, 6, 10),
  );

  test('현재 위치에서 가까운 정류장으로 오는 버스를 방향별로 찾고 지나간 버스는 뺀다', () async {
    final live = {
      '24_UP': [
        await _busBefore('24_UP', _terminal, 3),
        await _busBefore('24_UP', _terminal, 4),
        await _busBefore('24_UP', _terminal, 5),
        await _busBefore('24_UP', _terminal, -1),
      ],
      '24_DOWN': [await _busBefore('24_DOWN', _terminal, 8)],
    };
    final result = (await lookup(_terminal, live: live))!;
    expect(
      result.card.livePositions.map((b) => (b.destination, b.stopsUntilTarget)),
      [('천안캠퍼스', 3), ('천안캠퍼스', 4), ('천안캠퍼스', 5), ('동우아파트', 8)],
    );
    expect(result.card.isFromCurrentLocation, isTrue);
    expect(result.card.campus, '천안');
    // 상행과 하행은 섞지 않고 캠퍼스행부터 따로 묶는다.
    expect(
      result.card.directions.map((d) => (d.title, d.livePositions.length)),
      [('천안캠퍼스 방면', 3), ('동우아파트 방면', 1)],
    );
    final lines = result.text.split('\n');
    expect(lines, hasLength(2));
    expect(lines.first, startsWith('천안캠퍼스 방면은 24번이 '));
    expect(lines.first, contains('3정거장 남았어요'));
    expect(lines.last, startsWith('동우아파트 방면은 24번이 '));

    // 목적지를 말하면 그쪽으로 가는 노선만 남는다. "학교"는 노선이 가는 캠퍼스로 본다.
    for (final destination in ['천안캠퍼스', '학교']) {
      final toCampus = (await lookup(
        _terminal,
        live: live,
        query: AiNearbyCityBusQuery(destination: destination),
      ))!;
      expect(
        toCampus.card.livePositions.map((b) => b.destination).toSet(),
        {'천안캠퍼스'},
        reason: destination,
      );
    }

    // 근처에서 갈 수 없는 목적지는 못 찾았다고 밝힌다.
    final missing = (await lookup(
      _terminal,
      live: live,
      query: const AiNearbyCityBusQuery(destination: '온양온천역'),
    ))!;
    expect(missing.text, contains('온양온천역 가는 시내버스를 찾지 못해'));
    expect(missing.card.destinationFilter, isNull);
  });

  test('기점 근처에서는 출발 시각을, 오는 버스가 없는 중간 정류장에서는 기점 출발을 알려준다', () async {
    final atTerminus = (await lookup(
      _asanStation,
      query: const AiNearbyCityBusQuery(routeNumber: '순환5'),
    ))!;
    expect(atTerminus.card.locationMode, isFalse);
    expect(atTerminus.card.departures.single.departureTime, '07:20');
    expect(atTerminus.text, '아산캠퍼스 방면은 순환5번이 천안아산역에서 07:20에 가장 먼저 출발해요.');

    final midway = (await lookup(
      _terminal,
      query: const AiNearbyCityBusQuery(
        routeNumber: '24',
        destination: '천안캠퍼스',
      ),
    ))!;
    expect(midway.card.locationMode, isTrue);
    expect(midway.text, contains('기점(동우아파트)에서 06:30에 출발하는 24번'));

    final ended = (await lookup(
      _terminal,
      now: DateTime(2026, 12, 21, 23, 30),
    ))!;
    expect(ended.text, contains('오늘 남은 출발도 없어요'));
  });

  test('이미 캠퍼스에 있으면 캠퍼스행 버스는 빼고 나가는 버스만 보여준다', () async {
    const asanCampus = (latitude: 36.7363, longitude: 127.0745);
    const cheonanCampus = (latitude: 36.8271, longitude: 127.1828);
    final asan = (await lookup(
      asanCampus,
      live: {
        '1000_UP': [await _busBefore('1000_UP', asanCampus, 2)],
      },
    ))!;
    expect(asan.card.livePositions, isEmpty);
    expect(asan.card.directions.single.title, '시내 방면');
    expect(asan.card.departures.first.departureTime, '08:00');
    expect(asan.text, contains('시내 방면은 1000번이 호서대학교 기점에서 08:00에 가장 먼저 출발'));

    final cheonan = (await lookup(
      cheonanCampus,
      live: {
        '24_UP': [await _busBefore('24_UP', cheonanCampus, 1)],
        '24_DOWN': [await _busBefore('24_DOWN', cheonanCampus, 1)],
      },
    ))!;
    expect(cheonan.card.livePositions.map((b) => b.destination), ['동우아파트']);
  });

  test('목적지로 가는 노선을 모두 보여주고 종점이 아니라 물어본 곳으로 답한다', () async {
    final result = (await lookup(
      (latitude: 36.7363, longitude: 127.0745),
      query: const AiNearbyCityBusQuery(destination: '천안아산역'),
    ))!;
    expect(result.card.departures.map((d) => d.routeName), ['1000', '순환5']);
    expect(
      result.text,
      '천안아산역 가는 버스는 1000번이 호서대학교 기점에서 08:00에 가장 먼저 출발해요. 그다음은 순환5번 08:05이에요.',
    );
  });

  test('근처에 정류장이 없거나 물어본 노선이 서지 않으면 null이다', () async {
    expect(await lookup(_seoul), isNull);
    expect(
      await lookup(
        _asanStation,
        query: const AiNearbyCityBusQuery(routeNumber: '24'),
      ),
      isNull,
    );
  });

  group('서버 AI가 넘긴 질문', () {
    late List<http.Request> sent;

    AiChatViewModel build({
      required Map<String, dynamic> Function(int turn) lookupArgs,
      ({double latitude, double longitude})? position,
      Map<String, List<Bus>> live = const {},
    }) {
      sent = [];
      final mockHttp = http_testing.MockClient((request) async {
        if (request.url.path == '/api/app-config') {
          return http.Response(jsonEncode({'ai_enabled': true}), 200);
        }
        if (request.url.path == '/api/ai/quota') {
          return http.Response('{}', 404);
        }
        sent.add(request);
        final signal = jsonEncode({
          'tool': 'get_city_bus',
          'args': lookupArgs(sent.length),
        });
        return http.Response.bytes(
          utf8.encode(
            'event: local_lookup\ndata: $signal\n\n'
            'event: done\ndata: {"text": "", "corrected": false}\n\n',
          ),
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        );
      });
      return Get.put(
        AiChatViewModel(
          client: HybridHsroAiClient(
            serverClient: ServerHsroAiClient(
              httpClient: mockHttp,
              appConfigRepository: AppConfigRepository(
                client: mockHttp,
                baseUrl: 'http://127.0.0.1:8000',
              ),
              baseUrl: 'http://127.0.0.1:8000',
              appCheckTokenProvider: () async => null,
              installIdProvider: () async => 'test-install-uuid',
              campusProvider: () => '아산',
            ),
            onDeviceClient: _NoOnDeviceAi(),
          ),
          shuttleRepository: _NoShuttle(),
          busTimesLoader: () async => _times,
          cityBusLiveFetcher: () async => live,
          cityBusStopsLoader: _bundledStops,
          nowProvider: () => DateTime(2026, 12, 21, 6, 10),
          positionProvider: () async => position,
        ),
      );
    }

    testWidgets('앱이 현재 위치로 답하고, 찾은 정류장은 다음 질문에도 서버로 보내지 않는다', (
      tester,
    ) async {
      final live = {
        '24_UP': [await _busBefore('24_UP', _terminal, 3)],
      };
      final vm = build(
        lookupArgs: (_) => {'route': '24'},
        position: _terminal,
        live: live,
      );
      await vm.checkAvailability();
      await vm.sendMessage('24번 언제 와?');

      expect(sent.single.headers['X-AI-Local-Lookup'], '2');
      final answer = vm.messages.last;
      final card = answer.cards.single as AiCityBusCard;
      final stopName = card.referenceStopName!;
      expect(answer.isError, isFalse);
      expect(answer.isThinking, isFalse);
      expect(answer.text, contains('24번이 '));
      expect(vm.pendingClarification.value, isNull);

      await tester.pumpWidget(
        GetMaterialApp(home: Scaffold(body: AiInfoCardView(card: card, onReverseShuttle: (_) async {}))),
      );
      expect(find.text('현재 위치 기준'), findsOneWidget);
      expect(find.text('$stopName 정류장'), findsWidgets);
      expect(find.text('천안캠퍼스 방면'), findsOneWidget);
      // 오는 버스가 없는 반대 방향도 구역을 남기고 다음 출발을 알려준다.
      expect(find.text('동우아파트 방면'), findsOneWidget);
      expect(find.text('지금 오는 버스가 없어요'), findsOneWidget);
      // 위치를 기기에서만 썼다는 안내는 생각 과정이 아니라 카드 아래에 보인다.
      final notice = find.text('현재 위치로 기기에서 직접 답했어요');
      expect(notice, findsOneWidget);
      expect(
        tester.getTopLeft(notice).dy,
        greaterThan(tester.getBottomLeft(find.text('천안캠퍼스 방면')).dy),
      );
      final reason = find.textContaining('현재 위치 좌표를 서버로 전송하지 않아요');
      expect(reason, findsNothing);
      await tester.tap(find.text('왜 클라우드에서 답변하지 않나요?'));
      await tester.pump();
      expect(reason, findsOneWidget);
      await tester.tap(find.text('왜 클라우드에서 답변하지 않나요?'));
      await tester.pump();
      expect(reason, findsNothing);
      expect(
        answer.steps.any((s) => (s.detail ?? '').contains('서버')),
        isFalse,
      );

      await vm.sendMessage('버스 지금은 어디야?');
      final body = jsonDecode(utf8.decode(sent.last.bodyBytes)) as Map;
      expect(body['message'], '버스 지금은 어디야?');
      expect(body['recent_context'], isNull);
      expect((body['history'] as List).map((h) => h['text']), [
        '24번 언제 와?',
        '현재 위치에서 가까운 정류장 기준으로 시내버스를 안내했어요.',
      ]);
      for (final request in sent) {
        final raw = '${request.url} ${request.headers} ${utf8.decode(request.bodyBytes)}';
        expect(raw.contains(stopName), isFalse, reason: raw);
        expect(raw.contains('36.8'), isFalse, reason: raw);
      }
    });

    testWidgets('위치를 못 쓰거나 근처에 정류장이 없으면 이유를 알리고 캠퍼스 기준으로 답한다', (
      tester,
    ) async {
      for (final (position, reason) in [
        (null, '현재 위치를 확인할 수 없어'),
        (_seoul, '근처에서 24번 정류장을 찾지 못해'),
      ]) {
        final vm = build(
          lookupArgs: (_) => {'route': '24', 'campus': '천안'},
          position: position,
        );
        await vm.checkAvailability();
        await vm.sendMessage('24번 언제 와?');
        final answer = vm.messages.last;
        expect(answer.text, startsWith('$reason 캠퍼스 기준으로 알려드려요.'));
        expect(answer.isError, isFalse);
        final card = answer.cards.single as AiCityBusCard;
        expect(card.isFromCurrentLocation, isFalse);
        await tester.pumpWidget(
          GetMaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: AiInfoCardView(
                  card: card,
                  onReverseShuttle: (_) async {},
                ),
              ),
            ),
          ),
        );
        expect(find.text('현재 위치로 기기에서 직접 답했어요'), findsNothing);
        expect(card.campus, '천안');
        await Get.delete<AiChatViewModel>();
      }
    });
  });
}

class _NoOnDeviceAi extends HsroAiClient {
  @override
  Future<bool> isAvailable() async => false;
  @override
  Future<void> initialize({
    AiThoughtStepCallback? onStep,
    AiInfoCardCallback? onCard,
    AiSuggestionsCallback? onSuggestions,
    AiClarificationCallback? onClarification,
  }) async {}
  @override
  Stream<String> generateStream(String prompt) => const Stream.empty();
  @override
  Future<void> stopGeneration() async {}
  @override
  Future<void> reset() async {}
  @override
  Future<void> dispose() async {}
}
