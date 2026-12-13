// Standard 6.1 §23: shared rules for the Sentry check (poll.mjs) and the automatic-merge decision
// (classify.mjs). Pure functions only, so they are unit tested (tests/unit/sentry-autofix.test.ts).
import { readFileSync } from "node:fs";
import { isTierC } from "../check-tier-c.mjs";

export function loadConfig(path = ".github/sentry-autofix.json") {
  return JSON.parse(readFileSync(path, "utf8"));
}

// ---------- One GitHub issue per Sentry error ----------

const MARKER = /<!-- sentry-issue:(\d+) -->/;

export function sentryMarker(sentryIssueId) {
  return `<!-- sentry-issue:${sentryIssueId} -->`;
}

/** The Sentry issue id a GitHub issue was opened for, or null. */
export function markerOf(body) {
  const m = MARKER.exec(body ?? "");
  return m ? m[1] : null;
}

/** Map of Sentry issue id to the GitHub issue already opened for it (newest wins). */
export function indexByMarker(githubIssues) {
  const map = new Map();
  for (const gi of githubIssues) {
    const id = markerOf(gi.body);
    if (!id) continue;
    const prev = map.get(id);
    if (!prev || new Date(gi.created_at) > new Date(prev.created_at)) map.set(id, gi);
  }
  return map;
}

function hasLabel(issue, name) {
  return (issue.labels ?? []).some((l) => (typeof l === "string" ? l : l.name) === name);
}

/**
 * What to do with a Sentry error seen in this check:
 * - "create": no GitHub issue yet: open one (and start a fix).
 * - "skip": an open issue already covers it.
 * - "reopen-after-autofix": its issue was closed by an automatic merge less than
 *   watch_hours ago, so the fix did not hold: reopen and tell the owner.
 * - "reopen": its issue was closed earlier and the error is back: reopen and tell the owner.
 */
export function decide(existing, now, config) {
  if (!existing) return "create";
  if (existing.state === "open") return "skip";
  const closed = existing.closed_at ? new Date(existing.closed_at).getTime() : 0;
  const watchMs = config.watch_hours_after_merge * 3600_000;
  if (hasLabel(existing, config.github.merged_label) && now.getTime() - closed <= watchMs) {
    return "reopen-after-autofix";
  }
  return "reopen";
}

/** Automatic merges in the last watch_hours (issues closed with the merged label). */
export function recentAutofixes(githubIssues, now, config) {
  const watchMs = config.watch_hours_after_merge * 3600_000;
  return githubIssues.filter(
    (gi) =>
      gi.state === "closed" &&
      hasLabel(gi, config.github.merged_label) &&
      gi.closed_at &&
      now.getTime() - new Date(gi.closed_at).getTime() <= watchMs,
  );
}

/** In-app stack frames of Sentry's latest event, newest call first; no variables, no data. */
export function framesOf(event) {
  const out = [];
  for (const entry of event?.entries ?? []) {
    if (entry.type !== "exception") continue;
    for (const value of entry.data?.values ?? []) {
      const frames = (value.stacktrace?.frames ?? []).filter((f) => f.inApp !== false);
      out.push({
        type: value.type ?? "Error",
        value: value.value ?? "",
        frames: frames
          .slice(-15)
          .reverse()
          .map(
            (f) => `${f.filename ?? f.absPath ?? "?"}:${f.lineNo ?? "?"} in ${f.function ?? "?"}`,
          ),
      });
    }
  }
  return out;
}

/** The GitHub issue text for one Sentry error. Sentry has already scrubbed personal data. */
export function issueBody(sentryIssue, event) {
  const lines = [
    sentryMarker(sentryIssue.id),
    `**Sentry error:** [${sentryIssue.shortId ?? sentryIssue.id}](${sentryIssue.permalink})`,
    "",
    `- Where: \`${sentryIssue.culprit ?? "unknown"}\``,
    `- Times seen: ${sentryIssue.count} (people affected: ${sentryIssue.userCount ?? 0})`,
    `- First seen: ${sentryIssue.firstSeen} · Last seen: ${sentryIssue.lastSeen}`,
    `- Release: \`${event?.release?.version ?? event?.release ?? "unknown"}\``,
    "",
  ];
  for (const ex of framesOf(event)) {
    lines.push(`### ${ex.type}: ${ex.value}`, "", "```", ...ex.frames, "```", "");
  }
  lines.push(
    "Opened by the 8-hourly Sentry check (standard 6.1 §23). A fix starts automatically; see .github/sentry-autofix.json for the rules.",
  );
  return lines.join("\n");
}

