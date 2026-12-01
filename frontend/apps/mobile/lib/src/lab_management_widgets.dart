import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data.dart';
import 'design_system.dart';
import 'file_opener_stub.dart' if (dart.library.html) 'file_opener_web.dart';
import 'models.dart';

final tardinessProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  final session = ref.watch(sessionProvider).valueOrNull;
  ref.watch(roleProvider);
  if (session?.collaborationEnabled != true) return const {};
  return ref.read(apiClientProvider).get('/governance/tardiness');
});

final wordReportsProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  final session = ref.watch(sessionProvider).valueOrNull;
  ref.watch(roleProvider);
  if (session?.collaborationEnabled != true) return const {};
  return ref.read(apiClientProvider).get('/governance/word-reports');
});

/// 导师专属「实验室迟到标记与统计」+ 学生端个人迟到提醒展示
class LabTardinessCard extends ConsumerStatefulWidget {
  const LabTardinessCard({super.key});

  @override
  ConsumerState<LabTardinessCard> createState() => _LabTardinessCardState();
}

class _LabTardinessCardState extends ConsumerState<LabTardinessCard> {
  String _filterStudentId = 'all';

  Future<void> _openMarkDialog() async {
    final students = ref.read(studentsProvider).valueOrNull ?? [];
    if (students.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('当前暂无已绑定学生')));
      return;
    }
    String selectedSid = students.first['id'].toString();
    DateTime pickedDateTime = DateTime.now();
    final noteCtrl = TextEditingController();

    String fmt(DateTime dt) =>
        '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('标记实验室迟到'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: selectedSid,
                  decoration: const InputDecoration(labelText: '选择学生'),
                  items: [
                    for (final s in students)
                      DropdownMenuItem(
                        value: s['id'].toString(),
                        child: Text(s['display_name']?.toString() ??
                            s['username']?.toString() ??
                            '学生'),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) setS(() => selectedSid = v);
                  },
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: () async {
                    final d = await showDatePicker(
                      context: ctx,
                      initialDate: pickedDateTime,
                      firstDate: DateTime(2024),
                      lastDate: DateTime(2030),
                    );
                    if (d == null || !ctx.mounted) return;
                    final t = await showTimePicker(
                      context: ctx,
                      initialTime: TimeOfDay.fromDateTime(pickedDateTime),
                    );
                    if (t == null) return;
                    setS(() {
                      pickedDateTime =
                          DateTime(d.year, d.month, d.day, t.hour, t.minute);
                    });
                  },
                  icon: const Icon(Icons.schedule, size: 17),
                  label: Text('迟到时间：${fmt(pickedDateTime)}（点击修改）'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: noteCtrl,
                  decoration: const InputDecoration(
                    labelText: '备注说明（可选）',
                    hintText: '例如：上午 9:20 巡查未到工位',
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
              child: const Text('确认标记'),
            ),
          ],
        ),
      ),
    );

    if (ok == true) {
      try {
        await ref.read(apiClientProvider).post('/governance/tardiness', {
          'student_id': selectedSid,
          'occurred_at': fmt(pickedDateTime),
          'note': noteCtrl.text.trim(),
        });
        ref.invalidate(tardinessProvider);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('已记录迟到标记，并同步显示在学生个人页面')),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('标记失败：$e')));
        }
      }
    }
    Future<void>.delayed(const Duration(seconds: 1), noteCtrl.dispose);
  }

  @override
  Widget build(BuildContext context) {
    final isMentor = ref.watch(roleProvider) == UserRole.mentor;
    final asyncData = ref.watch(tardinessProvider);

    return Container(
      key: const ValueKey('lab-tardiness-card'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ResearchDesign.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const ResearchIcon(Icons.access_time_filled_rounded,
                  color: ResearchDesign.orange),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isMentor ? '实验室考勤与迟到统计' : '个人实验室考勤记录',
                      style: const TextStyle(
                          fontSize: 15.5, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      isMentor
                          ? '仅导师可标记，默认记录当前时间并同步到学生页面'
                          : '由导师巡查记录，便于回溯与自我提醒',
                      style: const TextStyle(
                          fontSize: 13, color: ResearchDesign.muted),
                    ),
                  ],
                ),
              ),
              if (isMentor)
                FilledButton.tonalIcon(
                  key: const ValueKey('mark-tardiness-btn'),
                  onPressed: _openMarkDialog,
                  icon: const Icon(Icons.add_alarm, size: 17),
                  label: const Text('标记迟到'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          asyncData.when(
            data: (data) {
              final total = (data['total_count'] as num?)?.toInt() ?? 0;
              final byStudent =
                  (data['by_student'] as List? ?? []).whereType<Map>().toList();
              final allItems =
                  (data['items'] as List? ?? []).whereType<Map>().toList();
              final items = (!isMentor || _filterStudentId == 'all')
                  ? allItems
                  : allItems
                      .where((e) =>
                          e['student_id']?.toString() == _filterStudentId)
                      .toList();

              if (total == 0) {
                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: ResearchDesign.teal.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    isMentor
                        ? '目前全组暂无迟到记录，发现迟到时点右上角「标记迟到」即可。'
                        : '保持得很棒，目前暂无实验室迟到记录。',
                    style: const TextStyle(
                        fontSize: 13, color: ResearchDesign.teal),
                  ),
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isMentor && byStudent.isNotEmpty) ...[
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text('全组汇总（$total 次）'),
                              selected: _filterStudentId == 'all',
                              onSelected: (_) =>
                                  setState(() => _filterStudentId = 'all'),
                            ),
                          ),
                          for (final s in byStudent)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(
                                    '${s['student_name']} · ${s['count']} 次'),
                                selected: _filterStudentId ==
                                    s['student_id']?.toString(),
                                onSelected: (_) => setState(() =>
                                    _filterStudentId =
                                        s['student_id']?.toString() ?? 'all'),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                  ] else if (!isMentor) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: ResearchDesign.orange.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '累计迟到提醒：$total 次（请按时到实验室推进科研）',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: ResearchDesign.orange,
                        ),
                      ),
                    ),
                  ],
                  for (final r in items.take(5))
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFFAF5),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color:
                                ResearchDesign.orange.withValues(alpha: 0.25)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.schedule,
                              size: 16, color: ResearchDesign.orange),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isMentor
                                      ? '${r['student_name']} · ${r['occurred_at']}'
                                      : '${r['occurred_at']}（${r['mentor_name']}标记）',
                                  style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700),
                                ),
                                if ((r['note']?.toString().trim() ?? '')
                                    .isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      r['note'].toString(),
                                      style: const TextStyle(
                                          fontSize: 13,
                                          color: ResearchDesign.muted),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
            loading: () => const LinearProgressIndicator(),
            error: (_, __) => const Text('考勤记录加载失败，请下拉刷新重试。',
                style: TextStyle(fontSize: 13, color: ResearchDesign.muted)),
          ),
        ],
      ),
    );
  }
}

