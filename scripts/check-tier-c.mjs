// Gate G15. A pull request that touches a Tier C area must list card ids in its description,
// and each id must be marked approved in docs/approvals/ before it can merge to main or release.
// Usage: BASE_REF=origin/main PR_BODY="..." node scripts/check-tier-c.mjs
import { execFileSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync } from "node:fs";

export const tierCPaths = [
  /^supabase\/migrations\//,
  /^supabase\/tests\//,
  /^src\/core\/(auth|tenancy|permissions)\//,
  /^src\/modules\/(access|money|earnings|loyalty)\//,
  /^src\/app\/.*\/(login|auth)\//,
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
  const approvals = existsSync("docs/approvals")
    ? readdirSync("docs/approvals")
        .filter((f) => f.endsWith(".md"))
        .map((f) => readFileSync(`docs/approvals/${f}`, "utf8"))
        .join("\n")
    : "";
  const missing = ids.filter(
    (id) => !new RegExp(`${id}[^\\n]*\\bApproved\\b`, "i").test(approvals),
  );
  if (missing.length) {
    console.error(`Not approved in docs/approvals/: ${missing.join(", ")}`);
    process.exit(1);
  }
  console.log("All Tier C cards approved.");
}
