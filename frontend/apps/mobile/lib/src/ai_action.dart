import 'screens.dart' show AgentRunScreen;
import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data.dart';
import 'models.dart';
import 'design_system.dart';
import 'agent_result_cards.dart';

class AiActionPanel extends ConsumerStatefulWidget {
  const AiActionPanel(
      {required this.title,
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
      super.key});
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
    if (student == null &&
        widget.kind == 'risk_brief' &&
        (widget.question ?? '').contains('全组')) {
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
            if (widget.paperId != null) 'paper_id': widget.paperId
          },
          'input': widget.kind == 'risk_brief'
              ? {
                  'horizon_days': 7,
                  if (widget.question != null) 'question': widget.question,
                  if (widget.reportId != null) 'report_id': widget.reportId
                }
              : widget.kind == 'weekly_report'
                  ? {
                      'week_start': widget.reportId == null
                          ? currentWeek()
                          : (await api
                                  .get('/weekly-reports/${widget.reportId}'))[
                              'week_start'],
                      if (widget.reportId != null) 'report_id': widget.reportId
                    }
                  : widget.kind == 'paper_guide'
                      ? <String, dynamic>{}
                      : {
                          'question':
                              widget.question ?? '请对照当前阶段目标和已有材料，说明缺少的证据与下一步。'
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
              : events.isEmpty
                  ? runStatusLabel(latest['status'])
                  : events
                      .map((e) =>
                          '${eventStepLabel(e['step'] ?? e['type'])} · ${eventStatusLabel(e['status'])}')
                      .join('\n');
          if (!['queued', 'running'].contains(latest['status'])) {
            final result = latest['result'];
            if (result is Map) {
              progress = result['outcome'] == 'insufficient_evidence' ||
                      result['outcome'] == 'needs_input'
                  ? '材料不足，请补充后重新分析'
                  : (result['summary']?.toString() ?? '分析完成');
            }
          }
        });
        if (!['queued', 'running'].contains(latest['status'])) break;
        await Future<void>.delayed(const Duration(seconds: 2));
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
    ref.watch(roleProvider);
    if (widget.kind == 'risk_brief') ref.watch(studentsProvider);
    final result = run?['result'] is Map
        ? Map<String, dynamic>.from(run!['result'])
        : null;
    final enabled = widget.enabled && scope() != null && !busy;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        constraints: BoxConstraints(
            maxWidth: result != null || busy || error != null
                ? double.infinity
                : 360),
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: ResearchDesign.accentSoft,
            borderRadius: ResearchDesign.radius),
        child: Material(
            color: Colors.transparent,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(widget.title,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  if (!busy)
                    Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton(
                            onPressed: enabled ? () => launch() : null,
                            child: Text(error != null
                                ? '重试'
                                : runId == null
                                    ? widget.action
                                    : '重新分析'))),
                  if (busy) ...[
                    const LinearProgressIndicator(),
                    const SizedBox(height: 12),
                    Text(progress.isEmpty ? '正在分析…' : progress,
                        style: const TextStyle(height: 1.6)),
                  ],
                  if (error != null)
                    Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(error!,
                            style: const TextStyle(color: ResearchDesign.red))),
                  if (result != null && !busy) ...[
                    const SizedBox(height: 12),
                    if (result['outcome'] == 'insufficient_evidence' ||
                        result['outcome'] == 'needs_input')
                      const Text('材料不足，请补充后重新分析'),
                    AgentInlineAnswer(result),
                    Material(
                        color: Colors.transparent,
                        child: ExpansionTile(
                            title: const Text('查看建议与操作'),
                            children: [
                              SizedBox(
                                  height: 640,
                                  child: AgentRunScreen(
                                      key: ValueKey(runId), runId: runId)),
                            ])),
                  ],
                ])),
      ),
    );
  }
}
