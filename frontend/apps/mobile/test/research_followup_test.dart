import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/research_followups.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:yanji_mobile/src/data.dart';
import 'package:yanji_mobile/src/design_system.dart';

class FollowupTestSession extends SessionController {
  FollowupTestSession(super.ref) {
    state = const AsyncData(Session(
        user: {'id': 'student', 'display_name': '学生'},
        roles: ['student'],
        collaborationEnabled: true));
  }
}

void main() {
  testWidgets('the mentor chat keeps the phase plan collapsed until requested',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        sessionProvider.overrideWith((ref) => FollowupTestSession(ref)),
        researchFollowupsProvider.overrideWith((ref) => const AsyncData([])),
      ],
      child: MaterialApp(
          theme: ResearchDesign.theme(),
          home: const Scaffold(body: AiMentorScreen())),
    ));
    await tester.pumpAndSettle();
    expect(find.text('查看当前推进计划'), findsOneWidget);
    expect(find.text('AI 当前推进计划'), findsNothing);
    expect(find.byTooltip('发送问题'), findsOneWidget);
  });
  test('the overview hides technical task identifiers from prose', () {
    expect(
        readableResearchText(
            '整理计算记录（id:2c520f80-da4c-44c4-9b81-d5a78b83b5ee）的文档'),
        '整理计算记录的文档');
  });
  testWidgets(
      'long phase plans remain readable on a narrow screen with large text',
      (tester) async {
    final longText = List.filled(8, '核对台灯功率、使用时长与费用计算，整理导师要求的完整记录。').join();
    final rows = <Map<String, dynamic>>[
      {
        'id': 'old',
        'state': 'active',
        'run': {
          'status': 'succeeded',
          'result': {
            'summary': longText,
            'next_steps': [
              {'title': longText}
            ],
            'missing_inputs': ['参数表', '复核记录']
          }
        },
        'changes': [
          {'reason': '导师补充了新的修改意见'}
        ]
      }
    ];
    await tester.pumpWidget(ProviderScope(
        overrides: [
          sessionProvider.overrideWith((ref) => FollowupTestSession(ref)),
          researchFollowupsProvider.overrideWith((ref) => AsyncData(rows)),
          assistantStagesProvider.overrideWith((ref, id) async => [
                {'status': 'active', 'title': '台灯用电理论计算复核'}
              ]),
        ],
        child: MaterialApp(
            theme: ResearchDesign.theme(),
            home: MediaQuery(
                data: const MediaQueryData(
                    size: Size(320, 700), textScaler: TextScaler.linear(1.3)),
                child: const Scaffold(
                    body: SingleChildScrollView(
                        child: SizedBox(
                            width: 320,
                            child: ResearchPlanPanel(compact: true))))))));
    await tester.pumpAndSettle();
    expect(find.text('AI 当前推进计划'), findsOneWidget);
    expect(find.text('当前阶段 · 台灯用电理论计算复核'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  test('a new running plan retains the last usable plan', () {
    final old = <String, dynamic>{
      'id': 'old',
      'state': 'applied',
      'run': {
        'status': 'succeeded',
        'result': {'summary': '先核对台灯计算单位'}
      }
    };
    final rows = <Map<String, dynamic>>[
      {
        'id': 'new',
        'state': 'active',
        'run': {'status': 'running'}
      },
      {
        'id': 'ignored',
        'state': 'dismissed',
        'run': {
          'status': 'succeeded',
          'result': {'summary': '不采用的建议'}
        }
      },
      old,
    ];
    expect(currentResearchPlan(rows)?['id'], 'old');
    expect(researchPlanUpdating(rows), isTrue);
  });
  test('no completed plan is represented as an empty state', () {
    expect(
        currentResearchPlan([
          {'state': 'waiting'}
        ]),
        isNull);
    expect(
        researchPlanUpdating([
          {'state': 'waiting'}
        ]),
        isTrue);
  });
}
