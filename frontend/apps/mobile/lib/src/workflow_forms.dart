import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';
import 'data.dart';
import 'design_system.dart';
import 'models.dart';
import 'notice.dart';
import 'agent_result_cards.dart' show objectRows, SourceReferences;

/// 通用安全返回助手：优先 pop 回到上一个界面，若为深链接直开无历史栈则退回 fallback 路由
void safePopOrGo(BuildContext context, [String fallback = '/work']) {
  if (Navigator.of(context).canPop()) {
    Navigator.of(context).pop();
  } else if (context.canPop()) {
    context.pop();
  } else {
    context.go(fallback);
  }
}

Widget buildBackLeading(BuildContext context, [String fallback = '/work']) =>
    IconButton(
      key: const ValueKey('universal-back-btn'),
      tooltip: '返回上一页',
      icon: const Icon(Icons.arrow_back),
      onPressed: () => safePopOrGo(context, fallback),
    );

/// 用于从 AI 助教跳转预填周报与任务的临时状态 Provider
final pendingReportDraftProvider =
    StateProvider<Map<String, dynamic>?>((ref) => null);
final pendingTaskDraftProvider =
    StateProvider<Map<String, dynamic>?>((ref) => null);

class WeeklyReportForm extends ConsumerStatefulWidget {
  const WeeklyReportForm({
    required this.report,
    this.initialDraft,
    super.key,
  });

  final Map<String, dynamic> report;
  final Map<String, dynamic>? initialDraft;

  @override
  ConsumerState<WeeklyReportForm> createState() => _WeeklyReportFormState();
}

class _WeeklyReportFormState extends ConsumerState<WeeklyReportForm> {
  final fields = {
    for (final k in reportSections.keys) k: TextEditingController()
  };
  final reply = TextEditingController();
  bool busy = false, dirty = false;
  String decision = 'reviewed';
  late Map<String, dynamic> _activeReport;

  Map<String, dynamic> get report => _activeReport;

  @override
  void initState() {
    super.initState();
    _activeReport = Map<String, dynamic>.from(widget.report);
    fill();
    _applyInitialDraftIfPresent();
  }

  void fill() {
    for (final k in fields.keys) {
      fields[k]!.text = reportSectionText(report[k]);
    }
    final latest = (report['latest_mentor_feedback'] ?? '').toString().trim();
    if (latest.isNotEmpty) {
      reply.text = latest;
    } else {
      final revs = objectRows(report['reviews']);
      if (revs.isNotEmpty) {
        reply.text = (revs.last['body'] ?? '').toString().trim();
      }
    }
  }

  void _applyInitialDraftIfPresent() {
    final draft = widget.initialDraft;
    if (draft == null) return;
    final mapping = {
      'done_items': draft['done_text'] ?? draft['done_items'],
      'issues': draft['issues_text'] ?? draft['issues'],
      'next_plan': draft['next_text'] ?? draft['next_plan'],
      'help_needed': draft['help_text'] ?? draft['help_needed'],
    };
    var hasAny = false;
    for (final entry in mapping.entries) {
      final text = (entry.value ?? '').toString().trim();
      if (text.isNotEmpty) {
        fields[entry.key]!.text = text;
        hasAny = true;
      }
    }
    if (hasAny) dirty = true;
  }

  @override
  void didUpdateWidget(covariant WeeklyReportForm old) {
    super.didUpdateWidget(old);
    if (old.report['id'] != widget.report['id'] ||
        (!dirty && old.report['version'] != widget.report['version'])) {
      _activeReport = Map<String, dynamic>.from(widget.report);
      fill();
    }
  }

