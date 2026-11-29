// Checks the LIVE listeners the Flutter app uses on the defense schedule
// and the schedule changes:
//   defenses            where groupId == X          limit(1)
//   groups/X/defenseHistory orderBy createdAt desc  limit(50) and limit(1)
//
// The other rules tests only ever fetched these with get(), so a live
// listener was never checked. The app always listens live.

import { before, after, describe, it } from 'node:test';
import { readFileSync } from 'node:fs';
import { initializeTestEnvironment } from '@firebase/rules-unit-testing';
import {
  doc,
  collection,
  setDoc,
  serverTimestamp,
  Timestamp,
  query,
  orderBy,
  limit,
  onSnapshot,
  where,
} from 'firebase/firestore';

const projectId = 'demo-thesistrack';
let testEnv;

before(async () => {
  testEnv = await initializeTestEnvironment({
    projectId,
    firestore: { rules: readFileSync('../firestore.rules', 'utf8') },
  });
});

after(async () => {
  await testEnv.cleanup();
});

function dbFor(uid) {
  return testEnv.authenticatedContext(uid).firestore();
}

async function seed() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();
    await db.collection('users').doc('adviser1').set({
      name: 'Adviser One',
      email: 'adviser1@example.com',
      role: 'adviser',
    });
    await db.collection('users').doc('student1').set({
      name: 'Student One',
      email: 'student1@example.com',
      role: 'student',
    });
    await db.collection('groups').doc('group1').set({
      name: 'Group One',
      code: 'CODE001',
      adviserId: 'adviser1',
      memberIds: ['student1'],
    });
    await db.collection('groups').doc('group1').collection('defenseHistory').doc('h1').set({
      oldDateTime: Timestamp.fromDate(new Date('2026-12-01T09:00:00Z')),
      oldVenue: 'Room 301',
      newDateTime: Timestamp.fromDate(new Date('2026-12-02T10:00:00Z')),
      newVenue: 'Room 204',
      reason: 'Room 301 is under repair.',
      changedBy: 'adviser1',
      createdAt: serverTimestamp(),
    });
  });
}

// Listens to a query live and resolves with the snapshot size, or with the
// error the app would show. This is the same thing the Flutter
// StreamBuilder does.
function listen(db, q, ms = 5000) {
  return new Promise((resolve) => {
    let done = false;
    let unsubscribe = () => {};
    const timer = setTimeout(() => {
      if (done) return;
      done = true;
      unsubscribe();
      resolve({ error: new Error('TIMEOUT: no snapshot received') });
    }, ms);
    unsubscribe = onSnapshot(
      q,
      (snap) => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        unsubscribe();
        resolve({ size: snap.size });
      },
      (err) => {
        if (done) return;
        done = true;
        clearTimeout(timer);
        resolve({ error: err });
      },
    );
  });
}

function historyQuery(db, groupId, limitValue) {
  return query(
    collection(db, 'groups', groupId, 'defenseHistory'),
    orderBy('createdAt', 'desc'),
    limit(limitValue),
  );
}

function scheduleQuery(db, groupId) {
  return query(
    collection(db, 'defenses'),
    where('groupId', '==', groupId),
    limit(1),
  );
}

async function expectLiveSnapshot(db, q, expectedSize, label) {
  const result = await listen(db, q);
  if (result.error) {
    console.log('  ERROR ->', result.error.code || '', result.error.message);
    throw result.error;
  }
  if (result.size !== expectedSize) {
    throw new Error(
      `${label}: expected ${expectedSize} document(s), got ${result.size}`,
    );
  }
}

describe('LIVE listeners on the defense schedule and its changes', () => {
  before(async () => {
    await seed();
  });

  it('the adviser can listen live to the schedule changes', async () => {
    await expectLiveSnapshot(
      dbFor('adviser1'),
      historyQuery(dbFor('adviser1'), 'group1', 50),
      1,
      'adviser history',
    );
  });

  it('a member can listen live to the schedule changes', async () => {
    await expectLiveSnapshot(
      dbFor('student1'),
      historyQuery(dbFor('student1'), 'group1', 50),
      1,
      'student history',
    );
  });

  it('the adviser can listen live to the newest change only', async () => {
    await expectLiveSnapshot(
      dbFor('adviser1'),
      historyQuery(dbFor('adviser1'), 'group1', 1),
      1,
      'latest change',
    );
  });

  it('a member can listen live to the defense schedule', async () => {
    await expectLiveSnapshot(
      dbFor('student1'),
      scheduleQuery(dbFor('student1'), 'group1'),
      0,
      'schedule',
    );
  });
});
