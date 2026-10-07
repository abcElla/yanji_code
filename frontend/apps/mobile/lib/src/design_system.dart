import 'package:flutter/material.dart';

abstract final class ResearchDesign {
  static const ink = Color(0xFF171A2B);
  static const purple = Color(0xFF5740F7);
  static const background = Color(0xFFF7F8FC);
  static const border = Color(0xFFE6E8F0);
  static ThemeData theme() => ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
            seedColor: purple, primary: purple, surface: Colors.white),
        scaffoldBackgroundColor: background,
        textTheme: ThemeData.light()
            .textTheme
            .apply(bodyColor: ink, displayColor: ink),
        appBarTheme: const AppBarTheme(
            backgroundColor: background,
            foregroundColor: ink,
            elevation: 0,
            scrolledUnderElevation: 0,
            centerTitle: false),
        cardTheme: const CardThemeData(
            color: Colors.white,
            elevation: 0,
            margin: EdgeInsets.symmetric(vertical: 6),
            shape: RoundedRectangleBorder(
                side: BorderSide(color: border),
                borderRadius: BorderRadius.all(Radius.circular(16)))),
        dividerTheme: const DividerThemeData(color: border, thickness: 1),
        listTileTheme: const ListTileThemeData(
            contentPadding: EdgeInsets.symmetric(horizontal: 18, vertical: 6)),
        filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                textStyle: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w600))),
        outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                side: const BorderSide(color: border),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)))),
        navigationBarTheme: const NavigationBarThemeData(
            backgroundColor: Colors.white,
            indicatorColor: Color(0xFFF0EDFF),
            height: 72),
        inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.all(16),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: border)),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: border))),
      );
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
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            gradient: const LinearGradient(
                colors: [Color(0xFF171A2B), Color(0xFF6550D8)])),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [
            Icon(Icons.auto_awesome, color: Color(0xFFD7CEFF), size: 18),
            SizedBox(width: 8),
            Text('AI 科研导师',
                style: TextStyle(
                    color: Color(0xFFD7CEFF), fontWeight: FontWeight.w600))
          ]),
          const SizedBox(height: 16),
          Text(title,
              style: const TextStyle(
                  fontSize: 22,
                  height: 1.4,
                  color: Colors.white,
                  fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          Text(description,
              style: const TextStyle(color: Color(0xFFE0DCFA), height: 1.7)),
          const SizedBox(height: 16),
          TextButton(
              onPressed: onTap,
              style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: Colors.white.withValues(alpha: .14)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(action),
                const SizedBox(width: 12),
                const Icon(Icons.arrow_forward, size: 16)
              ])),
        ]),
      );
}
