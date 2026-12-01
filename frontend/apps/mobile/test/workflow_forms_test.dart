import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:yanji_mobile/src/data.dart';
import 'package:yanji_mobile/src/models.dart';
import 'package:yanji_mobile/src/design_system.dart';
import 'improvement_support.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/workflow_forms.dart';
void main() {
 setUp(() => FlutterSecureStorage.setMockInitialValues({}));
 test('opening a task prefers its saved draft to an older confirmed record', () {
  expect(currentTaskRecord([
   {'id':'confirmed','status':'confirmed','created_at':'2026-12-01'},
   {'id':'draft','status':'draft','created_at':'2026-11-30'}
  ])?['id'], 'draft');
 });
 test('saving a full report retains unchanged evidence and removes cleared text', () {
  final old={'version':3,'done_items':[{'id':'a','text':'完成观测','source_refs':[{'source_id':'source'}]}], 'issues':[{'id':'b','text':'旧问题'}]};
  final body=reportFormPatch(old, {'done_items':'完成观测','issues':'','next_plan':'继续观测','help_needed':''});
  expect(body['expected_version'],3);
  expect(body['done_items'],old['done_items']);
  expect(body['issues'],isEmpty);
  expect((body['next_plan'] as List).single['text'],'继续观测');
 });
 testWidgets('mentor saves task fields and feedback together in one form', (tester) async {
  final api=ApiClient('http://localhost');
  Map<String,dynamic>? saved;
  api.dio.interceptors.add(InterceptorsWrapper(onRequest:(r,h){
    if(r.method=='PATCH') saved=Map<String,dynamic>.from(r.data);
    resolveData(r,h,{'id':'task-1','mentor_feedback':'先核对数据','pending_mentor_fields':[]});
  }));
  final container=testContainer(api,mentor:true);addTearDown(container.dispose);
  await mountPage(tester,container,Scaffold(body:SingleChildScrollView(child:TaskContentForm(
    task:ResearchTask.fromJson({'id':'task-1','title':'观测','description':'记录等候时间','status':'in_progress','version':4,'acceptance_criteria':['记录10组数据']}),
    difficulty:'没有记录表',recordEditor:const Text('最新记录')))));
  expect(find.byType(ResearchPanel),findsOneWidget);
  await tester.enterText(find.byType(TextField).first,'完善观测记录');
  await tester.enterText(find.byType(TextField).last,'先做一张记录表');
  await tapText(tester,'保存');
  expect(saved?['title'],'完善观测记录');
  expect(saved?['mentor_feedback'],'先做一张记录表');
  expect(saved?['expected_version'],4);
 });
 testWidgets('report submission saves all fields and submits the returned version', (tester) async {
  final api=ApiClient('http://localhost');
  final requests=<RequestOptions>[];
  api.dio.interceptors.add(InterceptorsWrapper(onRequest:(r,h){
    requests.add(r);
    resolveData(r,h,{'id':'report-1','version':8});
  }));
  final container=testContainer(api);addTearDown(container.dispose);
  await mountPage(tester,container,Scaffold(body:SingleChildScrollView(child:WeeklyReportForm(report:{'id':'report-1','version':7,'status':'draft','week_start':'2026-11-30','done_items':[],'issues':[],'next_plan':[],'help_needed':[]}))));
  expect(find.byType(ResearchPanel),findsOneWidget);
  await tester.enterText(find.byType(TextField).first,'完成记录表');
  await tapText(tester,'提交周报');
  final patch=requests.firstWhere((r)=>r.method=='PATCH');
  final submit=requests.firstWhere((r)=>r.path.endsWith('/submit'));
  expect((patch.data['done_items'] as List).single['text'],'完成记录表');
  expect(submit.data['expected_version'],8);
 });

}
