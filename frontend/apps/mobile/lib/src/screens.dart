import 'dart:async';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';
import 'data.dart';
import 'models.dart';
import 'widgets.dart';
import 'design_system.dart';
import 'reminder_presentation.dart';
import 'mentor_onboarding.dart';
import 'agent_result_cards.dart';
import 'experiment_editor.dart';

const _pagePadding = EdgeInsets.fromLTRB(20, 16, 20, 28);
String _text(dynamic value) => value?.toString() ?? '';
Widget _empty(String text) => Padding(
    padding: const EdgeInsets.all(24),
    child: Text(text, textAlign: TextAlign.center));

class RemoteView<T> extends StatelessWidget {
  const RemoteView(
      {required this.value,
      required this.retry,
      required this.builder,
      super.key});
  final AsyncValue<T> value;
  final VoidCallback retry;
  final Widget Function(T) builder;
  @override
  Widget build(BuildContext context) => value.when(
      data: builder,
      loading: () => const Padding(
          padding: EdgeInsets.all(30),
          child: Center(child: CircularProgressIndicator())),
      error: (e, _) => Column(children: [
            Padding(
                padding: const EdgeInsets.all(16), child: Text(e.toString())),
            TextButton(onPressed: retry, child: const Text('重试'))
          ]));
}

Future<void> perform(
    BuildContext context, Future<void> Function() action) async {
  try {
    await action();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }
}

Future<String?> askText(BuildContext context, String title,
    {String initial = '', int lines = 1}) async {
  final input = TextEditingController(text: initial);
  final value = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
              title: Text(title),
              content: TextField(
                  controller: input, maxLines: lines, autofocus: true),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c), child: const Text('取消')),
                FilledButton(
                    onPressed: () {
                      if (input.text.trim().isNotEmpty) {
                        Navigator.pop(c, input.text.trim());
                      }
                    },
                    child: const Text('确认'))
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
  String? error;
  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      await ref.read(sessionProvider.notifier).restore();
      if (mounted && ref.read(sessionProvider).valueOrNull != null) {
        context.go('/overview');
      }
    });
  }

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
                                  child: Icon(Icons.auto_stories_rounded,
                                      color: Color(0xFF6C4CF1), size: 58)),
                              const SizedBox(height: 26),
                              Text('欢迎回到研迹',
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineMedium
                                      ?.copyWith(fontWeight: FontWeight.w900)),
                              const SizedBox(height: 8),
                              const Text('把任务、记录和导师反馈连成一条可追溯的科研路径。'),
                              const SizedBox(height: 34),
                              TextField(
                                  controller: username,
                                  decoration: const InputDecoration(
                                      labelText: '账号',
                                      prefixIcon: Icon(Icons.person_outline))),
                              const SizedBox(height: 14),
                              TextField(
                                  controller: password,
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
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(const SnackBar(
                                                  content:
                                                      Text('注册成功，请使用新账号登录')));
                                        }
                                      },
                                child: const Text('注册账号'),
                              ),
                            ]))))));
  }
}

