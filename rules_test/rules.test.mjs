// Automated security-rule tests for the ThesisTrack Firestore rules.
//
// Run with:  firebase emulators:exec --only firestore --project demo-thesistrack "npm test --prefix rules_test"
//
// Every test mirrors an operation that really exists in lib/services/*.dart,
// or a negative case that must be blocked.

import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { after, before, beforeEach, describe, it } from 'node:test';

import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  arrayUnion,
  Bytes,
  serverTimestamp,
  Timestamp,
  writeBatch,
} from 'firebase/firestore';

const here = dirname(fileURLToPath(import.meta.url));
const RULES = readFileSync(join(here, '..', 'firestore.rules'), 'utf8');

const PROJECT_ID = 'demo-thesistrack';
const EMULATOR_HOST = '127.0.0.1';
const EMULATOR_PORT = 8080;

const MAX_FILE_BYTES = 700 * 1024; // 716800

// ---------------------------------------------------------------------------
// Seed data
// ---------------------------------------------------------------------------

const USERS = {
  student1: { name: 'Student One', email: 'student1@example.com', role: 'student' },
  student2: { name: 'Student Two', email: 'student2@example.com', role: 'student' },
  student3: { name: 'Student Three', email: 'student3@example.com', role: 'student' },
  adviser1: { name: 'Adviser One', email: 'adviser1@example.com', role: 'adviser' },
  adviser2: { name: 'Adviser Two', email: 'adviser2@example.com', role: 'adviser' },
  outsider: { name: 'Outsider', email: 'outsider@example.com', role: 'student' },
};

const GROUPS = {
  group1: {
    name: 'Group One',
    code: 'ABC123',
    adviserId: 'adviser1',
    memberIds: ['student1', 'student2'],
  },
  group2: {
    name: 'Group Two',
    code: 'DEF456',
    adviserId: 'adviser2',
    memberIds: ['student3'],
  },
};

// The chapters of group1.
//
// Chapter 1 is already approved, so Chapter 2 can be uploaded to. Chapter 3
// is approved as well, so Chapter 4 can be uploaded to. Chapter 4 is the
// chapter that is still open, so the review tests use it.
const GROUP1_CHAPTERS = {
  chapter1: { number: 1, status: 'approved', versionCount: 1 },
  chapter2: { number: 2, status: 'for_revision', versionCount: 1 },
  chapter3: { number: 3, status: 'approved', versionCount: 2 },
  chapter4: { number: 4, status: 'pending', versionCount: 0 },
  chapter5: { number: 5, status: 'pending', versionCount: 0 },
};

const UPLOADED_AT = Timestamp.fromDate(new Date('2026-12-01T10:00:00Z'));
const CREATED_AT = Timestamp.fromDate(new Date('2026-12-02T10:00:00Z'));
const DEFENSE_TIME = Timestamp.fromDate(new Date('2026-12-14T09:00:00Z'));

// ---------------------------------------------------------------------------
// Helpers that mirror lib/services/*.dart
// ---------------------------------------------------------------------------

let testEnv;

function dbFor(uid) {
  return testEnv.authenticatedContext(uid).firestore();
}

function anonDb() {
  return testEnv.unauthenticatedContext().firestore();
}

// lib/services/user_service.dart
function register(db, uid, { name, email, role }) {
  return db.collection('users').doc(uid).set({ name, email, role });
}
function getUserName(db, uid) {
  return db.collection('users').doc(uid).get();
}
function watchProfile(db, uid) {
  return db.collection('users').doc(uid).get();
}

// lib/services/group_service.dart
function watchAdvisers(db) {
  return db.collection('users').where('role', '==', 'adviser').get();
}
function watchStudentGroup(db, uid) {
  return db.collection('groups').where('memberIds', 'array-contains', uid).limit(1).get();
}
function watchAdviserGroups(db, uid) {
  return db.collection('groups').where('adviserId', '==', uid).get();
}
function watchChapters(db, groupId) {
  return db.collection('groups').doc(groupId).collection('chapters').orderBy('number').get();
}
async function createGroup(db, { name, code, adviserId, creatorUid }) {
  const groupRef = db.collection('groups').doc();
  const batch = writeBatch(db);
  batch.set(groupRef, { name, code, adviserId, memberIds: [creatorUid] });
  for (let number = 1; number <= 5; number += 1) {
    batch.set(groupRef.collection('chapters').doc(`chapter${number}`), {
      number,
      status: 'pending',
      versionCount: 0,
    });
  }
  await batch.commit();
  return groupRef.id;
}
// Test-only helper: creates just the group document, with no chapters.
async function createGroupDocumentOnly(db, { name, code, adviserId, creatorUid }) {
  const groupRef = db.collection('groups').doc();
  await groupRef.set({ name, code, adviserId, memberIds: [creatorUid] });
  return groupRef.id;
}
async function joinGroup(db, { code, studentUid }) {
  const snapshot = await db.collection('groups').where('code', '==', code).limit(1).get();
  if (snapshot.empty) {
    throw new Error('GroupCodeNotFound');
  }
  await snapshot.docs[0].ref.update({ memberIds: arrayUnion(studentUid) });
}

// lib/services/chapter_service.dart
function chapterRef(db, groupId, chapterId) {
  return db.collection('groups').doc(groupId).collection('chapters').doc(chapterId);
}
function watchChapter(db, groupId, chapterId) {
  return chapterRef(db, groupId, chapterId).get();
}
function watchVersions(db, groupId, chapterId) {
  return chapterRef(db, groupId, chapterId).collection('versions').orderBy('versionNumber', 'desc').get();
}
function watchLatestVersion(db, groupId, chapterId) {
  return chapterRef(db, groupId, chapterId)
    .collection('versions')
    .orderBy('versionNumber', 'desc')
    .limit(1)
    .get();
}
async function uploadVersion(db, { groupId, chapterId, uploaderUid, fileName, fileBytes }) {
  const versionRef = chapterRef(db, groupId, chapterId).collection('versions').doc();
  const fileDataRef = db.collection('fileData').doc(versionRef.id);
  return db.runTransaction(async (transaction) => {
    const cr = chapterRef(db, groupId, chapterId);
    const snapshot = await transaction.get(cr);
    const data = snapshot.data();
    if (!data) {
      throw new Error('The chapter could not be found.');
    }
    const newVersionNumber = data.versionCount + 1;
    transaction.set(versionRef, {
      versionNumber: newVersionNumber,
      fileName,
      uploaderId: uploaderUid,
      uploadedAt: serverTimestamp(),
    });
    transaction.set(fileDataRef, { bytes: fileBytes, groupId });
    const chapterUpdate = { versionCount: newVersionNumber };
    if (data.status === 'for_revision') {
      chapterUpdate.status = 'pending';
    }
    transaction.update(cr, chapterUpdate);
  });
}
function getFileBytes(db, versionId) {
  return db.collection('fileData').doc(versionId).get();
}

