import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'data.dart';
import 'design_system.dart';
import 'models.dart';

final labRadarProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  final session = ref.watch(sessionProvider).valueOrNull;
  final role = ref.watch(roleProvider);
  if (session?.collaborationEnabled != true || role != UserRole.mentor) {
    return const {};
  }
  return ref.read(apiClientProvider).get('/governance/mentor/lab-radar');
});

final labExemplarsProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  final session = ref.watch(sessionProvider).valueOrNull;
  if (session?.collaborationEnabled != true) return const {};
  return ref.read(apiClientProvider).get('/governance/exemplars');
});

/// 王牌 4：导师端「本组本周状态雷达 & 组会 3 分钟重点议程」
class MentorLabRadarCard extends ConsumerWidget {
  const MentorLabRadarCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(roleProvider) != UserRole.mentor) {
      return const SizedBox.shrink();
    }
    final radar = ref.watch(labRadarProvider);
    return Container(
      key: const ValueKey('mentor-lab-radar'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFE3DCFF)),
        boxShadow: [
          BoxShadow(
            color: ResearchDesign.accent.withValues(alpha: 0.06),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const ResearchIcon(Icons.radar_rounded,
                  color: ResearchDesign.accent),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '本组本周状态雷达',
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '组会前 1 分钟看清卡点与待拍板事项',
                      style:
                          TextStyle(fontSize: 12, color: ResearchDesign.muted),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '刷新状态',
                onPressed: () => ref.invalidate(labRadarProvider),
                icon: const Icon(Icons.refresh, size: 19),
              ),
            ],
          ),
          const SizedBox(height: 12),
          radar.when(
            data: (data) {
              final summary =
                  data['summary'] is Map ? data['summary'] as Map : const {};
              final agenda = (data['meeting_agenda'] as List? ?? [])
                  .whereType<Map>()
                  .toList();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _RadarPill(
                          label: '需疏通',
                          count: '${summary['red'] ?? 0}',
                          color: ResearchDesign.red,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _RadarPill(
                          label: '待拍板',
                          count: '${summary['amber'] ?? 0}',
                          color: ResearchDesign.orange,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _RadarPill(
                          label: '推进平稳',
                          count: '${summary['green'] ?? 0}',
                          color: ResearchDesign.teal,
                        ),
                      ),
                    ],
                  ),
                  if (agenda.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    const Text(
                      '本周组会重点议程',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: ResearchDesign.ink,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final item in agenda)
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          final sid = item['student_id']?.toString();
                          final sname = item['student_name']?.toString() ??
                              (item['topic']?.toString().split('：').first ??
                                  '该学生');
                          if (sid != null && sid.isNotEmpty) {
                            ref.read(selectedStudentProvider.notifier).state =
                                sid;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('已切换至 $sname 的研究视角，正在打开工作台'),
                                duration: const Duration(seconds: 2),
                              ),
                            );
                            context.go('/work');
                          }
                        },
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(11),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8F7FC),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: ResearchDesign.border),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _HealthDot(item['health']?.toString() ?? 'green'),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item['topic']?.toString() ?? '',
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      item['action']?.toString() ?? '',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: ResearchDesign.muted,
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
                  ],
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      FilledButton.tonalIcon(
                        key: const ValueKey('open-mentor-weekly-brief'),
                        onPressed: () => showMentorWeeklyBriefSheet(context),
                        icon: const Icon(Icons.summarize_outlined, size: 17),
                        label: const Text('本周全组简报'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => showLabExemplarsSheet(context),
                        icon: const Icon(Icons.auto_stories_outlined, size: 17),
                        label: const Text('实验室知识库'),
                      ),
                      TextButton.icon(
                        onPressed: () => context.push('/guidance'),
                        icon: const Icon(Icons.school_outlined, size: 17),
                        label: const Text('导师科研指导'),
                      ),
                    ],
                  ),
                ],
              );
            },
            loading: () => const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: LinearProgressIndicator(),
            ),
            error: (_, __) => const Text(
              '状态雷达暂未加载，下拉刷新即可重试。',
              style: TextStyle(fontSize: 12, color: ResearchDesign.muted),
            ),
          ),
        ],
      ),
    );
  }
}