class OverviewScreen extends ConsumerWidget {
  const OverviewScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionProvider).valueOrNull;
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    if (session?.collaborationEnabled != true) {
      return ListView(padding: _pagePadding, children: [
        Text('你好，${session?.name ?? ''}',
            style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 18),
        const MentorConnectionCard(),
      ]);
    }
    return RefreshIndicator(
        onRefresh: () async {
          await ref.read(sessionProvider.notifier).loadMe();
          ref.invalidate(dashboardProvider);
          await ref.read(dashboardProvider.future);
        },
        child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: _pagePadding,
            children: [
              Row(children: [
                Expanded(
                    child: Text('你好，${session?.name ?? ''}',
                        style: Theme.of(context).textTheme.headlineSmall)),
                IconButton(
                    tooltip: '消息',
                    onPressed: () => showModalBottomSheet(
                        context: context,
                        builder: (_) => Consumer(
                            builder: (c, r, _) => SingleChildScrollView(
                                child: RemoteView(
                                    value: r.watch(notificationsProvider),
                                    retry: () =>
                                        r.invalidate(notificationsProvider),
                                    builder: (rows) => Column(children: [
                                          if (rows.isEmpty) _empty('暂无消息'),
                                          ...rows.map((n) => ListTile(
                                              title: Text(const {
                                                    'task_due': '任务到期提醒',
                                                    'task_reminder': '任务提醒',
                                                    'stage_review': '阶段审阅'
                                                  }[n['type']] ??
                                                  _text(n['type'])),
                                              subtitle: Text(
                                                  n['read_at'] == null
                                                      ? '未读'
                                                      : '已读'),
                                              onTap: () => perform(c, () async {
                                                    await r
                                                        .read(apiClientProvider)
                                                        .post(
                                                            '/notifications/${n['id']}/read');
                                                    r.invalidate(
                                                        notificationsProvider);
                                                  })))
                                        ]))))),
                    icon: const Icon(Icons.notifications_none))
              ]),
              const SizedBox(height: 18),
              RemoteView(
                  value: ref.watch(dashboardProvider),
                  retry: () => ref.invalidate(dashboardProvider),
                  builder: (d) {
                    final counters = d['counters'] as Map? ?? {};
                    return Column(children: [
                      SizedBox(
                          height: 128,
                          child: Row(children: [
                            Expanded(
                                child: MetricCard(
                                    label: mentor ? '绑定学生' : '任务总数',
                                    value: _text(counters[mentor
                                            ? 'students_total'
                                            : 'tasks_total'] ??
                                        0),
                                    icon: Icons.today_outlined,
                                    tint: const Color(0xFF6C4CF1))),
                            const SizedBox(width: 12),
                            Expanded(
                                child: MetricCard(
                                    label: '逾期任务',
                                    value:
                                        _text(counters['tasks_overdue'] ?? 0),
                                    icon: Icons.warning_amber,
                                    tint: const Color(0xFFD45A3A)))
                          ])),
                      for (final risk in readableRisks(d))
                        Card(
                            child: ListTile(
                                leading: const Icon(Icons.schedule_outlined,
                                    color: Color(0xFFD45A3A)),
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
                                                  .read(selectedTaskProvider
                                                      .notifier)
                                                  .state =
                                              ResearchTask.fromJson(task);
                                          if (context.mounted) {
                                            context.push('/task');
                                          }
                                        }))),
                    ]);
                  }),
              const SizedBox(height: 18),
              if (!mentor)
                FilledButton.icon(
                    onPressed: () {
                      ref.read(agentInputProvider.notifier).state = {
                        'kind': 'weekly_report',
                        'subject': {'student_id': session!.id},
                        'input': {'week_start': currentWeek()}
                      };
                      context.push('/agent');
                    },
                    icon: const Icon(Icons.auto_awesome),
                    label: const Text('生成本周周报')),
              const SizedBox(height: 22),
              Card(
                  child: ListTile(
                      leading: const Icon(Icons.flag_outlined),
                      title: const Text('科研进度'),
                      subtitle: const Text('查看阶段目标和需要完成的事项'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push('/progress'))),
              ResearchHero(
                  title: mentor ? '把握学生进展，安排下一步指导' : '理清当前进展，找到下一步',
                  description: mentor
                      ? '汇总学生的任务、周报和材料，帮你找到需要优先关注的问题。'
                      : '结合你的任务、文献和实验记录，帮你梳理还缺什么、接下来做什么。',
                  action: '科研下一步',
                  onTap: () => context.push('/assistant')),
              TextButton.icon(
                  onPressed: () => context.push('/agent-runs'),
                  icon: const Icon(Icons.history),
                  label: const Text('运行历史')),
              if (mentor) const MentorApplicationsCard(),
              if (mentor) const StudentList() else TaskList(limit: 3),
            ]));
  }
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

