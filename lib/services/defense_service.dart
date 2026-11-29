import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:intl/intl.dart';

/// One saved defense schedule.
class DefenseSchedule {
  const DefenseSchedule({
    required this.id,
    required this.groupId,
    required this.adviserId,
    required this.venue,
    required this.venueKey,
    required this.dateTime,
    required this.createdAt,
  });

  final String id;
  final String groupId;
  final String adviserId;
  final String venue;
  final String venueKey;
  final DateTime dateTime;
  final Timestamp? createdAt;
}

/// One change of a defense schedule.
class DefenseHistoryEntry {
  const DefenseHistoryEntry({
    required this.id,
    required this.oldDateTime,
    required this.oldVenue,
    required this.newDateTime,
    required this.newVenue,
    required this.reason,
    required this.changedBy,
    required this.createdAt,
  });

  final String id;
  final DateTime oldDateTime;
  final String oldVenue;
  final DateTime newDateTime;
  final String newVenue;
  final String reason;
  final String changedBy;
  final Timestamp? createdAt;
}

/// Thrown when the same venue is already booked at the same date and time.
class VenueAlreadyBookedException implements Exception {
  const VenueAlreadyBookedException();

  String get message =>
      'This venue is already booked at that time. Please choose another.';
}

/// Thrown when the schedule was already moved by somebody else.
class DefenseScheduleChangedException implements Exception {
  const DefenseScheduleChangedException();

  String get message => 'This schedule was changed. Please go back and try again.';
}

/// Thrown when the new slot is exactly the slot the schedule already has.
class SameDefenseSlotException implements Exception {
  const SameDefenseSlotException();

  String get message => 'Please choose a different date, time, or venue.';
}

class DefenseService {
  DefenseService({FirebaseFirestore? firestore})
    : _firestore = firestore ?? FirebaseFirestore.instance;

  final FirebaseFirestore _firestore;

  /// The key used to compare venues: trimmed, repeated spaces collapsed,
  /// lowercase.
  static String venueKeyFor(String venue) {
    return venue.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
  }

  /// The document id of a schedule. The venue part is encoded because a
  /// venue can contain characters (like "/") that Firestore does not allow
  /// in a document id.
  static String defenseIdFor(String venueKey, DateTime dateTime) {
    return '${Uri.encodeComponent(venueKey)}_${dateTime.millisecondsSinceEpoch}';
  }

  /// The date and time text, used in the schedule and in the history.
  static String formatDateTime(DateTime dateTime) {
    final date = DateFormat('MMM d, y').format(dateTime);
    final time = DateFormat('h:mm a').format(dateTime);
    return '$date | $time';
  }

  /// The schedule text shown on the dashboard cards.
  static String formatSchedule(DefenseSchedule schedule) {
    return '${formatDateTime(schedule.dateTime)} | ${schedule.venue}';
  }

  /// The long date and time text of a schedule, for example
  /// "Sun, Nov 29, 2026 at 10:34 AM".
  static String formatScheduleDateTime(DateTime dateTime) {
    return DateFormat("EEE, MMM d, y 'at' h:mm a").format(dateTime);
  }

  /// The date and time of one side of a schedule change, for example
  /// "Dec 14, 2026 at 9:00 AM".
  static String formatHistoryDateTime(DateTime dateTime) {
    return DateFormat("MMM d, y 'at' h:mm a").format(dateTime);
  }

  /// The old date and time of a schedule change.
  static String formatHistoryFrom(DefenseHistoryEntry entry) {
    return formatHistoryDateTime(entry.oldDateTime);
  }

  /// The new date and time of a schedule change.
  static String formatHistoryTo(DefenseHistoryEntry entry) {
    return formatHistoryDateTime(entry.newDateTime);
  }

  /// When the change was made. The server time can be missing for a moment,
  /// so that case reads "Just now".
  static String formatHistoryCreatedAt(DefenseHistoryEntry entry) {
    final createdAt = entry.createdAt;
    if (createdAt == null) {
      return 'Just now';
    }
    return DateFormat('MMM d, y h:mm a').format(createdAt.toDate());
  }

  /// Live stream of a group's defense schedule, or null when there is none.
  /// This uses one equality filter only, so no composite index is needed.
  Stream<DefenseSchedule?> watchGroupSchedule(String groupId) {
    return _firestore
        .collection('defenses')
        .where('groupId', isEqualTo: groupId)
        .limit(1)
        .snapshots()
        .map((snapshot) {
          if (snapshot.docs.isEmpty) {
            return null;
          }

          final document = snapshot.docs.first;
          final data = document.data();
          final storedGroupId = data['groupId'];
          final adviserId = data['adviserId'];
          final venue = data['venue'];
          final venueKey = data['venueKey'];
          final dateTime = data['dateTime'];
          final createdAt = data['createdAt'];

          if (storedGroupId is! String ||
              adviserId is! String ||
              venue is! String ||
              venueKey is! String ||
              dateTime is! Timestamp) {
            return null;
          }

          return DefenseSchedule(
            id: document.id,
            groupId: storedGroupId,
            adviserId: adviserId,
            venue: venue,
            venueKey: venueKey,
            dateTime: dateTime.toDate(),
            createdAt: createdAt is Timestamp ? createdAt : null,
          );
        });
  }

