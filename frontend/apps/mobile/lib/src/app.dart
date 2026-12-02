import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:lucide_flutter/lucide_flutter.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'data.dart';
import 'design_system.dart';
import 'models.dart';
import 'screens.dart';
import 'registration.dart';
import 'research_assistant.dart';
import 'research_followups.dart'
    show AiMentorScreen, ResearchFollowupDetailScreen;
import 'progress_cards_tab.dart';
import 'experiment_route.dart';

const _accent = ResearchDesign.accent;

final appStartupProvider = FutureProvider<void>((ref) async {
  await Future<void>.value();
  await ref.read(sessionProvider.notifier).restore();
});

final routerProvider = Provider<GoRouter>((ref) {
  GoRouter.optionURLReflectsImperativeAPIs = true;
  final router = GoRouter(
    initialLocation: '/login',
    errorBuilder: (context, state) => Scaffold(
        appBar: AppBar(title: const Text('暂时无法打开页面')),
        body: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('这个页面不存在或链接已失效。请返回工作区重新选择。'),
          const SizedBox(height: 16),
          FilledButton(
              onPressed: () => context.go('/overview'),
              child: const Text('返回总览')),
        ]))),
    redirect: (context, state) {
      final signedIn = ref.read(sessionProvider).valueOrNull != null;
      final publicPage =
          ['/login', '/register'].contains(state.matchedLocation);
      if (!signedIn && !publicPage) return '/login';
      if (signedIn && state.matchedLocation == '/login') return '/overview';
      return null;
    },
    routes: [
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      GoRoute(
          path: '/register',
          builder: (context, state) => const RegisterScreen()),
      ShellRoute(
        builder: (context, state, child) => AppShell(child: child),
        routes: [
          GoRoute(
              path: '/experiments',
              builder: (_, state) => ExperimentRecordRoute(
                  taskId: state.uri.queryParameters['task_id'],
                  search: state.uri.queryParameters['search'] ?? '')),
          GoRoute(
              path: '/progress',
              redirect: (_, __) => '/work?tab=progress'),
          GoRoute(
              path: '/research-followups/:id',
              builder: (context, state) => ResearchFollowupDetailScreen(
                  id: state.pathParameters['id']!)),
          GoRoute(
              path: '/overview',
              builder: (context, state) => const OverviewScreen()),
          GoRoute(
              path: '/work',
              builder: (context, state) {
                final tabParam = state.uri.queryParameters['tab'];
                final initialTab = tabParam == 'reports'
                    ? 1
                    : tabParam == 'progress'
                        ? 2
                        : 0;
                return WorkScreen(initialTab: initialTab);
              }),
          GoRoute(
              path: '/library',
              builder: (context, state) => const LibraryScreen()),
          GoRoute(
              path: '/profile',
              builder: (context, state) => const ProfileScreen()),
          GoRoute(
              path: '/ai-mentor',
              builder: (context, state) => const AiMentorScreen()),
          GoRoute(
              path: '/task',
              redirect: (context, state) {
                final id = ref.read(selectedTaskProvider)?.id;
                return id == null
                    ? '/work'
                    : '/tasks/${Uri.encodeComponent(id)}';
              },
              builder: (context, state) => const TaskDetailScreen()),
          GoRoute(
              path: '/tasks/:id',
              builder: (context, state) => TaskDetailScreen(
                  key: ValueKey('task-${state.pathParameters['id']}'),
                  taskId: state.pathParameters['id'])),
          GoRoute(
              path: '/task-draft',
              builder: (context, state) => const DraftTaskScreen()),
          GoRoute(
              path: '/report-draft',
              builder: (context, state) => const DraftWeeklyReportScreen()),
          GoRoute(
              path: '/word-reports/:id',
              builder: (context, state) => SingleWordReportReviewScreen(
                  reportId: state.pathParameters['id']!)),
          GoRoute(
              path: '/student-tasks/:studentId',
              builder: (context, state) => MentorStudentTasksScreen(
                  studentId: state.pathParameters['studentId']!)),
          GoRoute(
              path: '/agent',
              builder: (context, state) =>
                  AgentRunScreen(runId: state.uri.queryParameters['run_id'])),
          GoRoute(
              path: '/assistant',
              builder: (context, state) => ResearchAssistantScreen(
                  stageId: state.uri.queryParameters['stage_id'],
                  paperId: state.uri.queryParameters['paper_id'],
                  question: state.uri.queryParameters['question'])),
          GoRoute(
              path: '/agent-runs',
              builder: (context, state) => const AgentHistoryScreen()),
          GoRoute(
              path: '/report',
              builder: (context, state) => WeeklyReportScreen(
                  reportId: state.uri.queryParameters['id'])),
          GoRoute(
              path: '/reports/:id',
              builder: (context, state) => WeeklyReportScreen(
                  key: ValueKey('report-${state.pathParameters['id']}'),
                  reportId: state.pathParameters['id'])),
        ],
      ),
    ],
  );
  ref.listen(sessionProvider, (previous, next) {
    if (previous?.valueOrNull != null &&
        next.valueOrNull == null &&
        !next.isLoading) {
      router.go('/login');
    }
  });
  ref.onDispose(router.dispose);
  return router;
});

