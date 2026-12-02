import 'notice.dart';
import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'file_transfer.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';
import 'data.dart';
import 'models.dart';
import 'widgets.dart';
import 'design_system.dart';
import 'reminder_presentation.dart';
import 'mentor_onboarding.dart';
import 'agent_insights.dart';
import 'agent_result_cards.dart';
import 'lab_management_widgets.dart';
import 'experiment_editor.dart';
import 'workflow_forms.dart';
import 'ai_action.dart';
import 'research_followups.dart';
import 'progress_cards_tab.dart';

const _pagePadding = EdgeInsets.fromLTRB(20, 16, 20, 28);
String _text(dynamic value) => value?.toString() ?? '';
Widget _empty(String text) => ResearchEmpty(text);

class RemoteView<T> extends StatelessWidget {
  const RemoteView(
      {required this.value,
      required this.retry,
      required this.builder,
      this.skipLoadingOnRefresh = true,
      super.key});
  final AsyncValue<T> value;
  final VoidCallback retry;
  final Widget Function(T) builder;
  final bool skipLoadingOnRefresh;
  @override
  Widget build(BuildContext context) => value.when(
      skipLoadingOnRefresh: skipLoadingOnRefresh,
      data: builder,
      loading: () => const Padding(
          padding: EdgeInsets.all(30),
          child: Center(child: CircularProgressIndicator())),
      error: (e, _) => ResearchPanel(
          title: '暂时无法加载',
          icon: Icons.cloud_off_outlined,
          color: ResearchDesign.orange,
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(e.toString()),
                TextButton(onPressed: retry, child: const Text('重试'))
              ])));
}

Future<void> perform(
    BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted) {
      showNotice(context, e.toString());
    }
  }
}

Future<String?> askText(BuildContext context, String title,
    {String initial = '',
    int lines = 1,
    String? description,
    String? hint,
    String confirmLabel = '确认'}) async {
  final input = TextEditingController(text: initial);
  final value = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
              title: Text(title),
              content: SizedBox(
                  width: MediaQuery.sizeOf(c).width >= 840 ? 560 : 320,
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    if (description != null) ...[
                      Text(description),
                      const SizedBox(height: 16)
                    ],
                    TextField(
                        controller: input,
                        maxLines: lines,
                        autofocus: true,
                        decoration:
                            InputDecoration(labelText: title, hintText: hint)),
                  ])),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c), child: const Text('取消')),
                FilledButton(
                    onPressed: () {
                      if (input.text.trim().isNotEmpty) {
                        Navigator.pop(c, input.text.trim());
                      }
                    },
                    child: Text(confirmLabel))
              ]));
  // Dispose after the dialog's closing animation has removed the TextField.
  Future<void>.delayed(const Duration(seconds: 1), input.dispose);
  return value;
}

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});
  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final username = TextEditingController();
  final password = TextEditingController();
  bool loading = false;
  String? ingestStatus;
  String? error;
  @override
  void dispose() {
    username.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> login() async {
    if (loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      await ref
          .read(sessionProvider.notifier)
          .login(username.text, password.text);
      if (mounted) context.go('/overview');
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider);
    return Scaffold(
        body: SafeArea(
            child: Center(
                child: SingleChildScrollView(
                    padding: const EdgeInsets.all(28),
                    child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 440),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Align(
                                  alignment: Alignment.centerLeft,
                                  child: ResearchIcon(LucideIcons.bookOpen)),
                              const SizedBox(height: 18),
                              Text('欢迎回到研迹',
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall),
                              const SizedBox(height: 32),
                              TextField(
                                  controller: username,
                                  autofillHints: const [AutofillHints.username],
                                  textInputAction: TextInputAction.next,
                                  decoration: const InputDecoration(
                                      labelText: '账号',
                                      prefixIcon: Icon(Icons.person_outline))),
                              const SizedBox(height: 14),
                              TextField(
                                  controller: password,
                                  autofillHints: const [AutofillHints.password],
                                  textInputAction: TextInputAction.done,
                                  obscureText: true,
                                  onSubmitted: (_) => login(),
                                  decoration: const InputDecoration(
                                      labelText: '密码',
                                      prefixIcon: Icon(Icons.lock_outline))),
                              if (error != null || session.hasError)
                                Padding(
                                    padding: const EdgeInsets.only(top: 12),
                                    child: Text(
                                        error ?? session.error.toString(),
                                        style: const TextStyle(
                                            color: Colors.red))),
                              const SizedBox(height: 22),
                              FilledButton(
                                  onPressed: loading || session.isLoading
                                      ? null
                                      : login,
                                  child: loading || session.isLoading
                                      ? const SizedBox.square(
                                          dimension: 22,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2))
                                      : const Text('登录')),
                              const SizedBox(height: 18),
                              TextButton(
                                onPressed: loading || session.isLoading
                                    ? null
                                    : () async {
                                        final account = await context
                                            .push<String>('/register');
                                        if (!mounted || account == null) return;
                                        setState(() {
                                          username.text = account;
                                          password.clear();
                                          error = null;
                                        });
                                        if (context.mounted) {
                                          showNotice(context, '注册成功，请使用新账号登录');
                                        }
                                      },
                                child: const Text('注册账号'),
                              ),
                            ]))))));
  }
}