// Test-only helper: sets the status of a chapter without the rules, so a
// test can set up the state it needs.
async function setChapterStatus(groupId, chapterId, status) {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    await context
      .firestore()
      .collection('groups')
      .doc(groupId)
      .collection('chapters')
      .doc(chapterId)
      .update({ status });
  });
}

// lib/services/review_service.dart
function watchComments(db, groupId, chapterId) {
  return chapterRef(db, groupId, chapterId).collection('comments').orderBy('createdAt', 'desc').get();
}
async function saveReview(db, {
  groupId,
  chapterId,
  adviserUid,
  adviserName,
  text,
  status,
  versionNumber,
}) {
  const cr = chapterRef(db, groupId, chapterId);
  const commentRef = cr.collection('comments').doc();
  const batch = writeBatch(db);
  batch.set(commentRef, {
    text,
    authorId: adviserUid,
    authorName: adviserName,
    status,
    versionNumber,
    createdAt: serverTimestamp(),
  });
  batch.update(cr, { status });
  await batch.commit();
}

// lib/services/defense_service.dart
function venueKeyFor(venue) {
  return venue.trim().replace(/\s+/g, ' ').toLowerCase();
}
function defenseIdFor(venueKey, dateTime) {
  return `${encodeURIComponent(venueKey)}_${dateTime.getTime()}`;
}
function watchGroupSchedule(db, groupId) {
  return db.collection('defenses').where('groupId', '==', groupId).limit(1).get();
}
async function saveSchedule(db, { groupId, adviserId, venue, dateTime }) {
  const trimmed = venue.trim();
  const venueKey = venueKeyFor(trimmed);
  const ref = db.collection('defenses').doc(defenseIdFor(venueKey, dateTime));
  return db.runTransaction(async (transaction) => {
    const snapshot = await transaction.get(ref);
    if (snapshot.exists) {
      throw new Error('This venue is already booked at that time.');
    }
    transaction.set(ref, {
      groupId,
      adviserId,
      venue: trimmed,
      venueKey,
      dateTime: Timestamp.fromDate(dateTime),
      createdAt: serverTimestamp(),
    });
  });
}

// lib/services/defense_service.dart
function defenseHistoryRef(db, groupId, historyId) {
  return db.collection('groups').doc(groupId).collection('defenseHistory').doc(historyId);
}
function watchDefenseHistory(db, groupId) {
  return db.collection('groups')
    .doc(groupId)
    .collection('defenseHistory')
    .orderBy('createdAt', 'desc')
    .get();
}
async function rescheduleDefense(db, {
  groupId,
  adviserId,
  oldDefenseId,
  venue,
  dateTime,
  reason,
}) {
  const trimmed = venue.trim();
  const venueKey = venueKeyFor(trimmed);
  const newId = defenseIdFor(venueKey, dateTime);
  const oldRef = db.collection('defenses').doc(oldDefenseId);
  const newRef = db.collection('defenses').doc(newId);
  const historyRef = db.collection('groups').doc(groupId).collection('defenseHistory').doc();
  return db.runTransaction(async (transaction) => {
    // All reads first.
    const oldSnapshot = await transaction.get(oldRef);
    const newSnapshot = await transaction.get(newRef);
    if (!oldSnapshot.exists) {
      throw new Error('This schedule was changed.');
    }
    if (newSnapshot.exists) {
      throw new Error('This venue is already booked at that time.');
    }
    const oldData = oldSnapshot.data();
    // Then the writes.
    transaction.delete(oldRef);
    transaction.set(newRef, {
      groupId,
      adviserId,
      venue: trimmed,
      venueKey,
      dateTime: Timestamp.fromDate(dateTime),
      createdAt: serverTimestamp(),
    });
    transaction.set(historyRef, {
      oldDateTime: oldData.dateTime,
      oldVenue: oldData.venue,
      newDateTime: Timestamp.fromDate(dateTime),
      newVenue: trimmed,
      reason: reason.trim(),
      changedBy: adviserId,
      createdAt: serverTimestamp(),
    });
  });
}
async function createDefenseHistory(db, {
  groupId,
  historyId,
  reason,
  changedBy,
  createdAt,
}) {
  return defenseHistoryRef(db, groupId, historyId).set({
    oldDateTime: Timestamp.fromDate(new Date('2026-12-10T09:00:00Z')),
    oldVenue: 'Room 101',
    newDateTime: Timestamp.fromDate(new Date('2026-12-16T14:00:00Z')),
    newVenue: 'Room 204',
    reason,
    changedBy,
    createdAt: createdAt ?? serverTimestamp(),
  });
}

// ---------------------------------------------------------------------------
// Seeding
// ---------------------------------------------------------------------------

async function deleteDocTree(db, ref, subcollectionNames = []) {
  for (const name of subcollectionNames) {
    const snapshot = await ref.collection(name).get();
    for (const doc of snapshot.docs) {
      await deleteDocTree(db, doc.ref, name === 'chapters' ? ['versions', 'comments'] : []);
    }
  }
  await ref.delete();
}

