import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hsro/features/home/widgets/home_campus_toggle.dart';
import 'package:hsro/features/settings/viewmodel/settings_viewmodel.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(Get.reset);

  testWidgets('세로 토글은 아캠 아래에 천캠을 두고 누르면 캠퍼스를 바꾼다', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (_) async => null,
    );
    final settings = Get.put(SettingsViewModel());
    settings.selectedCampus.value = '아산';
    await tester.pumpWidget(
      MaterialApp(
        home: Row(
          children: [
            HomeCampusToggle(settingsViewModel: settings, axis: Axis.vertical),
          ],
        ),
      ),
    );
    final asan = tester.getCenter(find.text('아캠'));
    final cheonan = tester.getCenter(find.text('천캠'));
    expect(asan.dx, closeTo(cheonan.dx, 1));
    expect(asan.dy, lessThan(cheonan.dy));

    await tester.tap(find.text('천캠'));
    await tester.pumpAndSettle();
    expect(settings.selectedCampus.value, '천안');
  });
}
