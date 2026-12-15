import 'package:flutter/material.dart';

import '../../core/auth_service.dart';

Color roleColor(UserRole role) {
  switch (role) {
    case UserRole.viewer:
      return const Color(0xFF64748B);
    case UserRole.engineer:
      return const Color(0xFF2563EB);
    case UserRole.admin:
      return const Color(0xFFF97316);
  }
}

Color roleTint(UserRole role) {
  switch (role) {
    case UserRole.viewer:
      return const Color(0xFFF1F5F9);
    case UserRole.engineer:
      return const Color(0xFFEFF6FF);
    case UserRole.admin:
      return const Color(0xFFFFF7ED);
  }
}

IconData roleIcon(UserRole role) {
  switch (role) {
    case UserRole.viewer:
      return Icons.visibility_outlined;
    case UserRole.engineer:
      return Icons.engineering_outlined;
    case UserRole.admin:
      return Icons.admin_panel_settings_outlined;
  }
}

class RoleBadge extends StatelessWidget {
  final UserRole role;
  final bool compact;

  const RoleBadge({super.key, required this.role, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final color = roleColor(role);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 10, vertical: compact ? 3 : 5),
      decoration: BoxDecoration(
        color: roleTint(role),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(roleIcon(role), size: compact ? 12 : 14, color: color),
          const SizedBox(width: 5),
          Text(
            role.label,
            style: TextStyle(
              fontSize: compact ? 10.5 : 12,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
