import {
  initializeTestEnvironment,
  assertSucceeds,
  assertFails,
} from "@firebase/rules-unit-testing";
import { readFileSync } from "fs";
import { describe, it, before, after, beforeEach } from "node:test";

const PROJECT_ID = "demo-godive-rules";
const BUCKET_NAME = `${PROJECT_ID}.appspot.com`;

let testEnv;

function getStorage(auth) {
  return testEnv.authenticatedContext(auth.uid).storage();
}

function getUnauthStorage() {
  return testEnv.unauthenticatedContext().storage();
}

async function setFirestoreDoc(path, data) {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    const segments = path.split("/");
    let ref = db.collection(segments[0]).doc(segments[1]);
    for (let i = 2; i < segments.length; i += 2) {
      ref = ref.collection(segments[i]).doc(segments[i + 1]);
    }
    await ref.set(data);
  });
}

async function deleteFirestoreDoc(path) {
  await testEnv.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    const segments = path.split("/");
    let ref = db.collection(segments[0]).doc(segments[1]);
    for (let i = 2; i < segments.length; i += 2) {
      ref = ref.collection(segments[i]).doc(segments[i + 1]);
    }
    await ref.delete();
  });
}

function friendshipDocId(uidA, uidB) {
  return uidA < uidB ? `${uidA}_${uidB}` : `${uidB}_${uidA}`;
}

