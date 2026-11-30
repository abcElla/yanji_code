import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/agent_insights.dart';
import 'package:yanji_mobile/src/agent_result_cards.dart';
import 'package:yanji_mobile/src/design_system.dart';

void main() {
  testWidgets('AgentTraceTimeline expands to show 4 algorithm steps',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ResearchDesign.theme(),
      home: const Scaffold(
        body: SingleChildScrollView(
          child: AgentTraceTimeline(result: {
            'outcome': 'ok',
            'summary': '先固定划分再跑基线',
            'claims': [
              {
                'text': '烧伤 Mask Dice 全部有效图 0.8948',
                'source_refs': [
                  {
                    'title': '实验记录',
                    'locator': {'kind': 'record_field', 'field': 'results'},
                    'quote': '烧伤 Mask Dice 全部有效图 0.8948',
                  }
                ],
              }
            ],
            'next_steps': [
              {
                'step_id': 'S1',
                'task_mode': 'existing',
                'title': '固定数据划分',
                'depends_on': <String>[],
              },
              {
                'step_id': 'S2',
                'task_mode': 'new',
                'title': '执行单因素消融实验',
                'depends_on': ['S1'],
              },
            ],
          }),
        ),
      ),
    ));

    expect(find.textContaining('分析过程'), findsOneWidget);
    expect(find.text('查看指导要求'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('agent-trace-toggle')));
    await tester.pumpAndSettle();

    expect(find.text('查看指导要求'), findsOneWidget);
    expect(find.text('核对所需信息'), findsOneWidget);
    expect(find.text('安排任务顺序'), findsOneWidget);
    expect(find.text('核对依据来源'), findsOneWidget);
    expect(find.text('1/1 项可查看原文'), findsOneWidget);
  });

  testWidgets('ProactiveClarificationCard triggers callback on option tap',
      (tester) async {
    String? chosen;
    await tester.pumpWidget(MaterialApp(
      theme: ResearchDesign.theme(),
      home: Scaffold(
        body: ProactiveClarificationCard(
          missingInputs: const ['目标部署硬件与端侧 batch 大小'],
          onSelectOption: (value) => chosen = value,
        ),
      ),
    ));

    expect(find.text('补充信息'), findsOneWidget);
    expect(find.textContaining('补充说明：目标部署硬件'), findsOneWidget);

    await tester.tap(find.textContaining('补充说明：目标部署硬件'));
    await tester.pumpAndSettle();
    expect(chosen, contains('目标部署硬件与端侧 batch 大小'));
  });

  testWidgets('AgentResultCards renders MiniTaskDagCard and CiteGuard badge',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ResearchDesign.theme(),
      home: const Scaffold(
        body: SingleChildScrollView(
          child: AgentResultCards({
            'outcome': 'ok',
            'summary': '先完成基线复现，再推进消融对照。',
            'next_steps': [
              {
                'step_id': 'S1',
                'task_mode': 'existing',
                'title': '复现 DINOv2 基线',
                'depends_on': <String>[],
              },
              {
                'step_id': 'S2',
                'task_mode': 'new',
                'title': '补充单因素消融实验',
                'depends_on': ['S1'],
              },
            ],
            'claims': [
              {
                'text': '导师要求先固定划分和基线',
                'source_refs': [
                  {
                    'title': '第2稿导师批注',
                    'locator': {'kind': 'pdf_page', 'page': 2},
                    'quote': '先固定划分和基线',
                  }
                ],
              }
            ],
          }),
        ),
      ),
    ));

    expect(find.byKey(const ValueKey('mini-task-dag-card')), findsOneWidget);
    expect(find.text('任务顺序图'), findsOneWidget);
    expect(find.text('依赖前置：S1'), findsOneWidget);
    expect(find.text('原文支持'), findsOneWidget);
  });

  testWidgets(
      'MemoryEvolutionSheetBody shows empty guide, toggles demo, and persists promotion',
      (tester) async {
    resetSessionPromotedMemories();
    final items = collectMemoryEvolutionItems(const []);
    expect(items, isEmpty);

    await tester.pumpWidget(MaterialApp(
      theme: ResearchDesign.theme(),
      home: Scaffold(
        body: MemoryEvolutionSheetBody(items: items),
      ),
    ));

    expect(find.text('指导记录与要求变更'), findsOneWidget);
    expect(find.byKey(const ValueKey('memory-empty-guide')), findsOneWidget);
    expect(find.text('当前生效'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('memory-demo-toggle')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('memory-demo-banner')), findsOneWidget);
    expect(find.text('当前生效'), findsWidgets);
    expect(find.text('已被后续要求替代'), findsOneWidget);

    await tester.tap(find.text('归纳规范').last);
    await tester.pumpAndSettle();
    expect(find.text('确认为长期规范'), findsOneWidget);

    await tester.tap(find.text('确认为长期规范'));
    await tester.pumpAndSettle();
    expect(find.text('已确认长期规范'), findsOneWidget);
  });

  testWidgets(
      'ThesisFeedbackTrackerCard summarizes multi-revision feedback progress',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ResearchDesign.theme(),
      home: const Scaffold(
        body: ThesisFeedbackTrackerCard(revisions: [
          {
            'id': 'r2',
            'revision_number': 2,
            'feedback': [
              {'decision': 'accepted', 'content': '修改到位，同意通过'}
            ],
          },
          {
            'id': 'r1',
            'revision_number': 1,
            'feedback': [
              {'decision': 'changes_requested', 'content': '请补充数据来源边界'}
            ],
          },
        ]),
      ),
    ));

    expect(find.text('修改进度'), findsOneWidget);
    expect(find.text('已处理 2/2 项'), findsOneWidget);
    expect(find.text('第 2 稿 · 审阅已通过'), findsOneWidget);
    expect(find.text('第 1 稿意见 · 已在第 2 稿跟进'), findsOneWidget);
  });

  test(
      'collectMemoryEvolutionItems prioritizes backend memory_evolution payload',
      () {
    final items = collectMemoryEvolutionItems([
      {
        'run': {
          'result': {
            'memory_evolution': [
              {
                'id': 'srv-1',
                'status': 'superseded',
                'title': '旧稿要求',
                'content': '暂不扩展',
                'source_label': '导师历史反馈',
                'stage_tag': '已被第 2 稿覆盖',
                'evolution_note': '自动归档',
              }
            ]
          }
        }
      }
    ]);
    expect(items.length, 1);
    expect(items.single.status, MemoryNodeStatus.superseded);
    expect(items.single.title, '旧稿要求');
  });
}
