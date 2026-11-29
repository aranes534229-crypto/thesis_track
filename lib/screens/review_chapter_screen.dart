import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/chapter_file_service.dart';
import '../services/chapter_service.dart';
import '../services/group_service.dart';
import '../services/review_service.dart';
import '../services/user_service.dart';
import '../widgets/chapter_comment_card.dart';
import '../widgets/error_status_content.dart';

class ReviewChapterScreen extends StatefulWidget {
  const ReviewChapterScreen({
    super.key,
    required this.profile,
    required this.group,
    required this.chapter,
    required this.onLogout,
  });

  final UserProfile profile;
  final StudyGroup group;
  final ChapterSummary chapter;
  final VoidCallback onLogout;

  @override
  State<ReviewChapterScreen> createState() => _ReviewChapterScreenState();
}

class _ReviewChapterScreenState extends State<ReviewChapterScreen> {
  late final ChapterService _chapterService;
  late final ChapterFileService _fileService;
  late final ReviewService _reviewService;
  late final UserService _userService;
  late final Stream<ChapterData?> _chapterStream;
  late final Stream<List<ChapterVersionData>> _versionsStream;
  late final Stream<List<ChapterCommentData>> _commentsStream;

  final TextEditingController _commentController = TextEditingController();

  bool _isSaving = false;
  String? _openingVersionId;

  /// The version the adviser picked. Null means "follow the newest version",
  /// so the screen moves to the new version as soon as it is uploaded.
  int? _selectedVersionNumber;

  /// The newest version seen by the live stream. Used as the version number
  /// that the comment is about when the review is saved.
  ChapterVersionData? _latestVersion;

  @override
  void initState() {
    super.initState();
    _chapterService = ChapterService();
    _fileService = ChapterFileService();
    _reviewService = ReviewService();
    _userService = UserService();
    _chapterStream = _chapterService.watchChapter(
      widget.group.id,
      widget.chapter.id,
    );
    _versionsStream = _chapterService.watchVersions(
      widget.group.id,
      widget.chapter.id,
    );
    _commentsStream = _reviewService.watchComments(
      widget.group.id,
      widget.chapter.id,
    );
  }

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _formatDate(DateTime? date) {
    if (date == null) {
      return 'Just now';
    }
    return DateFormat('MMM d, y').format(date);
  }

  /// The version the adviser is looking at. Null means the newest version.
  ChapterVersionData? _selectedVersion(List<ChapterVersionData> versions) {
    if (versions.isEmpty) {
      return null;
    }

    final selectedNumber = _selectedVersionNumber;
    if (selectedNumber == null) {
      return versions.first;
    }

    for (final version in versions) {
      if (version.versionNumber == selectedNumber) {
        return version;
      }
    }

    return versions.first;
  }

  /// The newest comment that approved the chapter.
  ///
  /// The comments arrive newest first, so the first approved comment is the
  /// newest one.
  ChapterCommentData? _newestApprovedComment(
    List<ChapterCommentData> comments,
  ) {
    for (final comment in comments) {
      if (comment.status == 'approved') {
        return comment;
      }
    }
    return null;
  }

  Future<void> _openFile(ChapterVersionData version) async {
    if (_openingVersionId != null) {
      return;
    }

    setState(() {
      _openingVersionId = version.id;
    });

    try {
      final bytes = await _chapterService.getFileBytes(version.id);

      if (bytes == null) {
        _showMessage('File content not found.');
        return;
      }

      await _fileService.downloadBytes(
        fileName: version.fileName,
        bytes: bytes,
      );
    } catch (_) {
      _showMessage('Something went wrong. Please try again.');
    } finally {
      if (mounted) {
        setState(() {
          _openingVersionId = null;
        });
      }
    }
  }

