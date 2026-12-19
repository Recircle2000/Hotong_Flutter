import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hsro/core/utils/status_bar_space.dart';
import 'package:hsro/features/city_bus/view/components/route_title.dart';
import 'package:hsro/shared/widgets/app_top_bar.dart';

void main() {
  tearDown(() => StatusBarSpace.leading.value = 0);

  const body = Key('body');

  Widget app({
    double scale = 1,
    Widget title = const Text('아주 긴 제목이 들어가도 시계를 가리지 않는다'),
  }) => MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        padding: const EdgeInsets.only(top: 82),
        viewPadding: const EdgeInsets.only(top: 82),
        textScaler: TextScaler.linear(scale),
      ),
      child: StatusBarRowScope(child: child!),
    ),
    home: Scaffold(
      appBar: AppTopBar(
        centerTitle: true,
        leading: const BackButton(),
        title: title,
        actions: [
          IconButton(icon: const Icon(Icons.share), onPressed: () {}),
        ],
      ),
      body: const SizedBox.expand(key: body),
    ),
  );

  Future<void> useDuo(WidgetTester tester) async {
    tester.view.physicalSize = const Size(466, 678);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  for (final scale in [1.0, 3.0]) {
    testWidgets('상태바 왼쪽이 비면 배율 $scale에서도 앱바를 그 안에 둔다', (tester) async {
      await useDuo(tester);
      StatusBarSpace.leading.value = 266;
      await tester.pumpWidget(app(scale: scale));

      expect(tester.takeException(), isNull);
      expect(tester.getCenter(find.byType(BackButton)).dy, 48);
      expect(
        tester.getRect(find.byType(Text)).right,
        lessThanOrEqualTo(tester.getRect(find.byIcon(Icons.share)).left),
      );
      expect(
        tester.getRect(find.widgetWithIcon(IconButton, Icons.share)).right,
        lessThanOrEqualTo(266),
      );
      expect(tester.getTopLeft(find.byKey(body)).dy, 76);
    });
  }

  testWidgets('빈자리가 없거나 좁으면 상태바 아래에 그대로 둔다', (tester) async {
    await useDuo(tester);
    for (final space in [0.0, 120.0]) {
      StatusBarSpace.leading.value = space;
      await tester.pumpWidget(app());
      await tester.pump();
      expect(tester.getCenter(find.byType(BackButton)).dy, 82 + 28);
      expect(tester.getTopLeft(find.byKey(body)).dy, 82 + 56);
    }
  });

  testWidgets('접거나 펴서 빈자리가 바뀌면 바로 다시 배치한다', (tester) async {
    await useDuo(tester);
    await tester.pumpWidget(app());
    StatusBarSpace.leading.value = 266;
    await tester.pump();
    expect(tester.getTopLeft(find.byKey(body)).dy, 76);
    StatusBarSpace.leading.value = 0;
    await tester.pump();
    expect(tester.getTopLeft(find.byKey(body)).dy, 138);
  });

  testWidgets('좁은 자리의 긴 노선 제목은 도착지까지 두 줄로 보여준다', (tester) async {
    await useDuo(tester);
    const title = CityBusRouteTitle(displayName: '순환5 (호서대학교 → 천안아산역)');
    await tester.pumpWidget(app(title: title));
    expect(find.text('호서대학교 → 천안아산역'), findsOneWidget);

    StatusBarSpace.leading.value = 266;
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('호서대학교 →\n천안아산역'), findsOneWidget);
  });
}
