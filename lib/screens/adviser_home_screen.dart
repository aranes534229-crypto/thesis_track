import 'package:flutter/material.dart';

import '../services/group_service.dart';
import '../services/user_service.dart';
import '../widgets/debug_error_details.dart';
import '../widgets/error_status_content.dart';
import 'group_page_screen.dart';

class AdviserHomeScreen extends StatefulWidget {
  const AdviserHomeScreen({
    super.key,
    required this.profile,
    required this.groupService,
    required this.onLogout,
  });

  final UserProfile profile;
  final GroupService groupService;
  final VoidCallback onLogout;

  @override
  State<AdviserHomeScreen> createState() => _AdviserHomeScreenState();
}

class _AdviserHomeScreenState extends State<AdviserHomeScreen> {
  late final Stream<List<StudyGroup>> _groupsStream;

  /// One small live stream of chapters per group. They are kept here so the
  /// same stream object is reused every time the screen rebuilds.
  final Map<String, Stream<List<ChapterSummary>>> _chapterStreams = {};

  @override
  void initState() {
    super.initState();
    _groupsStream = widget.groupService.watchAdviserGroups(widget.profile.uid);
  }

  Stream<List<ChapterSummary>> _chaptersStreamFor(String groupId) {
    return _chapterStreams.putIfAbsent(
      groupId,
      () => widget.groupService.watchChapters(groupId),
    );
  }

  String _memberCountText(int count) {
    if (count == 1) {
      return '1 member';
    }
    return '$count members';
  }

  /// A chapter is waiting for review when it has a version and is still
  /// pending. The count is made here in Dart, so no extra index is needed.
  int _waitingCount(List<ChapterSummary> chapters) {
    var count = 0;

    for (final chapter in chapters) {
      if (chapter.versionCount > 0 && chapter.status == 'pending') {
        count++;
      }
    }

    return count;
  }

  String _waitingLabel(int count) {
    if (count == 0) {
      return 'No chapters waiting';
    }
    if (count == 1) {
      return '1 chapter waiting for review';
    }
    return '$count chapters waiting for review';
  }

  Widget _buildWaitingLabel(String groupId) {
    return StreamBuilder<List<ChapterSummary>>(
      stream: _chaptersStreamFor(groupId),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Something went wrong. Please try again.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              DebugErrorDetails(
                error: snapshot.error,
                textAlign: TextAlign.start,
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: widget.onLogout,
                child: const Text('Logout'),
              ),
            ],
          );
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Center(child: CircularProgressIndicator()),
          );
        }

        final chapters = snapshot.data ?? const <ChapterSummary>[];
        return Text(_waitingLabel(_waitingCount(chapters)));
      },
    );
  }

  Widget _buildGroupCard(StudyGroup group) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: ListTile(
        title: Text(
          group.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_memberCountText(group.memberIds.length)),
            const SizedBox(height: 4),
            _buildWaitingLabel(group.id),
          ],
        ),
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (context) => GroupPageScreen(
                profile: widget.profile,
                group: group,
                groupService: widget.groupService,
                onLogout: widget.onLogout,
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Adviser Home')),
      body: SafeArea(
        child: StreamBuilder<List<StudyGroup>>(
          stream: _groupsStream,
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

            final groups = snapshot.data ?? const <StudyGroup>[];
            return ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Text(widget.profile.name),
                const SizedBox(height: 8),
                Text(
                  'Your groups',
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 16),
                if (groups.isEmpty)
                  const Text('No groups yet.')
                else
                  ...groups.map(_buildGroupCard),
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