class OverviewScreen extends ConsumerWidget {
  const OverviewScreen({super.key});
  void messages(BuildContext context) {
    bool openingMessage = false;
    showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (_) => Consumer(
            builder: (c, r, _) => SingleChildScrollView(
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: RemoteView(
                        value: r.watch(notificationsProvider),
                        retry: () => r.invalidate(notificationsProvider),
                        builder:
                            (rows) => Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      const SectionHeader('消息'),
                                      if (rows.isEmpty) _empty('暂无消息'),
                                      for (final n in rows)
                                        ListTile(
                                            leading: const ResearchIcon(
                                                Icons.notifications_outlined,
                                                color: ResearchDesign.blue),
                                            title: Text(const {
                                                  'task_due': '任务到期提醒',
                                                  'task_reminder': '任务提醒',
                                                  'stage_review': '阶段审阅'
                                                }[n['type']] ??
                                                _text(n['type'])),
                                            subtitle: Text(n['read_at'] == null
                                                ? '未读'
                                                : '已读'),
                                            onTap: () async {
                                              if (openingMessage) return;
                                              openingMessage = true;
                                              try {
                                                await perform(c, () async {
                                                  final saved = await r
                                                      .read(apiClientProvider)
                                                      .post(
                                                          '/notifications/${n['id']}/read');
                                                  r.invalidate(
                                                      notificationsProvider);
                                                  if (!c.mounted) return;
                                                  final target = saved['target']
                                                          is Map
                                                      ? saved['target'] as Map
                                                      : n['target'] is Map
                                                          ? n['target'] as Map
                                                          : const {};
                                                  await showDialog<void>(
                                                      context: c,
                                                      builder:
                                                          (dialog) =>
                                                              AlertDialog(
                                                                title: Text(_text(target[
                                                                            'title'])
                                                                        .isEmpty
                                                                    ? '消息详情'
                                                                    : _text(target[
                                                                        'title'])),
                                                                content: Column(
                                                                    mainAxisSize:
                                                                        MainAxisSize
                                                                            .min,
                                                                    crossAxisAlignment:
                                                                        CrossAxisAlignment
                                                                            .start,
                                                                    children: [
                                                                      Text(_text(target['message'])
                                                                              .isEmpty
                                                                          ? '请到对应的任务或阶段查看最新进展。'
                                                                          : _text(
                                                                              target['message'])),
                                                                      if (saved['closed_at'] !=
                                                                              null ||
                                                                          n['closed_at'] !=
                                                                              null)
                                                                        const Padding(
                                                                            padding:
                                                                                EdgeInsets.only(top: 12),
                                                                            child: Text('这条提醒已结束，请以最新任务状态为准。')),
                                                                    ]),
                                                                actions: [
                                                                  TextButton(
                                                                      onPressed: () =>
                                                                          Navigator.pop(
                                                                              dialog),
                                                                      child: const Text(
                                                                          '知道了'))
                                                                ],
                                                              ));
                                                });
                                              } finally {
                                                openingMessage = false;
                                              }
                                            }),
                                    ]))))));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider).valueOrNull;
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    final enabled = session?.collaborationEnabled == true;
    final dashboard = enabled
        ? ref.watch(dashboardProvider)
        : const AsyncData<Map<String, dynamic>>({});
    final papers = enabled
        ? ref.watch(papersProvider)
        : const AsyncData<List<Map<String, dynamic>>>([]);
    return RefreshIndicator(
        onRefresh: () async {
          await ref.read(sessionProvider.notifier).loadMe();
          ref.invalidate(dashboardProvider);
          ref.invalidate(papersProvider);
          ref.invalidate(tardinessProvider);
          if (mentor) {
            ref.invalidate(studentsProvider);
          } else {
            ref.invalidate(tasksProvider);
            ref.invalidate(progressCardsProvider);
          }
          await ref.read(dashboardProvider.future);
        },
        child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: _pagePadding,
            children: [
              Row(children: [
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      const Text('总览',
                          style: TextStyle(
                              color: ResearchDesign.accent,
                              fontSize: 14,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Text('你好，${session?.name ?? ''}',
                          style: const TextStyle(
                              fontSize: 21, fontWeight: FontWeight.w700)),
                    ])),
                IconButton(
                    tooltip: '消息',
                    onPressed: () => messages(context),
                    icon: const Icon(LucideIcons.bell, size: 21)),
              ]),
              const SizedBox(height: 18),
              Container(
                key: const ValueKey('overview-brand'),
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                    color: ResearchDesign.accent,
                    borderRadius: ResearchDesign.radius),
                child: dashboard.when(
                  data: (d) {
                    final c = d['counters'] is Map
                        ? d['counters'] as Map
                        : const {};
                    return Row(children: [
                      Expanded(
                          child: _HeroMetric(
                              mentor ? '学生' : '任务',
                              _counter(
                                  c,
                                  mentor
                                      ? 'students_total'
                                      : 'tasks_total'))),
                      const SizedBox(width: 16),
                      Expanded(
                          child: _HeroMetric(
                              mentor ? '任务' : '已完成',
                              _counter(
                                  c,
                                  mentor
                                      ? 'tasks_total'
                                      : 'tasks_completed'))),
                      const SizedBox(width: 16),
                      Expanded(
                          child: _HeroMetric(
                              '已逾期', _counter(c, 'tasks_overdue'))),
                    ]);
                  },
                  loading: () => const LinearProgressIndicator(
                      color: Colors.white70, backgroundColor: Colors.white24),
                  error: (e, _) => const Text('概况加载失败，下拉重试',
                      style: TextStyle(color: Colors.white70)),
                ),
              ),
              const SizedBox(height: 14),
              if (enabled) ...[
                if (mentor) const LabTardinessCard(),
                if (!mentor) const ResearchStudentSelector(),
                const SizedBox(height: 6),
                if (!mentor)
                  Builder(builder: (context) {
                    final counters = dashboard.valueOrNull?['counters'] is Map
                        ? dashboard.valueOrNull!['counters'] as Map
                        : const {};
                    final reportCount = counters['reports_submitted'] ??
                        counters['weekly_reports_submitted'];
                    final readyCount = counters['papers_ready'] is num
                        ? counters['papers_ready']
                        : papers.valueOrNull
                            ?.where((p) => p['ingest_status'] == 'ready')
                            .length;
                    return ResearchColumns(minWidth: 150, children: [
                      OverviewEntry(
                          key: const ValueKey('overview-reports'),
                          title: '周报记录',
                          value: reportCount is num
                              ? '$reportCount 份已提交'
                              : dashboard.isLoading
                                  ? '加载中'
                                  : '查看周报',
                          icon: LucideIcons.notebookPen,
                          color: ResearchDesign.blue,
                          onTap: () => context.go('/work?tab=reports')),
                      OverviewEntry(
                          key: const ValueKey('overview-progress'),
                          title: '科研进度',
                          value: '查看阶段',
                          icon: LucideIcons.flag,
                          color: ResearchDesign.orange,
                          onTap: () => context.go('/work?tab=progress')),
                      OverviewEntry(
                          key: const ValueKey('overview-library'),
                          title: '资料文献',
                          value: readyCount != null
                              ? '$readyCount 篇已就绪'
                              : papers.isLoading
                                  ? '加载中'
                                  : '查看资料',
                          icon: LucideIcons.bookOpen,
                          color: ResearchDesign.teal,
                          onTap: () => context.go('/library'))
                    ]);
                  }),
                const SizedBox(height: 14),
                if (!mentor) const LabTardinessCard(),
                if (!mentor)
                  Row(children: [
                    Expanded(
                        child: Text(mentor ? '学生培养状态' : '当前科研任务',
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w700))),
                    TextButton(
                        onPressed: () => context.go('/work'),
                        child: Text(mentor ? '查看工作' : '全部任务'))
                  ]),
                if (!mentor) const TaskList(limit: 3),
                if (!mentor && dashboard.valueOrNull != null)
                  for (final risk in readableRisks(dashboard.valueOrNull!))
                    Card(
                        child: ListTile(
                            leading: const ResearchIcon(Icons.schedule_outlined,
                                color: ResearchDesign.orange),
                            title: Text(risk['title'].toString()),
                            subtitle: const Text('已超过截止时间，请检查进展'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: risk['task_id'] is! String
                                ? null
                                : () => perform(context, () async {
                                      final task = await ref
                                          .read(apiClientProvider)
                                          .get('/tasks/${risk['task_id']}');
                                      ref
                                          .read(selectedTaskProvider.notifier)
                                          .state = ResearchTask.fromJson(task);
                                      if (context.mounted) {
                                        context.push(
                                            '/tasks/${Uri.encodeComponent(risk['task_id'].toString())}');
                                      }
                                    }))),
              ] else ...[
                const SizedBox(height: 12),
                const MentorConnectionCard()
              ],
            ]));
  }

  String _counter(Map counters, String key) =>
      counters[key] is num ? counters[key].toString() : '—';
}

class _HeroMetric extends StatelessWidget {
  const _HeroMetric(this.label, this.value);
  final String label, value;
  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value,
            style: ResearchDesign.metricStyle.copyWith(color: Colors.white)),
        const SizedBox(height: 8),
        Text(label,
            style: const TextStyle(color: Color(0xFFDBD5FC), fontSize: 13)),
      ]);
}

class OverviewEntry extends StatelessWidget {
  const OverviewEntry(
      {required this.title,
      required this.value,
      required this.icon,
      required this.color,
      required this.onTap,
      super.key});
  final String title, value;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Card(
      child: InkWell(
          borderRadius: ResearchDesign.radius,
          onTap: onTap,
          child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                              color: color.withValues(alpha: .12),
                              borderRadius: BorderRadius.circular(6)),
                          child: Icon(icon, color: color, size: 17)),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text(title,
                              style: const TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.w600))),
                      Icon(Icons.chevron_right_rounded,
                          size: 16, color: color.withValues(alpha: .65)),
                    ]),
                    const SizedBox(height: 10),
                    Text(value,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w700)),
                  ]))));
}

