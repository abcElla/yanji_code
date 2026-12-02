import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'ai_action.dart';
import 'data.dart';
import 'design_system.dart';
import 'lab_management_widgets.dart';
import 'models.dart';
import 'workflow_forms.dart';
import 'notice.dart';

final progressCardsProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  final session = ref.watch(sessionProvider).valueOrNull;
  final role = ref.watch(roleProvider);
  final selectedStudent = ref.watch(selectedStudentProvider);
  if (session?.collaborationEnabled != true) return const {};
  if (role == UserRole.mentor) {
    if (selectedStudent == null || selectedStudent.isEmpty) {
      return const {'items': [], 'locked_by_suggestion': false};
    }
    return ref.read(apiClientProvider).get(
      '/governance/progress-cards',
      query: {'student_id': selectedStudent},
    );
  }
  return ref.read(apiClientProvider).get('/governance/progress-cards');
});

/// 「工作」第 3 栏：新版科研进度阶段卡片流（学生端自定计划+自动流转+采纳锁；导师端查看+提建议）
class ResearchProgressTabView extends ConsumerStatefulWidget {
  const ResearchProgressTabView({super.key});

  @override
  ConsumerState<ResearchProgressTabView> createState() =>
      _ResearchProgressTabViewState();
}

class _ResearchProgressTabViewState
    extends ConsumerState<ResearchProgressTabView> {
  bool _submitting = false;

  void _showLockedTip() {
    showNotice(context, '请先点击下方阶段卡片中的「采纳」确认导师建议后，再编辑或新增其他卡片');
  }

  Future<void> _openStudentCardDialog({Map<String, dynamic>? existing}) async {
    final titleCtrl =
        TextEditingController(text: existing?['title']?.toString() ?? '');
    final descCtrl =
        TextEditingController(text: existing?['description']?.toString() ?? '');
    String status = existing?['status']?.toString() ?? '';
    String? err;

    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(existing == null ? '添加新科研阶段' : '编辑科研阶段'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: titleCtrl,
                    decoration: InputDecoration(
                      labelText: '阶段标题',
                      hintText: '例如：A阶段 · 文献调研与方案设计',
                      errorText: err,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: descCtrl,
                    minLines: 3,
                    maxLines: 5,
                    decoration: const InputDecoration(
                      labelText: '计划内容（简略说明怎么干）',
                      hintText: '简要写出本阶段计划完成的核心事项与方法',
                    ),
                  ),
                  if (existing != null) ...[
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: ['not_started', 'in_progress', 'completed']
                              .contains(status)
                          ? status
                          : 'not_started',
                      decoration: const InputDecoration(labelText: '阶段状态'),
                      items: const [
                        DropdownMenuItem(
                            value: 'not_started', child: Text('未开始')),
                        DropdownMenuItem(
                            value: 'in_progress', child: Text('正在推进')),
                        DropdownMenuItem(
                            value: 'completed', child: Text('已完成')),
                      ],
                      onChanged: (v) {
                        if (v != null) setS(() => status = v);
                      },
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            if (existing != null)
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'delete'),
                child: const Text('删除',
                    style: TextStyle(color: ResearchDesign.red)),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'cancel'),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                if (titleCtrl.text.trim().isEmpty) {
                  setS(() => err = '请填写阶段标题');
                  return;
                }
                Navigator.pop(ctx, 'save');
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );

    if (result == 'save') {
      setState(() => _submitting = true);
      try {
        final api = ref.read(apiClientProvider);
        if (existing == null) {
          await api.post('/governance/progress-cards', {
            'title': titleCtrl.text.trim(),
            'description': descCtrl.text.trim(),
          });
        } else {
          await api.write(
            '/governance/progress-cards/${existing['id']}',
            {
              'title': titleCtrl.text.trim(),
              'description': descCtrl.text.trim(),
              'status': status,
            },
            method: 'PATCH',
          );
        }
        ref.invalidate(progressCardsProvider);
      } catch (e) {
        if (mounted) {
          showNotice(context, '$e');
        }
      } finally {
        if (mounted) setState(() => _submitting = false);
      }
    } else if (result == 'delete' && existing != null) {
      setState(() => _submitting = true);
      try {
        await ref.read(apiClientProvider).write(
          '/governance/progress-cards/${existing['id']}',
          const {},
          method: 'DELETE',
        );
        ref.invalidate(progressCardsProvider);
      } catch (e) {
        if (mounted) {
          showNotice(context, '$e');
        }
      } finally {
        if (mounted) setState(() => _submitting = false);
      }
    }
    Future<void>.delayed(const Duration(seconds: 1), () {
      titleCtrl.dispose();
      descCtrl.dispose();
    });
  }

  Future<void> _changeCardStatus(
      Map<String, dynamic> card, String newStatus) async {
    if (_submitting || card['status'] == newStatus) return;
    setState(() => _submitting = true);
    try {
      await ref.read(apiClientProvider).write(
        '/governance/progress-cards/${card['id']}',
        {'status': newStatus},
        method: 'PATCH',
      );
      ref.invalidate(progressCardsProvider);
    } catch (e) {
      if (mounted) {
        showNotice(context, '$e');
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _adoptSuggestion(Map<String, dynamic> card) async {
    if (_submitting) return;
    setState(() => _submitting = true);
    try {
      await ref
          .read(apiClientProvider)
          .post('/governance/progress-cards/${card['id']}/adopt', const {});
      ref.invalidate(progressCardsProvider);
      if (mounted) {
        showNotice(context, '已采纳导师建议，已并入阶段内容中，可直接点击卡片编辑');
      }
    } catch (e) {
      if (mounted) {
        showNotice(context, '$e');
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _openMentorSuggestDialog(Map<String, dynamic> card) async {
    final ctrl = TextEditingController(
        text: card['mentor_suggestion']?.toString() ?? '');
    String? err;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text('为「${card['title']}」填写建议'),
          content: SizedBox(
            width: 400,
            child: TextField(
              controller: ctrl,
              minLines: 3,
              maxLines: 5,
              decoration: InputDecoration(
                labelText: '导师建议',
                hintText: '填写针对该科研阶段的调整或推进建议（学生需点击采纳确认）',
                errorText: err,
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                if (ctrl.text.trim().isEmpty) {
                  setS(() => err = '请填写导师建议内容');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('保存建议'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      setState(() => _submitting = true);
      try {
        await ref.read(apiClientProvider).post(
          '/governance/progress-cards/${card['id']}/suggest',
          {'suggestion': ctrl.text.trim()},
        );
        ref.invalidate(progressCardsProvider);
        if (mounted) {
          showNotice(context, '导师建议已发送给学生');
        }
      } catch (e) {
        if (mounted) {
          showNotice(context, '$e');
        }
      } finally {
        if (mounted) setState(() => _submitting = false);
      }
    }
    Future<void>.delayed(const Duration(seconds: 1), ctrl.dispose);
  }

  Widget _buildStatusDropdown({
    required Map<String, dynamic> card,
    required bool enabled,
  }) {
    final current = ['not_started', 'in_progress', 'completed']
            .contains(card['status']?.toString())
        ? card['status'].toString()
        : 'not_started';
    final color = switch (current) {
      'completed' => ResearchDesign.teal,
      'in_progress' => ResearchDesign.accent,
      _ => ResearchDesign.muted,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          key: ValueKey('card-status-${card['id']}'),
          value: current,
          isDense: true,
          style: TextStyle(
              fontSize: 13, fontWeight: FontWeight.w700, color: color),
          items: const [
            DropdownMenuItem(value: 'not_started', child: Text('未开始')),
            DropdownMenuItem(value: 'in_progress', child: Text('正在推进')),
            DropdownMenuItem(value: 'completed', child: Text('已完成')),
          ],
          onChanged: enabled
              ? (v) {
                  if (v != null) _changeCardStatus(card, v);
                }
              : null,
        ),
      ),
    );
  }

  Widget _buildCardList({
    required List<Map<String, dynamic>> items,
    required bool isMentor,
    required bool hasPendingLock,
    required Set<String> pendingCardIds,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!isMentor && hasPendingLock)
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ResearchDesign.orange.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Row(
              children: [
                Icon(Icons.info_outline,
                    size: 18, color: ResearchDesign.orange),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '你有尚未采纳的导师建议，请先点击对应阶段卡片下方的「采纳」后再编辑其他卡片。',
                    style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: ResearchDesign.orange),
                  ),
                ),
              ],
            ),
          ),
        if (items.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: ResearchDesign.border),
            ),
            child: Text(
              isMentor
                  ? '该同学暂未制定科研阶段计划。'
                  : '还没有科研阶段卡片，点击下方「+ 添加新阶段」制定你的科研计划（第一阶段默认正在推进）。',
              textAlign: TextAlign.center,
              style: const TextStyle(color: ResearchDesign.muted, height: 1.5),
            ),
          ),
        for (var i = 0; i < items.length; i++) ...[
          Builder(builder: (context) {
            final card = items[i];
            final cid = card['id']?.toString() ?? '';
            final suggestion =
                (card['mentor_suggestion']?.toString() ?? '').trim();
            final sugStatus = card['suggestion_status']?.toString() ?? 'none';
            final lockedOther = !isMentor &&
                hasPendingLock &&
                !(pendingCardIds.length == 1 && pendingCardIds.contains(cid));

            final cardBox = InkWell(
              key: ValueKey('progress-card-$cid'),
              borderRadius: BorderRadius.circular(16),
              onTap: isMentor
                  ? null
                  : () {
                      if (lockedOther) {
                        _showLockedTip();
                      } else {
                        _openStudentCardDialog(existing: card);
                      }
                    },
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: card['status'] == 'in_progress'
                        ? ResearchDesign.accent.withValues(alpha: 0.5)
                        : ResearchDesign.border,
                    width: card['status'] == 'in_progress' ? 1.5 : 1,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Text(
                            card['title']?.toString() ?? '科研阶段',
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                        ),
                        if (!isMentor)
                          const Icon(Icons.edit_outlined,
                              size: 16, color: ResearchDesign.muted),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8F9FC),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        (card['description']?.toString().trim() ?? '').isEmpty
                            ? (isMentor ? '暂未填写阶段具体说明' : '点击卡片填写这一阶段打算怎么干…')
                            : card['description'].toString(),
                        style: TextStyle(
                          fontSize: 13.5,
                          height: 1.5,
                          color: (card['description']?.toString().trim() ?? '')
                                  .isEmpty
                              ? ResearchDesign.muted
                              : Colors.black87,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (isMentor)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: ResearchDesign.accentSoft,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              card['status_label']?.toString() ?? '未开始',
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: ResearchDesign.accent,
                              ),
                            ),
                          )
                        else
                          _buildStatusDropdown(
                            card: card,
                            enabled: !_submitting && !lockedOther,
                          ),
                      ],
                    ),
                    if (suggestion.isNotEmpty) ...[
                      const Divider(height: 20),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Text(
                              '导师建议：$suggestion',
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: ResearchDesign.teal,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          if (!isMentor && sugStatus == 'pending')
                            FilledButton(
                              key: ValueKey('adopt-suggestion-$cid'),
                              onPressed: _submitting
                                  ? null
                                  : () => _adoptSuggestion(card),
                              child: const Text('采纳'),
                            )
                          else if (sugStatus == 'adopted')
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color:
                                    ResearchDesign.teal.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: const Text(
                                '已采纳',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: ResearchDesign.teal,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            );

            if (isMentor) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(child: cardBox),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    key: ValueKey('mentor-suggest-$cid'),
                    onPressed: _submitting
                        ? null
                        : () => _openMentorSuggestDialog(card),
                    child: const Text('建议'),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: '删除阶段',
                    icon: const Icon(Icons.delete_outline,
                        color: ResearchDesign.danger, size: 20),
                    onPressed: _submitting
                        ? null
                        : () async {
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('删除科研阶段？'),
                                content: Text(
                                    '确定删除「${card['title'] ?? ''}」吗？删除后不可恢复。'),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: const Text('取消'),
                                  ),
                                  FilledButton(
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: const Text('删除'),
                                  ),
                                ],
                              ),
                            );
                            if (ok != true || !mounted) return;
                            setState(() => _submitting = true);
                            try {
                              await ref.read(apiClientProvider).write(
                                  '/governance/progress-cards/$cid', const {},
                                  method: 'DELETE');
                              ref.invalidate(progressCardsProvider);
                              if (context.mounted) showNotice(context, '阶段已删除');
                            } catch (e) {
                              if (context.mounted) showNotice(context, '$e');
                            } finally {
                              if (mounted) setState(() => _submitting = false);
                            }
                          },
                  ),
                ],
              );
            }
            return cardBox;
          }),
          if (i < items.length - 1)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 6),
              child: Center(
                child: Icon(Icons.arrow_downward_rounded,
                    size: 24, color: ResearchDesign.accent),
              ),
            ),
        ],
        if (!isMentor) ...[
          const SizedBox(height: 14),
          OutlinedButton.icon(
            key: const ValueKey('add-progress-stage-btn'),
            onPressed: _submitting
                ? null
                : () {
                    if (hasPendingLock) {
                      _showLockedTip();
                    } else {
                      _openStudentCardDialog();
                    }
                  },
            icon: const Icon(Icons.add),
            label: const Text('添加新阶段'),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMentor = ref.watch(roleProvider) == UserRole.mentor;
    final selectedStudent = ref.watch(selectedStudentProvider);
    if (isMentor && (selectedStudent == null || selectedStudent.isEmpty)) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: Text('请先从左侧选择一位学生，查看并指导其科研进度。',
              style: TextStyle(color: ResearchDesign.muted)),
        ),
      );
    }

    final asyncCards = ref.watch(progressCardsProvider);
    return asyncCards.when(
      loading: () => const LinearProgressIndicator(),
      error: (e, _) => Column(
        children: [
          Text('加载科研进度失败：$e'),
          TextButton(
            onPressed: () => ref.invalidate(progressCardsProvider),
            child: const Text('重试'),
          ),
        ],
      ),
      data: (data) {
        final items = (data['items'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        final pendingIds = items
            .where((c) => c['suggestion_status'] == 'pending')
            .map((c) => c['id']?.toString() ?? '')
            .where((s) => s.isNotEmpty)
            .toSet();
        final hasLock =
            data['locked_by_suggestion'] == true || pendingIds.isNotEmpty;

        final flowColumn = _buildCardList(
          items: items,
          isMentor: isMentor,
          hasPendingLock: hasLock,
          pendingCardIds: pendingIds,
        );

        if (isMentor) return flowColumn;

        final progressSummary = items
            .map((c) => '[${c['status_label']}]${c['title']}:${c['description']}')
            .join('；');
        final aiBox = AiActionPanel(
          title: 'AI 分析科研进度',
          kind: 'research_qa',
          question:
              '我的科研进度计划如下：$progressSummary。请结合我当前正在推进的阶段和任务，用一段精炼的话给出推进建议。',
          action: '分析',
          compact: true,
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            flowColumn,
            const SizedBox(height: 16),
            aiBox,
          ],
        );
      },
    );
  }
}

