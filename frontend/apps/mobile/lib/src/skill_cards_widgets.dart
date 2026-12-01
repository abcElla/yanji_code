import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'data.dart';
import 'design_system.dart';
import 'file_transfer.dart';
import 'workflow_forms.dart';

/// 渲染 Agent Skills 产出的全部富交互卡片（位于聊天框回复正文的上方）
class AgentSkillCardsSection extends ConsumerWidget {
  const AgentSkillCardsSection({required this.cards, super.key});

  final List<Map<String, dynamic>> cards;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (cards.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final card in cards)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _buildSingleCard(context, ref, card),
          ),
      ],
    );
  }

  Widget _buildSingleCard(
      BuildContext context, WidgetRef ref, Map<String, dynamic> card) {
    final type = (card['card_type'] ?? '').toString();
    final title = (card['title'] ?? '').toString();
    final data = card['data'] is Map
        ? Map<String, dynamic>.from(card['data'] as Map)
        : <String, dynamic>{};

    return switch (type) {
      'weekly_report_draft_link' =>
        _WeeklyReportDraftLinkCard(title: title, data: data),
      'task_draft_link' => _TaskDraftLinkCard(title: title, data: data),
      'recommended_papers' =>
        _RecommendedPapersCard(title: title, data: data),
      'unread_reports_list' =>
        _UnreadReportsListCard(title: title, data: data),
      'student_progress_tasks' =>
        _StudentProgressTasksCard(title: title, data: data),
      'attendance_bar_chart' =>
        _AttendanceBarChartCard(title: title, data: data),
      'lab_weekly_progress_card' =>
        _LabWeeklyProgressCard(title: title, data: data),
      _ => const SizedBox.shrink(),
    };
  }
}

/// 学生端 Skill 1：生成好的周报跳转链接卡片
class _WeeklyReportDraftLinkCard extends ConsumerWidget {
  const _WeeklyReportDraftLinkCard({required this.title, required this.data});
  final String title;
  final Map<String, dynamic> data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final donePreview = (data['done_text'] ?? '').toString().trim();
    return InkWell(
      key: const ValueKey('skill-card-weekly-report-link'),
      borderRadius: BorderRadius.circular(14),
      onTap: () {
        ref.read(pendingReportDraftProvider.notifier).state = data;
        context.push('/report-draft');
      },
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: ResearchDesign.accentSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: ResearchDesign.accent.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            const ResearchIcon(Icons.description_outlined,
                color: ResearchDesign.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.isNotEmpty ? title : '本周周报草稿（点击查看并编辑）',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: ResearchDesign.accent,
                    ),
                  ),
                  if (donePreview.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      donePreview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12.5, color: ResearchDesign.muted),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.open_in_new_rounded,
                size: 18, color: ResearchDesign.accent),
          ],
        ),
      ),
    );
  }
}

/// 学生端 Skill 2：生成好的任务跳转链接卡片
class _TaskDraftLinkCard extends ConsumerWidget {
  const _TaskDraftLinkCard({required this.title, required this.data});
  final String title;
  final Map<String, dynamic> data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final descPreview = (data['description'] ?? '').toString().trim();
    final due = (data['due_at'] ?? '').toString().trim();
    return InkWell(
      key: const ValueKey('skill-card-task-link'),
      borderRadius: BorderRadius.circular(14),
      onTap: () {
        ref.read(pendingTaskDraftProvider.notifier).state = data;
        context.push('/task-draft');
      },
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: ResearchDesign.accentSoft,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: ResearchDesign.accent.withValues(alpha: 0.35)),
        ),
        child: Row(
          children: [
            const ResearchIcon(Icons.task_alt_rounded,
                color: ResearchDesign.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.isNotEmpty ? title : '新任务草稿（点击查看并保存）',
                    style: const TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: ResearchDesign.accent,
                    ),
                  ),
                  if (descPreview.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      descPreview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12.5, color: ResearchDesign.muted),
                    ),
                  ],
                  if (due.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '建议截止：$due · 点击跳转任务填写页编辑保存',
                      style: const TextStyle(
                          fontSize: 12, color: ResearchDesign.accent),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.open_in_new_rounded,
                size: 18, color: ResearchDesign.accent),
          ],
        ),
      ),
    );
  }
}