class StudentList extends ConsumerWidget {
  const StudentList({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => RemoteView(
      value: ref.watch(studentsProvider),
      retry: () => ref.invalidate(studentsProvider),
      builder: (rows) => Column(children: [
            if (rows.isEmpty) _empty('暂无已绑定学生'),
            ...rows.map((s) => Card(
                child: ListTile(
                    title: Text(_text(s['display_name'])),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () {
                      ref.read(selectedStudentProvider.notifier).state =
                          _text(s['id']);
                      context.go('/work');
                    })))
          ]));
}

int _taskPriorityRank(TaskStatus status) => switch (status) {
      TaskStatus.blocked => 0,
      TaskStatus.inProgress || TaskStatus.todo || TaskStatus.submitted => 1,
      TaskStatus.completed => 2,
      TaskStatus.unsupported => 3,
    };

class TaskList extends ConsumerWidget {
  const TaskList({this.limit, this.compact = false, super.key});
  final bool compact;
  final int? limit;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    return RemoteView(
        value: ref.watch(tasksProvider),
        retry: () => ref.invalidate(tasksProvider),
        builder: (rawTasks) {
          final tasks = [...rawTasks]
            ..sort((a, b) =>
                _taskPriorityRank(a.status).compareTo(_taskPriorityRank(b.status)));
          if (compact && tasks.isNotEmpty) {
            final rows = tasks.take(limit ?? tasks.length).toList();
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Material(
                  color: ResearchDesign.surface,
                  shape: RoundedRectangleBorder(
                      borderRadius: ResearchDesign.radius,
                      side: const BorderSide(color: ResearchDesign.border)),
                  clipBehavior: Clip.antiAlias,
                  child: Column(children: [
                    for (var i = 0; i < rows.length; i++) ...[
                      if (i > 0) const Divider(height: 1),
                      ListTile(
                        minTileHeight: 80,
                        title: Row(
                          children: [
                            if (mentor &&
                                (rows[i].studentName?.isNotEmpty ?? false)) ...[
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: ResearchDesign.accentSoft,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  rows[i].studentName!,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: ResearchDesign.accent,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                            ],
                            Expanded(
                              child: Text(rows[i].title,
                                  maxLines: 2, overflow: TextOverflow.ellipsis),
                            ),
                          ],
                        ),
                        subtitle: Text(rows[i].dueLabel),
                        trailing: StatusPill(rows[i].status,
                            mentorReplied: rows[i].mentorRepliedUnread),
                        onTap: () {
                          ref.read(selectedTaskProvider.notifier).state =
                              rows[i];
                          context.push(
                              '/tasks/${Uri.encodeComponent(rows[i].id)}');
                        },
                      ),
                    ],
                  ])),
            );
          }
          return Column(children: [
            if (tasks.isEmpty) _empty('暂无任务'),
            ...tasks.take(limit ?? tasks.length).map((t) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TaskCard(
                    task: t,
                    onTap: () {
                      ref.read(selectedTaskProvider.notifier).state = t;
                      context.push('/tasks/${Uri.encodeComponent(t.id)}');
                    })))
          ]);
        });
  }
}

class WorkScreen extends ConsumerStatefulWidget {
  const WorkScreen({this.initialTab = 0, super.key});
  final int initialTab;
  @override
  ConsumerState<WorkScreen> createState() => _WorkScreenState();
}

