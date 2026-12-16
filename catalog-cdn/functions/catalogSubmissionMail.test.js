const assert = require("assert");
const {
  acceptedMediaPath,
  catalogSubmissionEmailFromDoc,
} = require("./catalogSubmissionMail");

const submissionId = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
const photo = {
  subject: "GoDive catalog submission: Blue Tang",
  body: "Kind: Marine life\nCommon name: Blue Tang",
  filename: "catalog-photo.jpg",
  contentType: "image/jpeg",
  storagePath: `catalogSubmissions/${submissionId}/catalog-photo.jpg`,
  uid: "should-not-appear",
};

const withMedia = catalogSubmissionEmailFromDoc(
  submissionId,
  photo,
  "https://example.com/signed"
);
assert.strictEqual(withMedia.to, "andre@godiveios.com");
assert.strictEqual(withMedia.subject, "GoDive catalog submission: Blue Tang");
assert.ok(withMedia.text.includes("Common name: Blue Tang"));
assert.ok(withMedia.text.includes(`Media path: catalogSubmissions/${submissionId}/catalog-photo.jpg`));
assert.ok(withMedia.text.includes("Media link (7 days): https://example.com/signed"));
assert.ok(!withMedia.text.includes("should-not-appear"));

const mismatched = catalogSubmissionEmailFromDoc(
  submissionId,
  { ...photo, storagePath: "users/someone/profile.jpg" },
  "https://example.com/signed"
);
assert.ok(mismatched.text.includes("Media: not included"));
assert.ok(!mismatched.text.includes("profile.jpg"));
assert.strictEqual(acceptedMediaPath(submissionId, { ...photo, storagePath: "users/someone/profile.jpg" }), null);

const textOnly = catalogSubmissionEmailFromDoc(submissionId, {
  subject: "Line\nBreak",
  body: "Kind: Dive site",
}, null);
assert.strictEqual(textOnly.subject, "Line Break");
assert.ok(textOnly.text.includes("Media: not included"));

console.log("catalogSubmissionMail tests passed");
