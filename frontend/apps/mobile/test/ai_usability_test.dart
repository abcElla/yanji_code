import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/agent_insights.dart';
import 'package:yanji_mobile/src/research_followups.dart';
import 'package:yanji_mobile/src/data.dart';
import 'package:yanji_mobile/src/agent_result_cards.dart';
import 'package:yanji_mobile/src/models.dart';

void main() {
  test('a clarification-only answer does not replace the actionable home plan',
      () {
    final rows = <Map<String, dynamic>>[
      {
        'id': 'latest-question',
        'state': 'active',
        'run': {
          'status': 'succeeded',
          'result': {
            'outcome': 'needs_input',
            'missing_inputs': ['补充观察表']
          }
        }
      },
      {
        'id': 'current-plan',
        'state': 'active',
        'run': {
          'status': 'succeeded',
          'result': {
            'next_steps': [
              {
                'title': '定稿观察表',
                'acceptance_criteria': ['包含时间字段']
              }
            ]
          }
        }
      },
    ];
    expect(currentResearchPlan(rows)?['id'], 'current-plan');
  });
  testWidgets('conversation keeps full answer and extra actions behind details',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: SingleChildScrollView(
                child: AgentInlineAnswer({
      'summary': '先核对订单。\n采样范围需要确认。',
      'claims': [
        {'text': '详细依据'}
      ],
      'next_steps': [
        {
          'title': '核对订单',
          'acceptance_criteria': ['数量一致']
        },
        {'title': '后续访谈'}
      ]
    })))));
    expect(find.text('核对订单'), findsOneWidget);
    expect(find.textContaining('数量一致'), findsOneWidget);
    expect(find.text('后续访谈'), findsNothing);
    expect(find.text('详细依据'), findsNothing);
    await tester.tap(find.text('完整回答与其他行动'));
    await tester.pumpAndSettle();
    expect(find.text('后续访谈'), findsOneWidget);
    expect(find.text('详细依据'), findsOneWidget);
  });
  test(
      'record actions resolve subject task and exact step, ambiguity opens selection',
      () {
    expect(
        researchSkillRoute({
          'route': '/work',
          'subject': {'task_id': 'real-task'}
        }, []),
        '/experiments?task_id=real-task');
    expect(
        researchSkillRoute({
          'route': '/work',
          'subject': {'step_id': 's2'}
        }, [
          {'step_id': 's1', 'existing_task_id': 'other'},
          {'step_id': 's2', 'existing_task_id': 'wanted'}
        ]),
        '/experiments?task_id=wanted');
    final uri = Uri.parse(researchSkillRoute({
      'route': '/work',
      'label': '补充科研记录'
    }, [
      {'existing_task_id': 'one'},
      {'existing_task_id': 'two'}
    ])!);
    expect(uri.path, '/experiments');
    expect(uri.queryParameters.containsKey('task_id'), isFalse);
    expect(uri.queryParameters['search'], '', reason: '通用按钮名称不能当任务搜索词，避免空列表');
    expect(
        Uri.parse(researchSkillRoute({
          'route': '/work'
        }, [
          {'existing_task_id': 'one'},
          {'title': '新建议'}
        ])!)
            .queryParameters
            .containsKey('task_id'),
        isFalse);
  });
  test(
      'clarification uses actual missing inputs without hardware or completed facts',
      () {
    final options =
        ProactiveClarificationCard.deriveQuickOptions(['食堂设备部署条件、用户样本记录'], []);
    expect(
        options.join(' '), isNot(matches(RegExp(r'Jetson|NPU|GPU|已固定|7:1'))));
    expect(options.join(' '), contains('食堂设备部署条件、用户样本记录'));
  });
  test(
      'historical explicit hardware suggestions are replaced with grounded clarification',
      () {
    final options = ProactiveClarificationCard.deriveQuickOptions(['食堂订单采样记录'],
        ['目标设备：Jetson Orin (Batch=1)', '已固定 7:1.5:1.5 划分，继续安排基线']);
    expect(options.join(' '), isNot(matches(RegExp(r'Jetson|已固定|7:1'))));
    expect(options.join(' '), contains('食堂订单采样记录'));
  });
  testWidgets(
      'compact plan shows first action and criteria, with other details expandable',
      (tester) async {
    await tester.pumpWidget(ProviderScope(
        overrides: [
          researchFollowupsProvider.overrideWith((ref) => const AsyncData([
                {
                  'id': 'p',
                  'state': 'active',
                  'run': {
                    'status': 'succeeded',
                    'result': {
                      'summary': '背景内容',
                      'next_steps': [
                        {
                          'title': '先核对订单',
                          'acceptance_criteria': ['订单数量一致']
                        },
                        {'title': '再做访谈'}
                      ]
                    }
                  }
                }
              ])),
          roleProvider.overrideWith((ref) => UserRole.student),
          sessionProvider.overrideWith((ref) => _NoSession(ref)),
        ],
        child: const MaterialApp(
            home: Scaffold(body: ResearchPlanPanel(compact: true)))));
    expect(find.text('先核对订单'), findsOneWidget);
    expect(find.textContaining('订单数量一致'), findsOneWidget);
    expect(find.text('再做访谈'), findsNothing);
    expect(find.text('背景内容'), findsNothing);
    await tester.tap(find.text('完整计划与其他步骤'));
    await tester.pumpAndSettle();
    expect(find.text('再做访谈'), findsOneWidget);
    expect(find.text('背景内容'), findsOneWidget);
  });
}

class _NoSession extends SessionController {
  _NoSession(super.ref) {
    state = const AsyncData(null);
  }
}