  @override
  void dispose() {
    for (final c in [...fields.values, reply]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save({bool submit = false, bool review = false}) async {
    if (!review && submit) {
      final allEmpty = fields.values.every((c) => c.text.trim().isEmpty);
      if (allEmpty) {
        workflowNotice(context, '请先填写本周进展或计划后再提交');
        return;
      }
    }

    setState(() => busy = true);
    try {
      final api = ref.read(apiClientProvider);
      if (review) {
        final opinion = reply.text.trim();
        final reviewed = await api.write('/weekly-reports/${report['id']}/reviews', {
          'expected_version': report['version'],
          'report_revision': report['revision'] ?? report['current_revision'],
          'decision': 'reviewed',
          'body': opinion,
        });
        if (reviewed['report'] is Map) {
          _activeReport = Map<String, dynamic>.from(reviewed['report'] as Map);
        }
      } else {
        // 若是从 AI 助教预填或新建进来的记录，后端会自动同周覆盖或创建
        if (report['id'] == null || report['id'].toString().isEmpty) {
          final weekStart =
              (report['week_start'] ?? currentWeek()).toString();
          final created =
              await api.write('/weekly-reports', {'week_start': weekStart});
          _activeReport = Map<String, dynamic>.from(created);
          ref.read(selectedReportProvider.notifier).state =
              '${_activeReport['id']}';
        }
        final saved = await api.write(
            '/weekly-reports/${report['id']}',
            reportFormPatch(
                report, {for (final e in fields.entries) e.key: e.value.text}),
            method: 'PATCH');
        _activeReport = Map<String, dynamic>.from(saved);
        final version = _activeReport['version'] ??
            (await api.get('/weekly-reports/${report['id']}'))['version'];
        _activeReport['version'] = version;
        if (submit) {
          final submitted = await api.write('/weekly-reports/${report['id']}/submit',
              {'expected_version': version});
          _activeReport = Map<String, dynamic>.from(submitted);
        }
      }
      dirty = false;
      if (report['id'] != null) {
        ref.invalidate(reportProvider('${report['id']}'));
      }
      ref.invalidate(reportsProvider);
      ref.invalidate(dashboardProvider);
      if (mounted) {
        workflowNotice(
            context,
            review
                ? (reply.text.trim().isEmpty ? '已标记为已阅' : '导师建议已保存')
                : submit
                    ? '周报已保存并提交'
                    : '周报已保存');
      }
    } catch (e) {
      if (mounted) workflowNotice(context, e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> deleteDraft() async {
    if (report['id'] == null) {
      safePopOrGo(context, '/work?tab=reports');
      return;
    }
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(title: const Text('确认删除这份周报？'), actions: [
              TextButton(
                  onPressed: () => Navigator.pop(c, false),
                  child: const Text('取消')),
              FilledButton(
                  onPressed: () => Navigator.pop(c, true),
                  child: const Text('删除'))
            ]));
    if (confirmed != true || !mounted) return;
    setState(() => busy = true);
    try {
      await ref.read(apiClientProvider).write('/weekly-reports/${report['id']}',
          {'expected_version': report['version']},
          method: 'DELETE');
      ref.read(selectedReportProvider.notifier).state = null;
      ref.invalidate(reportsProvider);
      ref.invalidate(dashboardProvider);
      if (mounted) {
        workflowNotice(context, '周报已删除');
        safePopOrGo(context, '/work?tab=reports');
      }
    } catch (e) {
      if (mounted) workflowNotice(context, e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    final editable = !mentor;
    final weekTitle = report['week_start'] ?? currentWeek();
    final studentName = (report['student_name'] ?? '').toString().trim();
    final panelTitle = mentor && studentName.isNotEmpty
        ? '$studentName · $weekTitle 周报'
        : '$weekTitle 周报';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ResearchPanel(
          title: panelTitle,
          icon: Icons.description_outlined,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final e in reportSections.entries) ...[
              formField(e.value, fields[e.key]!,
                  lines: 3, readOnly: !editable, onChanged: () => dirty = true),
              for (final item in objectRows(report[e.key]))
                SourceReferences(item['source_refs']),
            ],
            if (!mentor) ...[
              if ((report['latest_mentor_feedback'] ?? '')
                  .toString()
                  .trim()
                  .isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: ResearchDesign.teal.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    '导师意见：${report['latest_mentor_feedback']}',
                    style: const TextStyle(
                        color: ResearchDesign.teal,
                        fontWeight: FontWeight.w600),
                  ),
                )
              else
                for (final review in objectRows(report['reviews']))
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: ResearchDesign.teal.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '导师意见：${review['body'] ?? ''}',
                      style: const TextStyle(
                          color: ResearchDesign.teal,
                          fontWeight: FontWeight.w600),
                    ),
                  ),
            ],
            if (editable) ...[
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (report['id'] != null)
                    TextButton.icon(
                        style: TextButton.styleFrom(
                            foregroundColor: ResearchDesign.danger),
                        onPressed: busy ? null : deleteDraft,
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('删除周报')),
                  const Spacer(),
                  OutlinedButton(
                      key: const ValueKey('report-save-btn'),
                      onPressed: busy ? null : () => save(),
                      child: const Text('保存')),
                  const SizedBox(width: 12),
                  FilledButton(
                      key: const ValueKey('report-submit-btn'),
                      onPressed: busy ? null : () => save(submit: true),
                      child: const Text('提交')),
                ],
              ),
            ],
            if (mentor && report['status'] != 'draft') ...[
              formField('导师意见', reply, lines: 3),
              Row(
                children: [
                  if (report['id'] != null)
                    TextButton.icon(
                        style: TextButton.styleFrom(
                            foregroundColor: ResearchDesign.danger),
                        onPressed: busy ? null : deleteDraft,
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('删除周报')),
                  const Spacer(),
                  FilledButton(
                      onPressed: busy ? null : () => save(review: true),
                      child: const Text('保存建议')),
                ],
              ),
            ],
            if (busy) const LinearProgressIndicator(),
          ])),
    ]);
  }
}

