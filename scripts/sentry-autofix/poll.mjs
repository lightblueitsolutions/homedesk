// Standard 6.1 §23.1 step 3: the 8-hourly Sentry check. Reads new or repeating production errors and
// opens one GitHub issue per error (never twice), reopens issues whose error came back, and starts
// the automatic fix for each new issue. Run by .github/workflows/sentry-poll.yml.
// Needs SENTRY_READ_TOKEN, GITHUB_TOKEN, GITHUB_REPOSITORY. Prints no token and no personal data.
import {
  decide,
  indexByMarker,
  issueBody,
  issueTitle,
  loadConfig,
  recentAutofixes,
} from "./lib.mjs";

const config = loadConfig();
const { SENTRY_READ_TOKEN, GITHUB_TOKEN, GITHUB_REPOSITORY } = process.env;
const DRY = process.env.DRY_RUN === "1";

if (!SENTRY_READ_TOKEN) {
  console.log(
    "SENTRY_READ_TOKEN is not set in GitHub secrets: nothing checked (docs/sentry-setup.md).",
  );
  process.exit(0);
}
if (!GITHUB_TOKEN || !GITHUB_REPOSITORY)
  throw new Error("GITHUB_TOKEN and GITHUB_REPOSITORY are required.");

const gh = async (path, init = {}) => {
  const res = await fetch(`https://api.github.com/repos/${GITHUB_REPOSITORY}${path}`, {
    ...init,
    headers: {
      Authorization: `Bearer ${GITHUB_TOKEN}`,
      Accept: "application/vnd.github+json",
      "X-GitHub-Api-Version": "2022-11-28",
      ...(init.body ? { "Content-Type": "application/json" } : {}),
    },
  });
  if (!res.ok && res.status !== 422)
    throw new Error(`GitHub ${init.method ?? "GET"} ${path}: ${res.status}`);
  return res.status === 204 ? null : res.json();
};

const sentry = async (path) => {
  const res = await fetch(`${config.sentry.region}/api/0${path}`, {
    headers: { Authorization: `Bearer ${SENTRY_READ_TOKEN}` },
  });
  if (!res.ok) throw new Error(`Sentry GET ${path.split("?")[0]}: ${res.status}`);
  return res.json();
};

const L = config.github;
const owner = config.notify.mention;

async function ensureLabels() {
  const wanted = [
    [L.issue_label, "d73a4a", "Opened by the Sentry check; Claude fixes it (standard 6.1 §23)"],
    [L.merged_label, "0e8a16", "Fixed by an automatic merge (standard 6.1 §23)"],
    [L.owner_label, "fbca04", "Waits for the owner (standard 6.1 §23)"],
  ];
  for (const [name, color, description] of wanted) {
    if (!DRY)
      await gh("/labels", { method: "POST", body: JSON.stringify({ name, color, description }) });
  }
}

async function allSentryGithubIssues() {
  const out = [];
  for (let page = 1; page <= 20; page++) {
    const batch = await gh(
      `/issues?labels=${encodeURIComponent(L.issue_label)}&state=all&per_page=100&page=${page}`,
    );
    out.push(...batch.filter((i) => !i.pull_request));
    if (batch.length < 100) break;
  }
  return out;
}

async function startFix(issueNumber) {
  if (DRY) return;
  // A workflow_dispatch is the one event GITHUB_TOKEN may use to start another workflow.
  const res = await fetch(
    `https://api.github.com/repos/${GITHUB_REPOSITORY}/actions/workflows/sentry-autofix.yml/dispatches`,
    {
      method: "POST",
      headers: {
        Authorization: `Bearer ${GITHUB_TOKEN}`,
        Accept: "application/vnd.github+json",
        "Content-Type": "application/json",
      },
      body: JSON.stringify({ ref: "main", inputs: { issue: String(issueNumber) } }),
    },
  );
  if (!res.ok) console.log(`Could not start the fix for issue #${issueNumber}: ${res.status}`);
}

const now = new Date();
await ensureLabels();
const existingIssues = await allSentryGithubIssues();
const byMarker = indexByMarker(existingIssues);
const recent = recentAutofixes(existingIssues, now, config);

const q = encodeURIComponent(`is:unresolved lastSeen:-${config.sentry.lookback_hours}h`);
const env = encodeURIComponent(config.sentry.environment);
const sentryIssues = await sentry(
  `/projects/${config.sentry.org}/${config.sentry.project}/issues/?query=${q}&environment=${env}&statsPeriod=14d&sort=date&limit=50`,
);
console.log(
  `Sentry: ${sentryIssues.length} error(s) seen in production in the last ${config.sentry.lookback_hours} hours.`,
);

let created = 0;
for (const si of sentryIssues) {
  const existing = byMarker.get(String(si.id));
  const action = decide(existing, now, config);
  if (action === "skip") continue;

  if (action === "create") {
    const maxNew = config.limits?.max_new_issues_per_check ?? 5;
    if (created >= maxNew) {
      console.log(
        `Limit of ${maxNew} new issues per check reached; the rest wait for the next check.`,
      );
      continue;
    }
    const event = await sentry(
      `/organizations/${config.sentry.org}/issues/${si.id}/events/latest/`,
    ).catch(() => null);
    let body = issueBody(si, event);
    const labels = [L.issue_label];
    if (recent.length) {
      body += `\n\n@${owner} this error started within ${config.watch_hours_after_merge} hours of automatic fix(es) ${recent.map((r) => `#${r.number}`).join(", ")}. Check whether one caused it; rolling back is one click in Vercel (Deployments → previous → Promote).`;
      labels.push(L.owner_label);
    }
    if (DRY) {
      console.log(`Would open: ${issueTitle(si)}`);
      continue;
    }
    const gi = await gh("/issues", {
      method: "POST",
      body: JSON.stringify({ title: issueTitle(si), body, labels }),
    });
    console.log(`Opened issue #${gi.number} for Sentry ${si.shortId ?? si.id}.`);
    created++;
    await startFix(gi.number);
    continue;
  }

  // The error is back on a closed issue: reopen it and tell the owner.
  const why =
    action === "reopen-after-autofix"
      ? `came back within ${config.watch_hours_after_merge} hours of its automatic fix, so that fix did not hold. Rolling back is one click in Vercel (Deployments → previous → Promote).`
      : "came back after its issue was closed.";
  console.log(`Reopening issue #${existing.number} (${action}).`);
  if (DRY) continue;
  await gh(`/issues/${existing.number}`, {
    method: "PATCH",
    body: JSON.stringify({ state: "open" }),
  });
  await gh(`/issues/${existing.number}/labels`, {
    method: "POST",
    body: JSON.stringify({ labels: [L.owner_label] }),
  });
  await gh(`/issues/${existing.number}/comments`, {
    method: "POST",
    body: JSON.stringify({
      body: `@${owner} this Sentry error ${why} Seen ${si.count} times, last at ${si.lastSeen}. [Sentry](${si.permalink})`,
    }),
  });
}
console.log(`Done: ${created} new issue(s).`);