/// 学生端 Skill 3：相近方向实验室论文与案例推荐（点击直接下载）
class _RecommendedPapersCard extends ConsumerStatefulWidget {
  const _RecommendedPapersCard({required this.title, required this.data});
  final String title;
  final Map<String, dynamic> data;

  @override
  ConsumerState<_RecommendedPapersCard> createState() =>
      _RecommendedPapersCardState();
}

class _RecommendedPapersCardState
    extends ConsumerState<_RecommendedPapersCard> {
  final Set<String> _downloading = <String>{};

  Future<void> _downloadPaper(Map paper) async {
    final fileId = paper['file_id']?.toString() ?? '';
    final paperId = paper['paper_id']?.toString() ?? '';
    final paperTitle = (paper['title'] ?? '实验室文献').toString();
    if (fileId.isEmpty || _downloading.contains(fileId)) return;

    setState(() => _downloading.add(fileId));
    try {
      final api = ref.read(apiClientProvider);
      final meta = await api.get('/files/$fileId');
      final response = await api.dio.get<List<int>>(
        '/files/$fileId/download',
        options: Options(responseType: ResponseType.bytes),
      );
      final mime = meta['mime']?.toString() ?? 'application/pdf';
      final ext = mime.contains('pdf') ? '.pdf' : '.docx';
      final safeTitle = paperTitle.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      final fileName =
          safeTitle.toLowerCase().endsWith(ext) ? safeTitle : '$safeTitle$ext';
      await saveDownloadedFile(response.data!, fileName, mime);
      // 记录学生阅读下载埋点供导师查看
      try {
        await api.post('/governance/resource-events', {
          'resource_type': 'paper',
          'resource_id': paperId,
          'resource_title': paperTitle,
          'action': 'download',
        });
      } catch (_) {}
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已下载《$paperTitle》')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('下载失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _downloading.remove(fileId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final papers = (widget.data['papers'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final exemplars = (widget.data['exemplars'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    if (papers.isEmpty && exemplars.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFFF8F9FC),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: ResearchDesign.border),
        ),
        child: const Text(
          '当前实验室共享资料库暂无相近文献，请先结合下方导师经验指导推进。',
          style: TextStyle(fontSize: 13, color: ResearchDesign.muted),
        ),
      );
    }

    return Container(
      key: const ValueKey('skill-card-recommended-papers'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFAF9FE),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ResearchDesign.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.title.isNotEmpty ? widget.title : '推荐实验室论文与案例（点击即可下载）',
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          for (final p in papers)
            Builder(builder: (context) {
              final fid = p['file_id']?.toString() ?? '';
              final busy = _downloading.contains(fid);
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: ResearchDesign.border),
                ),
                child: ListTile(
                  dense: true,
                  leading: const Icon(Icons.menu_book_rounded,
                      color: ResearchDesign.accent, size: 20),
                  title: Text(
                    '${p['title'] ?? '实验室文献'}',
                    style: const TextStyle(
                        fontSize: 13.5, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    [
                      if ((p['category'] ?? '').toString().isNotEmpty)
                        p['category'].toString(),
                      if ((p['authors'] ?? '').toString().isNotEmpty)
                        p['authors'].toString(),
                      if (p['publication_year'] != null)
                        '${p['publication_year']}',
                    ].join(' · '),
                    style: const TextStyle(
                        fontSize: 12, color: ResearchDesign.muted),
                  ),
                  trailing: fid.isEmpty
                      ? null
                      : TextButton.icon(
                          onPressed: busy ? null : () => _downloadPaper(p),
                          icon: busy
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Icon(Icons.download_rounded, size: 16),
                          label: Text(busy ? '下载中' : '下载'),
                        ),
                  onTap: fid.isEmpty || busy ? null : () => _downloadPaper(p),
                ),
              );
            }),
          for (final ex in exemplars.take(3))
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: ResearchDesign.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.lightbulb_outline,
                          size: 16, color: ResearchDesign.teal),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '实验室案例：${ex['title'] ?? ''}',
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w700),
                        ),
                      ),
                    ],
                  ),
                  if ((ex['takeaway'] ?? '').toString().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      '经验要点：${ex['takeaway']}',
                      style: const TextStyle(
                          fontSize: 12.5, color: ResearchDesign.muted),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 导师端 Skill 1：未看周报列表（一行一个周报，点击进入周报审阅卡片）
class _UnreadReportsListCard extends ConsumerWidget {
  const _UnreadReportsListCard({required this.title, required this.data});
  final String title;
  final Map<String, dynamic> data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = (data['items'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    return Container(
      key: const ValueKey('skill-card-unread-reports'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFAF9FE),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ResearchDesign.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title.isNotEmpty ? title : '未审阅学生周报',
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '太棒了，当前所有同学提交的周报均已审阅完毕！',
                style: TextStyle(fontSize: 13, color: ResearchDesign.teal),
              ),
            ),
          for (final it in items)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: ResearchDesign.border),
              ),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.assignment_outlined,
                    color: ResearchDesign.purple, size: 20),
                title: Text(
                  '${it['title'] ?? '${it['student_name']} 的周报'}',
                  style: const TextStyle(
                      fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                subtitle: (it['done_summary'] ?? '').toString().isNotEmpty
                    ? Text(
                        '本周进展：${it['done_summary']}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 12, color: ResearchDesign.muted),
                      )
                    : null,
                trailing: const Icon(Icons.chevron_right, size: 18),
                onTap: () {
                  final sid = it['student_id']?.toString();
                  final rid = it['report_id']?.toString() ?? '';
                  if (sid != null && sid.isNotEmpty) {
                    ref.read(selectedStudentProvider.notifier).state = sid;
                  }
                  if (it['report_kind'] == 'word') {
                    context.push('/word-reports/${Uri.encodeComponent(rid)}');
                  } else {
                    ref.read(selectedReportProvider.notifier).state = rid;
                    context.push('/reports/${Uri.encodeComponent(rid)}');
                  }
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// 导师端 Skill 2：某同学近两周任务列表（一行一个任务，点击跳任务详情页给建议）
class _StudentProgressTasksCard extends ConsumerWidget {
  const _StudentProgressTasksCard({required this.title, required this.data});
  final String title;
  final Map<String, dynamic> data;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sid = data['student_id']?.toString() ?? '';
    final tasks = (data['tasks'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    return Container(
      key: const ValueKey('skill-card-student-tasks'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFAF9FE),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ResearchDesign.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title.isNotEmpty ? title : '近两周科研任务（点击查看并给建议）',
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          if (tasks.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                '该同学近两周暂无填写任务记录。',
                style: TextStyle(fontSize: 13, color: ResearchDesign.muted),
              ),
            ),
          for (final t in tasks)
            Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: ResearchDesign.border),
              ),
              child: ListTile(
                dense: true,
                leading: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: ResearchDesign.accentSoft,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${t['week_tag'] ?? '近期'}',
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: ResearchDesign.accent,
                    ),
                  ),
                ),
                title: Text(
                  '${t['title'] ?? '未命名任务'}',
                  style: const TextStyle(
                      fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                subtitle: Text(
                  '状态：${t['status_label'] ?? '推进中'}',
                  style: const TextStyle(
                      fontSize: 12, color: ResearchDesign.muted),
                ),
                trailing: const Icon(Icons.chevron_right, size: 18),
                onTap: () {
                  final tid = t['task_id']?.toString() ?? '';
                  if (tid.isEmpty) return;
                  if (sid.isNotEmpty) {
                    ref.read(selectedStudentProvider.notifier).state = sid;
                  }
                  context.push('/tasks/${Uri.encodeComponent(tid)}');
                },
              ),
            ),
        ],
      ),
    );
  }
}

