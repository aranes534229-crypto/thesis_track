import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/chapter_file_service.dart';
import '../services/chapter_service.dart';
import '../services/review_service.dart';
import '../widgets/chapter_comment_card.dart';
import '../widgets/debug_error_details.dart';
import '../widgets/status_chip.dart';

class ChapterDetailScreen extends StatefulWidget {
  const ChapterDetailScreen({
    super.key,
    required this.groupId,
    required this.chapterId,
    required this.chapterNumber,
    required this.uploaderUid,
    required this.onLogout,
  });

  final String groupId;
  final String chapterId;
  final int chapterNumber;
  final String uploaderUid;
  final VoidCallback onLogout;

  @override
  State<ChapterDetailScreen> createState() => _ChapterDetailScreenState();
}

class _ChapterDetailScreenState extends State<ChapterDetailScreen> {
  late final ChapterService _chapterService;
  late final ChapterFileService _fileService;
  late final ReviewService _reviewService;
  late final Stream<ChapterData?> _chapterStream;
  late final Stream<List<ChapterVersionData>> _versionsStream;
  late final Stream<List<ChapterCommentData>> _commentsStream;

  bool _isUploading = false;
  String? _openingVersionId;

  @override
  void initState() {
    super.initState();
    _chapterService = ChapterService();
    _fileService = ChapterFileService();
    _reviewService = ReviewService();
    _chapterStream = _chapterService.watchChapter(
      widget.groupId,
      widget.chapterId,
    );
    _versionsStream = _chapterService.watchVersions(
      widget.groupId,
      widget.chapterId,
    );
    _commentsStream = _reviewService.watchComments(
      widget.groupId,
      widget.chapterId,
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

  /// Shows the confirmation dialog before the upload starts.
  ///
  /// It returns true only when the student pressed Upload. Cancel saves
  /// nothing.
  Future<bool> _showUploadConfirmation({
    required PickedChapterFile file,
    required String chapterStatus,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          title: const Text('Upload this file?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                file.fileName,
                style: Theme.of(dialogContext).textTheme.titleSmall,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 4),
              Text('${file.sizeInKb.toStringAsFixed(1)} KB'),
              const SizedBox(height: 12),
              Text(
                'It will be saved as the next version of Chapter ${widget.chapterNumber}.',
              ),
              if (chapterStatus == 'for_revision') ...[
                const SizedBox(height: 8),
                Text('The chapter status will return to Pending.'),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Upload'),
            ),
          ],
        );
      },
    );

    return result ?? false;
  }

  Future<void> _uploadVersion(String chapterStatus) async {
    if (_isUploading) {
      return;
    }

    setState(() {
      _isUploading = true;
    });

    try {
      final pickedFile = await _fileService.pickChapterFile();

      if (pickedFile == null) {
        return;
      }

      final confirmed = await _showUploadConfirmation(
        file: pickedFile,
        chapterStatus: chapterStatus,
      );

      if (!confirmed) {
        return;
      }

      await _chapterService.uploadVersion(
        groupId: widget.groupId,
        chapterId: widget.chapterId,
        uploaderUid: widget.uploaderUid,
        fileName: pickedFile.fileName,
        fileBytes: pickedFile.bytes,
      );

      _showMessage('Version saved');
    } on InvalidChapterFileException catch (error) {
      _showMessage(error.message);
    } catch (_) {
      _showMessage('Something went wrong. Please try again.');
    } finally {
      if (mounted) {
        setState(() {
          _isUploading = false;
        });
      }
    }
  }

  Future<void> _openVersion(ChapterVersionData version) async {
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

  String _formatDate(DateTime? date) {
    if (date == null) {
      return 'Just now';
    }
    return DateFormat('MMM d, y').format(date);
  }

  Widget _buildVersionRow(ChapterVersionData version) {
    final isOpening = _openingVersionId == version.id;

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
                    'Version ${version.versionNumber}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                OutlinedButton(
                  onPressed: _openingVersionId == null
                      ? () => _openVersion(version)
                      : null,
                  child: isOpening
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Open'),
                ),
              ],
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
          ],
        ),
      ),
    );
  }

  Widget _buildVersionsSection() {
    return StreamBuilder<List<ChapterVersionData>>(
      stream: _versionsStream,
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
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: widget.onLogout,
                child: const Text('Logout'),
              ),
            ],
          );
        }

        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(child: CircularProgressIndicator()),
          );
        }

        final versions = snapshot.data ?? const <ChapterVersionData>[];
        if (versions.isEmpty) {
          return const Text('No versions yet.');
        }

        return Column(children: versions.map(_buildVersionRow).toList());
      },
    );
  }

  /// The date of the newest comment that approved the chapter.
  ///
  /// The comments arrive newest first, so the first approved comment is the
  /// newest one. The date is missing for a moment when the server time has
  /// not arrived yet, and then the text reads "Approved. View only.".
  DateTime? _latestApprovedAt(List<ChapterCommentData>? comments) {
    if (comments == null) {
      return null;
    }

    for (final comment in comments) {
      if (comment.status == 'approved') {
        return comment.createdAt?.toDate();
      }
    }

    return null;
  }

  Widget _buildCommentsSection(
    AsyncSnapshot<List<ChapterCommentData>> snapshot,
  ) {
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
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: widget.onLogout,
            child: const Text('Logout'),
          ),
        ],
      );
    }

    if (snapshot.connectionState == ConnectionState.waiting) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final comments = snapshot.data ?? const <ChapterCommentData>[];
    if (comments.isEmpty) {
      return const Text('No comments yet.');
    }

    return Column(
      children: comments
          .map((comment) => ChapterCommentCard(comment: comment))
          .toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Chapter ${widget.chapterNumber}')),
      body: SafeArea(
        child: StreamBuilder<List<ChapterCommentData>>(
          stream: _commentsStream,
          builder: (context, commentsSnapshot) {
            final approvedAt = _latestApprovedAt(commentsSnapshot.data);

            return StreamBuilder<ChapterData?>(
              stream: _chapterStream,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Something went wrong. Please try again.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          DebugErrorDetails(error: snapshot.error),
                          const SizedBox(height: 24),
                          OutlinedButton(
                            onPressed: widget.onLogout,
                            child: const Text('Logout'),
                          ),
                        ],
                      ),
                    ),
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

                final chapter = snapshot.data;
                if (chapter == null) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Something went wrong. Please try again.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: 24),
                          OutlinedButton(
                            onPressed: widget.onLogout,
                            child: const Text('Logout'),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                final isApproved = chapter.status == 'approved';

                return ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [StatusChip(status: chapter.status)],
                    ),
                    const SizedBox(height: 16),
                    if (isApproved)
                      Text(
                        approvedAt == null
                            ? 'Approved. View only.'
                            : 'Approved on ${_formatDate(approvedAt)}. '
                                  'View only.',
                      )
                    else
                      FilledButton.icon(
                        onPressed: _isUploading
                            ? null
                            : () => _uploadVersion(chapter.status),
                        icon: _isUploading
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.upload_file),
                        label: Text(
                          _isUploading ? 'Uploading...' : 'Upload Version',
                        ),
                      ),
                    const SizedBox(height: 24),
                    Text('Versions', style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 12),
                    _buildVersionsSection(),
                    const SizedBox(height: 24),
                    Text(
                      'Adviser Comments',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 12),
                    _buildCommentsSection(commentsSnapshot),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}
