import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agent_insights.dart' show stripTechnicalIds;
import 'data.dart';
import 'design_system.dart';
import 'models.dart';

/// 除 AI 助教外的统一极简 AI 分析卡片：
/// 未点击时：仅显示「标题 + 按钮」；
/// 分析完成后：仅显示「标题 + 重新分析按钮 + 精炼正文」，去除一切折叠层与冗余操作框。
class AiActionPanel extends ConsumerStatefulWidget {
  const AiActionPanel({
    required this.title,
    required this.kind,
    this.stageId,
    this.taskId,
    this.paperId,
    this.reportId,
    this.question,
    this.description = '',
    this.enabled = true,
    this.compact = false,
    this.action = '开始分析',
    super.key,
  });

  final String title, kind, action;
  final String? stageId, taskId, paperId, reportId, question;
  final String description;
  final bool enabled, compact;

  @override
  ConsumerState<AiActionPanel> createState() => _AiActionPanelState();
}

class _AiActionPanelState extends ConsumerState<AiActionPanel> {
  String? runId, error;
  Map<String, dynamic>? run;
  bool busy = false;
  String progress = '';
  int epoch = 0;

  @override
  void dispose() {
    epoch++;
    super.dispose();
  }

  String? scope() {
    final session = ref.read(sessionProvider).valueOrNull;
    var student = ref.read(selectedStudentProvider);
    if (student == null && ref.read(roleProvider) == UserRole.mentor) {
      final rows = ref.read(studentsProvider).valueOrNull ?? [];
      if (rows.isNotEmpty) student = rows.first['id']?.toString();
    }
    return collaborationScope(session, ref.read(roleProvider), student);
  }

  void clear() {
    epoch++;
    setState(() {
      runId = null;
      run = null;
      progress = '';
      error = null;
      busy = false;
    });
  }