async function seed() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();

    const users = await db.collection('users').get();
    for (const doc of users.docs) {
      await deleteDocTree(db, doc.ref, []);
    }

    const groups = await db.collection('groups').get();
    for (const doc of groups.docs) {
      await deleteDocTree(db, doc.ref, ['chapters', 'defenseHistory']);
    }

    const fileData = await db.collection('fileData').get();
    for (const doc of fileData.docs) {
      await deleteDocTree(db, doc.ref, []);
    }

    const defenses = await db.collection('defenses').get();
    for (const doc of defenses.docs) {
      await deleteDocTree(db, doc.ref, []);
    }

    for (const [uid, data] of Object.entries(USERS)) {
      await db.collection('users').doc(uid).set(data);
    }

    for (const [groupId, data] of Object.entries(GROUPS)) {
      await db.collection('groups').doc(groupId).set(data);
    }

    for (const [chapterId, data] of Object.entries(GROUP1_CHAPTERS)) {
      await db.collection('groups').doc('group1').collection('chapters').doc(chapterId).set(data);
    }

    for (let number = 1; number <= 5; number += 1) {
      await db
        .collection('groups')
        .doc('group2')
        .collection('chapters')
        .doc(`chapter${number}`)
        .set({ number, status: 'pending', versionCount: 0 });
    }

    // One version on group1/chapter2 (for_revision) and two on group1/chapter3.
    await db
      .collection('groups')
      .doc('group1')
      .collection('chapters')
      .doc('chapter2')
      .collection('versions')
      .doc('versionChapter2V1')
      .set({
        versionNumber: 1,
        fileName: 'chapter2-v1.docx',
        uploaderId: 'student1',
        uploadedAt: UPLOADED_AT,
      });

    await db
      .collection('groups')
      .doc('group1')
      .collection('chapters')
      .doc('chapter3')
      .collection('versions')
      .doc('versionChapter3V1')
      .set({
        versionNumber: 1,
        fileName: 'chapter3-v1.pdf',
        uploaderId: 'student1',
        uploadedAt: UPLOADED_AT,
      });

    await db
      .collection('groups')
      .doc('group1')
      .collection('chapters')
      .doc('chapter3')
      .collection('versions')
      .doc('versionChapter3V2')
      .set({
        versionNumber: 2,
        fileName: 'chapter3-v2.pdf',
        uploaderId: 'student2',
        uploadedAt: UPLOADED_AT,
      });

    // File content for those versions. The Node SDK stores bytes as Bytes.
    await db.collection('fileData').doc('versionChapter2V1').set({
      bytes: Bytes.fromUint8Array(new Uint8Array([1, 2, 3, 4])),
      groupId: 'group1',
    });
    await db.collection('fileData').doc('versionChapter3V1').set({
      bytes: Bytes.fromUint8Array(new Uint8Array([5, 6, 7, 8])),
      groupId: 'group1',
    });
    await db.collection('fileData').doc('versionChapter3V2').set({
      bytes: Bytes.fromUint8Array(new Uint8Array([9, 10, 11, 12])),
      groupId: 'group1',
    });

    // One adviser comment on group1/chapter1. The chapter is approved, so the
    // comment says approved as well.
    await db
      .collection('groups')
      .doc('group1')
      .collection('chapters')
      .doc('chapter1')
      .collection('comments')
      .doc('comment1')
      .set({
        text: 'Looks good.',
        authorId: 'adviser1',
        authorName: 'Adviser One',
        status: 'approved',
        versionNumber: 1,
        createdAt: CREATED_AT,
      });

    // One defense schedule for group1 and one for group2.
    await db.collection('defenses').doc('defenseGroup1').set({
      groupId: 'group1',
      adviserId: 'adviser1',
      venue: 'Room 301',
      venueKey: 'room 301',
      dateTime: DEFENSE_TIME,
      createdAt: CREATED_AT,
    });

    await db.collection('defenses').doc('defenseGroup2').set({
      groupId: 'group2',
      adviserId: 'adviser2',
      venue: 'Gym/Hall',
      venueKey: 'gym/hall',
      dateTime: DEFENSE_TIME,
      createdAt: CREATED_AT,
    });

    // The same venue at the same time, but under the document id the app
    // really builds. The venue conflict check looks the slot up by that id.
    await db
      .collection('defenses')
      .doc(defenseIdFor('gym/hall', new Date('2026-12-14T09:00:00Z')))
      .set({
        groupId: 'group2',
        adviserId: 'adviser2',
        venue: 'Gym/Hall',
        venueKey: 'gym/hall',
        dateTime: DEFENSE_TIME,
        createdAt: CREATED_AT,
      });

    // One defense schedule change for group1.
    await db.collection('groups').doc('group1').collection('defenseHistory').doc('history1').set({
      oldDateTime: Timestamp.fromDate(new Date('2026-12-10T09:00:00Z')),
      oldVenue: 'Room 101',
      newDateTime: DEFENSE_TIME,
      newVenue: 'Room 301',
      reason: 'The adviser was travelling.',
      changedBy: 'adviser1',
      createdAt: CREATED_AT,
    });
  });
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId: PROJECT_ID,
    firestore: {
      host: EMULATOR_HOST,
      port: EMULATOR_PORT,
      rules: RULES,
    },
  });
});

beforeEach(async () => {
  await seed();
});

after(async () => {
  await testEnv.cleanup();
});