class _WorkScreenState extends ConsumerState<WorkScreen> {
  int tab = 0;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    tab = widget.initialTab;
  }

  @override
  void didUpdateWidget(covariant WorkScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) tab = widget.initialTab;
  }

  @override
  Widget build(BuildContext context) {
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    if (ref.watch(sessionProvider).valueOrNull?.collaborationEnabled != true) {
      return ListView(
          padding: _pagePadding, children: const [MentorConnectionCard()]);
    }
    return RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(tasksProvider);
          ref.invalidate(reportsProvider);
          ref.invalidate(wordReportsProvider);
          ref.invalidate(progressCardsProvider);
          ref.invalidate(taskProvider);
          ref.invalidate(reportProvider);
          if (mentor) ref.invalidate(studentsProvider);
          ref.invalidate(dashboardProvider);
          await Future.wait([
            ref.read(tasksProvider.future),
            ref.read(reportsProvider.future),
          ]);
        },
        child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: _pagePadding,
            children: [
              SectionHeader(
                '任务、周报与科研进度',
                action: (!mentor && tab == 0)
                    ? FilledButton.tonalIcon(
                        key: const ValueKey('new-personal-task-btn'),
                        onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute(
                                builder: (_) => const PersonalTaskForm())),
                        icon: const Icon(Icons.add, size: 18),
                        label: const Text('新建个人任务'),
                      )
                    : null,
              ),
              const SizedBox(height: 16),
              if (mentor && MediaQuery.sizeOf(context).width < 840)
                const ResearchStudentSelector(),
              if (mentor && MediaQuery.sizeOf(context).width >= 840)
                Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Text(
                        ref.watch(selectedStudentProvider) == null
                            ? '当前视图：全部学生'
                            : '当前学生：${ref.watch(studentsProvider).valueOrNull?.where((s) => s['id'] == ref.watch(selectedStudentProvider)).map((s) => s['display_name']).firstOrNull ?? '全部学生'}',
                        style: const TextStyle(fontWeight: FontWeight.w600))),
              Builder(builder: (context) {
                final selectedStudent = ref.watch(selectedStudentProvider);
                final allStudentsView =
                    mentor && (selectedStudent == null || selectedStudent.isEmpty);
                final activeTab = (allStudentsView && tab == 2) ? 0 : tab;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SegmentedButton<int>(
                      segments: [
                        const ButtonSegment(value: 0, label: Text('任务')),
                        const ButtonSegment(value: 1, label: Text('周报')),
                        if (!allStudentsView)
                          const ButtonSegment(value: 2, label: Text('科研进度')),
                      ],
                      selected: {activeTab},
                      onSelectionChanged: (s) {
                        final nextTab = s.first;
                        setState(() => tab = nextTab);
                        final param = nextTab == 1
                            ? '?tab=reports'
                            : nextTab == 2
                                ? '?tab=progress'
                                : '';
                        context.go('/work$param');
                      },
                    ),
                    const SizedBox(height: 16),
                    if (activeTab == 0) ...[
                      if (ref.watch(tasksProvider).valueOrNull case final rows?
                          when rows.isNotEmpty)
                        WorkPulseSummaryStrip(
                          inProgress: rows
                              .where((t) =>
                                  t.status == TaskStatus.inProgress ||
                                  t.status == TaskStatus.todo ||
                                  t.status == TaskStatus.submitted)
                              .length,
                          todo: rows
                              .where((t) => t.status == TaskStatus.blocked)
                              .length,
                          submitted: 0,
                          completed: rows
                              .where((t) => t.status == TaskStatus.completed)
                              .length,
                        ),
                      if (!allStudentsView)
                        AiActionPanel(
                            title: mentor ? 'AI 调整安排' : 'AI 下一步',
                            kind: mentor ? 'risk_brief' : 'research_qa',
                            question: mentor
                                ? '请结合该学生当前任务进展、卡点与科研进度，说明哪些任务需优先指导或调整。'
                                : '对照我的任务和当前阶段目标，哪些任务需要优先完成？接下来具体怎么做？',
                            description: '',
                            action: '分析任务安排',
                            compact: true),
                      const TaskList(compact: true),
                    ],
                    if (activeTab == 1) ...[
                      WordReportHubCard(actions: [
                        if (!mentor)
                          OutlinedButton(
                              onPressed: busy
                                  ? null
                                  : () => perform(context, () async {
                                        setState(() => busy = true);
                                        try {
                                          final r = await ref
                                              .read(apiClientProvider)
                                              .write('/weekly-reports',
                                                  {'week_start': currentWeek()});
                                          ref.invalidate(reportsProvider);
                                          final rid = _text(r['id']);
                                          ref
                                              .read(selectedReportProvider
                                                  .notifier)
                                              .state = rid;
                                          if (context.mounted) {
                                            context.push(
                                                '/reports/${Uri.encodeComponent(rid)}');
                                          }
                                        } finally {
                                          if (mounted) {
                                            setState(() => busy = false);
                                          }
                                        }
                                      }),
                              child: const Text('在线填写')),
                      ]),
                      const Text('在线周报',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 8),
                      RemoteView(
                          value: ref.watch(reportsProvider),
                          retry: () => ref.invalidate(reportsProvider),
                          builder: (rawRows) {
                            List<Map<String, dynamic>> rows = rawRows;
                            if (allStudentsView) {
                              final now = DateTime.now();
                              final thisMonday =
                                  DateTime(now.year, now.month, now.day)
                                      .subtract(
                                          Duration(days: now.weekday - 1));
                              final lastMonday =
                                  thisMonday.subtract(const Duration(days: 7));
                              DateTime? parseWeek(Map<String, dynamic> r) =>
                                  DateTime.tryParse(
                                      r['week_start']?.toString() ?? '');
                              int bucketOf(Map<String, dynamic> r) {
                                if (r['status'] == 'submitted') return 0;
                                final wk = parseWeek(r);
                                if (wk != null && !wk.isBefore(thisMonday)) {
                                  return 1;
                                }
                                return 2;
                              }

                              rows = rawRows.where((r) {
                                final wk = parseWeek(r);
                                return wk == null || !wk.isBefore(lastMonday);
                              }).toList()
                                ..sort((a, b) {
                                  final ba = bucketOf(a);
                                  final bb = bucketOf(b);
                                  if (ba != bb) return ba.compareTo(bb);
                                  final ta = (a['submitted_at'] ??
                                          a['updated_at'] ??
                                          a['created_at'] ??
                                          '')
                                      .toString();
                                  final tb = (b['submitted_at'] ??
                                          b['updated_at'] ??
                                          b['created_at'] ??
                                          '')
                                      .toString();
                                  return tb.compareTo(ta);
                                });
                            }
                            return Column(children: [
                              if (rows.isEmpty) _empty('暂无在线周报'),
                              ...rows.map((r) {
                                final studentName =
                                    (r['student_name'] ?? '').toString().trim();
                                final isUnread = r['status'] == 'submitted';
                                final mentorRepliedUnread =
                                    !mentor && r['mentor_replied_unread'] == true;
                                return Card(
                                    child: ListTile(
                                        title: Row(
                                          children: [
                                            if (mentor &&
                                                studentName.isNotEmpty) ...[
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 2),
                                                decoration: BoxDecoration(
                                                  color:
                                                      ResearchDesign.accentSoft,
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  studentName,
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w700,
                                                    color:
                                                        ResearchDesign.accent,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                            ],
                                            Expanded(
                                              child: Text(
                                                  '${r['week_start']} 周报',
                                                  overflow:
                                                      TextOverflow.ellipsis),
                                            ),
                                          ],
                                        ),
                                        subtitle: Text(
                                            mentorRepliedUnread
                                                ? '导师已回复'
                                                : (const {
                                                      'draft': '草稿',
                                                      'submitted': '未读 · 待导师审阅',
                                                      'reviewed': '已阅',
                                                      'changes_requested': '需要修改'
                                                    }[r['status']] ??
                                                    '待处理'),
                                            style: mentorRepliedUnread
                                                ? const TextStyle(
                                                    color: Color(0xFFBE7A12),
                                                    fontWeight: FontWeight.w700)
                                                : isUnread
                                                    ? const TextStyle(
                                                        color: ResearchDesign
                                                            .danger,
                                                        fontWeight:
                                                            FontWeight.w600)
                                                    : null),
                                        trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            if (mentorRepliedUnread) ...[
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 3),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFBE7A12)
                                                      .withValues(alpha: 0.12),
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: const Text(
                                                  '导师已回复',
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w700,
                                                    color: Color(0xFFBE7A12),
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                            ],
                                            const Icon(Icons.chevron_right),
                                          ],
                                        ),
                                        onTap: () {
                                          final rid = _text(r['id']);
                                          ref
                                              .read(selectedReportProvider
                                                  .notifier)
                                              .state = rid;
                                          context.push(
                                              '/reports/${Uri.encodeComponent(rid)}');
                                        }));
                              })
                            ]);
                          }),
                    ],
                    if (activeTab == 2 && !allStudentsView)
                      const ResearchProgressTabView(),
                  ],
                );
              }),
            ]));
  }
}

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});
  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  static const categories = ['求职经验', '导师经验', '文献学习', '论文写作'];
  String search = '', category = '全部';
  bool busy = false;
  Future<void> upload() async {
    final session = ref.read(sessionProvider).valueOrNull!;
    bool sameUser() => mounted && ref.read(sessionProvider).valueOrNull?.authorizationKey == session.authorizationKey;
    if (session.memberships.isEmpty) throw const ApiFailure('请先加入实验室');
    final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'docx'],
        withData: kIsWeb);
    if (picked == null || !mounted || !sameUser()) return;
    final file = picked.files.single;
    if (file.size > 20 * 1024 * 1024) throw const ApiFailure('文件不能超过20 MiB');
    final title = TextEditingController(text: file.name);
    String selectedCategory = category == '全部' ? '文献学习' : category;
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (c) => StatefulBuilder(
            builder: (c, setLocal) => AlertDialog(
                    title: const Text('上传资料'),
                    content: SizedBox(
                        width: 480,
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          TextField(
                              controller: title,
                              decoration:
                                  const InputDecoration(labelText: '资料名称')),
                          const SizedBox(height: 16),
                          DropdownButtonFormField<String>(
                              initialValue: selectedCategory,
                              decoration:
                                  const InputDecoration(labelText: '分类'),
                              items: categories
                                  .map((v) => DropdownMenuItem(
                                      value: v, child: Text(v)))
                                  .toList(),
                              onChanged: (v) =>
                                  setLocal(() => selectedCategory = v!)),
                          const SizedBox(height: 12),
                          Text(file.name),
                        ])),
                    actions: [
                      TextButton(
                          onPressed: () => Navigator.pop(c, false),
                          child: const Text('取消')),
                      FilledButton(
                          onPressed: () => Navigator.pop(c, true),
                          child: const Text('上传'))
                    ])));
    final name = title.text.trim();
    title.dispose();
    if (confirmed != true || !sameUser()) return;
    if (name.isEmpty) throw const ApiFailure('请输入资料名称');
    setState(() => busy = true);
    try {
      final api = ref.read(apiClientProvider);
      final uploadId = const Uuid().v4();
      final multipart = await pickedMultipart(file);
      if (!sameUser()) return;
      final uploaded = await api.request('POST', '/files',
          key: uploadId,
          body: FormData.fromMap({
            'file': multipart,
            'purpose': 'paper',
            'lab_id': session.memberships.first['lab_id'],
            'client_upload_id': uploadId
          }));
      if (!sameUser()) return;
      await api.write('/papers', {
        'file_id': uploaded['file_id'],
        'title': name,
        'visibility': 'lab',
        'category': selectedCategory
      });
      if (sameUser()) ref.invalidate(papersProvider);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(sessionProvider).valueOrNull?.collaborationEnabled != true) {
      return ListView(padding: _pagePadding, children: const [MentorConnectionCard()]);
    }
    final session = ref.watch(sessionProvider).valueOrNull!;
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    return RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(papersProvider);
          await ref.read(papersProvider.future);
        },
        child: ListView(padding: _pagePadding, children: [
          Row(children: [
            Expanded(
                child: Text('资料',
                    style: Theme.of(context).textTheme.headlineSmall)),
            FilledButton.icon(
                onPressed: busy ? null : () => perform(context, upload),
                icon: const Icon(Icons.upload_file),
                label: Text(busy ? '上传中' : '上传资料'))
          ]),
          const SizedBox(height: 16),
          Wrap(
              spacing: 8,
              runSpacing: 8,
              children: ['全部', ...categories]
                  .map((v) => ChoiceChip(
                      label: Text(v),
                      selected: category == v,
                      onSelected: (_) => setState(() => category = v)))
                  .toList()),
          const SizedBox(height: 16),
          TextField(
              onChanged: (v) => setState(() => search = v),
              decoration: const InputDecoration(
                  hintText: '搜索资料名称或上传者', prefixIcon: Icon(Icons.search))),
          const SizedBox(height: 16),
          RemoteView(
              value: ref.watch(papersProvider),
              retry: () => ref.invalidate(papersProvider),
              builder: (rows) {
                final filtered = rows
                    .where((p) =>
                        (category == '全部' ||
                            (p['category'] ?? '文献学习') == category) &&
                        ('${p['title']} ${p['owner_name'] ?? ''}')
                            .toLowerCase()
                            .contains(search.trim().toLowerCase()))
                    .toList();
                return Card(
                    child: Column(children: [
                  if (filtered.isEmpty)
                    const Padding(
                        padding: EdgeInsets.all(24), child: Text('暂无匹配的资料')),
                  ...filtered.map((p) => _SharedResourceRow(
                      key: ValueKey(p['id']),
                      paper: p,
                      canDelete: p['owner_id'] == session.id || mentor))
                ]));
              }),
        ]));
  }
}

