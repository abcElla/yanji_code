import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/ai_action.dart';
import 'package:yanji_mobile/src/skill_cards_widgets.dart';

void main() {
  testWidgets(
      'AgentSkillCardsSection renders attendance chart by cohort and lab weekly progress card with single brief button',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AgentSkillCardsSection(
                cards: [
                  {
                    'card_type': 'attendance_bar_chart',
                    'title': '实验室考勤迟到统计 · 本月',
                    'data': {
                      'period_label': '本月',
                      'cohorts': [
                        {
                          'cohort_key': '2023:master',
                          'cohort_label': '23级研究生',
                          'bars': [
                            {'student_id': 's1', 'student_name': '李雨桐', 'tardy_count': 2},
                            {'student_id': 's2', 'student_name': '陈清禾', 'tardy_count': 0},
                          ],
                        },
                        {
                          'cohort_key': '2023:undergraduate',
                          'cohort_label': '23级本科生',
                          'bars': [
                            {'student_id': 's3', 'student_name': '江思宁', 'tardy_count': 1},
                          ],
                        },
                      ],
                    },
                  },
                  {
                    'card_type': 'lab_weekly_progress_card',
                    'title': '本周学生进展',
                    'data': {
                      'summary': {'red': 1, 'amber': 1, 'green': 2},
                      'meeting_agenda': [
                        {
                          'student_id': 's1',
                          'student_name': '李雨桐',
                          'health': 'red',
                          'topic': '李雨桐：有 1 项任务标记遇到困难，需导师指导疏通',
                          'action': '点击查看当周任务并协助疏通困难卡点',
                        },
                      ],
                      'concise_brief': '本周全组完成4项核心任务，整体推进稳健，重点关注李雨桐采样卡点。',
                    },
                  },
                ],
              ),
            ),
          ),
        ),
      ),
    );

    expect(find.byKey(const ValueKey('skill-card-attendance-chart')), findsOneWidget);
    expect(find.textContaining('23级研究生'), findsWidgets);
    expect(find.text('李雨桐'), findsOneWidget);
    expect(find.text('2次'), findsOneWidget);

    // Switch cohort chip to verify single-cohort per chart view
    await tester.tap(find.text('23级本科生'));
    await tester.pumpAndSettle();
    expect(find.text('江思宁'), findsOneWidget);

    // Verify lab weekly progress card & single brief button
    expect(find.byKey(const ValueKey('skill-card-lab-weekly-progress')), findsOneWidget);
    expect(find.text('需疏通'), findsOneWidget);
    expect(find.text('待拍板'), findsOneWidget);
    expect(find.text('推进平稳'), findsOneWidget);
    final briefBtn = find.byKey(const ValueKey('generate-weekly-group-brief-btn'));
    expect(briefBtn, findsOneWidget);

    await tester.ensureVisible(briefBtn);
    await tester.pumpAndSettle();
    await tester.tap(briefBtn);
    await tester.pumpAndSettle();
    expect(find.textContaining('本周全组完成4项核心任务'), findsOneWidget);
  });

  testWidgets('Minimal AiActionPanel shows only title and button before launch',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: AiActionPanel(
              title: 'AI 分析下一步',
              kind: 'research_qa',
              action: '开始分析',
            ),
          ),
        ),
      ),
    );

    expect(find.text('AI 分析下一步'), findsOneWidget);
    expect(find.text('开始分析'), findsOneWidget);
    expect(find.text('查看建议与操作'), findsNothing);
    expect(find.text('完整回答与其他行动'), findsNothing);
  });
}
