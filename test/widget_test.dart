import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_home/data/models/device_command.dart';
import 'package:smart_home/data/models/history_point.dart';
import 'package:smart_home/data/models/system_mode.dart';
import 'package:smart_home/main.dart';
import 'package:smart_home/pages/history_page.dart';
import 'package:smart_home/pages/home_page.dart';
import 'package:smart_home/widgets/actuator_toggle_action.dart';

import 'support/fakes.dart';

void main() {
  late FakeSmartHomeRepository repo;
  late FakeHistoryRepository history;

  Future<void> pumpApp(WidgetTester tester, {SystemMode? mode}) async {
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    repo = FakeSmartHomeRepository();
    history = FakeHistoryRepository();
    await tester.pumpWidget(
      SmartHome(repository: repo, historyRepository: history),
    );
    await tester.pump();
    if (mode != null) {
      repo.states.add(deviceState(seq: 1, mode: mode));
      await tester.pump(const Duration(milliseconds: 700));
    }
  }

  testWidgets('shows syncing state until the device reports', (tester) async {
    await pumpApp(tester);
    expect(find.textContaining('Syncing esp32-01'), findsOneWidget);
    repo.states.add(deviceState(seq: 1));
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('Fan'), findsOneWidget);
    expect(find.text('Heater'), findsOneWidget);
  });

  testWidgets('AUTO: toggles locked, explain why, send nothing', (
    tester,
  ) async {
    await pumpApp(tester, mode: SystemMode.auto);
    await tester.tap(find.byType(ActuatorToggle).first);
    await tester.pump();
    expect(find.textContaining('AUTO mode is active'), findsOneWidget);
    expect(repo.sent, isEmpty);
    expect(find.text('Automatic control'), findsNWidgets(2));
  });

  testWidgets('MANUAL: toggle sends command, shows pending, keeps confirmed '
      'value until device confirms', (tester) async {
    await pumpApp(tester, mode: SystemMode.manual);
    await tester.tap(find.byType(ActuatorToggle).at(1)); // heater
    await tester.pump();
    expect(repo.sent.single.target, CommandTarget.heater);
    expect(find.text('Turning ON…'), findsOneWidget);
    expect(
      tester.widget<ActuatorToggle>(find.byType(ActuatorToggle).at(1)).value,
      isFalse,
    );

    repo.states.add(deviceState(seq: 2, heaterOn: true));
    await tester.pump(const Duration(milliseconds: 700));
    expect(
      tester.widget<ActuatorToggle>(find.byType(ActuatorToggle).at(1)).value,
      isTrue,
    );
    expect(find.text('Turning ON…'), findsNothing);
  });

  testWidgets('mode selector sends a mode command', (tester) async {
    await pumpApp(tester, mode: SystemMode.auto);
    await tester.tap(find.text('MAN'));
    await tester.pump();
    expect(repo.sent.single.mode, SystemMode.manual);
  });

  testWidgets('drawer opens, Home closes it, History navigates once', (
    tester,
  ) async {
    await pumpApp(tester, mode: SystemMode.auto);
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(find.text('OUK IoT'), findsOneWidget);

    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    expect(find.text('OUK IoT'), findsNothing);
    expect(find.byType(HomePage), findsOneWidget);

    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.byType(HistoryPage), findsOneWidget);
    expect(find.text('OUK IoT'), findsNothing, reason: 'drawer closed');
    expect(history.requestedFrom, hasLength(1));
    expect(find.textContaining('No readings logged'), findsOneWidget);

    // Back returns straight to Home (drawer was popped, no duplicate route).
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(HistoryPage), findsNothing);
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.text('OUK IoT'), findsNothing);
  });

  testWidgets('History renders both charts from real records', (tester) async {
    await pumpApp(tester, mode: SystemMode.auto);
    final now = DateTime.now();
    history.result = [
      for (var i = 0; i < 30; i++)
        HistoryPoint(
          time: now.subtract(Duration(minutes: 30 - i)),
          temperature: 22 + i / 10,
          humidity: 50,
        ),
    ];
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('Temperature'), findsOneWidget);
    expect(find.text('Relative humidity'), findsOneWidget);
    expect(find.textContaining('30 readings'), findsOneWidget);
  });

  testWidgets('History error state offers retry', (tester) async {
    await pumpApp(tester, mode: SystemMode.auto);
    history.error = Exception('boom');
    Navigator.of(tester.element(find.byType(HomePage))).pushNamed('/history');
    await tester.pumpAndSettle();
    expect(find.textContaining('boom'), findsOneWidget);
    history.error = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No readings logged'), findsOneWidget);
  });

  testWidgets('advice banner offers a fix in MANUAL mode', (tester) async {
    await pumpApp(tester);
    repo.states.add(
      deviceState(seq: 1, mode: SystemMode.manual, fanOn: true, fanSpeed: 300),
    );
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.textContaining('fan can be turned off'), findsOneWidget);

    await tester.tap(find.text('Turn fan off'));
    await tester.pump();
    expect(repo.sent.single.target, CommandTarget.fan);
    expect(repo.sent.single.on, isFalse);
  });

  testWidgets('advice banner can be dismissed', (tester) async {
    await pumpApp(tester);
    repo.states.add(
      deviceState(
        seq: 1,
        mode: SystemMode.manual,
        heaterOn: true,
        status: 'HOT',
      ),
    );
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byKey(const Key('adviceBanner')), findsOneWidget);
    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pump();
    expect(find.byKey(const Key('adviceBanner')), findsNothing);
  });
}