class _SharedResourceRow extends ConsumerStatefulWidget {
  const _SharedResourceRow(
      {super.key, required this.paper, required this.canDelete});
  final Map<String, dynamic> paper;
  final bool canDelete;
  @override
  ConsumerState<_SharedResourceRow> createState() => _SharedResourceRowState();
}

class _SharedResourceRowState extends ConsumerState<_SharedResourceRow> {
  String? content, error;
  bool loading = false;
  String? ingestStatus;
  Future<void> load() async {
    if ((content?.isNotEmpty ?? false) || loading) return;
    setState(() { loading = true; error = null; });
    try {
      final detail = await ref
          .read(apiClientProvider)
          .get('/papers/${widget.paper['id']}');
      if (mounted) setState(() { content = _text(detail['content']); ingestStatus = detail['ingest_status']?.toString(); });
    } catch (e) {
      if (mounted) setState(() => error = e.toString());
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> download() async {
    final api = ref.read(apiClientProvider);
    final r = await api.dio.get<List<int>>(
        '/files/${widget.paper['file_id']}/download',
        options: Options(responseType: ResponseType.bytes));
    final mime = r.headers.value('content-type') ?? 'application/octet-stream';
    final ext = mime.contains('pdf') ? '.pdf' : '.docx';
    final name = _text(widget.paper['title']);
    await saveDownloadedFile(
        r.data!, name.endsWith(ext) ? name : '$name$ext', mime);
  }

  Future<void> remove() async {
    final yes = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
                title: const Text('删除资料？'),
                content: Text(_text(widget.paper['title'])),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(c, false),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(c, true),
                      child: const Text('删除'))
                ]));
    if (yes != true) return;
    await ref.read(apiClientProvider).request(
        'DELETE', '/papers/${widget.paper['id']}',
        body: {'expected_version': widget.paper['version']});
    ref.invalidate(papersProvider);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.paper;
    return ExpansionTile(
        title: Text(_text(p['title'])),
        subtitle:
            Text('${p['owner_name'] ?? '上传者'} · ${p['category'] ?? '文献学习'}'),
        onExpansionChanged: (open) {
          if (open) load();
        },
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        children: [
          if (loading) const LinearProgressIndicator(),
          if (error != null)
            TextButton(
                onPressed: () => perform(context, load),
                child: const Text('加载失败，重试')),
          if (content != null)
            Align(
                alignment: Alignment.centerLeft,
                child: SelectableText(
                    content!.isEmpty ? '资料正在解析，稍后重新展开查看。' : content!)),
          const SizedBox(height: 12),
          Row(children: [
            TextButton.icon(
                onPressed: () => perform(context, download),
                icon: const Icon(Icons.download),
                label: const Text('下载')),
            if (widget.canDelete)
              TextButton.icon(
                  onPressed: () => perform(context, remove),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('删除'))
          ]),
          AiActionPanel(
              title: 'AI摘要',
              kind: 'paper_guide',
              paperId: _text(p['id']),
              action: 'AI摘要',
              description: '',
              question: '请用一段通俗易懂的中文概括这份资料主要讲了什么，不要使用复杂术语。',
              enabled: (ingestStatus ?? p['ingest_status']) == 'ready'),
        ]);
  }
}

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key});
  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  bool busy = false;
  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionProvider).valueOrNull;
    return ListView(padding: _pagePadding, children: [
      Text('我的', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 18),
      Card(
          child: ListTile(
              leading: const Icon(Icons.person),
              title: Text(session?.name ?? ''),
              subtitle: Text(session?.hasBusinessRole == true
                  ? session!.roles
                      .map((r) => r == 'mentor' ? '导师' : '学生')
                      .join('、')
                  : '尚未加入实验室'))),
      if (session != null && ref.watch(roleProvider) == UserRole.student) ...[
        const StudentAcademicProfileCard(),
        const MentorConnectionCard(),
      ],
      if (session != null && ref.watch(roleProvider) == UserRole.mentor)
        const MentorApplicationsCard(),
      if (session != null &&
          session.roles.contains('student') &&
          session.roles.contains('mentor'))
        SwitchListTile(
            value: ref.watch(roleProvider) == UserRole.mentor,
            onChanged: (v) {
              ref.read(selectedStudentProvider.notifier).state = null;
              ref.read(roleProvider.notifier).state =
                  v ? UserRole.mentor : UserRole.student;
            },
            title: const Text('导师视图')),
      const SizedBox(height: 18),
      OutlinedButton(
          onPressed: busy
              ? null
              : () async {
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('确认退出登录？'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('取消'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('退出'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed != true || !context.mounted) return;
                  await perform(context, () async {
                    setState(() => busy = true);
                    try {
                      await ref.read(sessionProvider.notifier).logout();
                      if (context.mounted) context.go('/login');
                    } finally {
                      if (mounted) setState(() => busy = false);
                    }
                  });
                },
          child: const Text('退出账号')),
    ]);
  }
}