  /// Live stream of a group's defense schedule changes, newest first.
  /// This uses one order-by only, so no composite index is needed.
  ///
  /// The [limit] keeps the list short. The history dialog shows the last 50.
  Stream<List<DefenseHistoryEntry>> watchDefenseHistory(
    String groupId, {
    int limit = 50,
  }) {
    return _firestore
        .collection('groups')
        .doc(groupId)
        .collection('defenseHistory')
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .snapshots()
        .map((snapshot) {
      final entries = <DefenseHistoryEntry>[];

      for (final document in snapshot.docs) {
        final data = document.data();
        final oldDateTime = data['oldDateTime'];
        final oldVenue = data['oldVenue'];
        final newDateTime = data['newDateTime'];
        final newVenue = data['newVenue'];
        final reason = data['reason'];
        final changedBy = data['changedBy'];
        final createdAt = data['createdAt'];

        if (oldDateTime is! Timestamp ||
            oldVenue is! String ||
            newDateTime is! Timestamp ||
            newVenue is! String ||
            reason is! String ||
            changedBy is! String) {
          continue;
        }

        entries.add(
          DefenseHistoryEntry(
            id: document.id,
            oldDateTime: oldDateTime.toDate(),
            oldVenue: oldVenue,
            newDateTime: newDateTime.toDate(),
            newVenue: newVenue,
            reason: reason,
            changedBy: changedBy,
            createdAt: createdAt is Timestamp ? createdAt : null,
          ),
        );
      }

      return entries;
    });
  }

  /// Saves a defense schedule.
  ///
  /// The schedule lives in a document whose id is built from the venue and
  /// the exact date and time. The save runs inside a transaction: the
  /// document is read first, and it is only created when it does not exist
  /// yet. Two advisers saving the same venue at the same moment cannot both
  /// win, because Firestore runs the transaction again for the loser and
  /// the document then already exists.
  Future<void> saveSchedule({
    required String groupId,
    required String adviserId,
    required String venue,
    required DateTime dateTime,
  }) async {
    final trimmedVenue = venue.trim();
    final venueKey = venueKeyFor(trimmedVenue);
    final defenseReference = _firestore
        .collection('defenses')
        .doc(defenseIdFor(venueKey, dateTime));

    // Set inside the transaction. It is used after the transaction ends, so
    // the booked message is shown even if the error is wrapped by Firebase.
    var alreadyBooked = false;

    try {
      await _firestore.runTransaction((transaction) async {
        final snapshot = await transaction.get(defenseReference);

        if (snapshot.exists) {
          alreadyBooked = true;
          throw StateError('This venue is already booked at that time.');
        }

        transaction.set(defenseReference, {
          'groupId': groupId,
          'adviserId': adviserId,
          'venue': trimmedVenue,
          'venueKey': venueKey,
          'dateTime': Timestamp.fromDate(dateTime),
          'createdAt': FieldValue.serverTimestamp(),
        });
      });
    } catch (error) {
      if (alreadyBooked) {
        throw const VenueAlreadyBookedException();
      }
      rethrow;
    }
  }

  /// Moves a defense schedule to a new date, time, and venue.
  ///
  /// Everything happens in one transaction: the old schedule is read, the
  /// new slot is read, the old document is removed, the new one is created,
  /// and a history entry is added. The old details for the history come
  /// from the document that was just read, not from the screen, so the
  /// history stays correct even when another tab changed the schedule.
  ///
  /// A schedule whose date has already passed can still be moved.
  Future<void> rescheduleDefense({
    required String groupId,
    required String adviserId,
    required String oldDefenseId,
    required String venue,
    required DateTime dateTime,
    required String reason,
  }) async {
    final trimmedVenue = venue.trim();
    final trimmedReason = reason.trim();
    final venueKey = venueKeyFor(trimmedVenue);
    final newDefenseId = defenseIdFor(venueKey, dateTime);

    if (newDefenseId == oldDefenseId) {
      throw const SameDefenseSlotException();
    }

    final oldDefenseReference = _firestore
        .collection('defenses')
        .doc(oldDefenseId);
    final newDefenseReference = _firestore
        .collection('defenses')
        .doc(newDefenseId);
    final historyReference = _firestore
        .collection('groups')
        .doc(groupId)
        .collection('defenseHistory')
        .doc();

    // Set inside the transaction. They are used after the transaction ends,
    // so the message is shown even if the error is wrapped by Firebase.
    var alreadyBooked = false;
    var scheduleChanged = false;

    try {
      await _firestore.runTransaction((transaction) async {
        // All reads first.
        final oldSnapshot = await transaction.get(oldDefenseReference);
        final newSnapshot = await transaction.get(newDefenseReference);

        if (!oldSnapshot.exists) {
          scheduleChanged = true;
          throw StateError('This schedule was changed.');
        }

        if (newSnapshot.exists) {
          alreadyBooked = true;
          throw StateError('This venue is already booked at that time.');
        }

        final oldData = oldSnapshot.data();
        final oldVenue = oldData == null ? null : oldData['venue'];
        final oldDateTime = oldData == null ? null : oldData['dateTime'];

        if (oldVenue is! String || oldDateTime is! Timestamp) {
          throw StateError('The schedule could not be read.');
        }

        // Then the writes.
        transaction.delete(oldDefenseReference);

        transaction.set(newDefenseReference, {
          'groupId': groupId,
          'adviserId': adviserId,
          'venue': trimmedVenue,
          'venueKey': venueKey,
          'dateTime': Timestamp.fromDate(dateTime),
          'createdAt': FieldValue.serverTimestamp(),
        });

        transaction.set(historyReference, {
          'oldDateTime': oldDateTime,
          'oldVenue': oldVenue,
          'newDateTime': Timestamp.fromDate(dateTime),
          'newVenue': trimmedVenue,
          'reason': trimmedReason,
          'changedBy': adviserId,
          'createdAt': FieldValue.serverTimestamp(),
        });
      });
    } catch (error) {
      if (scheduleChanged) {
        throw const DefenseScheduleChangedException();
      }
      if (alreadyBooked) {
        throw const VenueAlreadyBookedException();
      }
      rethrow;
    }
  }
}
