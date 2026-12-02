import 'package:flutter/material.dart';
import 'package:lucide_flutter/lucide_flutter.dart';

/// Clarify known legacy wording without changing saved research material.
String researchCopy(String text) {
  const replacements = {
    '结合1的研究范围说明（程序输入非真实）和2的观测表结构，撰写方法部分与局限部分（数据来源限制、结论不可外推至真实食堂）。':
        '参考已整理的研究范围和数据表，写清研究方法与局限。数据由程序生成，并非真实采集，因此结果不能直接代表真实食堂的情况。',
    '提交一段文字，明确写出数据来源、平均值与中位数的用途说明，以及研究限制':
        '写一段说明，交代数据来自哪里、为什么使用平均值和中位数，以及结果有哪些局限',
    '程序输入非真实': '数据由程序生成，并非真实采集',
    '观测表结构': '数据表中记录了哪些内容',
    '数据来源限制、结论不可外推至真实食堂': '说明数据来自哪里，并注明这些结果不能直接代表真实食堂的情况',
    '平均值与中位数的用途说明': '为什么同时使用平均值和中位数',
    '研究限制': '这项研究的局限',
    '口径说明': '计算方式说明',
    '结合1的研究范围说明': '参考前面整理的研究范围',
    '和2的': '以及前面整理的',
    '方法部分与局限部分': '研究方法和研究局限两部分',
    'Agent审批创建任务': 'AI 建议已确认，任务已创建',
  };
  var result = text;
  for (final entry in replacements.entries) {
    result = result.replaceAll(entry.key, entry.value);
  }
  return result;
}

/// Content-driven columns; narrow windows retain a single reading order.
class ResearchColumns extends StatelessWidget {
  const ResearchColumns(
      {required this.children, this.minWidth = 400, super.key});
  final List<Widget> children;
  final double minWidth;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final columns = ((box.maxWidth + 16) / (minWidth + 16))
            .floor()
            .clamp(1, children.length);
        final width = (box.maxWidth - (columns - 1) * 16) / columns;
        return Wrap(spacing: 16, runSpacing: 16, children: [
          for (final child in children) SizedBox(width: width, child: child),
        ]);
      });
}

abstract final class ResearchDesign {
  static const ink = Color(0xFF171A2B);
  static const purple = Color(0xFF5740F7);
  static const accent = purple;
  static const accentSoft = Color(0xFFF0EDFF);
  static const teal = Color(0xFF42AE94);
  static const orange = Color(0xFFF09A43);
  static const blue = Color(0xFF6883E8);
  static const red = Color(0xFFED7779);
  static const danger = Color(0xFFD45A3A);
  static const muted = Color(0xFF737789);
  static const background = Color(0xFFF7F8FC);
  static const border = Color(0xFFE6E8F0);
  static const surface = Colors.white;
  static const radius = BorderRadius.all(Radius.circular(12));
  static const metricStyle = TextStyle(
      fontSize: 26,
      height: 1.2,
      fontWeight: FontWeight.w600,
      color: ink,
      fontFeatures: [FontFeature.tabularFigures()]);

