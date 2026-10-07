import 'dart:convert';
import 'package:flutter/material.dart';

List<Map<String, dynamic>> objectRows(dynamic value) => value is List
    ? value
        .whereType<Map>()
        .map((e) => <String, dynamic>{
              for (final entry in e.entries)
                if (entry.key is String) entry.key as String: entry.value
            })
        .toList()
    : [];
bool invalidObjectRows(dynamic value) =>
    value != null &&
    (value is! List ||
        value.any((e) => e is! Map || e.keys.any((key) => key is! String)));
bool invalidStringRows(dynamic value) =>
    value != null && (value is! List || value.any((e) => e is! String));
List<String> stringRows(dynamic value) => value is List
    ? value.whereType<String>().where((e) => e.trim().isNotEmpty).toList()
    : [];
String displayValue(dynamic value) => value == null
    ? ''
    : value is Map || value is List
        ? jsonEncode(value)
        : value.toString();
String runStatusLabel(dynamic value) =>
    const {
      'queued': '等待处理',
      'running': '处理中',
      'succeeded': '分析已完成',
      'failed': '运行失败',
      'cancelled': '已取消'
    }[value] ??
    '状态暂不支持';
String runKindLabel(dynamic value) =>
    const {
      'research_qa': '科研下一步',
      'stage_plan': '阶段任务建议',
      'weekly_report': '周报建议',
      'paper_guide': '论文导读',
      'risk_brief': '风险分析'
    }[value] ??
    'Agent 运行';

String beijingTime(dynamic value) {
  final text = value is String ? value : '';
  if (!RegExp(r'(Z|[+-]\d{2}:?\d{2})$', caseSensitive: false).hasMatch(text)) {
    return '时间未知';
  }
  final parsed = DateTime.tryParse(text);
  if (parsed == null) return '时间未知';
  final date = parsed.toUtc().add(const Duration(hours: 8));
  String pad(int n) => n.toString().padLeft(2, '0');
  return '${date.year}-${pad(date.month)}-${pad(date.day)} ${pad(date.hour)}:${pad(date.minute)}（北京时间）';
}

String eventStatusLabel(dynamic value) =>
    const {
      'queued': '等待处理',
      'running': '处理中',
      'completed': '已完成',
      'failed': '失败',
      'cancelled': '已取消',
      'succeeded': '已完成'
    }[value] ??
    '状态未知';
String eventStepLabel(dynamic value) =>
    const {
      'claimed': '已领取任务',
      'context': '读取授权材料',
      'retrieve': '检索证据',
      'generate': '生成建议',
      'validate': '校验结果',
      'completed': '处理完成',
      'regenerate': '重新生成',
      'failed': '处理失败',
      'cancelled': '已取消'
    }[value] ??
    '处理进度';
String proposalActionLabel(dynamic value) =>
    const {
      'weekly_report.draft': '生成周报草稿',
      'note.create': '创建笔记',
      'note.draft': '创建笔记草稿',
      'reading_note.draft': '创建阅读笔记草稿',
      'mentor_feedback.draft': '创建导师反馈草稿',
      'task.create_batch': '创建阶段任务',
      'task.reschedule_batch': '调整任务时间',
      'feedback.create': '创建反馈'
    }[value] ??
    '科研行动建议';
String proposalStatusLabel(dynamic value) =>
    const {
      'pending': '待确认',
      'applied': '已应用',
      'approved': '已确认',
      'rejected': '已拒绝',
      'expired': '已过期',
      'failed': '应用失败',
      'stale': '材料已更新'
    }[value] ??
    '状态未知';