class _RadarPill extends StatelessWidget {
  const _RadarPill({
    required this.label,
    required this.count,
    required this.color,
  });
  final String label, count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Text(
            count,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          Text(
            label,
            style: const TextStyle(fontSize: 11.5, color: ResearchDesign.muted),
          ),
        ],
      ),
    );
  }
}

class _HealthDot extends StatelessWidget {
  const _HealthDot(this.health);
  final String health;

  @override
  Widget build(BuildContext context) {
    final color = switch (health) {
      'red' => ResearchDesign.red,
      'amber' => ResearchDesign.orange,
      _ => ResearchDesign.teal,
    };
    return Container(
      width: 9,
      height: 9,
      margin: const EdgeInsets.only(top: 5),
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
    );
  }
}

/// 王牌 1（底座）：导师最新研究方向要求（导师可随时编辑锁定防偏题，学生置顶对照）
class ResearchCharterCard extends ConsumerStatefulWidget {
  const ResearchCharterCard({
    required this.thesisId,
    required this.isMentor,
    super.key,
  });

  final String thesisId;
  final bool isMentor;

  @override
  ConsumerState<ResearchCharterCard> createState() =>
      _ResearchCharterCardState();
}

class _ResearchCharterCardState extends ConsumerState<ResearchCharterCard> {
  Map<String, dynamic>? charter;
  bool loading = true;
  bool saving = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<void> _load() async {
    try {
      final data = await ref
          .read(apiClientProvider)
          .get('/governance/theses/${widget.thesisId}/charter');
      if (mounted) {
        setState(() {
          charter = data;
          loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _openEditor() async {
    final focusCtrl = TextEditingController(
        text: charter?['focus_direction']?.toString() ?? '');
    final redCtrl =
        TextEditingController(text: charter?['red_lines']?.toString() ?? '');
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('更新导师最新方向要求'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: focusCtrl,
                minLines: 3,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: '当前核心研究方向',
                  hintText: '写清现阶段最核心的研究目标与交付重点',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: redCtrl,
                minLines: 3,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: '不可越过的方向边界',
                  hintText: '例如：不擅自扩题、不把模拟输入外推为真实数据',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('锁定为最新要求'),
          ),
        ],
      ),
    );
    if (saved == true && focusCtrl.text.trim().isNotEmpty) {
      setState(() => saving = true);
      try {
        final updated = await ref.read(apiClientProvider).request(
          'PUT',
          '/governance/theses/${widget.thesisId}/charter',
          body: {
            'title': '导师最新研究方向要求',
            'focus_direction': focusCtrl.text.trim(),
            'red_lines': redCtrl.text.trim(),
          },
        );
        if (mounted) {
          setState(() => charter = updated);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('已锁定为最新方向要求（v${updated['version']}），后续自查将按此核对')),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('保存失败：$e')));
        }
      } finally {
        if (mounted) setState(() => saving = false);
      }
    }
    Future<void>.delayed(const Duration(seconds: 1), () {
      focusCtrl.dispose();
      redCtrl.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const SizedBox.shrink();
    final data = charter;
    if (data == null) return const SizedBox.shrink();
    final version = data['version'] ?? 1;
    final locked = data['custom_locked'] == true;
    final guidanceCount = data['guidance_count'] ?? 0;

    return Container(
      key: const ValueKey('research-charter-card'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFF3F0FF), Color(0xFFFAF9FF)]),
        border: Border.all(color: const Color(0xFFD9CFFF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.explore_outlined,
                  color: ResearchDesign.accent, size: 20),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '导师最新方向要求',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: ResearchDesign.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  locked ? 'v$version · 已锁定' : 'v$version · 基线',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: ResearchDesign.accent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            data['focus_direction']?.toString() ?? '',
            style: const TextStyle(fontSize: 13.5, height: 1.55),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE7E2FF)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '不可越过边界',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: ResearchDesign.orange,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  data['red_lines']?.toString() ?? '',
                  style: const TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: ResearchDesign.muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (widget.isMentor)
                FilledButton.tonalIcon(
                  key: const ValueKey('edit-charter-button'),
                  onPressed: saving ? null : _openEditor,
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('更新最新理解'),
                ),
              TextButton.icon(
                onPressed: () => context.push('/guidance'),
                icon: const Icon(Icons.school_outlined, size: 16),
                label: Text('导师通用指导（$guidanceCount）'),
              ),
              TextButton.icon(
                onPressed: () => showLabExemplarsSheet(context),
                icon: const Icon(Icons.auto_stories_outlined, size: 16),
                label: const Text('同组优秀范例'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 王牌 1 + 王牌 3 入口区：交稿前自查（防偏题 + 实验查账）& 3 视角模拟答辩拷问
class ThesisGovernanceActionsCard extends ConsumerStatefulWidget {
  const ThesisGovernanceActionsCard({
    required this.thesisId,
    required this.draftSummaryProvider,
    super.key,
  });

  final String thesisId;
  final String Function() draftSummaryProvider;

  @override
  ConsumerState<ThesisGovernanceActionsCard> createState() =>
      _ThesisGovernanceActionsCardState();
}

class _ThesisGovernanceActionsCardState
    extends ConsumerState<ThesisGovernanceActionsCard> {
  Map<String, dynamic>? auditResult;
  bool auditing = false;

  Future<void> _runPreflightAudit() async {
    if (auditing) return;
    setState(() => auditing = true);
    try {
      final res = await ref.read(apiClientProvider).post(
        '/governance/theses/${widget.thesisId}/preflight-audit',
        {'draft_summary': widget.draftSummaryProvider()},
      );
      if (mounted) setState(() => auditResult = res);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('自查未完成：$e')));
      }
    } finally {
      if (mounted) setState(() => auditing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = auditResult;
    final score = (result?['score'] as num?)?.toInt();
    final ready = result?['verdict'] == 'ready';
    final checks = (result?['checks'] as List? ?? []).whereType<Map>().toList();
    final exemplars = (result?['recommended_exemplars'] as List? ?? [])
        .whereType<Map>()
        .toList();

    return Container(
      key: const ValueKey('thesis-governance-actions'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: ResearchDesign.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              ResearchIcon(Icons.verified_outlined, color: ResearchDesign.teal),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '交稿前自查与模拟答辩',
                      style:
                          TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '按导师最新要求查偏题、核对实验记录、提前演练评委拷问',
                      style:
                          TextStyle(fontSize: 12, color: ResearchDesign.muted),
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
                child: FilledButton.tonalIcon(
                  key: const ValueKey('run-preflight-audit'),
                  onPressed: auditing ? null : _runPreflightAudit,
                  icon: auditing
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.fact_check_outlined, size: 17),
                  label: Text(auditing ? '核查中…' : '交稿前自查'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  key: const ValueKey('open-adversarial-review'),
                  onPressed: () =>
                      showAdversarialReviewSheet(context, widget.thesisId),
                  icon: const Icon(Icons.forum_outlined, size: 17),
                  label: const Text('模拟答辩拷问'),
                ),
              ),
            ],
          ),
          if (result != null && score != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: (ready ? ResearchDesign.teal : ResearchDesign.orange)
                    .withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: (ready ? ResearchDesign.teal : ResearchDesign.orange)
                      .withValues(alpha: 0.3),
                ),
              ),
              child: Row(
                children: [
                  Text(
                    '$score 分',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color:
                          ready ? ResearchDesign.teal : ResearchDesign.orange,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      result['verdict_text']?.toString() ?? '',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            for (final c in checks) _AuditCheckRow(c),
            if (exemplars.isNotEmpty) ...[
              const SizedBox(height: 6),
              const Text(
                '同组优秀参考',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: ResearchDesign.accent,
                ),
              ),
              const SizedBox(height: 6),
              for (final ex in exemplars)
                Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF6F4FF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        ex['title']?.toString() ?? '',
                        style: const TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        ex['takeaway']?.toString() ?? '',
                        style: const TextStyle(
                            fontSize: 12,
                            color: ResearchDesign.muted,
                            height: 1.45),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ],
      ),
    );
  }
}

class _AuditCheckRow extends StatelessWidget {
  const _AuditCheckRow(this.check);
  final Map check;