describe('ALLOWED - the 24 inventory operations', () => {
  it('1. user_service.register: a student creates their own user document', async () => {
    const db = dbFor('brandnewstudent');
    await assertSucceeds(
      register(db, 'brandnewstudent', {
        name: 'Brand New',
        email: 'brandnew@example.com',
        role: 'student',
      }),
    );
  });

  it('2. user_service.register: an adviser creates their own user document', async () => {
    const db = dbFor('brandnewadviser');
    await assertSucceeds(
      register(db, 'brandnewadviser', {
        name: 'Brand New Adviser',
        email: 'brandnewadviser@example.com',
        role: 'adviser',
      }),
    );
  });

  it('3. user_service.getUserName: reading another user document', async () => {
    const db = dbFor('student1');
    await assertSucceeds(getUserName(db, 'adviser1'));
  });

  it('4. user_service.watchProfile: reading the signed-in user document', async () => {
    const db = dbFor('student1');
    await assertSucceeds(watchProfile(db, 'student1'));
  });

  it('5. group_service.watchAdvisers: query users where role == adviser', async () => {
    const db = dbFor('student1');
    const snapshot = await assertSucceeds(watchAdvisers(db));
    if (snapshot.size !== 2) {
      throw new Error(`expected 2 advisers, got ${snapshot.size}`);
    }
  });

  it('6. group_service.watchStudentGroup: query groups where memberIds array-contains uid', async () => {
    const db = dbFor('student1');
    const snapshot = await assertSucceeds(watchStudentGroup(db, 'student1'));
    if (snapshot.size !== 1 || snapshot.docs[0].id !== 'group1') {
      throw new Error('expected group1');
    }
  });

  it('7. group_service.watchAdviserGroups: query groups where adviserId == uid', async () => {
    const db = dbFor('adviser1');
    const snapshot = await assertSucceeds(watchAdviserGroups(db, 'adviser1'));
    if (snapshot.size !== 1 || snapshot.docs[0].id !== 'group1') {
      throw new Error('expected group1');
    }
  });

  it('8. group_service.watchChapters: query the chapters of a group', async () => {
    const db = dbFor('student1');
    const snapshot = await assertSucceeds(watchChapters(db, 'group1'));
    if (snapshot.size !== 5) {
      throw new Error(`expected 5 chapters, got ${snapshot.size}`);
    }
  });

  it('9. group_service.createGroup: batch write of the group plus its five chapters', async () => {
    const db = dbFor('student1');
    const groupId = await assertSucceeds(
      createGroup(db, {
        name: 'Fresh Group',
        code: 'NEW123',
        adviserId: 'adviser1',
        creatorUid: 'student1',
      }),
    );
    const snapshot = await db.collection('groups').doc(groupId).collection('chapters').get();
    if (snapshot.size !== 5) {
      throw new Error(`expected 5 chapters, got ${snapshot.size}`);
    }
  });

  it('10. group_service.createGroup: the group code lookup query', async () => {
    const db = dbFor('student1');
    await assertSucceeds(db.collection('groups').where('code', '==', 'ABC123').limit(1).get());
  });

  it('11. group_service.joinGroup: the group code lookup query', async () => {
    const db = dbFor('student3');
    await assertSucceeds(db.collection('groups').where('code', '==', 'ABC123').limit(1).get());
  });

  it('12. group_service.joinGroup: a second student joins group1', async () => {
    const db = dbFor('student3');
    await assertSucceeds(joinGroup(db, { code: 'ABC123', studentUid: 'student3' }));
  });

  it('13. group_service.joinGroup: re-joining with the same uid changes nothing', async () => {
    const db = dbFor('student1');
    await assertSucceeds(joinGroup(db, { code: 'ABC123', studentUid: 'student1' }));
  });

  it('14. chapter_service.watchChapter: reading one chapter document', async () => {
    const db = dbFor('student1');
    await assertSucceeds(watchChapter(db, 'group1', 'chapter1'));
  });

  it('15. chapter_service.watchVersions: query the versions of a chapter', async () => {
    const db = dbFor('student1');
    const snapshot = await assertSucceeds(watchVersions(db, 'group1', 'chapter3'));
    if (snapshot.size !== 2) {
      throw new Error(`expected 2 versions, got ${snapshot.size}`);
    }
  });

  it('16. chapter_service.watchLatestVersion: query the newest version only', async () => {
    const db = dbFor('adviser1');
    const snapshot = await assertSucceeds(watchLatestVersion(db, 'group1', 'chapter3'));
    if (snapshot.size !== 1 || snapshot.docs[0].data().versionNumber !== 2) {
      throw new Error('expected version 2');
    }
  });

  it('17. chapter_service.uploadVersion: the upload transaction on a pending chapter', async () => {
    const db = dbFor('student1');
    await assertSucceeds(
      uploadVersion(db, {
        groupId: 'group1',
        chapterId: 'chapter4',
        uploaderUid: 'student1',
        fileName: 'chapter4-v1.pdf',
        fileBytes: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])),
      }),
    );
    const snapshot = await db.collection('groups').doc('group1').collection('chapters').doc('chapter4').get();
    if (snapshot.data().versionCount !== 1) {
      throw new Error('expected versionCount 1');
    }
  });

  it('18. chapter_service.uploadVersion: the upload transaction turns for_revision back into pending', async () => {
    const db = dbFor('student1');
    await assertSucceeds(
      uploadVersion(db, {
        groupId: 'group1',
        chapterId: 'chapter2',
        uploaderUid: 'student1',
        fileName: 'chapter2-v2.pdf',
        fileBytes: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])),
      }),
    );
    const snapshot = await db.collection('groups').doc('group1').collection('chapters').doc('chapter2').get();
    if (snapshot.data().status !== 'pending' || snapshot.data().versionCount !== 2) {
      throw new Error('expected pending and versionCount 2');
    }
  });

  it('19. chapter_service.getFileBytes: reading the file content', async () => {
    const db = dbFor('student1');
    await assertSucceeds(getFileBytes(db, 'versionChapter2V1'));
  });

  it('20. review_service.watchComments: query the comments of a chapter', async () => {
    const db = dbFor('student1');
    const snapshot = await assertSucceeds(watchComments(db, 'group1', 'chapter1'));
    if (snapshot.size !== 1) {
      throw new Error(`expected 1 comment, got ${snapshot.size}`);
    }
  });

  it('21. review_service.saveReview: the review batch with for_revision', async () => {
    const db = dbFor('adviser1');
    await assertSucceeds(
      saveReview(db, {
        groupId: 'group1',
        chapterId: 'chapter4',
        adviserUid: 'adviser1',
        adviserName: 'Adviser One',
        text: 'Please add more references.',
        status: 'for_revision',
        versionNumber: 1,
      }),
    );
    const snapshot = await db.collection('groups').doc('group1').collection('chapters').doc('chapter4').get();
    if (snapshot.data().status !== 'for_revision') {
      throw new Error('expected status for_revision');
    }
  });

  it('22. review_service.saveReview: the review batch with approved', async () => {
    const db = dbFor('adviser1');
    await assertSucceeds(
      saveReview(db, {
        groupId: 'group1',
        chapterId: 'chapter4',
        adviserUid: 'adviser1',
        adviserName: 'Adviser One',
        text: 'Looks good.',
        status: 'approved',
        versionNumber: 1,
      }),
    );
    const snapshot = await db.collection('groups').doc('group1').collection('chapters').doc('chapter4').get();
    if (snapshot.data().status !== 'approved') {
      throw new Error('expected status approved');
    }
  });

  it('23. defense_service.watchGroupSchedule: a student reads the defenses of the group', async () => {
    const db = dbFor('student1');
    const snapshot = await assertSucceeds(watchGroupSchedule(db, 'group1'));
    if (snapshot.size !== 1) {
      throw new Error(`expected 1 defense, got ${snapshot.size}`);
    }
  });

  it('24. defense_service.watchGroupSchedule: the adviser reads the defenses of the group', async () => {
    const db = dbFor('adviser1');
    const snapshot = await assertSucceeds(watchGroupSchedule(db, 'group1'));
    if (snapshot.size !== 1) {
      throw new Error(`expected 1 defense, got ${snapshot.size}`);
    }
  });

  it('25. defense_service.saveSchedule: the adviser reads a defense document that does not exist', async () => {
    const db = dbFor('adviser1');
    await assertSucceeds(db.collection('defenses').doc('this-does-not-exist-yet').get());
  });

  it('26. defense_service.saveSchedule: the defense save transaction creates the document', async () => {
    const db = dbFor('adviser1');
    await assertSucceeds(
      saveSchedule(db, {
        groupId: 'group1',
        adviserId: 'adviser1',
        venue: 'Gym/Hall',
        dateTime: new Date('2026-12-20T13:30:00Z'),
      }),
    );
    const snapshot = await db
      .collection('defenses')
      .doc(defenseIdFor('gym/hall', new Date('2026-12-20T13:30:00Z')))
      .get();
    if (!snapshot.exists) {
      throw new Error('expected the defense document to exist');
    }
  });

  it('27. A second member of the group reads chapters, versions, comments and file content', async () => {
    const db = dbFor('student2');
    await assertSucceeds(watchChapters(db, 'group1'));
    await assertSucceeds(watchVersions(db, 'group1', 'chapter3'));
    await assertSucceeds(watchComments(db, 'group1', 'chapter1'));
    await assertSucceeds(getFileBytes(db, 'versionChapter2V1'));
  });

  it('28. The adviser of the group reads chapters, versions, comments and file content', async () => {
    const db = dbFor('adviser1');
    await assertSucceeds(watchChapters(db, 'group1'));
    await assertSucceeds(watchVersions(db, 'group1', 'chapter3'));
    await assertSucceeds(watchComments(db, 'group1', 'chapter1'));
    await assertSucceeds(getFileBytes(db, 'versionChapter2V1'));
  });

  it('28b. The adviser of the group can delete a defense, but can never update it in place', async () => {
    const db = dbFor('adviser1');
    // Updating in place would move the booking without the venue check, so
    // it must be refused for everybody.
    await assertFails(
      db.collection('defenses').doc('defenseGroup1').update({ venue: 'Room 302' }),
    );
    // Removing the schedule is allowed for the adviser of the group.
    await assertSucceeds(db.collection('defenses').doc('defenseGroup1').delete());
  });
});

