import 'package:flutter/material.dart';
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
import 'guidance_page.dart';
import 'progress_page.dart';
import 'theses.dart';
import 'paper_reader.dart';
import 'research_followups.dart';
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
              path: '/papers/:id',
              builder: (context, state) =>
                  PaperReaderScreen(paperId: state.pathParameters['id']!)),
          GoRoute(
              path: '/theses',
              builder: (context, state) => const ThesesScreen()),
          GoRoute(
              path: '/theses/:id',
              builder: (context, state) =>
                  ThesisDetailScreen(thesisId: state.pathParameters['id']!)),
          GoRoute(
              path: '/progress',
              builder: (context, state) => const ProgressPage()),
          GoRoute(
              path: '/research-followups/:id',
              builder: (context, state) => ResearchFollowupDetailScreen(
                  id: state.pathParameters['id']!)),
          GoRoute(
              path: '/guidance',
              builder: (context, state) => const GuidancePage()),
          GoRoute(
              path: '/overview',
              builder: (context, state) => const OverviewScreen()),
          GoRoute(
              path: '/work',
              builder: (context, state) => WorkScreen(
                  initialTab:
                      state.uri.queryParameters['tab'] == 'reports' ? 1 : 0)),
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
              builder: (context, state) => const WeeklyReportScreen()),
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
              data: ResearchDesign.theme(desktop: desktop), child: child!),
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
    final index =
        location.startsWith('/theses') || location.startsWith('/papers')
            ? 2
            : [
                '/task',
                '/tasks',
                '/experiments',
                '/report',
                '/progress',
                '/guidance'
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
            onTap: () => context.go(paths[i]),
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
                          for (var i = 0; i < 4; i++) navigation(i),
                          const Divider(height: 32),
                          ListTile(
                              leading: const Icon(LucideIcons.flag, size: 20),
                              title: const Text('科研进度'),
                              selected: location == '/progress',
                              onTap: () => context.go('/progress')),
                          ListTile(
                              leading:
                                  const Icon(LucideIcons.fileText, size: 20),
                              title: const Text('论文档案'),
                              selected: location.startsWith('/theses'),
                              onTap: () => context.go('/theses')),
                        ])),
                        const Divider(height: 24),
                        ListTile(
                            key: const ValueKey('sidebar-account'),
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
      TaskStatus.todo => '待开始',
      TaskStatus.inProgress => '进行中',
      TaskStatus.blocked => '遇到困难',
      TaskStatus.submitted => '待验收',
      TaskStatus.completed => '已完成',
      TaskStatus.unsupported => '版本暂不支持',
    };

Color statusColor(TaskStatus status) => switch (status) {
      TaskStatus.completed => const Color(0xFF168568),
      TaskStatus.blocked => const Color(0xFFD45A3A),
      TaskStatus.submitted => const Color(0xFFBE7A12),
      _ => _accent,
    };
