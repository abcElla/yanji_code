import 'screens.dart' show AgentRunScreen;
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import 'data.dart';
import 'models.dart';
import 'design_system.dart';
import 'agent_insights.dart';
import 'agent_result_cards.dart';
import 'skill_cards_widgets.dart';
import 'workflow_forms.dart' show buildBackLeading;

String readableResearchText(dynamic value) => stripTechnicalIds(
      researchCopy(value?.toString() ?? '')
          .replaceAll(RegExp(r'AI\s*导师'), 'AI助教')
          .replaceAllMapped(
            RegExp(r'\b(todo|in_progress|blocked|submitted|completed|cancelled)\b'),
            (m) => const {
              'todo': '待开始',
              'in_progress': '进行中',
              'blocked': '遇到困难',
              'submitted': '待验收',
              'completed': '已完成',
              'cancelled': '已取消',
            }[m[0]]!,
          ),
    );

Map<String, dynamic>? currentResearchPlan(List<Map<String, dynamic>> rows) {
  Map<String, dynamic>? latestAnswer;
  for (final row in rows) {
    final run = row['run'];
    if (!['dismissed', 'closed'].contains(row['state']) &&
        run is Map &&
        run['status'] == 'succeeded' &&
        run['result'] is Map) {
      latestAnswer ??= row;
      if (objectRows((run['result'] as Map)['next_steps']).isNotEmpty) {
        return row;
      }
    }
  }
  return latestAnswer;
}

bool researchPlanUpdating(List<Map<String, dynamic>> rows) => rows.any(
      (r) =>
          r['state'] == 'waiting' ||
          (r['run'] is Map &&
              ['queued', 'running'].contains((r['run'] as Map)['status'])),
    );

String? _followupScope(
    Session? session, UserRole role, String? selectedStudent) {
  if (session == null || !session.collaborationEnabled) return null;
  if (role == UserRole.mentor) {
    return '${session.authorizationKey}|mentor|ALL';
  }
  return collaborationScope(session, role, selectedStudent);
}

final researchFollowupsForScopeProvider = FutureProvider.autoDispose
    .family<List<Map<String, dynamic>>, String>((ref, scope) async {
  final target = scope.split('|').last;
  Timer? timer;
  bool disposed = false;
  ref.onDispose(() {
    disposed = true;
    timer?.cancel();
  });
  try {
    final response = await ref.read(apiClientProvider).get(
          '/research-followups',
          query: target == 'ALL' ? null : {'student_id': target},
        );
    final items = (response['items'] as List)
        .map((r) => Map<String, dynamic>.from(r as Map))
        .toList();
    if (!disposed) {
      final hasRunning = researchPlanUpdating(items);
      timer = Timer(
        Duration(milliseconds: hasRunning ? 1500 : 6000),
        ref.invalidateSelf,
      );
    }
    return items;
  } catch (_) {
    if (!disposed) {
      timer = Timer(const Duration(seconds: 6), ref.invalidateSelf);
    }
    rethrow;
  }
});

final researchFollowupsProvider =
    Provider<AsyncValue<List<Map<String, dynamic>>>>((ref) {
  final scope = _followupScope(
    ref.watch(sessionProvider).valueOrNull,
    ref.watch(roleProvider),
    ref.watch(selectedStudentProvider),
  );
  return scope == null
      ? const AsyncData([])
      : ref.watch(researchFollowupsForScopeProvider(scope));
});

void refreshResearchPlans(WidgetRef ref) {
  final scope = _followupScope(
    ref.read(sessionProvider).valueOrNull,
    ref.read(roleProvider),
    ref.read(selectedStudentProvider),
  );
  if (scope != null) ref.invalidate(researchFollowupsForScopeProvider(scope));
}

class ResearchStudentSelector extends ConsumerWidget {
  const ResearchStudentSelector({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(roleProvider) != UserRole.mentor) {
      return const SizedBox.shrink();
    }
    return ref.watch(studentsProvider).when(
          data: (students) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: DropdownButtonFormField<String>(
              initialValue: students.any(
                (s) => s['id'] == ref.watch(selectedStudentProvider),
              )
                  ? ref.watch(selectedStudentProvider)
                  : null,
              key: ValueKey(ref.watch(selectedStudentProvider)),
              decoration: const InputDecoration(
                labelText: '正在指导的学生',
                prefixIcon: Icon(Icons.school_outlined),
              ),
              items: students
                  .map(
                    (s) => DropdownMenuItem(
                      value: s['id'] as String,
                      child: Text('${s['display_name'] ?? s['name'] ?? '学生'}'),
                    ),
                  )
                  .toList(),
              onChanged: (id) =>
                  ref.read(selectedStudentProvider.notifier).state = id,
            ),
          ),
          loading: () => const LinearProgressIndicator(),
          error: (e, _) => Text('学生列表暂时无法加载：$e'),
        );
  }
}

