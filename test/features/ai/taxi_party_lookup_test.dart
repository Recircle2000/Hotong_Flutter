import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/core/network/authenticated_api_client.dart';
import 'package:hsro/core/repository/app_config_repository.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/services/ai_service.dart';
import 'package:hsro/features/ai/services/server_ai_client.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/ai/widgets/ai_info_cards.dart';
import 'package:hsro/features/shuttle/models/shuttle_models.dart';
import 'package:hsro/features/shuttle/repository/shuttle_repository.dart';
import 'package:hsro/features/taxi/repository/taxi_repository.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart' as http_testing;
import 'package:shared_preferences/shared_preferences.dart';

import '../taxi/taxi_test_api.dart';

final _now = DateTime(2026, 12, 21, 13);

const _names = ['아산캠퍼스', '천안캠퍼스', '천안아산역', '두정역', '천안터미널', '천안역'];

final _locations = [
  for (final (i, name) in _names.indexed)
    {
      'id': i + 1,
      'name': name,
      'category': 'station',
      'sort_order': i,
      'is_active': true,
    },
];

class _TaxiServer {
  _TaxiServer({this.times = const [], this.myParty = false, this.error});

  /// 모집 중인 팟의 출발 시각(오늘 HH:mm).
  final List<String> times;
  final bool myParty;
  final Exception? error;
  final requests = <Uri>[];

  late final repository = TaxiRepository(
    baseUrl: 'http://taxi.test',
    client: http_testing.MockClient((request) async {
      if (error case final error?) throw error;
      requests.add(request.url);
      final Object body = request.url.path.endsWith('/locations')
          ? _locations
          : {
              'locations': null,
              'parties': {
                'items': [for (final time in times) _party(time)],
                'next_cursor': null,
              },
              'my_parties': [
                if (myParty) {..._party('20:00'), 'id': 'mine'},
              ],
              'recent_chats': [],
              'history': null,
              'restriction': {
                'user_key': 'a1b2c3',
                'suspension': null,
                'notice': null,
                'terms_required': false,
              },
            };
      return http.Response.bytes(utf8.encode(jsonEncode(body)), 200);
    }),
  );

  static Map<String, Object?> _party(String time) => {
    ...TaxiTestApi().party('party-$time'),
    'departure_at': DateTime.parse(
      '2026-12-21 $time:00',
    ).toUtc().toIso8601String(),
  };
}

class _NoShuttle extends ShuttleRepository {
  @override
  Future<List<ShuttleStation>> fetchStations({int? stationId}) async =>
      const [];
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  tearDown(Get.reset);

  Future<({AiTaxiPartyCard? card, String text})> lookup(
    _TaxiServer server,
    AiTaxiPartyQuery query, {
    DateTime? now,
  }) => lookupTaxiParties(
    repository: server.repository,
    query: query,
    now: now ?? _now,
  );

  const asked = AiTaxiPartyQuery(
    departure: '아산캠퍼스',
    destination: '천안아산역',
    date: '2026-12-21',
    time: '18:00',
  );

  test('물어본 시각 앞뒤 30분에 출발하는 팟만 고른다', () async {
    final server = _TaxiServer(times: ['18:40', '18:30', '17:30', '17:20']);
    final result = await lookup(server, asked);
    expect(result.card!.parties.map((p) => p.id), [
      'party-17:30',
      'party-18:30',
    ]);
    expect(result.card!.isOtherTime, isFalse);
    expect(result.text, contains('2개 있어요'));
    expect(server.requests.last.queryParameters, {
      'date': '2026-12-21',
      'include_unavailable': 'false',
      'departure_location_id': '1',
      'destination_location_id': '3',
    });
  });

  test('그 시간에 없으면 다른 시간의 팟을 보여주고 만들 조건을 채운다', () async {
    final other = await lookup(_TaxiServer(times: ['20:00']), asked);
    expect(other.card!.isOtherTime, isTrue);
    expect(other.card!.parties.single.id, 'party-20:00');
    expect(other.text, contains('아직 없어요'));

    final empty = (await lookup(_TaxiServer(), asked)).card!;
    expect(empty.parties, isEmpty);
    expect(empty.draft!.departureLocationId, 1);
    expect(empty.draft!.destinationLocationId, 3);
    expect(empty.draft!.departureAt, DateTime(2026, 12, 21, 18));
  });

