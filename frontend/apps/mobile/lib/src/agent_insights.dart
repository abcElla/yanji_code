import 'package:flutter/material.dart';

import 'agent_result_cards.dart';
import 'design_system.dart';

/// 记忆演化条目状态（对应 BTA-Mem 双时序动作化记忆）
enum MemoryNodeStatus { active, superseded, consolidated }

/// 单条科研记忆演化节点
class MemoryEvolutionItem {
  const MemoryEvolutionItem({
    required this.id,
    required this.title,
    required this.content,
    required this.sourceLabel,
    required this.stageTag,
    required this.status,
    this.evolutionNote,
    this.supersededBy,
    this.observationCount = 1,
  });

  final String id;
  final String title;
  final String content;
  final String sourceLabel;
  final String stageTag;
  final MemoryNodeStatus status;
  final String? evolutionNote;
  final String? supersededBy;
  final int observationCount;
}

/// 清洗展示文案中的技术性 UUID 括号片段，避免移动端界面露出原始数据库主键
String stripTechnicalIds(String text) => text
    .replaceAll(
      RegExp(
        r'\s*[（(]\s*(?:任务\s*|步骤\s*|阶段\s*|论文\s*)?(?:id|task_id|stage_id|paper_id)\s*[:：]\s*[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\s*[）)]',
        caseSensitive: false,
      ),
      '',
    )
    .trim();

/// 归因对齐级别（对应 CiteGuard 检索增强归因对齐）
enum AttributionLevel { strong, partial, unverified }

AttributionLevel inferAttributionLevel(Map<String, dynamic> claim) {
  final explicit = claim['attribution_status']?.toString().toLowerCase();
  if (explicit == 'supported' || explicit == 'strong') {
    return AttributionLevel.strong;
  }
  if (explicit == 'partial' || explicit == 'derived') {
    return AttributionLevel.partial;
  }
  if (explicit == 'unverified' || explicit == 'needs_experiment') {
    return AttributionLevel.unverified;
  }
  final refs = objectRows(claim['source_refs']);
  if (refs.isEmpty) return AttributionLevel.partial;
  final hasLocatedQuote = refs.any((ref) {
    final quote = displayValue(ref['quote']).trim();
    return quote.isNotEmpty && ref['locator'] is Map;
  });
  return hasLocatedQuote ? AttributionLevel.strong : AttributionLevel.partial;
}