  @override
  Widget build(BuildContext context) {
    final st = check['status']?.toString() ?? 'pass';
    final (icon, color) = switch (st) {
      'block' => (Icons.cancel_outlined, ResearchDesign.red),
      'warn' => (Icons.warning_amber_rounded, ResearchDesign.orange),
      _ => (Icons.check_circle_outline, ResearchDesign.teal),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${check['title'] ?? ''}',
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  '${check['detail'] ?? ''}',
                  style: const TextStyle(
                      fontSize: 12, color: ResearchDesign.muted, height: 1.45),
                ),
                if ('${check['suggestion'] ?? ''}'.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '建议：${check['suggestion']}',
                      style: TextStyle(fontSize: 12, color: color, height: 1.4),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 王牌 3：多角色模拟盲审 / 答辩攻防抽屉
Future<void> showAdversarialReviewSheet(BuildContext context, String thesisId) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: ResearchDesign.background,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.84,
      minChildSize: 0.55,
      maxChildSize: 0.95,
      builder: (context, controller) => _AdversarialReviewBody(
        thesisId: thesisId,
        scrollController: controller,
      ),
    ),
  );
}

class _AdversarialReviewBody extends ConsumerStatefulWidget {
  const _AdversarialReviewBody({
    required this.thesisId,
    required this.scrollController,
  });
  final String thesisId;
  final ScrollController scrollController;

