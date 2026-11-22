// Gate G13 (secret scan, builder version). Scans tracked files for key-shaped strings.
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";

const patterns = [
  ["private key block", /-----BEGIN [A-Z ]*PRIVATE KEY-----/],
  ["JWT-shaped token", /\beyJ[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{10,}/],
  ["Supabase secret key", /\bsb_secret_[A-Za-z0-9_-]{10,}/],
  ["GitHub token", /\bgh[pousr]_[A-Za-z0-9]{30,}/],
  ["Vercel token", /\bvercel_[A-Za-z0-9]{20,}/],
  ["AWS access key", /\bAKIA[0-9A-Z]{16}\b/],
  ["Slack token", /\bxox[abprs]-[A-Za-z0-9-]{10,}/],
  ["Anthropic key", /\bsk-ant-[A-Za-z0-9_-]{20,}/],
  ["Assigned secret", /(SERVICE_ROLE_KEY|SECRET|PASSWORD|TOKEN)\s*=\s*["']?[A-Za-z0-9/+_-]{16,}/],
];
const skip = /(^|\/)(package-lock\.json|.*\.woff2|.*\.svg)$|^docs\/design-system\//;

const files = execFileSync("git", ["ls-files"], { encoding: "utf8" }).split("\n").filter(Boolean);
let failures = 0;
for (const f of files) {
  if (skip.test(f)) continue;
  let text;
  try {
    text = readFileSync(f, "utf8");
  } catch {
    continue;
  }
  text.split("\n").forEach((line, i) => {
    for (const [name, re] of patterns) {
      if (re.test(line)) {
        console.error(`${f}:${i + 1}  looks like: ${name}`);
        failures++;
      }
    }
  });
}
if (failures) process.exit(1);
console.log(`Secret scan clean (${files.length} files).`);
