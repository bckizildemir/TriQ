const { appListShareUrl, canonicalListShareUrl } = require("./shareRoutes");

const LOGO_PATH = "/assets/launch-logo.png";
const LOGO_URL = `https://triq.web.app${LOGO_PATH}`;
const HOME_URL = "https://triq.web.app/";

// The one place the install target and the support address live. The owner has not given an App Store
// URL or a support address yet, so the install button defaults to the TestFlight invite and the support
// line stays hidden until TRIQ_SUPPORT_EMAIL is set. Set TRIQ_INSTALL_URL (an https URL) at the App Store
// release; neither value is hard-coded anywhere else in the page.
const DEFAULT_INSTALL_URL = "https://testflight.apple.com/join/zc6p4XqX";

function installUrlFromEnv(value) {
  const candidate = String(value || "").trim();
  return /^https:\/\/[^\s"'<>]+$/.test(candidate) ? candidate : DEFAULT_INSTALL_URL;
}

function supportEmailFromEnv(value) {
  const candidate = String(value || "").trim();
  return /^[^\s@"'<>]+@[^\s@"'<>]+\.[^\s@"'<>]+$/.test(candidate) ? candidate : "";
}

const SHARE_PAGE_CONFIG = Object.freeze({
  installUrl: installUrlFromEnv(process.env.TRIQ_INSTALL_URL),
  supportEmail: supportEmailFromEnv(process.env.TRIQ_SUPPORT_EMAIL),
});

// Headers for every list page: the page belongs to whoever holds the link, so keep it out of search
// indexes and caches (a share can be revoked at any time).
const LIST_PAGE_HEADERS = Object.freeze({
  "X-Robots-Tag": "noindex, nofollow",
  "Cache-Control": "private, no-store",
});

// A list can hold 500 questions. Looking at the first few dozen is enough to find the few shareable
// ones a preview needs, and keeps a link with only hidden questions from costing 500 reads.
const PREVIEW_SCAN_LIMIT = 50;

async function questionPreviewsForListShare(db, questionIds, limit = 3) {
  const previews = [];
  const ids = normalizedQuestionIds(questionIds);

  for (const questionId of ids.slice(0, PREVIEW_SCAN_LIMIT)) {
    if (previews.length >= limit) {
      break;
    }

    const snapshot = await db.collection("questions").doc(questionId).get();
    if (!snapshot.exists) {
      continue;
    }

    const question = snapshot.data() || {};
    if (!isShareableQuestion(question)) {
      continue;
    }

    previews.push({
      id: questionId,
      text: localizedQuestionText(question),
      category: question.category || "TriQ",
    });
  }

  return {
    previews,
    overflowCount: Math.max(0, ids.length - previews.length),
  };
}

function unavailableListSharePage() {
  return {
    status: 404,
    html: renderListUnavailablePage(),
    headers: LIST_PAGE_HEADERS,
  };
}

// Looks up a share by its code and returns what the HTTP handler sends: { status, html, headers }.
// A link that is unknown, disabled, or revoked gets the same generic page, so the page never names a
// list that is no longer shared.
async function listSharePageForCode(db, shareCode) {
  const shareUrl = canonicalListShareUrl(shareCode);
  const appUrl = appListShareUrl(shareCode);

  try {
    const snapshot = await db.collection("questionListShares")
      .where("shareCode", "==", shareCode)
      .limit(1)
      .get();
    const shareSnapshot = snapshot.docs[0];
    const share = shareSnapshot ? shareSnapshot.data() || {} : null;
    const active = share !== null && share.status === "active" && share.isLinkEnabled === true;

    if (!active) {
      return unavailableListSharePage();
    }

    const questionCount = normalizedQuestionIds(share.questionIds).length;
    const ownerDisplayName = displayOwnerName(share.ownerDisplayName);
    const listName = share.listName || "TriQ soru listesi";
    const questionPreviewResult = await questionPreviewsForListShare(db, share.questionIds, 3);

    return {
      status: 200,
      html: renderListSharePage({
        title: `${listName} - TriQ`,
        description: `${ownerDisplayName} sana ${questionCount} soruluk bir liste gönderdi.`,
        listName,
        ownerDisplayName,
        questionCount,
        includesAnswers: share.includeOwnerAnswers === true,
        shareUrl,
        appUrl,
        questionPreviews: questionPreviewResult.previews,
        overflowCount: questionPreviewResult.overflowCount,
      }),
      headers: LIST_PAGE_HEADERS,
    };
  } catch (error) {
    return {
      status: 500,
      html: renderListUnavailablePage({ kind: "error" }),
      headers: LIST_PAGE_HEADERS,
      error,
    };
  }
}

// The stored fallback name is the English "TriQ user"; a Turkish page says it in Turkish.
function displayOwnerName(value) {
  const name = typeof value === "string" ? value.trim() : "";
  return name && name !== "TriQ user" ? name : "Bir TriQ kullanıcısı";
}

const PAGE_STYLES = `
      :root {
        --paper: #f7f1e8;
        --ink: #202124;
        --muted: #65625d;
        --line: #ddd4c7;
        --accent: #326a5f;
        --card: #fffaf2;
      }
      * { box-sizing: border-box; }
      body {
        margin: 0;
        min-height: 100vh;
        display: grid;
        place-items: center;
        padding: 28px;
        background: var(--paper);
        color: var(--ink);
        font-family: Inter, ui-sans-serif, system-ui, -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif;
        letter-spacing: 0;
      }
      main { width: min(760px, 100%); }
      .brand {
        display: inline-flex;
        align-items: center;
        gap: 10px;
        color: inherit;
        text-decoration: none;
        font-weight: 850;
      }
      .brand img {
        width: 38px;
        height: 38px;
        border-radius: 9px;
      }
      .panel {
        margin-top: 28px;
        padding: clamp(24px, 6vw, 46px);
        border: 1px solid var(--line);
        border-radius: 8px;
        background: var(--card);
      }
      .meta {
        color: var(--muted);
        font-size: 0.95rem;
        font-weight: 760;
      }
      h1 {
        margin: 18px 0 0;
        font-size: clamp(2.1rem, 8vw, 4.4rem);
        line-height: 0.98;
        letter-spacing: 0;
      }
      p {
        margin: 18px 0 0;
        color: var(--muted);
        font-size: 1.08rem;
        line-height: 1.55;
      }
      .preview-list {
        display: grid;
        gap: 10px;
        margin-top: 24px;
        padding: 0;
        list-style: none;
      }
      .preview {
        padding: 14px;
        border: 1px solid var(--line);
        border-radius: 8px;
        background: rgba(255, 255, 255, 0.42);
      }
      .preview-category {
        color: var(--muted);
        font-size: 0.82rem;
        font-weight: 760;
      }
      .preview-text {
        margin-top: 5px;
        color: var(--ink);
        font-size: 1rem;
        line-height: 1.4;
        font-weight: 680;
      }
      .actions {
        display: flex;
        flex-wrap: wrap;
        align-items: center;
        gap: 12px;
        margin-top: 30px;
      }
      .button {
        display: inline-flex;
        align-items: center;
        justify-content: center;
        min-height: 48px;
        padding: 0 18px;
        border: 1px solid var(--accent);
        border-radius: 8px;
        background: var(--accent);
        color: white;
        font-weight: 760;
        text-decoration: none;
      }
      .button.secondary {
        border-color: var(--line);
        background: transparent;
        color: var(--ink);
      }
      .fine {
        margin-top: 14px;
        font-size: 0.9rem;
      }
      .fine a { color: var(--accent); }`;

function supportMarkup(config) {
  if (!config.supportEmail) {
    return "";
  }
  const email = escapeHtml(config.supportEmail);
  return `<p class="fine">Destek: <a href="mailto:${email}">${email}</a></p>`;
}

function renderListSharePage({
  title,
  description,
  listName,
  ownerDisplayName,
  questionCount,
  includesAnswers,
  shareUrl,
  appUrl,
  questionPreviews = [],
  overflowCount = 0,
  config = SHARE_PAGE_CONFIG,
}) {
  const escapedTitle = escapeHtml(title);
  const escapedDescription = escapeHtml(description);
  const escapedListName = escapeHtml(listName);
  const escapedOwnerDisplayName = escapeHtml(ownerDisplayName);
  const escapedShareUrl = escapeHtml(shareUrl);
  // The universal link is the page's own https address: with the app installed, iOS routes it to the
  // app (/share/lists/** and /l/** are in the app-site association). ttbp:// stays as a visible fallback
  // for browsers that keep a same-site link inside the page.
  const escapedOpenUrl = escapeHtml(shareUrl);
  const escapedFallbackUrl = escapeHtml(appUrl || shareUrl);
  const escapedInstallUrl = escapeHtml(config.installUrl);
  const answerCopy = includesAnswers
    ? "Gönderenin cevapları kabulden sonra uygulamada görünür"
    : "Gönderenin cevapları olmadan paylaşıldı";
  const previewMarkup = renderQuestionPreviews(questionPreviews, overflowCount);

  return `<!doctype html>
<html lang="tr">
  <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="robots" content="noindex, nofollow">
    <title>${escapedTitle}</title>
    <meta name="description" content="${escapedDescription}">
    <meta property="og:title" content="${escapedTitle}">
    <meta property="og:description" content="${escapedDescription}">
    <meta property="og:type" content="article">
    <meta property="og:locale" content="tr_TR">
    <meta property="og:url" content="${escapedShareUrl}">
    <meta property="og:image" content="${LOGO_URL}">
    <meta name="twitter:card" content="summary">
    <meta name="theme-color" content="#F7F1E8">
    <link rel="canonical" href="${escapedShareUrl}">
    <link rel="icon" href="${LOGO_PATH}">
    <style>${PAGE_STYLES}
    </style>
  </head>
  <body>
    <main>
      <a class="brand" href="${HOME_URL}">
        <img src="${LOGO_PATH}" alt="">
        <span>TriQ</span>
      </a>
      <section class="panel">
        <div class="meta">${escapedOwnerDisplayName} · ${questionCount} soru · ${escapeHtml(answerCopy)}</div>
        <h1>${escapedListName}</h1>
        <p>Bu soru listesini TriQ uygulamasında kabul ederek yanıtlayabilir ve cevaplarını geri gönderebilirsin. TriQ, her soruya üç kısa cevap verdiğin bir uygulama.</p>
        ${previewMarkup}
        <div class="actions">
          <a class="button" id="install-link" href="${escapedInstallUrl}">TriQ'yu indir</a>
          <a class="button secondary" id="open-in-app-link" href="${escapedOpenUrl}">Uygulamada aç</a>
        </div>
        <p class="fine">Uygulama açılmadıysa <a id="open-in-app-fallback-link" href="${escapedFallbackUrl}">bu bağlantıyı dene</a>.</p>
        ${supportMarkup(config)}
      </section>
    </main>
  </body>
</html>`;
}

// One generic page for every list that cannot be shown: an unknown code, a disabled link, a revoked
// share, or a server error. It takes no list data on purpose, so it cannot name the list or its owner.
function renderListUnavailablePage({ kind = "unavailable", config = SHARE_PAGE_CONFIG } = {}) {
  const isError = kind === "error";
  const title = isError ? "TriQ" : "Liste kullanılamıyor - TriQ";
  const heading = isError ? "Sayfa şu anda yüklenemedi" : "Bu liste kullanılamıyor";
  const body = isError
    ? "Liste sayfası şu anda yüklenemedi. Biraz sonra tekrar dene."
    : "Bu bağlantı artık geçerli değil. Listeyi sana gönderen kişiden yeni bir bağlantı isteyebilirsin.";
  const escapedInstallUrl = escapeHtml(config.installUrl);

  return `<!doctype html>
<html lang="tr">
  <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <meta name="robots" content="noindex, nofollow">
    <title>${escapeHtml(title)}</title>
    <meta name="description" content="${escapeHtml(body)}">
    <meta name="theme-color" content="#F7F1E8">
    <link rel="icon" href="${LOGO_PATH}">
    <style>${PAGE_STYLES}
    </style>
  </head>
  <body>
    <main>
      <a class="brand" href="${HOME_URL}">
        <img src="${LOGO_PATH}" alt="">
        <span>TriQ</span>
      </a>
      <section class="panel">
        <h1>${escapeHtml(heading)}</h1>
        <p>${escapeHtml(body)}</p>
        <div class="actions">
          <a class="button" id="install-link" href="${escapedInstallUrl}">TriQ'yu indir</a>
          <a class="button secondary" href="${HOME_URL}">TriQ'yu keşfet</a>
        </div>
        ${supportMarkup(config)}
      </section>
    </main>
  </body>
</html>`;
}

function renderQuestionPreviews(questionPreviews, overflowCount) {
  const items = questionPreviews.map((preview) => {
    return `<li class="preview">
          <div class="preview-category">${escapeHtml(preview.category)}</div>
          <div class="preview-text">${escapeHtml(preview.text)}</div>
        </li>`;
  });

  if (overflowCount > 0) {
    items.push(`<li class="preview">
          <div class="preview-text">+${overflowCount} soru daha</div>
        </li>`);
  }

  return items.length > 0 ? `<ul class="preview-list">
        ${items.join("\n        ")}
        </ul>` : "";
}

function isShareableQuestion(question) {
  const source = question.source || "seeded";
  if (source === "seeded") {
    return true;
  }

  return source === "userCreated" &&
    (!question.moderationStatus || question.moderationStatus === "approved");
}

function localizedQuestionText(question) {
  const localizedTexts = question.localizedTexts || {};
  return localizedTexts.tr || localizedTexts.en || question.text || "TriQ sorusu";
}

function normalizedQuestionIds(value) {
  if (!Array.isArray(value)) {
    return [];
  }
  return value
    .filter((questionId) => typeof questionId === "string")
    .map((questionId) => questionId.trim())
    .filter((questionId, index, all) => questionId.length > 0 && all.indexOf(questionId) === index)
    .slice(0, 500);
}

function escapeHtml(value) {
  return String(value)
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

module.exports = {
  LIST_PAGE_HEADERS,
  SHARE_PAGE_CONFIG,
  appListShareUrl,
  canonicalListShareUrl,
  installUrlFromEnv,
  listSharePageForCode,
  questionPreviewsForListShare,
  renderListSharePage,
  renderListUnavailablePage,
  supportEmailFromEnv,
  unavailableListSharePage,
};