  @override
  ConsumerState<_AdversarialReviewBody> createState() =>
      _AdversarialReviewBodyState();
}

class _AdversarialReviewBodyState
    extends ConsumerState<_AdversarialReviewBody> {
  Map<String, dynamic>? data;
  bool loading = true;
  final Map<String, TextEditingController> _answerCtrls = {};
  final Map<String, Map<String, dynamic>> _evaluations = {};
  final Set<String> _evaluatingIds = {};
  final Set<String> _addingTaskIds = {};
  final Set<String> _addedTaskIds = {};

  Future<void> _createSuggestedTask(Map ch) async {
    final cid = ch['id'].toString();
    final title = ch['suggested_task_title']?.toString().trim() ?? '';
    if (title.isEmpty ||
        _addingTaskIds.contains(cid) ||
        _addedTaskIds.contains(cid)) {
      return;
    }
    final session = ref.read(sessionProvider).valueOrNull;
    final role = ref.read(roleProvider);
    final studentId = role == UserRole.mentor
        ? ref.read(selectedStudentProvider)
        : session?.id;
    if (studentId == null || studentId.isEmpty) return;
    setState(() => _addingTaskIds.add(cid));
    try {
      await ref.read(apiClientProvider).write('/tasks', {
        'student_id': studentId,
        'title': title,
        'type': 'writing',
        if ((ch['suggested_task_desc']?.toString().trim() ?? '').isNotEmpty)
          'description': ch['suggested_task_desc'].toString().trim(),
      });
      ref.invalidate(tasksProvider);
      ref.invalidate(dashboardProvider);
      if (mounted) {
        setState(() => _addedTaskIds.add(cid));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已加入待办任务：$title')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('加入待办失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _addingTaskIds.remove(cid));
    }
  }

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  @override
  void dispose() {
    for (final c in _answerCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await ref
          .read(apiClientProvider)
          .post('/governance/theses/${widget.thesisId}/adversarial-review', {});
      if (mounted) {
        setState(() {
          data = res;
          loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _submitAnswer(String challengeId) async {
    final text = _answerCtrls[challengeId]?.text.trim() ?? '';
    if (text.isEmpty || _evaluatingIds.contains(challengeId)) return;
    setState(() => _evaluatingIds.add(challengeId));
    try {
      final eval = await ref.read(apiClientProvider).post(
        '/governance/theses/${widget.thesisId}/defense-evaluate',
        {'challenge_id': challengeId, 'answer': text},
      );
      if (mounted) setState(() => _evaluations[challengeId] = eval);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('点评失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _evaluatingIds.remove(challengeId));
    }
  }

  @override
  Widget build(BuildContext context) {
    final challenges =
        (data?['challenges'] as List? ?? []).whereType<Map>().toList();
    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        const Row(
          children: [
            ResearchIcon(Icons.forum_outlined, color: ResearchDesign.accent),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '模拟盲审与答辩拷问',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '结合你的论文、实验库与导师要求，提前演练三类评委追问',
                    style: TextStyle(fontSize: 12, color: ResearchDesign.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (loading)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: CircularProgressIndicator()),
          )
        else
          for (final ch in challenges) ...[
            _ChallengeCard(
              challenge: ch,
              controller: _answerCtrls.putIfAbsent(
                ch['id'].toString(),
                () => TextEditingController(),
              ),
              evaluating: _evaluatingIds.contains(ch['id'].toString()),
              evaluation: _evaluations[ch['id'].toString()],
              onEvaluate: () => _submitAnswer(ch['id'].toString()),
              addingTask: _addingTaskIds.contains(ch['id'].toString()),
              taskAdded: _addedTaskIds.contains(ch['id'].toString()),
              onAddTask: () => _createSuggestedTask(ch),
            ),
            const SizedBox(height: 12),
          ],
      ],
    );
  }
}

class _ChallengeCard extends StatelessWidget {
  const _ChallengeCard({
    required this.challenge,
    required this.controller,
    required this.evaluating,
    required this.evaluation,
    required this.onEvaluate,
    required this.addingTask,
    required this.taskAdded,
    required this.onAddTask,
  });

  final Map challenge;
  final TextEditingController controller;
  final bool evaluating;
  final Map<String, dynamic>? evaluation;
  final VoidCallback onEvaluate;
  final bool addingTask;
  final bool taskAdded;
  final VoidCallback onAddTask;

  @override
  Widget build(BuildContext context) {
    final high = challenge['severity'] == 'high';
    final badgeColor = high ? ResearchDesign.red : ResearchDesign.blue;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ResearchDesign.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  challenge['role_name']?.toString() ?? '评委',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: badgeColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            challenge['question']?.toString() ?? '',
            style: const TextStyle(
                fontSize: 14, fontWeight: FontWeight.w700, height: 1.5),
          ),
          const SizedBox(height: 6),
          Text(
            '追问原因：${challenge['why_asked'] ?? ''}',
            style: const TextStyle(
                fontSize: 12, color: ResearchDesign.muted, height: 1.45),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: const Color(0xFFF6F4FF),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              '应答思路：${challenge['defense_tip'] ?? ''}',
              style: const TextStyle(
                  fontSize: 12, color: ResearchDesign.accent, height: 1.45),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: controller,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              hintText: '试着写下你的答辩回应，看看评委怎么点评…',
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              if ((challenge['suggested_task_title']?.toString().trim() ?? '')
                  .isNotEmpty)
                OutlinedButton.icon(
                  onPressed: (addingTask || taskAdded) ? null : onAddTask,
                  icon: Icon(
                    taskAdded ? Icons.check_circle_outline : Icons.add_task,
                    size: 16,
                    color: taskAdded ? ResearchDesign.teal : null,
                  ),
                  label: Text(
                    taskAdded ? '已加入待办' : (addingTask ? '添加中…' : '漏洞转待办'),
                  ),
                ),
              FilledButton.tonal(
                onPressed: evaluating ? null : onEvaluate,
                child: Text(evaluating ? '点评中…' : '提交模拟回答'),
              ),
            ],
          ),
          if (evaluation != null) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: ResearchDesign.teal.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '模拟得分：${evaluation!['score']} 分 · ${evaluation!['verdict']}',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: ResearchDesign.teal,
                    ),
                  ),
                  for (final s in (evaluation!['strengths'] as List? ?? []))
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text('✓ $s', style: const TextStyle(fontSize: 12)),
                    ),
                  for (final im in (evaluation!['improvements'] as List? ?? []))
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text('• 可加强：$im',
                          style: const TextStyle(
                              fontSize: 12, color: ResearchDesign.orange)),
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 王牌 2：课题组师兄师姐脱敏典范库 & 导师通用科研指导整合抽屉
Future<void> showLabExemplarsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: ResearchDesign.background,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.80,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      builder: (context, controller) =>
          _LabExemplarsBody(scrollController: controller),
    ),
  );
}

