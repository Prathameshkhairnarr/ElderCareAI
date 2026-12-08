import 'package:flutter/material.dart';

import '../app_colors.dart';

/// A titled content card — the repeating building block of the detail and
/// dashboard screens.
///
/// Both the elder and guardian sides had their own private copy of this
/// (`_sectionCard` in elder_detail_screen.dart, and equivalents elsewhere),
/// each painting a hardcoded `_cardBg` with its own radius and padding. The
/// copies had already drifted, which is why "the same UI everywhere" could
/// not be achieved by editing colours alone.
///
/// Padding, radius and the icon-chip treatment live here so every screen
/// gets the same geometry, and the colours come from the theme so light mode
/// works.
class SectionCard extends StatelessWidget {
  final String title;
  final IconData icon;

  /// Accent for the icon chip. Pass a semantic token
  /// (`context.colors.success`) or the brand primary; defaults to primary.
  final Color? iconColor;

  final Widget child;

  /// Optional control on the title row — typically an [SectionAction].
  final Widget? trailing;

  /// Outer padding. The default matches the screens' existing rhythm:
  /// 20 on the sides, 20 above, nothing below, so a column of cards spaces
  /// itself evenly.
  final EdgeInsetsGeometry margin;

  const SectionCard({
    super.key,
    required this.title,
    required this.icon,
    required this.child,
    this.iconColor,
    this.trailing,
    this.margin = const EdgeInsets.fromLTRB(20, 20, 20, 0),
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final accent = iconColor ?? Theme.of(context).colorScheme.primary;

    return Padding(
      padding: margin,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: c.cardSurface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: c.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, color: accent, size: 16),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: c.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
            const SizedBox(height: 14),
            child,
          ],
        ),
      ),
    );
  }
}

/// The small tinted pill used on a [SectionCard] title row — "Add", "Edit",
/// "View all".
class SectionAction extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color? color;
  final VoidCallback? onTap;

  const SectionAction({
    super.key,
    required this.label,
    this.icon,
    this.color,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = color ?? Theme.of(context).colorScheme.primary;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, color: accent, size: 16),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                color: accent,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Placeholder text for an empty section, so "nothing here yet" reads the
/// same everywhere.
class SectionEmpty extends StatelessWidget {
  final String message;
  const SectionEmpty(this.message, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Text(
        message,
        style: TextStyle(color: context.colors.textSecondary, fontSize: 13),
      ),
    );
  }
}
