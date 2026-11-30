import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/app.dart';
import 'package:yanji_mobile/src/data.dart';
import 'package:yanji_mobile/src/design_system.dart';
import 'package:yanji_mobile/src/file_transfer.dart';
import 'package:yanji_mobile/src/models.dart';
import 'package:yanji_mobile/src/research_followups.dart';
import 'package:yanji_mobile/src/screens.dart';
import 'package:yanji_mobile/src/theses.dart';
import 'improvement_support.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('browser file bytes support digest and multipart without a local path',
      () async {
    final bytes = Uint8List.fromList([37, 80, 68, 70, 0, 255]);
    final file =
        PlatformFile(name: 'paper.pdf', size: bytes.length, bytes: bytes);
    expect((await pickedFileDigest(file)).toString(),
        sha256.convert(bytes).toString());
    final upload = await pickedMultipart(file);
    expect(await upload.finalize().expand((b) => b).toList(), bytes);
    expect(upload.contentType.toString(), 'application/pdf');
  });

  Future<ProviderContainer> mount(WidgetTester tester, ApiClient api,
      {double width = 1600, List<ResearchTask> tasks = const []}) async {
    tester.view.physicalSize = Size(width, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = ProviderContainer(overrides: [
      apiClientProvider.overrideWithValue(api),
      sessionProvider.overrideWith((ref) => TestSession(ref)),
      appStartupProvider.overrideWith((ref) async {}),
      roleProvider.overrideWith((ref) => UserRole.student),
      tasksProvider.overrideWith((ref) async => tasks),
      researchFollowupsProvider.overrideWith((ref) => const AsyncData([])),
    ]);
    addTearDown(container.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container, child: const YanjiApp()));
    await tester.pumpAndSettle();
    return container;
  }

  ApiClient tasksApi({void Function(RequestOptions)? onRequest}) {
    var blocked = false;
    return ApiClient('http://localhost')
      ..dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
        onRequest?.call(r);
        if (r.path.endsWith('/transition')) {
          blocked = true;
          resolveData(r, h, {'id': 'writing'});
        } else if (r.path == '/tasks/writing' || r.path == '/tasks/source') {
          final source = r.path.endsWith('/source');
          resolveData(r, h, {
            'id': source ? 'source' : 'writing',
            'student_id': 'student-real',
            'title': source ? '整理数据来源与研究范围' : '撰写方法与局限',
            'description': '说明数据来源以及这项研究能回答的问题。',
            'type': 'writing',
            'status': blocked && !source ? 'blocked' : 'in_progress',
            'version': 1,
            'dependency_ids': source ? [] : ['source'],
            'acceptance_criteria': ['写清数据从哪里来。'],
          });
        } else if (r.path == '/agent-runs' && r.method == 'POST') {
          resolveData(r, h, {'run_id': 'run', 'status': 'succeeded'});
        } else if (r.path == '/agent-runs/run') {
          resolveData(r, h, {
            'id': 'run',
            'status': 'succeeded',
            'kind': 'research_qa',
            'subject': {'student_id': 'student-real', 'task_id': 'writing'},
            'result': {'summary': '先列出数据来源。', 'claims': []}
          });
        } else {
          resolveData(
              r, h, {'items': [], 'tasks': [], 'events': [], 'proposals': []});
        }
      }));
  }

  testWidgets(
      'direct task links load their ID and dependencies keep the desktop shell',
      (tester) async {
    final container = await mount(tester, tasksApi());
    container.read(routerProvider).go('/tasks/writing');
    await tester.pumpAndSettle();
    expect(find.text('撰写方法与局限'), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace-sidebar')), findsOneWidget);
    final panel = find.widgetWithText(ResearchPanel, '任务要求');
    expect(tester.getSize(panel).width, greaterThan(1200));
    expect(tester.getTopLeft(find.byKey(const ValueKey('sidebar-account'))).dy,
        greaterThan(950));
    await tester.tap(find.text('整理数据来源与研究范围'));
    await tester.pumpAndSettle();
    expect(
        container.read(routerProvider).routeInformationProvider.value.uri.path,
        '/tasks/source');
    expect(find.byType(TaskDetailScreen), findsOneWidget);
    expect(find.byKey(const ValueKey('workspace-sidebar')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'saving a difficulty offers help and passes the explanation into AI analysis',
      (tester) async {
    Map? request;
    final container = await mount(tester, tasksApi(onRequest: (r) {
      if (r.path == '/agent-runs' && r.method == 'POST') {
        request = r.data as Map;
      }
    }));
    container.read(routerProvider).go('/tasks/writing');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('遇到困难'));
    await tester.tap(find.text('遇到困难'));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(AlertDialog)).width, greaterThan(550));
    await tester.enterText(
        find.descendant(
            of: find.byType(AlertDialog), matching: find.byType(TextField)),
        '不知道第一步该收集什么数据');
    await tester.tap(find.text('保存困难说明'));
    await tester.pumpAndSettle();
    expect(find.text('一起解决这项困难'), findsOneWidget);
    await tester.ensureVisible(find.text('分析下一步'));
    await tester.tap(find.text('分析下一步'));
    await tester.pumpAndSettle();
    expect(request?['subject']['task_id'], 'writing');
    expect(request?['input']['question'], contains('不知道第一步该收集什么数据'));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'desktop task list and selected task both fill the workspace width',
      (tester) async {
    final container = await mount(tester, tasksApi(), tasks: [
      const ResearchTask(
          id: 'writing',
          title: '撰写方法与局限',
          type: '写作',
          description: '完成研究方法',
          status: TaskStatus.inProgress,
          dueLabel: '本周')
    ]);
    container.read(routerProvider).go('/work');
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(TaskList)).width, greaterThan(1200));
    expect(tester.getSize(find.byType(SegmentedButton<int>)).width,
        greaterThan(1200));
    expect(find.text('选择左侧任务，在这里查看要求、记录进展或寻求帮助。'), findsNothing);
    await tester.tap(find.text('撰写方法与局限'));
    await tester.pumpAndSettle();
    expect(
        container.read(routerProvider).routeInformationProvider.value.uri.path,
        '/tasks/writing');
    expect(find.byType(TaskDetailScreen), findsOneWidget);
    expect(tester.getSize(find.widgetWithText(ResearchPanel, '任务要求')).width,
        greaterThan(1200));
    expect(find.byKey(const ValueKey('workspace-sidebar')), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(
        container.read(routerProvider).routeInformationProvider.value.uri.path,
        '/work');
    expect(tester.getSize(find.byType(TaskList)).width, greaterThan(1200));
    expect(tester.takeException(), isNull);
  });

  testWidgets('revision selector and analysis share a desktop toolbar',
      (tester) async {
    final api = tasksApi();
    api.dio.interceptors.insert(0, InterceptorsWrapper(onRequest: (r, h) {
      if (r.path == '/theses/thesis') {
        resolveData(r, h, {
          'id': 'thesis',
          'title': '排队等待研究',
          'student_id': 'student-real',
          'revisions': [
            {
              'id': 'rev',
              'revision_number': 2,
              'paper_id': 'paper',
              'ingest_status': 'ready',
              'feedback': []
            }
          ]
        });
      } else {
        h.next(r);
      }
    }));
    final container = await mount(tester, api);
    container.read(routerProvider).go('/theses/thesis');
    await tester.pumpAndSettle();
    final selector = tester.getRect(find.byKey(const ValueKey('current-rev')));
    final action = tester.getRect(find.ancestor(
        of: find.text('分析这版稿件'),
        matching: find.byWidgetPredicate((w) => w is FilledButton)));
    expect(action.left, greaterThan(selector.right));
    expect(action.right, lessThanOrEqualTo(1600));
    expect(find.byType(ResearchHero), findsNothing);
    expect(find.byType(ThesisDetailScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
