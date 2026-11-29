import 'package:flutter/material.dart';

import '../services/defense_service.dart';
import '../services/group_service.dart';
import '../services/user_service.dart';
import '../widgets/defense_schedule_card.dart';
import '../widgets/error_status_content.dart';
import '../widgets/status_chip.dart';
import 'defense_form_screen.dart';
import 'review_chapter_screen.dart';

class GroupPageScreen extends StatefulWidget {
  const GroupPageScreen({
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
  State<GroupPageScreen> createState() => _GroupPageScreenState();
}

class _GroupPageScreenState extends State<GroupPageScreen> {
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

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _versionText(int versionCount) {
    if (versionCount == 0) {
      return 'No upload yet';
    }
    return 'Version $versionCount';
  }

  bool _isWaitingForReview(ChapterSummary chapter) {
    return chapter.versionCount > 0 && chapter.status == 'pending';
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

  void _openChapter(ChapterSummary chapter) {
    if (chapter.versionCount == 0) {
      _showMessage('No version has been uploaded yet.');
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => ReviewChapterScreen(
          profile: widget.profile,
          group: widget.group,
          chapter: chapter,
          onLogout: widget.onLogout,
        ),
      ),
    );
  }

  Future<void> _openDefenseForm({DefenseSchedule? currentSchedule}) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (context) => DefenseFormScreen(
          profile: widget.profile,
          group: widget.group,
          onLogout: widget.onLogout,
          initialSchedule: currentSchedule,
        ),
      ),
    );

    if (saved == true) {
      _showMessage(
        currentSchedule == null
            ? 'Defense schedule saved.'
            : 'Defense rescheduled.',
      );
    }
  }

  Widget _buildChapterRow(
    ChapterSummary chapter,
    List<ChapterSummary> chapters,
  ) {
    final isWaiting = _isWaitingForReview(chapter);
    final isLocked = _isChapterLocked(chapter, chapters);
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
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_versionText(chapter.versionCount)),
            if (isWaiting)
              Text(
                'waiting for review',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
        trailing: StatusChip(status: chapter.status),
        onTap: () => _openChapter(chapter),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.group.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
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
            return ListView(
              padding: const EdgeInsets.all(24),
              children: [
                DefenseScheduleCard(
                  scheduleStream: _scheduleStream,
                  historyStream: _historyStream,
                  onLogout: widget.onLogout,
                  onAddSchedule: _openDefenseForm,
                  onReschedule: (schedule) =>
                      _openDefenseForm(currentSchedule: schedule),
                ),
                const SizedBox(height: 24),
                Text('Chapters', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 12),
                ...chapters.map(
                  (chapter) => _buildChapterRow(chapter, chapters),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