describe('DENIED - signed out access', () => {
  it('29. A signed out user cannot read users', async () => {
    await assertFails(anonDb().collection('users').doc('student1').get());
  });

  it('30. A signed out user cannot list groups', async () => {
    await assertFails(anonDb().collection('groups').get());
  });

  it('31. A signed out user cannot read chapters', async () => {
    await assertFails(chapterRef(anonDb(), 'group1', 'chapter1').get());
  });

  it('32. A signed out user cannot read versions', async () => {
    await assertFails(
      chapterRef(anonDb(), 'group1', 'chapter3').collection('versions').get(),
    );
  });

  it('33. A signed out user cannot read comments', async () => {
    await assertFails(
      chapterRef(anonDb(), 'group1', 'chapter1').collection('comments').get(),
    );
  });

  it('34. A signed out user cannot read file content', async () => {
    await assertFails(anonDb().collection('fileData').doc('versionChapter2V1').get());
  });

  it('35. A signed out user cannot read defenses', async () => {
    await assertFails(anonDb().collection('defenses').doc('defenseGroup1').get());
  });
});

describe('DENIED - users collection', () => {
  it('36. A user cannot be created with the role admin', async () => {
    const db = dbFor('student1');
    await assertFails(
      register(db, 'student1', { name: 'Student One', email: 'x@example.com', role: 'admin' }),
    );
  });

  it('37. A user cannot create another user document', async () => {
    const db = dbFor('student1');
    await assertFails(
      register(db, 'student2', { name: 'Student Two', email: 's2@example.com', role: 'student' }),
    );
  });

  it('38. A user cannot update another user document', async () => {
    const db = dbFor('student1');
    await assertFails(db.collection('users').doc('student2').update({ name: 'Hacked' }));
  });

  it('39. A user cannot change their own role', async () => {
    const db = dbFor('student1');
    await assertFails(db.collection('users').doc('student1').update({ role: 'adviser' }));
  });
});

describe('DENIED - groups collection', () => {
  it('40. A student cannot create a group with somebody else in memberIds', async () => {
    const db = dbFor('student1');
    await assertFails(
      db.collection('groups').doc().set({
        name: 'Bad Group',
        code: 'BAD001',
        adviserId: 'adviser1',
        memberIds: ['student1', 'outsider'],
      }),
    );
  });

  it('41. A student cannot create a group with a non-adviser as adviserId', async () => {
    const db = dbFor('student1');
    await assertFails(
      db.collection('groups').doc().set({
        name: 'Bad Adviser',
        code: 'BAD002',
        adviserId: 'student3',
        memberIds: ['student1'],
      }),
    );
  });

  it('42. An adviser cannot create a group', async () => {
    const db = dbFor('adviser1');
    await assertFails(
      db.collection('groups').doc().set({
        name: 'Adviser Group',
        code: 'BAD003',
        adviserId: 'adviser1',
        memberIds: ['adviser1'],
      }),
    );
  });

  it('43. Somebody else uid cannot be added to memberIds', async () => {
    const db = dbFor('student1');
    await assertFails(
      db.collection('groups').doc('group2').update({ memberIds: arrayUnion('outsider') }),
    );
  });

  it('44. Other group fields cannot be changed while joining', async () => {
    const db = dbFor('student3');
    await assertFails(
      db.collection('groups').doc('group1').update({
        name: 'Hacked Name',
        memberIds: arrayUnion('student3'),
      }),
    );
  });
});

describe('DENIED - chapter data', () => {
  it('45. A non-member cannot read the chapters', async () => {
    const db = dbFor('outsider');
    await assertFails(watchChapters(db, 'group1'));
  });

  it('46. A non-member cannot read the versions', async () => {
    const db = dbFor('outsider');
    await assertFails(watchVersions(db, 'group1', 'chapter3'));
  });

  it('47. A non-member cannot read the comments', async () => {
    const db = dbFor('outsider');
    await assertFails(watchComments(db, 'group1', 'chapter1'));
  });

  it('48. A non-member cannot read the file content', async () => {
    const db = dbFor('outsider');
    await assertFails(getFileBytes(db, 'versionChapter2V1'));
  });

  it('49. A member cannot set the status to approved directly', async () => {
    const db = dbFor('student1');
    await assertFails(chapterRef(db, 'group1', 'chapter4').update({ status: 'approved' }));
  });

  it('50. versionCount cannot jump by two', async () => {
    const db = dbFor('student1');
    await assertFails(
      chapterRef(db, 'group1', 'chapter4').update({ versionCount: 2, status: 'pending' }),
    );
  });

  it('51. A chapter that is approved cannot receive a new upload', async () => {
    const db = dbFor('student1');
    await assertFails(
      uploadVersion(db, {
        groupId: 'group1',
        chapterId: 'chapter3',
        uploaderUid: 'student1',
        fileName: 'chapter3-v3.pdf',
        fileBytes: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])),
      }),
    );
  });

  it('52. The adviser of another group cannot review the chapter', async () => {
    const db = dbFor('adviser2');
    await assertFails(chapterRef(db, 'group1', 'chapter4').update({ status: 'approved' }));
  });

  it('53. The adviser of another group cannot create a comment', async () => {
    const db = dbFor('adviser2');
    await assertFails(
      saveReview(db, {
        groupId: 'group1',
        chapterId: 'chapter4',
        adviserUid: 'adviser2',
        adviserName: 'Adviser Two',
        text: 'Not my group.',
        status: 'approved',
        versionNumber: 1,
      }),
    );
  });

  it('54. A student cannot create a comment', async () => {
    const db = dbFor('student1');
    await assertFails(
      saveReview(db, {
        groupId: 'group1',
        chapterId: 'chapter4',
        adviserUid: 'student1',
        adviserName: 'Student One',
        text: 'I approve my own work.',
        status: 'approved',
        versionNumber: 1,
      }),
    );
  });

  it('55. A comment cannot use somebody else authorId', async () => {
    const db = dbFor('adviser1');
    // The adviser writes the comment, but the authorId belongs to somebody
    // else. The whole batch must fail.
    const cr = chapterRef(db, 'group1', 'chapter4');
    const batch = writeBatch(db);
    batch.set(cr.collection('comments').doc(), {
      text: 'Written by somebody else.',
      authorId: 'student1',
      authorName: 'Student One',
      status: 'approved',
      versionNumber: 1,
      createdAt: serverTimestamp(),
    });
    batch.update(cr, { status: 'approved' });
    await assertFails(batch.commit());
  });
});

