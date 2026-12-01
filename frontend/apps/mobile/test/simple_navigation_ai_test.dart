import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/app.dart';
import 'package:yanji_mobile/src/ai_action.dart';
import 'package:yanji_mobile/src/data.dart';
import 'improvement_support.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  test('student groups reflect supplied metadata without inventing it', () {
    expect(studentDegree({'degree': 'master'}), '硕士生');
    expect(studentCohort({'enrollment_year': 2024}), '24级');
    expect(studentDegree({}), '未设置学历');
    expect(studentCohort({}), '未设置年级');
  });
  testWidgets('mentor tree groups students and selects work scope',
      (tester) async {
    RequestOptions? profileWrite;
    final api = ApiClient('http://localhost');
    api.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      if (r.method == 'PATCH') profileWrite = r;
      resolveData(r, h, {
        'students': [
          {
            'id': 's1',
            'display_name': '张同学',
            'degree': 'bachelor',
            'enrollment_year': 2024
          },
          {
            'id': 's2',
            'display_name': '李同学',
            'degree': 'master',
            'enrollment_year': 2025
          },
        ]
      });
    }));
    final container = testContainer(api, mentor: true);
    addTearDown(container.dispose);
    final router = GoRouter(initialLocation: '/work', routes: [
      GoRoute(
          path: '/work',
          builder: (_, __) => const Scaffold(
              body: SingleChildScrollView(child: MentorStudentTree())))
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: MaterialApp.router(routerConfig: router)));
    await tester.pumpAndSettle();
    expect(find.text('本科生'), findsOneWidget);
    expect(find.text('硕士生'), findsOneWidget);
    expect(find.text('24级'), findsOneWidget);
    await tester.tap(find.byTooltip('修改学历和年级').first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '2023');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(profileWrite!.path, '/students/s1/profile');
    expect(profileWrite!.data,
        {'degree': 'undergraduate', 'enrollment_year': 2023});
    await tester.tap(find.text('李同学'));
    await tester.pumpAndSettle();
    expect(container.read(selectedStudentProvider), 's2');
    expect(router.routeInformationProvider.value.uri.path, '/work');
    expect(tester.takeException(), isNull);
  });
  testWidgets('analysis stays inline and hides its launch button while pending',
      (tester) async {
    final pending = Completer<void>();
    final api = ApiClient('http://localhost');
    api.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) async {
      if (r.method == 'POST') {
        await pending.future;
        resolveData(r, h, {'run_id': 'inline', 'status': 'succeeded'});
      } else if (r.path.endsWith('/events')) {
        resolveData(r, h, {'events': []});
      } else {
        resolveData(r, h, {
          'status': 'succeeded',
          'result': {'summary': '先整理实验记录。', 'claims': []}
        });
      }
    }));
    final container = testContainer(api);
    addTearDown(container.dispose);
    await mountPage(
        tester,
        container,
        const Scaffold(
            body: AiActionPanel(title: '任务分析', kind: 'research_qa')));
    await tester.tap(find.text('开始分析'));
    await tester.pump();
    expect(find.text('开始分析'), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.runAsync(() async {
      pending.complete();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.text('先整理实验记录。'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('重新分析'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
