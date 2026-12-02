import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data.dart';
import 'design_system.dart';
import 'file_opener_stub.dart' if (dart.library.html) 'file_opener_web.dart';
import 'models.dart';
import 'notice.dart';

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
  final role = ref.watch(roleProvider);
  final selectedStudent = ref.watch(selectedStudentProvider);
  if (session?.collaborationEnabled != true) return const {};
  if (role == UserRole.mentor &&
      selectedStudent != null &&
      selectedStudent.isNotEmpty) {
    return ref.read(apiClientProvider).get(
      '/governance/word-reports',
      query: {'student_id': selectedStudent},
    );
  }
  return ref.read(apiClientProvider).get('/governance/word-reports');
});

final myAcademicProfileProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) async {
  final session = ref.watch(sessionProvider).valueOrNull;
  if (session == null) return const {};
  return ref.read(apiClientProvider).get('/governance/me/profile');
});

/// 学生端「我的/设置」页：设置本科生/研究生与入学年级（22级~26级），展示所属实验室与导师
class StudentAcademicProfileCard extends ConsumerStatefulWidget {
  const StudentAcademicProfileCard({super.key});

  @override
  ConsumerState<StudentAcademicProfileCard> createState() =>
      _StudentAcademicProfileCardState();
}

class _StudentAcademicProfileCardState
    extends ConsumerState<StudentAcademicProfileCard> {
  String _degree = 'undergraduate';
  int _year = 2025;
  bool _initialized = false;
  bool _saving = false;

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await ref.read(apiClientProvider).write(
        '/governance/me/profile',
        {
          'degree': _degree,
          'enrollment_year': _year,
        },
        method: 'PUT',
      );
      ref.invalidate(myAcademicProfileProvider);
      ref.invalidate(studentsProvider);
      ref.invalidate(tardinessProvider);
      if (mounted) {
        showNotice(context, '学籍信息已保存');
      }
    } catch (e) {
      if (mounted) {
        showNotice(context, '保存失败：$e');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final profileAsync = ref.watch(myAcademicProfileProvider);
    return Card(
      key: const ValueKey('student-academic-profile-card'),
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: profileAsync.when(
          loading: () => const LinearProgressIndicator(),
          error: (_, __) => Row(
            children: [
              const Expanded(child: Text('学籍信息加载失败')),
              TextButton(
                onPressed: () => ref.invalidate(myAcademicProfileProvider),
                child: const Text('重试'),
              ),
            ],
          ),
          data: (data) {
            if (!_initialized && data.isNotEmpty) {
              final rawDeg = (data['degree'] ?? '').toString();
              if (rawDeg == 'master' || rawDeg == 'undergraduate') {
                _degree = rawDeg;
              }
              final rawYr = data['enrollment_year'];
              if (rawYr is num && rawYr.toInt() >= 2000) {
                _year = rawYr.toInt();
              }
              _initialized = true;
            }
            final labName = (data['lab_name'] ?? '').toString().trim();
            final mentorName = (data['mentor_name'] ?? '').toString().trim();
            final years = <int>{2022, 2023, 2024, 2025, 2026, _year}.toList()
              ..sort();

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  '学籍与课题组信息',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                if (labName.isNotEmpty || mentorName.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    [
                      if (labName.isNotEmpty) '实验室：$labName',
                      if (mentorName.isNotEmpty) '指导老师：$mentorName',
                    ].join('  ·  '),
                    style: const TextStyle(
                        fontSize: 13, color: ResearchDesign.muted),
                  ),
                ],
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        key: ValueKey('profile-degree-$_degree'),
                        initialValue: _degree,
                        decoration: const InputDecoration(labelText: '学历层次'),
                        items: const [
                          DropdownMenuItem(
                              value: 'undergraduate', child: Text('本科生')),
                          DropdownMenuItem(value: 'master', child: Text('研究生')),
                        ],
                        onChanged: _saving
                            ? null
                            : (v) {
                                if (v != null) setState(() => _degree = v);
                              },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: DropdownButtonFormField<int>(
                        key: ValueKey('profile-year-$_year'),
                        initialValue: _year,
                        decoration: const InputDecoration(labelText: '所属年级'),
                        items: [
                          for (final y in years)
                            DropdownMenuItem(
                              value: y,
                              child: Text('${y.toString().substring(2)}级'),
                            ),
                        ],
                        onChanged: _saving
                            ? null
                            : (v) {
                                if (v != null) setState(() => _year = v);
                              },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton(
                    key: const ValueKey('save-academic-profile-btn'),
                    onPressed: _saving ? null : _save,
                    child: Text(_saving ? '保存中…' : '保存学籍设置'),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 导师专属「实验室迟到标记与统计」+ 学生端个人迟到提醒展示
class LabTardinessCard extends ConsumerStatefulWidget {
  const LabTardinessCard({super.key});

  @override
  ConsumerState<LabTardinessCard> createState() => _LabTardinessCardState();
}

class _LabTardinessCardState extends ConsumerState<LabTardinessCard> {
  String _degreeFilter = 'all';
  String _yearFilter = 'all';
  final Set<String> _busyStudents = <String>{};

  Future<void> _toggleStudentTodayTardy(
      Map studentRow, bool currentlyTardy) async {
    final sid = studentRow['student_id']?.toString() ?? '';
    if (sid.isEmpty || _busyStudents.contains(sid)) return;
    setState(() => _busyStudents.add(sid));
    try {
      final api = ref.read(apiClientProvider);
      if (currentlyTardy) {
        final recId = studentRow['today_record_id']?.toString() ?? '';
        if (recId.isNotEmpty) {
          await api.write('/governance/tardiness/$recId', const {},
              method: 'DELETE');
        } else {
          await api.write('/governance/tardiness/student/$sid', const {},
              method: 'DELETE');
        }
        if (mounted) {
          showNotice(context, '已取消 ${studentRow['student_name']} 的今日迟到记录');
        }
      } else {
        await api.post('/governance/tardiness', {
          'student_id': sid,
          'note': '实验室考勤标记迟到',
        });
        if (mounted) {
          showNotice(context, '已记录 ${studentRow['student_name']} 今日迟到');
        }
      }
      ref.invalidate(tardinessProvider);
    } catch (e) {
      if (mounted) {
        showNotice(context, '操作失败：$e');
      }
    } finally {
      if (mounted) setState(() => _busyStudents.remove(sid));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMentor = ref.watch(roleProvider) == UserRole.mentor;
    final asyncData = ref.watch(tardinessProvider);
    final studentsSnapshot = ref.watch(studentsProvider).valueOrNull ?? const [];

    return Container(
      key: const ValueKey('lab-tardiness-card'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(18),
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
                          fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      isMentor
                          ? '默认全员正常到勤，导师仅需点击「迟到」标记当天迟到同学，支持随时取消误标'
                          : '由导师巡查记录，便于回溯与自我提醒',
                      style: const TextStyle(
                          fontSize: 13, color: ResearchDesign.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          asyncData.when(
            loading: () => const LinearProgressIndicator(),
            error: (_, __) => const Text('考勤记录加载失败，请下拉刷新重试。',
                style: TextStyle(fontSize: 13, color: ResearchDesign.muted)),
            data: (data) {
              if (!isMentor) {
                final total = (data['total_count'] as num?)?.toInt() ?? 0;
                final items =
                    (data['items'] as List? ?? []).whereType<Map>().toList();
                if (total == 0) {
                  return Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: ResearchDesign.teal.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      '保持得很棒，目前暂无实验室迟到记录。',
                      style:
                          TextStyle(fontSize: 13, color: ResearchDesign.teal),
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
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
                    for (final r in items)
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
                          children: [
                            const Icon(Icons.schedule,
                                size: 16, color: ResearchDesign.orange),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${r['occurred_at']}（${r['mentor_name']}标记）',
                                style: const TextStyle(
                                    fontSize: 13, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              }

              // 导师端视图：昨日播报 + 全部汇总与双下拉框 + 逐行学生默认正常到勤列表
              List<Map<String, dynamic>> rawRoster = (data['roster'] as List? ?? [])
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList();
              if (rawRoster.isEmpty && studentsSnapshot.isNotEmpty) {
                final todayStr =
                    DateTime.now().toIso8601String().substring(0, 10);
                final allItems =
                    (data['items'] as List? ?? []).whereType<Map>().toList();
                for (final s in studentsSnapshot) {
                  final sid = s['id']?.toString() ?? '';
                  final sItems = allItems
                      .where((it) => it['student_id']?.toString() == sid)
                      .toList();
                  final todayItem = sItems
                      .where((it) => (it['occurred_at']?.toString() ?? '')
                          .startsWith(todayStr))
                      .firstOrNull;
                  final yr = s['enrollment_year'];
                  final deg = (s['degree'] ?? '').toString();
                  rawRoster.add({
                    'student_id': sid,
                    'student_name':
                        s['display_name'] ?? s['name'] ?? '学生',
                    'degree': deg,
                    'degree_label': deg == 'master'
                        ? '研究生'
                        : deg == 'undergraduate'
                            ? '本科生'
                            : '未设置学历',
                    'enrollment_year': yr,
                    'grade_label': yr != null
                        ? '${yr.toString().substring(yr.toString().length >= 4 ? 2 : 0)}级'
                        : '未设置年级',
                    'today_tardy': todayItem != null,
                    'today_record_id': todayItem?['id'],
                    'today_occurred_at': todayItem?['occurred_at'],
                    'total_tardy_count': sItems.length,
                  });
                }
              }

              final totalStudents =
                  (data['total_students'] as num?)?.toInt() ?? rawRoster.length;
              final yesterdayCount =
                  (data['yesterday_tardy_count'] as num?)?.toInt() ?? 0;
              final needSupervision = data['yesterday_need_supervision'] == true ||
                  (totalStudents > 0 && yesterdayCount * 2 >= totalStudents);
              final yesterdayBanner = (data['yesterday_banner']?.toString() ??
                      '')
                  .isNotEmpty
                  ? data['yesterday_banner'].toString()
                  : '昨天共有 $yesterdayCount 位同学迟到，${needSupervision ? "请加强监管" : "请继续保持"}';

              final years = <String>{
                '2022',
                '2023',
                '2024',
                '2025',
                '2026',
                for (final y in (data['available_years'] as List? ?? []))
                  if (y != null) y.toString(),
                for (final r in rawRoster)
                  if (r['enrollment_year'] != null)
                    r['enrollment_year'].toString(),
              }.toList()
                ..sort();

              final filteredRoster = rawRoster.where((r) {
                if (_degreeFilter != 'all' &&
                    (r['degree']?.toString() ?? '') != _degreeFilter) {
                  return false;
                }
                if (_yearFilter != 'all' &&
                    (r['enrollment_year']?.toString() ?? '') != _yearFilter) {
                  return false;
                }
                return true;
              }).toList();

              final isAllSelected =
                  _degreeFilter == 'all' && _yearFilter == 'all';

              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    key: const ValueKey('yesterday-tardiness-banner'),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: needSupervision
                          ? ResearchDesign.orange.withValues(alpha: 0.12)
                          : ResearchDesign.teal.withValues(alpha: 0.09),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          needSupervision
                              ? Icons.warning_amber_rounded
                              : Icons.verified_outlined,
                          size: 18,
                          color: needSupervision
                              ? ResearchDesign.orange
                              : ResearchDesign.teal,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            yesterdayBanner,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: needSupervision
                                  ? ResearchDesign.orange
                                  : ResearchDesign.teal,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ChoiceChip(
                        key: const ValueKey('tardiness-reset-all'),
                        label: const Text('全部汇总'),
                        selected: isAllSelected,
                        onSelected: (_) => setState(() {
                          _degreeFilter = 'all';
                          _yearFilter = 'all';
                        }),
                      ),
                      SizedBox(
                        width: 148,
                        child: DropdownButtonFormField<String>(
                          key: ValueKey('tardiness-degree-$_degreeFilter'),
                          initialValue: _degreeFilter,
                          isDense: true,
                          decoration: const InputDecoration(
                            contentPadding: EdgeInsets.symmetric(
                                horizontal: 10, vertical: 8),
                          ),
                          items: const [
                            DropdownMenuItem(
                                value: 'all', child: Text('全部学历')),
                            DropdownMenuItem(
                                value: 'undergraduate', child: Text('本科生')),
                            DropdownMenuItem(
                                value: 'master', child: Text('研究生')),
                          ],
                          onChanged: (v) =>
                              setState(() => _degreeFilter = v ?? 'all'),
                        ),
                      ),
                      SizedBox(
                        width: 148,
                        child: DropdownButtonFormField<String>(
                          key: ValueKey('tardiness-year-$_yearFilter'),
                          initialValue:
                              years.contains(_yearFilter) ? _yearFilter : 'all',
                          isDense: true,
                          decoration: const InputDecoration(
                            contentPadding: EdgeInsets.symmetric(
                                horizontal: 10, vertical: 8),
                          ),
                          items: [
                            const DropdownMenuItem(
                                value: 'all', child: Text('全部年级')),
                            for (final y in years)
                              DropdownMenuItem(
                                value: y,
                                child: Text(
                                    '${y.length >= 4 ? y.substring(2) : y}级'),
                              ),
                          ],
                          onChanged: (v) =>
                              setState(() => _yearFilter = v ?? 'all'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (filteredRoster.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        '当前筛选条件下暂无学生。',
                        style:
                            TextStyle(fontSize: 13, color: ResearchDesign.muted),
                      ),
                    ),
                  for (final row in filteredRoster)
                    Builder(builder: (context) {
                      final sid = row['student_id']?.toString() ?? '';
                      final todayTardy = row['today_tardy'] == true;
                      final busy = _busyStudents.contains(sid);
                      final count =
                          (row['total_tardy_count'] as num?)?.toInt() ?? 0;
                      final metaTags = [
                        if ((row['grade_label'] ?? '').toString().isNotEmpty &&
                            row['grade_label'] != '未设置年级')
                          row['grade_label'].toString(),
                        if ((row['degree_label'] ?? '').toString().isNotEmpty &&
                            row['degree_label'] != '未设置学历')
                          row['degree_label'].toString(),
                      ].join(' · ');

                      return Container(
                        key: ValueKey('attendance-row-$sid'),
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 10),
                        decoration: BoxDecoration(
                          color: todayTardy
                              ? const Color(0xFFFFFAF5)
                              : const Color(0xFFF9FAFC),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: todayTardy
                                ? ResearchDesign.orange.withValues(alpha: 0.35)
                                : ResearchDesign.border,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              todayTardy
                                  ? Icons.schedule_rounded
                                  : Icons.check_circle_outline_rounded,
                              size: 18,
                              color: todayTardy
                                  ? ResearchDesign.orange
                                  : ResearchDesign.teal,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          '${row['student_name'] ?? '学生'}',
                                          style: const TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w700),
                                        ),
                                      ),
                                      if (metaTags.isNotEmpty) ...[
                                        const SizedBox(width: 8),
                                        Text(
                                          metaTags,
                                          style: const TextStyle(
                                              fontSize: 12,
                                              color: ResearchDesign.muted),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    todayTardy
                                        ? '今日已标记迟到${row['today_occurred_at'] != null ? '（${row['today_occurred_at']}）' : ''} · 累计迟到 $count 次'
                                        : '今日正常到勤 · 累计迟到 $count 次',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: todayTardy
                                          ? ResearchDesign.orange
                                          : ResearchDesign.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (todayTardy)
                              OutlinedButton(
                                key: ValueKey('cancel-tardy-$sid'),
                                onPressed: busy
                                    ? null
                                    : () =>
                                        _toggleStudentTodayTardy(row, true),
                                child: Text(busy ? '处理中…' : '取消迟到'),
                              )
                            else
                              FilledButton.tonal(
                                key: ValueKey('mark-tardy-$sid'),
                                onPressed: busy
                                    ? null
                                    : () =>
                                        _toggleStudentTodayTardy(row, false),
                                child: Text(busy ? '标记中…' : '迟到'),
                              ),
                          ],
                        ),
                      );
                    }),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// 可复用的单份 Word 周报审阅与建议卡片（周报页与 AI 助教跳转页统一复用）
class SingleWordReportCard extends ConsumerStatefulWidget {
  const SingleWordReportCard({
    required this.item,
    this.onReplied,
    super.key,
  });

  final Map<String, dynamic> item;
  final VoidCallback? onReplied;

  @override
  ConsumerState<SingleWordReportCard> createState() =>
      _SingleWordReportCardState();
}

class _SingleWordReportCardState extends ConsumerState<SingleWordReportCard> {
  bool _opening = false;
  bool _replying = false;

  Future<void> _openWordFile() async {
    if (_opening) return;
    setState(() => _opening = true);
    final authHeader = ref
            .read(apiClientProvider)
            .dio
            .options
            .headers['Authorization']
            ?.toString() ??
        '';
    final token = authHeader.replaceFirst(RegExp(r'^Bearer\s+'), '');
    final base = ref.read(serverAddressProvider).replaceAll(RegExp(r'/$'), '');
    final url =
        '$base/api/v1/governance/word-reports/${widget.item['id']}/download';
    try {
      await openWordReportUrl(
        url,
        widget.item['file_name']?.toString() ?? '周报.docx',
        token,
      );
    } catch (e) {
      if (mounted) {
        showNotice(context, '打开 Word 原件失败：$e');
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _replyReport() async {
    if (_replying) return;
    final ctrl = TextEditingController(
        text: widget.item['mentor_reply']?.toString() ?? '');
    String status = widget.item['status'] == 'changes_requested'
        ? 'changes_requested'
        : 'reviewed';
    String? validationError;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: Text('回复 ${widget.item['student_name'] ?? '学生'} 的周报'),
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
                  decoration: InputDecoration(
                    labelText: '导师建议与回复',
                    hintText: '写明下一步要求或修改建议',
                    errorText: validationError,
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
              onPressed: () {
                if (ctrl.text.trim().isEmpty) {
                  setS(() => validationError = '请填写导师建议内容');
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text('发送回复'),
            ),
          ],
        ),
      ),
    );
    if (ok == true) {
      setState(() => _replying = true);
      try {
        await ref
            .read(apiClientProvider)
            .post('/governance/word-reports/${widget.item['id']}/reply', {
          'reply': ctrl.text.trim(),
          'status': status,
        });
        ref.invalidate(wordReportsProvider);
        widget.onReplied?.call();
        if (mounted) {
          showNotice(context, '已保存导师回复');
        }
      } catch (e) {
        if (mounted) {
          showNotice(context, '回复失败：$e');
        }
      } finally {
        if (mounted) setState(() => _replying = false);
      }
    }
    Future<void>.delayed(const Duration(seconds: 1), ctrl.dispose);
  }

  Future<void> _deleteReport() async {
    if (_replying) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认删除这份 Word 周报？'),
        content: Text(widget.item['file_name']?.toString() ?? '该周报删除后不可恢复'),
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
    setState(() => _replying = true);
    try {
      await ref.read(apiClientProvider).write(
          '/governance/word-reports/${widget.item['id']}', const {},
          method: 'DELETE');
      ref.invalidate(wordReportsProvider);
      widget.onReplied?.call();
      if (mounted) showNotice(context, '周报已删除');
    } catch (e) {
      if (mounted) showNotice(context, '删除失败：$e');
    } finally {
      if (mounted) setState(() => _replying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMentor = ref.watch(roleProvider) == UserRole.mentor;
    final it = widget.item;
    final hasReply = (it['mentor_reply']?.toString().trim() ?? '').isNotEmpty;
    final replyUnread = !isMentor && it['mentor_replied_unread'] == true;

    Future<void> markReplyRead() async {
      if (!replyUnread) return;
      try {
        await ref.read(apiClientProvider).post(
            '/governance/word-reports/${it['id']}/read', const {});
        ref.invalidate(wordReportsProvider);
      } catch (_) {}
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: replyUnread
                ? const Color(0xFFBE7A12).withValues(alpha: 0.5)
                : ResearchDesign.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  isMentor
                      ? '${it['student_name'] ?? ''} · ${it['file_name'] ?? '周报'}'
                      : '${it['file_name'] ?? '周报'}（${it['week_label'] ?? ''}）',
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
              if (replyUnread)
                InkWell(
                  onTap: markReplyRead,
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: const Color(0xFFBE7A12).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(999),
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
                )
              else
                _WordStatusBadge(it['status']?.toString() ?? 'submitted'),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            '本周进展：${it['extracted_done'] ?? it['done_summary'] ?? ''}',
            style: const TextStyle(fontSize: 13.5, height: 1.5),
          ),
          if ((it['extracted_issues'] ?? it['issues_summary'] ?? '')
              .toString()
              .isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '问题/卡点：${it['extracted_issues'] ?? it['issues_summary']}',
                style: const TextStyle(
                    fontSize: 13, color: ResearchDesign.muted, height: 1.45),
              ),
            ),
          if ((it['extracted_next'] ?? it['next_summary'] ?? '')
              .toString()
              .isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '下周计划：${it['extracted_next'] ?? it['next_summary']}',
                style: const TextStyle(
                    fontSize: 13, color: ResearchDesign.muted, height: 1.45),
              ),
            ),
          if (hasReply)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: ResearchDesign.teal.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                '导师回复（${(it['replied_by_name']?.toString() ?? '').isNotEmpty ? it['replied_by_name'] : '导师'}）：${it['mentor_reply']}',
                style: const TextStyle(
                    fontSize: 13,
                    color: ResearchDesign.teal,
                    fontWeight: FontWeight.w600),
              ),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: _opening ? null : _openWordFile,
                icon: const Icon(Icons.open_in_new, size: 15),
                label: Text(_opening ? '打开中…' : '打开 Word 原件'),
              ),
              if (isMentor)
                FilledButton.tonalIcon(
                  onPressed: _replying ? null : _replyReport,
                  icon: const Icon(Icons.reply, size: 16),
                  label: Text(hasReply ? '修改回复' : '直接回复'),
                ),
              TextButton.icon(
                style:
                    TextButton.styleFrom(foregroundColor: ResearchDesign.danger),
                onPressed: _replying ? null : _deleteReport,
                icon: const Icon(Icons.delete_outline, size: 16),
                label: const Text('删除'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 周报页 Word 周报区域：学生端支持上传 .docx 与在线填写；导师端严格仅展示左侧当前选中学生的 Word 周报
class WordReportHubCard extends ConsumerStatefulWidget {
  const WordReportHubCard({this.actions = const [], super.key});
  final List<Widget> actions;

  @override
  ConsumerState<WordReportHubCard> createState() => _WordReportHubCardState();
}

class _WordReportHubCardState extends ConsumerState<WordReportHubCard> {
  bool uploading = false;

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
        showNotice(context, '无法读取文件内容，请重新选择 .docx 文件');
      }
      return;
    }
    if (bytes.length > 10 * 1024 * 1024) {
      if (mounted) {
        showNotice(context, 'Word 文件大小请勿超过 10MB');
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
        showNotice(context, '已上传《${file.name}》并提取周报内容');
      }
    } catch (e) {
      if (mounted) {
        showNotice(context, '上传失败：$e');
      }
    } finally {
      if (mounted) setState(() => uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMentor = ref.watch(roleProvider) == UserRole.mentor;
    final selectedStudent = ref.watch(selectedStudentProvider);
    final asyncData = ref.watch(wordReportsProvider);

    if (isMentor) {
      // 导师端：去掉顶部全组筛选框，只展示左侧当前选中学生的 Word 周报（若无则不占多余空白）
      return asyncData.when(
        loading: () => const Padding(
          padding: EdgeInsets.only(bottom: 12),
          child: LinearProgressIndicator(),
        ),
        error: (_, __) => const SizedBox.shrink(),
        data: (data) {
          final allItems = (data['items'] as List? ?? [])
              .whereType<Map>()
              .map((it) => Map<String, dynamic>.from(it))
              .toList();
          List<Map<String, dynamic>> items;
          if (selectedStudent != null && selectedStudent.isNotEmpty) {
            items = allItems
                .where((it) => it['student_id']?.toString() == selectedStudent)
                .toList();
          } else {
            final now = DateTime.now();
            final thisMonday = DateTime(now.year, now.month, now.day)
                .subtract(Duration(days: now.weekday - 1));
            final lastMonday = thisMonday.subtract(const Duration(days: 7));
            int bucketOf(Map<String, dynamic> it) {
              final st = it['status']?.toString() ?? 'submitted';
              final dt = DateTime.tryParse(it['created_at']?.toString() ?? '');
              final isUnread = st == 'submitted';
              final isThisWeek = dt != null && !dt.isBefore(thisMonday);
              if (isUnread) return 0;
              if (isThisWeek) return 1;
              return 2;
            }

            items = allItems.where((it) {
              final dt = DateTime.tryParse(it['created_at']?.toString() ?? '');
              return dt == null || !dt.isBefore(lastMonday);
            }).toList()
              ..sort((a, b) {
                final ba = bucketOf(a);
                final bb = bucketOf(b);
                if (ba != bb) return ba.compareTo(bb);
                return (b['created_at']?.toString() ?? '')
                    .compareTo(a['created_at']?.toString() ?? '');
              });
          }
          if (items.isEmpty) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Word 周报',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
              for (final it in items) SingleWordReportCard(item: it),
              const SizedBox(height: 6),
            ],
          );
        },
      );
    }

    // 学生端：清爽的上传 Word + 在线填写操作区（已移除右侧 AI 生成周报）
    return Container(
      key: const ValueKey('word-report-hub-card'),
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ResearchDesign.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Row(
            children: [
              ResearchIcon(Icons.description_outlined,
                  color: ResearchDesign.purple),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '周报',
                      style: TextStyle(
                          fontSize: 15.5, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '上传 .docx 文件或在线填写，查看进展、计划和导师回复。',
                      style:
                          TextStyle(fontSize: 13, color: ResearchDesign.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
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
              ),
              if (widget.actions.isNotEmpty) widget.actions.first,
            ],
          ),
          const SizedBox(height: 12),
          asyncData.when(
            loading: () => const LinearProgressIndicator(),
            error: (_, __) => const Text('Word 周报暂未加载，请下拉刷新重试。',
                style: TextStyle(fontSize: 13, color: ResearchDesign.muted)),
            data: (data) {
              final items = (data['items'] as List? ?? [])
                  .whereType<Map>()
                  .map((e) => Map<String, dynamic>.from(e))
                  .toList();
              if (items.isEmpty) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    '暂无已上传的 Word 周报。',
                    style:
                        TextStyle(fontSize: 13, color: ResearchDesign.muted),
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final it in items) SingleWordReportCard(item: it),
                ],
              );
            },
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
