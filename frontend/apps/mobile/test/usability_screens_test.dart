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
      'legacy dependencies no longer block or clutter task submission',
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
    expect(submit.onPressed, isNotNull);
    expect(find.text('确认学校电价'), findsNothing);
    expect(find.text('测量台灯功率'), findsNothing);
    expect(find.text('打开前置任务'), findsNothing);
    expect(tester.getTopLeft(find.text('完成要求')).dy,
        lessThan(tester.getTopLeft(find.text('提交验收')).dy));
    expect(find.text('开始分析'), findsOneWidget);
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
    expect(find.text('在线填写'), findsOneWidget);
    expect(tester.getTopLeft(find.text('在线填写')).dy,
        lessThanOrEqualTo(tester.getTopLeft(find.text('生成周报草稿')).dy));
  });
  testWidgets('library remains shared when mentor switches students',(tester)async {
    final container=ProviderContainer(overrides:[sessionProvider.overrideWith((ref)=>TestSession(ref,mentor:true)),roleProvider.overrideWith((ref)=>UserRole.mentor),selectedStudentProvider.overrideWith((ref)=>'li'),papersProvider.overrideWith((ref)async=>[{'id':'p1','title':'台灯论文','owner_id':'zhang','owner_name':'张同学'},{'id':'p2','title':'电价文献','owner_id':'li','owner_name':'李同学'}])]);
    addTearDown(container.dispose);
    await mountPage(tester,container,const Scaffold(body:LibraryScreen()));
    expect(find.text('台灯论文'),findsOneWidget);expect(find.text('电价文献'),findsOneWidget);
    container.read(selectedStudentProvider.notifier).state='zhang';await tester.pumpAndSettle();
    expect(find.text('台灯论文'),findsOneWidget);expect(find.text('电价文献'),findsOneWidget);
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
    await tapText(tester, '标记完成');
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
    expect(find.byType(TextField), findsNWidgets(4));
    expect(tester.getTopLeft(find.text('提交周报')).dy,
        lessThan(tester.getTopLeft(find.text('生成本周草稿')).dy));
  });
}