/// 学生从 AI 助教点击「生成的周报链接」跳转的周报填写页面（与软件本体周报填写页一致，带保存与提交）
class DraftWeeklyReportScreen extends ConsumerStatefulWidget {
  const DraftWeeklyReportScreen({super.key});

  @override
  ConsumerState<DraftWeeklyReportScreen> createState() =>
      _DraftWeeklyReportScreenState();
}

class _DraftWeeklyReportScreenState
    extends ConsumerState<DraftWeeklyReportScreen> {
  Map<String, dynamic>? _existingOrVirtualReport;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    Future.microtask(_prepareReport);
  }

  Future<void> _prepareReport() async {
    final draft = ref.read(pendingReportDraftProvider) ?? const {};
    final targetWeek = (draft['week_start'] ?? currentWeek()).toString();
    try {
      final list = await ref.read(apiClientProvider).list('/weekly-reports');
      final match = list
          .where((r) => r['week_start']?.toString() == targetWeek)
          .firstOrNull;
      if (match != null) {
        final detail = await ref
            .read(apiClientProvider)
            .get('/weekly-reports/${match['id']}');
        if (mounted) {
          setState(() {
            _existingOrVirtualReport = detail;
            _loading = false;
          });
        }
        return;
      }
    } catch (_) {}
    if (mounted) {
      setState(() {
        _existingOrVirtualReport = {
          'id': null,
          'week_start': targetWeek,
          'status': 'draft',
          'version': 1,
          'done_items': const [],
          'issues': const [],
          'next_plan': const [],
          'help_needed': const [],
        };
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final draft = ref.watch(pendingReportDraftProvider);
    return Scaffold(
      appBar: AppBar(
        leading: buildBackLeading(context, '/ai-mentor'),
        title: const Text('周报填写'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: WeeklyReportForm(
                report: _existingOrVirtualReport!,
                initialDraft: draft,
              ),
            ),
    );
  }
}

/// 学生从 AI 助教点击「生成的任务链接」跳转的任务填写页面
class DraftTaskScreen extends ConsumerWidget {
  const DraftTaskScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final draft = ref.watch(pendingTaskDraftProvider);
    return PersonalTaskForm(initialDraft: draft);
  }
}

/// 导师从 AI 助教点击单份 Word 周报跳转的审阅页（直接复用 SingleWordReportCard，带返回键）
class SingleWordReportReviewScreen extends ConsumerStatefulWidget {
  const SingleWordReportReviewScreen({required this.reportId, super.key});
  final String reportId;

  @override
  ConsumerState<SingleWordReportReviewScreen> createState() =>
      _SingleWordReportReviewScreenState();
}

class _SingleWordReportReviewScreenState
    extends ConsumerState<SingleWordReportReviewScreen> {
  Map<String, dynamic>? _item;
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await ref
          .read(apiClientProvider)
          .get('/governance/word-reports/${widget.reportId}');
      if (mounted) setState(() => _item = data);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: buildBackLeading(context, '/ai-mentor'),
        title: const Text('审阅学生周报'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text('加载失败：$_error'))
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: SingleWordReportCard(
                    item: _item!,
                    onReplied: _load,
                  ),
                ),
    );
  }
}