class TaskContentForm extends ConsumerStatefulWidget {
  const TaskContentForm({
    required this.task,
    required this.difficulty,
    required this.recordEditor,
    this.onRegisterTaskSaver,
    super.key,
  });

  final ResearchTask task;
  final String difficulty;
  final Widget recordEditor;
  final void Function(Future<void> Function()?)? onRegisterTaskSaver;

  @override
  ConsumerState<TaskContentForm> createState() => _TaskContentFormState();
}

class _TaskContentFormState extends ConsumerState<TaskContentForm> {
  final title = TextEditingController(),
      goal = TextEditingController(),
      criteria = TextEditingController(),
      feedback = TextEditingController();
  DateTime? dueDate;
  List<String> pending = [];
  bool busy = false, dirty = false;

  String? _formatDate(DateTime? d) => d == null
      ? null
      : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    fill();
    widget.onRegisterTaskSaver?.call(_saveStudentPlanIfDirty);
    Future.microtask(load);
  }

  void fill() {
    title.text = widget.task.title;
    goal.text = widget.task.description;
    criteria.text = widget.task.criteria.join('\n');
    dueDate = widget.task.dueAt != null
        ? DateTime.tryParse(widget.task.dueAt!)
        : null;
  }

  Future<void> _saveStudentPlanIfDirty() async {
    final mentor = ref.read(roleProvider) == UserRole.mentor;
    if (mentor || !dirty || widget.task.stageId != null) return;
    if (title.text.trim().isEmpty) {
      throw const ApiFailure('任务名称不能为空');
    }
    await ref.read(apiClientProvider).write(
        '/tasks/${widget.task.id}',
        {
          'expected_version': widget.task.version,
          'title': title.text.trim(),
          'description': goal.text.trim(),
          'acceptance_criteria': criteria.text
              .split('\n')
              .where((s) => s.trim().isNotEmpty)
              .toList(),
          'due_at': _formatDate(dueDate),
        },
        method: 'PATCH');
    dirty = false;
    ref.invalidate(taskProvider(widget.task.id));
    ref.invalidate(tasksProvider);
    ref.invalidate(dashboardProvider);
  }

  Future<void> load() async {
    final taskId = widget.task.id;
    final auth = ref.read(sessionProvider).valueOrNull?.authorizationKey;
    final selected = ref.read(selectedStudentProvider);
    bool valid() =>
        mounted &&
        widget.task.id == taskId &&
        ref.read(sessionProvider).valueOrNull?.authorizationKey == auth &&
        ref.read(selectedStudentProvider) == selected;
    try {
      final raw =
          await ref.read(apiClientProvider).get('/tasks/${widget.task.id}');
      if (valid() && !dirty) {
        setState(() {
          feedback.text = '${raw['mentor_feedback'] ?? ''}';
          pending = List<String>.from(raw['pending_mentor_fields'] ?? []);
        });
      }
    } catch (e) {
      if (mounted && valid()) workflowNotice(context, e.toString());
    }
  }

  @override
  void didUpdateWidget(covariant TaskContentForm old) {
    super.didUpdateWidget(old);
    if (old.task.version != widget.task.version && !dirty) {
      fill();
      Future.microtask(load);
    }
  }

  @override
  void dispose() {
    widget.onRegisterTaskSaver?.call(null);
    for (final c in [title, goal, criteria, feedback]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save(bool acknowledge) async {
    if (!acknowledge && title.text.trim().isEmpty) {
      workflowNotice(context, '任务名称不能为空');
      return;
    }
    setState(() => busy = true);
    try {
      await ref.read(apiClientProvider).write(
          '/tasks/${widget.task.id}${acknowledge ? '/acknowledge' : ''}',
          {
            'expected_version': widget.task.version,
            if (!acknowledge) ...{
              'title': title.text.trim(),
              'description': goal.text.trim(),
              'acceptance_criteria': criteria.text
                  .split('\n')
                  .where((s) => s.trim().isNotEmpty)
                  .toList(),
              'due_at': _formatDate(dueDate),
              'mentor_feedback': feedback.text.trim()
            },
          },
          method: acknowledge ? 'POST' : 'PATCH');
      dirty = false;
      ref.invalidate(taskProvider(widget.task.id));
      ref.invalidate(tasksProvider);
      ref.invalidate(blockedStudentIdsProvider);
      ref.invalidate(dashboardProvider);
      if (mounted) {
        setState(() => pending = []);
        workflowNotice(context, acknowledge ? '已确认修改' : '已保存');
      }
    } catch (e) {
      if (mounted) workflowNotice(context, e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _pickDueDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: dueDate ?? now.add(const Duration(days: 7)),
      firstDate: DateTime(now.year - 2),
      lastDate: DateTime(now.year + 5),
    );
    if (picked != null && mounted) {
      setState(() {
        dueDate = picked;
        dirty = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(selectedStudentProvider, (previous, next) {
      if (previous != next) {
        setState(() {
          pending = [];
          feedback.clear();
        });
      }
    });
    ref.listen(sessionProvider, (previous, next) {
      if (previous?.valueOrNull?.authorizationKey !=
          next.valueOrNull?.authorizationKey) {
        setState(() {
          pending = [];
          feedback.clear();
        });
      }
    });
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    final canEditPlan = mentor || widget.task.stageId == null;
    Color? changed(String key) =>
        !mentor && pending.contains(key) ? Colors.red.shade700 : null;
    final statusText = widget.task.mentorRepliedUnread &&
            widget.task.status != TaskStatus.blocked
        ? '导师已回复'
        : (const {
              TaskStatus.todo: '进行中',
              TaskStatus.inProgress: '进行中',
              TaskStatus.blocked: '遇到困难',
              TaskStatus.submitted: '进行中',
              TaskStatus.completed: '已完成'
            }[widget.task.status] ??
            '进行中');
    final dueDisplay =
        dueDate == null ? '未设置截止日期' : '${_formatDate(dueDate)} 截止';
    return ResearchPanel(
        title: '任务',
        icon: Icons.task_alt,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text('$statusText · $dueDisplay',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              if (canEditPlan)
                OutlinedButton.icon(
                  onPressed: busy ? null : _pickDueDate,
                  icon: const Icon(Icons.calendar_today, size: 15),
                  label: Text(dueDate == null ? '设置截止日期' : '修改截止日期'),
                ),
              if (canEditPlan && dueDate != null)
                TextButton(
                  onPressed: busy
                      ? null
                      : () => setState(() {
                            dueDate = null;
                            dirty = true;
                          }),
                  child: const Text('清除日期'),
                ),
            ],
          ),
          const SizedBox(height: 16),
          formField('任务名称', title,
              readOnly: !canEditPlan,
              color: changed('title'),
              onChanged: () => dirty = true),
          formField('任务目标与内容', goal,
              lines: 3,
              readOnly: !canEditPlan,
              color: changed('description'),
              onChanged: () => dirty = true),
          formField('完成要求', criteria,
              lines: 2,
              readOnly: !canEditPlan,
              color: changed('acceptance_criteria'),
              onChanged: () => dirty = true),
          if (!mentor && pending.isNotEmpty)
            Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                    onPressed: busy ? null : () => save(true),
                    icon: const Icon(Icons.check_box_outline_blank),
                    label: const Text('确认导师修改'))),
          const Divider(height: 28),
          const Text('任务记录', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          widget.recordEditor,
          if (widget.difficulty.isNotEmpty) ...[
            const Divider(height: 28),
            const Text('遇到的困难', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(widget.difficulty)
          ],
          const SizedBox(height: 16),
          if (mentor)
            formField('导师建议', feedback, lines: 3, onChanged: () => dirty = true)
          else if (feedback.text.isNotEmpty) ...[
            const Text('导师建议', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: ResearchDesign.teal.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(feedback.text,
                  style: const TextStyle(color: ResearchDesign.teal)),
            ),
          ],
          if (mentor)
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                  onPressed: busy ? null : () => save(false),
                  child: const Text('保存建议')),
            ),
          if (busy) const LinearProgressIndicator(),
        ]));
  }
}