/// 导师端 Skill 3：考勤迟到次数柱状图（一图只展示同一级的同学，横轴姓名、纵轴迟到次数）
class _AttendanceBarChartCard extends StatefulWidget {
  const _AttendanceBarChartCard({required this.title, required this.data});
  final String title;
  final Map<String, dynamic> data;

  @override
  State<_AttendanceBarChartCard> createState() =>
      _AttendanceBarChartCardState();
}

class _AttendanceBarChartCardState extends State<_AttendanceBarChartCard> {
  int _selectedCohortIndex = 0;

  @override
  Widget build(BuildContext context) {
    final cohorts = (widget.data['cohorts'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    if (cohorts.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: ResearchDesign.border),
        ),
        child: const Text(
          '当前暂无已分组学生考勤数据。',
          style: TextStyle(fontSize: 13, color: ResearchDesign.muted),
        ),
      );
    }

    final idx = _selectedCohortIndex.clamp(0, cohorts.length - 1);
    final activeCohort = cohorts[idx];
    final cohortLabel =
        activeCohort['cohort_label']?.toString() ?? '同级考勤统计';
    final bars = (activeCohort['bars'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    var maxVal = 1;
    for (final b in bars) {
      final v = (b['tardy_count'] as num?)?.toInt() ?? 0;
      if (v > maxVal) maxVal = v;
    }

    return Container(
      key: const ValueKey('skill-card-attendance-chart'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ResearchDesign.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.bar_chart_rounded,
                  color: ResearchDesign.accent, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.title.isNotEmpty ? widget.title : '实验室考勤迟到统计',
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '当前展示分级：$cohortLabel（纵轴：迟到次数）',
            style: const TextStyle(fontSize: 12.5, color: ResearchDesign.muted),
          ),
          if (cohorts.length > 1) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (var i = 0; i < cohorts.length; i++)
                  ChoiceChip(
                    label: Text(
                      '${cohorts[i]['cohort_label'] ?? '分组'}',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                    selected: i == idx,
                    onSelected: (_) => setState(() => _selectedCohortIndex = i),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 18),
          SizedBox(
            height: 186,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final b in bars)
                    Builder(builder: (context) {
                      final count = (b['tardy_count'] as num?)?.toInt() ?? 0;
                      final ratio = count == 0 ? 0.06 : (count / maxVal);
                      final barHeight = (120 * ratio).clamp(8.0, 120.0);
                      final color = count == 0
                          ? ResearchDesign.teal.withValues(alpha: 0.45)
                          : (count >= 3
                              ? ResearchDesign.orange
                              : ResearchDesign.accent);
                      return Container(
                        width: 68,
                        margin: const EdgeInsets.symmetric(horizontal: 8),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Text(
                              '$count次',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: count == 0
                                    ? ResearchDesign.teal
                                    : Colors.black87,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Container(
                              width: 32,
                              height: barHeight,
                              decoration: BoxDecoration(
                                color: color,
                                borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(8)),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${b['student_name'] ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 导师端 Skill 4：本周学生进展三态卡片（点击学生行跳当周任务页，底部仅保留「本周全组简报」按钮）
class _LabWeeklyProgressCard extends ConsumerStatefulWidget {
  const _LabWeeklyProgressCard({required this.title, required this.data});
  final String title;
  final Map<String, dynamic> data;

  @override
  ConsumerState<_LabWeeklyProgressCard> createState() =>
      _LabWeeklyProgressCardState();
}

class _LabWeeklyProgressCardState
    extends ConsumerState<_LabWeeklyProgressCard> {
  bool _showBrief = false;
  bool _loadingBrief = false;
  String? _briefText;

  Future<void> _generateOrToggleBrief() async {
    if (_briefText != null && _briefText!.isNotEmpty) {
      setState(() => _showBrief = !_showBrief);
      return;
    }
    final preset = (widget.data['concise_brief'] ?? '').toString().trim();
    if (preset.isNotEmpty) {
      setState(() {
        _briefText = preset;
        _showBrief = true;
      });
      return;
    }
    setState(() => _loadingBrief = true);
    try {
      final res = await ref
          .read(apiClientProvider)
          .get('/governance/mentor/weekly-brief');
      if (mounted) {
        setState(() {
          _briefText = (res['concise_brief'] ?? res['markdown_brief'] ?? '')
              .toString()
              .trim();
          _showBrief = true;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('获取简报失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _loadingBrief = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.data['summary'] is Map
        ? widget.data['summary'] as Map
        : const {};
    final red = (summary['red'] as num?)?.toInt() ?? 0;
    final amber = (summary['amber'] as num?)?.toInt() ?? 0;
    final green = (summary['green'] as num?)?.toInt() ?? 0;
    final agenda = (widget.data['meeting_agenda'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    return Container(
      key: const ValueKey('skill-card-lab-weekly-progress'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: ResearchDesign.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const ResearchIcon(Icons.radar_rounded,
                  color: ResearchDesign.accent),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title.isNotEmpty ? widget.title : '本周学生进展',
                      style: const TextStyle(
                          fontSize: 15.5, fontWeight: FontWeight.w700),
                    ),
                    const Text(
                      '结合学生任务困难标记与 AI 助教对话掌握度综合评判',
                      style:
                          TextStyle(fontSize: 12.5, color: ResearchDesign.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _TriMetricPill(
                  count: red,
                  label: '需疏通',
                  bg: const Color(0xFFFFF2F0),
                  fg: const Color(0xFFD45A3A),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _TriMetricPill(
                  count: amber,
                  label: '待拍板',
                  bg: const Color(0xFFFFF8EC),
                  fg: const Color(0xFFBE7A12),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _TriMetricPill(
                  count: green,
                  label: '推进平稳',
                  bg: const Color(0xFFEEFAF5),
                  fg: const Color(0xFF168568),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Text(
            '本周学生状态明细（点击可跳转该同学当周任务界面给出建议）',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          for (final item in agenda)
            Builder(builder: (context) {
              final sid = item['student_id']?.toString() ?? '';
              final health = item['health']?.toString() ?? 'green';
              final dotColor = switch (health) {
                'red' => const Color(0xFFD45A3A),
                'amber' => const Color(0xFFBE7A12),
                _ => const Color(0xFF168568),
              };
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: sid.isEmpty
                      ? null
                      : () {
                          ref.read(selectedStudentProvider.notifier).state =
                              sid;
                          context
                              .push('/student-tasks/${Uri.encodeComponent(sid)}');
                        },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF9FAFC),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: ResearchDesign.border),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: dotColor,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${item['topic'] ?? item['student_name'] ?? ''}',
                                style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700),
                              ),
                              if ((item['action'] ?? '').toString().isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    '${item['action']}',
                                    style: const TextStyle(
                                        fontSize: 12,
                                        color: ResearchDesign.muted),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right,
                            size: 18, color: ResearchDesign.muted),
                      ],
                    ),
                  ),
                ),
              );
            }),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              key: const ValueKey('generate-weekly-group-brief-btn'),
              onPressed: _loadingBrief ? null : _generateOrToggleBrief,
              icon: _loadingBrief
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.summarize_outlined, size: 17),
              label: Text(_showBrief ? '收起本周全组简报' : '本周全组简报'),
            ),
          ),
          if (_showBrief && (_briefText ?? '').isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: ResearchDesign.accentSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _briefText!,
                style: const TextStyle(fontSize: 13.5, height: 1.6),
              ),
            ),
        ],
      ),
    );
  }
}

class _TriMetricPill extends StatelessWidget {
  const _TriMetricPill({
    required this.count,
    required this.label,
    required this.bg,
    required this.fg,
  });

  final int count;
  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Text(
            '$count',
            style: TextStyle(
                fontSize: 18, fontWeight: FontWeight.w800, color: fg),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.w600, color: fg),
          ),
        ],
      ),
    );
  }
}