/// 导师从 AI 助教「本周学生进展」卡片点击某位学生跳转的该学生当周任务页（带返回键，可点任务给建议）
class MentorStudentTasksScreen extends ConsumerStatefulWidget {
  const MentorStudentTasksScreen({required this.studentId, super.key});
  final String studentId;

  @override
  ConsumerState<MentorStudentTasksScreen> createState() =>
      _MentorStudentTasksScreenState();
}

class _MentorStudentTasksScreenState
    extends ConsumerState<MentorStudentTasksScreen> {
  List<ResearchTask> _tasks = const [];
  String _studentName = '学生';
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      ref.read(selectedStudentProvider.notifier).state = widget.studentId;
      final students = ref.read(studentsProvider).valueOrNull ??
          (await ref.read(apiClientProvider).get('/students'))['students']
              as List? ??
          const [];
      for (final s in students) {
        if (s is Map && s['id']?.toString() == widget.studentId) {
          _studentName =
              (s['display_name'] ?? s['name'] ?? '学生').toString();
          break;
        }
      }
      final rawTasks = await ref
          .read(apiClientProvider)
          .list('/tasks', query: {'student_id': widget.studentId});
      if (mounted) {
        setState(() {
          _tasks = rawTasks.map(ResearchTask.fromJson).toList();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: buildBackLeading(context, '/ai-mentor'),
        title: Text('$_studentName · 当周科研任务'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Text('加载失败：$_error'))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    padding: const EdgeInsets.all(20),
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(bottom: 12),
                        child: Text(
                          '点击下方任一任务即可查看学生填写内容并给出导师建议',
                          style: TextStyle(
                              fontSize: 13.5, color: ResearchDesign.muted),
                        ),
                      ),
                      if (_tasks.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 32),
                          child: Center(child: Text('该同学当前暂无任务记录')),
                        ),
                      for (final t in _tasks)
                        Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          child: ListTile(
                            title: Text(
                              t.title,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              t.description.isEmpty
                                  ? '${t.type} · ${t.dueLabel}'
                                  : '${t.description}\n${t.type} · ${t.dueLabel}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () {
                              ref.read(selectedTaskProvider.notifier).state = t;
                              context
                                  .push('/tasks/${Uri.encodeComponent(t.id)}')
                                  .then((_) => _load());
                            },
                          ),
                        ),
                    ],
                  ),
                ),
    );
  }
}
