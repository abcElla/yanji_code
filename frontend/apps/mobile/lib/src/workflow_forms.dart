import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';
import 'data.dart';
import 'design_system.dart';
import 'models.dart';
import 'ai_action.dart';
import 'agent_result_cards.dart'
    show objectRows, SourceReferences, AgentInlineAnswer;

class WeeklyReportForm extends ConsumerStatefulWidget {
  const WeeklyReportForm({required this.report, super.key});
  final Map<String, dynamic> report;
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
  Map<String, dynamic> get report => widget.report;
  @override
  void initState() {
    super.initState();
    fill();
  }

  void fill() {
    for (final k in fields.keys) {
      fields[k]!.text = reportSectionText(report[k]);
    }
  }

  @override
  void didUpdateWidget(covariant WeeklyReportForm old) {
    super.didUpdateWidget(old);
    if (!dirty && old.report['version'] != report['version']) fill();
  }

  @override
  void dispose() {
    for (final c in [...fields.values, reply]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save({bool submit = false, bool review = false}) async {
    setState(() => busy = true);
    try {
      final api = ref.read(apiClientProvider);
      var version = report['version'];
      if (review) {
        await api.write('/weekly-reports/${report['id']}/reviews', {
          'expected_version': version,
          'report_revision': report['revision'],
          'decision': decision,
          'body': reply.text.trim(),
        });
      } else {
        final saved = await api.write(
            '/weekly-reports/${report['id']}',
            reportFormPatch(
                report, {for (final e in fields.entries) e.key: e.value.text}),
            method: 'PATCH');
        version = saved['version'] ??
            (await api.get('/weekly-reports/${report['id']}'))['version'];
        if (submit) {
          await api.write('/weekly-reports/${report['id']}/submit',
              {'expected_version': version});
        }
      }
      dirty = false;
      ref.invalidate(reportProvider('${report['id']}'));
      ref.invalidate(reportsProvider);
      ref.invalidate(dashboardProvider);
      if (mounted) {
        workflowNotice(
            context,
            review
                ? '反馈已保存'
                : submit
                    ? '周报已提交'
                    : '草稿已保存');
      }
    } catch (e) {
      if (mounted) workflowNotice(context, e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> deleteDraft() async {
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(title: const Text('删除这份周报草稿？'), actions: [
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
      ref.invalidate(reportsProvider);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) workflowNotice(context, e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    final editable =
        !mentor && ['draft', 'changes_requested'].contains(report['status']);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ResearchPanel(
          title: '${report['week_start']} 周报',
          icon: Icons.description_outlined,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final e in reportSections.entries) ...[
              formField(e.value, fields[e.key]!,
                  lines: 3, readOnly: !editable, onChanged: () => dirty = true),
              for (final item in objectRows(report[e.key]))
                SourceReferences(item['source_refs']),
            ],
            for (final review in objectRows(report['reviews']))
              Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text('导师意见：${review['body'] ?? ''}')),
            if (editable) ...[
              Row(children: [
                Expanded(
                    child: OutlinedButton(
                        onPressed: busy ? null : () => save(),
                        child: const Text('保存草稿'))),
                const SizedBox(width: 12),
                Expanded(
                    child: FilledButton(
                        onPressed: busy ? null : () => save(submit: true),
                        child: const Text('提交周报')))
              ]),
              if (report['status'] == 'draft')
                Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                        onPressed: busy ? null : deleteDraft,
                        icon: const Icon(Icons.delete_outline),
                        label: const Text('删除草稿'))),
            ],
            if (mentor && report['status'] == 'submitted') ...[
              formField('导师意见', reply, lines: 3),
              SegmentedButton<String>(segments: const [
                ButtonSegment(value: 'reviewed', label: Text('已阅')),
                ButtonSegment(value: 'changes_requested', label: Text('需要修改'))
              ], selected: {
                decision
              }, onSelectionChanged: (s) => setState(() => decision = s.first)),
              const SizedBox(height: 12),
              FilledButton(
                  onPressed: busy ? null : () => save(review: true),
                  child: const Text('保存')),
            ],
            if (busy) const LinearProgressIndicator(),
          ])),
      if (!mentor)
        AiActionPanel(
            title: 'AI 周报草稿',
            kind: 'weekly_report',
            reportId: '${report['id']}',
            description: '',
            action: '生成本周草稿'),
    ]);
  }
}

