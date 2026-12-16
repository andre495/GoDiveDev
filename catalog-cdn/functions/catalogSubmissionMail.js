const { onDocumentCreated } = require("firebase-functions/v2/firestore");
const { getStorage } = require("firebase-admin/storage");
const nodemailer = require("nodemailer");

const REVIEW_INBOX = "andre@godiveios.com";
const LINK_TTL_MS = 7 * 24 * 60 * 60 * 1000;

const ALLOWED_FILES = {
  "catalog-photo.jpg": "image/jpeg",
  "catalog-photo.png": "image/png",
  "catalog-photo.heic": "image/heic",
  "catalog-video.mp4": "video/mp4",
  "catalog-video.mov": "video/quicktime",
};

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

const emailCatalogSubmission = onDocumentCreated(
  "catalogSubmissions/{submissionId}",
  async (event) => {
    const data = event.data?.data();
    const submissionId = event.params.submissionId;
    if (!data || typeof submissionId !== "string") return;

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

    const mail = catalogSubmissionEmailFromDoc(submissionId, data, signedUrl);
    const smtp = process.env.CATALOG_REVIEW_SMTP_URI;
    if (!smtp) {
      console.error("catalog submission email skipped: SMTP is not configured", submissionId);
      return;
    }
    try {
      const transport = nodemailer.createTransport(smtp);
      await transport.sendMail({
        from: process.env.CATALOG_REVIEW_FROM || REVIEW_INBOX,
        to: mail.to,
        subject: mail.subject,
        text: mail.text,
      });
    } catch (error) {
      console.error("catalog submission email failed", submissionId);
    }
  }
);

module.exports = {
  acceptedMediaPath,
  catalogSubmissionEmailFromDoc,
  emailCatalogSubmission,
};
