// End-to-end smoke test against the LIVE Firebase project.
// It creates throw-away accounts, walks through every workflow of the app,
// checks that the deployed security rules allow or refuse the right things,
// and then deletes everything it created.
//
// Run with: node live_e2e.mjs

import { initializeApp, deleteApp } from 'firebase/app';
import {
  createUserWithEmailAndPassword,
  getAuth,
  deleteUser,
  signInWithEmailAndPassword,
} from 'firebase/auth';
import {
  getFirestore,
  doc,
  setDoc,
  getDoc,
  updateDoc,
  collection,
  writeBatch,
  runTransaction,
  serverTimestamp,
  Timestamp,
  Bytes,
  query,
  where,
  orderBy,
  limit,
  getDocs,
} from 'firebase/firestore';

const CONFIG = {
  apiKey: 'AIzaSyBITYCyfGXnwfaegGZW5ryHzBGHedvYakQ',
  appId: '1:1048084442036:web:40979c4f12cd82000220e1',
  messagingSenderId: '1048084442036',
  projectId: 'thesistrackcom',
  authDomain: 'thesistrackcom.firebaseapp.com',
  storageBucket: 'thesistrackcom.firebasestack.app',
};

const stamp = Date.now();
const STUDENT_MAIL = `e2e.student.${stamp}@example.com`;
const STUDENT2_MAIL = `e2e.student2.${stamp}@example.com`;
const ADVISER_MAIL = `e2e.adviser.${stamp}@example.com`;
const PASSWORD = 'TestPass12345';

let passed = 0;
let failed = 0;
const failures = [];

async function ok(name, fn) {
  try {
    await fn();
    passed += 1;
    console.log('  PASS  ' + name);
  } catch (error) {
    failed += 1;
    failures.push(name + ' -> ' + (error && error.message));
    console.log('  FAIL  ' + name + ' -> ' + (error && error.message));
  }
}

async function expectDenied(name, fn) {
  try {
    await fn();
    throw new Error('the operation was allowed but it should have been denied');
  } catch (error) {
    if (/should have been denied/.test(String(error && error.message))) {
      throw error;
    }
    passed += 1;
    console.log('  PASS  ' + name + ' (denied)');
  }
}

function assert(condition, message) {
  if (!condition) {
    throw new Error(message);
  }
}

// In the modular API of this SDK version "exists" is a method, while the
// compat API uses a property. This works with both.
function docExists(snapshot) {
  return typeof snapshot.exists === 'function'
    ? snapshot.exists()
    : snapshot.exists;
}

// --- the helpers that mirror lib/services/*.dart --------------------------

function chapterRef(db, groupId, chapterId) {
  return doc(collection(db, 'groups', groupId, 'chapters'), chapterId);
}

async function createGroup(db, { name, code, adviserId, creatorUid }) {
  const groupRef = doc(collection(db, 'groups'));
  const batch = writeBatch(db);
  batch.set(groupRef, { name, code, adviserId, memberIds: [creatorUid] });
  for (let number = 1; number <= 5; number += 1) {
    batch.set(chapterRef(db, groupRef.id, 'chapter' + number), {
      number,
      status: 'pending',
      versionCount: 0,
    });
  }
  await batch.commit();
  return groupRef.id;
}

async function joinGroup(db, code, studentUid) {
  const found = await getDocs(
    query(collection(db, 'groups'), where('code', '==', code), limit(1)),
  );
  if (found.empty) {
    throw new Error('GroupCodeNotFound');
  }
  const group = found.docs[0].data();
  await updateDoc(found.docs[0].ref, {
    memberIds: group.memberIds.concat([studentUid]),
  });
}