class ResearchPlanPanel extends ConsumerWidget {
  const ResearchPlanPanel({this.compact = false, super.key});
  final bool compact;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final plans = ref.watch(researchFollowupsProvider);
    final rows = plans.valueOrNull ?? [];
    final plan = currentResearchPlan(rows);
    final updating = researchPlanUpdating(rows);
    final run = plan?['run'] as Map?;
    final result = run?['result'] as Map?;
    final steps = (result?['next_steps'] as List? ?? []).take(compact ? 1 : 3);
    final student = ref.watch(roleProvider) == UserRole.mentor
        ? ref.watch(selectedStudentProvider)
        : ref.watch(sessionProvider).valueOrNull?.id;
    final stages = student == null
        ? const AsyncData<List<Map<String, dynamic>>>([])
        : ref.watch(assistantStagesProvider(student));
    final active = (stages.valueOrNull ?? []).where(
      (s) => s['status'] == 'active',
    );
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: ResearchDesign.radius,
        border: Border.all(color: ResearchDesign.border),
        color: ResearchDesign.accentSoft,
      ),
      child: Material(
          type: MaterialType.transparency,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.route_outlined,
                      color: ResearchDesign.accent),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '当前计划',
                      style:
                          TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (updating)
                    const Text(
                      '更新中',
                      style:
                          TextStyle(color: ResearchDesign.accent, fontSize: 13),
                    ),
                ],
              ),
              if (active.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    '当前阶段 · ${active.first['title']}',
                    style: const TextStyle(
                      color: ResearchDesign.muted,
                      fontSize: 13,
                    ),
                  ),
                ),
              const SizedBox(height: 10),
              if (plans.hasError) ...[
                const Text('推进计划暂时无法加载，请重试。'),
                TextButton(
                  onPressed: () => refreshResearchPlans(ref),
                  child: const Text('重新加载'),
                ),
              ] else if (result != null) ...[
                if (!compact)
                  Text(
                    readableResearchText(result['summary']),
                    maxLines: compact ? 4 : 7,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(height: 1.6),
                  ),
                for (final step in steps)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.arrow_circle_right_outlined,
                          size: 18,
                          color: ResearchDesign.accent,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            readableResearchText((step as Map)['title']),
                            maxLines: compact ? 2 : 4,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (compact && steps.isNotEmpty)
                  for (final criterion in stringRows(
                      (steps.first as Map)['acceptance_criteria']))
                    Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text('完成标准：${readableResearchText(criterion)}')),
                if (compact)
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('完整计划与其他步骤'),
                    children: [
                      Align(
                          alignment: Alignment.centerLeft,
                          child: Text(readableResearchText(result['summary']))),
                      for (final step
                          in objectRows(result['next_steps']).skip(1))
                        ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(readableResearchText(step['title'])),
                            subtitle: Text(
                                stringRows(step['acceptance_criteria'])
                                    .map(readableResearchText)
                                    .join('；'))),
                      if ((result['missing_inputs'] as List? ?? []).isNotEmpty)
                        Text(
                            '还需要：${readableResearchText((result['missing_inputs'] as List).join('、'))}'),
                      for (final change in objectRows(plan?['changes']))
                        Text(readableResearchText(change['reason'])),
                    ],
                  ),
                if (!compact &&
                    (result['missing_inputs'] as List? ?? []).isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      '还需要：${readableResearchText((result['missing_inputs'] as List).take(2).join('、'))}',
                      maxLines: compact ? 2 : 4,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        color: ResearchDesign.muted,
                      ),
                    ),
                  ),
                if (!compact && (plan?['changes'] as List? ?? []).isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      readableResearchText(
                          ((plan!['changes'] as List).last as Map)['reason']),
                      style: const TextStyle(
                        fontSize: 13,
                        color: ResearchDesign.muted,
                      ),
                    ),
                  ),
              ] else
                Text(
                  student == null
                      ? '先选择一位学生，查看他的科研进展。'
                      : updating
                          ? '正在更新计划…'
                          : '暂无计划，可以向 AI助教提问。',
                ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (plan != null)
                    OutlinedButton(
                      onPressed: () =>
                          context.push('/research-followups/${plan['id']}'),
                      child: const Text('查看与落实计划'),
                    ),
                  if (compact)
                    TextButton.icon(
                      onPressed: () => context.go('/ai-mentor'),
                      icon: const Icon(Icons.chat_bubble_outline, size: 17),
                      label: const Text('问 AI助教'),
                    ),
                ],
              ),
            ],
          )),
    );
  }
}

class AiMentorScreen extends ConsumerStatefulWidget {
  const AiMentorScreen({super.key});
  @override
  ConsumerState<AiMentorScreen> createState() => _AiMentorScreenState();
}

class _AiMentorScreenState extends ConsumerState<AiMentorScreen> {
  static const List<(String, String)> _studentPromptTemplates = [
    ('生成周报', '根据我这一周的任务和科研进展帮我生成周报'),
    ('分析任务', '根据我上周的周报和任务，帮我生成一下任务'),
    ('推荐论文', '根据我近期的周报、任务和科研进展，帮我推荐几篇论文'),
  ];
  static const List<(String, String)> _mentorPromptTemplates = [
    ('查看周报', '本周我还有哪些周报没看'),
    ('学生进度', 'xxx同学的当前科研进度怎么样'),
    ('本组进度', '实验室这周的科研情况怎么样'),
    ('考勤', '本月同学的迟到情况怎么样'),
  ];

