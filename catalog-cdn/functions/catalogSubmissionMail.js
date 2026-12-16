const { onDocumentCreated } = require("firebase-functions/v2/firestore");
const { getFirestore, FieldValue } = require("firebase-admin/firestore");
const { getStorage } = require("firebase-admin/storage");
const { defineSecret } = require("firebase-functions/params");

const REVIEW_INBOX = "andre@godiveios.com";
const GITHUB_REPO = "andre495/GoDiveDev";
const LINK_TTL_MS = 7 * 24 * 60 * 60 * 1000;
const INFLIGHT_MS = 3 * 60 * 1000;
const catalogReviewGithubToken = defineSecret("CATALOG_REVIEW_GITHUB_TOKEN");

const ALLOWED_FILES = {
  "catalog-photo.jpg": "image/jpeg",
  "catalog-photo.png": "image/png",
  "catalog-photo.heic": "image/heic",
  "catalog-video.mp4": "video/mp4",
  "catalog-video.mov": "video/quicktime",
};

const ISSUE_FIELDS = [
  "Common name",
  "Scientific name",
  "Category",
  "Group",
  "Family",
  "Name",
  "Country",
  "Region",
  "Body of water",
  "Water type",
  "Entry",
  "Environment",
  "Max depth (m)",
  "Latitude",
  "Longitude",
  "App reference",
];

function acceptedMediaPath(submissionId, data) {
  if (!data || typeof data !== "object") return null;
  const filename = data.filename;
  if (typeof filename !== "string" || ALLOWED_FILES[filename] !== data.contentType) return null;
  const expected = `catalogSubmissions/${submissionId}/${filename}`;
  return data.storagePath === expected ? expected : null;
}

function oneLine(value, fallback) {
  if (typeof value !== "string") return fallback;
  const cleaned = value.replace(/[\r\n]+/g, " ").trim().slice(0, 120);
  return cleaned || fallback;
}

function fallbackName(subject, fallback) {
  if (typeof subject !== "string") return fallback;
  const stripped = subject.replace(/^GoDive catalog submission:\s*/, "");
  return oneLine(stripped, fallback);
}

/**
 * Plain-text review mail. Copies only subject, body, and a checked media path.
 * Account fields on the document are ignored.
 */
function catalogSubmissionEmailFromDoc(submissionId, data, signedUrl) {
  const subject = oneLine(data && data.subject, "GoDive catalog submission");
  const body = typeof data?.body === "string" ? data.body.slice(0, 8000) : "";
  const mediaPath = acceptedMediaPath(submissionId, data);
  let text = body;
  if (mediaPath) {
    text += `\n\nMedia path: ${mediaPath}`;
    if (typeof signedUrl === "string" && signedUrl) {
      text += `\nMedia link (7 days): ${signedUrl}`;
    }
  } else {
    text += "\n\nMedia: not included";
  }
  return { to: REVIEW_INBOX, subject, text };
}

function parseSubmissionFields(body) {
  const fields = {};
  const description = [];
  let inDescription = false;
  const lines = typeof body === "string" ? body.split(/\r?\n/) : [];
  for (const line of lines) {
    if (line.startsWith("Description:")) {
      inDescription = true;
      const rest = line.slice("Description:".length).trim();
      if (rest) description.push(rest);
      continue;
    }
    if (inDescription) {
      if (/^[A-Za-z][^:]{0,40}: /.test(line)) {
        inDescription = false;
      } else {
        description.push(line);
        continue;
      }
    }
    const sep = line.indexOf(": ");
    if (sep > 0) fields[line.slice(0, sep)] = line.slice(sep + 2).trim();
  }
  const descriptionText = description.join("\n").trim();
  if (descriptionText) fields.Description = descriptionText;
  return fields;
}

function submissionKind(data, fields) {
  if (data && data.kind === "marineLife") return "marineLife";
  if (fields.Kind === "Marine life") return "marineLife";
  return "diveSite";
}

/**
 * GitHub review task. Copies catalog fields only. Account fields on the document are ignored.
 * `options.signedUrl` is included only when the media path matches this submission.
 */
