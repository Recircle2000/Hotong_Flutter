import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/features/ai/models/ai_chat_message.dart';
import 'package:hsro/features/ai/models/ai_info_card.dart';
import 'package:hsro/features/ai/view/ai_chat_view.dart';
import 'package:hsro/features/ai/viewmodel/ai_chat_viewmodel.dart';
import 'package:hsro/features/ai/widgets/ai_aurora_backdrop.dart';
import 'package:hsro/features/ai/widgets/ai_first_visit_intro.dart';
import 'package:hsro/features/ai/widgets/ai_info_cards.dart';
import 'package:hsro/features/ai/widgets/home_ai_button.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'ai_test_fakes.dart';

void main() {
  setUpAiTest();

  testWidgets('창을 닫으면 배경빛이 홈 뒤에 남았다가 서서히 사라진다', (tester) async {
    final vm = Get.put(
      AiChatViewModel(
        client: FakeAiClient(available: true),
        shuttleRepository: FakeShuttleRepository(),
      ),
    );
    await vm.ensureInitialized();
    final afterglow = AiAuroraAfterglow();
    await tester.pumpWidget(
      GetMaterialApp(
        home: Stack(
          fit: StackFit.expand,
          children: [
            AiAuroraAfterglowLayer(afterglow: afterglow),
            Scaffold(
              backgroundColor: Colors.transparent,
              floatingActionButton: HomeAiButton(
                viewModel: vm,
                afterglow: afterglow,
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(afterglow.simulation, isNull);

    await tester.tap(find.byType(HomeAiButton));
    await tester.pumpAndSettle();
    expect(find.byType(AiChatView), findsOneWidget);
    expect(afterglow.isFading, isFalse);

    Get.back<void>();
    await tester.pump();
    for (var i = 0; i < 11; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.byType(AiChatView), findsNothing);
    expect(afterglow.isFading, isTrue);
    final midway = afterglow.simulation!.visibility;
    expect(midway, inExclusiveRange(0.3, 1.0));

    await tester.pump(const Duration(milliseconds: 300));
    expect(afterglow.simulation!.visibility, lessThan(midway));

    await tester.pumpAndSettle();
    expect(afterglow.simulation, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('덜 차오른 빛은 그 밝기에서부터 걷힌다', (tester) async {
    final afterglow = AiAuroraAfterglow();
    await tester.pumpWidget(
      MaterialApp(home: AiAuroraAfterglowLayer(afterglow: afterglow)),
    );
    afterglow
      ..hold(AiAuroraSimulation()..visibility = 0.4)
      ..release();
    await tester.pump();
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(afterglow.simulation!.visibility, lessThanOrEqualTo(0.4));
    }
    expect(afterglow.simulation!.visibility, inExclusiveRange(0.0, 0.4));

    await tester.pumpAndSettle();
    expect(afterglow.simulation, isNull);
  });

  group('처음 들어올 때의 시작 연출', () {
    Future<AiChatViewModel> open(
      WidgetTester tester, {
      bool reduceMotion = false,
    }) async {
      final vm = Get.put(
        AiChatViewModel(
          client: FakeAiClient(available: true),
          shuttleRepository: FakeShuttleRepository(),
        ),
      );
      await vm.checkAvailability();
      await tester.pumpWidget(
        GetMaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(disableAnimations: reduceMotion),
            child: child!,
          ),
          home: AiChatView(viewModel: vm),
        ),
      );
      await tester.pump();
      return vm;
    }

    double inputOpacity(WidgetTester tester) => tester
        .widget<Opacity>(
          find
              .ancestor(
                of: find.byType(TextField),
                matching: find.byType(Opacity),
              )
              .first,
        )
        .opacity;

    testWidgets('처음 한 번만 재생하고 끝나면 바로 입력할 수 있다', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final vm = await open(tester);
      expect(find.byType(AiFirstVisitIntroLayer), findsOneWidget);
      expect(inputOpacity(tester), 0);

      for (var i = 0; i < 35; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
      }
      expect(find.byType(AiFirstVisitIntroLayer), findsNothing);
      expect(inputOpacity(tester), 1);
      await tester.enterText(find.byType(TextField), '막차 몇 시야?');
      await tester.pump();
      expect(find.text('막차 몇 시야?'), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('ai_intro_seen'), isTrue);
      await vm.checkAvailability();
      expect(vm.consumeFirstVisit(), isFalse);
    });

    testWidgets('누르면 건너뛰고, 도중에 창을 닫아도 오류가 없다', (tester) async {
      SharedPreferences.setMockInitialValues({});
      await open(tester);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.tapAt(const Offset(200, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.byType(AiFirstVisitIntroLayer), findsNothing);
      expect(inputOpacity(tester), 1);

      Get.reset();
      await tester.pumpWidget(const SizedBox());
      SharedPreferences.setMockInitialValues({});
      await open(tester);
      await tester.pump(const Duration(milliseconds: 2400));
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });

    testWidgets('이미 봤거나 동작 줄이기를 켰으면 재생하지 않는다', (tester) async {
      await open(tester);
      expect(find.byType(AiFirstVisitIntroLayer), findsNothing);

      Get.reset();
      await tester.pumpWidget(const SizedBox());
      SharedPreferences.setMockInitialValues({});
      await open(tester, reduceMotion: true);
      expect(find.byType(AiFirstVisitIntroLayer), findsNothing);
      expect(inputOpacity(tester), 1);
    });
  });

  group('대화 화면의 움직임', () {
    const mondayCard = AiShuttleJourneyCard(
      origin: '아산캠퍼스',
      destination: '천안역',
      dateLabel: '12월 28일(월)',
      scheduleType: '방학(월-금)',
      totalCount: 1,
      journeys: [
        AiShuttleJourneyItem(
          departureTime: '07:40',
          arrivalTime: '08:13',
          routeName: '천안역 방면',
          durationMinutes: 33,
        ),
      ],
    );

    AiChatMessage message(int i, {List<AiInfoCard> cards = const []}) =>
        AiChatMessage(
          id: 'old_$i',
          role: cards.isEmpty ? AiMessageRole.user : AiMessageRole.assistant,
          text: '지난 말 $i',
          cards: cards,
          createdAt: DateTime(2026, 12, 25),
        );

    double opacityOf(WidgetTester tester, String text) => tester
        .widgetList<Opacity>(
          find.ancestor(of: find.text(text), matching: find.byType(Opacity)),
        )
        .fold(1, (value, widget) => value * widget.opacity);

    testWidgets('카드를 뒤집으면 카드에 적힌 날짜로 조회하고 카드 틀은 그대로 남는다', (tester) async {
      final repository = FakeShuttleRepository();
      final vm = AiChatViewModel(
        client: FakeAiClient(available: true),
        shuttleRepository: repository,
        nowProvider: () => DateTime(2026, 12, 25, 7),
      );
      vm.messages.add(message(0, cards: [mondayCard]));
      await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
      await tester.pumpAndSettle();

      final cardElement = tester.element(find.byType(AiInfoCardView));
      await tester.tap(find.byTooltip('출발·도착 바꾸기'));
      await tester.pump();
      await tester.pump();
      expect(opacityOf(tester, '셔틀 · 12월 28일(월)'), 1);
      await tester.pumpAndSettle();

      expect(repository.requestedJourneyDates.last, '2026-12-28');
      expect(find.text('천안역 → 아산캠퍼스'), findsOneWidget);
      expect(tester.element(find.byType(AiInfoCardView)), same(cardElement));
    });

    testWidgets('지난 대화로 올라가도 말풍선이 다시 등장하지 않는다', (tester) async {
      final vm = AiChatViewModel(
        client: FakeAiClient(available: true),
        shuttleRepository: FakeShuttleRepository(),
      );
      vm.messages.addAll([for (var i = 0; i < 40; i++) message(i)]);
      await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
      await tester.pumpAndSettle();
      expect(find.text('지난 말 39'), findsOneWidget);
      expect(find.text('지난 말 12'), findsNothing);

      await tester.drag(
        find.byKey(const ValueKey('chat_list')),
        const Offset(0, 1500),
      );
      await tester.pump();
      final visible = [
        for (var i = 0; i < 30; i++)
          if (find.text('지난 말 $i').evaluate().isNotEmpty) '지난 말 $i',
      ];
      expect(visible, isNotEmpty);
      for (final text in visible) {
        expect(opacityOf(tester, text), 1, reason: text);
      }
    });

    testWidgets('위를 읽는 동안에는 답변이 이어져도 끌려 내려가지 않는다', (tester) async {
      final controller = StreamController<String>();
      final vm = AiChatViewModel(
        client: FakeAiClient(
          available: true,
          streamFactory: (_, __) => controller.stream,
        ),
        shuttleRepository: FakeShuttleRepository(),
      );
      await vm.checkAvailability();
      vm.messages.addAll([for (var i = 0; i < 40; i++) message(i)]);
      await tester.pumpWidget(GetMaterialApp(home: AiChatView(viewModel: vm)));
      await tester.pump(const Duration(seconds: 1));

      Future<void> settle() async {
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      final list = find.byKey(const ValueKey('chat_list'));
      ScrollPosition position() => tester
          .state<ScrollableState>(
            find.descendant(of: list, matching: find.byType(Scrollable)).first,
          )
          .position;

      unawaited(vm.sendMessage('안녕'));
      await settle();
      controller.add('첫 줄\n\n둘째 줄\n\n셋째 줄\n\n');
      await settle();
      expect(find.textContaining('셋째 줄'), findsOneWidget);
      expect(position().extentAfter, lessThan(2));

      await tester.drag(list, const Offset(0, 600));
      await settle();
      final readingAt = position().pixels;
      controller.add('넷째 줄\n\n다섯째 줄\n\n여섯째 줄');
      await settle();
      expect(position().pixels, readingAt);

      // 맨 아래로 돌아오면 다시 따라간다.
      await tester.drag(list, const Offset(0, -3000));
      await settle();
      controller.add('\n\n일곱째 줄\n\n여덟째 줄\n\n아홉째 줄');
      await settle();
      expect(find.textContaining('아홉째 줄'), findsOneWidget);
      expect(position().extentAfter, lessThan(2));

      await controller.close();
      await settle();
    });
  });
}
