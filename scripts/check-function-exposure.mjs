// Standard 6.1 §1.8 (DL-3641): the database functions a browser can reach are exactly the ones listed
// in docs/security-review.md. Fails on any function the signed-in or signed-out role may run in the
// public schema (the one the data API serves) that the file does not list, and on any listed one
// that is gone or no longer callable. New functions: add a row to the right table by hand, with who
// may run it, its guard and its purpose.
//
// Usage: DATABASE_URL=... node scripts/check-function-exposure.mjs
import { spawnSync } from "node:child_process";
import { readFileSync } from "node:fs";

const url = process.env.DATABASE_URL;
if (!url) {
  console.error("DATABASE_URL is not set.");
  process.exit(2);
}
const sql = `
  select r.rolname || ' ' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')'
  from pg_proc p
  join pg_namespace n on n.oid = p.pronamespace
  cross join (values ('anon'), ('authenticated')) r(rolname)
  where n.nspname = 'public' and p.prokind in ('f', 'p')
    and p.prorettype <> 'trigger'::regtype
    and has_function_privilege(r.rolname, p.oid, 'execute')
  order by 1`;
const run = spawnSync("psql", [url, "-X", "-A", "-t", "-v", "ON_ERROR_STOP=1", "-c", sql], {
  encoding: "utf8",
});
if (run.status !== 0) {
  console.error(run.stderr);
  process.exit(2);
}
const live = { anon: new Set(), authenticated: new Set() };
for (const line of run.stdout.split("\n").filter(Boolean)) {
  const i = line.indexOf(" ");
  live[line.slice(0, i)].add(line.slice(i + 1));
}

const doc = readFileSync("docs/security-review.md", "utf8");
const section = (title) => {
  const start = doc.indexOf(`## ${title}`);
  if (start === -1) return "";
  const end = doc.indexOf("\n## ", start + 3);
  return doc.slice(start, end === -1 ? undefined : end);
};
const listed = (text) => new Set([...text.matchAll(/^\|\s*`([^`]+)`\s*\|/gm)].map((m) => m[1]));
const documented = {
  anon: listed(section("Before sign-in")),
  authenticated: listed(section("Signed in")),
};

let problems = 0;
for (const role of ["anon", "authenticated"]) {
  for (const f of live[role])
    if (!documented[role].has(f)) {
      problems += 1;
      console.error(`${role} can run ${f}, which docs/security-review.md does not list.`);
    }
  for (const f of documented[role])
    if (!live[role].has(f)) {
      problems += 1;
      console.error(
        `docs/security-review.md lists ${f} for ${role}, but the database does not allow it.`,
      );
    }
}
if (problems) {
  console.error(
    `\n${problems} difference(s). Update the migration or the list (standard 6.1 §1.8).`,
  );
  process.exit(1);
}
console.log(
  `Function exposure matches docs/security-review.md: ${live.anon.size} before sign-in, ${live.authenticated.size} signed in.`,
);