  test('그 시간에 없으면 이른 순서가 아니라 가까운 순서로 고른다', () async {
    Future<List<String>> nearby(
      List<String> times,
      AiTaxiPartyQuery query,
    ) async {
      final card = (await lookup(_TaxiServer(times: times), query)).card!;
      expect(card.isOtherTime, isTrue);
      return card.parties.map((p) => p.id.replaceFirst('party-', '')).toList();
    }

    // 고르는 기준은 가까운 순서지만 보여주는 순서는 출발 시각이다.
    expect(
      await nearby([
        '13:10',
        '14:00',
        '15:00',
        '17:20',
        '19:20',
        '21:20',
      ], const AiTaxiPartyQuery(time: '18:00')),
      ['15:00', '17:20', '19:20'],
    );
    expect(
      await nearby([
        '13:10',
        '14:00',
        '15:00',
        '16:00',
      ], const AiTaxiPartyQuery(afterTime: '18:00')),
      ['14:00', '15:00', '16:00'],
    );
    expect(
      await nearby([
        '17:00',
        '18:00',
        '19:00',
        '20:00',
      ], const AiTaxiPartyQuery(beforeTime: '15:00')),
      ['17:00', '18:00', '19:00'],
    );
    expect(
      await nearby([
        '13:10',
        '14:00',
        '16:10',
        '17:00',
      ], const AiTaxiPartyQuery(afterTime: '15:00', beforeTime: '16:00')),
      ['14:00', '16:10', '17:00'],
    );
  });

  test('시각 범위와 지난 시각, 이미 참여 중인 팟을 구분한다', () async {
    const times = ['14:00', '17:00', '19:00'];
    final after = await lookup(
      _TaxiServer(times: times),
      const AiTaxiPartyQuery(afterTime: '17:00'),
    );
    expect(after.card!.parties, hasLength(2));
    final before = await lookup(
      _TaxiServer(times: times),
      const AiTaxiPartyQuery(beforeTime: '17:00'),
    );
    expect(before.card!.parties, hasLength(2));

    final passed = await lookup(
      _TaxiServer(times: times),
      const AiTaxiPartyQuery(time: '09:00'),
    );
    expect(passed.text, startsWith('말씀하신 시각은 이미 지나서'));
    expect(passed.card!.parties, hasLength(3));
    expect(passed.card!.draft!.departureAt, isNull);

    final joined = await lookup(_TaxiServer(myParty: true), asked);
    expect(joined.card!.myPartyId, 'mine');
    expect(joined.text, contains('이미 참여 중인 팟'));
  });

  test('모르는 장소, 같은 장소, 만들 수 없는 날짜는 이유를 알린다', () async {
    for (final (query, reason) in const [
      (AiTaxiPartyQuery(destination: '서울역'), '"서울역"에 맞는'),
      // 여러 거점에 걸리는 이름은 마음대로 고르지 않는다.
      (AiTaxiPartyQuery(destination: '천안'), '"천안"에 맞는'),
      (AiTaxiPartyQuery(departure: '천안역', destination: '천안역'), '출발지와 도착지가 같아요'),
      (AiTaxiPartyQuery(date: '2026-12-23'), '오늘과 내일'),
      (AiTaxiPartyQuery(date: '2026-12-20'), '오늘과 내일'),
    ]) {
      final server = _TaxiServer();
      final result = await lookup(server, query);
      expect(result.card, isNull, reason: reason);
      expect(result.text, contains(reason));
      expect(server.requests, hasLength(1), reason: reason);
    }
  });