class YanjiApp extends ConsumerWidget {
  const YanjiApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final startup = ref.watch(appStartupProvider);
    if (startup.isLoading) {
      return MaterialApp(
        key: const ValueKey('session-loading'),
        debugShowCheckedModeBanner: false,
        theme: ResearchDesign.theme(),
        builder: (_, __) =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
      );
    }
    return MaterialApp.router(
      key: const ValueKey('session-ready'),
      debugShowCheckedModeBanner: false,
      title: '研迹',
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: ResearchDesign.theme(),
      builder: (context, child) {
        final media = MediaQuery.of(context);
        final desktop = media.size.width >= 840;
        return MediaQuery(
          data: media.copyWith(
              textScaler: TextScaler.linear(
                  media.textScaler.scale(1) * (desktop ? 1.15 : 1))),
          child: Theme(
              data: ResearchDesign.theme(desktop: desktop).copyWith(
                  pageTransitionsTheme: kIsWeb
                      ? PageTransitionsTheme(builders: {
                          for (final platform in TargetPlatform.values)
                            platform: const _InstantPageTransitions(),
                        })
                      : null),
              child: child!),
        );
      },
      routerConfig: ref.watch(routerProvider),
    );
  }
}

class AppShell extends ConsumerWidget {
  const AppShell({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final location = GoRouterState.of(context).uri.path;
    const paths = ['/overview', '/work', '/library', '/ai-mentor', '/profile'];
    const labels = ['总览', '工作', '资料', 'AI助教', '我的'];
    const icons = [
      LucideIcons.layoutDashboard,
      LucideIcons.listTodo,
      LucideIcons.bookOpen,
      LucideIcons.messageCircle,
      LucideIcons.userRound
    ];
            final index = location.startsWith('/papers')
                ? 2
                : [
                    '/work',
                    '/task',
                    '/tasks',
                    '/task-draft',
                    '/experiments',
                    '/report',
                    '/reports',
                    '/report-draft',
                    '/word-reports',
                    '/student-tasks',
                    '/progress',
                  ].any((p) => location == p || location.startsWith('$p/'))
                    ? 1
                    : location.startsWith('/agent') ||
                            location.startsWith('/assistant') ||
                            location.startsWith('/research-followups')
                        ? 3
                        : paths.indexOf(location).clamp(0, 4).toInt();
    final desktop = MediaQuery.sizeOf(context).width >= 840;
    final session = ref.watch(sessionProvider).valueOrNull;
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    final treeExpanded = ref.watch(mentorStudentTreeExpandedProvider);

    Widget navigation(int i) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: ListTile(
            key: ValueKey('web-nav-${paths[i]}'),
            selected: index == i &&
                !location.startsWith('/theses') &&
                location != '/progress',
            selectedTileColor: ResearchDesign.accentSoft,
            selectedColor: _accent,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            minTileHeight: 52,
            leading: Icon(icons[i], size: 21),
            title: Text(labels[i]),
            trailing: (i == 1 && mentor)
                ? Icon(
                    treeExpanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                  )
                : null,
            onTap: () {
              if (i == 1 && mentor) {
                if (index == 1) {
                  ref.read(mentorStudentTreeExpandedProvider.notifier).state =
                      !treeExpanded;
                } else {
                  ref.read(mentorStudentTreeExpandedProvider.notifier).state =
                      true;
                }
                ref.read(selectedStudentProvider.notifier).state = null;
                context.go('/work');
              } else {
                context.go(paths[i]);
              }
            },
          ),
        );

    return Scaffold(
      body: SafeArea(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (desktop)
            Container(
              key: const ValueKey('workspace-sidebar'),
              width: 240,
              decoration: const BoxDecoration(
                  color: ResearchDesign.surface,
                  border:
                      Border(right: BorderSide(color: ResearchDesign.border))),
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 16),
              child: Material(
                  color: ResearchDesign.surface,
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Padding(
                            padding: EdgeInsets.fromLTRB(12, 0, 12, 4),
                            child: Row(children: [
                              Icon(LucideIcons.bookOpen,
                                  color: _accent, size: 28),
                              SizedBox(width: 12),
                              Text('研迹',
                                  style: TextStyle(
                                      fontSize: 24,
                                      fontWeight: FontWeight.w700)),
                            ])),
                        Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 32),
                            child: Text(mentor ? '导师工作空间' : '科研工作空间',
                                style: const TextStyle(
                                    color: ResearchDesign.muted,
                                    fontSize: 13))),
                        Expanded(
                            child:
                                ListView(padding: EdgeInsets.zero, children: [
                          for (var i = 0; i < 4; i++) ...[
                            navigation(i),
                            if (i == 1 && mentor && index == 1 && treeExpanded)
                              const MentorStudentTree(),
                          ],
                        ])),
                        const Divider(height: 24),
                        ListTile(
                            key: const ValueKey('sidebar-account'),
                            selected: location == '/profile',
                            selectedTileColor: ResearchDesign.accentSoft,
                            selectedColor: _accent,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8)),
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 8),
                            leading: CircleAvatar(
                                backgroundColor: ResearchDesign.accentSoft,
                                foregroundColor: _accent,
                                child: Text(
                                    session?.name.characters.firstOrNull ??
                                        '研')),
                            title: Text(session?.name ?? '我的账号',
                                maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(mentor ? '导师 · 设置' : '学生 · 设置'),
                            trailing:
                                const Icon(LucideIcons.settings, size: 18),
                            onTap: () => context.go('/profile')),
                      ])),
            ),
          Expanded(child: child),
        ]),
      ),
      bottomNavigationBar: desktop
          ? null
          : NavigationBar(
              selectedIndex: index,
              onDestinationSelected: (value) => context.go(paths[value]),
              destinations: [
                for (var i = 0; i < labels.length; i++)
                  NavigationDestination(icon: Icon(icons[i]), label: labels[i])
              ],
            ),
    );
  }
}

