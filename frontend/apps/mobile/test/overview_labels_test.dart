import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/data.dart';
import 'package:yanji_mobile/src/screens.dart';
import 'package:yanji_mobile/src/design_system.dart';

class QaSessionController extends SessionController {
  QaSessionController(super.ref) {
    state = const AsyncData(Session(
        user: {'id': 'student', 'display_name': '学生'},
        roles: ['student'],
        collaborationEnabled: true));
  }
}

void main() {
  testWidgets('overview metrics fit a narrow phone without clipping',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(ProviderScope(
        overrides: [
          sessionProvider.overrideWith((ref) => QaSessionController(ref)),
          dashboardProvider.overrideWith((ref) async => {
                'counters': {'tasks_total': 6, 'tasks_overdue': 0},
                'risks': []
              }),
          tasksProvider.overrideWith((ref) async => []),
          notificationsProvider.overrideWith((ref) async => []),
          papersProvider.overrideWith((ref) async => []),
        ],
        child: MaterialApp(
            theme: ResearchDesign.theme(),
            home: const Scaffold(body: OverviewScreen()))));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('任务总数'), findsOneWidget);
  });
  testWidgets('overview translates real risk and notification types',
      (tester) async {
    await tester.pumpWidget(ProviderScope(overrides: [
      sessionProvider.overrideWith((ref) => QaSessionController(ref)),
      dashboardProvider.overrideWith((ref) async => {
            'counters': {},
            'risks': [
              {'type': 'task_overdue', 'task_id': 'task'}
            ]
          }),
      tasksProvider.overrideWith((ref) async => []),
      papersProvider.overrideWith((ref) async => []),
      notificationsProvider.overrideWith((ref) async => [
            {'id': 'n1', 'type': 'stage_review', 'read_at': null},
            {'id': 'n2', 'type': 'task_reminder', 'read_at': 'today'},
          ]),
    ], child: const MaterialApp(home: Scaffold(body: OverviewScreen()))));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('有任务需要处理'), 250);
    expect(find.text('有任务需要处理'), findsOneWidget);
    expect(find.text('已超过截止时间，请检查进展'), findsOneWidget);
    await tester.scrollUntilVisible(find.byTooltip('消息'), -250);
    await tester.tap(find.byTooltip('消息'));
    await tester.pumpAndSettle();
    expect(find.text('阶段审阅'), findsOneWidget);
    expect(find.text('任务提醒'), findsOneWidget);
  });
}
