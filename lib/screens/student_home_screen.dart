import 'package:flutter/material.dart';

import '../services/defense_service.dart';
import '../services/group_service.dart';
import '../services/user_service.dart';
import '../widgets/defense_schedule_card.dart';
import '../widgets/error_status_content.dart';
import '../widgets/status_chip.dart';
import 'chapter_detail_screen.dart';

class StudentHomeScreen extends StatefulWidget {
  const StudentHomeScreen({
    super.key,
    required this.profile,
    required this.group,
    required this.groupService,
    required this.onLogout,
  });

  final UserProfile profile;
  final StudyGroup group;
  final GroupService groupService;
  final VoidCallback onLogout;

  @override
  State<StudentHomeScreen> createState() => _StudentHomeScreenState();
}

class _StudentHomeScreenState extends State<StudentHomeScreen> {
  late final Stream<List<ChapterSummary>> _chaptersStream;
  late final Stream<DefenseSchedule?> _scheduleStream;
  late final Stream<List<DefenseHistoryEntry>> _historyStream;

  @override
  void initState() {
    super.initState();
    _chaptersStream = widget.groupService.watchChapters(widget.group.id);
    final defenseService = DefenseService();
    _scheduleStream = defenseService.watchGroupSchedule(widget.group.id);
    _historyStream = defenseService.watchDefenseHistory(widget.group.id);
  }

  String _uploadText(int versionCount) {
    if (versionCount == 0) {
      return 'No upload yet';
    }
    return 'Version $versionCount';
  }

  /// The text shown on a chapter that cannot be opened yet.
  String _lockedText(int chapterNumber) {
    return 'Locked: Chapter ${chapterNumber - 1} must be approved first';
  }

  /// A chapter can only be opened when the chapter before it is approved.
  /// Chapter 1 is never locked. This is worked out from the chapters the
  /// screen already reads, so there is no extra read.
  bool _isChapterLocked(ChapterSummary chapter, List<ChapterSummary> chapters) {
    if (chapter.number <= 1) {
      return false;
    }

    for (final other in chapters) {
      if (other.number == chapter.number - 1) {
        return other.status != 'approved';
      }
    }

    // The chapter before it is not there yet, so it is not unlocked.
    return true;
  }

  Widget _buildChapterCard(
    ChapterSummary chapter, {
    required bool isLocked,
  }) {
    final mutedColor = Theme.of(context).disabledColor;

    if (isLocked) {
      return Card(
        margin: const EdgeInsets.only(bottom: 12),
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: Theme.of(context).colorScheme.surface,
            child: Icon(Icons.lock_outline, color: mutedColor),
          ),
          title: Text(
            'Chapter ${chapter.number}',
            style: TextStyle(color: mutedColor),
          ),
          subtitle: Text(
            _lockedText(chapter.number),
            style: TextStyle(color: mutedColor),
          ),
          onTap: () => _showMessage(_lockedText(chapter.number)),
        ),
      );
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        leading: CircleAvatar(child: Text('${chapter.number}')),
        title: Text('Chapter ${chapter.number}'),
        subtitle: Text(_uploadText(chapter.versionCount)),
        trailing: StatusChip(status: chapter.status),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (context) => ChapterDetailScreen(
                groupId: widget.group.id,
                chapterId: chapter.id,
                chapterNumber: chapter.number,
                uploaderUid: widget.profile.uid,
                onLogout: widget.onLogout,
              ),
            ),
          );
        },
      ),
    );
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Student Home')),
      body: SafeArea(
        child: StreamBuilder<List<ChapterSummary>>(
          stream: _chaptersStream,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return ErrorStatusContent(
                message: 'Something went wrong. Please try again.',
                errorDetails: snapshot.error,
                onLogout: widget.onLogout,
              );
            }

            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(
                child: Padding(
                  padding: EdgeInsets.all(16),
                  child: CircularProgressIndicator(),
                ),
              );
            }

            final chapters = snapshot.data ?? const <ChapterSummary>[];
            final approvedCount = chapters
                .where((chapter) => chapter.status == 'approved')
                .length;

            return ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Text(widget.profile.name),
                const SizedBox(height: 8),
                Text(
                  widget.group.name,
                  style: Theme.of(context).textTheme.headlineMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 8),
                Text('Group code: ${widget.group.code}'),
                const SizedBox(height: 20),
                DefenseScheduleCard(
                  scheduleStream: _scheduleStream,
                  historyStream: _historyStream,
                  onLogout: widget.onLogout,
                ),
                const SizedBox(height: 24),
                Text('Chapters', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: approvedCount / 5,
                    minHeight: 4,
                  ),
                ),
                const SizedBox(height: 8),
                Text('$approvedCount of 5 chapters approved'),
                const SizedBox(height: 12),
                ...chapters.map(
                  (chapter) => _buildChapterCard(
                    chapter,
                    isLocked: _isChapterLocked(chapter, chapters),
                  ),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: widget.onLogout,
                  child: const Text('Logout'),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