Map<String, dynamic>? currentTaskRecord(List<Map<String, dynamic>> rows) {
  if (rows.isEmpty) return null;
  final sorted = [...rows]..sort((a, b) {
      if ((a['status'] == 'draft') != (b['status'] == 'draft')) {
        return a['status'] == 'draft' ? -1 : 1;
      }
      return '${b['updated_at'] ?? b['created_at'] ?? ''}'
          .compareTo('${a['updated_at'] ?? a['created_at'] ?? ''}');
    });
  return sorted.first;
}

const reportSections = {
  'done_items': '本周完成工作',
  'issues': '遇到的问题',
  'next_plan': '下周计划',
  'help_needed': '需要导师帮助',
};
String reportSectionText(Object? rows) =>
    objectRows(rows).map((r) => '${r['text'] ?? ''}').join('\n');
Map<String, dynamic> reportFormPatch(
        Map<String, dynamic> report, Map<String, String> values) =>
    {
      'expected_version': report['version'],
      for (final key in reportSections.keys)
        key: values[key]?.trim() == reportSectionText(report[key]).trim()
            ? (report[key] ?? [])
            : [
                if ((values[key] ?? '').trim().isNotEmpty)
                  {
                    'id': objectRows(report[key]).firstOrNull?['id'] ??
                        const Uuid().v4(),
                    'text': values[key]!.trim(),
                    'origin': objectRows(report[key]).any((r) =>
                            ['agent', 'human_edited'].contains(r['origin']))
                        ? 'human_edited'
                        : 'human',
                    'source_refs': [
                      for (final row in objectRows(report[key]))
                        ...objectRows(row['source_refs'])
                    ],
                  }
              ],
    };