  @override
  void didUpdateWidget(AiActionPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stageId != widget.stageId ||
        oldWidget.taskId != widget.taskId ||
        oldWidget.paperId != widget.paperId ||
        oldWidget.reportId != widget.reportId ||
        oldWidget.question != widget.question ||
        oldWidget.kind != widget.kind) {
      epoch++;
      runId = null;
      run = null;
      progress = '';
      error = null;
      busy = false;
    }
  }

  String _formatCleanResultText(Map<String, dynamic> result) {
    final summary = stripTechnicalIds(
      researchCopy(result['summary']?.toString() ?? '').trim(),
    );
    final rawSteps = (result['next_steps'] as List? ?? [])
        .whereType<Map>()
        .toList();
    if (summary.isNotEmpty && rawSteps.isEmpty) return summary;
    final parts = <String>[
      if (summary.isNotEmpty) summary,
      for (var i = 0; i < rawSteps.length; i++)
        '${i + 1}. ${(rawSteps[i]['title'] ?? '').toString().trim()}'
            '${(rawSteps[i]['description'] ?? '').toString().trim().isNotEmpty ? '：${(rawSteps[i]['description'] ?? '').toString().trim()}' : ''}',
    ];
    return parts.join('\n\n').trim();
  }

  Future<void> launch({bool existing = false}) async {
    if (busy || !widget.enabled || scope() == null) return;
    final requestedScope = scope()!;
    final ticket = epoch;
    bool valid() => mounted && ticket == epoch && requestedScope == scope();
    setState(() {
      busy = true;
      error = null;
      progress = '';
      run = null;
    });
    try {
      final api = ref.read(apiClientProvider);
      if (!existing || runId == null) {
        if (widget.kind == 'stage_plan' &&
            (ref.read(roleProvider) != UserRole.mentor ||
                widget.stageId == null)) {
          throw const ApiFailure('请选择阶段，再生成阶段任务建议');
        }
        final body = {
          'kind': widget.kind,
          'subject': {
            'student_id': requestedScope.split('|').last,
            if (widget.stageId != null) 'stage_id': widget.stageId,
            if (widget.taskId != null) 'task_id': widget.taskId,
            if (widget.paperId != null) 'paper_id': widget.paperId,
          },
          'input': widget.kind == 'risk_brief'
              ? {
                  'horizon_days': 7,
                  if (widget.question != null) 'question': widget.question,
                  if (widget.reportId != null) 'report_id': widget.reportId,
                }
              : widget.kind == 'weekly_report'
                  ? {
                      'week_start': widget.reportId == null
                          ? currentWeek()
                          : (await api
                                  .get('/weekly-reports/${widget.reportId}'))[
                              'week_start'],
                      if (widget.reportId != null) 'report_id': widget.reportId,
                    }
                  : widget.kind == 'paper_guide'
                      ? <String, dynamic>{
                          if (widget.question != null)
                            'question': widget.question,
                        }
                      : {
                          'question': widget.question ??
                              '请结合当前科研阶段目标和已有材料，简明扼要说明接下来怎么做。',
                        },
          'client_context': <String, dynamic>{},
        };
        final created = await api.write('/agent-runs', body);
        if (!valid()) return;
        if (created['run_id'] is! String) {
          throw const ApiFailure('分析暂时无法创建，请重试');
        }
        runId = created['run_id'];
        run = {'status': created['status']};
      }
      if (!mounted || !valid()) return;
      do {
        final latest = await api.get('/agent-runs/$runId');
        if (!valid()) return;
        await verifyReadableRunSources(api, latest['result']);
        final events = await api.runEvents(runId!);
        final streamed = events
            .map((event) =>
                event['delta'] ??
                event['text'] ??
                (event['step'] == 'text_delta' ? event['message'] : '') ??
                '')
            .join();
        if (!valid()) return;
        setState(() {
          run = latest;
          progress = streamed.isNotEmpty
              ? streamed
              : (events.isEmpty ? '正在分析…' : '正在整理建议…');
        });
        if (!['queued', 'running'].contains(latest['status'])) break;
        await Future<void>.delayed(const Duration(milliseconds: 1200));
      } while (valid());
    } catch (e) {
      if (valid()) {
        setState(() {
          if (isAccessFailure(e)) {
            run = null;
            progress = '';
            runId = null;
          }
          error = e.toString();
        });
      }
    } finally {
      if (valid()) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionProvider, (a, b) {
      if (!b.isLoading &&
          (a?.valueOrNull?.authorizationKey !=
                  b.valueOrNull?.authorizationKey ||
              b.valueOrNull?.collaborationEnabled != true)) {
        clear();
      }
    });
    ref.listen(selectedStudentProvider, (a, b) {
      if (a != b) clear();
    });
    ref.listen(roleProvider, (a, b) {
      if (a != b) clear();
    });
    ref.watch(sessionProvider);
    ref.watch(selectedStudentProvider);
    if (ref.watch(roleProvider) == UserRole.mentor) {
      ref.watch(studentsProvider);
    }

    final result = run?['result'] is Map
        ? Map<String, dynamic>.from(run!['result'])
        : null;
    final enabled = widget.enabled && scope() != null && !busy;
    final cleanText = result == null ? '' : _formatCleanResultText(result);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: ResearchDesign.accentSoft,
        borderRadius: ResearchDesign.radius,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.title,
                  style: const TextStyle(
                      fontSize: 15.5, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (!busy)
            FilledButton(
              onPressed: enabled ? () => launch() : null,
              child: Text(
                error != null
                    ? '重试'
                    : runId == null
                        ? widget.action
                        : '重新分析',
              ),
            ),
          if (busy) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            Text(
              progress.isEmpty ? '正在分析…' : progress,
              style: const TextStyle(fontSize: 13.5, height: 1.55),
            ),
          ],
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error!,
                style: const TextStyle(color: ResearchDesign.red, fontSize: 13),
              ),
            ),
          if (result != null && !busy) ...[
            const SizedBox(height: 10),
            Text(
              (result['outcome'] == 'insufficient_evidence' ||
                      result['outcome'] == 'needs_input')
                  ? (cleanText.isNotEmpty ? cleanText : '材料不足，请补充任务记录后重新分析。')
                  : (cleanText.isNotEmpty ? cleanText : '分析已完成。'),
              style: const TextStyle(fontSize: 14, height: 1.6),
            ),
          ],
        ],
      ),
    );
  }
}
