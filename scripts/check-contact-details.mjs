// DL-5201: real people's phone numbers and email addresses never go into the repository's documents.
// Invented examples are fine: numbers with five equal digits in a row (+919999900001) or the ones
// listed below, and addresses under example.*, *.invalid, *.test or homedesk.in.
// Usage: node scripts/check-contact-details.mjs
import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { pathToFileURL } from "node:url";

// The sample number the phone rules are explained with (docs/tier-c/p9-m5-phone-e164.md) and seed people.
const SAMPLE_PHONES = new Set(["9847012345", "9811100001", "9876543210"]);
const PHONE = /(?<![\w/.-])(?:\+91[ -]?|0)?([6-9]\d{4}[ -]?\d{5})(?![\w-])/g;
const EMAIL = /[A-Za-z0-9._%+-]+@((?:[A-Za-z0-9-]+\.)+[A-Za-z]{2,})\b/g;
const SAFE_DOMAIN =
  /(^|\.)(example\.[a-z]+|invalid|test|homedesk\.in|noreply\.github\.com|anthropic\.com)$/i;

/** The real-looking contact details in one line of text. */
export function contactDetails(line) {
  const found = [];
  for (const m of line.matchAll(PHONE)) {
    const digits = m[1].replace(/\D/g, "");
    if (!/(\d)\1{4}/.test(digits) && !SAMPLE_PHONES.has(digits)) found.push("phone number");
  }
  for (const m of line.matchAll(EMAIL)) if (!SAFE_DOMAIN.test(m[1])) found.push("email address");
  return found;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const files = execFileSync("git", ["ls-files", "docs", ".github", "*.md"], { encoding: "utf8" })
    .split("\n")
    .filter((f) => /\.(md|ya?ml|json|txt|html)$/.test(f));
  let failures = 0;
  for (const f of files) {
    readFileSync(f, "utf8")
      .split("\n")
      .forEach((line, i) => {
        // Never print the detail itself: CI logs are read by more people than the file.
        for (const what of contactDetails(line)) {
          console.error(`${f}:${i + 1}  looks like a real ${what}`);
          failures++;
        }
      });
  }
  if (failures) process.exit(1);
  console.log(`No real contact details in ${files.length} documents.`);
}
