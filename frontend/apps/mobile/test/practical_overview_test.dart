import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/screens.dart';
import 'package:yanji_mobile/src/data.dart';
import 'improvement_support.dart';

void main() {
  testWidgets('导师总览集中展示进展与考勤，个人页无论文和指导入口', (tester) async {
    final api = ApiClient('http://localhost');
    api.dio.interceptors.add(InterceptorsWrapper(
        onRequest: (r, h) => resolveData(
            r,
            h,
            r.path == '/students'
                ? {
                    'students': [
                      {'id': 'student-real', 'display_name': '李雨桐'}
                    ]
                  }
                : {})));
    final container = testContainer(api, mentor: true);
    addTearDown(container.dispose);
    await mountPage(tester, container, const Scaffold(body: OverviewScreen()));
    expect(find.text('本周学生进展'), findsOneWidget);
    expect(find.text('学生 1 人'), findsOneWidget);
    expect(find.text('论文档案'), findsNothing);
    expect(find.text('导师科研指导'), findsNothing);
    expect(find.text('当前计划'), findsNothing);
    await mountPage(tester, container, const Scaffold(body: ProfileScreen()));
    expect(find.text('论文档案'), findsNothing);
    expect(find.text('科研指导'), findsNothing);
    expect(find.text('退出账号'), findsOneWidget);
  });
}