describe('DENIED - file content', () => {
  it('56. File content over 716800 bytes cannot be created', async () => {
    const db = dbFor('student1');
    await assertFails(
      db.collection('fileData').doc('tooBig').set({
        bytes: Bytes.fromUint8Array(new Uint8Array(MAX_FILE_BYTES + 1)),
        groupId: 'group1',
      }),
    );
  });

  it('57. A non-member cannot create file content', async () => {
    const db = dbFor('outsider');
    await assertFails(
      db.collection('fileData').doc('notMine').set({
        bytes: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])),
        groupId: 'group1',
      }),
    );
  });
});

describe('DENIED - defenses', () => {
  it('58. A student cannot create a defense', async () => {
    const db = dbFor('student1');
    await assertFails(
      db.collection('defenses').doc('studentDefense').set({
        groupId: 'group1',
        adviserId: 'student1',
        venue: 'Room 999',
        venueKey: 'room 999',
        dateTime: Timestamp.fromDate(new Date('2026-12-25T10:00:00Z')),
        createdAt: serverTimestamp(),
      }),
    );
  });

  it('59. An adviser cannot create a defense for a group they do not advise', async () => {
    const db = dbFor('adviser1');
    await assertFails(
      db.collection('defenses').doc('wrongGroupDefense').set({
        groupId: 'group2',
        adviserId: 'adviser1',
        venue: 'Room 999',
        venueKey: 'room 999',
        dateTime: Timestamp.fromDate(new Date('2026-12-25T10:00:00Z')),
        createdAt: serverTimestamp(),
      }),
    );
  });
});

describe('DENIED - chapter creation', () => {
  it('60. A chapter cannot be created outside the group creation batch', async () => {
    const db = dbFor('student1');
    const groupId = await createGroupDocumentOnly(db, {
      name: 'Group Without Chapters',
      code: 'NOCH01',
      adviserId: 'adviser1',
      creatorUid: 'student1',
    });
    await assertFails(
      chapterRef(db, groupId, 'chapter1').set({ number: 1, status: 'pending', versionCount: 0 }),
    );
  });

  it('61. A chapter with number 6 cannot be created in the group batch', async () => {
    const db = dbFor('student1');
    const groupRef = db.collection('groups').doc();
    const batch = writeBatch(db);
    batch.set(groupRef, {
      name: 'Bad Chapters',
      code: 'BAD006',
      adviserId: 'adviser1',
      memberIds: ['student1'],
    });
    batch.set(groupRef.collection('chapters').doc('chapter6'), {
      number: 6,
      status: 'pending',
      versionCount: 0,
    });
    await assertFails(batch.commit());
  });

  it('62. A chapter whose id does not match its number cannot be created', async () => {
    const db = dbFor('student1');
    const groupRef = db.collection('groups').doc();
    const batch = writeBatch(db);
    batch.set(groupRef, {
      name: 'Mismatched Chapters',
      code: 'BAD007',
      adviserId: 'adviser1',
      memberIds: ['student1'],
    });
    batch.set(groupRef.collection('chapters').doc('chapter9'), {
      number: 1,
      status: 'pending',
      versionCount: 0,
    });
    await assertFails(batch.commit());
  });
});

describe('DENIED - deletes and updates that are never allowed', () => {
  it('63. A user document cannot be deleted', async () => {
    const db = dbFor('student1');
    await assertFails(db.collection('users').doc('student1').delete());
  });

  it('64. A group cannot be deleted', async () => {
    const db = dbFor('student1');
    await assertFails(db.collection('groups').doc('group1').delete());
  });

  it('65. A chapter cannot be deleted', async () => {
    const db = dbFor('adviser1');
    await assertFails(chapterRef(db, 'group1', 'chapter1').delete());
  });

  it('66. A version cannot be deleted', async () => {
    const db = dbFor('student1');
    await assertFails(
      chapterRef(db, 'group1', 'chapter3').collection('versions').doc('versionChapter3V1').delete(),
    );
  });

  it('67. A comment cannot be deleted', async () => {
    const db = dbFor('adviser1');
    await assertFails(
      chapterRef(db, 'group1', 'chapter1').collection('comments').doc('comment1').delete(),
    );
  });

  it('68. File content cannot be deleted', async () => {
    const db = dbFor('student1');
    await assertFails(db.collection('fileData').doc('versionChapter2V1').delete());
  });

  it('69. A defense cannot be deleted by somebody who is not the group adviser', async () => {
    const db = dbFor('student1');
    await assertFails(db.collection('defenses').doc('defenseGroup1').delete());
    const otherAdviser = dbFor('adviser2');
    await assertFails(otherAdviser.collection('defenses').doc('defenseGroup1').delete());
  });

  it('70. A version cannot be updated', async () => {
    const db = dbFor('student1');
    await assertFails(
      chapterRef(db, 'group1', 'chapter3')
        .collection('versions')
        .doc('versionChapter3V1')
        .update({ fileName: 'other.docx' }),
    );
  });

  it('71. A comment cannot be updated', async () => {
    const db = dbFor('adviser1');
    await assertFails(
      chapterRef(db, 'group1', 'chapter1')
        .collection('comments')
        .doc('comment1')
        .update({ text: 'Changed' }),
    );
  });
});

