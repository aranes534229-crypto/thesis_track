import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

class ChapterData {
  const ChapterData({
    required this.id,
    required this.number,
    required this.status,
    required this.versionCount,
  });

  final String id;
  final int number;
  final String status;
  final int versionCount;
}

class ChapterVersionData {
  const ChapterVersionData({
    required this.id,
    required this.versionNumber,
    required this.fileName,
    required this.uploaderId,
    required this.uploadedAt,
  });

  final String id;
  final int versionNumber;
  final String fileName;
  final String uploaderId;
  final Timestamp? uploadedAt;
}

/// Turns a stored chapter status into the label shown on screen.
String chapterStatusLabel(String status) {
  switch (status) {
    case 'pending':
      return 'Pending';
    case 'for_revision':
      return 'For Revision';
    case 'approved':
      return 'Approved';
    default:
      return status;
  }
}

class ChapterService {
  ChapterService({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  DocumentReference<Map<String, dynamic>> _chapterReference(
    String groupId,
    String chapterId,
  ) {
    return _firestore
        .collection('groups')
        .doc(groupId)
        .collection('chapters')
        .doc(chapterId);
  }

  /// Live stream of a single chapter document.
  Stream<ChapterData?> watchChapter(String groupId, String chapterId) {
    return _chapterReference(groupId, chapterId).snapshots().map((snapshot) {
      final data = snapshot.data();
      if (data == null) {
        return null;
      }

      final number = data['number'];
      final status = data['status'];
      final versionCount = data['versionCount'];

      if (number is! int || status is! String || versionCount is! int) {
        return null;
      }

      return ChapterData(
        id: snapshot.id,
        number: number,
        status: status,
        versionCount: versionCount,
      );
    });
  }

  /// Live stream of the versions of a chapter, newest first.
  Stream<List<ChapterVersionData>> watchVersions(
    String groupId,
    String chapterId,
  ) {
    return _chapterReference(groupId, chapterId)
        .collection('versions')
        .orderBy('versionNumber', descending: true)
        .snapshots()
        .map((snapshot) {
          final versions = <ChapterVersionData>[];

          for (final document in snapshot.docs) {
            final data = document.data();
            final versionNumber = data['versionNumber'];
            final fileName = data['fileName'];
            final uploaderId = data['uploaderId'];
            final uploadedAt = data['uploadedAt'];

            if (versionNumber is! int ||
                fileName is! String ||
                uploaderId is! String) {
              continue;
            }

            versions.add(
              ChapterVersionData(
                id: document.id,
                versionNumber: versionNumber,
                fileName: fileName,
                uploaderId: uploaderId,
                uploadedAt: uploadedAt is Timestamp ? uploadedAt : null,
              ),
            );
          }

          return versions;
        });
  }

  /// Live stream of the newest version of a chapter. Only the newest version
  /// is read, so the adviser's review card stays current when a new version
  /// is uploaded while the screen is open.
  Stream<ChapterVersionData?> watchLatestVersion(
    String groupId,
    String chapterId,
  ) {
    return _chapterReference(groupId, chapterId)
        .collection('versions')
        .orderBy('versionNumber', descending: true)
        .limit(1)
        .snapshots()
        .map((snapshot) {
          if (snapshot.docs.isEmpty) {
            return null;
          }

          final document = snapshot.docs.first;
          final data = document.data();
          final versionNumber = data['versionNumber'];
          final fileName = data['fileName'];
          final uploaderId = data['uploaderId'];
          final uploadedAt = data['uploadedAt'];

          if (versionNumber is! int ||
              fileName is! String ||
              uploaderId is! String) {
            return null;
          }

          return ChapterVersionData(
            id: document.id,
            versionNumber: versionNumber,
            fileName: fileName,
            uploaderId: uploaderId,
            uploadedAt: uploadedAt is Timestamp ? uploadedAt : null,
          );
        });
  }

  /// Saves a new version, its file content, and the chapter update in one
  /// transaction, so the chapter is never left with a missing version.
  Future<void> uploadVersion({
    required String groupId,
    required String chapterId,
    required String uploaderUid,
    required String fileName,
    required Uint8List fileBytes,
  }) async {
    final versionReference = _chapterReference(
      groupId,
      chapterId,
    ).collection('versions').doc();
    final fileDataReference = _firestore
        .collection('fileData')
        .doc(versionReference.id);

    await _firestore.runTransaction((transaction) async {
      final chapterReference = _chapterReference(groupId, chapterId);
      final chapterSnapshot = await transaction.get(chapterReference);
      final chapterData = chapterSnapshot.data();

      if (chapterData == null) {
        throw StateError('The chapter could not be found.');
      }

      final storedVersionCount = chapterData['versionCount'];
      final storedStatus = chapterData['status'];
      final currentVersionCount = storedVersionCount is int
          ? storedVersionCount
          : 0;
      final newVersionNumber = currentVersionCount + 1;

      transaction.set(versionReference, {
        'versionNumber': newVersionNumber,
        'fileName': fileName,
        'uploaderId': uploaderUid,
        'uploadedAt': FieldValue.serverTimestamp(),
      });

      transaction.set(fileDataReference, {
        'bytes': Blob(fileBytes),
        'groupId': groupId,
      });

      final chapterUpdate = <String, dynamic>{'versionCount': newVersionNumber};

      if (storedStatus == 'for_revision') {
        chapterUpdate['status'] = 'pending';
      }

      transaction.update(chapterReference, chapterUpdate);
    });
  }

  /// Reads the file content of one version. Called only when the user opens
  /// a version, never as a live stream.
  Future<Uint8List?> getFileBytes(String versionId) async {
    final snapshot = await _firestore
        .collection('fileData')
        .doc(versionId)
        .get();
    final data = snapshot.data();

    if (data == null) {
      return null;
    }

    final blob = data['bytes'];
    if (blob is! Blob) {
      return null;
    }

    return blob.bytes;
  }
}
