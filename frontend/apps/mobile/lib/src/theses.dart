import 'notice.dart';
import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'file_transfer.dart';
import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';
import 'data.dart';
import 'models.dart';
import 'design_system.dart';
import 'agent_insights.dart';
import 'agent_result_cards.dart';
import 'governance_widgets.dart';
import 'ai_action.dart';

String? thesisScope(WidgetRef ref) {
  final session = ref.read(sessionProvider).valueOrNull;
  final role = ref.read(roleProvider);
  return collaborationScope(session, role, ref.read(selectedStudentProvider));
}

String ingestLabel(dynamic status) =>
    const {
      'ready': '材料已准备好',
      'queued': '等待解析',
      'parsing': '正在解析',
      'indexing': '正在整理',
      'failed': '解析失败，请重新上传'
    }[status] ??
    '等待解析';

class ThesesScreen extends ConsumerStatefulWidget {
  const ThesesScreen({super.key});
  @override
  ConsumerState<ThesesScreen> createState() => _ThesesScreenState();
}

class _ThesesScreenState extends ConsumerState<ThesesScreen> {
  List<Map<String, dynamic>> items = [];
  final title = TextEditingController();
  PlatformFile? firstFile;
  String? scope, error;
  bool busy = false;
  int epoch = 0;
  String? shownError;
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    if (error != null && error != shownError) {
      shownError = error;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showNotice(context, error ?? shownError!);
      });
    }
    if (error == null) shownError = null;
  }

  @override
  void dispose() {
    epoch++;
    title.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (busy || scope == null) return;
    final ticket = epoch;
    final requested = scope;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final rows = await ref
          .read(apiClientProvider)
          .list('/theses', query: {'student_id': requested!.split('|').last});
      if (mounted && ticket == epoch && requested == thesisScope(ref)) {
        setState(() => items = rows);
      }
    } catch (e) {
      if (mounted && ticket == epoch && requested == thesisScope(ref)) {
        setState(() {
          if (isAccessFailure(e)) {
            items = [];
            title.clear();
          }
          error = e.toString();
        });
      }
    } finally {
      if (mounted && ticket == epoch) setState(() => busy = false);
    }
  }

  Future<void> create() async {
    if (busy || scope == null || ref.read(roleProvider) != UserRole.student) {
      return;
    }
    if (title.text.trim().isEmpty) {
      setState(() => error = '请填写论文题目');
      return;
    }
    final memberships = ref
            .read(sessionProvider)
            .valueOrNull
            ?.memberships
            .whereType<Map>()
            .where((m) =>
                m['role'] == 'student' &&
                (m['status'] == null || m['status'] == 'active'))
            .toList() ??
        [];
    if (memberships.isEmpty) {
      setState(() => error = '请先加入实验室');
      return;
    }
    final ticket = epoch;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final saved = await ref.read(apiClientProvider).write('/theses',
          {'title': title.text.trim(), 'lab_id': memberships.first['lab_id']});
      if (!mounted || ticket != epoch || scope != thesisScope(ref)) return;
      if (firstFile != null) {
        try {
          final api = ref.read(apiClientProvider);
          final uploadKey = const Uuid().v4();
          final uploaded = await api.request('POST', '/files',
              key: uploadKey,
              body: FormData.fromMap({
                'file': await pickedMultipart(firstFile!),
                'purpose': 'paper',
                'lab_id': memberships.first['lab_id'],
                'client_upload_id': uploadKey
              }));
          if (!mounted || ticket != epoch || scope != thesisScope(ref)) return;
          await api.write('/theses/${saved['id']}/revisions', {
            'file_id': uploaded['file_id'],
            'change_summary': '上传第一版稿件',
            'expected_version': saved['version']
          });
          firstFile = null;
        } catch (e) {
          if (mounted) showNotice(context, '档案已创建，附件上传未完成，请在档案中重试：$e');
        }
      }
      if (!mounted || ticket != epoch || scope != thesisScope(ref)) return;
      title.clear();
      setState(() => busy = false);
      await context
          .push('/theses/${Uri.encodeComponent(saved['id'].toString())}');
      if (mounted && ticket == epoch) await load();
    } catch (e) {
      if (mounted && ticket == epoch) setState(() => error = e.toString());
    } finally {
      if (mounted && ticket == epoch) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(sessionProvider);
    ref.watch(roleProvider);
    ref.watch(selectedStudentProvider);
    final current = thesisScope(ref);
    if (current != scope) {
      epoch++;
      scope = current;
      items = [];
      title.clear();
      error = null;
      busy = false;
      if (scope != null) Future.microtask(load);
    }
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    final students = mentor
        ? ref.watch(studentsProvider).valueOrNull ?? []
        : <Map<String, dynamic>>[];
    final selected = ref.watch(selectedStudentProvider);
    return Scaffold(
        appBar: AppBar(title: const Text('论文档案')),
        body: RefreshIndicator(
            onRefresh: load,
            child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(20),
                children: [
                  if (mentor)
                    DropdownButtonFormField<String>(
                        key: ValueKey(selected),
                        isExpanded: true,
                        initialValue: students.any((s) => s['id'] == selected)
                            ? selected
                            : null,
                        decoration: const InputDecoration(labelText: '选择学生'),
                        items: students
                            .map((s) => DropdownMenuItem(
                                value: s['id'].toString(),
                                child: Text(
                                    s['display_name']?.toString() ?? '学生')))
                            .toList(),
                        onChanged: (v) => ref
                            .read(selectedStudentProvider.notifier)
                            .state = v),
                  if (scope == null) const ResearchEmpty('请登录并选择已绑定的学生。'),
                  if (scope != null && !mentor)
                    Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.icon(
                            onPressed: busy
                                ? null
                                : () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                        builder: (c) => StatefulBuilder(
                                            builder: (c, updateForm) =>
                                                Scaffold(
                                                    appBar: AppBar(
                                                        title: const Text(
                                                            '新建论文档案')),
                                                    body: Padding(
                                                        padding:
                                                            const EdgeInsets
                                                                .all(24),
                                                        child: Column(
                                                            crossAxisAlignment:
                                                                CrossAxisAlignment
                                                                    .stretch,
                                                            children: [
                                                              TextField(
                                                                  controller:
                                                                      title,
                                                                  maxLength:
                                                                      200,
                                                                  decoration: const InputDecoration(
                                                                      labelText:
                                                                          '论文题目')),
                                                              const SizedBox(
                                                                  height: 16),
                                                              OutlinedButton
                                                                  .icon(
                                                                      onPressed:
                                                                          () async {
                                                                        final picked = await FilePicker.pickFiles(
                                                                            type: FileType
                                                                                .custom,
                                                                            allowedExtensions: [
                                                                              'pdf',
                                                                              'docx'
                                                                            ],
                                                                            withData:
                                                                                kIsWeb);
                                                                        if (picked ==
                                                                                null ||
                                                                            !c.mounted) { return; }
                                                                        final file = picked
                                                                            .files
                                                                            .single;
                                                                        if (file.size >
                                                                            20 *
                                                                                1024 *
                                                                                1024) {
                                                                          showNotice(
                                                                              c,
                                                                              '附件不能超过 20 MiB');
                                                                          return;
                                                                        }
                                                                        updateForm(() =>
                                                                            firstFile =
                                                                                file);
                                                                      },
                                                                      icon: const Icon(
                                                                          Icons
                                                                              .attach_file),
                                                                      label: Text(
                                                                          firstFile?.name ??
                                                                              '上传附件（PDF / Word，可选）')),
                                                              const SizedBox(
                                                                  height: 16),
                                                              Align(
                                                                  alignment:
                                                                      Alignment
                                                                          .centerLeft,
                                                                  child:
                                                                      FilledButton(
                                                                          onPressed:
                                                                              () {
                                                                            if (title.text.trim().isEmpty) {
                                                                              showNotice(c, '请填写论文题目');
                                                                              return;
                                                                            }
                                                                            Navigator.pop(c);
                                                                            create();
                                                                          },
                                                                          child:
                                                                              const Text('创建档案'))),
                                                            ])))))),
                            icon: const Icon(Icons.add),
                            label: const Text('新建档案'))),
                  if (!busy && scope != null && items.isEmpty)
                    const ResearchEmpty('还没有论文档案。学生创建后，可发布第一版稿件。'),
                  for (final row in items)
                    Card(
                        child: ListTile(
                            leading: const ResearchIcon(Icons.article_outlined),
                            title: Text(row['title']?.toString() ?? '论文',
                                softWrap: true),
                            subtitle: Text(
                                '档案已建立 · ${beijingTime(row['created_at'])}'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () async {
                              await context.push(
                                  '/theses/${Uri.encodeComponent(row['id'].toString())}');
                              if (mounted) await load();
                            })),
                  if (busy) const LinearProgressIndicator(),
                  if (error != null) ...[
                    TextButton(
                        onPressed: busy ? null : load,
                        child: const Text('重新加载'))
                  ],
                ])));
  }
}

