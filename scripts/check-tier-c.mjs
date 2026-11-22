// Gate G15. A pull request that touches a Tier C area must list card ids in its description,
// and each id must be marked approved in docs/approvals/ before it can merge to main or release.
// Approvals are read from the target branch (BASE_REF), never from the pull request itself, so a
// pull request cannot approve its own cards. CI runs the target branch's copy of this script.
// Usage: BASE_REF=origin/main PR_BODY="..." node scripts/check-tier-c.mjs
import { execFileSync } from "node:child_process";

export const tierCPaths = [
  /^supabase\/migrations\//,
  /^supabase\/tests\//,
  /^supabase\/seed\//,
  /^\.github\/workflows\//,
  /^scripts\/db-test\.mjs$/,
  /^scripts\/check-[^/]+\.mjs$/,
  /^docs\/approvals\//,
  /^src\/core\/(auth|tenancy|permissions)\//,
  /^src\/modules\/(access|money|earnings|loyalty)\//,
  /^src\/app\/.*\/(login|auth)\//,
  /^src\/app\/\((auth|platform)\)\//,
  /^src\/app\/api\/(auth|access|platform|me)\//,
  /^src\/proxy\.ts$/,
  /^scripts\/provision-accounts\.mjs$/,
  /storage.*polic/i,
  /retention/i,
  /(^|\/)exports?\//,
];

export function isTierC(files) {
  return files.filter((f) => tierCPaths.some((re) => re.test(f)));
}

if (process.argv[1] && process.argv[1].endsWith("check-tier-c.mjs")) {
  const base = process.env.BASE_REF ?? "origin/main";
  const files = execFileSync("git", ["diff", "--name-only", `${base}...HEAD`], { encoding: "utf8" })
    .split("\n")
    .filter(Boolean);
  const touched = isTierC(files);
  if (!touched.length) {
    console.log("No Tier C area touched.");
    process.exit(0);
  }
  console.log(`Tier C area touched (label tier-c):\n  ${touched.join("\n  ")}`);
  const into = process.env.BASE_BRANCH ?? "main";
  if (!["main", "release"].includes(into)) process.exit(0);

  const ids = [...(process.env.PR_BODY ?? "").matchAll(/TC-P\d+M\d+-\d+/g)].map((m) => m[0]);
  if (!ids.length) {
    console.error("Tier C pull request has no card ids (TC-P#M#-##) in its description.");
    process.exit(1);
  }
  const git = (...args) => execFileSync("git", args, { encoding: "utf8" });
  let approvalFiles = [];
  try {
    approvalFiles = git("ls-tree", "--name-only", `${base}:docs/approvals`)
      .split("\n")
      .filter((f) => f.endsWith(".md"));
  } catch {
    approvalFiles = []; // no approvals folder on the target branch yet
  }
  const approvals = approvalFiles.map((f) => git("show", `${base}:docs/approvals/${f}`)).join("\n");
  const missing = ids.filter(
    (id) => !new RegExp(`${id}[^\\n]*\\bApproved\\b`, "i").test(approvals),
  );
  if (missing.length) {
    console.error(`Not approved in docs/approvals/ on ${base}: ${missing.join(", ")}`);
    process.exit(1);
  }
  console.log("All Tier C cards approved.");
}
