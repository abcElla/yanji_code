import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/data.dart';
import 'package:yanji_mobile/src/models.dart';
import 'package:yanji_mobile/src/screens.dart';
import 'package:yanji_mobile/src/lab_management_widgets.dart';
import 'improvement_support.dart';

void main() {
  testWidgets(
      'unfinished dependencies disable submission and identify each task',
      (tester) async {
    final task = ResearchTask.fromJson({
      'id': 'task',
      'title': '计算费用',
      'status': 'in_progress',
      'description': '核对用电费用',
      'acceptance_criteria': ['给出计算过程'],
      'blocking_reason': '前置任务尚未完成',
      'dependency_ids': ['price', 'power']
    });
    final container = ProviderContainer(overrides: [
      sessionProvider.overrideWith((ref) => TestSession(ref)),
      selectedTaskProvider.overrideWith((ref) => task),
      taskProvider.overrideWith((ref, id) async => id == 'task'
          ? task
          : ResearchTask.fromJson({
              'id': id,
              'title': id == 'price' ? '确认学校电价' : '测量台灯功率',
              'status': 'in_progress'
            })),
      taskEventsProvider.overrideWith((ref, id) async => []),
    ]);
    addTearDown(container.dispose);
    await mountPage(tester, container, const TaskDetailScreen());
    final submit =
        tester.widget<FilledButton>(find.widgetWithText(FilledButton, '提交验收'));
    expect(submit.onPressed, isNull, reason: '依赖未完成时不可提交');
    expect(find.text('确认学校电价'), findsOneWidget);
    expect(find.text('测量台灯功率'), findsOneWidget);
    expect(find.text('打开前置任务'), findsNothing);
    expect(tester.getTopLeft(find.text('验收标准')).dy,
        lessThan(tester.getTopLeft(find.text('提交验收')).dy));
    expect(find.text('分析这项任务'), findsNothing, reason: 'AI默认折叠，先完成任务');
    await tapText(tester, 'AI 辅助');
    expect(find.text('分析这项任务'), findsOneWidget);
  });

  testWidgets(
      'weekly reports retain Word upload and put online writing before AI',
      (tester) async {
    final container = ProviderContainer(overrides: [
      sessionProvider.overrideWith((ref) => TestSession(ref)),
      tasksProvider.overrideWith((ref) async => []),
      reportsProvider.overrideWith((ref) async => []),
      wordReportsProvider
          .overrideWith((ref) async => {'items': [], 'students': []}),
    ]);
    addTearDown(container.dispose);
    await mountPage(tester, container, const Scaffold(body: WorkScreen()));
    await tapText(tester, '周报');
    expect(find.text('上传 Word'), findsOneWidget);
    expect(find.text('在线填写周报'), findsOneWidget);
    expect(tester.getTopLeft(find.text('在线填写周报')).dy,
        lessThan(tester.getTopLeft(find.text('生成周报草稿')).dy));
  });
  testWidgets(
      'mentor library changes scope with the chosen student and can browse all',
      (tester) async {
    final container = ProviderContainer(overrides: [
      sessionProvider.overrideWith((ref) => TestSession(ref, mentor: true)),
      roleProvider.overrideWith((ref) => UserRole.mentor),
      selectedStudentProvider.overrideWith((ref) => 'li'),
      studentsProvider.overrideWith((ref) async => [
            {'id': 'li', 'display_name': '李同学'},
            {'id': 'zhang', 'display_name': '张同学'},
          ]),
      papersProvider.overrideWith((ref) async => [
            {
              'id': 'p1',
              'title': '台灯论文',
              'owner_id': 'zhang',
              'ingest_status': 'ready'
            },
            {
              'id': 'p2',
              'title': '电价文献',
              'owner_id': 'li',
              'ingest_status': 'ready'
            },
          ]),
    ]);
    addTearDown(container.dispose);
    await mountPage(tester, container, const Scaffold(body: LibraryScreen()));
    expect(find.text('李同学的资料与阅读笔记'), findsOneWidget);
    expect(find.text('电价文献'), findsOneWidget);
    expect(find.text('台灯论文'), findsNothing);
    container.read(selectedStudentProvider.notifier).state = 'zhang';
    await tester.pumpAndSettle();
    expect(find.text('张同学的资料与阅读笔记'), findsOneWidget);
    expect(find.text('台灯论文'), findsOneWidget);
    expect(find.text('电价文献'), findsNothing);
    await tapText(tester, '全组资料');
    expect(container.read(selectedStudentProvider), isNull);
    expect(find.text('台灯论文'), findsOneWidget);
    expect(find.text('电价文献'), findsOneWidget);
    expect(find.text('上传者：张同学'), findsOneWidget);
    expect(find.text('上传者：李同学'), findsOneWidget);
  });
  testWidgets(
      'completing a prerequisite refreshes already opened dependent task',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    var finished = false;
    final api = ApiClient('http://localhost');
    api.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      if (r.path == '/tasks/price/transition') {
        finished = true;
        resolveData(r, h, {});
      } else if (r.path == '/tasks/dependent') {
        resolveData(r, h, {
          'id': 'dependent',
          'title': '计算费用',
          'status': 'in_progress',
          'blocking_reason': finished ? null : '请先确认学校电价',
          'dependency_ids': ['price']
        });
      } else if (r.path == '/tasks/price') {
        resolveData(r, h, {
          'id': 'price',
          'title': '确认学校电价',
          'status': finished ? 'completed' : 'submitted'
        });
      } else {
        resolveData(r, h, {'events': [], 'tasks': []});
      }
    }));
    final container = ProviderContainer(overrides: [
      apiClientProvider.overrideWithValue(api),
      sessionProvider.overrideWith((ref) => TestSession(ref, mentor: true)),
      roleProvider.overrideWith((ref) => UserRole.mentor),
      selectedTaskProvider.overrideWith(
          (ref) => ResearchTask.fromJson({'id': 'price', 'title': '确认学校电价'})),
    ]);
    addTearDown(container.dispose);
    final original = await tester
        .runAsync(() => container.read(taskProvider('dependent').future));
    expect(original!.blockingReason, isNotNull);
    await mountPage(tester, container, const TaskDetailScreen());
    await tapText(tester, '验收通过');
    final refreshed = await tester
        .runAsync(() => container.read(taskProvider('dependent').future));
    expect(refreshed!.blockingReason, isNull);
  });
  testWidgets('online report puts writing and submission before AI assistance',
      (tester) async {
    final container = ProviderContainer(overrides: [
      sessionProvider.overrideWith((ref) => TestSession(ref)),
      selectedReportProvider.overrideWith((ref) => 'report'),
      reportProvider.overrideWith((ref, id) async => {
            'id': id,
            'status': 'draft',
            'week_start': '2026-11-30',
            'done_items': [],
            'issues': [],
            'next_plan': [],
            'help_needed': [],
          }),
    ]);
    addTearDown(container.dispose);
    await mountPage(tester, container, const WeeklyReportScreen());
    expect(find.text('添加条目'), findsNWidgets(4));
    expect(tester.getTopLeft(find.text('提交周报')).dy,
        lessThan(tester.getTopLeft(find.text('生成本周草稿')).dy));
  });
}