class ThesisDetailScreen extends ConsumerStatefulWidget {
  const ThesisDetailScreen({required this.thesisId, super.key});
  final String thesisId;
  @override
  ConsumerState<ThesisDetailScreen> createState() => _ThesisDetailScreenState();
}

class _ThesisDetailScreenState extends ConsumerState<ThesisDetailScreen> {
  Map<String, dynamic>? archive;
  final summary = TextEditingController(), feedback = TextEditingController();
  final summaryFocus = FocusNode();
  final summaryKey = GlobalKey();
  final feedbackDrafts = <String, String>{};
  PlatformFile? file;
  String? uploadedFileId, selectedRevision, error, initialScope;
  String decision = 'changes_requested';
  bool busy = false, accessLost = false, conflict = false;
  int epoch = 0;
  Timer? timer;
  String? shownError;
  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    if (error != null && error != shownError) {
      final message = error!;
      shownError = message;
      WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) showNotice(context, message); });
    }
    if (error == null) shownError = null;
  }
  @override
  void initState() {
    super.initState();
    initialScope = thesisScope(ref);
    Future.microtask(load);
  }

  @override
  void dispose() {
    epoch++;
    timer?.cancel();
    summary.dispose();
    summaryFocus.dispose();
    feedback.dispose();
    super.dispose();
  }

  bool valid(int ticket) =>
      mounted &&
      !accessLost &&
      ticket == epoch &&
      initialScope != null &&
      initialScope == thesisScope(ref);
  void clearAccess() {
    epoch++;
    timer?.cancel();
    setState(() {
      archive = null;
      file = null;
      uploadedFileId = null;
      selectedRevision = null;
      summary.clear();
      feedback.clear();
      feedbackDrafts.clear();
      busy = false;
      accessLost = true;
      error = '访问范围已改变，请返回论文档案重新选择。';
    });
  }

  List<Map<String, dynamic>> get revisions => objectRows(archive?['revisions']);
  void selectRevision(String id) => setState(() {
        if (selectedRevision != null) {
          feedbackDrafts[selectedRevision!] = feedback.text;
        }
        selectedRevision = id;
        decision = 'changes_requested';
        feedback.text = feedbackDrafts[id] ?? '';
        error = null;
      });
  Map<String, dynamic>? get revision {
    final rows = revisions.where((r) => r['id'] == selectedRevision);
    return rows.isEmpty ? null : rows.first;
  }

  Future<void> load() async {
    if (busy || accessLost || initialScope == null) return;
    timer?.cancel();
    final ticket = epoch;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final data =
          await ref.read(apiClientProvider).get('/theses/${widget.thesisId}');
      if (!valid(ticket)) return;
      if (data['student_id'] != initialScope!.split('|').last) {
        throw const ApiFailure('当前学生无权查看该档案', status: 403);
      }
      if (data['revisions'] is! List) throw const ApiFailure('稿件列表暂时无法读取');
      setState(() {
        archive = data;
        conflict = false;
        if (!revisions.any((r) => r['id'] == selectedRevision)) {
          selectedRevision =
              revisions.isEmpty ? null : revisions.first['id']?.toString();
        }
      });
      if (revisions.any((r) =>
          ['queued', 'parsing', 'indexing'].contains(r['ingest_status']))) {
        timer = Timer(const Duration(seconds: 4), load);
      }
    } catch (e) {
      if (valid(ticket)) {
        if (isAccessFailure(e)) {
          clearAccess();
          return;
        }
        setState(() {
          error = e.toString();
        });
      }
    } finally {
      if (valid(ticket)) setState(() => busy = false);
    }
  }

  Future<void> chooseFile() async {
    if (busy || accessLost) return;
    final ticket = epoch;
    final picked = await FilePicker.pickFiles(
        type: FileType.custom,
        withData: kIsWeb,
        allowedExtensions: ['pdf', 'docx']);
    if (!valid(ticket) || picked == null) return;
    final next = picked.files.single;
    if ((kIsWeb ? next.bytes == null : next.path == null) ||
        !['pdf', 'docx'].contains(next.extension?.toLowerCase())) {
      setState(() => error = '请选择可读取的 PDF 或 DOCX 文件');
      return;
    }
    if (next.size > 20 * 1024 * 1024) {
      setState(() => error = 'PDF / DOCX 文件不能超过 20 MiB');
      return;
    }
    setState(() {
      file = next;
      uploadedFileId = null;
      error = null;
    });
  }

  Future<void> publish() async {
    if (busy ||
        conflict ||
        archive == null ||
        accessLost ||
        ref.read(roleProvider) != UserRole.student) {
      return;
    }
    if (file == null || summary.text.trim().isEmpty) {
      setState(() => error = '请选择稿件并填写本次修改说明');
      return;
    }
    final ticket = epoch;
    final requestedVersion = archive!['version'];
    final change = summary.text.trim();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final api = ref.read(apiClientProvider);
      final selected = file!;
      if (uploadedFileId == null) {
        final digest = await pickedFileDigest(selected);
        if (!valid(ticket)) return;
        final slot =
            'thesis_upload_${Uri.encodeComponent('${api.dio.options.baseUrl}:$initialScope:${archive!['lab_id']}:$digest')}';
        const storage = SessionController.storage;
        final key = await storage.read(key: slot) ?? const Uuid().v4();
        await storage.write(key: slot, value: key);
        if (!valid(ticket)) return;
        final uploaded = await api.request('POST', '/files',
            key: key,
            body: FormData.fromMap({
              'file': await pickedMultipart(selected),
              'purpose': 'paper',
              'lab_id': archive!['lab_id'],
              'client_upload_id': key
            }));
        if (!valid(ticket)) return;
        if (uploaded['file_id'] is! String) {
          throw const ApiFailure('上传响应缺少文件信息，请重试');
        }
        uploadedFileId = uploaded['file_id'];
        await storage.delete(key: slot);
      }
      if (!valid(ticket)) return;
      final saved = await api.write('/theses/${widget.thesisId}/revisions', {
        'file_id': uploadedFileId,
        'change_summary': change,
        'expected_version': requestedVersion
      });
      if (!valid(ticket)) return;
      setState(() {
        selectedRevision = saved['id']?.toString();
        file = null;
        uploadedFileId = null;
        summary.clear();
        busy = false;
      });
      ref.invalidate(papersProvider);
      await load();
    } catch (e) {
      if (valid(ticket)) {
        if (isAccessFailure(e)) {
          clearAccess();
          return;
        }
        setState(() {
          conflict = e is ApiFailure && e.status == 409;
          error = conflict ? '档案已更新，填写内容已保留。请刷新最新稿件后再发布。' : '发布未完成，填写内容已保留：$e';
        });
      }
    } finally {
      if (valid(ticket)) setState(() => busy = false);
    }
  }

  Future<void> submitFeedback() async {
    if (busy ||
        accessLost ||
        revision == null ||
        ref.read(roleProvider) != UserRole.mentor) {
      return;
    }
    if (feedback.text.trim().isEmpty) {
      setState(() => error = '请写下具体修改意见或通过理由');
      return;
    }
    final ticket = epoch;
    final target = revision!['id'];
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ref.read(apiClientProvider).write(
          '/theses/${widget.thesisId}/revisions/$target/feedback',
          {'content': feedback.text.trim(), 'decision': decision});
      if (!valid(ticket)) return;
      setState(() {
        feedback.clear();
        busy = false;
      });
      await load();
    } catch (e) {
      if (valid(ticket)) {
        if (isAccessFailure(e)) {
          clearAccess();
          return;
        }
        setState(() => error = e is ApiFailure && e.status == 409
            ? '档案已更新，填写内容已保留。请刷新后再提交反馈。'
            : '反馈未提交，填写内容已保留：$e');
      }
    } finally {
      if (valid(ticket)) setState(() => busy = false);
    }
  }

  Future<void> download() async {
    if (busy || revision == null || accessLost) return;
    final ticket = epoch;
    final target = Map<String, dynamic>.from(revision!);
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final response = await ref.read(apiClientProvider).dio.get<List<int>>(
          '/theses/${widget.thesisId}/revisions/${target['id']}/download',
          options: Options(responseType: ResponseType.bytes));
      if (!valid(ticket)) return;
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty) {
        throw const ApiFailure('稿件暂时无法下载，请重试');
      }
      final extension =
          response.headers.value('content-type')?.contains('pdf') == true ||
                  bytes.take(4).join(',') == '37,80,68,70'
              ? 'pdf'
              : 'docx';
      if (!valid(ticket)) return;
      final safeId =
          target['id'].toString().replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      await saveDownloadedFile(
          bytes,
          'yanji_${safeId}_v${target['revision_number']}.$extension',
          extension == 'pdf'
              ? 'application/pdf'
              : 'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        ref.read(apiClientProvider).onSessionExpired?.call();
      }
      if (valid(ticket)) {
        if ([401, 403, 404].contains(e.response?.statusCode)) {
          clearAccess();
          return;
        }
        setState(() {
          error = '稿件下载失败，请检查访问权限后重试';
        });
      }
    } catch (e) {
      if (valid(ticket)) {
        if (isAccessFailure(e)) {
          clearAccess();
          return;
        }
        setState(() => error = '下载未完成：$e');
      }
    } finally {
      if (valid(ticket)) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionProvider, (previous, next) {
      if (!next.isLoading &&
          (next.valueOrNull?.authorizationKey !=
                  previous?.valueOrNull?.authorizationKey ||
              next.valueOrNull?.collaborationEnabled != true)) {
        clearAccess();
      }
    });
    ref.listen(selectedStudentProvider, (previous, next) {
      if (previous != next) clearAccess();
    });
    ref.listen(roleProvider, (previous, next) {
      if (previous != next) clearAccess();
    });
    final mentor = ref.watch(roleProvider) == UserRole.mentor;
    final selected = revision;
    return Scaffold(
        appBar: AppBar(title: const Text('论文详情'), actions: [
          IconButton(
              tooltip: '刷新稿件',
              onPressed: busy || accessLost ? null : load,
              icon: const Icon(Icons.refresh))
        ]),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          if (archive != null) ...[
            ResearchPanel(
                title: archive!['title']?.toString() ?? '论文',
                icon: Icons.article_outlined,
                child: Text('${revisions.length} 版稿件 · 每次发布都保留历史')),
            if (revisions.isEmpty)
              const ResearchEmpty('还没有稿件。发布第一版后，可查看历史记录和导师反馈。'),
            if (revisions.isNotEmpty) ...[
              if (selected != null) ...[
                ResearchPanel(
                    title: '正在查看第 ${selected['revision_number']} 稿',
                    icon: Icons.description_outlined,
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          LayoutBuilder(builder: (context, box) {
                            final selector = DropdownButtonFormField<String>(
                              key: ValueKey('current-$selectedRevision'),
                              initialValue: selectedRevision,
                              isExpanded: true,
                              decoration:
                                  const InputDecoration(labelText: '当前稿件'),
                              items: revisions
                                  .map((r) => DropdownMenuItem<String>(
                                      value: r['id'].toString(),
                                      child:
                                          Text('第 ${r['revision_number']} 稿')))
                                  .toList(),
                              onChanged: busy
                                  ? null
                                  : (id) {
                                      if (id != null) selectRevision(id);
                                    },
                            );
                            final actions = Wrap(
                                spacing: 12,
                                runSpacing: 8,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  OutlinedButton.icon(
                                      onPressed: busy ? null : download,
                                      icon: const Icon(Icons.download_outlined),
                                      label: const Text('下载 / 打开稿件')),
                                  AiActionPanel(
                                      key: ValueKey(
                                          'thesis-ai-$selectedRevision'),
                                      title: 'AI 修改建议',
                                      kind: 'research_qa',
                                      paperId: selected['paper_id']?.toString(),
                                      enabled: !busy &&
                                          selected['ingest_status'] ==
                                              'ready' &&
                                          selected['paper_id'] != null,
                                      compact: true,
                                      action: '分析这版稿件',
                                      question:
                                          '请对照这版论文与导师反馈，列出需要修改的内容、需要补充的材料和建议修改顺序。不要补造实验结果。'),
                                ]);
                            if (box.maxWidth < 860) {
                              return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    selector,
                                    const SizedBox(height: 16),
                                    actions
                                  ]);
                            }
                            return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: selector),
                                  const SizedBox(width: 16),
                                  actions
                                ]);
                          }),
                          const SizedBox(height: 16),
                          Text(ingestLabel(selected['ingest_status']),
                              style: TextStyle(
                                  color: selected['ingest_status'] == 'ready'
                                      ? ResearchDesign.accent
                                      : ResearchDesign.muted)),
                          if (selected['ingest_status'] != 'ready')
                            TextButton(
                                onPressed: busy ? null : load,
                                child: const Text('刷新材料状态')),
                          Text(selected['change_summary']?.toString() ?? ''),
                        ])),
                ResearchPanel(
                    title: '这版稿件的导师反馈',
                    icon: Icons.chat_bubble_outline,
                    color: ResearchDesign.teal,
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (objectRows(selected['feedback']).isEmpty)
                            const Text('暂时没有导师反馈。'),
                          for (final row in objectRows(selected['feedback']))
                            Container(
                                margin: const EdgeInsets.only(bottom: 12),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                    color: (row['decision'] == 'accepted'
                                            ? ResearchDesign.teal
                                            : ResearchDesign.orange)
                                        .withValues(alpha: .08),
                                    borderRadius: BorderRadius.circular(12)),
                                child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Text(
                                          '${row['mentor_name'] ?? '导师'} · ${row['decision'] == 'accepted' ? '通过' : '需要修改'}',
                                          style: const TextStyle(
                                              fontWeight: FontWeight.w700)),
                                      Text(row['content']?.toString() ?? ''),
                                      Text(beijingTime(row['created_at']),
                                          style: const TextStyle(
                                              color: ResearchDesign.muted,
                                              fontSize: 13))
                                    ])),
                          if (mentor) ...[
                            const Text('反馈只针对当前选中的稿件。'),
                            const SizedBox(height: 10),
                            DropdownButtonFormField<String>(
                                key: ValueKey(selectedRevision),
                                initialValue: decision,
                                isExpanded: true,
                                decoration:
                                    const InputDecoration(labelText: '审阅结论'),
                                items: const [
                                  DropdownMenuItem(
                                      value: 'changes_requested',
                                      child: Text('需要修改')),
                                  DropdownMenuItem(
                                      value: 'accepted', child: Text('通过'))
                                ],
                                onChanged: busy
                                    ? null
                                    : (v) => setState(() => decision = v!)),
                            const SizedBox(height: 12),
                            TextField(
                                key: const ValueKey('thesis-feedback'),
                                controller: feedback,
                                enabled: !busy,
                                minLines: 3,
                                maxLines: 6,
                                maxLength: 10000,
                                decoration: const InputDecoration(
                                    labelText: '具体意见',
                                    hintText: '指出要修改的位置、原因和期望的修改方式')),
                            FilledButton(
                                onPressed: busy ? null : submitFeedback,
                                child: const Text('提交导师反馈')),
                          ]
                        ]))
              ]
            ],
            if (!mentor)
              ResearchPanel(
                  key: summaryKey,
                  title: '发布新稿',
                  icon: Icons.upload_file_outlined,
                  color: ResearchDesign.blue,
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text('支持 PDF / DOCX，最大 20 MiB。请说明本次修改，便于导师逐版审阅。'),
                        OutlinedButton.icon(
                            onPressed: busy ? null : chooseFile,
                            icon: const Icon(Icons.attach_file),
                            label: const Text('选择稿件')),
                        if (file != null) Text(file!.name, softWrap: true),
                        const SizedBox(height: 12),
                        TextField(
                            key: const ValueKey('thesis-summary'),
                            focusNode: summaryFocus,
                            controller: summary,
                            enabled: !busy,
                            minLines: 3,
                            maxLines: 6,
                            maxLength: 5000,
                            decoration: const InputDecoration(
                                labelText: '本次修改说明',
                                hintText: '例如：补充抽样方法，修正图表，回应导师上一版意见')),
                        FilledButton(
                            onPressed: busy || conflict ? null : publish,
                            child: Text(busy ? '正在发布' : '上传并发布'))
                      ])),
            ExpansionTile(
                initiallyExpanded: MediaQuery.sizeOf(context).width < 840,
                title: const Text('历史稿件与更多工具'),
                children: [
                  ResearchPanel(
                      title: '历史稿件',
                      icon: Icons.history,
                      color: ResearchDesign.blue,
                      child: Column(children: [
                        for (final row in revisions)
                          ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: ResearchIcon(Icons.description_outlined,
                                  color: row['id'] == selectedRevision
                                      ? ResearchDesign.purple
                                      : ResearchDesign.blue),
                              title: Text(
                                  '第 ${row['revision_number']} 稿${row == revisions.first ? ' · 最新' : ''}'),
                              subtitle: Text(
                                  '${beijingTime(row['created_at'])}\n${row['change_summary'] ?? ''}'),
                              trailing: row['id'] == selectedRevision
                                  ? const Icon(Icons.check_circle,
                                      color: ResearchDesign.teal)
                                  : const Icon(Icons.chevron_right),
                              onTap: busy
                                  ? null
                                  : () => selectRevision(row['id'].toString()))
                      ])),
                  if (revisions.isNotEmpty)
                    ThesisFeedbackTrackerCard(revisions: revisions),
                  ResearchCharterCard(
                    thesisId: widget.thesisId,
                    isMentor: mentor,
                  ),
                  ThesisGovernanceActionsCard(
                    key: ValueKey('audit-$selectedRevision'),
                    thesisId: widget.thesisId,
                    revisionId: selectedRevision,
                    revisionNumber: selected?['revision_number'],
                    summaryIsExisting: mentor,
                    draftSummaryProvider: () => mentor
                        ? (selected?['change_summary']?.toString() ?? '')
                        : summary.text.trim(),
                    onMissingSummary: () {
                      summaryFocus.requestFocus();
                      final target = summaryKey.currentContext;
                      if (target != null) Scrollable.ensureVisible(target);
                    },
                  ),
                ]),
          ],
          if (busy) const LinearProgressIndicator(),
          if (error != null) ...[

            if (!accessLost)
              TextButton(
                  onPressed: busy ? null : load,
                  child: const Text('刷新最新稿件（保留填写内容）'))
          ],
          if (initialScope == null && !accessLost)
            const ResearchEmpty('请登录并选择已绑定的学生。'),
        ]));
  }
}
