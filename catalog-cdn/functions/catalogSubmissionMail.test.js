const assert = require("assert");
const {
  acceptedMediaPath,
  catalogSubmissionEmailFromDoc,
  catalogSubmissionIssueFromDoc,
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

const siteId = "bbbbbbbb-cccc-4ddd-8eee-ffffffffffff";
const site = catalogSubmissionIssueFromDoc(siteId, {
  kind: "diveSite",
  subject: "GoDive catalog submission: 1000 Steps",
  body: [
    "GoDive catalog submission",
    "Kind: Dive site",
    "",
    "Name: 1000 Steps",
    "Latitude: 12.21044",
    "Longitude: -68.32209",
    "Country: Caribbean Netherlands",
    "Region: Bonaire",
    "Water type: Salt water",
    "",
    "App reference: d054cf83-fc5c-49c0-b9e8-0fc8e7cef34e",
    "",
    "Sent from the GoDive app for catalog review. No account is included.",
  ].join("\n"),
  uid: "should-not-appear",
}, { submitted: "2026-12-16T16:22:40.671Z" });
assert.strictEqual(site.title, "Add dive site: 1000 Steps (Bonaire)");
assert.deepStrictEqual(site.labels, ["type: feature", "area: dive sites"]);
assert.ok(site.body.includes("**Name:** 1000 Steps"));
assert.ok(site.body.includes("**Latitude:** 12.21044"));
assert.ok(site.body.includes("**App reference:** d054cf83-fc5c-49c0-b9e8-0fc8e7cef34e"));
assert.ok(site.body.includes(`**Firestore id:** \`${siteId}\``));
assert.ok(site.body.includes("**Submitted:** 2026-12-16T16:22:40.671Z"));
assert.ok(!site.body.includes("should-not-appear"));
assert.ok(!site.body.includes("Sent from the GoDive app"));
assert.ok(!site.body.includes("andre@godiveios.com"));

const species = catalogSubmissionIssueFromDoc(submissionId, {
  kind: "marineLife",
  subject: "Line\nBreak",
  body: "Kind: Marine life\nCommon name: Blue Tang\nDescription:\nA reef fish\nwith two lines\nApp reference: abc",
  filename: "catalog-photo.jpg",
  contentType: "image/jpeg",
  storagePath: `catalogSubmissions/${submissionId}/catalog-photo.jpg`,
  uid: "should-not-appear",
}, { signedUrl: "https://example.com/signed" });
assert.strictEqual(species.title, "Add species: Blue Tang");
assert.deepStrictEqual(species.labels, ["type: feature", "area: marine life"]);
assert.ok(species.body.includes("A reef fish\nwith two lines"));
assert.ok(species.body.includes("Media link (7 days): https://example.com/signed"));
assert.ok(!species.body.includes("should-not-appear"));

const mismatchedIssue = catalogSubmissionIssueFromDoc(submissionId, {
  kind: "marineLife",
  subject: "GoDive catalog submission: Blue Tang",
  body: "Common name: Blue Tang",
  filename: "catalog-photo.jpg",
  contentType: "image/jpeg",
  storagePath: "users/someone/profile.jpg",
}, { signedUrl: "https://example.com/signed" });
assert.ok(!mismatchedIssue.body.includes("profile.jpg"));
assert.ok(!mismatchedIssue.body.includes("https://example.com/signed"));