String statusLabel(TaskStatus status) => switch (status) {
      TaskStatus.todo => '进行中',
      TaskStatus.inProgress => '进行中',
      TaskStatus.blocked => '遇到困难',
      TaskStatus.submitted => '进行中',
      TaskStatus.completed => '已完成',
      TaskStatus.unsupported => '版本暂不支持',
    };

Color statusColor(TaskStatus status) => switch (status) {
      TaskStatus.completed => const Color(0xFF168568),
      TaskStatus.blocked => const Color(0xFFD45A3A),
      TaskStatus.submitted => const Color(0xFFBE7A12),
      _ => _accent,
    };

class _InstantPageTransitions extends PageTransitionsBuilder {
  const _InstantPageTransitions();
  @override
  Widget buildTransitions<T>(
          PageRoute<T> route,
          BuildContext context,
          Animation<double> animation,
          Animation<double> secondaryAnimation,
          Widget child) =>
      child;
}

String studentDegree(Map<String, dynamic> student) {
  final value =
      (student['degree'] ?? student['education_level'] ?? '').toString();
  return switch (value) {
    'undergraduate' || 'bachelor' || '本科' || '本科生' => '本科生',
    'master' || '硕士' || '硕士生' || '研究生' => '研究生',
    _ => '未设置学历',
  };
}

String studentCohort(Map<String, dynamic> student) {
  final value =
      (student['enrollment_year'] ?? student['grade'] ?? '').toString();
  if (value.isEmpty) return '未设置年级';
  return value.endsWith('级')
      ? value
      : '${value.length == 4 ? value.substring(2) : value}级';
}

