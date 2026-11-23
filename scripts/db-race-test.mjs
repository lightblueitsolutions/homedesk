// Two-connection race checks that a one-session pgTAP file cannot make (review of PR 22, B1).
// Each check holds one change open in connection A, starts a competing change in connection B,
// makes sure B is really waiting, lets A commit, then checks the money adds up.
//
// It COMMITS rows (supabase/tests/race/*_setup.psql): run it only on a throwaway database, after
// every other database test. CI runs it as the last step of the database job.
//
// Usage: DATABASE_URL=postgresql://postgres:postgres@127.0.0.1:54322/postgres node scripts/db-race-test.mjs
import { spawn, spawnSync } from "node:child_process";

const url = process.env.DATABASE_URL;
if (!url) {
  console.error("DATABASE_URL is not set.");
  process.exit(2);
}

/** One psql connection fed statement by statement; each step ends at an echoed marker. */
class Conn {
  constructor(name) {
    this.name = name;
    this.buf = "";
    this.n = 0;
    this.p = spawn("psql", [url, "-X", "-q", "-A", "-t", "-v", "ON_ERROR_STOP=0"], {
      stdio: ["pipe", "pipe", "pipe"],
    });
    this.p.stdout.on("data", (d) => (this.buf += d));
    this.p.stderr.on("data", (d) => (this.buf += d));
  }
  /** Sends SQL; resolves with its output once psql has run it. */
  send(sql) {
    const marker = `__${this.name}_${++this.n}__`;
    this.p.stdin.write(`${sql}\n\\echo ${marker}\n`);
    return new Promise((resolve, reject) => {
      const started = Date.now();
      const tick = () => {
        const at = this.buf.indexOf(marker);
        if (at >= 0) {
          const out = this.buf.slice(0, at).trim();
          this.buf = this.buf.slice(at + marker.length);
          if (/ERROR:/.test(out)) reject(new Error(`${this.name}: ${out}`));
          else resolve(out);
        } else if (Date.now() - started > 30000)
          reject(new Error(`${this.name}: timed out on ${sql}`));
        else setTimeout(tick, 20);
      };
      tick();
    });
  }
  close() {
    this.p.stdin.end("\\q\n");
  }
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
let failed = 0;
let n = 0;
const check = (ok, what, detail = "") => {
  n += 1;
  console.log(`${ok ? "ok" : "not ok"} ${n} - ${what}${ok ? "" : `\n  # ${detail}`}`);
  if (!ok) failed += 1;
};

// Setup (commits).
const setup = spawnSync(
  "psql",
  [
    url,
    "-X",
    "-q",
    "-A",
    "-t",
    "-v",
    "ON_ERROR_STOP=1",
    "-f",
    "supabase/tests/race/earnings_setup.psql",
  ],
  { encoding: "utf8" },
);
if (setup.status !== 0) {
  console.error(`Setup failed: ${setup.stderr}`);
  process.exit(1);
}

const main = new Conn("main");
const a = new Conn("a");
const b = new Conn("b");

const one = async (sql) => (await main.send(sql)).split("\n").pop();
const session = (staffId) =>
  one(
    `select session_id from app_auth.sessions where staff_id = '${staffId}' order by created_at desc limit 1;`,
  );
const jobId = (num) => one(`select id from public.jobs where job_number = '${num}';`);
const lineIds = (job) =>
  one(
    `select jsonb_agg(id) from public.incentive_lines where job_id = '${job}' and status <> 'rejected';`,
  );
const lines = (job) =>
  one(`select coalesce(string_agg(line_kind || ' ' || amount || ' ' || status, '; ' order by created_at, line_kind desc), '')
       from public.incentive_lines where job_id = '${job}' and status <> 'rejected';`);
const addInvoice = (job, amount) =>
  `insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date,
     request_key, created_by)
   select tenant_id, branch_id, id, id, 'invoice', 'R2-' || left(gen_random_uuid()::text, 8), ${amount}, current_date,
     gen_random_uuid(), created_by from public.jobs where id = '${job}';`;
const door = (sessionId, action, args) =>
  `select public.earnings_action('${sessionId}'::uuid, '198.51.100.9'::inet, '${action}', '${JSON.stringify(args)}'::jsonb) is not null;`;

/** Waits until connection `pid` is blocked on a lock (or gives up after 5 s). */
async function waitsOnLock(pid) {
  for (let i = 0; i < 100; i += 1) {
    if (
      (await one(
        `select coalesce(wait_event_type, '') from pg_stat_activity where pid = ${pid};`,
      )) === "Lock"
    )
      return true;
    await sleep(50);
  }
  return false;
}

/** A holds `actionSql` open, B adds an invoice row to the same job meanwhile, then A commits. */
async function race(job, actionSql) {
  const bPid = await b.send("select pg_backend_pid();");
  await a.send("begin;");
  await a.send("select set_config('role', 'service_role', true);");
  await a.send(actionSql);
  const bDone = b.send(addInvoice(job, 200));
  const blocked = await waitsOnLock(bPid);
  await a.send("commit;");
  await bDone;
  return blocked;
}

try {
  const cashier = await session("d1c00000-0000-4000-8000-000000000004");
  const manager = await session("d1c00000-0000-4000-8000-000000000002");

  // B1: a line marked settled while an invoice change recalculates the job.
  const j1 = await jobId("IV-790001");
  check(
    (await lines(j1)) === "earning 100.00 approved",
    "race 1 starts with one approved line of 100",
    await lines(j1),
  );
  const blocked1 = await race(
    j1,
    door(cashier, "settle_lines", { line_ids: JSON.parse(await lineIds(j1)) }),
  );
  check(blocked1, "the recalculation waits for the settle to finish");
  const after1 = await lines(j1);
  check(
    after1 === "earning 100.00 settled; correction 20.00 approved",
    "settled 100 plus a +20 correction: 120 due for sales of 1,200, never 220",
    after1,
  );

  // B1 (DL-116): an approver rejects a line while an invoice change recalculates the job.
  const j2 = await jobId("IV-790002");
  check(
    (await lines(j2)) === "earning 100.00 pending_approval",
    "race 2 starts with one line waiting",
    await lines(j2),
  );
  const blocked2 = await race(
    j2,
    door(manager, "reject_lines", {
      line_ids: JSON.parse(await lineIds(j2)),
      reason: "Not on this job",
    }),
  );
  check(blocked2, "the recalculation waits for the rejection to finish");
  const after2 = await lines(j2);
  check(
    after2 === "",
    "an approver's rejection made at the same moment stays final (no new line)",
    after2,
  );

  // Review R1: two invoice edits on the same completed job at once. Each insert first takes the
  // light key-share lock its foreign key needs on the job; the recalculation then locks the job.
  // That lock must not clash with key-share, or the two saves deadlock and one is lost.
  const j3 = await jobId("IV-790003");
  check(
    (await lines(j3)) === "earning 100.00 approved",
    "race 3 starts with one approved line of 100",
    await lines(j3),
  );
  const aPid = await a.send("select pg_backend_pid();");
  await a.send("begin;");
  await b.send("begin;");
  await a.send(`select 1 from public.jobs where id = '${j3}' for key share;`);
  await b.send(`select 1 from public.jobs where id = '${j3}' for key share;`);
  let aErr = null;
  let bErr = null;
  // A saves first. With a lock that clashes with key-share, A waits for B's key-share lock.
  let aSettled = false;
  const aIns = a
    .send(addInvoice(j3, 500))
    .catch((e) => (aErr = e))
    .finally(() => (aSettled = true));
  for (let i = 0; i < 40 && !aSettled; i += 1) {
    if (
      (await one(
        `select coalesce(wait_event_type, '') from pg_stat_activity where pid = ${aPid};`,
      )) === "Lock"
    )
      break;
    await sleep(50);
  }
  // Then B saves; it either waits for A (right) or closes a deadlock (wrong: one save is lost).
  const bIns = b.send(addInvoice(j3, 500)).catch((e) => (bErr = e));
  await aIns;
  await a.send(aErr ? "rollback;" : "commit;").catch(() => null);
  await bIns;
  await b.send(bErr ? "rollback;" : "commit;").catch(() => null);
  check(
    !aErr && !bErr,
    "both invoice saves succeed (no deadlock)",
    `${aErr?.message ?? ""} ${bErr?.message ?? ""}`,
  );
  const after3 = await lines(j3);
  check(after3 === "earning 200.00 approved", "and the job earns 10% of 2,000", after3);

  // PR 27 review S2 (Phase 2 acceptance 9.4): a dispute filed while the same line is being settled,
  // in both orders. The dispute rule reads the line with a share lock, so the second save waits
  // for the first and then sees it: never a settled line with an open dispute.
  const disputeSql = (lineId) =>
    `insert into public.incentive_disputes (tenant_id, branch_id, line_id, staff_id, reason, old_amount, request_key)
     select tenant_id, branch_id, id, staff_id, 'Race dispute', amount, gen_random_uuid()
     from public.incentive_lines where id = '${lineId}';`;
  const settleSql = (lineId) =>
    `update public.incentive_lines set status = 'settled', settled_at = now(),
       settled_by = 'd1c00000-0000-4000-8000-000000000004' where id = '${lineId}';`;
  const openOnSettled = () =>
    one(`select count(*) from public.incentive_disputes d join public.incentive_lines l on l.id = d.line_id
         where d.status = 'open' and l.status = 'settled';`);
  const bPid = await b.send("select pg_backend_pid();");

  // Settle first, dispute meanwhile: the dispute waits, then is refused (the line is settled).
  const l4 = await one(
    `select id from public.incentive_lines where job_id = '${j3}' and status = 'approved';`,
  );
  await a.send("begin;");
  await a.send(settleSql(l4));
  let bErr4 = null;
  const b4 = b.send(disputeSql(l4)).catch((e) => (bErr4 = e));
  const blocked4 = await waitsOnLock(bPid);
  await a.send("commit;");
  await b4;
  check(blocked4, "a dispute filed while the line is being settled waits for the settle");
  check(
    /Only a pending or approved line can be disputed/.test(bErr4?.message ?? ""),
    "and is then refused, because the line is settled",
    bErr4?.message ?? "the dispute was accepted",
  );

  // Dispute first, settle meanwhile: the settle waits, then is refused (the line is disputed).
  const l5 = await one(
    `select id from public.incentive_lines where job_id = '${j1}' and line_kind = 'correction' and status = 'approved';`,
  );
  await a.send("begin;");
  await a.send(disputeSql(l5));
  let bErr5 = null;
  const b5 = b.send(settleSql(l5)).catch((e) => (bErr5 = e));
  const blocked5 = await waitsOnLock(bPid);
  await a.send("commit;");
  await b5;
  check(blocked5, "a settle made while a dispute is being filed waits for the dispute");
  check(
    /This line is disputed/.test(bErr5?.message ?? ""),
    "and is then refused, because the line is disputed",
    bErr5?.message ?? "the settle went through",
  );
  const bad = await openOnSettled();
  check(bad === "0", "no settled line has an open dispute", bad);
} catch (e) {
  failed += 1;
  console.log(`not ok - ${e.message}`);
} finally {
  main.close();
  a.close();
  b.close();
}

console.log(`\n${n} race checks; ${failed} failed.`);
process.exit(failed ? 1 : 0);