export function issueTitle(sentryIssue) {
  const t = String(sentryIssue.title ?? "Error")
    .replace(/\s+/g, " ")
    .slice(0, 180);
  return `Sentry: ${t}`;
}

// ---------- Minor or major ----------

const TEST_FILE = /(^tests\/|\.test\.(ts|tsx|mjs)$|\.spec\.(ts|tsx)$)/;
const LOG_FILE = /^docs\/decision-log\.md$/;

/** Files the fix touched that fall in a protected area (sign-in, permissions, money, deletion, migrations, CI). */
export function protectedHits(files, config) {
  const extra = (config.protected_paths_extra ?? []).map((p) => new RegExp(p, "i"));
  const tierC = new Set(isTierC(files));
  return files.filter((f) => tierC.has(f) || extra.some((re) => re.test(f)));
}

/** Reads "Autofix-Class: minor" and "Autofix-Confidence: high" from Claude's pull request text. */
export function claudeVerdict(body) {
  const cls = /Autofix-Class:\s*(minor|major)/i.exec(body ?? "")?.[1]?.toLowerCase() ?? null;
  const conf =
    /Autofix-Confidence:\s*(high|medium|low)/i.exec(body ?? "")?.[1]?.toLowerCase() ?? null;
  return { cls, conf };
}

const OK_CONCLUSIONS = new Set(["success", "skipped", "neutral"]);

/**
 * Minor (merges by itself) only when every rule holds; otherwise major, with the reasons.
 * prFiles: [{ filename, additions, deletions }]; checks: [{ name, status, conclusion }].
 */
export function classify({ prFiles, checks, body, config, ownCheckName }) {
  const reasons = [];
  const files = prFiles.map((f) => f.filename);
  const code = files.filter((f) => !TEST_FILE.test(f) && !LOG_FILE.test(f));
  const lines = prFiles.reduce((n, f) => n + (f.additions ?? 0) + (f.deletions ?? 0), 0);

  if (config.auto_merge_enabled !== true) reasons.push("automatic merging is switched off");
  const hits = protectedHits(files, config);
  if (hits.length) reasons.push(`touches a protected area: ${hits.join(", ")}`);
  if (code.length === 0) reasons.push("changes no code");
  if (code.length > config.minor.max_code_files)
    reasons.push(`changes ${code.length} code files (limit ${config.minor.max_code_files})`);
  if (lines > config.minor.max_changed_lines)
    reasons.push(`changes ${lines} lines (limit ${config.minor.max_changed_lines})`);
  if (config.minor.require_test_file && !files.some((f) => TEST_FILE.test(f)))
    reasons.push("adds or changes no test");

  const relevant = checks.filter((c) => c.name !== ownCheckName);
  if (!relevant.length) reasons.push("no checks ran");
  const pending = relevant.filter((c) => c.status !== "completed");
  if (pending.length)
    reasons.push(`checks still running: ${pending.map((c) => c.name).join(", ")}`);
  const failed = relevant.filter(
    (c) => c.status === "completed" && !OK_CONCLUSIONS.has(c.conclusion),
  );
  if (failed.length)
    reasons.push(
      `checks not green: ${failed.map((c) => `${c.name} (${c.conclusion})`).join(", ")}`,
    );

  const { cls, conf } = claudeVerdict(body);
  if (cls !== "minor") reasons.push(`Claude classed it ${cls ?? "unclassified"}`);
  if (conf !== config.minor.require_confidence)
    reasons.push(`Claude's confidence is ${conf ?? "not stated"}`);

  return { minor: reasons.length === 0, reasons, codeFiles: code.length, lines };
}

/** The decision-log entry written for every automatic merge (§23.1 step 7). */
export function decisionLogEntry({
  date,
  issueNumber,
  prNumber,
  sentryLink,
  title,
  codeFiles,
  lines,
}) {
  return [
    "",
    `## DL-AUTOFIX-${issueNumber} · ${date}`,
    "",
    `Question: Sentry error "${title.replace(/^Sentry:\s*/, "")}" (${sentryLink}, issue #${issueNumber}). Fix merged by itself?`,
    `Decision: Yes. Pull request #${prNumber} was classed minor: no protected area, ${codeFiles} code file(s), ${lines} changed lines, a test added, every check green, and Claude classed it minor with high confidence (rules in .github/sentry-autofix.json).`,
    "Decided by: Automatic fix (standard 6.1 §23)",
    "Tier: B · Affects: the file(s) in the pull request · Supersedes: none",
    "",
  ].join("\n");
}