class TaskDetailScreen extends ConsumerStatefulWidget {
  const TaskDetailScreen(
      {this.taskId, this.updateMaterials = false, super.key});
  final String? taskId;
  final bool updateMaterials;
  @override
  ConsumerState<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends ConsumerState<TaskDetailScreen> {
  bool busy = false;
  String? savedDifficulty;
  Future<void> Function()? _saveRecordFn;
  Future<void> Function()? _saveTaskPlanFn;
  String? _markedReadTaskId;

  Future<void> deleteTask(BuildContext context, ResearchTask task) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('确认删除该任务？'),
        content: Text('任务「${task.title}」删除后不可恢复。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('删除')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    setState(() => busy = true);
    try {
      await ref.read(apiClientProvider).write(
          '/tasks/${task.id}', {'expected_version': task.version},
          method: 'DELETE');
      ref.invalidate(tasksProvider);
      ref.invalidate(dashboardProvider);
      if (context.mounted) {
        showNotice(context, '任务已删除');
        safePopOrGo(context, '/work');
      }
    } catch (e) {
      if (context.mounted) showNotice(context, e.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> transition(ResearchTask task, String status,
      {String? comment, List<Map<String, dynamic>>? evidenceRefs}) async {
    setState(() => busy = true);
    try {
      await ref.read(apiClientProvider).write('/tasks/${task.id}/transition', {
        'expected_version': task.version,
        'to_status': status,
        if (comment != null) 'comment': comment,
        if (evidenceRefs != null) 'evidence_refs': evidenceRefs,
      });
      ref.invalidate(taskProvider);
      ref.invalidate(taskEventsProvider(task.id));
      ref.invalidate(tasksProvider);
      ref.invalidate(dashboardProvider);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> explainTransition(BuildContext context, ResearchTask task,
      String status, String title) async {
    final comment = await askText(context, title,
        lines: 5,
        description: status == 'blocked'
            ? '保存后，任务会标记为「遇到困难」，这段说明会留在沟通记录中。你还可以请 AI 帮你拆解下一步。'
            : null,
        hint: status == 'blocked' ? '例如：不清楚该收集哪些数据，已经看过任务要求，但不知道第一步做什么。' : null,
        confirmLabel: status == 'blocked' ? '保存困难说明' : '确认');
    if (comment == null || !context.mounted) return;
    await perform(context, () async {
      await transition(task, status, comment: comment);
      if (mounted && status == 'blocked') {
        setState(() => savedDifficulty = comment);
      }
      if (context.mounted && status == 'blocked') {
        showNotice(context, '已标记遇到困难，可在下方点击「开始分析」获取解决建议。');
      }
    });
  }

  Future<void> submitForReview(ResearchTask task) async {
    if (busy) return;
    if (task.stageId == null) return transition(task, 'submitted');
    setState(() => busy = true);
    try {
      final api = ref.read(apiClientProvider);
      final records =
          await api.list('/experiments', query: {'task_id': task.id});
      final refs = <Map<String, dynamic>>[];
      final titles = <String>[];
      for (final record in records) {
        if (record['status'] != 'confirmed' ||
            record['visibility'] == 'private') {
          continue;
        }
        final detail = await api.get('/experiments/${record['id']}');
        final results = detail['results']?.toString().trim() ?? '';
        if (detail['task_id'] != task.id ||
            detail['status'] != 'confirmed' ||
            detail['visibility'] == 'private' ||
            detail['source_id'] == null ||
            detail['source_revision'] == null ||
            results.isEmpty) {
          continue;
        }
        refs.add({
          'source_id': detail['source_id'],
          'source_revision': detail['source_revision'],
          'chunk_id': null,
          'locator': {'kind': 'record_field', 'field': 'results'},
          'quote': String.fromCharCodes(results.runes.take(240)),
        });
        titles.add(detail['purpose']?.toString() ?? '已确认实验记录');
      }
      if (!mounted) return;
      if (refs.isEmpty && task.type == '实验') {
        throw const ApiFailure('请先保存并确认这项任务的实验记录，选择向导师共享后再提交验收。');
      }
      if (refs.isNotEmpty) {
        final accepted = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
                  title: const Text('提交任务成果'),
                  content: SingleChildScrollView(
                      child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        const Text('这次会把下面的已确认记录提交给导师，作为验收依据。'),
                        const SizedBox(height: 12),
                        for (final title in titles)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(title)),
                      ])),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context, false),
                        child: const Text('再看看')),
                    FilledButton(
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('确认提交'))
                  ],
                ));
        if (accepted != true || !mounted) return;
      }
      await transition(task, 'submitted', evidenceRefs: refs);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.taskId ?? ref.watch(selectedTaskProvider)?.id;
    final difficultyEvents = id == null
        ? <Map<String, dynamic>>[]
        : [
            for (final event in ref.watch(taskEventsProvider(id)).valueOrNull ??
                <Map<String, dynamic>>[])
              if (event['to_status'] == 'blocked' && event['from_status'] != 'blocked' && event['comment'] != null)
                event,
          ]
      ..sort((a, b) => (b['created_at']?.toString() ?? '')
          .compareTo(a['created_at']?.toString() ?? ''));
    final difficulty = savedDifficulty ??
        (difficultyEvents.isEmpty
            ? ''
            : difficultyEvents.first['comment'].toString());
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    return Scaffold(
        appBar: AppBar(
          leading: buildBackLeading(context, '/work'),
          title: const Text('任务详情'),
        ),
        body: id == null
            ? _empty('请先选择任务')
            : SingleChildScrollView(
                padding: _pagePadding,
                child: RemoteView(
                    value: ref.watch(taskProvider(id)),
                    skipLoadingOnRefresh: false,
                    retry: () => ref.invalidate(taskProvider(id)),
                    builder: (task) {
                      if (!mentor && _markedReadTaskId != task.id) {
                        _markedReadTaskId = task.id;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (!mounted) return;
                          ref.invalidate(tasksProvider);
                          ref.invalidate(dashboardProvider);
                        });
                      }
                      return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TaskContentForm(
                                  task: task,
                                  difficulty: difficulty,
                                  onRegisterTaskSaver: (fn) =>
                                      _saveTaskPlanFn = fn,
                                  recordEditor: widget.updateMaterials
                                      ? const SizedBox.shrink()
                                      : ExperimentEditorScreen(
                                          key: ValueKey(task.id),
                                          taskId: task.id,
                                          stageId: task.stageId,
                                          studentId: mentor
                                              ? ref.watch(
                                                  selectedStudentProvider)
                                              : null,
                                          embedded: true,
                                          onRegisterSaver: (fn) =>
                                              _saveRecordFn = fn)),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 16),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Row(
                                      children: [
                                        TextButton.icon(
                                          style: TextButton.styleFrom(
                                              foregroundColor:
                                                  ResearchDesign.danger),
                                          onPressed: busy
                                              ? null
                                              : () => deleteTask(context, task),
                                          icon: const Icon(Icons.delete_outline,
                                              size: 18),
                                          label: const Text('删除任务'),
                                        ),
                                        const Spacer(),
                                        if (!mentor) ...[
                                          if (task.status ==
                                              TaskStatus.blocked) ...[
                                            OutlinedButton.icon(
                                              onPressed: busy
                                                  ? null
                                                  : () => perform(context,
                                                          () async {
                                                        await transition(task,
                                                            'in_progress');
                                                        if (context.mounted) {
                                                          showNotice(context,
                                                              '已解除困难，恢复为进行中');
                                                        }
                                                      }),
                                              icon: const Icon(
                                                  Icons.check_circle_outline,
                                                  size: 18),
                                              label: const Text('解除困难'),
                                            ),
                                            const SizedBox(width: 10),
                                          ] else if (task.status !=
                                              TaskStatus.completed) ...[
                                            OutlinedButton.icon(
                                              key: const ValueKey(
                                                  'task-difficulty-btn'),
                                              onPressed: busy
                                                  ? null
                                                  : () => explainTransition(
                                                      context,
                                                      task,
                                                      'blocked',
                                                      '遇到了什么困难？'),
                                              icon: const Icon(
                                                  Icons.help_outline,
                                                  size: 18),
                                              label: const Text('遇到困难'),
                                            ),
                                            const SizedBox(width: 10),
                                          ],
                                          FilledButton(
                                            key:
                                                const ValueKey('task-save-btn'),
                                            onPressed: busy
                                                ? null
                                                : () => perform(context,
                                                        () async {
                                                      if (_saveTaskPlanFn !=
                                                          null) {
                                                        await _saveTaskPlanFn!();
                                                      }
                                                      if (_saveRecordFn !=
                                                          null) {
                                                        await _saveRecordFn!();
                                                      }
                                                      if (task.status ==
                                                          TaskStatus.todo) {
                                                        final latest = await ref
                                                            .read(taskProvider(
                                                                    task.id)
                                                                .future);
                                                        await transition(latest,
                                                            'in_progress');
                                                      } else {
                                                        ref.invalidate(
                                                            taskProvider(
                                                                task.id));
                                                        ref.invalidate(
                                                            tasksProvider);
                                                      }
                                                      if (context.mounted) {
                                                        showNotice(
                                                            context, '任务进展已保存');
                                                      }
                                                    }),
                                            child: const Text('保存'),
                                          ),
                                        ],
                                      ],
                                    ),
                                    if (!mentor) ...[
                                      const SizedBox(height: 12),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: task.status ==
                                                TaskStatus.completed
                                            ? OutlinedButton.icon(
                                                key: const ValueKey(
                                                    'task-complete-toggle-btn'),
                                                onPressed: busy
                                                    ? null
                                                    : () => perform(context,
                                                            () async {
                                                          await transition(task,
                                                              'in_progress');
                                                          if (context.mounted) {
                                                            showNotice(context,
                                                                '已取消完成，恢复为进行中');
                                                          }
                                                        }),
                                                icon: const Icon(Icons.replay,
                                                    size: 18),
                                                label: const Text('取消完成'),
                                              )
                                            : FilledButton.tonalIcon(
                                                key: const ValueKey(
                                                    'task-complete-toggle-btn'),
                                                onPressed: busy
                                                    ? null
                                                    : () => perform(context,
                                                            () async {
                                                          if (_saveTaskPlanFn !=
                                                              null) {
                                                            await _saveTaskPlanFn!();
                                                          }
                                                          if (_saveRecordFn !=
                                                              null) {
                                                            await _saveRecordFn!();
                                                          }
                                                          final latest = await ref
                                                              .read(taskProvider(
                                                                      task.id)
                                                                  .future);
                                                          await transition(
                                                              latest,
                                                              'completed');
                                                          if (context.mounted) {
                                                            showNotice(context,
                                                                '任务已标记为完成');
                                                          }
                                                        }),
                                                icon: const Icon(
                                                    Icons.check_circle_outline,
                                                    size: 18),
                                                label: const Text('完成'),
                                              ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              if (!mentor)
                                AiActionPanel(
                                    title: task.status == TaskStatus.blocked
                                        ? 'AI 分析如何解决困难'
                                        : 'AI 分析下一步',
                                    kind: 'research_qa',
                                    taskId: task.id,
                                    stageId: task.stageId,
                                    question:
                                        '任务：${task.title}。目标：${task.description}。困难：$difficulty。请结合已保存的任务记录简明扼要给出接下来怎么做的建议。',
                                    description: '',
                                    action: '开始分析'),
                            ]);
                    })));
  }
}