class _LabExemplarsBody extends ConsumerStatefulWidget {
  const _LabExemplarsBody({required this.scrollController});
  final ScrollController scrollController;

  @override
  ConsumerState<_LabExemplarsBody> createState() => _LabExemplarsBodyState();
}

class _LabExemplarsBodyState extends ConsumerState<_LabExemplarsBody> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _selectedCat = 'all';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _addExemplar(BuildContext context, bool isMentor) async {
    final titleCtrl = TextEditingController();
    final takeawayCtrl = TextEditingController();
    final excerptCtrl = TextEditingController();
    String category = isMentor ? 'weekly_report' : 'paper_share';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text(isMentor ? '收录至实验室知识库' : '分享经验或好文到实验室'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: category,
                  decoration: const InputDecoration(labelText: '知识分类'),
                  items: const [
                    DropdownMenuItem(
                        value: 'weekly_report', child: Text('优秀周报范例')),
                    DropdownMenuItem(
                        value: 'thesis_revision', child: Text('论文修改范例')),
                    DropdownMenuItem(
                        value: 'paper_share', child: Text('好文与资料共享')),
                    DropdownMenuItem(
                        value: 'career_experience', child: Text('求职与升学经验')),
                    DropdownMenuItem(
                        value: 'experiment', child: Text('规范实验记录')),
                  ],
                  onChanged: (v) => setS(() => category = v ?? 'weekly_report'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(labelText: '标题'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: takeawayCtrl,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: '核心要点（同组可直接复用的经验）',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: excerptCtrl,
                  minLines: 2,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    labelText: '补充摘录/链接说明（可选，自动隐去学号）',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(isMentor ? '确认收录' : '确认分享'),
            ),
          ],
        ),
      ),
    );
    if (ok == true &&
        titleCtrl.text.trim().isNotEmpty &&
        takeawayCtrl.text.trim().isNotEmpty) {
      try {
        await ref.read(apiClientProvider).post('/governance/exemplars', {
          'category': category,
          'title': titleCtrl.text.trim(),
          'takeaway': takeawayCtrl.text.trim(),
          'excerpt': excerptCtrl.text.trim(),
        });
        ref.invalidate(labExemplarsProvider);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已脱敏沉淀到实验室共享知识库，同组同学可随时检索参考')),
          );
        }
      } catch (e) {
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('提交失败：$e')));
        }
      }
    }
    Future<void>.delayed(const Duration(seconds: 1), () {
      titleCtrl.dispose();
      takeawayCtrl.dispose();
      excerptCtrl.dispose();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isMentor = ref.watch(roleProvider) == UserRole.mentor;
    final asyncData = ref.watch(labExemplarsProvider);
    final query = _searchCtrl.text.trim().toLowerCase();

    const cats = [
      ('all', '全部'),
      ('weekly_report', '周报范例'),
      ('thesis_revision', '论文修改'),
      ('paper_share', '好文共享'),
      ('career_experience', '求职经验'),
      ('experiment', '实验记录'),
    ];

    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        Row(
          children: [
            const ResearchIcon(Icons.auto_stories_outlined,
                color: ResearchDesign.accent),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '实验室共享知识库',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '搜索组内文献、周报、论文与求职经验',
                    style: TextStyle(fontSize: 12, color: ResearchDesign.muted),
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
              child: TextField(
                controller: _searchCtrl,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: '搜索实验室好文、周报写法、秋招面经…',
                  prefixIcon: const Icon(Icons.search, size: 19),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.clear, size: 18),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() {});
                          },
                        ),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.tonalIcon(
              onPressed: () => _addExemplar(context, isMentor),
              icon: const Icon(Icons.add, size: 17),
              label: Text(isMentor ? '收录' : '分享'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final (key, label) in cats)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(label, style: const TextStyle(fontSize: 12)),
                    selected: _selectedCat == key,
                    onSelected: (_) => setState(() => _selectedCat = key),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        asyncData.when(
          data: (data) {
            final allItems =
                (data['items'] as List? ?? []).whereType<Map>().toList();
            final items = allItems.where((ex) {
              final cat = ex['category']?.toString() ?? 'weekly_report';
              if (_selectedCat != 'all' && cat != _selectedCat) return false;
              if (query.isEmpty) return true;
              final hay =
                  '${ex['title'] ?? ''} ${ex['takeaway'] ?? ''} ${ex['excerpt'] ?? ''}'
                      .toLowerCase();
              return hay.contains(query);
            }).toList();
            final guides = (data['guidance_items'] as List? ?? [])
                .whereType<Map>()
                .where((g) {
              if (query.isEmpty) return true;
              final hay =
                  '${g['title'] ?? ''} ${g['phase'] ?? ''} ${g['content'] ?? ''}'
                      .toLowerCase();
              return hay.contains(query);
            }).toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '组内共享沉淀（${items.length}）',
                  style: const TextStyle(
                      fontSize: 14.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                if (items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      query.isEmpty
                          ? '当前分类暂无条目，点击右上角即可共享好文、周报或求职经验。'
                          : '未找到包含“${_searchCtrl.text.trim()}”的共享条目。',
                      style: const TextStyle(color: ResearchDesign.muted),
                    ),
                  ),
                for (final ex in items)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: ResearchDesign.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ex['title']?.toString() ?? '',
                          style: const TextStyle(
                              fontSize: 14, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${ex['anonymous_source'] ?? ''} · ${ex['curated_by_name'] ?? '同组'}',
                          style: const TextStyle(
                              fontSize: 11.5, color: ResearchDesign.accent),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          ex['takeaway']?.toString() ?? '',
                          style: const TextStyle(fontSize: 13, height: 1.5),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        '导师通用科研指导',
                        style: TextStyle(
                            fontSize: 14.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                    TextButton(
                      onPressed: () {
                        Navigator.pop(context);
                        context.push('/guidance');
                      },
                      child: const Text('查看全部'),
                    ),
                  ],
                ),
                for (final g in guides.take(3))
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF5F8FF),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFDCE7FF)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${g['title'] ?? ''}（${g['phase'] ?? '通用'}）',
                          style: const TextStyle(
                              fontSize: 13.5, fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          g['content']?.toString() ?? '',
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12.5,
                              color: ResearchDesign.muted,
                              height: 1.45),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, __) => const Text('暂时无法加载，请稍后重试。'),
        ),
      ],
    );
  }
}

