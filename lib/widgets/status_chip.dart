import 'package:flutter/material.dart';

import '../services/chapter_service.dart';

/// The fixed colors for the three chapter statuses.
///
/// Pending is grey, For Revision is orange, Approved is green. The same
/// colors are used everywhere a status is shown.
class ChapterStatusColors {
  const ChapterStatusColors._();

  /// The pale color behind the status label.
  static Color background(String status) {
    switch (status) {
      case 'for_revision':
        return Colors.orange.shade100;
      case 'approved':
        return Colors.green.shade100;
      default:
        return Colors.grey.shade200;
    }
  }

  /// The color of the status text itself.
  static Color foreground(String status) {
    switch (status) {
      case 'for_revision':
        return Colors.orange.shade900;
      case 'approved':
        return Colors.green.shade900;
      default:
        return Colors.grey.shade900;
    }
  }
}

/// A small colored label that shows a chapter status.
class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    return Chip(
      label: Text(chapterStatusLabel(status)),
      backgroundColor: ChapterStatusColors.background(status),
      labelStyle: TextStyle(
        color: ChapterStatusColors.foreground(status),
        fontWeight: FontWeight.w600,
      ),
      visualDensity: VisualDensity.compact,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }
}