describe('ALLOWED - reschedule a defense', () => {
  it('72. defense_service.rescheduleDefense: the adviser of the group moves the schedule', async () => {
    const db = dbFor('adviser1');
    const newDate = new Date('2026-12-16T14:00:00Z');

    await assertSucceeds(
      rescheduleDefense(db, {
        groupId: 'group1',
        adviserId: 'adviser1',
        oldDefenseId: 'defenseGroup1',
        venue: 'Room 204',
        dateTime: newDate,
        reason: 'Room 301 is under repair.',
      }),
    );

    const oldSnapshot = await db.collection('defenses').doc('defenseGroup1').get();
    if (oldSnapshot.exists) {
      throw new Error('expected the old defense document to be deleted');
    }

    const newSnapshot = await db
      .collection('defenses')
      .doc(defenseIdFor('room 204', newDate))
      .get();
    if (!newSnapshot.exists) {
      throw new Error('expected the new defense document to exist');
    }

    const history = await watchDefenseHistory(db, 'group1');
    if (history.size !== 2) {
      throw new Error(`expected 2 history entries, got ${history.size}`);
    }

    // The old details come from the document that was read inside the
    // transaction, not from the screen.
    const entry = history.docs
      .map((doc) => doc.data())
      .find((item) => item.reason === 'Room 301 is under repair.');
    if (!entry) {
      throw new Error('expected a history entry for the reschedule');
    }
    if (entry.oldVenue !== 'Room 301') {
      throw new Error(`expected oldVenue Room 301, got ${entry.oldVenue}`);
    }
    if (entry.newVenue !== 'Room 204') {
      throw new Error(`expected newVenue Room 204, got ${entry.newVenue}`);
    }
    if (entry.changedBy !== 'adviser1') {
      throw new Error(`expected changedBy adviser1, got ${entry.changedBy}`);
    }
  });

  it('73. defense_service.rescheduleDefense: a schedule in the past can still be moved', async () => {
    const db = dbFor('adviser1');
    const pastDate = new Date('2020-01-05T09:00:00Z');
    const newDate = new Date('2026-12-18T10:00:00Z');

    // A schedule that already happened.
    await db.collection('defenses').doc('defenseInThePast').set({
      groupId: 'group1',
      adviserId: 'adviser1',
      venue: 'Room 101',
      venueKey: 'room 101',
      dateTime: Timestamp.fromDate(pastDate),
      createdAt: CREATED_AT,
    });

    await assertSucceeds(
      rescheduleDefense(db, {
        groupId: 'group1',
        adviserId: 'adviser1',
        oldDefenseId: 'defenseInThePast',
        venue: 'Room 202',
        dateTime: newDate,
        reason: 'The defense was held too early.',
      }),
    );

    const history = await watchDefenseHistory(db, 'group1');
    const entry = history.docs
      .map((doc) => doc.data())
      .find((item) => item.reason === 'The defense was held too early.');
    if (!entry) {
      throw new Error('expected a history entry for the reschedule');
    }
    if (entry.oldVenue !== 'Room 101') {
      throw new Error(`expected oldVenue Room 101, got ${entry.oldVenue}`);
    }
    if (entry.newVenue !== 'Room 202') {
      throw new Error(`expected newVenue Room 202, got ${entry.newVenue}`);
    }
  });

  it('74. defense_service.rescheduleDefense: a member reads the schedule changes', async () => {
    const db = dbFor('student1');
    const snapshot = await assertSucceeds(watchDefenseHistory(db, 'group1'));
    if (snapshot.size !== 1) {
      throw new Error(`expected 1 history entry, got ${snapshot.size}`);
    }
  });

  it('75. defense_service.rescheduleDefense: the adviser reads the schedule changes', async () => {
    const db = dbFor('adviser1');
    const snapshot = await assertSucceeds(watchDefenseHistory(db, 'group1'));
    if (snapshot.size !== 1) {
      throw new Error(`expected 1 history entry, got ${snapshot.size}`);
    }
  });

  it('76. defense_service.rescheduleDefense: the adviser adds a schedule change', async () => {
    const db = dbFor('adviser1');
    await assertSucceeds(
      createDefenseHistory(db, {
        groupId: 'group1',
        historyId: 'history2',
        reason: 'The panel changed.',
        changedBy: 'adviser1',
      }),
    );
  });
});

describe('DENIED - reschedule a defense', () => {
  it('77. Another adviser cannot move the schedule of a group they do not advise', async () => {
    const db = dbFor('adviser2');
    await assertFails(
      rescheduleDefense(db, {
        groupId: 'group1',
        adviserId: 'adviser2',
        oldDefenseId: 'defenseGroup1',
        venue: 'Room 204',
        dateTime: new Date('2026-12-16T14:00:00Z'),
        reason: 'Not my group.',
      }),
    );
  });

  it('78. A student cannot move the schedule', async () => {
    const db = dbFor('student1');
    await assertFails(
      rescheduleDefense(db, {
        groupId: 'group1',
        adviserId: 'student1',
        oldDefenseId: 'defenseGroup1',
        venue: 'Room 204',
        dateTime: new Date('2026-12-16T14:00:00Z'),
        reason: 'I want a different room.',
      }),
    );
  });

  it('79. The schedule cannot be moved onto a slot booked by another group', async () => {
    const db = dbFor('adviser1');
    // group2 already has "Gym/Hall" at that exact time, under the document
    // id the app builds. The app refuses the move before any write, so the
    // transaction fails and nothing is changed.
    let failed = false;
    try {
      await rescheduleDefense(db, {
        groupId: 'group1',
        adviserId: 'adviser1',
        oldDefenseId: 'defenseGroup1',
        venue: 'Gym/Hall',
        dateTime: new Date('2026-12-14T09:00:00Z'),
        reason: 'Trying the other room.',
      });
    } catch (error) {
      failed = true;
      if (!String(error.message).includes('already booked')) {
        throw new Error(`expected the booked message, got ${error.message}`);
      }
    }
    if (!failed) {
      throw new Error('expected the reschedule to fail');
    }

    const oldSnapshot = await db.collection('defenses').doc('defenseGroup1').get();
    if (!oldSnapshot.exists) {
      throw new Error('expected the old schedule to still exist');
    }
  });

  it('80. A member of another group cannot read the schedule changes', async () => {
    const db = dbFor('student3');
    await assertFails(watchDefenseHistory(db, 'group1'));
  });

  it('81. A signed out user cannot read the schedule changes', async () => {
    await assertFails(watchDefenseHistory(anonDb(), 'group1'));
  });

  it('82. A student cannot add a schedule change', async () => {
    const db = dbFor('student1');
    await assertFails(
      createDefenseHistory(db, {
        groupId: 'group1',
        historyId: 'history3',
        reason: 'I moved it myself.',
        changedBy: 'student1',
      }),
    );
  });

  it('83. An adviser cannot add a schedule change for a group they do not advise', async () => {
    const db = dbFor('adviser2');
    await assertFails(
      createDefenseHistory(db, {
        groupId: 'group1',
        historyId: 'history4',
        reason: 'Not my group.',
        changedBy: 'adviser2',
      }),
    );
  });

  it('84. A schedule change cannot use an empty reason', async () => {
    const db = dbFor('adviser1');
    await assertFails(
      createDefenseHistory(db, {
        groupId: 'group1',
        historyId: 'history5',
        reason: '',
        changedBy: 'adviser1',
      }),
    );
  });

  it('85. A schedule change cannot use a reason longer than 200 characters', async () => {
    const db = dbFor('adviser1');
    await assertFails(
      createDefenseHistory(db, {
        groupId: 'group1',
        historyId: 'history6',
        reason: 'a'.repeat(201),
        changedBy: 'adviser1',
      }),
    );
  });

  it('86. A schedule change cannot use somebody else as changedBy', async () => {
    const db = dbFor('adviser1');
    await assertFails(
      createDefenseHistory(db, {
        groupId: 'group1',
        historyId: 'history7',
        reason: 'Written for somebody else.',
        changedBy: 'adviser2',
      }),
    );
  });

  it('87. A schedule change cannot use a change date that is not the server time', async () => {
    const db = dbFor('adviser1');
    await assertFails(
      createDefenseHistory(db, {
        groupId: 'group1',
        historyId: 'history8',
        reason: 'Made up change date.',
        changedBy: 'adviser1',
        createdAt: Timestamp.fromDate(new Date('2026-01-01T00:00:00Z')),
      }),
    );
  });

  it('88. A schedule change cannot be updated', async () => {
    const db = dbFor('adviser1');
    await assertFails(
      defenseHistoryRef(db, 'group1', 'history1').update({ reason: 'Changed' }),
    );
  });

  it('89. A schedule change cannot be deleted', async () => {
    const db = dbFor('adviser1');
    await assertFails(defenseHistoryRef(db, 'group1', 'history1').delete());
  });
});

