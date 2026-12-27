// How much of the database's money code the database tests really run (C2-142: at least 90%).
// Money code: every plpgsql function that writes a money table, and every trigger on one.
// Each test file runs in its own session with the profiler of plpgsql_check on; a statement counts
// as covered when any file ran it.
//
// Use a scratch database with all migrations and both seed files, never a real one: the script adds
// the plpgsql_check extension to it. It prints the statements that no test reaches.
// Usage: DATABASE_URL=... node scripts/money-coverage.mjs [--min 90] [test files...]
import { spawn } from "node:child_process";
import { readdirSync } from "node:fs";
import path from "node:path";

const url = process.env.DATABASE_URL;
if (!url || !/@(127\.0\.0\.1|localhost)[:/]/.test(url)) {
  console.error("DATABASE_URL must be a scratch database on this computer.");
  process.exit(2);
}
const args = process.argv.slice(2);
const at = args.indexOf("--min");
const min = at >= 0 ? Number(args.splice(at, 2)[1]) : 90;
const dir = "supabase/tests/database";
const files = args.length
  ? args
  : readdirSync(dir)
      .filter((f) => f.endsWith(".test.sql") && !/_speed\.test\.sql$/.test(f))
      .map((f) => path.join(dir, f));

const MONEY =
  "payments|payment_modes|job_payment_choices|short_payments|invoice_rows|delivery_fees|urgent_surcharges|" +
  "cash_handovers|cash_handover_attempts|cash_limit_overrides|day_closes|incentive_rules|incentive_rule_tiers|" +
  "incentive_job_shares|incentive_lines|incentive_disputes|recurring_incentive_overrides|payment_profiles|" +
  "payment_profile_rules|driver_payouts|promoter_pay_lines|wallets|wallet_entries|point_entries|vouchers|" +
  "voucher_codes|voucher_uses|sms_credit_entries|subscription_payments";
const FUNCTIONS = `
  select p.oid from pg_proc p join pg_language l on l.oid = p.prolang
  where p.pronamespace in ('app'::regnamespace, 'public'::regnamespace) and l.lanname = 'plpgsql'
    and (p.prosrc ~* '(insert\\s+into|update|delete\\s+from)\\s+public\\.(${MONEY})\\M'
         or exists (select 1 from pg_trigger t where t.tgfoid = p.oid and not t.tgisinternal
                      and t.tgrelid in (select to_regclass('public.' || x) from unnest(string_to_array('${MONEY}', '|')) x)))`;

function psql(input) {
  return new Promise((done) => {
    const run = spawn("psql", [url, "-X", "-q", "-A", "-t", "-F", "\u0001"], {
      stdio: ["pipe", "pipe", "ignore"],
    });
    let out = "";
    run.stdout.on("data", (d) => (out += d));
    run.on("close", () => done(out));
    run.stdin.end(input);
  });
}

await psql("create extension if not exists plpgsql_check;");
const hits = new Map();
const queue = [...files];
async function worker() {
  for (let file = queue.shift(); file; file = queue.shift()) {
    const out = await psql(
      `load 'plpgsql_check';\nset plpgsql_check.profiler = on;\n\\i ${file}\nrollback;\nreset role;\n` +
        `select 'COVER', f.oid::regprocedure, s.stmtid, s.lineno, s.stmtname, coalesce(s.exec_stmts, 0)
         from (${FUNCTIONS}) f, plpgsql_profiler_function_statements_tb(f.oid) s;\n`,
    );
    for (const line of out.split("\n")) {
      const [mark, name, id, at, kind, n] = line.split("\u0001");
      if (mark !== "COVER" || kind === "statement block") continue;
      const key = `${name}\u0001${id}`;
      const old = hits.get(key) ?? { name, at: Number(at), kind, n: 0 };
      hits.set(key, { ...old, n: old.n + Number(n) });
    }
  }
}
await Promise.all([worker(), worker()]);

const all = [...hits.values()];
if (!all.length) {
  console.error("No statements were measured.");
  process.exit(1);
}
const byName = Map.groupBy(all, (s) => s.name);
const share = (list) => (100 * list.filter((s) => s.n > 0).length) / list.length;
for (const [name, list] of [...byName].sort((a, b) => share(a[1]) - share(b[1]))) {
  const missed = list.filter((s) => s.n === 0);
  if (missed.length)
    console.log(
      `${share(list).toFixed(0).padStart(3)}%  ${name}: line ${missed.map((s) => `${s.at} ${s.kind}`).join(", ")}`,
    );
}
const total = share(all);
console.log(
  `\nMoney code in the database: ${byName.size} functions, ${all.length} statements, ${total.toFixed(1)}% run by the tests (at least ${min}% wanted).`,
);
process.exit(total >= min ? 0 : 1);