class TaskList extends ConsumerWidget {
  const TaskList({this.limit, super.key});
  final int? limit;
  @override
  Widget build(BuildContext context, WidgetRef ref) => RemoteView(
      value: ref.watch(tasksProvider),
      retry: () => ref.invalidate(tasksProvider),
      builder: (tasks) => Column(children: [
            if (tasks.isEmpty) _empty('暂无任务'),
            ...tasks.take(limit ?? tasks.length).map((t) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: TaskCard(
                    task: t,
                    onTap: () {
                      ref.read(selectedTaskProvider.notifier).state = t;
                      context.push('/task');
                    })))
          ]));
}

class WorkScreen extends ConsumerStatefulWidget {
  const WorkScreen({super.key});
  @override
  ConsumerState<WorkScreen> createState() => _WorkScreenState();
}

class _WorkScreenState extends ConsumerState<WorkScreen> {
  int tab = 0;
  bool busy = false;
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
              Text('工作', style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 18),
              if (mentor)
                RemoteView(
                    value: ref.watch(studentsProvider),
                    retry: () => ref.invalidate(studentsProvider),
                    builder: (rows) => DropdownButton<String>(
                        isExpanded: true,
                        value: rows.any((s) =>
                                s['id'] == ref.watch(selectedStudentProvider))
                            ? ref.watch(selectedStudentProvider)
                            : null,
                        hint: const Text('选择学生'),
                        items: rows
                            .map((s) => DropdownMenuItem(
                                value: _text(s['id']),
                                child: Text(_text(s['display_name']))))
                            .toList(),
                        onChanged: (id) => ref
                            .read(selectedStudentProvider.notifier)
                            .state = id)),
              SegmentedButton<int>(segments: const [
                ButtonSegment(value: 0, label: Text('任务')),
                ButtonSegment(value: 1, label: Text('周报'))
              ], selected: {
                tab
              }, onSelectionChanged: (s) => setState(() => tab = s.first)),
              const SizedBox(height: 18),
              if (tab == 0) ...[
                const TaskList(),
                if (!mentor)
                  OutlinedButton.icon(
                      onPressed: busy
                          ? null
                          : () => perform(context, () async {
                                final title = await askText(context, '新建个人任务');
                                if (title == null) return;
                                setState(() => busy = true);
                                try {
                                  await ref
                                      .read(apiClientProvider)
                                      .write('/tasks', {
                                    'student_id': ref
                                        .read(sessionProvider)
                                        .valueOrNull!
                                        .id,
                                    'title': title,
                                    'type': 'other'
                                  });
                                  ref.invalidate(tasksProvider);
                                  ref.invalidate(dashboardProvider);
                                } finally {
                                  if (mounted) setState(() => busy = false);
                                }
                              }),
                      icon: const Icon(Icons.add),
                      label: const Text('新建个人任务'))
              ],
              if (tab == 1) ...[
                RemoteView(
                    value: ref.watch(reportsProvider),
                    retry: () => ref.invalidate(reportsProvider),
                    builder: (rows) => Column(children: [
                          if (rows.isEmpty) _empty('暂无周报'),
                          ...rows.map((r) => Card(
                              child: ListTile(
                                  title: Text('${r['week_start']} 周报'),
                                  subtitle: Text(const {
                                        'draft': '草稿',
                                        'submitted': '待导师审阅',
                                        'reviewed': '已阅',
                                        'changes_requested': '需要修改'
                                      }[r['status']] ??
                                      '待处理'),
                                  trailing: const Icon(Icons.chevron_right),
                                  onTap: () {
                                    ref
                                        .read(selectedReportProvider.notifier)
                                        .state = _text(r['id']);
                                    context.push('/report');
                                  })))
                        ])),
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
                                  ref
                                      .read(selectedReportProvider.notifier)
                                      .state = _text(r['id']);
                                  if (context.mounted) context.push('/report');
                                } finally {
                                  if (mounted) setState(() => busy = false);
                                }
                              }),
                      child: const Text('新建本周周报'))
              ],
            ]));
  }
}

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});
  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  bool busy = false;
  String search = '';
  Future<void> upload() async {
    final memberships = ref.read(sessionProvider).valueOrNull!.memberships;
    if (memberships.isEmpty) throw const ApiFailure('需要先加入实验室才能导入文献');
    final selection = await FilePicker.pickFiles(
        type: FileType.custom, allowedExtensions: ['pdf', 'docx']);
    if (selection == null || !mounted) return;
    final file = selection.files.single;
    if (file.path == null) throw const ApiFailure('无法读取选中的文件');
    setState(() => busy = true);
    try {
      final api = ref.read(apiClientProvider);
      if (file.size > 20 * 1024 * 1024) {
        throw const ApiFailure('PDF/DOCX 文件不能超过 20 MiB');
      }
      final digest = await sha256.bind(File(file.path!).openRead()).first;
      final identity =
          '${api.dio.options.baseUrl}:${api.userScope}:${memberships.first['lab_id']}:$digest';
      final slot = 'upload_${Uri.encodeComponent(identity)}';
      const storage = SessionController.storage;
      final uploadId = await storage.read(key: slot) ?? const Uuid().v4();
      await storage.write(key: slot, value: uploadId);
      final uploaded = await api.request('POST', '/files',
          key: uploadId,
          body: FormData.fromMap({
            'file': await MultipartFile.fromFile(file.path!,
                filename: file.name,
                contentType: DioMediaType.parse(file.extension?.toLowerCase() ==
                        'pdf'
                    ? 'application/pdf'
                    : 'application/vnd.openxmlformats-officedocument.wordprocessingml.document')),
            'purpose': 'paper',
            'lab_id': memberships.first['lab_id'],
            'client_upload_id': uploadId
          }));
      final fileId = uploaded['file_id'];
      try {
        await api.write('/papers',
            {'file_id': fileId, 'title': file.name, 'visibility': 'private'});
      } on ApiFailure catch (e) {
        if (e.code != 'PAPER_EXISTS') rethrow;
        final papers = await api.list('/papers');
        if (!papers.any((paper) => paper['file_id'] == fileId)) rethrow;
      }
      await storage.delete(key: slot);
      ref.invalidate(papersProvider);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (ref.watch(sessionProvider).valueOrNull?.collaborationEnabled != true) {
      return ListView(
          padding: _pagePadding, children: const [MentorConnectionCard()]);
    }
    return RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(papersProvider);
          await ref.read(papersProvider.future);
        },
        child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: _pagePadding,
            children: [
              Row(children: [
                Expanded(
                    child: Text('资料',
                        style: Theme.of(context).textTheme.headlineSmall)),
                FilledButton.icon(
                    onPressed: busy ||
                            ref
                                    .watch(sessionProvider)
                                    .valueOrNull
                                    ?.collaborationEnabled !=
                                true
                        ? null
                        : () => perform(context, upload),
                    icon: const Icon(Icons.upload_file),
                    label: Text(busy ? '上传中' : '导入'))
              ]),
              const SizedBox(height: 18),
              TextField(
                  onChanged: (v) => setState(() => search = v),
                  decoration: const InputDecoration(
                      hintText: '搜索文献', prefixIcon: Icon(Icons.search))),
              const SizedBox(height: 18),
              RemoteView(
                  value: ref.watch(papersProvider),
                  retry: () => ref.invalidate(papersProvider),
                  builder: (rows) {
                    final filtered = rows
                        .where((p) => _text(p['title'])
                            .toLowerCase()
                            .contains(search.toLowerCase()))
                        .toList();
                    return Column(children: [
                      if (filtered.isEmpty) _empty('暂无匹配的资料'),
                      ...filtered.map((p) => Card(
                          child: Padding(
                              padding: const EdgeInsets.all(18),
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(_text(p['title']),
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold)),
                                    Text(
                                        const {
                                              'ready': '可以阅读',
                                              'queued': '正在准备',
                                              'parsing': '正在处理',
                                              'indexing': '正在整理',
                                              'failed': '处理失败，请重试'
                                            }[p['ingest_status']] ??
                                            '正在准备',
                                        style: TextStyle(
                                            color: p['ingest_status'] == 'ready'
                                                ? const Color(0xFF168568)
                                                : p['ingest_status'] == 'failed'
                                                    ? const Color(0xFFD45A3A)
                                                    : const Color(0xFF717180))),
                                    OutlinedButton.icon(
                                        onPressed: p['ingest_status'] !=
                                                    'ready' ||
                                                ref
                                                        .watch(sessionProvider)
                                                        .valueOrNull
                                                        ?.collaborationEnabled !=
                                                    true ||
                                                !ref
                                                    .watch(sessionProvider)
                                                    .valueOrNull!
                                                    .roles
                                                    .contains('student')
                                            ? null
                                            : () {
                                                ref
                                                    .read(agentInputProvider
                                                        .notifier)
                                                    .state = {
                                                  'kind': 'paper_guide',
                                                  'subject': {
                                                    'student_id': ref
                                                        .read(sessionProvider)
                                                        .valueOrNull!
                                                        .id,
                                                    'paper_id': p['id']
                                                  },
                                                  'input': {}
                                                };
                                                context.push('/agent');
                                              },
                                        icon: const Icon(Icons.auto_awesome),
                                        label: const Text('生成导读'))
                                  ]))))
                    ]);
                  }),
            ]));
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
      if (session != null && ref.watch(roleProvider) == UserRole.student)
        const MentorConnectionCard(),
      if (session != null && ref.watch(roleProvider) == UserRole.mentor)
        const MentorApplicationsCard(),
      if (session != null && ref.watch(roleProvider) == UserRole.mentor)
        Card(
            child: ListTile(
                leading: const Icon(Icons.school_outlined),
                title: const Text('科研指导'),
                subtitle: const Text('整理指导经验和阶段要求'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push('/guidance'))),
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
              : () => perform(context, () async {
                    setState(() => busy = true);
                    try {
                      await ref.read(sessionProvider.notifier).logout();
                      if (context.mounted) context.go('/login');
                    } finally {
                      if (mounted) setState(() => busy = false);
                    }
                  }),
          child: const Text('退出账号')),
    ]);
  }
}