  final question = TextEditingController();
  final questionFocus = FocusNode();
  final conversationScroll = ScrollController();
  String conversationSignature = '';
  bool followLatest = true;
  bool sending = false;
  String? error, retryKey, retryQuestion;
  int epoch = 0;

  void _applyPromptTemplate(String prompt) {
    final selectPlaceholder = prompt.startsWith('xxx');
    setState(() {
      error = null;
      question.value = TextEditingValue(
        text: prompt,
        selection: selectPlaceholder
            ? const TextSelection(baseOffset: 0, extentOffset: 3)
            : TextSelection.collapsed(offset: prompt.length),
      );
    });
    questionFocus.requestFocus();
  }

  @override
  void dispose() {
    epoch++;
    question.dispose();
    questionFocus.dispose();
    conversationScroll.dispose();
    super.dispose();
  }

  Future<void> ask() async {
    if (sending || question.text.trim().isEmpty) return;
    final session = ref.read(sessionProvider).valueOrNull;
    final role = ref.read(roleProvider);
    final selected = ref.read(selectedStudentProvider);
    String? anchorStudent = role == UserRole.mentor ? selected : session?.id;
    if (role == UserRole.mentor &&
        (anchorStudent == null || anchorStudent.isEmpty)) {
      final students = ref.read(studentsProvider).valueOrNull ??
          (await ref.read(studentsProvider.future));
      if (students != null && students.isNotEmpty) {
        anchorStudent = students.first['id']?.toString();
      }
    }
    final scope = _followupScope(session, role, selected);
    if (scope == null || anchorStudent == null || anchorStudent.isEmpty) {
      setState(() => error = '请先加入实验室或绑定学生后再使用 AI助教');
      return;
    }
    final text = question.text.trim();
    final key = retryQuestion == text
        ? retryKey ?? const Uuid().v4()
        : const Uuid().v4();
    retryQuestion = text;
    retryKey = key;
    final ticket = ++epoch;
    setState(() {
      sending = true;
      error = null;
      followLatest = true;
    });
    try {
      await ref.read(apiClientProvider).request(
            'POST',
            '/research-followups',
            body: {'student_id': anchorStudent, 'question': text},
            key: key,
          );
      if (!mounted ||
          ticket != epoch ||
          scope !=
              _followupScope(
                ref.read(sessionProvider).valueOrNull,
                ref.read(roleProvider),
                ref.read(selectedStudentProvider),
              )) {
        return;
      }
      question.clear();
      retryKey = null;
      retryQuestion = null;
      refreshResearchPlans(ref);
    } catch (e) {
      if (mounted && ticket == epoch) setState(() => error = e.toString());
    } finally {
      if (mounted && ticket == epoch) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(roleProvider, (a, b) {
      if (a != b) {
        epoch++;
        setState(() {
          sending = false;
          error = null;
          question.clear();
          retryKey = null;
          retryQuestion = null;
        });
      }
    });
    ref.listen(selectedStudentProvider, (a, b) {
      if (a != b) {
        epoch++;
        setState(() {
          sending = false;
          error = null;
          question.clear();
          retryKey = null;
          retryQuestion = null;
        });
      }
    });
    ref.listen(sessionProvider, (a, b) {
      if (a?.valueOrNull?.authorizationKey != b.valueOrNull?.authorizationKey &&
          !b.isLoading) {
        epoch++;
        setState(() {
          sending = false;
          error = null;
          question.clear();
          retryKey = null;
          retryQuestion = null;
        });
      }
    });
    final isMentor = ref.watch(roleProvider) == UserRole.mentor;
    final plans = ref.watch(researchFollowupsProvider);
    final rows = plans.valueOrNull ?? [];
    final orderedRows = rows.reversed.toList();
    final signature = orderedRows
        .map((row) => '${row['id']}:${row['run']?['status']}')
        .join('|');
    if (signature != conversationSignature) {
      conversationSignature = signature;
      final shouldFollow = followLatest ||
          !conversationScroll.hasClients ||
          conversationScroll.position.maxScrollExtent -
                  conversationScroll.position.pixels <
              140;
      if (orderedRows.isNotEmpty && shouldFollow) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !conversationScroll.hasClients) return;
          conversationScroll.animateTo(
            conversationScroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
          followLatest = false;
        });
      }
    }
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Row(
            children: [
              const Icon(Icons.smart_toy_outlined,
                  color: ResearchDesign.accent),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'AI助教',
                  style: TextStyle(fontSize: 23, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                onPressed: () => context.push('/agent-runs'),
                tooltip: '运行历史',
                icon: const Icon(Icons.history),
              ),
            ],
          ),
        ),
        Expanded(
          child: SingleChildScrollView(
            controller: conversationScroll,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final row in orderedRows) _ConversationTurn(row),
                if (!isMentor && orderedRows.isEmpty && !plans.isLoading)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Text(
                      '点击下方快捷标签填入提示词（确认后再点击发送），也可以直接输入你的科研问题。',
                      style: const TextStyle(
                        color: ResearchDesign.muted,
                        height: 1.7,
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ),
        Container(
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: ResearchDesign.border)),
          ),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final item in (isMentor
                      ? _mentorPromptTemplates
                      : _studentPromptTemplates))
                    _PromptPillButton(
                      key: ValueKey('ai-prompt-pill-${item.$1}'),
                      label: item.$1,
                      active: question.text == item.$2,
                      enabled: !sending,
                      onTap: () => _applyPromptTemplate(item.$2),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    error!,
                    style: const TextStyle(color: ResearchDesign.red),
                  ),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('ai-mentor-input'),
                      controller: question,
                      focusNode: questionFocus,
                      minLines: 2,
                      maxLines: 4,
                      maxLength: 2000,
                      textInputAction: TextInputAction.send,
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => ask(),
                      decoration: InputDecoration(
                        hintText: '点击上方按钮填入提示词或直接输入问题，确认后发送…',
                        counterText: '',
                        filled: true,
                        fillColor: const Color(0xFFFAFBFD),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(
                            color: ResearchDesign.accent.withValues(alpha: 0.35),
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: const BorderSide(
                            color: ResearchDesign.accent,
                            width: 1.4,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    key: const ValueKey('ai-mentor-send-btn'),
                    onPressed: sending ? null : ask,
                    tooltip: '发送问题',
                    icon: sending
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _PromptPillButton extends StatelessWidget {
  final String label;
  final bool active;
  final bool enabled;
  final VoidCallback onTap;

  const _PromptPillButton({
    super.key,
    required this.label,
    required this.active,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active
          ? ResearchDesign.accent.withValues(alpha: 0.16)
          : ResearchDesign.accentSoft,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: active
                  ? ResearchDesign.accent
                  : ResearchDesign.accent.withValues(alpha: 0.22),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: enabled ? ResearchDesign.accent : ResearchDesign.muted,
            ),
          ),
        ),
      ),
    );
  }
}

