import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yanji_mobile/src/ai_action.dart';
import 'package:yanji_mobile/src/data.dart';
import 'package:yanji_mobile/src/models.dart';
import 'package:yanji_mobile/src/progress_cards_tab.dart';
import 'package:yanji_mobile/src/research_followups.dart';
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

  testWidgets(
      'AiMentorScreen prompt pill buttons populate input box without auto-submitting',
      (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          researchFollowupsProvider.overrideWith((ref) => const AsyncData([])),
          studentsProvider.overrideWith((ref) async => const []),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SizedBox(width: 900, height: 700, child: AiMentorScreen()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Student role pills
    expect(find.byKey(const ValueKey('ai-prompt-pill-生成周报')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-prompt-pill-分析任务')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-prompt-pill-推荐论文')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('ai-prompt-pill-分析任务')));
    await tester.pump();
    final inputField =
        tester.widget<TextField>(find.byKey(const ValueKey('ai-mentor-input')));
    expect(inputField.controller?.text, '根据我上周的周报和任务，帮我生成一下任务');
    // Did not trigger ask() error ("请先加入实验室或绑定学生后再使用 AI助教")
    expect(find.textContaining('请先加入实验室'), findsNothing);

    // Switch to Mentor role and verify mentor pills + xxx selection
    final container = ProviderScope.containerOf(
        tester.element(find.byType(AiMentorScreen)));
    container.read(roleProvider.notifier).state = UserRole.mentor;
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('ai-prompt-pill-查看周报')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-prompt-pill-学生进度')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-prompt-pill-本组进度')), findsOneWidget);
    expect(find.byKey(const ValueKey('ai-prompt-pill-考勤')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('ai-prompt-pill-学生进度')));
    await tester.pump();
    final mentorInput =
        tester.widget<TextField>(find.byKey(const ValueKey('ai-mentor-input')));
    expect(mentorInput.controller?.text, 'xxx同学的当前科研进度怎么样');
    expect(mentorInput.controller?.selection.baseOffset, 0);
    expect(mentorInput.controller?.selection.extentOffset, 3);
  });

  testWidgets(
      'ResearchProgressTabView places AI 分析科研进度 below 添加新阶段 on wide screens',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          progressCardsProvider.overrideWith(
            (ref) async => {
              'items': [
                {
                  'id': 'c1',
                  'title': '校园垃圾分类识别：开题准备',
                  'description': '比较图片分类方法，明确评价指标。',
                  'status': 'in_progress',
                  'status_label': '正在推进',
                  'suggestion_status': 'none',
                },
              ],
              'locked_by_suggestion': false,
            },
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ResearchProgressTabView(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final addBtnPos =
        tester.getTopLeft(find.byKey(const ValueKey('add-progress-stage-btn')));
    final aiBoxPos = tester.getTopLeft(find.text('AI 分析科研进度'));
    expect(aiBoxPos.dy, greaterThan(addBtnPos.dy));
  });
}
