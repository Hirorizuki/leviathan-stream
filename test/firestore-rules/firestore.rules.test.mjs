import { describe, it, before, after, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  initializeTestEnvironment,
  assertFails,
  assertSucceeds,
} from '@firebase/rules-unit-testing';
import {
  doc,
  getDoc,
  setDoc,
  updateDoc,
  deleteDoc,
  serverTimestamp,
  Timestamp,
} from 'firebase/firestore';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const RULES_PATH = path.resolve(__dirname, '../../firestore.rules');
const PROJECT_ID = 'leviathan-stream-rules-test';

let testEnv;

const ACTORS = {
  user: 'user_regular',
  adminLimited: 'admin_limited',
  adminNoPerm: 'admin_noperm',
  superAdminA: 'super_admin_a',
  superAdminB: 'super_admin_b',
  adminBanned: 'admin_banned',
  adminSuspended: 'admin_suspended',
};

function dbFor(uid) {
  if (!uid) return testEnv.unauthenticatedContext().firestore();
  return testEnv.authenticatedContext(uid).firestore();
}

async function seedBaselineData() {
  await testEnv.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore();

    // Users
    await setDoc(doc(db, 'users', ACTORS.user), {
      uid: ACTORS.user,
      username: 'regular_user',
      displayName: 'Regular User',
      isBanned: false,
      isSuspended: false,
    });
    await setDoc(doc(db, 'users', ACTORS.adminLimited), {
      uid: ACTORS.adminLimited,
      username: 'admin_limited',
      displayName: 'Admin Limited',
      isBanned: false,
      isSuspended: false,
    });
    await setDoc(doc(db, 'users', ACTORS.adminNoPerm), {
      uid: ACTORS.adminNoPerm,
      username: 'admin_noperm',
      displayName: 'Admin No Perm',
      isBanned: false,
      isSuspended: false,
    });
    await setDoc(doc(db, 'users', ACTORS.superAdminA), {
      uid: ACTORS.superAdminA,
      username: 'super_a',
      displayName: 'Super Admin A',
      isBanned: false,
      isSuspended: false,
    });
    await setDoc(doc(db, 'users', ACTORS.superAdminB), {
      uid: ACTORS.superAdminB,
      username: 'super_b',
      displayName: 'Super Admin B',
      isBanned: false,
      isSuspended: false,
    });
    await setDoc(doc(db, 'users', ACTORS.adminBanned), {
      uid: ACTORS.adminBanned,
      username: 'admin_banned',
      displayName: 'Admin Banned',
      isBanned: true,
      isSuspended: false,
    });
    await setDoc(doc(db, 'users', ACTORS.adminSuspended), {
      uid: ACTORS.adminSuspended,
      username: 'admin_suspended',
      displayName: 'Admin Suspended',
      isBanned: false,
      isSuspended: true,
    });

    // Roles
    await setDoc(doc(db, 'user_roles', ACTORS.adminLimited), {
      role: 'admin',
      permissions: ['pin_message', 'delete_message'],
    });
    await setDoc(doc(db, 'user_roles', ACTORS.adminNoPerm), {
      role: 'admin',
      permissions: [],
    });
    await setDoc(doc(db, 'user_roles', ACTORS.superAdminA), {
      role: 'super_admin',
      permissions: [],
    });
    await setDoc(doc(db, 'user_roles', ACTORS.superAdminB), {
      role: 'super_admin',
      permissions: [],
    });
    await setDoc(doc(db, 'user_roles', ACTORS.adminBanned), {
      role: 'admin',
      permissions: ['pin_message', 'delete_message', 'manage_categories'],
    });
    await setDoc(doc(db, 'user_roles', ACTORS.adminSuspended), {
      role: 'super_admin',
      permissions: [],
    });

    // Community channel & message
    await setDoc(doc(db, 'community_channels', 'ch_general'), {
      name: 'General',
      pinnedMessageIds: [],
      lastMessageText: 'initial message',
      lastSenderName: 'Regular User',
      lastMessageAt: Timestamp.fromMillis(1700000000000),
    });

    await setDoc(
      doc(db, 'community_channels', 'ch_general', 'messages', 'msg_user'),
      {
        senderId: ACTORS.user,
        senderName: 'Regular User',
        text: 'hello world',
        isDeleted: false,
        isEdited: false,
        createdAt: Timestamp.fromMillis(1700000000000),
      }
    );

    // Community thread & message
    await setDoc(doc(db, 'community_threads', 'th_1'), {
      channelId: 'ch_general',
      authorId: ACTORS.user,
      replyCount: 1,
      participantIds: [ACTORS.user],
      lastActivityAt: Timestamp.fromMillis(1700000000000),
    });

    await setDoc(
      doc(db, 'community_threads', 'th_1', 'messages', 'tmsg_1'),
      {
        senderId: ACTORS.user,
        senderName: 'Regular User',
        text: 'thread reply',
        isDeleted: false,
        isEdited: false,
        createdAt: Timestamp.fromMillis(1700000000000),
      }
    );

    // App config
    await setDoc(doc(db, 'app_config', 'latest_release_public'), {
      version: '1.0.0',
    });
  });
}

