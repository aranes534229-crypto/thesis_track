import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/review_service.dart';
import 'status_chip.dart';

/// One adviser comment, used by the student's Chapter Detail screen and by
/// the adviser's comment history.
class ChapterCommentCard extends StatelessWidget {
  const ChapterCommentCard({super.key, required this.comment});

  final ChapterCommentData comment;

  String _formatDate(DateTime? date) {
    if (date == null) {
      return 'Just now';
    }
    return DateFormat('MMM d, y').format(date);
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    comment.authorName,
                    style: Theme.of(context).textTheme.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                StatusChip(status: comment.status),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Version ${comment.versionNumber} - '
              '${_formatDate(comment.createdAt?.toDate())}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (comment.text.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(comment.text, maxLines: 6, overflow: TextOverflow.ellipsis),
            ],
          ],
        ),
      ),
    );
  }
}
