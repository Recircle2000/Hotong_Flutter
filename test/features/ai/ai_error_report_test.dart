import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hsro/features/ai/services/ai_error_report_service.dart';
import 'package:hsro/features/ai/widgets/ai_error_report_sheet.dart';
import 'package:hsro/shared/widgets/auto_scroll_text.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({'hsro_ai_install_id': 'dev-test-1'});
  });

  group('AiErrorReportService', () {
    test('공백/개행뿐인 질문·답변은 폴백 문자열로 치환해 전송한다', () async {
      Map<String, dynamic>? sentBody;
      final client = MockClient((request) async {
        expect(request.url.path, '/api/ai/report');
        expect(request.headers['x-install-id'], 'dev-test-1');
        sentBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'id': 1, 'status': 'open'}), 201);
      });

      final service = AiErrorReportService(
        httpClient: client,
        baseUrl: 'https://api.example.com/',
      );
      await service.submitReport(
        reason: AiErrorReportReason.wrongTimetable,
        comment: '   추가 설명   ',
        userMessage: '   \n  ',
        aiAnswer: '\t  ',
        history: const [
          (role: 'user', text: '   '),
          (role: 'assistant', text: '정상 이전 답변'),
        ],
        steps: const [],
        cards: const [],
        campus: '아산',
      );

      expect(sentBody, isNotNull);
      expect(sentBody!['consent'], isTrue);
      expect(sentBody!['reason'], 'wrong_timetable');
      expect(sentBody!['comment'], '추가 설명');
      expect(sentBody!['user_message'], '(질문 없음)');
      expect(sentBody!['ai_answer'], '(답변 없음)');
      expect(sentBody!['history'], [
        {'role': 'assistant', 'text': '정상 이전 답변'},
      ]);
      expect(sentBody!.containsKey('latitude'), isFalse);
      expect(sentBody!.containsKey('longitude'), isFalse);
    });

    test('401 app_check_required 응답 시 1회 재시도해 성공한다', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        if (calls == 1) {
          return http.Response(
            jsonEncode({'detail': {'code': 'app_check_required'}}),
            401,
          );
        }
        return http.Response(jsonEncode({'id': 2, 'status': 'open'}), 201);
      });

      final service = AiErrorReportService(
        httpClient: client,
        baseUrl: 'https://api.example.com',
      );
      await service.submitReport(
        reason: AiErrorReportReason.other,
        userMessage: '질문',
        aiAnswer: '답변',
        history: const [],
        steps: const [],
        cards: const [],
      );

      expect(calls, 2);
    });
  });

  group('AiErrorReportSheet', () {
    testWidgets('사유 선택과 동의 체크가 모두 완료되어야 제출 버튼이 활성화된다', (tester) async {
      AiErrorReportReason? submittedReason;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showAiErrorReportSheet(
                    context,
                    onSubmit: (reason, comment) async {
                      submittedReason = reason;
                    },
                  );
                },
                child: const Text('열기'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('열기'));
      await tester.pumpAndSettle();

      FilledButton submitButton() =>
          tester.widget<FilledButton>(find.byType(FilledButton));

      expect(submitButton().onPressed, isNull);

      // 사유만 선택 -> 여전히 비활성
      await tester.tap(find.text(AiErrorReportReason.wrongTimetable.label));
      await tester.pumpAndSettle();
      expect(submitButton().onPressed, isNull);

      // 동의 체크 -> 활성화
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(submitButton().onPressed, isNotNull);

      await tester.tap(find.text('동의하고 제보하기'));
      await tester.pumpAndSettle();
      expect(submittedReason, AiErrorReportReason.wrongTimetable);
      expect(find.text('동의하고 제보하기'), findsNothing);
    });

    testWidgets('전송 중에는 PopScope로 시트 닫힘을 막는다', (tester) async {
      final completer = Completer<void>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () {
                  showAiErrorReportSheet(
                    context,
                    onSubmit: (_, __) => completer.future,
                  );
                },
                child: const Text('열기'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('열기'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(AiErrorReportReason.misunderstood.label));
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(find.text('동의하고 제보하기'));
      await tester.pump();

      final popScope = tester.widget<PopScope>(find.byType(PopScope).last);
      expect(popScope.canPop, isFalse);

      completer.complete();
      await tester.pumpAndSettle();
    });
  });

  testWidgets('AutoScrollText는 텍스트 변경 시 예외 없이 갱신된다', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 100,
            child: AutoScrollText(
              text: '짧은 글',
              style: const TextStyle(fontSize: 14),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 100,
            child: AutoScrollText(
              text: '아주 아주 아주 아주 길어서 스크롤이 필요한 안내 문구입니다',
              style: const TextStyle(fontSize: 14),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 4));
    expect(tester.takeException(), isNull);
  });
}
