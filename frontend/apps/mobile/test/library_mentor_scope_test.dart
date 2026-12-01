import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/data.dart';
import 'package:yanji_mobile/src/models.dart';
import 'package:yanji_mobile/src/screens.dart';
import 'improvement_support.dart';
void main() {
 testWidgets('shared library searches uploader and filters category without selecting student',(tester) async {
  final container=ProviderContainer(overrides:[
   sessionProvider.overrideWith((ref)=>TestSession(ref,mentor:true)),
   roleProvider.overrideWith((ref)=>UserRole.mentor),
   selectedStudentProvider.overrideWith((ref)=>'a'),
   papersProvider.overrideWith((ref) async=>[
    {'id':'a','owner_id':'a','owner_name':'学生甲','title':'面试经验','category':'求职经验'},
    {'id':'b','owner_id':'b','owner_name':'学生乙','title':'论文阅读','category':'文献学习'},
   ]),
  ]);addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(container:container,child:const MaterialApp(home:Scaffold(body:LibraryScreen()))));
  await tester.pumpAndSettle();
  expect(find.text('面试经验'),findsOneWidget);expect(find.text('论文阅读'),findsOneWidget);
  expect(find.text('查看笔记'),findsNothing);expect(find.text('论文档案'),findsNothing);
  await tester.enterText(find.byType(TextField),'学生乙');await tester.pumpAndSettle();
  expect(find.text('面试经验'),findsNothing);expect(find.text('论文阅读'),findsOneWidget);
  await tester.enterText(find.byType(TextField),'');await tester.tap(find.widgetWithText(ChoiceChip,'求职经验'));await tester.pumpAndSettle();
  expect(find.text('面试经验'),findsOneWidget);expect(find.text('论文阅读'),findsNothing);
 });
}
