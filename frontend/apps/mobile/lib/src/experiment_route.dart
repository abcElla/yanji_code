import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'data.dart';
import 'models.dart';
import 'experiment_editor.dart';
import 'research_followups.dart' show ResearchStudentSelector;
import 'workflow_forms.dart' show buildBackLeading;

final experimentTaskContextProvider = FutureProvider.autoDispose
    .family<Map<String, dynamic>, String>((ref, id) async {
  final session = ref.watch(sessionProvider).valueOrNull;
  final role = ref.watch(roleProvider);
  final student = ref.watch(selectedStudentProvider);
  if (session?.collaborationEnabled != true) throw const ApiFailure('请先加入实验室');
  if (role == UserRole.mentor && student == null) {
    throw const ApiFailure('请先选择学生');
  }
  final task = await ref.watch(apiClientProvider).get('/tasks/$id');
  final expected = role == UserRole.mentor ? student : session!.id;
  if (task['student_id'] != expected) throw const ApiFailure('这项任务不属于当前学生');
  return task;
});

class ExperimentRecordRoute extends ConsumerStatefulWidget {
  const ExperimentRecordRoute({this.taskId, this.search = '', super.key});
  final String? taskId;
  final String search;
  @override
  ConsumerState<ExperimentRecordRoute> createState() =>
      _ExperimentRecordRouteState();
}

class _ExperimentRecordRouteState extends ConsumerState<ExperimentRecordRoute> {
  late String keyword = widget.search;
  @override
  Widget build(BuildContext context) {
    if (widget.taskId case final id? when id.isNotEmpty) {
      return ref.watch(experimentTaskContextProvider(id)).when(
            data: (task) => ExperimentEditorScreen(
                key: ValueKey('${task['id']}:${task['student_id']}'),
                taskId: id,
                studentId: task['student_id']?.toString(),
                stageId: task['stage_id']?.toString()),
            loading: () => Scaffold(
                appBar: AppBar(title: const Text('科研记录')),
                body: const Center(child: CircularProgressIndicator())),
            error: (error, _) => Scaffold(
                appBar: AppBar(title: const Text('科研记录')),
                body: Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(error.toString()),
                  TextButton(
                      onPressed: () =>
                          ref.invalidate(experimentTaskContextProvider(id)),
                      child: const Text('重试')),
                  TextButton(
                      onPressed: () => context.replace('/experiments'),
                      child: const Text('选择其他任务')),
                ]))),
          );
    }
    final tasks = ref.watch(tasksProvider);
    return Scaffold(
        appBar: AppBar(
          leading: buildBackLeading(context, '/work'),
          title: const Text('选择记录任务'),
        ),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          const ResearchStudentSelector(),
          TextFormField(
              key: ValueKey('exp-search-$keyword'),
              initialValue: keyword,
              decoration: const InputDecoration(
                  labelText: '搜索任务', prefixIcon: Icon(Icons.search)),
              onChanged: (value) => setState(() => keyword = value.trim())),
          const SizedBox(height: 12),
          tasks.when(
              data: (rows) {
                final matches = rows
                    .where((task) =>
                        keyword.isEmpty ||
                        '${task.title} ${task.description}'.contains(keyword))
                    .toList();
                return Column(children: [
                  if (matches.isEmpty) ...[
                    const Text('没有找到匹配的任务'),
                    if (keyword.isNotEmpty)
                      TextButton(
                          onPressed: () {
                            setState(() => keyword = '');
                            context.go('/experiments');
                          },
                          child: const Text('查看全部任务')),
                  ],
                  for (final task in matches)
                    ListTile(
                        title: Text(task.title),
                        subtitle: Text(task.type),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push(Uri(
                            path: '/experiments',
                            queryParameters: {'task_id': task.id}).toString())),
                ]);
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (error, _) => Column(children: [
                    Text(error.toString()),
                    TextButton(
                        onPressed: () => ref.invalidate(tasksProvider),
                        child: const Text('重试'))
                  ])),
        ]));
  }
}
