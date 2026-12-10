import 'package:flutter/material.dart';
import '../screens/guardian_demo_style.dart';

/// Shared card treatment for guardian actions and real care records.
class GuardianCareCard extends StatelessWidget {
  final IconData icon;
  final String title, subtitle;
  final String? label;
  final Color color;
  final VoidCallback? onTap;
  final Widget? footer;
  const GuardianCareCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.label,
    this.color = GuardianStyle.accent,
    this.onTap,
    this.footer,
  });
  @override
  Widget build(BuildContext context) => Material(
    color: GuardianStyle.panel,
    borderRadius: BorderRadius.circular(22),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(11),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: color, size: 24),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (onTap != null)
                  Icon(Icons.arrow_outward_rounded, color: color, size: 20),
              ],
            ),
            if (subtitle.isNotEmpty) ...[
              const SizedBox(height: 12),
              GSmall(subtitle),
            ],
            if (label != null) ...[
              const SizedBox(height: 12),
              Text(
                label!,
                style: TextStyle(color: color, fontWeight: FontWeight.w600),
              ),
            ],
            if (footer != null) ...[const SizedBox(height: 16), footer!],
          ],
        ),
      ),
    ),
  );
}