  group('서버 AI가 넘긴 질문', () {
    late List<http.Request> sent;

    Future<AiChatViewModel> ask(
      _TaxiServer server, {
      String answer = '',
    }) async {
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
          'tool': 'find_taxi_party',
          'args': {
            'departure': '아산캠퍼스',
            'destination': '천안아산역',
            'date': '2026-12-21',
            'time': '18:00',
          },
        });
        final delta = answer.isEmpty
            ? ''
            : 'event: delta\ndata: ${jsonEncode({'text': answer})}\n\n';
        return http.Response.bytes(
          utf8.encode(
            'event: local_lookup\ndata: $signal\n\n$delta'
            'event: done\ndata: ${jsonEncode({'text': answer, 'corrected': false})}\n\n',
          ),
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
              appCheckTokenProvider: () async => null,
              installIdProvider: () async => 'test-install-uuid',
              campusProvider: () => '아산',
            ),
            onDeviceClient: _NoOnDeviceAi(),
          ),
          shuttleRepository: _NoShuttle(),
          taxiRepository: server.repository,
          nowProvider: () => _now,
        ),
      );
      await vm.checkAvailability();
      await vm.sendMessage('6시에 천안아산역 택시팟 있어?');
      return vm;
    }

    Future<void> show(WidgetTester tester, AiInfoCard card) =>
        tester.pumpWidget(
          GetMaterialApp(
            home: Scaffold(
              body: AiInfoCardView(card: card, onReverseShuttle: (_) async {}),
            ),
          ),
        );

    testWidgets('앱이 팟을 보여주고, 팟 정보는 다음 질문에도 서버로 보내지 않는다', (tester) async {
      final vm = await ask(_TaxiServer(times: ['18:10']));
      final answer = vm.messages.last;
      expect(answer.isError, isFalse);
      expect(answer.isThinking, isFalse);
      expect(answer.text, contains('18:10에 출발하고 2자리 남았어요'));
      await show(tester, answer.cards.single);
      expect(find.text('18:10'), findsOneWidget);
      expect(find.text('정문 택시승강장'), findsOneWidget);
      expect(find.text('이 조건으로 만들기'), findsOneWidget);

      await vm.sendMessage('그럼 7시는?');
      final body = jsonDecode(utf8.decode(sent.last.bodyBytes)) as Map;
      expect(body['message'], '그럼 7시는?');
      expect(body['recent_context'], isNull);
      expect((body['history'] as List).last['text'], '택시팟을 앱에서 조회해 안내했어요.');
      for (final request in sent) {
        final raw = utf8.decode(request.bodyBytes);
        for (final secret in ['18:10', '정문 택시승강장', 'party-', 'H7KP']) {
          expect(raw.contains(secret), isFalse, reason: raw);
        }
      }
    });

    testWidgets('로그인하지 않았으면 로그인 버튼을 보여준다', (tester) async {
      final vm = await ask(
        _TaxiServer(error: AuthenticationRequiredException()),
      );
      expect(vm.messages.last.isError, isFalse);
      expect(vm.messages.last.text, contains('로그인해야'));
      await show(tester, vm.messages.last.cards.single);
      expect(find.text('로그인하기'), findsOneWidget);
      expect(find.text('이 조건으로 만들기'), findsNothing);
    });

    testWidgets('다른 정보도 물었으면 서버 답변 뒤에 붙인다', (tester) async {
      final vm = await ask(
        _TaxiServer(times: ['18:10']),
        answer: '오늘 저녁은 맑아요.',
      );
      final answer = vm.messages.last;
      expect(answer.text, startsWith('오늘 저녁은 맑아요.\n\n'));
      expect(answer.text, contains('18:10에 출발'));
      expect(answer.cards.whereType<AiTaxiPartyCard>(), hasLength(1));
      expect(answer.serverHistoryText, isNot(contains('18:10')));
      expect(answer.serverHistoryText, contains('오늘 저녁은 맑아요.'));
    });

    testWidgets('조회에 실패하면 오류로 알린다', (tester) async {
      final vm = await ask(_TaxiServer(error: http.ClientException('끊김')));
      expect(vm.messages.last.isError, isTrue);
      expect(vm.messages.last.isThinking, isFalse);
      expect(vm.messages.last.cards, isEmpty);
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
