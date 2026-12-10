import 'package:flutter/material.dart';

abstract final class GuardianStyle {
  static const background = Color(0xff10162a),
      panel = Color(0xff182139),
      line = Color(0xff303950),
      ink = Color(0xffedf2ff),
      accent = Color(0xff4fc3f7),
      danger = Color(0xffff9ca9);
  static ThemeData get theme => ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: background,
    colorScheme: const ColorScheme.dark(
      primary: accent,
      surface: background,
      onSurface: ink,
      secondary: Color(0xff4fc3f7),
    ),
    textTheme: const TextTheme(
      bodyMedium: TextStyle(fontSize: 14, height: 1.55, color: ink),
      bodyLarge: TextStyle(fontSize: 14, height: 1.55, color: ink),
      bodySmall: TextStyle(
        fontSize: 12,
        height: 1.55,
        color: Color(0xffbfc5d5),
      ),
      titleMedium: TextStyle(
        fontSize: 16,
        height: 1.4,
        fontWeight: FontWeight.w600,
        color: ink,
      ),
      titleLarge: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: ink,
      ),
      labelLarge: TextStyle(fontSize: 14),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: panel,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: line),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: panel,
      selectedColor: const Color(0xff4fc3f7).withValues(alpha: .18),
      labelStyle: const TextStyle(color: ink, fontSize: 13),
      side: const BorderSide(color: line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    dividerColor: line,
  );
}

class GTitle extends StatelessWidget {
  final String text;
  final Color? color;
  final double size;
  const GTitle(this.text, {super.key, this.color, this.size = 16});
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: TextStyle(
      fontSize: size,
      fontWeight: FontWeight.w600,
      height: 1.4,
      color: color ?? GuardianStyle.ink,
    ),
  );
}

class GSmall extends StatelessWidget {
  final String text;
  const GSmall(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(
      fontSize: 12,
      height: 1.55,
      color: Color(0xffbfc5d5),
    ),
  );
}

class GStack extends StatelessWidget {
  final List<Widget> children;
  final double gap;
  const GStack({super.key, required this.children, this.gap = 14});
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (int i = 0; i < children.length; i++) ...[
        if (i > 0) SizedBox(height: gap),
        children[i],
      ],
    ],
  );
}

class GEntry extends StatelessWidget {
  final Widget child;
  const GEntry({super.key, required this.child});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(vertical: 14),
    decoration: const BoxDecoration(
      border: Border(top: BorderSide(color: GuardianStyle.line)),
    ),
    child: child,
  );
}

class GButton extends StatelessWidget {
  final String text;
  final VoidCallback? action;
  final bool primary;
  const GButton(this.text, this.action, {super.key, this.primary = false});
  @override
  Widget build(BuildContext context) => OutlinedButton(
    onPressed: action,
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(0, 42),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      backgroundColor: primary ? const Color(0xff236b9b) : GuardianStyle.panel,
      foregroundColor: GuardianStyle.ink,
      textStyle: const TextStyle(fontSize: 13, height: 1.4),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(primary ? 14 : 12),
      ),
      side: BorderSide(
        color: primary ? const Color(0xff236b9b) : GuardianStyle.line,
      ),
    ),
    child: Text(text, textAlign: TextAlign.center),
  );
}

class GAction extends StatelessWidget {
  final String text;
  final VoidCallback? action;
  const GAction(this.text, this.action, {super.key});
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: TextButton(
      onPressed: action,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(vertical: 9),
        minimumSize: const Size(0, 36),
        foregroundColor: GuardianStyle.accent,
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      ),
      child: Text(text),
    ),
  );
}
