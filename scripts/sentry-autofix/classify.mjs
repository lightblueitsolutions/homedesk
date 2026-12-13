// Standard 6.1 §23.1 steps 5 and 7: after the checks finish on an automatic-fix pull request, merge
// it by itself when it is minor, otherwise stop and notify the owner. When the owner approves a held
// fix on GitHub (Approve on the latest commit), merge it once every check is green. Run from the main
// branch's copy by .github/workflows/sentry-autofix-merge.yml, so a pull request cannot change its own
// rules. Needs GITHUB_TOKEN, GITHUB_REPOSITORY, PR_NUMBER; TRIGGER_EVENT says what started the run.
import { execFileSync } from "node:child_process";
import { appendFileSync } from "node:fs";
import {
  classify,
  classifyApproved,
  decisionLogEntry,
  loadConfig,
  markerOf,
  ownerApproved,
} from "./lib.mjs";

const config = loadConfig();
const { GITHUB_TOKEN, GITHUB_REPOSITORY, HEAD_BRANCH, TRIGGER_EVENT } = process.env;
let PR_NUMBER = process.env.PR_NUMBER;
const OWN_CHECK = "Automatic fix: merge or ask the owner";
const L = config.github;
const owner = config.notify.mention;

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

const graphql = async (query, variables) => {
  const res = await fetch("https://api.github.com/graphql", {
    method: "POST",
    headers: { Authorization: `Bearer ${GITHUB_TOKEN}`, "Content-Type": "application/json" },
    body: JSON.stringify({ query, variables }),
  });
  const out = await res.json();
  if (!res.ok || out.errors) throw new Error(JSON.stringify(out.errors ?? res.status));
  return out.data;
};