class TaskDetailScreen extends ConsumerStatefulWidget {
  const TaskDetailScreen({super.key});
  @override
  ConsumerState<TaskDetailScreen> createState() => _TaskDetailScreenState();
}

class _TaskDetailScreenState extends ConsumerState<TaskDetailScreen> {
  bool busy = false;
  Future<void> transition(ResearchTask task, String status) async {
    setState(() => busy = true);
    try {
      await ref.read(apiClientProvider).write('/tasks/${task.id}/transition',
          {'expected_version': task.version, 'to_status': status});
      ref.invalidate(taskProvider(task.id));
      ref.invalidate(tasksProvider);
      ref.invalidate(dashboardProvider);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = ref.watch(selectedTaskProvider)?.id;
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    return Scaffold(
        appBar: AppBar(title: const Text('任务详情')),
        body: id == null
            ? _empty('请先选择任务')
            : SingleChildScrollView(
                padding: _pagePadding,
                child: RemoteView(
                    value: ref.watch(taskProvider(id)),
                    retry: () => ref.invalidate(taskProvider(id)),
                    builder: (task) => Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(task.title,
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall),
                              StatusPill(task.status),
                              Text('${task.type} · ${task.dueLabel}'),
                              const SizedBox(height: 18),
                              Text(task.description),
                              const SizedBox(height: 18),
                              const SectionHeader('验收标准'),
                              ...task.criteria
                                  .map((t) => ListTile(title: Text(t))),
                              if (task.blockingReason != null)
                                Text(task.blockingReason!),
                              if (!mentor &&
                                  [TaskStatus.todo, TaskStatus.blocked]
                                      .contains(task.status))
                                FilledButton(
                                    onPressed: busy
                                        ? null
                                        : () => perform(
                                            context,
                                            () => transition(
                                                task, 'in_progress')),
                                    child: Text(
                                        task.status == TaskStatus.blocked
                                            ? '恢复任务'
                                            : '开始任务')),
                              if (!mentor &&
                                  task.status == TaskStatus.inProgress)
                                FilledButton(
                                    onPressed: busy
                                        ? null
                                        : () => perform(
                                            context,
                                            () =>
                                                transition(task, 'submitted')),
                                    child: const Text('提交验收')),
                              if (!mentor &&
                                  task.stageId == null &&
                                  task.createdBy != null &&
                                  task.createdBy ==
                                      ref
                                          .watch(sessionProvider)
                                          .valueOrNull
                                          ?.id &&
                                  [
                                    TaskStatus.inProgress,
                                    TaskStatus.blocked,
                                    TaskStatus.submitted
                                  ].contains(task.status))
                                FilledButton(
                                  onPressed: busy
                                      ? null
                                      : () => perform(context,
                                          () => transition(task, 'completed')),
                                  child: const Text('完成个人任务'),
                                ),
                              if (mentor && task.status == TaskStatus.submitted)
                                FilledButton(
                                    onPressed: busy
                                        ? null
                                        : () => perform(
                                            context,
                                            () =>
                                                transition(task, 'completed')),
                                    child: const Text('验收通过')),
                              if (task.status != TaskStatus.unsupported)
                                OutlinedButton.icon(
                                    onPressed: busy
                                        ? null
                                        : () => Navigator.of(context).push(
                                            MaterialPageRoute(
                                                builder: (_) =>
                                                    ExperimentEditorScreen(
                                                        taskId: task.id,
                                                        studentId: ref.read(
                                                            selectedStudentProvider)))),
                                    icon: const Icon(Icons.science_outlined),
                                    label: Text(mentor ? '查看实验记录' : '记录实验')),
                            ]))));
  }
}