describe('Leviathan Stream firestore.rules — Phase 2 Matrix', () => {
  before(async () => {
    testEnv = await initializeTestEnvironment({
      projectId: PROJECT_ID,
      firestore: {
        rules: fs.readFileSync(RULES_PATH, 'utf8'),
      },
    });
  });

  beforeEach(async () => {
    await testEnv.clearFirestore();
    await seedBaselineData();
  });

  after(async () => {
    await testEnv.cleanup();
  });

  it('1. Unauthenticated & regular user baseline access', async () => {
    const unauthDb = dbFor(null);
    const userDb = dbFor(ACTORS.user);

    await assertSucceeds(
      getDoc(doc(unauthDb, 'app_config', 'latest_release_public'))
    );
    await assertSucceeds(
      getDoc(doc(userDb, 'app_config', 'latest_release_public'))
    );
    await assertFails(getDoc(doc(userDb, 'admin_audit_logs', 'log_1')));
    await assertFails(
      setDoc(doc(userDb, 'user_roles', ACTORS.user), {
        role: 'admin',
        permissions: [],
      })
    );
  });

  it('2. Banned/suspended admin & super_admin rejected on RBAC actions', async () => {
    for (const uid of [ACTORS.adminBanned, ACTORS.adminSuspended]) {
      const db = dbFor(uid);

      await assertFails(
        updateDoc(doc(db, 'community_channels', 'ch_general'), {
          pinnedMessageIds: ['msg_user'],
        })
      );
      await assertFails(
        updateDoc(
          doc(db, 'community_channels', 'ch_general', 'messages', 'msg_user'),
          {
            isDeleted: true,
            deletedBy: uid,
            deletedAt: serverTimestamp(),
          }
        )
      );
      await assertFails(
        setDoc(doc(db, 'admin_audit_logs', `log_${uid}`), {
          action: 'delete_message',
          actorId: uid,
          actorUsername: uid,
          targetId: 'msg_user',
          channelId: 'ch_general',
          reason: 'test',
          createdAt: serverTimestamp(),
        })
      );
      await assertFails(
        updateDoc(doc(db, 'users', ACTORS.user), {
          isSuspended: true,
          updatedAt: serverTimestamp(),
        })
      );
    }
  });

  it('3. /users/{uid} blocks self-moderation, super_admin target, and empty flag updates', async () => {
    const superDb = dbFor(ACTORS.superAdminA);

    // Self-moderation
    await assertFails(
      updateDoc(doc(superDb, 'users', ACTORS.superAdminA), {
        isBanned: true,
        updatedAt: serverTimestamp(),
      })
    );

    // Moderating another super_admin
    await assertFails(
      updateDoc(doc(superDb, 'users', ACTORS.superAdminB), {
        isSuspended: true,
        updatedAt: serverTimestamp(),
      })
    );

    // Updating updatedAt only without moderation flag change
    await assertFails(
      updateDoc(doc(superDb, 'users', ACTORS.user), {
        updatedAt: serverTimestamp(),
      })
    );
  });

  it('4. /user_roles/{uid} blocks super_admin promotion/modification/self-edit', async () => {
    const superDb = dbFor(ACTORS.superAdminA);
    const adminDb = dbFor(ACTORS.adminLimited);

    // Cannot promote regular user to super_admin
    await assertFails(
      setDoc(doc(superDb, 'user_roles', ACTORS.user), {
        role: 'super_admin',
        permissions: [],
      })
    );

    // Cannot modify or delete another super_admin
    await assertFails(
      updateDoc(doc(superDb, 'user_roles', ACTORS.superAdminB), {
        role: 'admin',
        permissions: [],
      })
    );
    await assertFails(
      deleteDoc(doc(superDb, 'user_roles', ACTORS.superAdminB))
    );

    // Cannot modify own role
    await assertFails(
      updateDoc(doc(superDb, 'user_roles', ACTORS.superAdminA), {
        permissions: ['pin_message'],
      })
    );

    // Regular admin cannot manage roles
    await assertFails(
      setDoc(doc(adminDb, 'user_roles', ACTORS.user), {
        role: 'admin',
        permissions: [],
      })
    );

    // Allowed: super_admin assigning non-super_admin role to another user
    await assertSucceeds(
      setDoc(doc(superDb, 'user_roles', ACTORS.user), {
        role: 'admin',
        permissions: ['pin_message'],
      })
    );
  });

  it('5. pin_message permission is isolated to pinnedMessageIds', async () => {
    const adminDb = dbFor(ACTORS.adminLimited);

    await assertSucceeds(
      updateDoc(doc(adminDb, 'community_channels', 'ch_general'), {
        pinnedMessageIds: ['msg_user'],
      })
    );

    await assertFails(
      updateDoc(doc(adminDb, 'community_channels', 'ch_general'), {
        pinnedMessageIds: ['msg_user'],
        name: 'Hijacked Channel',
      })
    );
  });

  it('6. community_channels lastMessage* metadata allows sync and rejects oversized/banned writes', async () => {
    const userDb = dbFor(ACTORS.user);
    const bannedDb = dbFor(ACTORS.adminBanned);

    await assertSucceeds(
      updateDoc(doc(userDb, 'community_channels', 'ch_general'), {
        lastMessageText: 'synced message',
        lastSenderName: 'Regular User',
        lastMessageAt: Timestamp.fromMillis(1700000001000),
      })
    );

    await assertFails(
      updateDoc(doc(userDb, 'community_channels', 'ch_general'), {
        lastMessageText: 'x'.repeat(4001),
        lastSenderName: 'Regular User',
        lastMessageAt: Timestamp.fromMillis(1700000001000),
      })
    );

    await assertFails(
      updateDoc(doc(bannedDb, 'community_channels', 'ch_general'), {
        lastMessageText: 'should fail',
        lastSenderName: 'Banned Admin',
        lastMessageAt: Timestamp.fromMillis(1700000001000),
      })
    );
  });

  it('7. message owner edit & soft-delete require valid fields and serverTimestamp', async () => {
    const userDb = dbFor(ACTORS.user);
    const msgRef = doc(
      userDb,
      'community_channels',
      'ch_general',
      'messages',
      'msg_user'
    );

    await assertSucceeds(
      updateDoc(msgRef, {
        text: 'hello edited',
        isEdited: true,
        updatedAt: serverTimestamp(),
      })
    );

    await assertFails(
      updateDoc(msgRef, {
        text: 'fake ts',
        isEdited: true,
        updatedAt: Timestamp.fromMillis(1700000009999),
      })
    );

    await assertSucceeds(
      updateDoc(msgRef, {
        isDeleted: true,
        deletedBy: ACTORS.user,
        deletedAt: serverTimestamp(),
      })
    );
  });

  it('8. delete_message moderator permission & actor enforcement', async () => {
    const adminDb = dbFor(ACTORS.adminLimited);
    const noPermDb = dbFor(ACTORS.adminNoPerm);

    const targetPath = [
      'community_channels',
      'ch_general',
      'messages',
      'msg_user',
    ];

    await assertFails(
      updateDoc(doc(noPermDb, ...targetPath), {
        isDeleted: true,
        deletedBy: ACTORS.adminNoPerm,
        deletedAt: serverTimestamp(),
      })
    );

    // Spoofed deletedBy rejected
    await assertFails(
      updateDoc(doc(adminDb, ...targetPath), {
        isDeleted: true,
        deletedBy: ACTORS.user,
        deletedAt: serverTimestamp(),
      })
    );

    await assertSucceeds(
      updateDoc(doc(adminDb, ...targetPath), {
        isDeleted: true,
        deletedBy: ACTORS.adminLimited,
        deletedAt: serverTimestamp(),
      })
    );
  });

  it('9. message history/{revId} is append-only with strict schema', async () => {
    const userDb = dbFor(ACTORS.user);
    const histRef = doc(
      userDb,
      'community_channels',
      'ch_general',
      'messages',
      'msg_user',
      'history',
      'rev_1'
    );

    await assertSucceeds(
      setDoc(histRef, {
        action: 'edit',
        actorId: ACTORS.user,
        previousText: 'hello world',
        createdAt: serverTimestamp(),
      })
    );

    await assertFails(
      setDoc(
        doc(
          userDb,
          'community_channels',
          'ch_general',
          'messages',
          'msg_user',
          'history',
          'rev_bad'
        ),
        {
          action: 'edit',
          actorId: ACTORS.user,
          previousText: 'hello world',
          extraField: 'not allowed',
          createdAt: serverTimestamp(),
        }
      )
    );

    await assertFails(updateDoc(histRef, { previousText: 'tampered' }));
    await assertFails(deleteDoc(histRef));
  });

  it('10. community_threads & thread message moderation rules', async () => {
    const userDb = dbFor(ACTORS.user);
    const adminDb = dbFor(ACTORS.adminLimited);
    const bannedDb = dbFor(ACTORS.adminBanned);

    await assertSucceeds(
      updateDoc(doc(userDb, 'community_threads', 'th_1'), {
        replyCount: 2,
        participantIds: [ACTORS.user, ACTORS.adminLimited],
        lastActivityAt: serverTimestamp(),
      })
    );

    await assertFails(
      updateDoc(doc(bannedDb, 'community_threads', 'th_1'), {
        replyCount: 3,
      })
    );

    await assertSucceeds(
      updateDoc(
        doc(adminDb, 'community_threads', 'th_1', 'messages', 'tmsg_1'),
        {
          isDeleted: true,
          deletedBy: ACTORS.adminLimited,
          deletedAt: serverTimestamp(),
        }
      )
    );
  });

  it('11. admin_audit_logs append-only allowlist & /app_config read-only', async () => {
    const adminDb = dbFor(ACTORS.adminLimited);
    const superDb = dbFor(ACTORS.superAdminA);
    const logRef = doc(adminDb, 'admin_audit_logs', 'audit_1');

    await assertSucceeds(
      setDoc(logRef, {
        action: 'delete_message',
        actorId: ACTORS.adminLimited,
        actorUsername: 'admin_limited',
        targetId: 'msg_user',
        channelId: 'ch_general',
        reason: 'spam',
        createdAt: serverTimestamp(),
      })
    );

    await assertFails(
      setDoc(doc(adminDb, 'admin_audit_logs', 'audit_bad'), {
        action: 'delete_message',
        actorId: ACTORS.adminLimited,
        actorUsername: 'admin_limited',
        targetId: 'msg_user',
        channelId: 'ch_general',
        reason: 'spam',
        unexpected: true,
        createdAt: serverTimestamp(),
      })
    );

    await assertFails(updateDoc(logRef, { reason: 'tampered' }));
    await assertFails(deleteDoc(logRef));

    await assertFails(
      setDoc(doc(superDb, 'app_config', 'latest_release_public'), {
        version: '9.9.9',
      })
    );
  });
});