/// Word (.docx) 周报一键上传自动提取 + 导师全组周报汇总筛选与一键打开/直接回复
class WordReportHubCard extends ConsumerStatefulWidget {
  const WordReportHubCard({this.actions = const [], super.key});
  final List<Widget> actions;

  @override
  ConsumerState<WordReportHubCard> createState() => _WordReportHubCardState();
}

class _WordReportHubCardState extends ConsumerState<WordReportHubCard> {
  bool uploading = false;
  String studentFilter = 'all';
  String statusFilter = 'all';

  Future<void> _uploadWordReport() async {
    if (uploading) return;
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['docx'],
      withData: true,
    );
    if (picked == null || picked.files.isEmpty) return;
    final file = picked.files.first;
    final bytes = file.bytes;
    if (bytes == null || bytes.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('无法读取文件内容，请重新选择 .docx 文件')));
      }
      return;
    }
    setState(() => uploading = true);
    try {
      await ref.read(apiClientProvider).post('/governance/word-reports', {
        'file_name': file.name,
        'content_base64': base64Encode(bytes),
      });
      ref.invalidate(wordReportsProvider);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已上传《${file.name}》并自动提取周报要点')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('上传失败：$e')));
      }
    } finally {
      if (mounted) setState(() => uploading = false);
    }
  }

  Future<void> _openWordFile(Map item) async {
    final authHeader = ref
            .read(apiClientProvider)
            .dio
            .options
            .headers['Authorization']
            ?.toString() ??
        '';
    final token = authHeader.replaceFirst(RegExp(r'^Bearer\s+'), '');
    final base = ref.read(serverAddressProvider).replaceAll(RegExp(r'/$'), '');
    final url = '$base/api/v1/governance/word-reports/${item['id']}/download';
    try {
      await openWordReportUrl(
        url,
        item['file_name']?.toString() ?? '周报.docx',
        token,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('打开 Word 失败：$e')));
      }
    }
  }

  Future<void> _replyReport(Map item) async {
    final ctrl =
        TextEditingController(text: item['mentor_reply']?.toString() ?? '');
    String status = 'reviewed';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text('回复 ${item['student_name']} 的周报'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  initialValue: status,
                  decoration: const InputDecoration(labelText: '审阅结论'),
                  items: const [
                    DropdownMenuItem(value: 'reviewed', child: Text('已阅通过')),
                    DropdownMenuItem(
                        value: 'changes_requested', child: Text('需补充修改')),
                  ],
                  onChanged: (v) => setS(() => status = v ?? 'reviewed'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: ctrl,
                  minLines: 3,
                  maxLines: 5,
                  decoration: const InputDecoration(
                    labelText: '导师回复意见',
                    hintText: '直接写明下一步要求或修改建议，发出后立即留档',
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
              child: const Text('发送回复'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      try {
        await ref
            .read(apiClientProvider)
            .post('/governance/word-reports/${item['id']}/reply', {
          'reply': ctrl.text.trim(),
          'status': status,
        });
        ref.invalidate(wordReportsProvider);
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(const SnackBar(content: Text('已发送回复并归档')));
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('回复失败：$e')));
        }
      }
    }
    Future<void>.delayed(const Duration(seconds: 1), ctrl.dispose);
  }

  @override
  Widget build(BuildContext context) {
    final isMentor = ref.watch(roleProvider) == UserRole.mentor;
    final asyncData = ref.watch(wordReportsProvider);

    return Container(
      key: const ValueKey('word-report-hub-card'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ResearchDesign.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const ResearchIcon(Icons.description_outlined,
                  color: ResearchDesign.purple),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '周报',
                      style: const TextStyle(
                          fontSize: 15.5, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      isMentor
                          ? '查看全组周报，可按学生和状态筛选。'
                          : '上传 .docx 文件，查看进展、计划和导师回复。',
                      style: const TextStyle(
                          fontSize: 13, color: ResearchDesign.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (!isMentor)
            LayoutBuilder(builder: (context, constraints) {
              final manual = Row(children: [
                Expanded(
                    child: FilledButton.icon(
                  key: const ValueKey('upload-word-report-btn'),
                  onPressed: uploading ? null : _uploadWordReport,
                  icon: uploading
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.upload_file, size: 17),
                  label: Text(uploading ? '提取中…' : '上传 Word'),
                )),
                if (widget.actions.isNotEmpty) ...[
                  const SizedBox(width: 12),
                  Expanded(child: widget.actions.first)
                ],
              ]);
              final ai = widget.actions.length > 1
                  ? widget.actions.last
                  : const SizedBox.shrink();
              return constraints.maxWidth >= 700
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                          Expanded(child: manual),
                          const SizedBox(width: 16),
                          Expanded(child: ai)
                        ])
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [manual, const SizedBox(height: 12), ai]);
            }),
          const SizedBox(height: 12),
          asyncData.when(
            data: (data) {
              final students =
                  (data['students'] as List? ?? []).whereType<Map>().toList();
              final allItems =
                  (data['items'] as List? ?? []).whereType<Map>().toList();
              final items = allItems.where((it) {
                if (isMentor &&
                    studentFilter != 'all' &&
                    it['student_id']?.toString() != studentFilter) {
                  return false;
                }
                if (statusFilter != 'all' &&
                    it['status']?.toString() != statusFilter) {
                  return false;
                }
                return true;
              }).toList();

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isMentor) ...[
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final (st, label) in const [
                          ('all', '全部状态'),
                          ('submitted', '待审阅'),
                          ('reviewed', '已阅'),
                          ('changes_requested', '需修改'),
                        ])
                          ChoiceChip(
                            label: Text(label,
                                style: const TextStyle(fontSize: 13)),
                            selected: statusFilter == st,
                            onSelected: (_) =>
                                setState(() => statusFilter = st),
                          ),
                        if (students.isNotEmpty)
                          SizedBox(
                            width: 150,
                            child: DropdownButtonFormField<String>(
                              initialValue: students.any((s) =>
                                      s['id']?.toString() == studentFilter)
                                  ? studentFilter
                                  : 'all',
                              isDense: true,
                              decoration: const InputDecoration(
                                contentPadding: EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                              ),
                              items: [
                                const DropdownMenuItem(
                                    value: 'all', child: Text('全部学生')),
                                for (final s in students)
                                  DropdownMenuItem(
                                    value: s['id'].toString(),
                                    child: Text(s['name']?.toString() ?? '学生'),
                                  ),
                              ],
                              onChanged: (v) =>
                                  setState(() => studentFilter = v ?? 'all'),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (items.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Text(
                        isMentor
                            ? '当前筛选下暂无 Word 周报。'
                            : '暂无 Word 周报，可上传 .docx 文件。',
                        style: const TextStyle(
                            fontSize: 13, color: ResearchDesign.muted),
                      ),
                    ),
                  for (final it in items)
                    ExpansionTile(
                        title: Text(
                            '${it['student_name'] ?? ''} · ${it['file_name'] ?? '周报'}'),
                        trailing: _WordStatusBadge(
                            it['status']?.toString() ?? 'submitted'),
                        children: [
                          Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFAF9FE),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: ResearchDesign.border),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        isMentor
                                            ? '${it['student_name']} · ${it['file_name']}'
                                            : '${it['file_name']}（${it['week_label']}）',
                                        style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700),
                                      ),
                                    ),
                                    _WordStatusBadge(it['status']?.toString() ??
                                        'submitted'),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  '本周进展：${it['extracted_done'] ?? ''}',
                                  style: const TextStyle(
                                      fontSize: 13, height: 1.45),
                                ),
                                if ((it['extracted_issues']?.toString() ?? '')
                                    .isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 3),
                                    child: Text(
                                      '问题/卡点：${it['extracted_issues']}',
                                      style: const TextStyle(
                                          fontSize: 13,
                                          color: ResearchDesign.muted,
                                          height: 1.4),
                                    ),
                                  ),
                                if ((it['extracted_next']?.toString() ?? '')
                                    .isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 3),
                                    child: Text(
                                      '下周计划：${it['extracted_next']}',
                                      style: const TextStyle(
                                          fontSize: 13,
                                          color: ResearchDesign.muted,
                                          height: 1.4),
                                    ),
                                  ),
                                if ((it['mentor_reply']?.toString().trim() ??
                                        '')
                                    .isNotEmpty)
                                  Container(
                                    width: double.infinity,
                                    margin: const EdgeInsets.only(top: 8),
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: ResearchDesign.teal
                                          .withValues(alpha: 0.08),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      '导师回复（${it['replied_by_name'] ?? '导师'}）：${it['mentor_reply']}',
                                      style: const TextStyle(
                                          fontSize: 13,
                                          color: ResearchDesign.teal,
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    OutlinedButton.icon(
                                      onPressed: () => _openWordFile(it),
                                      icon: const Icon(Icons.open_in_new,
                                          size: 15),
                                      label: const Text('打开 Word 原件'),
                                    ),
                                    if (isMentor)
                                      FilledButton.tonalIcon(
                                        onPressed: () => _replyReport(it),
                                        icon: const Icon(Icons.reply, size: 16),
                                        label: Text((it['mentor_reply']
                                                    ?.toString()
                                                    .trim()
                                                    .isNotEmpty ??
                                                false)
                                            ? '修改回复'
                                            : '直接回复'),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          )
                        ]),
                ],
              );
            },
            loading: () => const LinearProgressIndicator(),
            error: (_, __) => const Text('Word 周报汇总暂未加载，请下拉刷新重试。',
                style: TextStyle(fontSize: 13, color: ResearchDesign.muted)),
          ),
        ],
      ),
    );
  }
}

class _WordStatusBadge extends StatelessWidget {
  const _WordStatusBadge(this.status);
  final String status;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      'reviewed' => ('已阅', ResearchDesign.teal),
      'changes_requested' => ('需修改', ResearchDesign.orange),
      _ => ('待审阅', ResearchDesign.purple),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style:
            TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}
