// Gate G15. A pull request that touches a Tier C area must list card ids in its description,
// and each id must already be marked Approved in docs/approvals/ ON THE TARGET BRANCH before
// it can merge to main or release.
//
// Anti-self-approval rules:
//  1. Approvals are read from the target branch (git show), never from the pull request's files.
//  2. A pull request that edits docs/approvals/ may change nothing else.
//  3. Changes to the checks and CI themselves are Tier C (see tierCPaths).
//  4. The Tier C workflow runs this script as it exists on the target branch, so a pull
//     request cannot edit the check and be judged by its own edit.
//
// Usage: BASE_REF=origin/main BASE_BRANCH=main PR_BODY="..." node scripts/check-tier-c.mjs
import { execFileSync } from "node:child_process";

export const tierCPaths = [
  // Database: schema, policies, tests, seed data, functions, config
  /^supabase\//,
  // The checks and CI themselves
  /^\.github\//,
  /^scripts\//,
  /^(playwright|vitest)\.config\./,
  /^eslint\.config\./,
  /^tests\/widths\//,
  /^tests\/unit\/setup\.ts$/,
  /^tests\/e2e\/(checkbox-ban|accessibility)\.spec\.ts$/,
  // Approvals themselves
  /^docs\/approvals\//,
  // Logins, permissions, tenancy
  /^src\/core\/(auth|tenancy|permissions)\//,
  /^src\/app\/.*\/(login|auth)\//,
  /^src\/app\/\((auth|platform)\)\//,
  /^src\/app\/api\/(auth|access|platform|me)\//,
  /^src\/proxy\.ts$/,
  /^scripts\/provision-accounts\.mjs$/,
  // Money and related modules
  /^src\/modules\/(access|money|earnings|loyalty)\//,
  // Destructive and compliance areas
  /storage.*polic/i,
  /retention/i,
  /(^|\/)exports?\//,
];

export function isTierC(files) {
  return files.filter((f) => tierCPaths.some((re) => re.test(f)));
}

/** Files under docs/approvals/ that carry approvals (the README does not). */
export function approvalFiles(files) {
  return files.filter((f) => /^docs\/approvals\/(?!README\.md$).+\.md$/.test(f));
}

export function cardIds(body) {
  return [...new Set([...(body ?? "").matchAll(/TC-P\d+M\d+-\d+/g)].map((m) => m[0]))];
}

// An approval line starts with the exact card id followed by "Approved" as the next field,
// e.g. "TC-P1M2-01 · Approved · 26 Nov 2026 · decision card". "TC-P1M2-010 · Approved" does not
// approve TC-P1M2-01, and "TC-P1M2-01 · Not approved" or "TC-P1M2-01 · Pending (Approved later?)"
// approve nothing.
export function unapproved(ids, approvalText) {
  const lines = (approvalText ?? "").split("\n");
  return ids.filter(
    (id) =>
      !lines.some((line) =>
        new RegExp(`^[\\s>*\`|-]*${id}(?![\\d])[\\s*\`|]*[·:|—–-][\\s*\`|]*Approved\\b`, "i").test(
          line,
        ),
      ),
  );
}

const git = (...args) => execFileSync("git", args, { encoding: "utf8" });

function approvalsOnBase(base) {
  let names = [];
  try {
    names = git("ls-tree", "-r", "--name-only", base, "docs/approvals").split("\n").filter(Boolean);
  } catch {
    return "";
  }
  return approvalFiles(names)
    .map((f) => git("show", `${base}:${f}`))
    .join("\n");
}

if (
  process.argv[1]?.endsWith("check-tier-c.mjs") ||
  process.argv[1]?.endsWith("check-tier-c.base.mjs")
) {
  const base = process.env.BASE_REF ?? "origin/main";
  const files = git("diff", "--name-only", `${base}...HEAD`).split("\n").filter(Boolean);
  const touched = isTierC(files);
  if (!touched.length) {
    console.log("No Tier C area touched.");
    process.exit(0);
  }
  console.log(`Tier C area touched (label tier-c):\n  ${touched.join("\n  ")}`);

  const approvalEdits = files.filter((f) => f.startsWith("docs/approvals/"));
  if (approvalEdits.length && files.length > approvalEdits.length) {
    console.error(
      "A pull request that edits docs/approvals/ may change nothing else. Record approvals in their own pull request.",
    );
    process.exit(1);
  }

  const into = process.env.BASE_BRANCH ?? "main";
  if (!["main", "release"].includes(into)) process.exit(0);

  // Approval-only pull requests are the one way approvals get recorded; a person merges them.
  if (approvalEdits.length) {
    console.log("Approval-only pull request: a person must review and merge it.");
    process.exit(0);
  }

  const ids = cardIds(process.env.PR_BODY);
  if (!ids.length) {
    console.error("Tier C pull request has no card ids (TC-P#M#-##) in its description.");
    process.exit(1);
  }
  const missing = unapproved(ids, approvalsOnBase(base));
  if (missing.length) {
    console.error(`Not yet approved in docs/approvals/ on ${into}: ${missing.join(", ")}`);
    process.exit(1);
  }
  console.log("All Tier C cards approved.");
}
