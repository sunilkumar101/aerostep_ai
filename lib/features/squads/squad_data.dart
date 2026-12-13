import 'package:flutter/material.dart';

import '../../design_system/design_system.dart';

/// Avatar fill for the current user (readable on light and espresso-dark).
const youAvatarColors = [Color(0xFF7A3000), AeroColors.tangerineDeep];

String initialsOf(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  final first = parts.first.characters.first.toUpperCase();
  if (parts.length == 1) return first;
  return first + parts.last.characters.first.toUpperCase();
}

/// "Updated today" style label for a friend's last manual entry.
String updatedLabel(DateTime updatedAtUtc, {DateTime? now}) {
  final today = DateUtils.dateOnly(now ?? DateTime.now());
  final day = DateUtils.dateOnly(updatedAtUtc.toLocal());
  final days = (today.difference(day).inHours / 24).round(); // DST-safe
  if (days <= 0) return 'Updated today';
  if (days == 1) return 'Updated yesterday';
  if (days < 7) return 'Updated $days days ago';
  return 'Updated over a week ago';
}
