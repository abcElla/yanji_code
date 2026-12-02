import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/data.dart';
import 'package:yanji_mobile/src/research_followups.dart';
import 'improvement_support.dart';

void main() {
  testWidgets('导师助教保留快捷操作，不显示学生选择栏和说明文字', (tester) async {
    final api = ApiClient('http://localhost');
    api.dio.interceptors.add(InterceptorsWrapper(onRequest: (r,h) => resolveData(r,h,
      r.path == '/students' ? {'students':[{'id':'student-real','display_name':'李雨桐'}]} : {'items':[]})));
    final container = testContainer(api, mentor:true);
    addTearDown(container.dispose);
    await mountPage(tester,container,const Scaffold(body:AiMentorScreen()));
    expect(find.byType(ResearchStudentSelector),findsNothing);
    expect(find.textContaining('点击下方快捷标签'),findsNothing);
    expect(find.text('查看周报'),findsOneWidget);
    expect(find.text('学生进度'),findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    await tester.pump();
  });
}