  Future<void> _saveReview(String status) async {
    if (_isSaving) {
      return;
    }

    final commentText = _commentController.text.trim();

    if (status == 'for_revision' && commentText.isEmpty) {
      _showMessage('Please add a comment explaining what needs revision.');
      return;
    }

    final latestVersion = _latestVersion;
    if (latestVersion == null) {
      _showMessage('There is no version to review yet.');
      return;
    }

    setState(() {
      _isSaving = true;
    });

    try {
      final adviserName =
          await _userService.getUserName(widget.profile.uid) ??
          widget.profile.name;

      await _reviewService.saveReview(
        groupId: widget.group.id,
        chapterId: widget.chapter.id,
        adviserUid: widget.profile.uid,
        adviserName: adviserName,
        text: commentText,
        status: status,
        versionNumber: latestVersion.versionNumber,
      );

      _commentController.clear();
      _showMessage('Review saved');
    } catch (_) {
      _showMessage('Something went wrong. Please try again.');
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  /// Asks the adviser to confirm before the chapter is locked.
  Future<void> _confirmApproval(ChapterVersionData version) async {
    if (_isSaving) {
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(
            'Approve Chapter ${widget.chapter.number}, '
            'Version ${version.versionNumber}?',
          ),
          content: const Text(
            'This locks the chapter and cannot be undone.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Approve'),
            ),
          ],
        );
      },
    );

    if (confirmed != true) {
      return;
    }

    await _saveReview('approved');
  }

  Widget _buildVersionDropdown(
    List<ChapterVersionData> versions,
    ChapterVersionData? selectedVersion,
  ) {
    final latest = versions.isEmpty ? null : versions.first;

    return InputDecorator(
      decoration: const InputDecoration(
        labelText: 'Version',
        border: OutlineInputBorder(),
      ),
      child: DropdownButton<int>(
        value: selectedVersion?.versionNumber,
        isExpanded: true,
        isDense: true,
        underline: const SizedBox.shrink(),
        items: versions.map((version) {
          final isLatest =
              latest != null && version.versionNumber == latest.versionNumber;
          return DropdownMenuItem<int>(
            value: version.versionNumber,
            child: Text(
              isLatest
                  ? 'Version ${version.versionNumber} (latest)'
                  : 'Version ${version.versionNumber}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          );
        }).toList(),
        onChanged: (value) {
          if (value == null) {
            return;
          }
          setState(() {
            // Picking the newest version means "follow the newest version",
            // so the screen moves along when a new version is uploaded.
            _selectedVersionNumber =
                value == _latestVersion?.versionNumber ? null : value;
          });
        },
      ),
    );
  }

  Widget _buildVersionCard(ChapterVersionData version) {
    final isOpening = _openingVersionId == version.id;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Version ${version.versionNumber}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text(
              version.fileName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 4),
            Text(
              _formatDate(version.uploadedAt?.toDate()),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _openingVersionId == null
                  ? () => _openFile(version)
                  : null,
              icon: isOpening
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.download),
              label: const Text('Open File'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReviewForm(ChapterVersionData latestVersion) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _commentController,
          minLines: 3,
          maxLines: 6,
          decoration: const InputDecoration(
            labelText: 'Comment',
            hintText: 'Write your comment for the student',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _isSaving
                    ? null
                    : () => _saveReview('for_revision'),
                child: const Text('For Revision'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: _isSaving
                    ? null
                    : () => _confirmApproval(latestVersion),
                child: const Text('Approved'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildApprovedNotice(ChapterCommentData? approvedComment) {
    final createdAt = approvedComment?.createdAt?.toDate();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          createdAt == null
              ? 'Approved. This chapter is locked.'
              : 'Approved on ${_formatDate(createdAt)}. '
                    'This chapter is locked.',
        ),
        if (approvedComment != null) ...[
          const SizedBox(height: 4),
          Text(
            'Approved version: Version ${approvedComment.versionNumber}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          'Chapter ${widget.chapter.number} - ${widget.group.name}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: SafeArea(
        child: StreamBuilder<List<ChapterCommentData>>(
          stream: _commentsStream,
          builder: (context, commentsSnapshot) {
            if (commentsSnapshot.hasError) {
              return ErrorStatusContent(
                message: 'Something went wrong. Please try again.',
                errorDetails: commentsSnapshot.error,
                onLogout: widget.onLogout,
              );
            }

            final comments =
                commentsSnapshot.data ?? const <ChapterCommentData>[];
            final approvedComment = _newestApprovedComment(comments);

            return StreamBuilder<List<ChapterVersionData>>(
              stream: _versionsStream,
              builder: (context, versionsSnapshot) {
                if (versionsSnapshot.hasError) {
                  return ErrorStatusContent(
                    message: 'Something went wrong. Please try again.',
                    errorDetails: versionsSnapshot.error,
                    onLogout: widget.onLogout,
                  );
                }

                final versions =
                    versionsSnapshot.data ?? const <ChapterVersionData>[];
                _latestVersion = versions.isEmpty ? null : versions.first;
                final selectedVersion = _selectedVersion(versions);

                return StreamBuilder<ChapterData?>(
                  stream: _chapterStream,
                  builder: (context, chapterSnapshot) {
                    if (chapterSnapshot.hasError) {
                      return ErrorStatusContent(
                        message: 'Something went wrong. Please try again.',
                        errorDetails: chapterSnapshot.error,
                        onLogout: widget.onLogout,
                      );
                    }

                    final chapter = chapterSnapshot.data;
                    final isApproved = chapter?.status == 'approved';

                    // Only the comments that were written about the version
                    // the adviser is looking at.
                    final versionComments = selectedVersion == null
                        ? const <ChapterCommentData>[]
                        : comments
                              .where(
                                (comment) =>
                                    comment.versionNumber ==
                                    selectedVersion.versionNumber,
                              )
                              .toList();

                    final isLatestSelected =
                        selectedVersion != null &&
                        _latestVersion != null &&
                        selectedVersion.versionNumber ==
                            _latestVersion!.versionNumber;

                    return ListView(
                      padding: const EdgeInsets.all(24),
                      children: [
                        if (versions.isEmpty)
                          const Card(
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: Text('No versions yet.'),
                            ),
                          )
                        else ...[
                          _buildVersionDropdown(versions, selectedVersion),
                          const SizedBox(height: 16),
                          _buildVersionCard(selectedVersion!),
                        ],
                        const SizedBox(height: 24),
                        if (isApproved)
                          _buildApprovedNotice(approvedComment)
                        else if (isLatestSelected && _latestVersion != null)
                          _buildReviewForm(_latestVersion!)
                        else
                          const Text(
                            'Reviews apply to the latest version only.',
                          ),
                        const SizedBox(height: 24),
                        Text(
                          'Comment History',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 12),
                        if (versionComments.isEmpty)
                          const Text('No comments yet.')
                        else
                          Column(
                            children: versionComments
                                .map(
                                  (comment) =>
                                      ChapterCommentCard(comment: comment),
                                )
                                .toList(),
                          ),
                      ],
                    );
                  },
                );
              },
            );
          },
        ),
      ),
    );
  }
}