function catalogSubmissionIssueFromDoc(submissionId, data, options) {
  const extras = options || {};
  const fields = parseSubmissionFields(data && data.body);
  const kind = submissionKind(data, fields);
  const signedUrl = typeof extras.signedUrl === "string" ? extras.signedUrl : "";
  const mediaPath = acceptedMediaPath(submissionId, data);

  let title;
  let labels;
  let intro;
  if (kind === "marineLife") {
    const name = oneLine(fields["Common name"], "") || fallbackName(data && data.subject, "Species");
    title = `Add species: ${name}`;
    labels = ["type: feature", "area: marine life"];
    intro = "Add this species to the GoDive catalog. Submitted from the app for review.";
  } else {
    const name = oneLine(fields.Name, "") || fallbackName(data && data.subject, "Dive site");
    const place = oneLine(fields.Region, "") || oneLine(fields.Country, "");
    title = `Add dive site: ${name}` + (place ? ` (${place})` : "");
    labels = ["type: feature", "area: dive sites"];
    intro = "Add this site to the GoDive catalog. Submitted from the app for review.";
  }

  const lines = [intro, ""];
  for (const key of ISSUE_FIELDS) {
    if (fields[key]) lines.push(`- **${key}:** ${fields[key]}`);
  }
  if (fields.Description) {
    lines.push("", "**Description:**", "", fields.Description);
  }
  if (mediaPath && signedUrl) {
    lines.push("", `Media link (7 days): ${signedUrl}`);
  } else if (mediaPath) {
    lines.push("", `Media path: ${mediaPath}`);
  }
  lines.push(`- **Firestore id:** \`${submissionId}\``);
  if (typeof extras.submitted === "string" && extras.submitted) {
    lines.push(`- **Submitted:** ${extras.submitted}`);
  }
  return { title, body: `${lines.join("\n")}\n`, labels };
}

async function claimSubmission(submissionId) {
  const ref = getFirestore().collection("catalogSubmissions").doc(submissionId);
  return getFirestore().runTransaction(async (tx) => {
    const snap = await tx.get(ref);
    const data = snap.data() || {};
    if (typeof data.githubIssueNumber === "number") {
      return { action: "done", number: data.githubIssueNumber };
    }
    const started = data.githubIssueStartedAt;
    if (data.githubIssueState === "creating" && started && typeof started.toMillis === "function") {
      if (Date.now() - started.toMillis() < INFLIGHT_MS) return { action: "inflight" };
    }
    tx.set(ref, {
      githubIssueState: "creating",
      githubIssueStartedAt: FieldValue.serverTimestamp(),
    }, { merge: true });
    return { action: "create" };
  });
}

async function createGitHubIssue(token, issue) {
  const response = await fetch(`https://api.github.com/repos/${GITHUB_REPO}/issues`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${token}`,
      Accept: "application/vnd.github+json",
      "User-Agent": "godive-catalog-review",
      "X-GitHub-Api-Version": "2022-11-28",
    },
    body: JSON.stringify({
      title: issue.title,
      body: issue.body,
      labels: issue.labels,
    }),
  });
  if (!response.ok) {
    console.error("catalog submission issue failed", response.status);
    throw new Error(`GitHub issue create failed: ${response.status}`);
  }
  return response.json();
}

const fileCatalogSubmissionIssue = onDocumentCreated(
  {
    document: "catalogSubmissions/{submissionId}",
    secrets: [catalogReviewGithubToken],
    retry: true,
  },
  async (event) => {
    const data = event.data?.data();
    const submissionId = event.params.submissionId;
    if (!data || typeof submissionId !== "string") return;

    const claim = await claimSubmission(submissionId);
    if (claim.action === "done") return;
    if (claim.action === "inflight") {
      throw new Error("catalog submission issue already in progress");
    }

    let signedUrl = null;
    const mediaPath = acceptedMediaPath(submissionId, data);
    if (mediaPath) {
      try {
        const [url] = await getStorage().bucket().file(mediaPath).getSignedUrl({
          action: "read",
          expires: Date.now() + LINK_TTL_MS,
        });
        signedUrl = url;
      } catch (error) {
        console.error("catalog submission media link failed", submissionId);
      }
    }

    let submitted = "";
    if (data.createdAt && typeof data.createdAt.toDate === "function") {
      submitted = data.createdAt.toDate().toISOString();
    }
    const issue = catalogSubmissionIssueFromDoc(submissionId, data, { signedUrl, submitted });
    const token = catalogReviewGithubToken.value();
    if (!token) {
      throw new Error("catalog submission issue skipped: GitHub token is not configured");
    }
    const created = await createGitHubIssue(token, issue);
    await getFirestore().collection("catalogSubmissions").doc(submissionId).set({
      githubIssueNumber: created.number,
      githubIssueUrl: created.html_url,
      githubIssueState: "filed",
    }, { merge: true });
    console.info("catalog submission issue filed", submissionId, created.number);
  }
);

module.exports = {
  acceptedMediaPath,
  catalogSubmissionEmailFromDoc,
  catalogSubmissionIssueFromDoc,
  fileCatalogSubmissionIssue,
};
