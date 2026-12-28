import 'package:flutter_test/flutter_test.dart';
import 'package:hsro/features/ai/tools/ai_tool_common.dart';
import 'package:hsro/features/ai/tools/ai_tools.dart';
import 'package:hsro/features/ai/tools/shuttle_time_parser.dart';

import 'ai_test_fakes.dart';

void main() {
  setUpAiTest();

  test(
    'tryBuildPreClarification은 모호한 셔틀·시내버스·지하철 질문에 시간 조건을 유지한 역질문 버튼을 만든다',
    () async {
      final shuttlePre = await tryBuildPreClarification(
        '오후 4시 이후 셔틀 시간표좀',
        shuttleRepository: FakeShuttleRepository(),
        nowProvider: () => DateTime(2026, 12, 21, 6, 10),
      );
      expect(shuttlePre, isNotNull);
      expect(shuttlePre!.clarification.question, '아산캠퍼스에서 어디로 가세요?');
      final labels = shuttlePre.clarification.suggestions
          .map((s) => s.label)
          .toList();
      expect(labels, containsAll(['천안캠퍼스', '천안아산역', '천안역', '전체 시간표']));
      final cheonanChip = shuttlePre.clarification.suggestions.firstWhere(
        (s) => s.label == '천안역',
      );
      expect(cheonanChip.prompt, '오후 4시 이후 셔틀 시간표좀\n(아산캠퍼스에서 천안역 가는 셔틀)');

      // 목적지나 '전체'가 명시되면 사전 역질문을 건너뛴다.
      expect(
        await tryBuildPreClarification(
          '아산캠퍼스 전체 셔틀 시간표 알려줘',
          shuttleRepository: FakeShuttleRepository(),
        ),
        isNull,
      );
      expect(
        await tryBuildPreClarification(
          '천안역 가는 셔틀 알려줘',
          shuttleRepository: FakeShuttleRepository(),
        ),
        isNull,
      );

      final busPre = await tryBuildPreClarification(
        '시내버스 시간표좀',
        shuttleRepository: FakeShuttleRepository(),
      );
      expect(busPre, isNotNull);
      expect(busPre!.clarification.question, '아산캠퍼스 시내버스, 어느 방면을 찾으세요?');
      expect(
        busPre.clarification.suggestions.map((s) => s.label),
        containsAll(['천안아산역(KTX)', '온양온천·터미널', '전체 시간표']),
      );

      final subPre = await tryBuildPreClarification(
        '상행 지하철 시간표좀',
        shuttleRepository: FakeShuttleRepository(),
      );
      expect(subPre, isNotNull);
      expect(subPre!.clarification.question, '어느 역 1호선 시간표를 볼까요?');
      expect(subPre.clarification.suggestions.map((s) => s.label).toList(), [
        '아산역 (천안아산)',
        '천안역',
      ]);
      final asanChip = subPre.clarification.suggestions.first;
      expect(asanChip.prompt, '상행 지하철 시간표좀\n(아산역 1호선 지하철)');
      expect(
        await tryBuildPreClarification(
          '천안아산역 지하철 알려줘',
          shuttleRepository: FakeShuttleRepository(),
        ),
        isNull,
      );
    },
  );

  test('buildHsroTurnPrompt는 평소엔 원문을 유지하고 날짜·산술 조건은 계산된 값으로 붙인다', () {
    final plain = buildHsroTurnPrompt(
      '천안역 다음 지하철 알려줘',
      nowProvider: () => DateTime(2026, 12, 21, 6, 15),
    );
    expect(plain, '천안역 다음 지하철 알려줘');

    final withDate = buildHsroTurnPrompt(
      '내일 첫차 셔틀 몇 시야?',
      nowProvider: () => DateTime(2026, 12, 21, 6, 15),
    );
    expect(withDate, '내일 첫차 셔틀 몇 시야?\n(조회 날짜: 2026-12-22(화))');

    final withWeekday = buildHsroTurnPrompt(
      '토요일 천안아산역 가는 셔틀',
      nowProvider: () => DateTime(2026, 12, 21, 15, 46),
    );
    expect(withWeekday, '토요일 천안아산역 가는 셔틀\n(조회 날짜: 2026-12-26(토))');

    final withOffset = buildHsroTurnPrompt(
      '정류장까지 15분 걸리는데 천안역 가는 다음 차',
      nowProvider: () => DateTime(2026, 12, 21, 15, 46),
    );
    expect(withOffset, '정류장까지 15분 걸리는데 천안역 가는 다음 차\n(계산 기준: 16:01 이후 출발)');
  });

  test(
    'resolveKoreanDate와 parseShuttleConstraints가 요일·상대시각·도착마감을 정확히 계산한다',
    () {
      final monday = DateTime(2026, 12, 21, 13, 0); // 월요일 13:00

      // 요일 계산: 월요일 기준 토요일=12/26, 다음 주 수요일=12/30
      expect(resolveKoreanDate('토요일 셔틀', monday)?.dateStr, '2026-12-26');
      expect(resolveKoreanDate('이번 주 토요일', monday)?.dateStr, '2026-12-26');
      expect(resolveKoreanDate('다음 주 수요일', monday)?.dateStr, '2026-12-30');
      expect(resolveKoreanDate('모레 첫차', monday)?.dateStr, '2026-12-23');
      expect(resolveKoreanDate('1월 2일 셔틀', monday)?.dateStr, '2027-01-02');

      // 구어체 시각("2시 반", "세 시")
      expect(
        parseKoreanClock(monday, '2시 반', now: monday, inferCampusAmPm: true),
        DateTime(2026, 12, 21, 14, 30),
      );
      expect(
        parseKoreanClock(monday, '세 시', now: monday, inferCampusAmPm: true),
        DateTime(2026, 12, 21, 15, 0),
      );

      // "15분 걸리는데", "75분 수업 끝나고", "2시 수업 75분짜리 끝나고"
      final walk = parseShuttleConstraints('정류장까지 15분 걸리는데 다음 차 언제야?', monday);
      expect(walk.afterTime, '13:15');
      expect(walk.intent, ShuttleQueryIntent.next);

      final classEnd = parseShuttleConstraints('75분 수업 끝나고 천안역 가는 셔틀', monday);
      expect(classEnd.afterTime, '14:15');

      final scheduledClass = parseShuttleConstraints(
        '2시 수업 75분짜리 끝나고 천안아산역 가는 차',
        monday,
      );
      expect(scheduledClass.afterTime, '15:15');

      // 도착 마감("3시까지 도착", "2시 반 KTX 10분 전까지 도착")
      final arrive3 = parseShuttleConstraints(
        '3시까지 천안아산역 도착하려면 몇 시 차 타야 돼?',
        monday,
      );
      expect(arrive3.intent, ShuttleQueryIntent.arriveBy);
      expect(arrive3.arriveBy, '15:00');

      final ktxBuf = parseShuttleConstraints(
        '2시 반 KTX 타야 하는데 10분 전까지 도착하려면?',
        monday,
      );
      expect(ktxBuf.intent, ShuttleQueryIntent.arriveBy);
      expect(ktxBuf.arriveBy, '14:20');
    },
  );

  test('detectAiToolDomains는 실시간 도메인을 구분하고 일반 인사·날짜 오인식을 피한다', () {
    expect(detectAiToolDomains('안녕하세요'), isEmpty);
    expect(detectAiToolDomains('고마워'), isEmpty);
    expect(detectAiToolDomains('너 뭐 할 수 있어?'), isEmpty);

    expect(detectAiToolDomains('아산캠퍼스에서 천안아산역 가는 다음 셔틀'), [
      AiToolDomain.shuttle,
    ]);
    expect(detectAiToolDomains('12월 24일 천안역 가는 셔틀 알려줘'), [
      AiToolDomain.shuttle,
    ]);
    expect(detectAiToolDomains('정류장까지 15분 걸리는데 천안역 가는 다음 차'), [
      AiToolDomain.shuttle,
    ]);
    expect(detectAiToolDomains('천안터미널 81번 위치좀'), [AiToolDomain.cityBus]);
    expect(detectAiToolDomains('천안아산역 1호선 상행 시간표'), [AiToolDomain.subway]);
    expect(detectAiToolDomains('오늘 아산캠퍼스 비 와?'), [AiToolDomain.weather]);
    expect(detectAiToolDomains('방학 셔틀 공지 알려줘'), [AiToolDomain.notices]);
    expect(detectAiToolDomains('천안역 가는 셔틀이랑 오늘 날씨 알려줘'), [
      AiToolDomain.shuttle,
      AiToolDomain.weather,
    ]);

    final shuttleArgs = inferShuttleFallbackArgs('아산캠퍼스에서 오후 4시 이후 천안역 가는 셔틀');
    expect(shuttleArgs['origin'], '아산캠퍼스');
    expect(shuttleArgs['destination'], '천안역');
  });

  test('parseAiDateLabel은 카드 날짜를 가장 가까운 해의 날짜로 되돌린다', () {
    final now = DateTime(2026, 12, 25, 7);
    expect(parseAiDateLabel('12월 28일(월)', now), DateTime(2026, 12, 28));
    expect(parseAiDateLabel('오늘 · 12월 25일(금)', now), DateTime(2026, 12, 25));
    expect(parseAiDateLabel('1월 2일(토)', now), DateTime(2027, 1, 2));
    expect(
      parseAiDateLabel('12월 31일(목)', DateTime(2027, 1, 1)),
      DateTime(2026, 12, 31),
    );
    expect(parseAiDateLabel('오늘', now), isNull);
  });
}