class MentorStudentTree extends ConsumerWidget {
  const MentorStudentTree({super.key});
  Future<void> editStudent(
      BuildContext context, WidgetRef ref, Map<String, dynamic> student) async {
    var degree = studentDegree(student) == '研究生' ? 'master' : 'undergraduate';
    var year = (student['enrollment_year'] ?? '').toString();
    final form = GlobalKey<FormState>();
    var saving = false;
    String? error;
    final saved = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
                  title: Text('${student['display_name'] ?? '学生'}的分组'),
                  content: SizedBox(
                      width: 360,
                      child: Form(
                          key: form,
                          child:
                              Column(mainAxisSize: MainAxisSize.min, children: [
                            DropdownButtonFormField<String>(
                                initialValue: degree,
                                decoration:
                                    const InputDecoration(labelText: '学历'),
                                items: const [
                                  DropdownMenuItem(
                                      value: 'undergraduate',
                                      child: Text('本科生')),
                                  DropdownMenuItem(
                                      value: 'master', child: Text('研究生'))
                                ],
                                onChanged: saving ? null : (v) => degree = v!),
                            const SizedBox(height: 16),
                            TextFormField(
                                initialValue: year,
                                onChanged: (value) => year = value,
                                enabled: !saving,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                    labelText: '入学年份', hintText: '例如 2024'),
                                validator: (value) {
                                  final n = int.tryParse(value ?? '');
                                  return n == null ||
                                          n < 1900 ||
                                          n > DateTime.now().year + 1
                                      ? '请输入有效的四位入学年份'
                                      : null;
                                }),
                            if (error != null)
                              Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: Text(error!,
                                      style: const TextStyle(
                                          color: ResearchDesign.red))),
                            if (saving) const LinearProgressIndicator(),
                          ]))),
                  actions: [
                    TextButton(
                        onPressed: saving
                            ? null
                            : () => Navigator.pop(dialogContext, false),
                        child: const Text('取消')),
                    FilledButton(
                        onPressed: saving
                            ? null
                            : () async {
                                if (!form.currentState!.validate()) return;
                                update(() {
                                  saving = true;
                                  error = null;
                                });
                                try {
                                  await ref.read(apiClientProvider).write(
                                      '/students/${student['id']}/profile',
                                      {
                                        'degree': degree,
                                        'enrollment_year': int.parse(year)
                                      },
                                      method: 'PATCH');
                                  if (dialogContext.mounted) {
                                    Navigator.pop(dialogContext, true);
                                  }
                                } catch (e) {
                                  if (context.mounted) {
                                    update(() {
                                      saving = false;
                                      error = e.toString();
                                    });
                                  }
                                }
                              },
                        child: const Text('保存'))
                  ],
                )));
    if (saved == true) ref.invalidate(studentsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final students = ref.watch(studentsProvider);
    final selected = ref.watch(selectedStudentProvider);
    return students.when(
      loading: () => const LinearProgressIndicator(),
      error: (_, __) => TextButton(
          onPressed: () => ref.invalidate(studentsProvider),
          child: const Text('重新加载学生')),
      data: (rows) {
        if (rows.isEmpty) {
          return const Padding(
              padding: EdgeInsets.all(12), child: Text('暂无学生'));
        }
        final degrees = ['本科生', '研究生', '未设置学历']
            .where((d) => rows.any((s) => studentDegree(s) == d));
        return Column(children: [
          for (final degree in degrees)
            ExpansionTile(
              key: PageStorageKey('degree-$degree'),
              initiallyExpanded: true,
              tilePadding: const EdgeInsets.symmetric(horizontal: 12),
              title: Text(degree, style: const TextStyle(fontSize: 14)),
              children: [
                for (final year
                    in rows
                        .where((s) => studentDegree(s) == degree)
                        .map(studentCohort)
                        .toSet()
                        .toList()
                      ..sort())
                  ExpansionTile(
                    key: PageStorageKey('$degree-$year'),
                    initiallyExpanded: true,
                    tilePadding: const EdgeInsets.only(left: 24, right: 8),
                    title: Text(year, style: const TextStyle(fontSize: 13)),
                    children: [
                      for (final student in rows.where((s) =>
                          studentDegree(s) == degree &&
                          studentCohort(s) == year)) ...[
                        Builder(builder: (context) {
                          final blockedIds = ref
                                  .watch(blockedStudentIdsProvider)
                                  .valueOrNull ??
                              const <String>{};
                          final hasDifficulty =
                              blockedIds.contains(student['id']?.toString());
                          return ListTile(
                            dense: true,
                            contentPadding:
                                const EdgeInsets.only(left: 28, right: 4),
                            selected: selected == student['id'],
                            selectedColor: ResearchDesign.accent,
                            title: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    (student['display_name'] ??
                                            student['name'] ??
                                            '学生')
                                        .toString(),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (hasDifficulty) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 5, vertical: 1),
                                    decoration: BoxDecoration(
                                      color: ResearchDesign.danger
                                          .withValues(alpha: 0.08),
                                      border: Border.all(
                                          color: ResearchDesign.danger,
                                          width: 1),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text(
                                      '遇到困难',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: ResearchDesign.danger,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            trailing: IconButton(
                                icon: const Icon(Icons.edit_outlined, size: 16),
                                tooltip: '修改学历和年级',
                                onPressed: () =>
                                    editStudent(context, ref, student)),
                            onTap: () {
                              ref.read(selectedStudentProvider.notifier).state =
                                  student['id'].toString();
                              final uri = GoRouterState.of(context).uri;
                              final tab = uri.queryParameters['tab'];
                              context.go(
                                  tab != null ? '/work?tab=$tab' : '/work');
                            },
                          );
                        }),
                      ],
                    ],
                  ),
              ],
            ),
        ]);
      },
    );
  }
}