String sourceLocation(dynamic value) {
  if (value is! Map) return '位置未知';
  if (value['kind'] == 'pdf_page' && value['page'] is int) {
    return '第 ${value['page']} 页';
  }
  if (value['kind'] == 'docx_paragraph' && value['paragraph'] is int) {
    return '第 ${value['paragraph']} 段';
  }
  if (value['kind'] == 'record_field') {
    return const {
          'purpose': '实验目的',
          'parameters': '实验参数',
          'steps': '实验步骤',
          'results': '实验结果',
          'reflection': '实验反思',
          'body': '正文',
          'claims': '笔记结论',
          'questions': '待解问题',
          'title': '标题',
          'description': '说明',
          'text': '正文',
          'content': '正文'
        }[value['field']] ??
        '记录字段：${displayValue(value['field'])}';
  }
  return '位置未知';
}

String executionReceiptLabel(dynamic value) {
  if (value is! Map) return '执行回执暂不可用';
  final type = const {
        'weekly_report': '周报',
        'note': '笔记',
        'task': '任务',
        'feedback': '反馈'
      }[value['resource_type']] ??
      '记录';
  final state = value['status'] == 'draft' ? '草稿已创建' : '处理结果已返回';
  final ids = stringRows(value['resource_ids']);
  return '$type$state${ids.isEmpty ? '' : ' · 记录编号：${ids.join('、')}'}';
}

String reanalysisHint(dynamic kind) =>
    const {
      'weekly_report': '需要更新周报时，请返回总览点击“生成本周周报”。',
      'paper_guide': '需要重新导读时，请返回资料选择对应文献。',
      'risk_brief': '需要更新风险分析时，请返回总览选择对应学生重新分析。',
      'stage_plan': '需要更新阶段建议时，请返回科研下一步选择阶段并重新分析。',
      'research_qa': '请返回科研下一步输入问题并重新分析。'
    }[kind] ??
    '请返回对应功能重新分析。';

class SourceReferences extends StatelessWidget {
  const SourceReferences(this.sources, {super.key});
  final dynamic sources;
  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (invalidObjectRows(sources)) const Text('引用数据格式异常，暂无法核验来源'),
          for (final source in objectRows(sources))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SelectableText(
                        '来源：${displayValue(source['source_id'])} · 版本 ${displayValue(source['source_revision'])}'),
                    SelectableText('定位：${sourceLocation(source['locator'])}'),
                    SelectableText('“${displayValue(source['quote'])}”'),
                  ]),
            )
        ],
      );
}

class AgentResultCards extends StatelessWidget {
  const AgentResultCards(this.result, {super.key});
  final Map result;
  Widget section(String title, List<Widget> children) => Card(
          child: Padding(
        padding: const EdgeInsets.all(16),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title,
              style:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          ...children,
        ]),
      ));
  @override
  Widget build(BuildContext context) {
    final claims = objectRows(result['claims']);
    final missing = stringRows(result['missing_inputs']);
    final limitations = stringRows(result['limitations']);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (result['outcome'] == 'insufficient_evidence') const Text('材料不足'),
      if (result['outcome'] == 'needs_input') const Text('需要补充材料'),
      section('分析与下一步', [SelectableText(displayValue(result['summary']))]),
      const SizedBox(height: 12),
      section('已有依据', [
        if (invalidObjectRows(result['claims']))
          const Text('依据数据格式异常，请刷新或联系维护人员')
        else if (claims.isEmpty)
          const Text('没有可核验依据'),
        for (final claim in claims) ...[
          SelectableText(displayValue(claim['text'])),
          SourceReferences(claim['source_refs']),
          const SizedBox(height: 12),
        ],
      ]),
      if (invalidStringRows(result['missing_inputs']))
        const Text('补充材料数据格式异常，请刷新或联系维护人员'),
      if (invalidStringRows(result['limitations']))
        const Text('限制说明数据格式异常，请刷新或联系维护人员'),
      if (missing.isNotEmpty) ...[
        const SizedBox(height: 12),
        section('需要补充', [for (final value in missing) Text(value)])
      ],
      if (limitations.isNotEmpty) ...[
        const SizedBox(height: 12),
        section('当前限制', [for (final value in limitations) Text(value)])
      ],
    ]);
  }
}