class _RunningTurnProgress extends ConsumerStatefulWidget {
  const _RunningTurnProgress({required this.runId});
  final String? runId;

  @override
  ConsumerState<_RunningTurnProgress> createState() =>
      _RunningTurnProgressState();
}

class _RunningTurnProgressState extends ConsumerState<_RunningTurnProgress> {
  Timer? _timer;
  String _hint = '正在思考并整理回答…';

  @override
  void initState() {
    super.initState();
    _pollEvents();
    _timer = Timer.periodic(
        const Duration(milliseconds: 1200), (_) => _pollEvents());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _pollEvents() async {
    final rid = widget.runId;
    if (rid == null || rid.isEmpty || !mounted) return;
    try {
      final events = await ref.read(apiClientProvider).runEvents(rid);
      if (!mounted || events.isEmpty) return;
      final toolEvents = events
          .where((e) =>
              e['step'] == 'tool_call' &&
              (e['message']?.toString().trim() ?? '').isNotEmpty)
          .toList();
      if (toolEvents.isNotEmpty) {
        setState(() => _hint = toolEvents.last['message'].toString());
        return;
      }
      final streamed = events
          .where((e) => e['step'] == 'text_delta')
          .map((e) => e['message']?.toString() ?? '')
          .join();
      if (streamed.isNotEmpty) {
        setState(() => _hint = streamed);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const LinearProgressIndicator(),
        const SizedBox(height: 10),
        Text(
          _hint,
          style: const TextStyle(
              fontSize: 13.5, color: ResearchDesign.muted, height: 1.5),
        ),
      ],
    );
  }
}

class _ConversationTurn extends ConsumerWidget {
  const _ConversationTurn(this.row);
  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isMentor = ref.watch(roleProvider) == UserRole.mentor;
    final run = row['run'] as Map?;
    final changes = row['changes'] as List? ?? [];
    final question = changes
        .whereType<Map>()
        .where((c) => c['question'] != null)
        .firstOrNull?['question'];
    final result = run?['result'] as Map?;
    final normalizedResult = result == null
        ? null
        : <String, dynamic>{
            for (final entry in result.entries)
              if (entry.key is String) entry.key as String: entry.value,
          };