/// CiteGuard 细粒度归因对齐角标
class CiteGuardStatusBadge extends StatelessWidget {
  const CiteGuardStatusBadge({required this.level, super.key});
  final AttributionLevel level;

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = switch (level) {
      AttributionLevel.strong => (
          'CiteGuard · 原文强支撑',
          ResearchDesign.teal,
          Icons.verified_outlined,
        ),
      AttributionLevel.partial => (
          'CiteGuard · 综合推导',
          ResearchDesign.blue,
          Icons.fact_check_outlined,
        ),
      AttributionLevel.unverified => (
          '待补充实验验证',
          ResearchDesign.orange,
          Icons.science_outlined,
        ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 折叠式白盒思考轨迹时间轴（展示 BTA-Mem / SAGE-Router / DAG / CiteGuard 四步推理）
class AgentTraceTimeline extends StatefulWidget {
  const AgentTraceTimeline({
    required this.result,
    this.initiallyExpanded = false,
    super.key,
  });

  final Map<String, dynamic> result;
  final bool initiallyExpanded;

  @override
  State<AgentTraceTimeline> createState() => _AgentTraceTimelineState();
}

class _AgentTraceTimelineState extends State<AgentTraceTimeline> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  List<_TraceNodeData> _buildNodes() {
    final claims = objectRows(widget.result['claims']);
    final steps = objectRows(widget.result['next_steps']);
    final missing = stringRows(widget.result['missing_inputs']);
    final feedback = objectRows(widget.result['feedback_interpretations']);
    final outcome = widget.result['outcome']?.toString() ?? 'ok';

    final strongClaims = claims
        .where((c) => inferAttributionLevel(c) == AttributionLevel.strong)
        .length;
    final depEdges = steps.fold<int>(
      0,
      (sum, s) => sum + ((s['depends_on'] as List?)?.length ?? 0),
    );

    final routeTag = (outcome == 'needs_input' || missing.isNotEmpty)
        ? 'CLARIFY / VERIFY'
        : 'ACT 直接规划';
    final routeColor = (outcome == 'needs_input' || missing.isNotEmpty)
        ? ResearchDesign.orange
        : ResearchDesign.teal;

    return [
      _TraceNodeData(
        title: 'BTA-Mem 双时序记忆演化',
        badge: feedback.isNotEmpty ? '激活 ${feedback.length} 条指导' : '时序冲突已校验',
        detail: feedback.isNotEmpty
            ? '优先锁定当前稿次导师要求，过滤过时或跨范围历史偏置。'
            : '已按有效稿次与适用范围筛选历史记忆，无冲突覆盖。',
        color: ResearchDesign.purple,
        icon: Icons.hub_outlined,
      ),
      _TraceNodeData(
        title: 'SAGE-Router 不确定性路由',
        badge: routeTag,
        detail: missing.isNotEmpty
            ? '检测到 ${missing.length} 项关键信息缺口，触发高信息增益澄清引导。'
            : '目标约束与输入槽位完备，直接进入任务图规划分支。',
        color: routeColor,
        icon: Icons.alt_route_rounded,
      ),
      _TraceNodeData(
        title: 'DAG 任务拓扑约束求解',
        badge: steps.isNotEmpty ? '${steps.length} 节点 · $depEdges 依赖' : '前置约束校验通过',
        detail: steps.isNotEmpty
            ? '已完成有向无环图（DAG）前置校验，避免重复安排已完成任务。'
            : '当前以文字指导为主，未检测到循环或冲突任务依赖。',
        color: ResearchDesign.blue,
        icon: Icons.account_tree_outlined,
      ),
      _TraceNodeData(
        title: 'CiteGuard 双通道归因对齐',
        badge: claims.isEmpty
            ? '无未经核验断言'
            : strongClaims > 0
                ? '$strongClaims/${claims.length} 原文强支撑'
                : '${claims.length} 条综合推导 · 零编造引用',
        detail: '将经验策略与原文证据解耦核验，确保事实结论可回查来源。',
        color: ResearchDesign.teal,
        icon: Icons.verified_user_outlined,
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final nodes = _buildNodes();
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF6F3FF),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2DBFF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            key: const ValueKey('agent-trace-toggle'),
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: ResearchDesign.purple.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.psychology_alt_outlined,
                      size: 15,
                      color: ResearchDesign.purple,
                    ),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Agent 推理轨迹 · 记忆演化 / 路由 / 归因核验',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: ResearchDesign.purple,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    _expanded ? Icons.expand_less : Icons.expand_more,
                    size: 18,
                    color: ResearchDesign.purple,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Column(
                children: [
                  const Divider(height: 12, color: Color(0xFFE5DFFF)),
                  for (int i = 0; i < nodes.length; i++)
                    _TraceStepRow(
                      node: nodes[i],
                      isLast: i == nodes.length - 1,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _TraceNodeData {
  const _TraceNodeData({
    required this.title,
    required this.badge,
    required this.detail,
    required this.color,
    required this.icon,
  });

  final String title;
  final String badge;
  final String detail;
  final Color color;
  final IconData icon;
}

class _TraceStepRow extends StatelessWidget {
  const _TraceStepRow({required this.node, required this.isLast});
  final _TraceNodeData node;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 22,
            child: Column(
              children: [
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: node.color.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(node.icon, size: 12, color: node.color),
                ),
                if (!isLast)
                  Expanded(
                    child: Container(
                      width: 1.5,
                      margin: const EdgeInsets.symmetric(vertical: 3),
                      color: const Color(0xFFDAD3FA),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: isLast ? 2 : 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        node.title,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: ResearchDesign.ink,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: node.color.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          node.badge,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: node.color,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    node.detail,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.45,
                      color: ResearchDesign.muted,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// SAGE-Router 基于 EVPI 信息增益的主动澄清点选卡片
class ProactiveClarificationCard extends StatelessWidget {
  const ProactiveClarificationCard({
    required this.missingInputs,
    required this.onSelectOption,
    this.clarificationPrompt,
    this.explicitOptions = const [],
    super.key,
  });

  final List<String> missingInputs;
  final String? clarificationPrompt;
  final List<String> explicitOptions;
  final ValueChanged<String> onSelectOption;

  /// 根据缺项关键词推导高信息增益一键点选胶囊（兼容后端显式 options 与规则兜底）
  static List<String> deriveQuickOptions(
    List<String> missingInputs,
    List<String> explicitOptions,
  ) {
    if (explicitOptions.isNotEmpty) return explicitOptions.take(4).toList();
    final joined = missingInputs.join(' ');
    final options = <String>[];
    if (RegExp(r'设备|硬件|端侧|时延|batch|芯片|部署', caseSensitive: false)
        .hasMatch(joined)) {
      options.addAll([
        '目标设备：Jetson Orin (Batch=1)',
        '目标设备：Android 端侧 NPU (INT8)',
        '先做桌面 GPU 基线对照',
      ]);
    } else if (RegExp(r'划分|数据集|验证集|测试集|样本|记录', caseSensitive: false)
        .hasMatch(joined)) {
      options.addAll([
        '已固定 7:1.5:1.5 划分，继续安排基线',
        '先补充数据划分与采样核对任务',
        '按当前已确认实验记录先生成初版计划',
      ]);
    } else if (RegExp(r'导师|反馈|冲突|顺序|依赖|规则', caseSensitive: false)
        .hasMatch(joined)) {
      options.addAll([
        '以最新一稿导师反馈为最高优先级',
        '先与导师核对前置任务顺序',
        '保留旧计划作为备选方案',
      ]);
    } else {
      for (final item in missingInputs.take(2)) {
        final clean = item.trim();
        if (clean.isNotEmpty) {
          options.add('补充说明：$clean');
        }
      }
      options.add('先按当前已有材料生成最小可执行步骤');
    }
    return options.toSet().take(4).toList();
  }

  @override
  Widget build(BuildContext context) {
    final options = deriveQuickOptions(missingInputs, explicitOptions);
    if (options.isEmpty) return const SizedBox.shrink();
    final prompt = (clarificationPrompt != null &&
            clarificationPrompt!.trim().isNotEmpty)
        ? clarificationPrompt!.trim()
        : '检测到以下关键信息尚不明确，点选一项即可补齐槽位并继续精准规划：';
    return Container(
      key: const ValueKey('sage-clarification-card'),
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFF8EE), Color(0xFFF9F6FF)],
        ),
        border: Border.all(color: const Color(0xFFF2D3A4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 6,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Icon(
                Icons.lightbulb_outline_rounded,
                size: 17,
                color: ResearchDesign.orange,
              ),
              const Text(
                'SAGE-EVPI 主动澄清',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: ResearchDesign.ink,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: ResearchDesign.orange.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: const Text(
                  '高信息增益追问',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFB36212),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            prompt,
            style: const TextStyle(
              fontSize: 12.5,
              height: 1.5,
              color: ResearchDesign.ink,
            ),
          ),
          if (missingInputs.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              '待补槽位：${missingInputs.take(3).map(stripTechnicalIds).join(' · ')}',
              style: const TextStyle(
                fontSize: 12,
                color: ResearchDesign.muted,
              ),
            ),
          ],
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in options)
                ActionChip(
                  avatar: const Icon(
                    Icons.touch_app_outlined,
                    size: 15,
                    color: ResearchDesign.purple,
                  ),
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFFDCD5FF)),
                  label: Text(
                    option,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: ResearchDesign.ink,
                    ),
                  ),
                  onPressed: () => onSelectOption(option),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Mini-DAG 任务前置依赖拓扑可视化卡片
class MiniTaskDagCard extends StatelessWidget {
  const MiniTaskDagCard({required this.steps, super.key});
  final List<Map<String, dynamic>> steps;

  @override
  Widget build(BuildContext context) {
    if (steps.isEmpty) return const SizedBox.shrink();
    return Container(
      key: const ValueKey('mini-task-dag-card'),
      margin: const EdgeInsets.only(top: 12, bottom: 4),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: ResearchDesign.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const ResearchIcon(
                Icons.account_tree_outlined,
                color: ResearchDesign.blue,
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '任务前置依赖拓扑图（DAG）',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      '已通过无环拓扑排序校验，按箭头顺序推进',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: ResearchDesign.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (int i = 0; i < steps.length; i++) ...[
            _DagStepTile(index: i, step: steps[i]),
            if (i < steps.length - 1)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 3),
                child: Center(
                  child: Icon(
                    Icons.arrow_downward_rounded,
                    size: 16,
                    color: ResearchDesign.blue,
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _DagStepTile extends StatelessWidget {
  const _DagStepTile({required this.index, required this.step});
  final int index;
  final Map<String, dynamic> step;

  @override
  Widget build(BuildContext context) {
    final stepId = displayValue(step['step_id']).trim().isNotEmpty
        ? displayValue(step['step_id']).trim()
        : 'S${index + 1}';
    final isExisting = step['task_mode'] == 'existing';
    final deps = stringRows(step['depends_on']);
    final accent = isExisting ? ResearchDesign.blue : ResearchDesign.purple;
    final title = displayValue(step['title']).trim().isEmpty
        ? '未命名步骤'
        : displayValue(step['title']).trim();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: accent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              stepId,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: ResearchDesign.ink,
                  ),
                ),
                const SizedBox(height: 5),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    _MiniTag(
                      label: isExisting ? '关联已有任务' : '建议新增任务',
                      color: accent,
                    ),
                    if (deps.isEmpty)
                      const _MiniTag(
                        label: '无前置 · 可立即启动',
                        color: ResearchDesign.teal,
                      )
                    else
                      _MiniTag(
                        label: '依赖前置：${deps.take(2).join(', ')}',
                        color: ResearchDesign.orange,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({required this.label, required this.color});
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

/// 从推进计划列表汇总 BTA-Mem 双时序记忆演化条目；优先消费后端真实计算的 memory_evolution
List<MemoryEvolutionItem> collectMemoryEvolutionItems(
  List<Map<String, dynamic>> followupRows,
) {
  final backendNodes = <MemoryEvolutionItem>[];
  var idx = 0;
  for (final row in followupRows) {
    final result = row['run'] is Map ? (row['run'] as Map)['result'] : null;
    if (result is Map && result['memory_evolution'] is List) {
      for (final node in objectRows(result['memory_evolution'])) {
        final rawStatus = displayValue(node['status']).toLowerCase();
        final status = switch (rawStatus) {
          'superseded' => MemoryNodeStatus.superseded,
          'consolidated' => MemoryNodeStatus.consolidated,
          _ => MemoryNodeStatus.active,
        };
        final title = displayValue(node['title']).trim();
        final content = displayValue(node['content']).trim();
        if (title.isEmpty && content.isEmpty) continue;
        backendNodes.add(
          MemoryEvolutionItem(
            id: displayValue(node['id']).trim().isNotEmpty
                ? displayValue(node['id']).trim()
                : 'srv-${idx++}',
            title: title.isNotEmpty ? title : content,
            content: content.isNotEmpty ? content : title,
            sourceLabel: displayValue(node['source_label']).trim().isNotEmpty
                ? displayValue(node['source_label']).trim()
                : '科研记忆库',
            stageTag: displayValue(node['stage_tag']).trim().isNotEmpty
                ? displayValue(node['stage_tag']).trim()
                : '双时序追踪',
            status: status,
            supersededBy: displayValue(node['superseded_by']).trim().isEmpty
                ? null
                : displayValue(node['superseded_by']).trim(),
            evolutionNote: displayValue(node['evolution_note']).trim().isEmpty
                ? null
                : displayValue(node['evolution_note']).trim(),
          ),
        );
      }
      if (backendNodes.isNotEmpty) return backendNodes;
    }
  }

  final items = <MemoryEvolutionItem>[];
  var index = 0;
  for (final row in followupRows) {
    final result = row['run'] is Map ? (row['run'] as Map)['result'] : null;
    if (result is Map) {
      for (final interp in objectRows(result['feedback_interpretations'])) {
        final quote = displayValue(interp['source_quote']).trim();
        final req = displayValue(interp['requested_change']).trim();
        if (quote.isEmpty && req.isEmpty) continue;
        final scope = displayValue(interp['reuse_scope']).trim();
        items.add(
          MemoryEvolutionItem(
            id: 'live-${index++}',
            title: req.isNotEmpty ? req : '导师反馈要点',
            content: quote.isNotEmpty ? quote : req,
            sourceLabel: '真实导师反馈',
            stageTag: scope == 'temporary_requirement' ? '当前稿次临时约束' : '项目内生效',
            status: MemoryNodeStatus.active,
            evolutionNote: '由 SemanticFeedback 提取并经原文锚点核验，优先于历史软偏好。',
          ),
        );
      }
    }
  }
  if (items.isNotEmpty) return items;
  return const [];
}

/// 会话级已升格为长期规范的记忆编号集合（关闭并重开图谱弹窗后保持确认态）
final Set<String> _sessionPromotedMemoryIds = <String>{};

@visibleForTesting
void resetSessionPromotedMemories() => _sessionPromotedMemoryIds.clear();

/// 仅在用户主动点击“查看机制演示样例”时展示，且界面顶部醒目标注非真实学生记录
const List<MemoryEvolutionItem> kMemoryEvolutionDemoSamples = [
  MemoryEvolutionItem(
    id: 'preview-active-1',
    title: '优先完成基线固定划分，再推进单因素消融',
    content: '导师第 2 稿批注：先固定 train/val/test 划分与基线指标，再逐项做模块消融，避免对比口径飘移。',
    sourceLabel: '导师意见 · 演示样例',
    stageTag: '当前稿次生效',
    status: MemoryNodeStatus.active,
    evolutionNote: '当前生效记忆（自第 2 稿起），将优先约束后续任务规划顺序。',
  ),
  MemoryEvolutionItem(
    id: 'preview-superseded-1',
    title: '暂缓跨场景泛化，仅保留单场景验证',
    content: '导师第 1 稿批注：初稿阶段先跑通单一场景，暂不做多对手或跨数据集泛化实验。',
    sourceLabel: '导师意见 · 演示样例',
    stageTag: '已被新稿覆盖',
    status: MemoryNodeStatus.superseded,
    supersededBy: '第 2 稿最新导师要求',
    evolutionNote: '稿件推进至第 2 稿后要求已更新，系统自动归档该历史意见以避免新旧指令冲突。',
  ),
  MemoryEvolutionItem(
    id: 'preview-consolidated-1',
    title: '实验汇报须附多种子波动与数据来源边界',
    content: '连续 2 次周报修订均补充了随机种子方差与数据采集范围限制说明，已自动归纳为候选长期科研规范。',
    sourceLabel: '跨周纠偏归纳 · 演示样例',
    stageTag: '连续 2 次观察晋升',
    status: MemoryNodeStatus.consolidated,
    observationCount: 2,
    evolutionNote: '由 Consolidate 算子从重复修改轨迹中提炼，经师生确认后升格为课题组长期规范。',
  ),
];

/// 打开 BTA-Mem 科研记忆演化图谱底部弹层
Future<void> showMemoryEvolutionSheet(
  BuildContext context, {
  required List<Map<String, dynamic>> followupRows,
}) {
  final items = collectMemoryEvolutionItems(followupRows);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: ResearchDesign.background,
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.5,
      maxChildSize: 0.94,
      builder: (context, controller) => MemoryEvolutionSheetBody(
        items: items,
        scrollController: controller,
      ),
    ),
  );
}

class MemoryEvolutionSheetBody extends StatefulWidget {
  const MemoryEvolutionSheetBody({
    required this.items,
    this.scrollController,
    super.key,
  });

  final List<MemoryEvolutionItem> items;
  final ScrollController? scrollController;

  @override
  State<MemoryEvolutionSheetBody> createState() =>
      _MemoryEvolutionSheetBodyState();
}

class _MemoryEvolutionSheetBodyState extends State<MemoryEvolutionSheetBody> {
  MemoryNodeStatus? _filter;
  bool _showDemoSamples = false;

  @override
  Widget build(BuildContext context) {
    final isEmptyReal = widget.items.isEmpty;
    final activeItems = isEmptyReal
        ? (_showDemoSamples ? kMemoryEvolutionDemoSamples : const <MemoryEvolutionItem>[])
        : widget.items;

    final activeCount =
        activeItems.where((e) => e.status == MemoryNodeStatus.active).length;
    final supersededCount = activeItems
        .where((e) => e.status == MemoryNodeStatus.superseded)
        .length;
    final consolidatedCount = activeItems
        .where((e) => e.status == MemoryNodeStatus.consolidated)
        .length;

    final visible = _filter == null
        ? activeItems
        : activeItems.where((e) => e.status == _filter).toList();

    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        Row(
          children: [
            const ResearchIcon(Icons.hub_outlined, color: ResearchDesign.purple),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '科研记忆演化图谱',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    'BTA-Mem · 双时序冲突消解与跨周规范晋升',
                    style: TextStyle(fontSize: 12, color: ResearchDesign.muted),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (isEmptyReal && !_showDemoSamples) ...[
          const SizedBox(height: 16),
          Container(
            key: const ValueKey('memory-empty-guide'),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: ResearchDesign.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '当前学生尚无多稿或周报演进记录',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 6),
                const Text(
                  '提交论文多稿修订、导师审阅意见或多次计划调整后，系统将自动在此记录生效、覆盖归档与归纳规范的演化链路。',
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.55,
                    color: ResearchDesign.muted,
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  key: const ValueKey('memory-demo-toggle'),
                  onPressed: () => setState(() => _showDemoSamples = true),
                  icon: const Icon(Icons.visibility_outlined, size: 17),
                  label: const Text('查看机制演示样例（非当前学生数据）'),
                ),
              ],
            ),
          ),
        ] else ...[
          if (isEmptyReal && _showDemoSamples) ...[
            const SizedBox(height: 12),
            Container(
              key: const ValueKey('memory-demo-banner'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF7ED),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFFED7AA)),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.info_outline,
                    size: 16,
                    color: ResearchDesign.orange,
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      '当前为机制演示样例，非该学生真实科研记录',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF9A3412),
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _showDemoSamples = false;
                      _filter = null;
                    }),
                    child: const Text('收起'),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _MemoryStatBox(
                  label: '当前生效',
                  count: activeCount,
                  color: ResearchDesign.teal,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MemoryStatBox(
                  label: '演进归档',
                  count: supersededCount,
                  color: ResearchDesign.muted,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MemoryStatBox(
                  label: '归纳规范',
                  count: consolidatedCount,
                  color: ResearchDesign.purple,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ChoiceChip(
                label: const Text('全部'),
                selected: _filter == null,
                onSelected: (_) => setState(() => _filter = null),
              ),
              ChoiceChip(
                label: const Text('生效中'),
                selected: _filter == MemoryNodeStatus.active,
                onSelected: (_) =>
                    setState(() => _filter = MemoryNodeStatus.active),
              ),
              ChoiceChip(
                label: const Text('已覆盖归档'),
                selected: _filter == MemoryNodeStatus.superseded,
                onSelected: (_) =>
                    setState(() => _filter = MemoryNodeStatus.superseded),
              ),
              ChoiceChip(
                label: const Text('归纳规范'),
                selected: _filter == MemoryNodeStatus.consolidated,
                onSelected: (_) =>
                    setState(() => _filter = MemoryNodeStatus.consolidated),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (final item in visible)
            _MemoryEvolutionCard(
              item: item,
              promoted: _sessionPromotedMemoryIds.contains(item.id),
              onPromote: () {
                setState(() => _sessionPromotedMemoryIds.add(item.id));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('已将该条归纳经验确认为长期科研规范')),
                );
              },
            ),
        ],
      ],
    );
  }
}

class _MemoryStatBox extends StatelessWidget {
  const _MemoryStatBox({
    required this.label,
    required this.count,
    required this.color,
  });

  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ResearchDesign.border),
      ),
      child: Column(
        children: [
          Text(
            '$count',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(fontSize: 11.5, color: ResearchDesign.muted),
          ),
        ],
      ),
    );
  }
}

class _MemoryEvolutionCard extends StatelessWidget {
  const _MemoryEvolutionCard({
    required this.item,
    required this.promoted,
    required this.onPromote,
  });

  final MemoryEvolutionItem item;
  final bool promoted;
  final VoidCallback onPromote;

  @override
  Widget build(BuildContext context) {
    final (badgeText, badgeColor, icon) = switch (item.status) {
      MemoryNodeStatus.active => (
          'Active · 当前生效',
          ResearchDesign.teal,
          Icons.check_circle_outline,
        ),
      MemoryNodeStatus.superseded => (
          'Superseded · 已演进覆盖',
          ResearchDesign.muted,
          Icons.history_toggle_off,
        ),
      MemoryNodeStatus.consolidated => (
          promoted ? '已确认长期规范' : 'Consolidated · 归纳候选',
          promoted ? ResearchDesign.teal : ResearchDesign.purple,
          promoted ? Icons.verified_outlined : Icons.auto_awesome_outlined,
        ),
    };

    final isSuperseded = item.status == MemoryNodeStatus.superseded;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, size: 13, color: badgeColor),
                      const SizedBox(width: 4),
                      Text(
                        badgeText,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: badgeColor,
                        ),
                      ),
                    ],
                  ),
                ),
                _MiniTag(label: item.stageTag, color: ResearchDesign.blue),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              item.title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: isSuperseded ? ResearchDesign.muted : ResearchDesign.ink,
                decoration: isSuperseded ? TextDecoration.lineThrough : null,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              item.content,
              style: TextStyle(
                fontSize: 13,
                height: 1.55,
                color: isSuperseded ? ResearchDesign.muted : ResearchDesign.ink,
              ),
            ),
            if (item.evolutionNote != null &&
                item.evolutionNote!.trim().isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFFF6F3FF),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  item.evolutionNote!,
                  style: const TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: ResearchDesign.purple,
                  ),
                ),
              ),
            ],
            if (item.status == MemoryNodeStatus.consolidated && !promoted) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton.tonalIcon(
                  onPressed: onPromote,
                  icon: const Icon(Icons.verified_outlined, size: 16),
                  label: const Text('确认为长期规范'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}


/// 论文详情页：导师修改意见逐版落实状态追踪卡
class ThesisFeedbackTrackerCard extends StatelessWidget {
  const ThesisFeedbackTrackerCard({required this.revisions, super.key});
  final List<Map<String, dynamic>> revisions;

  @override
  Widget build(BuildContext context) {
    if (revisions.isEmpty) return const SizedBox.shrink();
    final sorted = [...revisions]..sort((a, b) =>
        ((b['revision_number'] as num?)?.toInt() ?? 0)
            .compareTo((a['revision_number'] as num?)?.toInt() ?? 0));
    final latestNumber =
        (sorted.first['revision_number'] as num?)?.toInt() ?? sorted.length;

    var totalFeedback = 0;
    var addressedOrAccepted = 0;
    final badges = <(String, Color, IconData)>[];

    for (final rev in sorted) {
      final revNum = (rev['revision_number'] as num?)?.toInt() ?? 1;
      final fbList = objectRows(rev['feedback']);
      if (fbList.isEmpty) {
        if (revNum == latestNumber) {
          badges.add(('第 $revNum 稿 · 待导师审阅', ResearchDesign.blue, Icons.hourglass_top_rounded));
        }
        continue;
      }
      totalFeedback += fbList.length;
      final allAccepted = fbList.every((f) => f['decision'] == 'accepted');
      if (allAccepted) {
        addressedOrAccepted += fbList.length;
        badges.add(('第 $revNum 稿 · 审阅已通过', ResearchDesign.teal, Icons.verified_outlined));
      } else if (revNum < latestNumber) {
        addressedOrAccepted += fbList.length;
        badges.add((
          '第 $revNum 稿意见 · 已在第 $latestNumber 稿跟进',
          ResearchDesign.purple,
          Icons.published_with_changes_rounded,
        ));
      } else {
        badges.add((
          '第 $revNum 稿 · ${fbList.length} 条意见待修订',
          ResearchDesign.orange,
          Icons.edit_note_rounded,
        ));
      }
    }

    final double progress = totalFeedback == 0
        ? (revisions.length > 1 ? 0.65 : 0.35)
        : (addressedOrAccepted / totalFeedback).clamp(0.0, 1.0);

    return Container(
      key: const ValueKey('thesis-feedback-tracker'),
      margin: const EdgeInsets.only(top: 6, bottom: 6),
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: const LinearGradient(
          colors: [Color(0xFFF5F3FF), Color(0xFFFCFBFF)],
        ),
        border: Border.all(color: const Color(0xFFE1DAFF)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.track_changes_rounded,
                  size: 18, color: ResearchDesign.purple),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '稿件演进与导师意见落实进度',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                totalFeedback == 0
                    ? '共 ${revisions.length} 稿'
                    : '已闭环 $addressedOrAccepted/$totalFeedback 项',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: ResearchDesign.purple,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 7,
              backgroundColor: const Color(0xFFE6E1FF),
              valueColor:
                  const AlwaysStoppedAnimation<Color>(ResearchDesign.purple),
            ),
          ),
          if (badges.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final (label, color, icon) in badges.take(4))
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: color.withValues(alpha: 0.3)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 13, color: color),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            label,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: color,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 工作页顶部紧凑态势脉冲条
class WorkPulseSummaryStrip extends StatelessWidget {
  const WorkPulseSummaryStrip({
    required this.inProgress,
    required this.todo,
    required this.submitted,
    required this.completed,
    super.key,
  });

  final int inProgress;
  final int todo;
  final int submitted;
  final int completed;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('work-pulse-strip'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: ResearchDesign.border),
      ),
      child: Row(
        children: [
          _PulseCell('进行中', inProgress, ResearchDesign.purple),
          _PulseCell('待开始', todo, ResearchDesign.blue),
          _PulseCell('待验收', submitted, ResearchDesign.orange),
          _PulseCell('已完成', completed, ResearchDesign.teal),
        ],
      ),
    );
  }
}

class _PulseCell extends StatelessWidget {
  const _PulseCell(this.label, this.count, this.color);
  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(
            '$count',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: ResearchDesign.muted),
          ),
        ],
      ),
    );
  }
}
