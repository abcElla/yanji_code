import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:yanji_mobile/src/app.dart';
import 'package:yanji_mobile/src/data.dart';
import 'package:yanji_mobile/src/design_system.dart';
import 'package:yanji_mobile/src/models.dart';
import 'package:yanji_mobile/src/research_followups.dart';
import 'package:yanji_mobile/src/screens.dart';
import 'improvement_support.dart';

void main() {
  for (final width in [320.0, 800.0, 1280.0]) {
    testWidgets('navigation remains usable at width $width with large text',
        (tester) async {
      tester.view.physicalSize = Size(width, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final router = GoRouter(initialLocation: '/overview', routes: [
        ShellRoute(
            builder: (context, state, child) => AppShell(child: child),
            routes: [
              GoRoute(
                  path: '/overview', builder: (context, state) => const OverviewScreen()),
              for (final path in ['work', 'library', 'ai-mentor', 'profile'])
                GoRoute(
                    path: '/$path',
                    builder: (context, state) => Center(child: Text('page-$path'))),
            ]),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(ProviderScope(
          overrides: [
            sessionProvider.overrideWith((ref) => TestSession(ref)),
            roleProvider.overrideWith((ref) => UserRole.student),
            dashboardProvider.overrideWith((ref) async => {
                  'counters': {
                    'tasks_total': 8,
                    'tasks_completed': 3,
                    'tasks_overdue': 1
                  },
                  'risks': []
                }),
            tasksProvider.overrideWith((ref) async => [
                  const ResearchTask(
                      id: 'task',
                      title: '完成第一组实验并整理结果，核对数据划分与实验设置',
                      type: '实验',
                      status: TaskStatus.inProgress,
                      dueLabel: '11 月 30 日截止',
                      description: '记录实验参数与对照结果。')
                ]),
            papersProvider.overrideWith((ref) async => []),
            researchFollowupsProvider
                .overrideWith((ref) => const AsyncData([])),
            assistantStagesProvider.overrideWith((ref, id) async => []),
          ],
          child: MaterialApp.router(
              theme: ResearchDesign.theme(),
              routerConfig: router,
              builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(textScaler: const TextScaler.linear(1.4)),
                  child: child!))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
          width < 840
              ? find.byType(NavigationBar)
              : find.byKey(const ValueKey('web-nav-/overview')),
          findsOneWidget);
      await tester.tap(find.text('资料'));
      await tester.pumpAndSettle();
      expect(find.text('page-library'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('总览'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('overview-brand')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