/// 导师端「本周全组简报」抽屉：上周遗留 Todo 闭环 + 本周实际完成 + 卡点提醒 + 一键复制发群
Future<void> showMentorWeeklyBriefSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: ResearchDesign.background,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.84,
      minChildSize: 0.55,
      maxChildSize: 0.95,
      builder: (context, controller) =>
          _MentorWeeklyBriefBody(scrollController: controller),
    ),
  );
}

final mentorWeeklyBriefProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  return ref.read(apiClientProvider).get('/governance/mentor/weekly-brief');
});

class _MentorWeeklyBriefBody extends ConsumerWidget {
  const _MentorWeeklyBriefBody({required this.scrollController});
  final ScrollController scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncBrief = ref.watch(mentorWeeklyBriefProvider);
    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        Row(
          children: [
            const ResearchIcon(Icons.summarize_outlined,
                color: ResearchDesign.accent),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '本周实验室进展简报',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '本周进展与上周待办完成情况',
                    style: TextStyle(fontSize: 12, color: ResearchDesign.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        asyncBrief.when(
          data: (data) {
            final ov =
                data['overview'] is Map ? data['overview'] as Map : const {};
            final students =
                (data['students'] as List? ?? []).whereType<Map>().toList();
            final md = data['markdown_brief']?.toString() ?? '';
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _RadarPill(
                        label: '待办完成率',
                        count: '${ov['carryover_rate_pct'] ?? 0}%',
                        color: ResearchDesign.accent,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _RadarPill(
                        label: '已完成任务',
                        count: '${ov['completed_tasks'] ?? 0}',
                        color: ResearchDesign.teal,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _RadarPill(
                        label: '受阻项',
                        count: '${ov['blocker_count'] ?? 0}',
                        color: ResearchDesign.red,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (md.isNotEmpty)
                  FilledButton.icon(
                    key: const ValueKey('copy-weekly-brief'),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: md));
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('已复制本周简报，可直接粘贴发至课题组群')),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy_all_outlined, size: 18),
                    label: const Text('复制全组简报'),
                  ),
                const SizedBox(height: 14),
                for (final s in students)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: s['has_blocker'] == true
                            ? ResearchDesign.red.withValues(alpha: 0.4)
                            : ResearchDesign.border,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                s['student_name']?.toString() ?? '学生',
                                style: const TextStyle(
                                    fontSize: 15, fontWeight: FontWeight.w700),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: ResearchDesign.accent
                                    .withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                s['carryover_summary']?.toString() ?? '',
                                style: const TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: ResearchDesign.accent),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '本周进展：${s['this_week_summary'] ?? ''}',
                          style: const TextStyle(fontSize: 13, height: 1.45),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '论文/周报：${s['thesis_summary'] ?? ''} · ${s['report_status'] ?? ''}',
                          style: const TextStyle(
                              fontSize: 12.5,
                              color: ResearchDesign.muted,
                              height: 1.4),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '卡点提醒：${s['blocker_summary'] ?? ''}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: s['has_blocker'] == true
                                ? ResearchDesign.red
                                : ResearchDesign.teal,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, __) => const Text('暂时无法生成简报，请稍后重试。'),
        ),
      ],
    );
  }
}
