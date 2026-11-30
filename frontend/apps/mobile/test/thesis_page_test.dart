import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yanji_mobile/src/data.dart';
import 'package:yanji_mobile/src/theses.dart';
import 'improvement_support.dart';

Map<String, dynamic> detail() => {
      'id': 'thesis',
      'title': '排队研究',
      'student_id': 'student-real',
      'version': 2,
      'revisions': [
        {
          'id': 'revision',
          'revision_number': 1,
          'file_id': 'file',
          'paper_id': 'paper',
          'ingest_status': 'ready',
          'change_summary': '补充方法',
          'created_at': '2026-10-08T00:00:00Z',
          'feedback': []
        }
      ]
    };

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  testWidgets('switching current revision keeps each feedback draft',
      (tester) async {
    final data = detail();
    data['revisions'] = <dynamic>[
      ...(data['revisions'] as List),
      {
        ...((data['revisions'] as List).first as Map),
        'id': 'older',
        'revision_number': 0,
        'change_summary': '历史修改'
      }
    ];
    final api = ApiClient('http://localhost');
    api.dio.interceptors
        .add(InterceptorsWrapper(onRequest: (r, h) => resolveData(r, h, data)));
    final container = testContainer(api, mentor: true);
    addTearDown(container.dispose);
    await mountPage(
        tester, container, const ThesisDetailScreen(thesisId: 'thesis'));
    await tester.enterText(
        find.byKey(const ValueKey('thesis-feedback')), '第1稿意见');
    await tapText(tester, '第 0 稿');
    expect(find.text('正在查看第 0 稿'), findsOneWidget);
    expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('thesis-feedback')))
            .controller!
            .text,
        isEmpty);
    await tester.enterText(
        find.byKey(const ValueKey('thesis-feedback')), '第0稿意见');
    await tester.ensureVisible(find.byKey(const ValueKey('current-older')));
    await tester.tap(find.byKey(const ValueKey('current-older')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('第 1 稿').last);
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('thesis-feedback')))
            .controller!
            .text,
        '第1稿意见');
  });
  testWidgets(
      'mentor check retains selected revision and shows checks without total score',
      (tester) async {
    final writes = <RequestOptions>[];
    final api = ApiClient('http://localhost');
    api.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      if (r.method == 'POST') {
        writes.add(r);
        resolveData(r, h, {
          'score': 95,
          'checks': [
            {'title': '尚缺实验记录', 'detail': '请补充记录', 'status': 'warn'}
          ]
        });
      } else {
        resolveData(r, h, detail());
      }
    }));
    final container = testContainer(api, mentor: true);
    addTearDown(container.dispose);
    await mountPage(
        tester, container, const ThesisDetailScreen(thesisId: 'thesis'));
    await tapText(tester, '交稿前自查');
    expect(writes.single.data['revision_id'], 'revision');
    expect(writes.single.data['draft_summary'], '补充方法');
    expect(find.text('95 分'), findsNothing);
    expect(find.text('尚缺实验记录'), findsOneWidget);
  });
  testWidgets('self check asks for missing summary before sending',
      (tester) async {
    final writes = <RequestOptions>[];
    final api = ApiClient('http://localhost');
    api.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      if (r.method == 'POST') writes.add(r);
      resolveData(r, h, detail());
    }));
    final container = testContainer(api);
    addTearDown(container.dispose);
    await mountPage(
        tester, container, const ThesisDetailScreen(thesisId: 'thesis'));
    await tapText(tester, '交稿前自查');
    expect(writes, isEmpty);
    expect(find.text('请先填写本次修改说明'), findsOneWidget);
  });
  testWidgets(
      'student sees revision publishing and mentor sees feedback on the specified revision',
      (tester) async {
    for (final mentor in [false, true]) {
      final api = ApiClient('http://localhost');
      api.dio.interceptors.add(InterceptorsWrapper(
          onRequest: (r, h) => resolveData(r, h, detail())));
      final container = testContainer(api, mentor: mentor);
      await mountPage(
          tester, container, const ThesisDetailScreen(thesisId: 'thesis'));
      expect(find.text('发布新稿'), mentor ? findsNothing : findsOneWidget);
      expect(find.text('提交导师反馈'), mentor ? findsOneWidget : findsNothing);
      expect(find.text('下载 / 打开稿件'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      container.dispose();
      await tester.pumpAndSettle();
    }
  });
  testWidgets(
      'mentor feedback validates content and submits decision to selected revision',
      (tester) async {
    final writes = <RequestOptions>[];
    final api = ApiClient('http://localhost');
    api.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      if (r.method == 'POST') {
        writes.add(r);
        resolveData(r, h, {'id': 'feedback'});
      } else {
        resolveData(r, h, detail());
      }
    }));
    final container = testContainer(api, mentor: true);
    addTearDown(container.dispose);
    await mountPage(
        tester, container, const ThesisDetailScreen(thesisId: 'thesis'));
    await tapText(tester, '提交导师反馈');
    expect(find.text('请写下具体修改意见或通过理由'), findsOneWidget);
    expect(writes, isEmpty);
    await tester.enterText(
        find.byKey(const ValueKey('thesis-feedback')), '补充抽样方法');
    await tapText(tester, '提交导师反馈');
    expect(writes.single.path, '/theses/thesis/revisions/revision/feedback');
    expect(writes.single.data,
        {'content': '补充抽样方法', 'decision': 'changes_requested'});
    expect(writes.single.headers['Idempotency-Key'], isNotEmpty);
  });
  testWidgets('409 feedback preserves text and allows refreshed retry',
      (tester) async {
    var writes = 0;
    final api = ApiClient('http://localhost');
    api.dio.interceptors.add(InterceptorsWrapper(onRequest: (r, h) {
      if (r.method == 'POST') {
        writes++;
        rejectData(r, h, 409, '内容已更新');
      } else {
        resolveData(r, h, detail());
      }
    }));
    final container = testContainer(api, mentor: true);
    addTearDown(container.dispose);
    await mountPage(
        tester, container, const ThesisDetailScreen(thesisId: 'thesis'));
    await tester.enterText(
        find.byKey(const ValueKey('thesis-feedback')), '我的意见保留');
    await tapText(tester, '提交导师反馈');
    expect(find.textContaining('填写内容已保留'), findsOneWidget);
    expect(
        tester
            .widget<TextField>(find.byKey(const ValueKey('thesis-feedback')))
            .controller!
            .text,
        '我的意见保留');
    expect(writes, 1);
  });
  testWidgets(
      'changing mentor student clears old revision and ignores delayed detail response',
      (tester) async {
    final completer = Completer<Map<String, dynamic>>();
    final api = ApiClient('http://localhost');
    api.dio.interceptors.add(InterceptorsWrapper(
        onRequest: (r, h) async => resolveData(r, h, await completer.future)));
    final container = testContainer(api, mentor: true);
    addTearDown(container.dispose);
    await tester.pumpWidget(MaterialApp(home: const SizedBox()));
    await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child:
            const MaterialApp(home: ThesisDetailScreen(thesisId: 'thesis'))));
    await tester.pump();
    container.read(selectedStudentProvider.notifier).state = 'another-student';
    await tester.pump();
    completer.complete(detail());
    await tester.pumpAndSettle();
    expect(find.text('补充方法'), findsNothing);
    expect(find.text('提交导师反馈'), findsNothing);
    expect(find.textContaining('访问范围已改变'), findsOneWidget);
  });
}