describe("Storage security rules", () => {
  before(async () => {
    testEnv = await initializeTestEnvironment({
      projectId: PROJECT_ID,
      firestore: {
        rules: readFileSync("../firestore.rules", "utf8"),
        host: "127.0.0.1",
        port: 8080,
      },
      storage: {
        rules: readFileSync("../storage.rules", "utf8"),
        host: "127.0.0.1",
        port: 9199,
      },
    });
  });

  after(async () => {
    await testEnv.cleanup();
  });

  beforeEach(async () => {
    await testEnv.clearStorage();
    await testEnv.clearFirestore();
  });

  describe("catalog assets", () => {
    it("denies writing to catalog assets", async () => {
      const storage = getStorage({ uid: "some-user" });
      const ref = storage.ref("catalog/v1/test.json");
      const bytes = new Uint8Array([1, 2, 3]);
      await assertFails(ref.put(bytes));
    });
  });

  describe("profile photos", () => {
    const ownerUid = "owner-uid";
    const otherUid = "other-uid";

    it("allows owner to write profile photo", async () => {
      const storage = getStorage({ uid: ownerUid });
      const ref = storage.ref(`users/${ownerUid}/profile.jpg`);
      const bytes = new Uint8Array(1000);
      await assertSucceeds(ref.put(bytes, { contentType: "image/jpeg" }));
    });

    it("denies other users from writing profile photo", async () => {
      const storage = getStorage({ uid: otherUid });
      const ref = storage.ref(`users/${ownerUid}/profile.jpg`);
      const bytes = new Uint8Array(1000);
      await assertFails(ref.put(bytes, { contentType: "image/jpeg" }));
    });

    it("allows owner to delete profile photo", async () => {
      const storage = getStorage({ uid: ownerUid });
      const ref = storage.ref(`users/${ownerUid}/profile.jpg`);
      const bytes = new Uint8Array(1000);
      await ref.put(bytes, { contentType: "image/jpeg" });
      await assertSucceeds(ref.delete());
    });
  });

  describe("shared media - owner access", () => {
    const ownerUid = "owner-uid";
    const activityId = "activity-123";
    const mediaId = "media-456";

    it("allows owner to write thumb to shared media", async () => {
      const storage = getStorage({ uid: ownerUid });
      const ref = storage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      const bytes = new Uint8Array(500 * 1024);
      await assertSucceeds(ref.put(bytes, { contentType: "image/jpeg" }));
    });

    it("allows owner to write photo to shared media", async () => {
      const storage = getStorage({ uid: ownerUid });
      const ref = storage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/photo.jpg`
      );
      const bytes = new Uint8Array(1000);
      await assertSucceeds(ref.put(bytes, { contentType: "image/jpeg" }));
    });

    it("allows owner to write video to shared media", async () => {
      const storage = getStorage({ uid: ownerUid });
      const ref = storage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/video.mp4`
      );
      const bytes = new Uint8Array(1000);
      await assertSucceeds(ref.put(bytes, { contentType: "video/mp4" }));
    });

    it("allows owner to read their shared media", async () => {
      const storage = getStorage({ uid: ownerUid });
      const ref = storage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      const bytes = new Uint8Array(1000);
      await ref.put(bytes, { contentType: "image/jpeg" });
      await assertSucceeds(ref.getDownloadURL());
    });

    it("allows owner to delete shared media", async () => {
      const storage = getStorage({ uid: ownerUid });
      const ref = storage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      const bytes = new Uint8Array(1000);
      await ref.put(bytes, { contentType: "image/jpeg" });
      await assertSucceeds(ref.delete());
    });
  });

  describe("shared media - non-owner access restrictions", () => {
    const ownerUid = "owner-uid";
    const friendUid = "friend-uid";
    const strangerUid = "stranger-uid";
    const activityId = "activity-123";
    const mediaId = "media-456";

    it("denies other users from writing shared media", async () => {
      const storage = getStorage({ uid: friendUid });
      const ref = storage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      const bytes = new Uint8Array(1000);
      await assertFails(ref.put(bytes, { contentType: "image/jpeg" }));
    });

    it("allows accepted buddy to read shared media", async () => {
      const docId = friendshipDocId(ownerUid, friendUid);
      await setFirestoreDoc(`friendships/${docId}`, {
        members: [friendUid, ownerUid].sort(),
        status: "active",
        inviteToken: "some-token",
        createdAt: new Date(),
      });

      const ownerStorage = getStorage({ uid: ownerUid });
      const ownerRef = ownerStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      const bytes = new Uint8Array(1000);
      await ownerRef.put(bytes, { contentType: "image/jpeg" });

      const friendStorage = getStorage({ uid: friendUid });
      const friendRef = friendStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      await assertSucceeds(friendRef.getDownloadURL());
    });

    it("denies non-friend from reading shared media", async () => {
      const ownerStorage = getStorage({ uid: ownerUid });
      const ownerRef = ownerStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      const bytes = new Uint8Array(1000);
      await ownerRef.put(bytes, { contentType: "image/jpeg" });

      const strangerStorage = getStorage({ uid: strangerUid });
      const strangerRef = strangerStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      await assertFails(strangerRef.getDownloadURL());
    });

    it("denies user with pending invite (no active friendship) from reading shared media", async () => {
      const ownerStorage = getStorage({ uid: ownerUid });
      const ownerRef = ownerStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      const bytes = new Uint8Array(1000);
      await ownerRef.put(bytes, { contentType: "image/jpeg" });

      const friendStorage = getStorage({ uid: friendUid });
      const friendRef = friendStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      await assertFails(friendRef.getDownloadURL());
    });

    it("denies user with removed friendship from reading shared media", async () => {
      const docId = friendshipDocId(ownerUid, friendUid);
      await setFirestoreDoc(`friendships/${docId}`, {
        members: [friendUid, ownerUid].sort(),
        status: "removed",
        inviteToken: "some-token",
        createdAt: new Date(),
      });

      const ownerStorage = getStorage({ uid: ownerUid });
      const ownerRef = ownerStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      const bytes = new Uint8Array(1000);
      await ownerRef.put(bytes, { contentType: "image/jpeg" });

      const friendStorage = getStorage({ uid: friendUid });
      const friendRef = friendStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      await assertFails(friendRef.getDownloadURL());
    });

    it("denies unauthenticated read of shared media", async () => {
      const ownerStorage = getStorage({ uid: ownerUid });
      const ownerRef = ownerStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      const bytes = new Uint8Array(1000);
      await ownerRef.put(bytes, { contentType: "image/jpeg" });

      const unauthStorage = getUnauthStorage();
      const unauthRef = unauthStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      await assertFails(unauthRef.getDownloadURL());
    });

    it("denies non-owner from listing shared media even with friendship", async () => {
      const docId = friendshipDocId(ownerUid, friendUid);
      await setFirestoreDoc(`friendships/${docId}`, {
        members: [friendUid, ownerUid].sort(),
        status: "active",
        inviteToken: "some-token",
        createdAt: new Date(),
      });

      const ownerStorage = getStorage({ uid: ownerUid });
      const ownerRef = ownerStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      const bytes = new Uint8Array(1000);
      await ownerRef.put(bytes, { contentType: "image/jpeg" });

      const friendStorage = getStorage({ uid: friendUid });
      const listRef = friendStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}`
      );
      await assertFails(listRef.listAll());
    });

    it("denies other users from deleting shared media", async () => {
      const ownerStorage = getStorage({ uid: ownerUid });
      const ownerRef = ownerStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      const bytes = new Uint8Array(1000);
      await ownerRef.put(bytes, { contentType: "image/jpeg" });

      const friendStorage = getStorage({ uid: friendUid });
      const friendRef = friendStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}/thumb.jpg`
      );
      await assertFails(friendRef.delete());
    });
  });

  describe("legacy shared media", () => {
    const ownerUid = "owner-uid";
    const friendUid = "friend-uid";
    const strangerUid = "stranger-uid";
    const activityId = "activity-123";
    const mediaId = "media-456";

    it("allows owner to write legacy preview", async () => {
      const storage = getStorage({ uid: ownerUid });
      const ref = storage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}.jpg`
      );
      const bytes = new Uint8Array(1000);
      await assertSucceeds(ref.put(bytes, { contentType: "image/jpeg" }));
    });

    it("allows owner to read legacy preview", async () => {
      const storage = getStorage({ uid: ownerUid });
      const ref = storage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}.jpg`
      );
      const bytes = new Uint8Array(1000);
      await ref.put(bytes, { contentType: "image/jpeg" });
      await assertSucceeds(ref.getDownloadURL());
    });

    it("allows accepted buddy to read legacy preview", async () => {
      const docId = friendshipDocId(ownerUid, friendUid);
      await setFirestoreDoc(`friendships/${docId}`, {
        members: [friendUid, ownerUid].sort(),
        status: "active",
        inviteToken: "some-token",
        createdAt: new Date(),
      });

      const ownerStorage = getStorage({ uid: ownerUid });
      const ownerRef = ownerStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}.jpg`
      );
      const bytes = new Uint8Array(1000);
      await ownerRef.put(bytes, { contentType: "image/jpeg" });

      const friendStorage = getStorage({ uid: friendUid });
      const friendRef = friendStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}.jpg`
      );
      await assertSucceeds(friendRef.getDownloadURL());
    });

    it("denies non-friend from reading legacy preview", async () => {
      const ownerStorage = getStorage({ uid: ownerUid });
      const ownerRef = ownerStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}.jpg`
      );
      const bytes = new Uint8Array(1000);
      await ownerRef.put(bytes, { contentType: "image/jpeg" });

      const strangerStorage = getStorage({ uid: strangerUid });
      const strangerRef = strangerStorage.ref(
        `users/${ownerUid}/sharedMedia/${activityId}/${mediaId}.jpg`
      );
      await assertFails(strangerRef.getDownloadURL());
    });
  });

  describe("catch-all user paths", () => {
    const ownerUid = "owner-uid";
    const otherUid = "other-uid";

    it("allows owner to read their own paths", async () => {
      const storage = getStorage({ uid: ownerUid });
      const writeRef = storage.ref(`users/${ownerUid}/profile.jpg`);
      const bytes = new Uint8Array(1000);
      await writeRef.put(bytes, { contentType: "image/jpeg" });

      const readRef = storage.ref(`users/${ownerUid}/profile.jpg`);
      await assertSucceeds(readRef.getDownloadURL());
    });

    it("denies writing to arbitrary user paths", async () => {
      const storage = getStorage({ uid: ownerUid });
      const ref = storage.ref(`users/${ownerUid}/random/path/file.txt`);
      const bytes = new Uint8Array(1000);
      await assertFails(ref.put(bytes, { contentType: "text/plain" }));
    });

    it("allows owner to delete from catch-all paths", async () => {
      const storage = getStorage({ uid: ownerUid });
      const ref = storage.ref(`users/${ownerUid}/profile.jpg`);
      const bytes = new Uint8Array(1000);
      await ref.put(bytes, { contentType: "image/jpeg" });
      await assertSucceeds(ref.delete());
    });
  });

  describe("catalog submissions", () => {
    const submissionId = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
    const path = `catalogSubmissions/${submissionId}/catalog-photo.jpg`;

    it("allows a signed-in user to create a review photo", async () => {
      const storage = getStorage({ uid: "diver" });
      const ref = storage.ref(path);
      await assertSucceeds(ref.put(new Uint8Array([0xff, 0xd8, 0xff]), { contentType: "image/jpeg" }));
    });

    it("denies reading the review photo", async () => {
      const storage = getStorage({ uid: "diver" });
      const ref = storage.ref(path);
      await ref.put(new Uint8Array([0xff, 0xd8, 0xff]), { contentType: "image/jpeg" });
      await assertFails(ref.getDownloadURL());
    });

    it("denies deleting the review photo", async () => {
      const storage = getStorage({ uid: "diver" });
      const ref = storage.ref(path);
      await ref.put(new Uint8Array([0xff, 0xd8, 0xff]), { contentType: "image/jpeg" });
      await assertFails(ref.delete());
    });

    it("denies an unauthenticated upload", async () => {
      const storage = getUnauthStorage();
      const ref = storage.ref(path);
      await assertFails(ref.put(new Uint8Array([0xff, 0xd8, 0xff]), { contentType: "image/jpeg" }));
    });

    it("denies a disallowed content type", async () => {
      const storage = getStorage({ uid: "diver" });
      const ref = storage.ref(path);
      await assertFails(ref.put(new Uint8Array([1, 2, 3]), { contentType: "text/plain" }));
    });
  });
});
