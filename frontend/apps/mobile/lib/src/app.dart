import 'package:flutter/foundation.dart' show kIsWeb;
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
  final router = GoRouter(
    initialLocation: '/login',
    redirect: (context, state) {
      final signedIn = ref.read(sessionProvider).valueOrNull != null;
      final publicPage =
          ['/login', '/register'].contains(state.matchedLocation);
      if (!signedIn && !publicPage) return '/login';
      if (signedIn && state.matchedLocation == '/login') return '/overview';
      return null;
    },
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
          path: '/theses', builder: (context, state) => const ThesesScreen()),
      GoRoute(
          path: '/theses/:id',
          builder: (context, state) =>
              ThesisDetailScreen(thesisId: state.pathParameters['id']!)),
      GoRoute(
          path: '/progress', builder: (context, state) => const ProgressPage()),
      GoRoute(
          path: '/research-followups/:id',
          builder: (context, state) =>
              ResearchFollowupDetailScreen(id: state.pathParameters['id']!)),
      GoRoute(
          path: '/guidance', builder: (context, state) => const GuidancePage()),
      GoRoute(path: '/login', builder: (context, state) => const LoginScreen()),
      GoRoute(
          path: '/register',
          builder: (context, state) => const RegisterScreen()),
      ShellRoute(
        builder: (context, state, child) => AppShell(child: child),
        routes: [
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
        ],
      ),
      GoRoute(
          path: '/task', builder: (context, state) => const TaskDetailScreen()),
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
    final index = paths.indexOf(location).clamp(0, 4).toInt();
    const labels = ['总览', '工作', '资料', 'AI助教', '我的'];
    const icons = [
      LucideIcons.layoutDashboard,
      LucideIcons.listTodo,
      LucideIcons.bookOpen,
      LucideIcons.messageCircle,
      LucideIcons.userRound
    ];
    final width = MediaQuery.sizeOf(context).width;
    final useTopTabs = kIsWeb || width >= 840;
    final session = ref.watch(sessionProvider).valueOrNull;
    final role = ref.watch(roleProvider);
    final content = SafeArea(
        top: !useTopTabs,
        child: Center(
            child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: useTopTabs ? 1120 : 1040),
                child: child)));
    return Scaffold(
      appBar: useTopTabs
          ? PreferredSize(
              preferredSize: const Size.fromHeight(62),
              child: Container(
                decoration: const BoxDecoration(
                  color: Colors.white,
                  border: Border(
                    bottom: BorderSide(color: ResearchDesign.border),
                  ),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: SafeArea(
                  bottom: false,
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: _accent,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(LucideIcons.sparkles,
                            color: Colors.white, size: 18),
                      ),
                      const SizedBox(width: 10),
                      const Text(
                        '研迹',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: ResearchDesign.ink,
                        ),
                      ),
                      if (width >= 1020) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: _accent.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            role == UserRole.mentor ? '导师端' : '学生端',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: _accent,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(width: 24),
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (var i = 0; i < labels.length; i++)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: InkWell(
                                    key: ValueKey('web-nav-${paths[i]}'),
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () => context.go(paths[i]),
                                    child: AnimatedContainer(
                                      duration:
                                          const Duration(milliseconds: 150),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14, vertical: 9),
                                      decoration: BoxDecoration(
                                        color: index == i
                                            ? _accent.withValues(alpha: 0.12)
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            icons[i],
                                            size: 17,
                                            color: index == i
                                                ? _accent
                                                : ResearchDesign.muted,
                                          ),
                                          const SizedBox(width: 7),
                                          Text(
                                            labels[i],
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: index == i
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                              color: index == i
                                                  ? _accent
                                                  : ResearchDesign.ink,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      if (session != null && width >= 960)
                        Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: Chip(
                            avatar: CircleAvatar(
                              backgroundColor: _accent.withValues(alpha: 0.14),
                              child: Text(
                                session.name.isEmpty
                                    ? '研'
                                    : session.name.substring(0, 1),
                                style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: _accent),
                              ),
                            ),
                            label: Text(
                              session.name,
                              style: const TextStyle(
                                  fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            )
          : null,
      body: content,
      bottomNavigationBar: useTopTabs
          ? null
          : DecoratedBox(
              decoration: const BoxDecoration(
                  border:
                      Border(top: BorderSide(color: ResearchDesign.border))),
              child: NavigationBar(
                selectedIndex: index,
                animationDuration: const Duration(milliseconds: 160),
                onDestinationSelected: (value) => context.go(paths[value]),
                destinations: [
                  for (var i = 0; i < labels.length; i++)
                    NavigationDestination(
                        icon: Icon(icons[i]), label: labels[i])
                ],
              )),
    );
  }
}

String statusLabel(TaskStatus status) => switch (status) {
      TaskStatus.todo => '待开始',
      TaskStatus.inProgress => '进行中',
      TaskStatus.blocked => '已阻塞',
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
