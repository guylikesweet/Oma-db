import 'package:flutter/material.dart';

import '../data/app_session.dart';

/// Shared account identity treatment for the dashboard and profile page.
/// Admin badges sit above the name; staff badges sit below it.
class UserIdentityBadge extends StatelessWidget {
  const UserIdentityBadge({
    super.key,
    required this.username,
    required this.isAdmin,
    required this.isPrimaryAdmin,
    required this.nameStyle,
    this.alignment = CrossAxisAlignment.start,
    this.gap = 4,
    this.adminBadgeBackground = const Color(0xFFFF8A32),
    this.adminBadgeForeground = Colors.white,
    this.staffBadgeBackground = const Color(0xFFEAF3EE),
    this.staffBadgeForeground = const Color(0xFF235742),
  });

  final String username;
  final bool isAdmin;
  final bool isPrimaryAdmin;
  final TextStyle nameStyle;
  final CrossAxisAlignment alignment;
  final double gap;
  final Color adminBadgeBackground;
  final Color adminBadgeForeground;
  final Color staffBadgeBackground;
  final Color staffBadgeForeground;

  @override
  Widget build(BuildContext context) {
    final label = isPrimaryAdmin
        ? 'PRIMARY ADMIN'
        : isAdmin
            ? 'ADMIN'
            : 'STAFF';
    final badge = Semantics(
      label: '$label account badge',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: isAdmin ? adminBadgeBackground : staffBadgeBackground,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: isAdmin
                ? adminBadgeBackground.withValues(alpha: .9)
                : staffBadgeForeground.withValues(alpha: .18),
          ),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: TextStyle(
            color: isAdmin ? adminBadgeForeground : staffBadgeForeground,
            fontSize: 8,
            fontWeight: FontWeight.w900,
            letterSpacing: .9,
            height: 1.15,
          ),
        ),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: alignment,
      children: [
        if (isAdmin) badge,
        if (isAdmin) SizedBox(height: gap),
        Text(
          AppSession.formatUsername(username),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: nameStyle,
        ),
        if (!isAdmin) SizedBox(height: gap),
        if (!isAdmin) badge,
      ],
    );
  }
}