  static ThemeData theme({bool desktop = false}) {
    final shape = RoundedRectangleBorder(borderRadius: radius);
    final buttons = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
      padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 20, vertical: 12)),
      shape: WidgetStatePropertyAll(shape),
      animationDuration: const Duration(milliseconds: 140),
      textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.focused)) {
          return accent.withValues(alpha: .18);
        }
        if (states.contains(WidgetState.pressed)) {
          return accent.withValues(alpha: .14);
        }
        if (states.contains(WidgetState.hovered)) {
          return accent.withValues(alpha: .07);
        }
        return null;
      }),
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: ColorScheme.fromSeed(
          seedColor: accent,
          primary: accent,
          surface: surface,
          onSurface: ink,
          error: red,
          outline: muted,
          outlineVariant: border,
          primaryContainer: accentSoft,
          onPrimaryContainer: accent),
      scaffoldBackgroundColor: background,
      visualDensity: VisualDensity.standard,
      textTheme: ThemeData.light()
          .textTheme
          .apply(bodyColor: ink, displayColor: ink)
          .copyWith(
              headlineSmall:
                  const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.w700,
                      height: 1.3,
                      letterSpacing: -.5,
                      color: ink),
              titleLarge: const TextStyle(
                  fontSize: 20, fontWeight: FontWeight.w600, color: ink),
              titleMedium: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w600, color: ink),
              bodyMedium:
                  const TextStyle(fontSize: 14, height: 1.6, color: ink),
              bodySmall:
                  const TextStyle(fontSize: 13, height: 1.5, color: muted),
              labelLarge: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w600, color: ink)),
      appBarTheme: const AppBarTheme(
          backgroundColor: background,
          foregroundColor: ink,
          elevation: 0,
          scrolledUnderElevation: 0,
          centerTitle: false,
          titleTextStyle:
              TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: ink)),
      cardTheme: CardThemeData(
          color: surface,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          clipBehavior: Clip.antiAlias,
          margin: const EdgeInsets.symmetric(vertical: 6),
          shape: shape.copyWith(side: const BorderSide(color: border))),
      dividerTheme: const DividerThemeData(color: border, thickness: 1),
      listTileTheme: const ListTileThemeData(
          contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          iconColor: muted,
          titleTextStyle:
              TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: ink)),
      filledButtonTheme: FilledButtonThemeData(
          style: buttons.copyWith(
              overlayColor: WidgetStateProperty.resolveWith(
                  (states) => states.contains(WidgetState.focused)
                      ? Colors.white.withValues(alpha: .25)
                      : states.contains(WidgetState.pressed)
                          ? Colors.white.withValues(alpha: .18)
                          : states.contains(WidgetState.hovered)
                              ? Colors.white.withValues(alpha: .1)
                              : null))),
      outlinedButtonTheme: OutlinedButtonThemeData(
          style: buttons.copyWith(
              side: WidgetStateProperty.resolveWith((states) => BorderSide(
                  color: states.contains(WidgetState.focused) ? accent : border,
                  width: states.contains(WidgetState.focused) ? 2 : 1)))),
      textButtonTheme: TextButtonThemeData(style: buttons),
      iconButtonTheme: IconButtonThemeData(
          style: ButtonStyle(
              minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
              shape: WidgetStatePropertyAll(shape))),
      inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: surface,
          contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          hintStyle: TextStyle(color: muted, fontSize: 14),
          labelStyle: TextStyle(color: muted),
          border: OutlineInputBorder(
              borderRadius: radius, borderSide: BorderSide(color: border)),
          enabledBorder: OutlineInputBorder(
              borderRadius: radius, borderSide: BorderSide(color: border)),
          focusedBorder: OutlineInputBorder(
              borderRadius: radius,
              borderSide: BorderSide(color: accent, width: 2)),
          errorBorder: OutlineInputBorder(
              borderRadius: radius, borderSide: BorderSide(color: red)),
          focusedErrorBorder: OutlineInputBorder(
              borderRadius: radius,
              borderSide: BorderSide(color: red, width: 2))),
      navigationBarTheme: NavigationBarThemeData(
          backgroundColor: surface,
          surfaceTintColor: Colors.transparent,
          height: 72,
          elevation: 0,
          indicatorColor: accentSoft,
          labelTextStyle: WidgetStateProperty.resolveWith((states) => TextStyle(
              fontSize: 13,
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w600
                  : FontWeight.w400,
              color: states.contains(WidgetState.selected) ? accent : muted)),
          iconTheme: WidgetStateProperty.resolveWith((states) => IconThemeData(
              size: 21,
              color: states.contains(WidgetState.selected) ? accent : muted))),
      navigationRailTheme: const NavigationRailThemeData(
          backgroundColor: surface,
          indicatorColor: accentSoft,
          selectedIconTheme: IconThemeData(color: accent, size: 21),
          unselectedIconTheme: IconThemeData(color: muted, size: 21),
          selectedLabelTextStyle:
              TextStyle(color: accent, fontWeight: FontWeight.w600),
          unselectedLabelTextStyle: TextStyle(color: muted)),
      segmentedButtonTheme: SegmentedButtonThemeData(
          style: ButtonStyle(
              minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
              side: const WidgetStatePropertyAll(BorderSide(color: border)),
              shape: WidgetStatePropertyAll(shape))),
      chipTheme: ChipThemeData(
          backgroundColor: surface,
          selectedColor: accentSoft,
          side: const BorderSide(color: border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          labelStyle: const TextStyle(color: ink, fontSize: 13),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
          color: accent, linearTrackColor: border),
      snackBarTheme: SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
          backgroundColor: ink,
          shape: shape),
      dialogTheme: DialogThemeData(
          constraints: desktop
              ? const BoxConstraints(minWidth: 560, maxWidth: 720)
              : null,
          backgroundColor: surface,
          surfaceTintColor: Colors.transparent,
          shape: shape),
      bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: surface,
          surfaceTintColor: Colors.transparent,
          showDragHandle: true,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)))),
      tooltipTheme:
          const TooltipThemeData(waitDuration: Duration(milliseconds: 400)),
    );
  }
}

class ResearchHero extends StatelessWidget {
  const ResearchHero(
      {required this.title,
      required this.description,
      required this.action,
      required this.onTap,
      super.key});
  final String title, description, action;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
          color: ResearchDesign.accentSoft,
          borderRadius: ResearchDesign.radius,
          border: Border.all(color: ResearchDesign.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: Theme.of(context).textTheme.titleLarge),
        if (description.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(description, style: const TextStyle(color: ResearchDesign.muted))
        ],
        const SizedBox(height: 16),
        FilledButton.icon(
            onPressed: onTap,
            label: Text(action),
            icon: const Icon(LucideIcons.arrowRight, size: 16))
      ]));
}

class ResearchIcon extends StatelessWidget {
  const ResearchIcon(this.icon,
      {this.color = ResearchDesign.accent, super.key});
  final IconData icon;
  final Color color;
  @override
  Widget build(BuildContext context) => Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
          color: color.withValues(alpha: .07),
          borderRadius: BorderRadius.circular(8)),
      child: Icon(icon, color: color, size: 20));
}

class ResearchPanel extends StatelessWidget {
  const ResearchPanel(
      {required this.title,
      required this.child,
      this.icon = LucideIcons.fileText,
      this.color = ResearchDesign.accent,
      this.action,
      super.key});
  final String title;
  final Widget child;
  final Widget? action;
  final IconData icon;
  final Color color;
  @override
  Widget build(BuildContext context) => Card(
      child: Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(title,
                      style: Theme.of(context).textTheme.titleMedium)),
              if (action != null) action!
            ]),
            const SizedBox(height: 16),
            child
          ])));
}

class ResearchEmpty extends StatelessWidget {
  const ResearchEmpty(this.message, {this.icon = LucideIcons.inbox, super.key});
  final String message;
  final IconData icon;
  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.all(24),
      child: Column(children: [
        Icon(icon, color: ResearchDesign.muted, size: 24),
        const SizedBox(height: 12),
        Text(message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: ResearchDesign.muted))
      ]));
}

bool isSystemRecord(String text) => text.contains('本机演示') || text.contains('由用户明确要求创建') || text.contains('预设事件不代表真实采集');