    final skillCards = normalizedResult == null
        ? const <Map<String, dynamic>>[]
        : objectRows(normalizedResult['skill_cards']);
    final nextSteps = normalizedResult == null
        ? const <Map<String, dynamic>>[]
        : objectRows(normalizedResult['next_steps']);
    final cleanSummary = normalizedResult == null
        ? ''
        : readableResearchText(normalizedResult['summary']).trim();

    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (question != null)
            Align(
              alignment: Alignment.centerRight,
              child: Container(
                margin: const EdgeInsets.only(left: 48, bottom: 10),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  color: const Color(0xFFECE6FF),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text('$question', style: const TextStyle(height: 1.5)),
              ),
            ),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.smart_toy_outlined,
                        color: ResearchDesign.accent,
                        size: 20,
                      ),
                      SizedBox(width: 8),
                      Text(
                        '研迹 AI助教',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (normalizedResult != null) ...[
                    if (skillCards.isNotEmpty)
                      AgentSkillCardsSection(cards: skillCards),
                    if (cleanSummary.isNotEmpty)
                      SelectableText(
                        cleanSummary,
                        style: const TextStyle(fontSize: 14.5, height: 1.65),
                      ),
                    if (!isMentor && skillCards.isEmpty && nextSteps.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      MiniTaskDagCard(steps: nextSteps),
                    ],
                  ] else if (run?['status'] == 'failed' ||
                      run?['status'] == 'cancelled' ||
                      _isStaleRun(row, run)) ...[
                    Text(
                      run?['status'] == 'cancelled'
                          ? '本次问答已取消，点击下方按钮可重新生成。'
                          : _isStaleRun(row, run) && run?['status'] != 'failed'
                              ? '本次回答响应超时，点击下方按钮即可重新提问生成。'
                              : failedAdviceMessage(run?['error']),
                      style: const TextStyle(color: ResearchDesign.red),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          try {
                            await ref.read(apiClientProvider).write(
                                '/research-followups/${row['id']}/retry',
                                {'expected_version': row['version']});
                            refreshResearchPlans(ref);
                          } catch (_) {}
                        },
                        icon: const Icon(Icons.refresh, size: 16),
                        label: const Text('重新生成回答'),
                      ),
                    ),
                  ] else
                    _RunningTurnProgress(runId: run?['id']?.toString()),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

bool _isStaleRun(Map<String, dynamic> row, Map? run) {
  final status = run?['status']?.toString();
  if (status == 'succeeded' || status == 'failed' || status == 'cancelled') {
    return false;
  }
  final ts = (run?['updated_at'] ??
          run?['created_at'] ??
          row['updated_at'] ??
          row['created_at'])
      ?.toString();
  if (ts == null || ts.isEmpty) return false;
  final parsed = DateTime.tryParse(ts);
  if (parsed == null) return false;
  return DateTime.now().toUtc().difference(parsed.toUtc()).inSeconds > 120;
}

String failedAdviceMessage(dynamic error) {
  final code = error is Map ? error['code'] : null;
  return switch (code) {
    'MODEL_AUTH_FAILED' || 'MODEL_ACCESS_DENIED' => '模型服务配置或权限异常，请联系维护人员检查后重试。',
    'MODEL_READ_TIMEOUT' || 'RUN_BUDGET_EXCEEDED' => '模型响应超时，暂未收到回答，请重试。',
    'MODEL_OUTPUT_INVALID' ||
    'MODEL_RESPONSE_INVALID' ||
    'MODEL_OUTPUT_TRUNCATED' =>
      '回答未能完整整理，请打开详情重新生成。',
    'MODEL_CONNECTION_FAILED' ||
    'MODEL_CONNECT_TIMEOUT' ||
    'MODEL_UNAVAILABLE' =>
      '暂时无法连接模型服务，请检查服务连接后重试。',
    _ => '本次未收到模型回答，请打开详情重试。',
  };
}

String? researchSkillRoute(
    Map<String, dynamic> skill, List<Map<String, dynamic>> nextSteps) {
  final route = skill['route'];
  if (route != '/work' && route != '/experiments') {
    return route is String ? route : null;
  }
  final subject = skill['subject'] is Map ? skill['subject'] as Map : const {};
  String text(dynamic value) => value is String ? value.trim() : '';
  final explicitId = text(subject['task_id']).isNotEmpty
      ? text(subject['task_id'])
      : text(skill['task_id']);
  if (explicitId.isNotEmpty) {
    return Uri(path: '/experiments', queryParameters: {'task_id': explicitId})
        .toString();
  }
  final stepId = text(subject['step_id']).isNotEmpty
      ? text(subject['step_id'])
      : text(skill['step_id']);
  final title = text(subject['task_title']);
  final matching = nextSteps.where((step) => stepId.isNotEmpty
      ? step['step_id'] == stepId
      : title.isNotEmpty
          ? step['title'] == title
          : true);
  final ids = matching
      .map((step) => text(step['existing_task_id']).isNotEmpty
          ? text(step['existing_task_id'])
          : text(step['task_id']))
      .where((id) => id.isNotEmpty)
      .toSet();
  if (ids.length == 1 &&
      (stepId.isNotEmpty || title.isNotEmpty || nextSteps.length == 1)) {
    return Uri(path: '/experiments', queryParameters: {'task_id': ids.single})
        .toString();
  }
  final search = [title, text(subject['task_title'])]
          .where((s) => s.isNotEmpty)
          .firstOrNull ??
      '';
  return Uri(path: '/experiments', queryParameters: {'search': search})
      .toString();
}

class ResearchSkillActions extends ConsumerStatefulWidget {
  const ResearchSkillActions(
      {required this.skills, this.nextSteps = const [], super.key});
  final List<dynamic> skills;
  final List<Map<String, dynamic>> nextSteps;
  @override
  ConsumerState<ResearchSkillActions> createState() =>
      _ResearchSkillActionsState();
}