class PersonalTaskForm extends ConsumerStatefulWidget {
  const PersonalTaskForm({this.initialDraft, super.key});

  final Map<String, dynamic>? initialDraft;

  @override
  ConsumerState<PersonalTaskForm> createState() => _PersonalTaskFormState();
}

class _PersonalTaskFormState extends ConsumerState<PersonalTaskForm> {
  final title = TextEditingController(),
      goal = TextEditingController(),
      criteria = TextEditingController();
  String taskType = 'other';
  String? dueDate;
  bool busy = false, dirty = false;

  String get draftKey =>
      'task-draft-${ref.read(sessionProvider).valueOrNull?.id}';

  @override
  void initState() {
    super.initState();
    final draft = widget.initialDraft;
    if (draft != null && draft.isNotEmpty) {
      title.text = (draft['title'] ?? '').toString();
      goal.text = (draft['description'] ?? '').toString();
      final rawType = (draft['type'] ?? 'other').toString();
      if (['reading', 'experiment', 'writing', 'other'].contains(rawType)) {
        taskType = rawType;
      }
      final rawDue = (draft['due_at'] ?? '').toString();
      if (rawDue.length >= 10) dueDate = rawDue.substring(0, 10);
      final rawCriteria = draft['acceptance_criteria'];
      if (rawCriteria is List) {
        criteria.text = rawCriteria.map((e) => e.toString()).join('\n');
      }
      dirty = true;
    } else {
      Future.microtask(() async {
        try {
          const storage = FlutterSecureStorage();
          final prefix = draftKey;
          final values = await Future.wait(['title', 'goal', 'criteria']
              .map((k) => storage.read(key: '$prefix-$k')));
          if (mounted && !dirty) {
            title.text = values[0] ?? '';
            goal.text = values[1] ?? '';
            criteria.text = values[2] ?? '';
          }
        } catch (_) {}
      });
    }
  }

  @override
  void dispose() {
    title.dispose();
    goal.dispose();
    criteria.dispose();
    super.dispose();
  }