class WeeklyReportScreen extends ConsumerStatefulWidget {
  const WeeklyReportScreen({this.reportId, super.key});
  final String? reportId;
  @override
  ConsumerState<WeeklyReportScreen> createState() => _WeeklyReportScreenState();
}

class _WeeklyReportScreenState extends ConsumerState<WeeklyReportScreen> {
  String? _markedReadReportId;

  @override
  Widget build(BuildContext context) {
    final id = widget.reportId ?? ref.watch(selectedReportProvider);
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    return Scaffold(
        appBar: AppBar(
          leading: buildBackLeading(context, '/work?tab=reports'),
          title: const Text('周报'),
        ),
        body: id == null
            ? _empty('请先选择周报')
            : SingleChildScrollView(
                padding: _pagePadding,
                child: RemoteView(
                    value: ref.watch(reportProvider(id)),
                    retry: () => ref.invalidate(reportProvider(id)),
                    builder: (r) {
                      if (!mentor && _markedReadReportId != id) {
                        _markedReadReportId = id;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (!mounted) return;
                          ref.invalidate(reportsProvider);
                        });
                      }
                      return WeeklyReportForm(key: ValueKey(id), report: r);
                    })));
  }
}

class AgentRunScreen extends ConsumerStatefulWidget {
  const AgentRunScreen({this.runId, super.key});
  final String? runId;
  @override
  ConsumerState<AgentRunScreen> createState() => _AgentRunScreenState();
}