class _ResearchSkillActionsState extends ConsumerState<ResearchSkillActions> {
  bool busy = false;
  String? error;
  final keys = <String, String>{};
  Future<void> use(Map<String, dynamic> skill) async {
    if (busy) return;
    final session = ref.read(sessionProvider).valueOrNull;
    final role = ref.read(roleProvider);
    final selected = ref.read(selectedStudentProvider);
    final scope = collaborationScope(session, role, selected);
    final student = role == UserRole.mentor ? selected : session?.id;
    if (scope == null || student == null) return;
    final subjectContext = skill['subject'];
    if (subjectContext is Map &&
        subjectContext['student_id'] != null &&
        subjectContext['student_id'] != student) {
      setState(() => error = '这项建议与当前学生不一致，请重新分析');
      return;
    }
    final route = researchSkillRoute(skill, widget.nextSteps);
    if (route != null) {
      final path = Uri.parse(route).path;
      if (path == '/experiments') {
        context.push(route);
      } else if (path == '/library') {
        context.go(route);
      }
      return;
    }
    final subject = Map<String, dynamic>.from(skill['subject'] as Map? ?? {});
    if (subject['student_id'] != student ||
        ![
          'risk_brief',
          'weekly_report',
          'stage_plan',
          'paper_guide',
        ].contains(skill['kind'])) {
      setState(() => error = '这项建议与当前学生不一致，请重新分析');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    final id = skill['id'].toString();
    final key = keys.putIfAbsent(id, () => const Uuid().v4());
    try {
      final response = await ref.read(apiClientProvider).request(
            'POST',
            '/agent-runs',
            body: {
              'kind': skill['kind'],
              'subject': subject,
              'input': skill['input'] ?? {},
            },
            key: key,
          );
      if (!mounted ||
          scope !=
              collaborationScope(
                ref.read(sessionProvider).valueOrNull,
                ref.read(roleProvider),
                ref.read(selectedStudentProvider),
              )) {
        return;
      }
      keys.remove(id);
      await showDialog(
          context: context,
          builder: (c) => Dialog(
              child: SizedBox(
                  width: 900,
                  height: 720,
                  child: Column(children: [
                    Align(
                        alignment: Alignment.centerRight,
                        child: IconButton(
                            tooltip: '关闭',
                            onPressed: () => Navigator.pop(c),
                            icon: const Icon(Icons.close))),
                    Expanded(
                        child: AgentRunScreen(
                            runId: response['run_id'].toString()))
                  ]))));
      if (mounted) refreshResearchPlans(ref);
    } catch (e) {
      if (mounted &&
          scope ==
              collaborationScope(
                ref.read(sessionProvider).valueOrNull,
                ref.read(roleProvider),
                ref.read(selectedStudentProvider),
              )) {
        setState(() => error = e.toString());
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final raw in widget.skills)
            if (raw is Map)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if ('${raw['reason'] ?? ''}'.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(
                          readableResearchText(raw['reason']),
                          style: const TextStyle(
                            color: ResearchDesign.muted,
                            height: 1.5,
                          ),
                        ),
                      ),
                    FilledButton.tonalIcon(
                      onPressed: busy
                          ? null
                          : () => use(Map<String, dynamic>.from(raw)),
                      icon: const Icon(Icons.auto_awesome, size: 18),
                      label: Text(
                        '${raw['label']}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
          if (busy)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('正在打开专项分析…'),
            ),
          if (error != null)
            Text(error!, style: const TextStyle(color: ResearchDesign.red)),
        ],
      );
}

class ResearchFollowupDetailScreen extends ConsumerStatefulWidget {
  const ResearchFollowupDetailScreen({required this.id, super.key});
  final String id;
  @override
  ConsumerState<ResearchFollowupDetailScreen> createState() =>
      _ResearchFollowupDetailScreenState();
}

class _ResearchFollowupDetailScreenState
    extends ConsumerState<ResearchFollowupDetailScreen> {
  Map<String, dynamic>? plan;
  List<Map<String, dynamic>> edits = [];
  String feedbackNote = '';
  final Set<int> selected = {};
  final Map<int, ResearchTask> linked = {};
  String? error;
  bool busy = false, edited = false, loading = false;
  Timer? timer;
  String? scope;
  final Map<String, String> writeKeys = {};
  int readGeneration = 0;
  @override
  void initState() {
    super.initState();
    Future.microtask(load);
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  String? currentScope() => collaborationScope(
        ref.read(sessionProvider).valueOrNull,
        ref.read(roleProvider),
        ref.read(selectedStudentProvider),
      );
  Future<void> load() async {
    if (loading || busy) return;
    timer?.cancel();
    final expected = currentScope();
    if (expected == null) return;
    scope ??= expected;
    if (scope != expected) {
      if (mounted) {
        setState(() {
          plan = null;
          edits = [];
          selected.clear();
          linked.clear();
          error = '账号或学生已切换，请返回后重新打开计划';
        });
      }
      return;
    }
    loading = true;
    final generation = readGeneration;
    try {
      final response = await ref
          .read(apiClientProvider)
          .get('/research-followups/${widget.id}');
      if (!mounted ||
          expected != currentScope() ||
          busy ||
          generation != readGeneration) {
        return;
      }
      setState(() {
        plan = response;
        error = null;
        if (!edited) {
          edits = ((response['run']?['result']?['next_steps'] as List?) ?? [])
              .map((s) => Map<String, dynamic>.from(s as Map))
              .toList();
          selected
            ..clear()
            ..addAll(List.generate(edits.length, (i) => i));
        }
      });
    } catch (e) {
      if (mounted &&
          expected == currentScope() &&
          generation == readGeneration) {
        setState(() {
          error = e.toString();
          if (isAccessFailure(e)) {
            plan = null;
            edits = [];
            selected.clear();
            linked.clear();
            edited = false;
          }
        });
      }
    } finally {
      loading = false;
      if (mounted && expected == currentScope() && !busy) {
        timer?.cancel();
        timer = Timer(const Duration(seconds: 8), load);
      }
    }
  }

  Future<void> write(String action) async {
    if (busy || plan == null || scope != currentScope()) return;
    final expected = scope;
    readGeneration++;
    timer?.cancel();
    final body = {
      'expected_version': plan!['version'],
      if (['apply', 'dismiss'].contains(action) &&
          feedbackNote.trim().isNotEmpty)
        'feedback_note': feedbackNote.trim(),
      if (action == 'apply')
        'items': [
          for (int i = 0; i < edits.length; i++)
            if (selected.contains(i))
              if (linked[i] case final task?)
                {
                  'existing_task_id': task.id,
                  'expected_version': task.version,
                  if (edits[i]['step_id'] != null)
                    'step_id': edits[i]['step_id'],
                }
              else
                edits[i],
        ],
    };
    final signature = '$action:$body';
    final key = writeKeys.putIfAbsent(signature, () => const Uuid().v4());
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final saved = await ref.read(apiClientProvider).request(
            'POST',
            '/research-followups/${widget.id}/$action',
            body: body,
            key: key,
          );
      if (!mounted || expected != currentScope()) return;
      refreshResearchPlans(ref);
      ref.invalidate(tasksProvider);
      if (action == 'retry') {
        context.pushReplacement('/research-followups/${saved['id']}');
        return;
      }
      setState(() => plan = saved);
    } catch (e) {
      if (mounted && expected == currentScope()) {
        setState(() => error = e.toString());
      }
    } finally {
      if (mounted && expected == currentScope()) {
        setState(() => busy = false);
        timer?.cancel();
        timer = Timer(const Duration(seconds: 8), load);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(sessionProvider);
    ref.watch(roleProvider);
    ref.watch(selectedStudentProvider);
    if (scope != null && scope != currentScope()) {
      return Scaffold(
        appBar: AppBar(
          leading: buildBackLeading(context, '/ai-mentor'),
          title: const Text('科研推进计划'),
        ),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text('账号或学生已切换，请返回后重新打开计划'),
          ),
        ),
      );
    }
    final availableTasks = ref.watch(tasksProvider);
    final run = plan?['run'] as Map?;
    final result = run?['result'] as Map?;
    final canApply =
        plan?['state'] == 'active' && run?['status'] == 'succeeded';
    return Scaffold(
      appBar: AppBar(
        leading: buildBackLeading(context, '/ai-mentor'),
        title: const Text('科研推进计划'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (error != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Text(
                      error!,
                      style: const TextStyle(color: ResearchDesign.red),
                    ),
                    TextButton(onPressed: load, child: const Text('重新加载')),
                  ],
                ),
              ),
            ),
          if (plan == null && error == null)
            const Center(child: CircularProgressIndicator()),
          if (result != null)
            AgentResultCards(Map<String, dynamic>.from(result)),
          if (result?['suggested_skills'] is List)
            ResearchSkillActions(
              key: ValueKey('detail-skills-${widget.id}'),
              skills: result!['suggested_skills'] as List,
              nextSteps: objectRows(result['next_steps']),
            ),
          if (run?['status'] == 'failed')
            FilledButton.icon(
              onPressed: busy ? null : () => write('retry'),
              icon: const Icon(Icons.refresh),
              label: const Text('重新分析当前进展'),
            ),
          if (plan != null &&
              (plan!['state'] == 'waiting' ||
                  ['queued', 'running'].contains(run?['status'])))
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('AI 正在根据当前材料整理计划，请稍后查看。'),
            ),
          if (plan?['state'] == 'applied') ...[
            const Text(
              '已经加入任务',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            for (final task in plan!['tasks'] as List? ?? [])
              Card(
                child: ListTile(
                  leading: const Icon(
                    Icons.checklist,
                    color: ResearchDesign.teal,
                  ),
                  title: Text('${task['title']}'),
                  subtitle: Text(
                    task['status'] == 'completed' ? '已完成' : '待继续推进',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () {
                    ref.read(selectedTaskProvider.notifier).state =
                        ResearchTask.fromJson(Map<String, dynamic>.from(task));
                    context.push('/task');
                  },
                ),
              ),
          ],
          if (canApply) ...[
            const SizedBox(height: 16),
            const Text(
              '把建议变成具体任务',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            const Text(
              '逐项选择；已有相近任务时可以关联，避免重复新建。关联不会修改原任务或替代导师验收。',
              style: TextStyle(color: ResearchDesign.muted),
            ),
            for (int i = 0; i < edits.length; i++)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text('采用第 ${i + 1} 项'),
                        value: selected.contains(i),
                        onChanged: busy
                            ? null
                            : (value) => setState(() {
                                  edited = true;
                                  if (value == true) {
                                    selected.add(i);
                                  } else {
                                    selected.remove(i);
                                  }
                                }),
                      ),
                      availableTasks.when(
                        data: (rows) => DropdownButtonFormField<String>(
                          key: ValueKey('link-$i-${linked[i]?.id}'),
                          initialValue: linked[i]?.id ?? '',
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: '新建或关联已有任务',
                          ),
                          items: [
                            const DropdownMenuItem(
                              value: '',
                              child: Text('新建任务'),
                            ),
                            for (final task in rows.where(
                              (t) => t.status != TaskStatus.completed,
                            ))
                              DropdownMenuItem(
                                value: task.id,
                                child: Text(
                                  task.title,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            if (linked[i] != null &&
                                !rows.any(
                                  (t) =>
                                      t.id == linked[i]!.id &&
                                      t.status != TaskStatus.completed,
                                ))
                              DropdownMenuItem(
                                value: linked[i]!.id,
                                child: const Text('原任务已变化，请重新选择'),
                              ),
                          ],
                          onChanged: busy || !selected.contains(i)
                              ? null
                              : (id) => setState(() {
                                    edited = true;
                                    if (id == null || id.isEmpty) {
                                      linked.remove(i);
                                    } else {
                                      linked[i] = rows.firstWhere(
                                        (t) => t.id == id,
                                      );
                                    }
                                  }),
                        ),
                        loading: () => const LinearProgressIndicator(),
                        error: (e, _) => const Text('已有任务暂时无法加载，可以稍后重试'),
                      ),
                      if (linked[i] == null) ...[
                        if (edits[i]['task_mode'] == 'existing')
                          const Padding(
                            padding: EdgeInsets.only(bottom: 8),
                            child: Text('此项将关联已有任务，不重复创建。任务内容可在任务详情修改。'),
                          ),
                        TextFormField(
                          key: ValueKey('title-$i-${widget.id}'),
                          enabled: !busy &&
                              selected.contains(i) &&
                              edits[i]['task_mode'] != 'existing',
                          initialValue: edits[i]['title']?.toString(),
                          maxLength: 200,
                          decoration: InputDecoration(
                            labelText: '第 ${i + 1} 项 · 要做什么',
                          ),
                          onChanged: (v) => setState(() {
                            edited = true;
                            edits[i]['title'] = v;
                          }),
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          initialValue: edits[i]['description']?.toString(),
                          enabled: !busy &&
                              selected.contains(i) &&
                              edits[i]['task_mode'] != 'existing',
                          minLines: 2,
                          maxLines: 5,
                          maxLength: 5000,
                          decoration: const InputDecoration(labelText: '怎么做'),
                          onChanged: (v) {
                            edited = true;
                            edits[i]['description'] = v;
                          },
                        ),
                        const SizedBox(height: 10),
                        TextFormField(
                          enabled: !busy &&
                              selected.contains(i) &&
                              edits[i]['task_mode'] != 'existing',
                          initialValue:
                              (edits[i]['acceptance_criteria'] as List? ?? [])
                                  .join('\n'),
                          minLines: 1,
                          maxLines: 4,
                          decoration: const InputDecoration(
                            labelText: '完成后核对什么',
                            hintText: '每行写一项',
                          ),
                          onChanged: (v) {
                            edited = true;
                            edits[i]['acceptance_criteria'] = v
                                .split('\n')
                                .map((s) => s.trim())
                                .where((s) => s.isNotEmpty)
                                .toList();
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            TextFormField(
              enabled: !busy,
              maxLength: 2000,
              minLines: 1,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: '修改或暂不采用的原因（选填）',
                hintText: '例如：缺少基线步骤，或任务安排超出了本周时间',
              ),
              onChanged: (value) {
                edited = true;
                feedbackNote = value;
              },
            ),
            FilledButton.icon(
              onPressed: busy ||
                      selected.isEmpty ||
                      selected.any(
                        (i) =>
                            linked[i] == null &&
                            (edits[i]['title']?.toString().trim() ?? '')
                                .isEmpty,
                      )
                  ? null
                  : () => write('apply'),
              icon: const Icon(Icons.add_task),
              label: const Text('确认并加入任务'),
            ),
            TextButton(
              onPressed: busy ? null : () => write('dismiss'),
              child: const Text('暂不采用这份计划'),
            ),
          ],
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => context.go('/library'),
                icon: const Icon(Icons.library_books_outlined),
                label: const Text('补充资料'),
              ),
              OutlinedButton.icon(
                onPressed: () => context.go('/work'),
                icon: const Icon(Icons.edit_note),
                label: const Text('记录与任务'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