class TaskContentForm extends ConsumerStatefulWidget {
  const TaskContentForm(
      {required this.task,
      required this.difficulty,
      required this.recordEditor,
      super.key});
  final ResearchTask task;
  final String difficulty;
  final Widget recordEditor;
  @override
  ConsumerState<TaskContentForm> createState() => _TaskContentFormState();
}

class _TaskContentFormState extends ConsumerState<TaskContentForm> {
  final title = TextEditingController(),
      goal = TextEditingController(),
      criteria = TextEditingController(),
      feedback = TextEditingController();
  List<String> pending = [];
  Map<String, dynamic>? studentAdvice;
  bool busy = false, dirty = false;
  @override
  void initState() {
    super.initState();
    fill();
    Future.microtask(load);
  }

  void fill() {
    title.text = widget.task.title;
    goal.text = widget.task.description;
    criteria.text = widget.task.criteria.join('\n');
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
      final studentId = raw['student_id'];
      if (studentId is String && valid()) {
        try {
          final page =
              await ref.read(apiClientProvider).get('/agent-runs', query: {
            'student_id': studentId,
            'kind': 'research_qa',
            'limit': 100,
          });
          final matches = objectRows(page['runs'])
              .where((r) =>
                  r['status'] == 'succeeded' &&
                  r['subject'] is Map &&
                  r['subject']['task_id'] == taskId)
              .toList()
            ..sort(
                (a, b) => '${b['created_at']}'.compareTo('${a['created_at']}'));
          if (matches.isNotEmpty) {
            final detail = await ref
                .read(apiClientProvider)
                .get('/agent-runs/${matches.first['id']}');
            if (valid() && detail['result'] is Map) {
              setState(() =>
                  studentAdvice = Map<String, dynamic>.from(detail['result']));
            }
          }
        } on ApiFailure {
          /* Advice is optional; task fields remain available. */
        }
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
    for (final c in [title, goal, criteria, feedback]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save(bool acknowledge) async {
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
              'mentor_feedback': feedback.text.trim()
            },
          },
          method: acknowledge ? 'POST' : 'PATCH');
      dirty = false;
      ref.invalidate(taskProvider(widget.task.id));
      ref.invalidate(tasksProvider);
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

  @override
  Widget build(BuildContext context) {
    ref.listen(selectedStudentProvider, (previous, next) {
      if (previous != next) {
        setState(() {
          studentAdvice = null;
          pending = [];
          feedback.clear();
        });
      }
    });
    ref.listen(sessionProvider, (previous, next) {
      if (previous?.valueOrNull?.authorizationKey !=
          next.valueOrNull?.authorizationKey) {
        setState(() {
          studentAdvice = null;
          pending = [];
          feedback.clear();
        });
      }
    });
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    Color? changed(String key) =>
        !mentor && pending.contains(key) ? Colors.red.shade700 : null;
    return ResearchPanel(
        title: '任务',
        icon: Icons.task_alt,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${const {
                TaskStatus.todo: '待开始',
                TaskStatus.inProgress: '进行中',
                TaskStatus.blocked: '遇到困难',
                TaskStatus.submitted: '待验收',
                TaskStatus.completed: '已完成'
              }[widget.task.status] ?? ''} · ${widget.task.dueLabel}'),
          const SizedBox(height: 16),
          formField('任务名称', title,
              readOnly: !mentor,
              color: changed('title'),
              onChanged: () => dirty = true),
          formField('任务目标与内容', goal,
              lines: 3,
              readOnly: !mentor,
              color: changed('description'),
              onChanged: () => dirty = true),
          formField('完成要求', criteria,
              lines: 2,
              readOnly: !mentor,
              color: changed('acceptance_criteria'),
              onChanged: () => dirty = true),
          if (!mentor && pending.isNotEmpty)
            Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                    onPressed: busy ? null : () => save(true),
                    icon: const Icon(Icons.check_box_outline_blank),
                    label: const Text('确认修改'))),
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
          if (studentAdvice != null) ...[
            const Text('AI建议', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            AgentInlineAnswer(studentAdvice!),
            const SizedBox(height: 16),
          ],
          if (mentor)
            formField('导师建议', feedback, lines: 3, onChanged: () => dirty = true)
          else if (feedback.text.isNotEmpty) ...[
            const Text('导师建议', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Text(feedback.text)
          ],
          if (mentor)
            FilledButton(
                onPressed: busy ? null : () => save(false),
                child: const Text('保存')),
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
  const PersonalTaskForm({super.key});
  @override
  ConsumerState<PersonalTaskForm> createState() => _PersonalTaskFormState();
}

class _PersonalTaskFormState extends ConsumerState<PersonalTaskForm> {
  final title = TextEditingController(),
      goal = TextEditingController(),
      criteria = TextEditingController();
  bool busy = false, dirty = false;
  String get draftKey =>
      'task-draft-${ref.read(sessionProvider).valueOrNull?.id}';
  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      const storage = FlutterSecureStorage();
      final prefix = draftKey;
      final values = await Future.wait(['title', 'goal', 'criteria']
          .map((k) => storage.read(key: '$prefix-$k')));
      if (mounted && !dirty) {
        title.text = values[0] ?? '';
        goal.text = values[1] ?? '';
        criteria.text = values[2] ?? '';
      }
    });
  }

