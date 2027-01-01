import 'package:flutter_test/flutter_test.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/viewmodel/ai_conversation_context.dart';

/// 현재 위치로 찾은 정류장. 서버로 보내는 글 어디에도 나오면 안 된다.
const _nearbyStop = '천안아산역';

const _shuttleCard = AiShuttleJourneyCard(
  origin: '아산캠퍼스',
  destination: '천안역',
  dateLabel: '오늘 · 12월 21일(월)',
  scheduleType: '방학',
  totalCount: 1,
  journeys: [],
);

AiChatMessage _message(
  String id,
  AiMessageRole role,
  String text, {
  bool keepOnDevice = false,
  String? serverHistoryText,
  List<AiInfoCard> cards = const [],
}) => AiChatMessage(
  id: id,
  role: role,
  text: text,
  createdAt: DateTime(2026, 12, 21),
  keepOnDevice: keepOnDevice,
  serverHistoryText: serverHistoryText,
  cards: cards,
);

void main() {
  final nearby = resolveNearbyAiPlace(latitude: 36.7944, longitude: 127.1044);

  AiTurnPrompt compose(
    String text, {
    required bool isServerBacked,
    bool? serverCanAnswer,
    List<AiChatMessage> messages = const [],
  }) => composeAiTurnPrompt(
    text,
    messages: messages,
    recentCards: findRecentAiCards(
      messages,
      excludeIds: const {},
      isServerBacked: isServerBacked,
    ),
    isTyped: true,
    isServerBacked: isServerBacked,
    serverCanAnswer: serverCanAnswer ?? isServerBacked,
    nearbyPlace: nearby,
  );

  test('서버를 거치는 질문에는 현재 위치를 넣지 않는다', () {
    expect(nearby!.stationName, contains(_nearbyStop));
    const question = '아산캠퍼스 가는 셔틀 언제야?';

    final onDevice = compose(question, isServerBacked: false);
    expect(onDevice.locationRewrite, isNotNull);
    expect(onDevice.text, contains(_nearbyStop));

    // 한도를 다 써서 기기 내 AI가 답하더라도 질문은 서버를 먼저 거친다.
    for (final serverCanAnswer in [true, false]) {
      final prompt = compose(
        question,
        isServerBacked: true,
        serverCanAnswer: serverCanAnswer,
      );
      expect(prompt.locationRewrite, isNull);
      expect(prompt.text, question);
    }
  });

  test('기기에서만 처리한 대화는 서버에 보내는 기록과 문맥에서 빠진다', () {
    final messages = [
      _message('1', AiMessageRole.user, '천안역 가는 셔틀'),
      _message(
        '2',
        AiMessageRole.assistant,
        '14:20이에요. [[card:shuttle]]',
        cards: const [_shuttleCard],
      ),
      _message(
        '3',
        AiMessageRole.user,
        '$_nearbyStop에서 출발',
        keepOnDevice: true,
      ),
      _message(
        '4',
        AiMessageRole.assistant,
        '$_nearbyStop에서 08:20에 출발해요.',
        keepOnDevice: true,
        serverHistoryText: '앱에서 안내했어요.',
        cards: const [
          AiShuttleJourneyCard(
            origin: _nearbyStop,
            destination: '아산캠퍼스',
            dateLabel: '오늘 · 12월 21일(월)',
            scheduleType: '방학',
            totalCount: 0,
            journeys: [],
          ),
        ],
      ),
    ];

    final history = buildAiServerHistory(messages, excludeIds: const {});
    expect(history.map((h) => h.text), [
      '천안역 가는 셔틀',
      '14:20이에요.',
      '앱에서 안내했어요.',
    ]);

    final cards = findRecentAiCards(
      messages,
      excludeIds: const {},
      isServerBacked: true,
    );
    expect(cards.latest, same(_shuttleCard));
    expect(buildAiRecentContext(cards), isNot(contains(_nearbyStop)));

    final prompt = compose('막차는?', isServerBacked: true, messages: messages);
    expect(prompt.text, isNot(contains(_nearbyStop)));

    // 기기 내 AI는 같은 대화를 이어받을 수 있다.
    expect(
      compose('막차는?', isServerBacked: false, messages: messages).text,
      contains(_nearbyStop),
    );
  });

  test('선택지로 고른 질문에는 이전 조건을 덧붙이지 않는다', () {
    final messages = [
      _message('1', AiMessageRole.user, '천안역 가는 셔틀'),
      _message('2', AiMessageRole.assistant, '답', cards: const [_shuttleCard]),
    ];
    final recentCards = findRecentAiCards(
      messages,
      excludeIds: const {},
      isServerBacked: true,
    );
    AiTurnPrompt ask({required bool isTyped}) => composeAiTurnPrompt(
      '막차는?',
      messages: messages,
      recentCards: recentCards,
      isTyped: isTyped,
      isServerBacked: true,
      serverCanAnswer: true,
    );
    expect(ask(isTyped: true).text, '막차는?\n(아산캠퍼스에서 천안역 가는 셔틀)');
    expect(ask(isTyped: false).text, '막차는?');
  });
}