if (!PR_NUMBER && HEAD_BRANCH) {
  const ownerName = GITHUB_REPOSITORY.split("/")[0];
  const open = await gh(`/pulls?state=open&head=${ownerName}:${encodeURIComponent(HEAD_BRANCH)}`);
  PR_NUMBER = open[0]?.number;
}
if (!PR_NUMBER) {
  console.log("No open pull request for this branch: nothing to do.");
  process.exit(0);
}
const pr = await gh(`/pulls/${PR_NUMBER}`);
if (pr.state !== "open" || !pr.head.ref.startsWith(L.branch_prefix)) {
  console.log(`#${PR_NUMBER} is not an open automatic-fix pull request: nothing to do.`);
  process.exit(0);
}
// The issue it fixes: "Fixes #N" in the pull request text.
const issueNumber =
  Number(/(?:fixes|closes|resolves)\s+#(\d+)/i.exec(pr.body ?? "")?.[1] ?? 0) || null;

const prFiles = [];
for (let page = 1; page <= 10; page++) {
  const batch = await gh(`/pulls/${PR_NUMBER}/files?per_page=100&page=${page}`);
  prFiles.push(...batch);
  if (batch.length < 100) break;
}
const checks = [];
for (let page = 1; page <= 10; page++) {
  const res = await gh(`/commits/${pr.head.sha}/check-runs?per_page=100&page=${page}`);
  checks.push(
    ...res.check_runs.map((c) => ({
      id: c.id,
      name: c.name,
      status: c.status,
      conclusion: c.conclusion,
    })),
  );
  if (checks.length >= res.total_count || res.check_runs.length < 100) break;
}
const combined = await gh(`/commits/${pr.head.sha}/status`);
const statuses = { state: combined.state, total_count: combined.total_count };

const commits = await gh(`/pulls/${PR_NUMBER}/commits?per_page=100`);
const commitAuthors = commits.map((c) => c.committer?.login ?? c.author?.login ?? "unknown");

let linkedIssueOk = false;
let linkedIssue = null;
if (issueNumber) {
  linkedIssue = await gh(`/issues/${issueNumber}`);
  linkedIssueOk =
    !linkedIssue.pull_request &&
    markerOf(linkedIssue.body) !== null &&
    linkedIssue.user?.login === config.github.issue_author &&
    (linkedIssue.labels ?? []).some((l) => l.name === L.issue_label);
}

// Automatic merges in the last 24 hours (daily limit).
const since = new Date(Date.now() - 24 * 3600_000).toISOString();
const mergedRecently = await gh(
  `/issues?labels=${encodeURIComponent(L.merged_label)}&state=closed&since=${since}&per_page=100`,
);
const mergesToday = mergedRecently.filter((i) => i.closed_at && i.closed_at >= since).length;

// Code files and changed lines, counted as classify() counts them (for the decision log).
const countCode = (files) => ({
  codeFiles: files.filter(
    (f) =>
      !/\.(test|spec)\.(ts|tsx|mjs)$/.test(f.filename) && f.filename !== "docs/decision-log.md",
  ).length,
  lines: files.reduce((n, f) => n + (f.additions ?? 0) + (f.deletions ?? 0), 0),
});

// The owner's approval on GitHub decides a held fix (see ownerApproved and classifyApproved).
const reviews = [];
for (let page = 1; page <= 5; page++) {
  const batch = await gh(`/pulls/${PR_NUMBER}/reviews?per_page=100&page=${page}`);
  reviews.push(...batch);
  if (batch.length < 100) break;
}
const approvedByOwner = ownerApproved(reviews, owner, pr.head.sha);
if (approvedByOwner) {
  const ok = classifyApproved({
    prFiles,
    checks,
    statuses,
    config,
    ownCheckName: OWN_CHECK,
    author: pr.user?.login ?? "unknown",
    commitAuthors,
    sameRepo: pr.head.repo?.full_name === GITHUB_REPOSITORY,
    linkedIssueOk,
  });
  if (ok.reasons.some((r) => r.startsWith("checks still running"))) {
    console.log("Approved; checks are still running, the next finished run decides.");
    process.exit(0);
  }
  if (!ok.ok) {
    console.log(`Approved but not merged: ${ok.reasons.join("; ")}`);
    if (TRIGGER_EVENT === "pull_request_review")
      await gh(`/issues/${PR_NUMBER}/comments`, {
        method: "POST",
        body: JSON.stringify({
          body: [
            `@${owner} you approved this fix, but it was **not merged**:`,
            ...ok.reasons.map((r) => `- ${r}`),
          ].join("\n"),
        }),
      });
    process.exit(0);
  }
  if (pr.draft) {
    await graphql(
      "mutation($id: ID!) { markPullRequestReadyForReview(input: { pullRequestId: $id }) { pullRequest { isDraft } } }",
      { id: pr.node_id },
    );
  }
}

const result = approvedByOwner
  ? { minor: true, reasons: [], ...countCode(prFiles) }
  : classify({
      prFiles,
      checks,
      statuses,
      body: pr.body,
      config,
      ownCheckName: OWN_CHECK,
      author: pr.user?.login ?? "unknown",
      commitAuthors,
      sameRepo: pr.head.repo?.full_name === GITHUB_REPOSITORY,
      linkedIssueOk,
      mergesToday,
    });
const stillRunning = result.reasons.some((r) => r.startsWith("checks still running"));
if (stillRunning) {
  console.log("Checks are still running; the next finished run decides.");
  process.exit(0);
}

if (!result.minor) {
  console.log(`Major: ${result.reasons.join("; ")}`);
  const already = (pr.labels ?? []).some((l) => l.name === L.owner_label);
  // Same rule as ShiftDesk and QuDesk: a fix that is not merged by itself waits as a draft.
  // REST has no call for this, so it goes through GraphQL. If GitHub refuses, the label and
  // the comment below still tell the owner, as before. Only the first time (before needs-owner is
  // on it): once the owner has seen it and marked it ready, a later check run must not undo that.
  if (!pr.draft && !already) {
    try {
      const res = await fetch("https://api.github.com/graphql", {
        method: "POST",
        headers: { Authorization: `Bearer ${GITHUB_TOKEN}`, "Content-Type": "application/json" },
        body: JSON.stringify({
          query:
            "mutation($id: ID!) { convertPullRequestToDraft(input: { pullRequestId: $id }) { pullRequest { isDraft } } }",
          variables: { id: pr.node_id },
        }),
      });
      const out = await res.json();
      if (!res.ok || out.errors) throw new Error(JSON.stringify(out.errors ?? res.status));
      console.log(`#${PR_NUMBER} is now a draft.`);
    } catch (e) {
      console.log(`Could not make #${PR_NUMBER} a draft: ${e.message}`);
    }
  }
  if (!already) {
    await gh(`/issues/${PR_NUMBER}/labels`, {
      method: "POST",
      body: JSON.stringify({ labels: [L.owner_label] }),
    });
    if (issueNumber && linkedIssueOk)
      await gh(`/issues/${issueNumber}/labels`, {
        method: "POST",
        body: JSON.stringify({ labels: [L.owner_label] }),
      });
    await gh(`/issues/${PR_NUMBER}/comments`, {
      method: "POST",
      body: JSON.stringify({
        body: [
          `@${owner} this automatic fix was **not merged** and waits for you (standard 6.1 §23):`,
          ...result.reasons.map((r) => `- ${r}`),
          "",
          "It is now a draft. Look at the change. If it is right, mark it **Ready for review** and **Approve** it: it then merges itself once every check is green. Otherwise close it.",
        ].join("\n"),
      }),
    });
  }
  process.exit(0);
}

// Minor: merge, close the issue, record it.
console.log(
  approvedByOwner
    ? `Approved by ${owner}: merging #${PR_NUMBER}.`
    : `Minor: merging #${PR_NUMBER}.`,
);
const merged = await gh(`/pulls/${PR_NUMBER}/merge`, {
  method: "PUT",
  body: JSON.stringify({ merge_method: "squash", sha: pr.head.sha }),
});
if (!merged?.merged) {
  console.log(`Merge refused: ${merged?.message ?? "unknown"}. Leaving it for the next run.`);
  process.exit(1);
}

let sentryLink = "Sentry";
let title = pr.title;
if (issueNumber && linkedIssue) {
  const issue = linkedIssue;
  title = issue.title;
  const m = /\]\((https:\/\/[^)]+sentry\.io[^)]*)\)/.exec(issue.body ?? "");
  if (m) sentryLink = m[1];
  await gh(`/issues/${issueNumber}/labels`, {
    method: "POST",
    body: JSON.stringify({
      labels: [
        approvedByOwner ? (config.approved_merge?.label ?? "autofix-approved") : L.merged_label,
      ],
    }),
  });
  await gh(`/issues/${issueNumber}/comments`, {
    method: "POST",
    body: JSON.stringify({
      body: `Fixed by ${approvedByOwner ? `#${PR_NUMBER}, merged after @${owner} approved it` : `automatic merge of #${PR_NUMBER}`}. If this error comes back within ${config.watch_hours_after_merge} hours, the next check reopens this issue and notifies @${owner}.`,
    }),
  });
  await gh(`/issues/${issueNumber}`, {
    method: "PATCH",
    body: JSON.stringify({ state: "closed" }),
  });
}