class WeeklyReportScreen extends ConsumerStatefulWidget {
  const WeeklyReportScreen({super.key});
  @override
  ConsumerState<WeeklyReportScreen> createState() => _WeeklyReportScreenState();
}

class _WeeklyReportScreenState extends ConsumerState<WeeklyReportScreen> {
  bool busy = false;
  Future<void> write(String id, Map<String, dynamic> body, String action,
      {String method = 'POST'}) async {
    setState(() => busy = true);
    try {
      await ref
          .read(apiClientProvider)
          .write('/weekly-reports/$id$action', body, method: method);
      ref.invalidate(reportProvider(id));
      ref.invalidate(reportsProvider);
      ref.invalidate(dashboardProvider);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = ref.watch(selectedReportProvider);
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    return Scaffold(
        appBar: AppBar(title: const Text('周报')),
        body: id == null
            ? _empty('请先选择周报')
            : SingleChildScrollView(
                padding: _pagePadding,
                child: RemoteView(
                    value: ref.watch(reportProvider(id)),
                    retry: () => ref.invalidate(reportProvider(id)),
                    builder: (r) => Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text('${r['week_start']} 周报',
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall),
                              Text('状态：${const {
                                    'draft': '草稿',
                                    'submitted': '待导师审阅',
                                    'reviewed': '已阅',
                                    'changes_requested': '需要修改'
                                  }[r['status']] ?? '待处理'}'),
                              const SizedBox(height: 18),
                              for (final section in const {
                                'done_items': '已完成',
                                'issues': '遇到的问题',
                                'next_plan': '下周计划',
                                'help_needed': '需要帮助'
                              }.entries) ...[
                                SectionHeader(section.value),
                                ...((r[section.key] as List?) ?? [])
                                    .map((item) => Card(
                                        child: Padding(
                                            padding: const EdgeInsets.all(16),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                Text(_text(item['text'])),
                                                if (!mentor &&
                                                    [
                                                      'draft',
                                                      'changes_requested'
                                                    ].contains(r['status']))
                                                  Align(
                                                      alignment:
                                                          Alignment.centerRight,
                                                      child: IconButton(
                                                        tooltip: '修改条目',
                                                        icon: const Icon(Icons
                                                            .edit_outlined),
                                                        onPressed: busy
                                                            ? null
                                                            : () =>
                                                                perform(context,
                                                                    () async {
                                                                  final text = await askText(
                                                                      context,
                                                                      '修改${section.value}',
                                                                      initial:
                                                                          _text(
                                                                              item['text']),
                                                                      lines: 3);
                                                                  if (text ==
                                                                      null) {
                                                                    return;
                                                                  }
                                                                  await write(
                                                                      id,
                                                                      reportItemPatch(
                                                                          r,
                                                                          section
                                                                              .key,
                                                                          text,
                                                                          itemId: _text(item[
                                                                              'id'])),
                                                                      '',
                                                                      method:
                                                                          'PATCH');
                                                                }),
                                                      )),
                                              ],
                                            )))),
                                if (!mentor &&
                                    ['draft', 'changes_requested']
                                        .contains(r['status']))
                                  TextButton(
                                      onPressed: busy
                                          ? null
                                          : () => perform(context, () async {
                                                final text = await askText(
                                                    context,
                                                    '添加${section.value}',
                                                    lines: 3);
                                                if (text == null) return;
                                                await write(
                                                    id,
                                                    reportItemPatch(
                                                        r, section.key, text),
                                                    '',
                                                    method: 'PATCH');
                                              }),
                                      child: const Text('添加条目')),
                              ],
                              if (!mentor && r['status'] == 'changes_requested')
                                const Text('周报已退回，请先修改并保存条目，再提交。'),
                              if (!mentor && r['status'] == 'draft')
                                FilledButton(
                                    onPressed: busy
                                        ? null
                                        : () => perform(
                                            context,
                                            () => write(
                                                id,
                                                {
                                                  'expected_version':
                                                      r['version']
                                                },
                                                '/submit')),
                                    child: const Text('提交周报')),
                              for (final review in r['reviews'] as List? ?? [])
                                Card(
                                    child: ListTile(
                                        title: Text(_text(review['body'])),
                                        subtitle: Text(const {
                                              'reviewed': '导师已阅',
                                              'changes_requested': '请补充修改'
                                            }[review['decision']] ??
                                            '导师反馈'))),
                              if (mentor && r['status'] == 'submitted') ...[
                                for (final decision in const {
                                  'reviewed': '发布反馈',
                                  'changes_requested': '要求修改'
                                }.entries)
                                  OutlinedButton(
                                      onPressed: busy
                                          ? null
                                          : () => perform(context, () async {
                                                final body = await askText(
                                                    context, decision.value,
                                                    lines: 4);
                                                if (body != null) {
                                                  await write(
                                                      id,
                                                      {
                                                        'expected_version':
                                                            r['version'],
                                                        'report_revision':
                                                            r['revision'],
                                                        'decision':
                                                            decision.key,
                                                        'body': body
                                                      },
                                                      '/reviews');
                                                }
                                              }),
                                      child: Text(decision.value)),
                              ],
                            ]))));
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
          if (e is ApiFailure && [401, 403, 404].contains(e.status)) {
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
          previous?.valueOrNull?.id != next.valueOrNull?.id) {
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
              run == null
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
          if (run != null &&
              !['queued', 'running'].contains(run!['status'])) ...[
            if (canReanalyse)
              OutlinedButton(
                  onPressed: busy
                      ? null
                      : () {
                          final stage = subject?['stage_id'];
                          context
                              .push(Uri(path: '/assistant', queryParameters: {
                            'question': original!['question'],
                            if (stage is String && stage.isNotEmpty)
                              'stage_id': stage
                          }).toString());
                        },
                  child: const Text('更新材料后重新分析'))
            else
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