  Future<void> _pickDueDate() async {
    final now = DateTime.now();
    final initial = dueDate != null
        ? (DateTime.tryParse(dueDate!) ?? now.add(const Duration(days: 7)))
        : now.add(const Duration(days: 7));
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 3),
    );
    if (picked != null && mounted) {
      setState(() {
        dueDate =
            '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
        dirty = true;
      });
    }
  }

  Future<void> save(bool submit) async {
    if (submit && title.text.trim().isEmpty) {
      workflowNotice(context, '请填写任务名称');
      return;
    }
    setState(() => busy = true);
    try {
      if (submit) {
        await ref.read(apiClientProvider).write('/tasks', {
          'student_id': ref.read(sessionProvider).valueOrNull!.id,
          'title': title.text.trim(),
          'description': goal.text.trim(),
          'acceptance_criteria': criteria.text
              .split('\n')
              .where((s) => s.trim().isNotEmpty)
              .toList(),
          'type': taskType,
          if (dueDate != null && dueDate!.isNotEmpty)
            'due_at': '${dueDate!}T23:59:59Z',
        });
        try {
          const storage = FlutterSecureStorage();
          for (final k in ['title', 'goal', 'criteria']) {
            await storage.delete(key: '$draftKey-$k');
          }
        } catch (_) {}
        ref.invalidate(tasksProvider);
        ref.invalidate(dashboardProvider);
        if (mounted) {
          workflowNotice(context, '任务已创建并保存至系统');
          safePopOrGo(context, '/work');
        }
      } else {
        try {
          const storage = FlutterSecureStorage();
          await storage.write(key: '$draftKey-title', value: title.text);
          await storage.write(key: '$draftKey-goal', value: goal.text);
          await storage.write(key: '$draftKey-criteria', value: criteria.text);
        } catch (_) {}
        if (mounted) {
          dirty = false;
          workflowNotice(context, '草稿已保存');
        }
      }
    } catch (e) {
      if (mounted) workflowNotice(context, e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(
        leading: buildBackLeading(context, '/work'),
        title: Text(widget.initialDraft != null ? '确认并编辑任务' : '新建个人任务'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ResearchPanel(
            title: '个人任务',
            icon: Icons.task_alt,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  formField('任务名称', title, onChanged: () => dirty = true),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: taskType,
                          decoration: const InputDecoration(labelText: '任务类型'),
                          items: const [
                            DropdownMenuItem(
                                value: 'reading', child: Text('文献阅读')),
                            DropdownMenuItem(
                                value: 'experiment', child: Text('实验验证')),
                            DropdownMenuItem(
                                value: 'writing', child: Text('论文/报告写作')),
                            DropdownMenuItem(value: 'other', child: Text('其他')),
                          ],
                          onChanged: busy
                              ? null
                              : (v) {
                                  if (v != null) {
                                    setState(() {
                                      taskType = v;
                                      dirty = true;
                                    });
                                  }
                                },
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: busy ? null : _pickDueDate,
                          icon: const Icon(Icons.event, size: 18),
                          label: Text(
                            dueDate == null ? '设置截止日期（可选）' : '截止：$dueDate',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  formField('任务目标与内容', goal,
                      lines: 5, onChanged: () => dirty = true),
                  formField('完成要求（每行一条，可选）', criteria,
                      lines: 3, onChanged: () => dirty = true),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                          onPressed: busy ? null : () => save(false),
                          child: const Text('保存草稿')),
                      const SizedBox(width: 12),
                      FilledButton(
                          key: const ValueKey('personal-task-submit-btn'),
                          onPressed: busy ? null : () => save(true),
                          child: const Text('保存并提交')),
                    ],
                  ),
                  if (busy) const LinearProgressIndicator(),
                ])),
      ));
}

void workflowNotice(BuildContext context, String message) =>
    showNotice(context, message);
Widget formField(String label, TextEditingController controller,
        {int lines = 1,
        bool readOnly = false,
        Color? color,
        VoidCallback? onChanged}) =>
    Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          TextField(
              controller: controller,
              readOnly: readOnly,
              minLines: lines,
              maxLines: lines == 1 ? 1 : lines + 3,
              style: TextStyle(color: color),
              onChanged: (_) => onChanged?.call(),
              decoration: const InputDecoration()),
        ]));