// §23.1 step 7: one decision-log entry per automatic merge, committed to main.
const date = new Date().toLocaleDateString("en-GB", {
  day: "numeric",
  month: "short",
  year: "numeric",
  timeZone: "Asia/Kolkata",
});
const entry = decisionLogEntry({
  date,
  issueNumber: issueNumber ?? `PR${PR_NUMBER}`,
  prNumber: PR_NUMBER,
  sentryLink,
  title,
  codeFiles: result.codeFiles,
  lines: result.lines,
  approvedBy: approvedByOwner ? owner : null,
});
const git = (...args) => execFileSync("git", args, { stdio: "inherit" });
for (let attempt = 1; attempt <= 3; attempt++) {
  try {
    git("fetch", "origin", "main");
    git("reset", "--hard", "origin/main");
    appendFileSync("docs/decision-log.md", entry);
    git("add", "docs/decision-log.md");
    git(
      "-c",
      "user.name=HomeDesk automatic fix",
      "-c",
      "user.email=41898282+github-actions[bot]@users.noreply.github.com",
      "commit",
      "-m",
      `Decision log: automatic fix #${PR_NUMBER} (standard 6.1 §23)`,
    );
    git("push", "origin", "HEAD:main");
    break;
  } catch (e) {
    if (attempt === 3) throw e;
  }
}
console.log("Merged, issue closed, decision log updated.");