  @override
  void dispose() {
    title.dispose();
    goal.dispose();
    criteria.dispose();
    super.dispose();
  }

  Future<void> save(bool submit) async {
    if (submit && title.text.trim().isEmpty) {
      workflowNotice(context, '请填写任务名称');
      return;
    }
    setState(() => busy = true);
    try {
      const storage = FlutterSecureStorage();
      if (submit) {
        await ref.read(apiClientProvider).write('/tasks', {
          'student_id': ref.read(sessionProvider).valueOrNull!.id,
          'title': title.text.trim(),
          'description': goal.text.trim(),
          'acceptance_criteria': criteria.text
              .split('\n')
              .where((s) => s.trim().isNotEmpty)
              .toList(),
          'type': 'other',
        });
        for (final k in ['title', 'goal', 'criteria']) {
          await storage.delete(key: '$draftKey-$k');
        }
        ref.invalidate(tasksProvider);
        ref.invalidate(dashboardProvider);
        if (mounted) Navigator.pop(context);
      } else {
        await storage.write(key: '$draftKey-title', value: title.text);
        await storage.write(key: '$draftKey-goal', value: goal.text);
        await storage.write(key: '$draftKey-criteria', value: criteria.text);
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
      appBar: AppBar(title: const Text('新建个人任务')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: ResearchPanel(
            title: '个人任务',
            icon: Icons.task_alt,
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  formField('任务名称', title, onChanged: () => dirty = true),
                  formField('任务目标与内容', goal,
                      lines: 5, onChanged: () => dirty = true),
                  formField('完成要求', criteria,
                      lines: 3, onChanged: () => dirty = true),
                  Row(children: [
                    Expanded(
                        child: OutlinedButton(
                            onPressed: busy ? null : () => save(false),
                            child: const Text('保存草稿'))),
                    const SizedBox(width: 12),
                    Expanded(
                        child: FilledButton(
                            onPressed: busy ? null : () => save(true),
                            child: const Text('提交')))
                  ]),
                  if (busy) const LinearProgressIndicator(),
                ])),
      ));
}

void workflowNotice(BuildContext context, String message) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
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