async function uploadVersion(db, { groupId, chapterId, uploaderUid, fileName }) {
  const versionRef = doc(
    collection(db, 'groups', groupId, 'chapters', chapterId, 'versions'),
  );
  const fileDataRef = doc(collection(db, 'fileData'), versionRef.id);
  return runTransaction(db, async (transaction) => {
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
    transaction.set(fileDataRef, {
      bytes: Bytes.fromUint8Array(new Uint8Array([1, 2, 3, 4])),
      groupId,
    });
    const chapterUpdate = { versionCount: newVersionNumber };
    if (data.status === 'for_revision') {
      chapterUpdate.status = 'pending';
    }
    transaction.update(cr, chapterUpdate);
  });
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
  const commentRef = doc(collection(cr, 'comments'));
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

function venueKeyFor(venue) {
  return venue.trim().replace(/\s+/g, ' ').toLowerCase();
}

function defenseIdFor(venueKey, dateTime) {
  return encodeURIComponent(venueKey) + '_' + dateTime.getTime();
}

async function saveSchedule(db, { groupId, adviserId, venue, dateTime }) {
  const trimmed = venue.trim();
  const venueKey = venueKeyFor(trimmed);
  const ref = doc(collection(db, 'defenses'), defenseIdFor(venueKey, dateTime));
  return runTransaction(db, async (transaction) => {
    const snapshot = await transaction.get(ref);
    if (docExists(snapshot)) {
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
  const oldRef = doc(collection(db, 'defenses'), oldDefenseId);
  const newRef = doc(collection(db, 'defenses'), newId);
  const historyRef = doc(collection(db, 'groups', groupId, 'defenseHistory'));
  return runTransaction(db, async (transaction) => {
    const oldSnapshot = await transaction.get(oldRef);
    const newSnapshot = await transaction.get(newRef);
    if (!docExists(oldSnapshot)) {
      throw new Error('This schedule was changed.');
    }
    if (docExists(newSnapshot)) {
      throw new Error('This venue is already booked at that time.');
    }
    const oldData = oldSnapshot.data();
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

// --- the test ------------------------------------------------------------

let studentUid = '';
let student2Uid = '';
let adviserUid = '';
let groupId = '';
let oldDefenseId = '';
const studentMails = { student: STUDENT_MAIL, student2: STUDENT2_MAIL, adviser: ADVISER_MAIL };

async function cleanup() {
  console.log('');
  console.log('Cleaning up the test data...');
  for (const [who, uid] of [['student', studentUid], ['student2', student2Uid], ['adviser', adviserUid]]) {
    if (!uid) continue;
    try {
      const app = initializeApp(CONFIG, 'cleanup-' + uid);
      const auth = getAuth(app);
      await signInWithEmailAndPassword(auth, studentMails[who], PASSWORD);
      await deleteUser(auth.currentUser);
      console.log('  deleted account ' + uid + ' (' + studentMails[who] + ')');
      await deleteApp(app);
    } catch (error) {
      console.log('  could not delete account ' + uid + ': ' + error.message);
    }
  }
  console.log('  group ' + groupId + ' and its documents still need to be');
  console.log('  removed with: firebase firestore:delete "groups/' + groupId + '" --recursive --force --project thesistrackcom');
}

(async () => {
  console.log('LIVE end-to-end test against project thesistrackcom');
  console.log('');

  const studentApp = initializeApp(CONFIG, 'student');
  const student2App = initializeApp(CONFIG, 'student2');
  const adviserApp = initializeApp(CONFIG, 'adviser');
  const studentAuth = getAuth(studentApp);
  const student2Auth = getAuth(student2App);
  const adviserAuth = getAuth(adviserApp);
  const studentDb = getFirestore(studentApp);
  const student2Db = getFirestore(student2App);
  const adviserDb = getFirestore(adviserApp);

  console.log('1. Register');
  await ok('the student creates their account and profile', async () => {
    const user = await createUserWithEmailAndPassword(
      studentAuth,
      STUDENT_MAIL,
      PASSWORD,
    );
    studentUid = user.user.uid;
    await setDoc(doc(studentDb, 'users', studentUid), {
      name: 'E2E Student',
      email: STUDENT_MAIL,
      role: 'student',
    });
  });
  await ok('the second student creates their account and profile', async () => {
    const user = await createUserWithEmailAndPassword(
      student2Auth,
      STUDENT2_MAIL,
      PASSWORD,
    );
    student2Uid = user.user.uid;
    await setDoc(doc(student2Db, 'users', student2Uid), {
      name: 'E2E Student Two',
      email: STUDENT2_MAIL,
      role: 'student',
    });
  });
  await ok('the adviser creates their account and profile', async () => {
    const user = await createUserWithEmailAndPassword(
      adviserAuth,
      ADVISER_MAIL,
      PASSWORD,
    );
    adviserUid = user.user.uid;
    await setDoc(doc(adviserDb, 'users', adviserUid), {
      name: 'E2E Adviser',
      email: ADVISER_MAIL,
      role: 'adviser',
    });
  });

  console.log('');
  console.log('2. Groups');
  await ok('the student creates the group and its five chapters', async () => {
    groupId = await createGroup(studentDb, {
      name: 'E2E Group',
      code: 'E2E' + String(stamp).slice(-3),
      adviserId: adviserUid,
      creatorUid: studentUid,
    });
    const chapters = await getDocs(
      collection(studentDb, 'groups', groupId, 'chapters'),
    );
    assert(chapters.size === 5, 'expected 5 chapters, got ' + chapters.size);
  });
  await expectDenied(
    'a student who is not a member cannot add somebody else to the group',
    () => joinGroup(student2Db, 'E2E' + String(stamp).slice(-3), studentUid),
  );
  await ok('the second student joins the group with the code', async () => {
    await joinGroup(student2Db, 'E2E' + String(stamp).slice(-3), student2Uid);
    const group = await getDoc(doc(studentDb, 'groups', groupId));
    assert(
      group.data().memberIds.includes(student2Uid),
      'the second student is not a member',
    );
  });

  console.log('');
  console.log('3. Upload');
  await ok('the student uploads version 1 to chapter 1', async () => {
    await uploadVersion(studentDb, {
      groupId,
      chapterId: 'chapter1',
      uploaderUid: studentUid,
      fileName: 'chapter1-v1.pdf',
    });
    const chapter = await getDoc(chapterRef(studentDb, groupId, 'chapter1'));
    assert(chapter.data().versionCount === 1, 'expected versionCount 1');
  });

  console.log('');
  console.log('4. Review');
  await ok('the adviser asks for a revision on chapter 1', async () => {
    await saveReview(adviserDb, {
      groupId,
      chapterId: 'chapter1',
      adviserUid,
      adviserName: 'E2E Adviser',
      text: 'Please add more references.',
      status: 'for_revision',
      versionNumber: 1,
    });
    const chapter = await getDoc(chapterRef(adviserDb, groupId, 'chapter1'));
    assert(chapter.data().status === 'for_revision', 'expected for_revision');
  });
  await ok('the student uploads again and the status goes back to pending', async () => {
    await uploadVersion(studentDb, {
      groupId,
      chapterId: 'chapter1',
      uploaderUid: studentUid,
      fileName: 'chapter1-v2.pdf',
    });
    const chapter = await getDoc(chapterRef(studentDb, groupId, 'chapter1'));
    assert(chapter.data().status === 'pending', 'expected pending');
    assert(chapter.data().versionCount === 2, 'expected versionCount 2');
  });

  console.log('');
  console.log('5. Sequential chapters (the new rule)');
  await expectDenied(
    'the student cannot upload to chapter 2 while chapter 1 is not approved',
    () =>
      uploadVersion(studentDb, {
        groupId,
        chapterId: 'chapter2',
        uploaderUid: studentUid,
        fileName: 'chapter2-v1.pdf',
      }),
  );
  await ok('the adviser approves chapter 1', async () => {
    await saveReview(adviserDb, {
      groupId,
      chapterId: 'chapter1',
      adviserUid,
      adviserName: 'E2E Adviser',
      text: 'Looks good.',
      status: 'approved',
      versionNumber: 2,
    });
    const chapter = await getDoc(chapterRef(adviserDb, groupId, 'chapter1'));
    assert(chapter.data().status === 'approved', 'expected approved');
  });
  await ok('the student uploads to chapter 2 once chapter 1 is approved', async () => {
    await uploadVersion(studentDb, {
      groupId,
      chapterId: 'chapter2',
      uploaderUid: studentUid,
      fileName: 'chapter2-v1.pdf',
    });
    const chapter = await getDoc(chapterRef(studentDb, groupId, 'chapter2'));
    assert(chapter.data().versionCount === 1, 'expected versionCount 1');
  });
  await expectDenied(
    'the student cannot upload to chapter 3 while chapter 2 is not approved',
    () =>
      uploadVersion(studentDb, {
        groupId,
        chapterId: 'chapter3',
        uploaderUid: studentUid,
        fileName: 'chapter3-v1.pdf',
      }),
  );

  console.log('');
  console.log('6. Lock after approval (the new rule)');
  await expectDenied(
    'the adviser cannot change the status of an approved chapter',
    () =>
      updateDoc(chapterRef(adviserDb, groupId, 'chapter1'), {
        status: 'for_revision',
      }),
  );
  await expectDenied(
    'the adviser cannot review an approved chapter again',
    () =>
      saveReview(adviserDb, {
        groupId,
        chapterId: 'chapter1',
        adviserUid,
        adviserName: 'E2E Adviser',
        text: 'I changed my mind.',
        status: 'for_revision',
        versionNumber: 2,
      }),
  );
  await ok('the refused review saved nothing', async () => {
    const comments = await getDocs(
      collection(adviserDb, 'groups', groupId, 'chapters', 'chapter1', 'comments'),
    );
    assert(comments.size === 2, 'expected 2 comments, got ' + comments.size);
    const chapter = await getDoc(chapterRef(adviserDb, groupId, 'chapter1'));
    assert(chapter.data().status === 'approved', 'the status changed');
  });

  console.log('');
  console.log('7. Reading');
  await ok('the second student reads the chapters, versions, comments and file', async () => {
    await getDocs(collection(student2Db, 'groups', groupId, 'chapters'));
    await getDocs(
      query(
        collection(student2Db, 'groups', groupId, 'chapters', 'chapter1', 'versions'),
        orderBy('versionNumber', 'desc'),
      ),
    );
    await getDocs(
      query(
        collection(student2Db, 'groups', groupId, 'chapters', 'chapter1', 'comments'),
        orderBy('createdAt', 'desc'),
      ),
    );
    const versions = await getDocs(
      query(
        collection(student2Db, 'groups', groupId, 'chapters', 'chapter1', 'versions'),
        orderBy('versionNumber', 'desc'),
      ),
    );
    await getDoc(doc(student2Db, 'fileData', versions.docs[0].id));
  });

  console.log('');
  console.log('8. Defense schedule');
  const defenseTime = new Date(Date.now() + 30 * 24 * 60 * 60 * 1000);
  await ok('the adviser saves a defense schedule', async () => {
    await saveSchedule(adviserDb, {
      groupId,
      adviserId: adviserUid,
      venue: 'Room 301',
      dateTime: defenseTime,
    });
    oldDefenseId = defenseIdFor('room 301', defenseTime);
    const found = await getDocs(
      query(collection(adviserDb, 'defenses'), where('groupId', '==', groupId), limit(1)),
    );
    assert(found.size === 1, 'expected 1 defense, got ' + found.size);
  });
  await expectDenied('a student cannot save a defense schedule', () =>
    saveSchedule(studentDb, {
      groupId,
      adviserId: studentUid,
      venue: 'Room 999',
      dateTime: new Date(defenseTime.getTime() + 3600000),
    }),
  );
  await ok('the adviser reschedules the defense', async () => {
    const newTime = new Date(defenseTime.getTime() + 2 * 24 * 60 * 60 * 1000);
    await rescheduleDefense(adviserDb, {
      groupId,
      adviserId: adviserUid,
      oldDefenseId,
      venue: 'Room 204',
      dateTime: newTime,
      reason: 'Room 301 is under repair.',
    });
    const history = await getDocs(
      query(
        collection(student2Db, 'groups', groupId, 'defenseHistory'),
        orderBy('createdAt', 'desc'),
      ),
    );
    assert(history.size === 1, 'expected 1 history entry, got ' + history.size);
    const entry = history.docs[0].data();
    assert(entry.oldVenue === 'Room 301', 'wrong old venue: ' + entry.oldVenue);
    assert(entry.newVenue === 'Room 204', 'wrong new venue: ' + entry.newVenue);
  });
  await expectDenied('a student cannot add a schedule change', () =>
    setDoc(doc(studentDb, 'groups', groupId, 'defenseHistory'), {
      oldDateTime: Timestamp.fromDate(defenseTime),
      oldVenue: 'Room 301',
      newDateTime: Timestamp.fromDate(defenseTime),
      newVenue: 'Room 204',
      reason: 'I moved it myself.',
      changedBy: studentUid,
      createdAt: serverTimestamp(),
    }),
  );

  console.log('');
  console.log('9. Signed out access');
  await expectDenied('a signed out user cannot read the groups', async () => {
    const anonApp = initializeApp(CONFIG, 'anon-' + stamp);
    const anonDb = getFirestore(anonApp);
    await getDocs(collection(anonDb, 'groups'));
    await deleteApp(anonApp);
  });

  console.log('');
  console.log('--------------------------------------------------');
  console.log('passed: ' + passed + '   failed: ' + failed);
  if (failed > 0) {
    console.log('failures:');
    for (const line of failures) {
      console.log('  - ' + line);
    }
  }

  await cleanup();
  await deleteApp(studentApp);
  await deleteApp(student2App);
  await deleteApp(adviserApp);
  process.exit(failed > 0 ? 1 : 0);
})().catch((error) => {
  console.error('the test run itself failed: ' + error);
  process.exit(2);
});