describe('ALLOWED - the locked chapter rules', () => {
  it('90. review_service.saveReview: a review before approval still works', async () => {
    const db = dbFor('adviser1');
    // Chapter 4 is still pending, so the adviser can review it.
    await assertSucceeds(
      saveReview(db, {
        groupId: 'group1',
        chapterId: 'chapter4',
        adviserUid: 'adviser1',
        adviserName: 'Adviser One',
        text: 'Please add more references.',
        status: 'for_revision',
        versionNumber: 1,
      }),
    );
    const snapshot = await chapterRef(db, 'group1', 'chapter4').get();
    if (snapshot.data().status !== 'for_revision') {
      throw new Error('expected status for_revision');
    }
  });

  it('91. chapter_service.uploadVersion: a student can upload to chapter 2 once chapter 1 is approved', async () => {
    const db = dbFor('student1');
    // The seed already has chapter 1 approved.
    await assertSucceeds(
      uploadVersion(db, {
        groupId: 'group1',
        chapterId: 'chapter2',
        uploaderUid: 'student1',
        fileName: 'chapter2-v2.pdf',
        fileBytes: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])),
      }),
    );
    const snapshot = await chapterRef(db, 'group1', 'chapter2').get();
    if (snapshot.data().versionCount !== 2) {
      throw new Error('expected versionCount 2');
    }
  });

  it('92. chapter_service.uploadVersion: a student can always upload to chapter 1', async () => {
    const db = dbFor('student1');
    // Chapter 1 has no chapter before it, so it is never locked.
    await setChapterStatus('group1', 'chapter1', 'pending');
    await assertSucceeds(
      uploadVersion(db, {
        groupId: 'group1',
        chapterId: 'chapter1',
        uploaderUid: 'student1',
        fileName: 'chapter1-v2.pdf',
        fileBytes: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])),
      }),
    );
    const snapshot = await chapterRef(db, 'group1', 'chapter1').get();
    if (snapshot.data().versionCount !== 2) {
      throw new Error('expected versionCount 2');
    }
  });

  it('93. chapter_service.uploadVersion: chapter 5 can be uploaded to once chapter 4 is approved', async () => {
    const db = dbFor('student1');
    await setChapterStatus('group1', 'chapter4', 'approved');
    await assertSucceeds(
      uploadVersion(db, {
        groupId: 'group1',
        chapterId: 'chapter5',
        uploaderUid: 'student1',
        fileName: 'chapter5-v1.pdf',
        fileBytes: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])),
      }),
    );
    const snapshot = await chapterRef(db, 'group1', 'chapter5').get();
    if (snapshot.data().versionCount !== 1) {
      throw new Error('expected versionCount 1');
    }
  });
});

describe('DENIED - the locked chapter rules', () => {
  it('94. An adviser cannot change the status of a chapter that is already approved', async () => {
    const db = dbFor('adviser1');
    // Chapter 1 is approved in the seed, so it is locked for good.
    await assertFails(chapterRef(db, 'group1', 'chapter1').update({ status: 'for_revision' }));
  });

  it('95. An adviser cannot add a review to a chapter that is already approved', async () => {
    const db = dbFor('adviser1');
    await assertFails(
      saveReview(db, {
        groupId: 'group1',
        chapterId: 'chapter1',
        adviserUid: 'adviser1',
        adviserName: 'Adviser One',
        text: 'I want to change my mind.',
        status: 'for_revision',
        versionNumber: 1,
      }),
    );
    // Nothing was saved: the seeded comment is still the only one, and the
    // status is still approved.
    const comments = await watchComments(db, 'group1', 'chapter1');
    if (comments.size !== 1) {
      throw new Error(`expected 1 comment, got ${comments.size}`);
    }
    const snapshot = await chapterRef(db, 'group1', 'chapter1').get();
    if (snapshot.data().status !== 'approved') {
      throw new Error('expected status approved');
    }
  });

  it('96. An adviser cannot review a chapter a second time after it was approved', async () => {
    const db = dbFor('adviser1');
    // The first review approves the chapter.
    await assertSucceeds(
      saveReview(db, {
        groupId: 'group1',
        chapterId: 'chapter4',
        adviserUid: 'adviser1',
        adviserName: 'Adviser One',
        text: 'Looks good.',
        status: 'approved',
        versionNumber: 1,
      }),
    );
    // The second review must be refused.
    await assertFails(
      saveReview(db, {
        groupId: 'group1',
        chapterId: 'chapter4',
        adviserUid: 'adviser1',
        adviserName: 'Adviser One',
        text: 'Actually, please revise it.',
        status: 'for_revision',
        versionNumber: 1,
      }),
    );
    // The refused review saved nothing.
    const comments = await watchComments(db, 'group1', 'chapter4');
    if (comments.size !== 1) {
      throw new Error(`expected 1 comment, got ${comments.size}`);
    }
    const snapshot = await chapterRef(db, 'group1', 'chapter4').get();
    if (snapshot.data().status !== 'approved') {
      throw new Error('expected status approved');
    }
  });

  it('97. A student cannot upload to chapter 2 while chapter 1 is pending', async () => {
    const db = dbFor('student1');
    await setChapterStatus('group1', 'chapter1', 'pending');
    await assertFails(
      uploadVersion(db, {
        groupId: 'group1',
        chapterId: 'chapter2',
        uploaderUid: 'student1',
        fileName: 'chapter2-v2.pdf',
        fileBytes: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])),
      }),
    );
  });

  it('98. A student cannot upload to chapter 2 while chapter 1 is for_revision', async () => {
    const db = dbFor('student1');
    await setChapterStatus('group1', 'chapter1', 'for_revision');
    await assertFails(
      uploadVersion(db, {
        groupId: 'group1',
        chapterId: 'chapter2',
        uploaderUid: 'student1',
        fileName: 'chapter2-v2.pdf',
        fileBytes: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])),
      }),
    );
  });

  it('99. A student cannot upload to chapter 5 while chapter 4 is not approved', async () => {
    const db = dbFor('student1');
    // Chapter 4 is pending in the seed.
    await assertFails(
      uploadVersion(db, {
        groupId: 'group1',
        chapterId: 'chapter5',
        uploaderUid: 'student1',
        fileName: 'chapter5-v1.pdf',
        fileBytes: Bytes.fromUint8Array(new Uint8Array([1, 2, 3])),
      }),
    );
  });
});