class _AgentRunScreenState extends ConsumerState<AgentRunScreen>
    with WidgetsBindingObserver {
  Map<String, dynamic>? run;
  List<Map<String, dynamic>> events = [], proposals = [];
  Map<String, String> proposalTaskTitles = {};
  String? error;
  bool busy = false;
  Timer? timer;
  int pollEpoch = 0, accessEpoch = 0;
  Map<String, dynamic>? input;
  String? targetRunId;
  bool foreground = true, accessLost = false;
  bool materialsUpdated = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    input = ref.read(agentInputProvider);
    targetRunId = widget.runId;
    if (targetRunId != null) run = {'id': targetRunId};
    Future.microtask(start);
  }

  @override
  void dispose() {
    pollEpoch++;
    accessEpoch++;
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    timer?.cancel();
    pollEpoch++;
    if (foreground && targetRunId != null && !accessLost) poll();
  }

  void clearAccess() {
    materialsUpdated = false;
    timer?.cancel();
    pollEpoch++;
    accessEpoch++;
    setState(() {
      run = null;
      events = [];
      proposals = [];
      proposalTaskTitles = {};
      input = null;
      targetRunId = null;
      busy = false;
      accessLost = true;
      error = '登录或访问范围已改变，请重新打开运行历史';
    });
  }

  Future<void> start() async {
    if (busy || accessLost) return;
    final epoch = accessEpoch;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (targetRunId == null) {
        if (input == null) throw const ApiFailure('请从科研下一步、周报或资料页发起运行');
        final created =
            await ref.read(apiClientProvider).write('/agent-runs', input!);
        if (!mounted || epoch != accessEpoch) return;
        if (created['run_id'] is! String) {
          throw const ApiFailure('运行响应缺少 run_id');
        }
        targetRunId = created['run_id'];
        run = {'id': targetRunId, 'status': created['status']};
      }
      await poll();
    } catch (e) {
      if (mounted && epoch == accessEpoch) setState(() => error = e.toString());
    } finally {
      if (mounted && epoch == accessEpoch) setState(() => busy = false);
    }
  }

  Future<void> poll() async {
    if (targetRunId == null || !mounted || !foreground || accessLost) return;
    timer?.cancel();
    final epoch = pollEpoch;
    final id = targetRunId!;
    final api = ref.read(apiClientProvider);
    try {
      final latest = await api.get('/agent-runs/$id');
      if (!mounted || epoch != pollEpoch || id != targetRunId) return;
      await verifyReadableRunSources(api, latest['result']);
      if (!mounted || epoch != pollEpoch || id != targetRunId) return;
      final progress = await api.runEvents(id);
      if (!mounted || epoch != pollEpoch || id != targetRunId) return;
      final rows = await api.list('/proposals', query: {'run_id': id});
      if (!mounted || epoch != pollEpoch || id != targetRunId) return;
      final suggestions = <Map<String, dynamic>>[];
      for (final row in rows) {
        if (row['status'] == 'pending' || row['status'] == 'approved') {
          final detail = await api.get('/proposals/${row['id']}');
          if (!mounted || epoch != pollEpoch || id != targetRunId) return;
          suggestions.add({
            ...row,
            if (detail['proposal'] is Map)
              ...Map<String, dynamic>.from(detail['proposal']),
            'can_approve': detail['can_approve'] == true
          });
        } else {
          suggestions.add(row);
        }
      }
      if (!mounted || epoch != pollEpoch || id != targetRunId) return;
      await verifyReadableRunSources(api, suggestions);
      if (!mounted || epoch != pollEpoch || id != targetRunId) return;
      final titles = <String, String>{};
      void collectTaskIds(dynamic value) {
        if (value is Map) {
          if (value['task_id'] is String) titles[value['task_id']] = '';
          for (final nested in value.values) {
            collectTaskIds(nested);
          }
        } else if (value is List) {
          for (final nested in value) {
            collectTaskIds(nested);
          }
        }
      }

      for (final suggestion in suggestions) {
        collectTaskIds(suggestion['payload']);
      }
      for (final taskId in titles.keys.toList()) {
        final task = await api.get('/tasks/$taskId');
        if (!mounted || epoch != pollEpoch || id != targetRunId) return;
        final title = task['title'];
        if (title is! String || title.trim().isEmpty) {
          throw const ApiFailure('相关任务暂时无法读取，请重新加载后再确认建议。');
        }
        titles[taskId] = title;
      }
      setState(() {
        run = latest;
        events = progress;
        proposals = suggestions;
        proposalTaskTitles = titles;
        error = null;
      });
      if (['queued', 'running'].contains(latest['status'])) {
        timer = Timer(const Duration(seconds: 2), poll);
      }
    } catch (e) {
      if (mounted && epoch == pollEpoch && id == targetRunId) {
        setState(() {
          if (isAccessFailure(e)) {
            run = null;
            events = [];
            proposals = [];
          }
          error = e is ApiFailure && e.code == 'RUN_SOURCE_FORBIDDEN'
              ? e.message
              : e is ApiFailure && [403, 404].contains(e.status)
                  ? '运行不存在或无权访问，请返回运行历史'
                  : e.toString();
        });
      }
    }
  }

  Future<void> cancelRun() async {
    if (busy || run == null) return;
    timer?.cancel();
    pollEpoch++;
    final epoch = accessEpoch;
    setState(() => busy = true);
    try {
      final result = await ref.read(apiClientProvider).post(
          '/agent-runs/${run!['id']}/cancel',
          {'expected_version': run!['version']});
      if (mounted && epoch == accessEpoch) {
        setState(() {
          run = result;
          error = null;
        });
      }
    } finally {
      if (mounted && epoch == accessEpoch) {
        setState(() => busy = false);
        if (['queued', 'running'].contains(run?['status'])) await poll();
      }
    }
  }

  Future<void> retryRun() async {
    if (busy || !['failed', 'cancelled'].contains(run?['status'])) return;
    timer?.cancel();
    pollEpoch++;
    final epoch = accessEpoch;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final created = await ref
          .read(apiClientProvider)
          .write('/agent-runs/${run!['id']}/retry', {});
      if (created['run_id'] is! String) throw const ApiFailure('运行响应缺少 run_id');
      if (!mounted || epoch != accessEpoch) return;
      setState(() {
        targetRunId = created['run_id'];
        run = {'id': targetRunId, 'status': created['status']};
        events = [];
        proposals = [];
      });
      await poll();
    } finally {
      if (mounted && epoch == accessEpoch) setState(() => busy = false);
    }
  }

  Future<void> updateMaterials() async {
    if (busy || run == null) return;
    final epoch = accessEpoch;
    final subject = Map<String, dynamic>.from(run!['subject'] as Map);
    setState(() => busy = true);
    try {
      final api = ref.read(apiClientProvider);
      final taskId = subject['task_id'];
      final List<ResearchTask> tasks;
      if (taskId is String && taskId.isNotEmpty) {
        tasks = [ResearchTask.fromJson(await api.get('/tasks/$taskId'))];
      } else {
        tasks = (await api.list('/tasks', query: {
          'student_id': subject['student_id'],
          if (subject['stage_id'] != null) 'stage_id': subject['stage_id'],
        }))
            .map(ResearchTask.fromJson)
            .toList();
      }
      if (!mounted || epoch != accessEpoch) return;
      if (tasks.isEmpty) throw const ApiFailure('暂无可更新材料的任务，请先新建任务。');
      final task = tasks.length == 1
          ? tasks.first
          : await showDialog<ResearchTask>(
              context: context,
              builder: (c) =>
                  SimpleDialog(title: const Text('选择要更新材料的任务'), children: [
                    for (final task in tasks)
                      SimpleDialogOption(
                          onPressed: () => Navigator.pop(c, task),
                          child: Text(task.title))
                  ]));
      if (task == null || !mounted || epoch != accessEpoch) return;
      ref.read(selectedTaskProvider.notifier).state = task;
      final saved = await Navigator.of(context).push<bool>(MaterialPageRoute(
          builder: (_) => const TaskDetailScreen(updateMaterials: true)));
      if (!mounted || epoch != accessEpoch) return;
      if (saved == true) {
        ref.invalidate(tasksProvider);
        ref.invalidate(taskProvider(task.id));
        setState(() => materialsUpdated = true);
      }
    } finally {
      if (mounted && epoch == accessEpoch) setState(() => busy = false);
    }
  }

  Future<void> decide(Map<String, dynamic> p, bool approve) async {
    if (busy) return;
    final epoch = accessEpoch;
    final reason = approve ? null : await askText(context, '拒绝原因');
    if (!mounted || epoch != accessEpoch) return;
    if (!approve && reason == null) return;
    setState(() => busy = true);
    try {
      await ref.read(apiClientProvider).write(
          '/proposals/${p['id']}/${approve ? 'approve' : 'reject'}',
          {'expected_version': p['version'], if (!approve) 'reason': reason});
      if (!mounted || epoch != accessEpoch) return;
      ref.invalidate(reportsProvider);
      ref.invalidate(tasksProvider);
      if (approve) {
        ref.invalidate(reportProvider);
        ref.invalidate(taskProvider);
        ref.invalidate(dashboardProvider);
      }
      await poll();
    } finally {
      if (mounted && epoch == accessEpoch) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionProvider, (previous, next) {
      if (!next.isLoading &&
          previous?.valueOrNull?.authorizationKey !=
              next.valueOrNull?.authorizationKey) {
        clearAccess();
      }
    });
    ref.listen(roleProvider, (previous, next) {
      if (previous != next) clearAccess();
    });
    ref.listen(selectedStudentProvider, (previous, next) {
      if (previous != next && ref.read(roleProvider) == UserRole.mentor) {
        clearAccess();
      }
    });
    final subject = run?['subject'] is Map ? run!['subject'] as Map : null;
    final original = run?['input'] is Map ? run!['input'] as Map : null;
    final canReanalyse =
        subject?['student_id'] is String && original?['question'] is String;
    return Scaffold(
        appBar: AppBar(title: const Text('AI 分析与建议')),
        body: ListView(padding: _pagePadding, children: [
          Text(
              run?['status'] == null
                  ? (error != null
                      ? '运行未加载'
                      : targetRunId != null
                          ? '正在加载运行'
                          : '正在创建运行')
                  : '运行状态：${runStatusLabel(run!['status'])}',
              style: Theme.of(context).textTheme.headlineSmall),
          if (busy) const LinearProgressIndicator(),
          if (run?['status'] == 'queued')
            const Text('正在等待处理，可稍后从运行历史查看。若长时间未开始，请联系维护人员。'),
          if (['queued', 'running'].contains(run?['status']))
            OutlinedButton(
                onPressed: busy || run?['version'] == null
                    ? null
                    : () => perform(context, cancelRun),
                child: const Text('取消运行')),
          if (error != null) ...[
            Text(error!, style: const TextStyle(color: Colors.red)),
            TextButton(onPressed: busy ? null : start, child: const Text('重试'))
          ],
          if (['failed', 'cancelled'].contains(run?['status']))
            OutlinedButton(
                onPressed: busy ? null : () => perform(context, retryRun),
                child: const Text('重新运行')),
          if (events.isNotEmpty)
            ExpansionTile(
              title: const Text('查看处理过程'),
              initiallyExpanded: ['queued', 'running'].contains(run?['status']),
              children: [
                for (final event in events)
                  ListTile(
                      title:
                          Text(eventStepLabel(event['step'] ?? event['type'])),
                      subtitle: Text(eventStatusLabel(event['status'])))
              ],
            ),
          if (run?['result'] is Map) AgentResultCards(run!['result']),
          if (run?['status'] != null &&
              !['queued', 'running'].contains(run!['status'])) ...[
            if (canReanalyse) ...[
              OutlinedButton.icon(
                  onPressed:
                      busy ? null : () => perform(context, updateMaterials),
                  icon: const Icon(Icons.edit_note),
                  label: Text(materialsUpdated ? '继续更新' : '更新材料')),
              OutlinedButton(
                  onPressed: busy
                      ? null
                      : () {
                          final stage = subject?['stage_id'];
                          final paper = subject?['paper_id'];
                          context
                              .push(Uri(path: '/assistant', queryParameters: {
                            'question': original!['question'],
                            if (stage is String && stage.isNotEmpty)
                              'stage_id': stage,
                            if (paper is String && paper.isNotEmpty)
                              'paper_id': paper,
                          }).toString());
                        },
                  child: const Text('重新分析')),
            ] else
              Text(reanalysisHint(run!['kind'])),
          ],
          if (run?['error'] != null)
            Text(run!['error'] is Map
                ? _text(run!['error']['message'] ?? run!['error']['code'])
                : _text(run!['error'])),
          if (proposals.isNotEmpty) const SectionHeader('待确认行动'),
          for (final p in proposals)
            Card(
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(proposalActionLabel(p['action_type'])),
                          Text(_text(p['reason'])),
                          ProposalContent(p, taskTitles: proposalTaskTitles),
                          Text('状态：${proposalStatusLabel(p['status'])}'),
                          if (p['status'] == 'pending' &&
                              p['can_approve'] != true)
                            Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 8),
                                child: Text(
                                    ref.watch(roleProvider) ==
                                                UserRole.mentor &&
                                            p['action_type'] ==
                                                'reading_note.draft'
                                        ? '阅读笔记由学生本人确认。你可以先查看导读，和学生讨论这些内容。'
                                        : '这条建议目前不能确认，请核对当前账号和材料是否仍可使用。',
                                    style: const TextStyle(height: 1.6))),
                          if (p['status'] == 'pending')
                            Row(children: [
                              Expanded(
                                  child: OutlinedButton(
                                      onPressed: busy ||
                                              p['can_approve'] != true
                                          ? null
                                          : () => perform(
                                              context, () => decide(p, false)),
                                      child: const Text('拒绝'))),
                              const SizedBox(width: 8),
                              Expanded(
                                  child: FilledButton(
                                      onPressed: busy ||
                                              p['can_approve'] != true
                                          ? null
                                          : () => perform(
                                              context, () => decide(p, true)),
                                      child: const Text('确认应用')))
                            ])
                        ]))),
        ]));
  }
}
