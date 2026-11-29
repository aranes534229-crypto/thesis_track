import 'package:cloud_firestore/cloud_firestore.dart';

class ChapterCommentData {
  const ChapterCommentData({
    required this.id,
    required this.text,
    required this.authorId,
    required this.authorName,
    required this.status,
    required this.versionNumber,
    required this.createdAt,
  });

  final String id;
  final String text;
  final String authorId;
  final String authorName;
  final String status;
  final int versionNumber;
  final Timestamp? createdAt;
}

class ReviewService {
  ReviewService({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  CollectionReference<Map<String, dynamic>> _commentsReference(
    String groupId,
    String chapterId,
  ) {
    return _firestore
        .collection('groups')
        .doc(groupId)
        .collection('chapters')
        .doc(chapterId)
        .collection('comments');
  }

  /// Live stream of a chapter's comments, newest first.
  Stream<List<ChapterCommentData>> watchComments(
    String groupId,
    String chapterId,
  ) {
    return _commentsReference(
      groupId,
      chapterId,
    ).orderBy('createdAt', descending: true).snapshots().map((snapshot) {
      final comments = <ChapterCommentData>[];

      for (final document in snapshot.docs) {
        final data = document.data();
        final text = data['text'];
        final authorId = data['authorId'];
        final authorName = data['authorName'];
        final status = data['status'];
        final versionNumber = data['versionNumber'];
        final createdAt = data['createdAt'];

        if (text is! String ||
            authorId is! String ||
            authorName is! String ||
            status is! String) {
          continue;
        }

        comments.add(
          ChapterCommentData(
            id: document.id,
            text: text,
            authorId: authorId,
            authorName: authorName,
            status: status,
            versionNumber: versionNumber is int ? versionNumber : 0,
            createdAt: createdAt is Timestamp ? createdAt : null,
          ),
        );
      }

      return comments;
    });
  }

  /// Saves the adviser's comment and the new chapter status together, so the
  /// comment and the status can never disagree.
  Future<void> saveReview({
    required String groupId,
    required String chapterId,
    required String adviserUid,
    required String adviserName,
    required String text,
    required String status,
    required int versionNumber,
  }) async {
    final chapterReference = _firestore
        .collection('groups')
        .doc(groupId)
        .collection('chapters')
        .doc(chapterId);
    final commentReference = _commentsReference(groupId, chapterId).doc();

    final batch = _firestore.batch();

    batch.set(commentReference, {
      'text': text,
      'authorId': adviserUid,
      'authorName': adviserName,
      'status': status,
      'versionNumber': versionNumber,
      'createdAt': FieldValue.serverTimestamp(),
    });

    batch.update(chapterReference, {'status': status});

    await batch.commit();
  }
}
