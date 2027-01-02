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

  // Phase 2 step 5, Pay Later (DL-709). Every Pay Later change locks the customer's wallet row
  // first, so two changes to one customer's balance run one after the other and the second one
  // sees the first: never over the limit, never below zero.
  const reception = await session("d1c00000-0000-4000-8000-000000000003");
  const owner = await session("d1c00000-0000-4000-8000-000000000001");
  const cust1 = "d1d00000-0000-4000-8000-000000000001";
  const cust2 = "d1d00000-0000-4000-8000-000000000002";
  const cust3 = "d1d00000-0000-4000-8000-000000000003";
  const tenantA = "d1000000-0000-4000-8000-000000000000";
  const plMode = await one(
    `select id from public.payment_modes where tenant_id = '${tenantA}' and base_key = 'pay_later';`,
  );
  const cashMode = await one(
    `select id from public.payment_modes where tenant_id = '${tenantA}' and base_key = 'cash';`,
  );
  const balance = (cust) =>
    one(
      `select coalesce((select pay_later_balance_amount::text from public.wallets where customer_id = '${cust}'), 'none');`,
    );
  const key = () => crypto.randomUUID();
  const moneyDoor = (sessionId, action, args) =>
    `select public.money_action('${sessionId}'::uuid, '198.51.100.9'::inet, '${action}', '${JSON.stringify(args)}'::jsonb) is not null;`;
  const plDoor = (sessionId, action, args) =>
    `select public.pay_later_action('${sessionId}'::uuid, '198.51.100.9'::inet, '${action}', '${JSON.stringify(args)}'::jsonb) is not null;`;
  const jobsDoor = (sessionId, action, args) =>
    `select public.jobs_action('${sessionId}'::uuid, '198.51.100.9'::inet, '${action}', '${JSON.stringify(args)}'::jsonb) is not null;`;
  const settlement = (cust, amount) =>
    plDoor(manager, "record_settlement", {
      customer_id: cust,
      branch_id: "d1b00000-0000-4000-8000-000000000001",
      payment_mode_id: cashMode,
      amount,
      request_key: key(),
    });

  /** A runs `aSql` and holds it open; B runs `bSql` meanwhile; A commits; B's error (or null). */
  async function hold(aSql, bSql) {
    const bPid = await b.send("select pg_backend_pid();");
    await a.send("begin;");
    await a.send("select set_config('role', 'service_role', true);");
    await a.send(aSql);
    let bErr = null;
    await b.send("select set_config('role', 'service_role', false);");
    const bDone = b.send(bSql).catch((e) => (bErr = e));
    const blocked = await waitsOnLock(bPid);
    await a.send("commit;");
    await bDone;
    await b.send("reset role;");
    return { blocked, bErr };
  }

  // Race 6: two Pay Later finals of 800 for one customer with a limit of 1,000.
  const pj1 = await jobId("PR-950001");
  const pj2 = await jobId("PR-950002");
  const final = (job) =>
    moneyDoor(reception, "record_payment", {
      job_id: job,
      kind: "final",
      amount: "800",
      payment_mode_id: plMode,
      request_key: key(),
    });
  const r6 = await hold(final(pj1), final(pj2));
  check(r6.blocked, "a second Pay Later final for the same customer waits for the first");
  check(
    /pay_later_over_limit/.test(r6.bErr?.message ?? ""),
    "and is then refused: 800 + 800 is over the limit of 1,000",
    r6.bErr?.message ?? "the second final was accepted",
  );
  const bal6 = await balance(cust2);
  check(bal6 === "800.00", "the customer owes 800, never 1,600", bal6);

  // Race 7: a settlement of 500 and a write-off of 500 for a customer who owes 500.
  const r7 = await hold(
    settlement(cust3, "500"),
    plDoor(owner, "write_off", {
      customer_id: cust3,
      amount: "500",
      reason: "Race write-off",
      request_key: key(),
    }),
  );
  check(r7.blocked, "a write-off made while a settlement is being saved waits for it");
  check(
    /nothing_owed|more_than_owed/.test(r7.bErr?.message ?? ""),
    "and is then refused, because nothing is owed any more",
    r7.bErr?.message ?? "the write-off was accepted",
  );
  const bal7 = await balance(cust3);
  check(bal7 === "0.00", "the customer owes 0, never -500", bal7);

  // Race 8: the customer owes 700 (100 from the fixtures, 600 on an open job) and settles all of it
  // while that open job is cancelled. The cancel then finds nothing owed and reverses nothing.
  const pj4 = await jobId("PR-950004");
  const bal8a = await balance(cust1);
  check(bal8a === "700.00", "race 8 starts with the customer owing 700", bal8a);
  const r8 = await hold(
    settlement(cust1, "700"),
    jobsDoor(manager, "cancel_job", {
      job_id: pj4,
      reason: "customer_cancelled",
      reason_text: "Race cancel",
    }),
  );
  check(r8.blocked, "a cancel made while a settlement is being saved waits for it");
  check(!r8.bErr, "the cancel itself goes through", r8.bErr?.message ?? "");
  const bal8 = await balance(cust1);
  check(bal8 === "0.00", "the customer owes 0: the cancel reverses nothing already paid", bal8);
  const rev8 = await one(
    `select count(*) from public.wallet_entries e join public.wallets w on w.id = e.wallet_id
     where w.customer_id = '${cust1}' and e.entry_kind = 'cancel_reversal';`,
  );
  check(rev8 === "0", "no reversal entry is written for money already settled", rev8);
  const neg = await one("select count(*) from public.wallets where pay_later_balance_amount < 0;");
  check(neg === "0", "no wallet is below zero", neg);

  // DL-5710: the settlement of 500 from race 7 is corrected down by 400 twice in the same moment.
  // The second correction must read what is left after the first one, not before it.
  const paidOff = await one(
    `select p.id from public.payments p join public.wallet_entries e on e.payment_id = p.id
     where p.kind = 'pay_later_settlement' and e.customer_id = '${cust3}' and p.amount = 500;`,
  );
  const less = () =>
    moneyDoor(manager, "correct_payment", {
      payment_id: paidOff,
      direction: "minus",
      amount: "400",
      reason: "Race correction",
      request_key: key(),
    });
  const rFix = await hold(less(), less());
  check(rFix.blocked, "a second correction of the same settlement waits for the first");
  check(
    /correction_too_large/.test(rFix.bErr?.message ?? ""),
    "and is then refused: only 100 of the 500 is left",
    rFix.bErr?.message ?? "the second correction was accepted",
  );
  const balFix = await balance(cust3);
  check(balFix === "400.00", "the customer owes 400 again, never 800", balFix);

  // Phase 2 section 8, driver pay (review S2 of PR 47). The payout line of a bill is made under a
  // per-bill lock, and every tip sync locks the bill's payout lines, so two saves on one bill run
  // one after the other.
  const dpLines = (num) =>
    one(
      `select count(*) from public.driver_payouts d join public.jobs j on coalesce(j.trip_id, j.id) = coalesce(d.trip_id, d.job_id)
       where j.job_number = '${num}' and d.line_kind = 'payout';`,
    );
  // Written straight into the table, so by the owner: the server key opens no table (DL-5945).
  const dispatchSql = (num) =>
    `reset role; update public.jobs set dispatched_at = now(), dispatched_by = '${"d1c00000-0000-4000-8000-000000000002"}' where job_number = '${num}';`;

  // Race 9: two jobs of one trip dispatched at the same moment make one line.
  const r9 = await hold(dispatchSql("RD-960001"), dispatchSql("RD-960002"));
  check(r9.blocked, "dispatching the second job of a trip waits for the first job's line");
  check(!r9.bErr, "and then goes through", r9.bErr?.message ?? "");
  const n9 = await dpLines("RD-960001");
  check(n9 === "1", "the trip has one payout line, not two", n9);

  // Race 10: a tip recorded while the line is being approved lands as a correction, never lost.
  const dj3 = await jobId("RD-960003");
  const dl3 = await one(
    `select id from public.driver_payouts where job_id = '${dj3}' and line_kind = 'payout';`,
  );
  const upiMode = await one(
    `select id from public.payment_modes where tenant_id = '${tenantA}' and base_key = 'upi';`,
  );
  const dpDoor = (sessionId, action, args) =>
    `select public.driver_pay_action('${sessionId}'::uuid, '198.51.100.9'::inet, '${action}', '${JSON.stringify(args)}'::jsonb) is not null;`;
  const r10 = await hold(
    dpDoor(cashier, "approve", { payout_ids: [dl3] }),
    dpDoor(reception, "record_tip", {
      job_id: dj3,
      payment_mode_id: upiMode,
      amount: "25",
      request_key: key(),
    }),
  );
  check(r10.blocked, "a tip recorded while the line is being approved waits for the approval");
  check(!r10.bErr, "and is then saved", r10.bErr?.message ?? "");
  const t10 = await one(
    `select (select status from public.driver_payouts where id = '${dl3}') || ' ' ||
            (select tip_amount from public.driver_payouts where id = '${dl3}') || ' ' ||
            coalesce((select sum(calculated_amount) from public.driver_payouts
                      where corrects_payout_id = '${dl3}' and calculation ->> 'kind' = 'tip'), 0);`,
  );
  check(
    t10 === "approved 0.00 25.00",
    "the approved line keeps its amount and the tip reaches the driver as a correction",
    t10,
  );

  // Delivery payment modes (review S3 of PR 51). "Collect payment and complete" locks the job row
  // first, so two saves of one job run one after the other and the money is taken once.
  const paid = (job) =>
    one(
      `select count(*) || ' ' || coalesce(sum(amount), 0) from public.payments
       where job_id = '${job}' and kind = 'final';`,
    );
  const collectSql = (sessionId, job, requestKey) =>
    moneyDoor(sessionId, "complete_and_collect", {
      job_id: job,
      expected_balance: "500",
      payments: [{ payment_mode_id: cashMode, amount: "500" }],
      request_key: requestKey,
    });

  // Race 11: the manager and the cashier both collect 500 and complete the same job.
  const tj1 = await jobId("PT-970001");
  const r11 = await hold(collectSql(manager, tj1, key()), collectSql(cashier, tj1, key()));
  check(r11.blocked, "a second collect-and-complete of the same job waits for the first");
  check(
    /job_ended|due_changed/.test(r11.bErr?.message ?? ""),
    "and is then refused, because the job is completed",
    r11.bErr?.message ?? "the second save was accepted",
  );
  const p11 = await paid(tj1);
  check(p11 === "1 500.00", "the job has one final payment of 500, never two", p11);

  // Race 12: the same save sent twice with one key (a double tap) returns the first result.
  const tj2 = await jobId("PT-970002");
  const k12 = key();
  const r12 = await hold(collectSql(manager, tj2, k12), collectSql(manager, tj2, k12));
  check(r12.blocked, "a repeated save waits for the first one");
  check(!r12.bErr, "and is then answered as a repeat, not refused", r12.bErr?.message ?? "");
  const p12 = await paid(tj2);
  check(p12 === "1 500.00", "the job has one final payment of 500, never two", p12);

  // Phase 3 SMS (review S5 of PR 57). Every message takes its credits under a lock on the company's
  // SMS row, and every code request under a lock on the number, so two at once run one after the other.
  const tenantB = "e2000000-0000-4000-8000-000000000000";
  const smsBalance = (t) =>
    one(`select balance_credits from public.sms_settings where tenant_id = '${t}';`);
  const queueSms = (t, mobile, requestKey) =>
    `select app.sms_queue('${t}', 'otp_points_redeem', '${mobile}', array['123456'], '${requestKey}', 1) is not null;`;
  const startCode = (t, mobile, requestKey) =>
    `select app.sms_otp_start('${t}', 'points_redeem', '${mobile}', '${requestKey}') is not null;`;

  // Race 13: two messages at the same moment when the company has one credit left.
  const b13 = await smsBalance(tenantB);
  check(b13 === "1", "race 13 starts with one credit left", b13);
  const r13 = await hold(
    queueSms(tenantB, "9800000013", key()),
    queueSms(tenantB, "9800000014", key()),
  );
  check(r13.blocked, "a second message at the last credit waits for the first");
  check(
    /sms_no_credits/.test(r13.bErr?.message ?? ""),
    "and is then refused: no credits",
    r13.bErr?.message ?? "the second message was accepted",
  );
  const after13 = await smsBalance(tenantB);
  check(after13 === "0", "the balance is 0, never below", after13);
  const n13 = await one(
    `select count(*) from public.sms_log where tenant_id = '${tenantB}' and to_mobile in ('+919800000013', '+919800000014');`,
  );
  check(n13 === "1", "one message is queued, nothing is left behind", n13);

  // Race 14: the same message sent twice with one request key (a double click).
  const k14 = key();
  const before14 = await smsBalance(tenantA);
  const r14 = await hold(
    queueSms(tenantA, "9800000015", k14),
    queueSms(tenantA, "9800000015", k14),
  );
  check(r14.blocked, "a repeated message waits for the first one");
  check(!r14.bErr, "and is then answered as a repeat, not refused", r14.bErr?.message ?? "");
  const n14 = await one(`select count(*) from public.sms_log where request_key = '${k14}';`);
  check(n14 === "1", "one message, not two", n14);
  const after14 = await smsBalance(tenantA);
  check(
    Number(before14) - Number(after14) === 1,
    "one credit taken, not two",
    `${before14} -> ${after14}`,
  );

  // Race 15: two codes asked for the same number at the same moment.
  const r15 = await hold(
    startCode(tenantA, "9800000016", key()),
    startCode(tenantA, "9800000016", key()),
  );
  check(r15.blocked, "a second code for the same number waits for the first");
  check(
    /otp_wait/.test(r15.bErr?.message ?? ""),
    "and is then refused: wait 30 seconds",
    r15.bErr?.message ?? "the second code was accepted",
  );
  const n15 = await one(`select count(*) from public.sms_otps where mobile = '+919800000016';`);
  check(n15 === "1", "one code is made, not two", n15);

  // Loyalty points (review B1 of PR 65). "Use points" takes the customer's points lock before its
  // repeat check, so a double tap waits for the first and is answered as a repeat.
  const ptCustomer = "d1d00000-0000-4000-8000-000000000098";
  const ptDoor = (sessionId, action, args) =>
    `select public.points_action('${sessionId}'::uuid, '198.51.100.9'::inet, '${action}', '${JSON.stringify(args)}'::jsonb) is not null;`;
  const spendSql = (job, points, requestKey) =>
    ptDoor(manager, "redeem", { job_id: job, points, request_key: requestKey, no_sms: "true" });
  const ptBalance = () => one(`select app.points_balance('${tenantA}', '${ptCustomer}')::text;`);

  // Race 16: the same "use 30 points" sent twice with one key (a double tap).
  const sj1 = await jobId("PS-980001");
  const k16 = key();
  const r16 = await hold(spendSql(sj1, "30", k16), spendSql(sj1, "30", k16));
  check(r16.blocked, "a repeated use of points waits for the first one");
  check(!r16.bErr, "and is then answered as a repeat, not refused", r16.bErr?.message ?? "");
  const lines16 = await one(
    `select count(*) || ' ' || coalesce(sum(amount), 0) from public.payments where job_id = '${sj1}' and kind = 'final';`,
  );
  check(lines16 === "1 30.00", "the job has one points line of 30", lines16);
  const bal16 = await ptBalance();
  check(bal16 === "100.00", "and 30 points are taken, never 60", bal16);

  // Race 17: two uses of 60 points at once for a customer with 100.
  const r17 = await hold(
    spendSql(await jobId("PS-980002"), "60", key()),
    spendSql(await jobId("PS-980003"), "60", key()),
  );
  check(r17.blocked, "a second use of points for the same customer waits for the first");
  check(
    /points_not_enough/.test(r17.bErr?.message ?? ""),
    "and is then refused: 60 + 60 is more than 100",
    r17.bErr?.message ?? "the second use was accepted",
  );
  const bal17 = await ptBalance();
  check(bal17 === "40.00", "the customer has 40 left, never below zero", bal17);
  // Phase 3 step 4: two applies of a 300-off voucher with a budget of 500, at the same moment. The
  // voucher's row is locked by the first, so the second waits, sees 300 given and is refused.
  const vouchersDoor = (sessionId, action, args) =>
    `select public.vouchers_action('${sessionId}'::uuid, '198.51.100.9'::inet, '${action}', '${JSON.stringify(args)}'::jsonb) is not null;`;
  const raceVoucher = await one(`select id from public.vouchers where name = 'Race voucher';`);
  const applyOn = async (num) =>
    vouchersDoor(manager, "apply", {
      job_id: await jobId(num),
      voucher_id: raceVoucher,
      bill_amount: "1000",
      request_key: key(),
    });
  const rVoucher = await hold(await applyOn("IV-790011"), await applyOn("IV-790012"));
  check(rVoucher.blocked, "a second voucher apply waits for the first on the same voucher");
  check(
    /voucher_budget_used_up/.test(rVoucher.bErr?.message ?? "") ||
      /voucher_budget_used_up/.test(rVoucher.bErr?.hint ?? ""),
    "and is refused: 300 + 300 is over the budget of 500",
    rVoucher.bErr?.message ?? "no error",
  );
  const givenV = await one(
    `select coalesce(sum(discount_amount), 0)::text from public.voucher_uses where voucher_id = '${raceVoucher}';`,
  );
  check(givenV === "300.00", "the voucher has given 300, never 600", givenV);

  // Phase 3 step 5 (review S1 of PR 84): two desks pay 800 each from a 1,000 prepaid balance at the
  // same moment. The customer's wallet row is locked by the first, so the second waits, then sees
  // 200 left and is refused.
  const prepaidCustomer = "d1d00000-0000-4000-8000-000000000097";
  const prepaidMode = await one(
    `select id from public.payment_modes where tenant_id = '${tenantA}' and base_key = 'prepaid_balance';`,
  );
  const prepaidFinal = async (num) =>
    moneyDoor(reception, "record_payment", {
      job_id: await jobId(num),
      kind: "final",
      amount: "800",
      payment_mode_id: prepaidMode,
      request_key: key(),
    });
  const rPrepaid = await hold(await prepaidFinal("PP-970001"), await prepaidFinal("PP-970002"));
  check(rPrepaid.blocked, "a second prepaid payment for the same customer waits for the first");
  check(
    /prepaid_not_enough/.test(rPrepaid.bErr?.message ?? "") ||
      /prepaid_not_enough/.test(rPrepaid.bErr?.hint ?? ""),
    "and is refused: 800 + 800 is more than 1,000",
    rPrepaid.bErr?.message ?? "no error",
  );
  const prepaidLeft = await one(
    `select prepaid_balance_amount::text from public.wallets where customer_id = '${prepaidCustomer}';`,
  );
  check(prepaidLeft === "200.00", "the customer has 200 left, never below zero", prepaidLeft);

  // B1 of PR 57: a wrong try is counted for good. The server checks the code in its own call (it
  // commits), then the step's door runs in another transaction and is undone. Eight rounds: the code
  // dies after 5 wrong tries and even the right code is then refused.
  const started = JSON.parse(
    await one(
      `select app.sms_otp_start('${tenantA}', 'points_redeem', '9800000017', '${key()}')::text;`,
    ),
  );
  const rightCode = /([0-9]{6})/.exec(started.text)[1];
  const wrongCode = rightCode === "111111" ? "222222" : "111111";
  const verify = (code) =>
    one(
      `select public.sms_otp_verify('${tenantA}', '${started.otp_id}', 'points_redeem', '${code}');`,
    );
  for (let i = 0; i < 8; i += 1) {
    await verify(wrongCode);
    await a.send("begin;");
    await a
      .send(`select app.sms_otp_consume('${tenantA}', '${started.otp_id}', 'points_redeem');`)
      .catch(() => null);
    await a.send("rollback;");
  }
  const tries = await one(`select tries from public.sms_otps where id = '${started.otp_id}';`);
  check(tries === "5", "eight wrong tries with the door undone each time still count: 5", tries);
  const last = await verify(rightCode);
  check(last === "too_many_tries", "and the right code is refused after that", last);
  // Phase 3 section 8: free delivery, urgent surcharge and late compensation.
  const offersDoor = (sessionId, action, args) =>
    `select public.offers_action('${sessionId}'::uuid, '198.51.100.9'::inet, '${action}', '${JSON.stringify(args)}'::jsonb) is not null;`;
  const manager2 = await session("d1c00000-0000-4000-8000-000000000002");

  // Race 30: two approvers press Approve on the same late-delivery compensation at once.
  const oj30 = await jobId("DO-990001");
  const comp30 = await one(`select id from public.compensations where job_id = '${oj30}';`);
  check(/^[0-9a-f-]{36}$/.test(comp30), "race 30 starts with a compensation waiting", comp30);
  const r30 = await hold(
    offersDoor(manager2, "approve_compensation", { compensation_id: comp30 }),
    offersDoor(owner, "approve_compensation", { compensation_id: comp30 }),
  );
  check(r30.blocked, "a second approval of the same compensation waits for the first");
  check(
    /already_decided/.test(r30.bErr?.message ?? ""),
    "and is then refused: already decided",
    r30.bErr?.message ?? "the second approval was accepted",
  );
  const p30 = await one(
    `select count(*) || ' ' || coalesce(sum(points), 0) from public.point_entries
     where request_key = md5('compensation:' || '${comp30}')::uuid;`,
  );
  check(p30 === "1 20.00", "the customer gets one batch of 20 points, never two", p30);

  // Race 31: two people mark the same job urgent at once, each with their own request key.
  const oj31 = await jobId("DO-990002");
  const urgent = (sessionId) =>
    offersDoor(sessionId, "set_urgent", { job_id: oj31, is_urgent: true, request_key: key() });
  const r31 = await hold(urgent(reception), urgent(owner));
  check(r31.blocked, "a second Urgent on the same job waits for the first");
  check(!r31.bErr, "and is then answered as no change", r31.bErr?.message ?? "");
  const s31 = await one(
    `select count(*) || ' ' || sum(amount) from public.urgent_surcharges where job_id = '${oj31}';`,
  );
  check(s31 === "1 50.00", "one surcharge of 50 on the job, never two", s31);
  const t31 = await one(
    `select t.grand_total_amount from app.money_bill_totals('${tenantA}', '${oj31}') t;`,
  );
  check(t31 === "50.00", "the bill adds 50 once", t31);

  // Race 32: free delivery is given to customer 2 while reception charges a fee on their delivery.
  const oj32 = await jobId("DO-990003");
  const r32 = await hold(
    offersDoor(owner, "add_free_delivery", {
      customer_id: cust2,
      workspace_ids: ["d1a00000-0000-4000-8000-000000000001"],
      ends_at: null,
      reason: "Regular customer",
      request_key: key(),
    }),
    moneyDoor(reception, "set_delivery_fee", {
      job_id: oj32,
      is_customer_paying: true,
      amount: "40",
      request_key: key(),
    }),
  );
  check(r32.blocked, "a delivery fee charged while free delivery is being given waits for it");
  check(
    /free_delivery_active/.test(r32.bErr?.message ?? ""),
    "and is then refused: free delivery covers the job",
    r32.bErr?.message ?? "the fee was charged",
  );
  const f32 = await one(
    `select count(*) from public.delivery_fees where job_id = '${oj32}' and is_customer_paying;`,
  );
  check(f32 === "0", "no fee is charged on a job with free delivery", f32);

  // Phase 3 step 9 (card TC-P3M9-05): the booking link. A request takes a lock on the customer's
  // number, then one on the slot, so two at once run one after the other.
  const link = await one(
    `select 'fixture-link-' || substr(md5(tenant_id::text), 1, 12) from public.booking_links where tenant_id = '${tenantA}';`,
  );
  const linkWs = await one(
    `select workspace_ids[1] from public.booking_links where tenant_id = '${tenantA}';`,
  );
  const dayAhead = (n) => one(`select (app.tenant_today('${tenantA}') + ${n})::text;`);
  const signIn = async (mobile, ip) => {
    const sent = JSON.parse(
      await one(
        `select public.booking_send_code('${link}', '${ip}', '${mobile}', '${key()}')::text;`,
      ),
    );
    const code = /([0-9]{6})/.exec(sent.text ?? "")?.[1];
    const ok = await one(
      `select public.booking_verify('${link}', '${ip}', '${sent.otp_id}', '${code}') ->> 'state';`,
    );
    if (ok !== "ok") throw new Error(`booking sign-in for ${mobile}: ${sent.state} / ${ok}`);
    return one(
      `select public.booking_open_session('${link}', '${ip}', '${sent.otp_id}') ->> 'token';`,
    );
  };
  const slotsOn = async (token, day) =>
    JSON.parse(
      await one(
        `select (public.booking_slots('${token}', '${linkWs}', '${day}') -> 'slots')::text;`,
      ),
    ).map((x) => x.starts_at);
  const submit = (token, req) =>
    `select public.booking_submit('${token}', '203.0.113.60'::inet, '${JSON.stringify(req)}'::jsonb) ->> 'state';`;
  const request = (day, slot, name, requestKey = key()) => ({
    request_key: requestKey,
    workspace_id: linkWs,
    requested_on: day,
    slot_starts_at: slot,
    name,
    new_address: { address_text: "7 Race Road", pin_code: "682001" },
  });
  /** Like hold(), but returns B's answer: the booking door answers with a state, not an error. */
  async function holdOut(aSql, bSql) {
    const bPid = await b.send("select pg_backend_pid();");
    await a.send("begin;");
    await a.send("select set_config('role', 'service_role', true);");
    const aOut = (await a.send(aSql)).split("\n").pop();
    await b.send("select set_config('role', 'service_role', false);");
    const bDone = b.send(bSql);
    const blocked = await waitsOnLock(bPid);
    await a.send("commit;");
    const bOut = (await bDone).split("\n").pop();
    await b.send("reset role;");
    return { blocked, aOut, bOut };
  }
  const day1 = await dayAhead(1);
  const day2 = await dayAhead(2);
  const day3 = await dayAhead(3);

  // Race 16: two customers ask for the last place in one slot at the same moment.
  const bt16a = await signIn("9877000016", "203.0.113.161");
  const bt16b = await signIn("9877000017", "203.0.113.162");
  const slot16 = (await slotsOn(bt16a, day1))[0];
  const br16 = await holdOut(
    submit(bt16a, request(day1, slot16, "Race One")),
    submit(bt16b, request(day1, slot16, "Race Two")),
  );
  check(br16.blocked, "a second request for the same slot waits for the first");
  check(
    br16.aOut === "thanks" && br16.bOut === "slot_full",
    "one is booked, the other is told the slot was just taken",
    `${br16.aOut} / ${br16.bOut}`,
  );
  const n16 = await one(
    `select count(*) from public.appointment_slots where tenant_id = '${tenantA}' and slot_starts_at = '${slot16}' and released_at is null;`,
  );
  check(n16 === "1", "the slot holds one job, not two", n16);
  const j16 = await one(
    `select count(*) from public.jobs j join public.customers c on c.id = j.customer_id where c.tenant_id = '${tenantA}' and c.mobile like '%9877000017';`,
  );
  check(j16 === "0", "and the refused request left no job behind", j16);

  // Race 17: the third and fourth request of the day for one mobile at the same moment (3 a day).
  const bt17 = await signIn("9877000018", "203.0.113.171");
  const slots17 = await slotsOn(bt17, day2);
  for (const [i, s] of slots17.slice(0, 2).entries()) {
    const st = await one(submit(bt17, request(day2, s, "Race Three")));
    check(st === "thanks", `race 17 set-up request ${i + 1} is accepted`, st);
  }
  const slot17b = (await slotsOn(bt17, day3))[0];
  const br17 = await holdOut(
    submit(bt17, request(day2, slots17[2], "Race Three")),
    submit(bt17, request(day3, slot17b, "Race Three")),
  );
  check(br17.blocked, "a second request from the same mobile waits for the first");
  check(
    br17.aOut === "thanks" && br17.bOut === "limit_reached",
    "the third is accepted and the fourth refused: 3 per mobile per day",
    `${br17.aOut} / ${br17.bOut}`,
  );
  const n17 = await one(
    `select count(*) from public.jobs j join public.customers c on c.id = j.customer_id where c.tenant_id = '${tenantA}' and c.mobile like '%9877000018';`,
  );
  check(n17 === "3", "three jobs for that mobile, never four", n17);

  // Race 18: a double tap sends the same request twice at the same moment.
  const bt18 = await signIn("9877000019", "203.0.113.181");
  const slot18 = (await slotsOn(bt18, day3))[0];
  const bk18 = key();
  const br18 = await holdOut(
    submit(bt18, request(day3, slot18, "Race Four", bk18)),
    submit(bt18, request(day3, slot18, "Race Four", bk18)),
  );
  check(br18.blocked, "the repeated request waits for the first");
  check(
    br18.aOut === "thanks" && br18.bOut === "thanks",
    "both answers say thank you (the second is the same request)",
    `${br18.aOut} / ${br18.bOut}`,
  );
  const bn18 = await one(
    `select count(*) from public.jobs j join public.customers c on c.id = j.customer_id where c.tenant_id = '${tenantA}' and c.mobile like '%9877000019';`,
  );
  check(bn18 === "1", "one job, not two", bn18);

  // Offline mode (Phase 3 step 15). A phone sends each change with its own id; the door takes a
  // lock on that id, so two copies arriving together are answered once; a payment also carries the
  // id as its one-time key, and two different payments on one bill wait for each other.
  const field2 = await session("d1c00000-0000-4000-8000-000000000007");
  const cashModeA = await one(
    `select id from public.payment_modes where tenant_id = '${tenantA}' and base_key = 'cash';`,
  );
  const offlinePay = (job, changeId, amount) =>
    `select public.offline_action('${field2}'::uuid, '198.51.100.9'::inet, 'sync', '${JSON.stringify(
      {
        client_change_id: changeId,
        owner_staff_id: "d1c00000-0000-4000-8000-000000000007",
        kind: "payment",
        job_id: job,
        changed_offline_at: new Date(Date.now() - 60000).toISOString(),
        payment_kind: "final",
        amount,
        payment_mode_id: cashModeA,
      },
    )}'::jsonb)::text;`;
  const offlinePaid = (job) =>
    one(
      `select count(*) || ' ' || coalesce(sum(amount), 0) from public.payments where job_id = '${job}';`,
    );

  // Race 18: the same offline payment arrives twice at the same moment.
  const oj1 = await jobId("OF-980001");
  const k18 = key();
  const r18 = await hold(offlinePay(oj1, k18, "400"), offlinePay(oj1, k18, "400"));
  check(r18.blocked, "a second copy of one offline change waits for the first");
  check(!r18.bErr, "and is then answered from the first's receipt", r18.bErr?.message ?? "");
  const p18 = await offlinePaid(oj1);
  check(p18 === "1 400.00", "one payment of 400, never two", p18);
  const n18 = await one(
    `select count(*) from public.offline_changes where client_change_id = '${k18}';`,
  );
  check(n18 === "1", "one receipt", n18);

  // Race 19: two different offline payments of 700 on a bill of 1,000 arrive together.
  const oj2 = await jobId("OF-980002");
  const r19 = await hold(offlinePay(oj2, key(), "700"), offlinePay(oj2, key(), "700"));
  check(r19.blocked, "a second offline payment on the same bill waits for the first");
  check(!r19.bErr, "and is answered, not lost", r19.bErr?.message ?? "");
  const p19 = await offlinePaid(oj2);
  check(p19 === "1 700.00", "700 is recorded once, never 1,400 on a bill of 1,000", p19);
  const c19 = await one(
    `select count(*) from public.offline_conflicts where job_id = '${oj2}' and change_kind = 'payment';`,
  );
  check(c19 === "1", "the refused 700 is kept in the conflict log for the manager", c19);
  // DL-1300 to DL-1306: the every-minute background runs never deadlock with a person's save.
  // The CI deadlock (fixtures line 480): the reminder run locked a pending lead, then waited on a
  // staff row the other transaction held; that transaction then pointed a new row at the lead.
  // Two fresh pending leads, entered a minute ago in a workspace that reminds every 120 minutes,
  // so the real every-minute runs leave them alone; the checks call the runs with a later time.
  const cronLead = async (num) =>
    one(`insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, address_id,
           is_at_customer_home, order_source, requested_on, needs_text, is_pending_lead, stage_id, first_entry_by,
           created_by, created_at)
         select tenant_id, branch_id, workspace_id, '${num}', customer_id, address_id, is_at_customer_home, order_source,
           current_date, 'Race check lead', true, null, first_entry_by, created_by, now() - interval '1 minute'
         from public.jobs where job_number = 'PD-900001' returning id;`);
  await one(`update public.workspaces set is_pending_leads_on = true, is_pending_reminder_on = true,
               pending_reminder_minutes = 120 where id = 'd1a00000-0000-4000-8000-000000000001';`);
  const lead16 = await cronLead("RC-000016");
  const watcher = await one(
    `select w from app.job_queue_watchers('${tenantA}', 'd1b00000-0000-4000-8000-000000000001') w order by 1 limit 1;`,
  );
  check(
    /^[0-9a-f-]{36}$/.test(watcher),
    "race 16 has a queue watcher for the lead's branch",
    watcher,
  );
  const reminders = (job) =>
    one(`select count(*) from public.notifications where record_id = '${job}'
         and event_key = 'jobs.pending_lead_reminder';`);

  // Race 16: A holds the watcher's staff row (as the fixtures did) and the reminder run starts in B.
  // A then points new rows at the branch's pending leads (key share), as the fixtures' incentive
  // line did. Before DL-1301 the run held one of those leads with FOR UPDATE while it waited for A:
  // a deadlock. Now A never waits, and the run gives up on each busy lead without holding it.
  const pendingOfBranch = `select 1 from public.jobs where tenant_id = '${tenantA}'
    and branch_id = 'd1b00000-0000-4000-8000-000000000001' and is_pending_lead and cancelled_at is null for key share;`;
  const bPid16 = await b.send("select pg_backend_pid();");
  await a.send("begin;");
  await a.send(`select 1 from public.staff_profiles where id = '${watcher}' for update;`);
  await b.send("begin;");
  let bErr16 = null;
  const bRun16 = b
    .send("select app.run_pending_lead_reminders(now() + interval '3 hours');")
    .catch((e) => (bErr16 = e));
  await waitsOnLock(bPid16); // the run reaches the watcher's row
  let aErr16 = null;
  const t16 = Date.now();
  await a.send(pendingOfBranch).catch((e) => (aErr16 = e));
  const waited16 = Date.now() - t16;
  check(
    !aErr16,
    "a save pointing at the pending leads is never chosen to fail",
    aErr16?.message ?? "",
  );
  check(waited16 < 300, "and it does not wait for the run", `${waited16} ms`);
  await bRun16; // the run finishes while A still holds the watcher's row
  await b.send(bErr16 ? "rollback;" : "commit;");
  check(!bErr16, "the run itself finishes without an error", bErr16?.message ?? "");
  check(
    (await reminders(lead16)) === "0",
    "the run left the busy lead for later (nothing half-sent)",
    await reminders(lead16),
  );
  await a.send(aErr16 ? "rollback;" : "commit;");
  const next16 = await one(
    "select app.run_pending_lead_reminders(now() + interval '3 hours') > 0;",
  );
  check(next16 === "t", "the next run reminds it", next16);
  check(
    Number(await reminders(lead16)) >= 1,
    "so the lead is reminded, not lost",
    await reminders(lead16),
  );

  // Race 17: the daily auto-cancel while a person's open save points a new row at the lead. The
  // run's job lock no longer clashes with that (before DL-1301 it was skipped that minute and cancelled a minute later).
  const lead17 = await cronLead("RC-000017");
  await a.send("begin;");
  await a.send(`select 1 from public.jobs where id = '${lead17}' for key share;`);
  const t17 = Date.now();
  let err17 = null;
  await main
    .send("select app.run_pending_lead_auto_cancel(now() + interval '2 days');")
    .catch((e) => (err17 = e));
  const waited17 = Date.now() - t17;
  await a.send("commit;");
  check(!err17, "the auto-cancel runs without an error", err17?.message ?? "");
  check(waited17 < 300, "and does not wait for the open save", `${waited17} ms`);
  const c17 = await one(
    `select coalesce(cancel_reason, 'not cancelled') from public.jobs where id = '${lead17}';`,
  );
  check(c17 === "pending_not_confirmed", "the lead is cancelled on time all the same", c17);

  // Phase 3 step 6: referrals. The reward locks the referral row, so two jobs of one new customer
  // completed at the same moment pay the referring customer once.
  const completeSql = (num) =>
    `update public.jobs set completed_at = now(), completed_by = 'd1c00000-0000-4000-8000-000000000002',
       stage_id = (select s.id from public.workspace_stages s where s.workspace_id = jobs.workspace_id and s.tag = 'completed')
     where job_number = '${num}';`;
  {
    const bPid = await b.send("select pg_backend_pid();");
    await a.send("begin;");
    await a.send(completeSql("PD-960016"));
    let bErr = null;
    const bDone = b.send(completeSql("PD-960017")).catch((e) => (bErr = e));
    const blocked = await waitsOnLock(bPid);
    await a.send("commit;");
    await bDone;
    check(blocked, "race 22: the second completion waits for the first reward");
    check(!bErr, "and then completes normally", bErr?.message ?? "");
    const pts = await one(
      `select coalesce(sum(points), 0) || ' ' || count(*) from public.point_entries
       where entry_kind = 'referral' and customer_id = (select id from public.customers where mobile = '+919866000017');`,
    );
    check(pts === "100.00 1", "the referring customer gets 100 points once, never twice", pts);
    const st = await one(
      `select status || ' ' || (select job_number from public.jobs where id = rewarded_job_id) from public.referrals
       where new_customer_id = (select id from public.customers where mobile = '+919866000016');`,
    );
    check(st === "rewarded PD-960016", "the referral is paid on the job completed first", st);
  }

  // Race 23: a promoter pay line approved and rejected at the same moment.
  {
    const owner = await session("d1c00000-0000-4000-8000-000000000001");
    const line = await one(
      `select l.id from public.promoter_pay_lines l join public.jobs j on j.id = l.job_id where j.job_number = 'PD-960018';`,
    );
    const refDoor = (sessionId, action, args) =>
      `select public.referrals_action('${sessionId}'::uuid, '198.51.100.9'::inet, '${action}', '${JSON.stringify(args)}'::jsonb) is not null;`;
    const r23 = await hold(
      refDoor(owner, "approve", { line_ids: [line] }),
      refDoor(manager, "reject", { line_ids: [line], reason: "Race" }),
    );
    check(r23.blocked, "race 23: the rejection waits for the approval");
    check(
      /line_status_changed/.test(r23.bErr?.message ?? ""),
      "and is then refused: the line was already decided",
      r23.bErr?.message ?? "both decisions went through",
    );
    const st23 = await one(`select status from public.promoter_pay_lines where id = '${line}';`);
    check(st23 === "approved", "the line is approved, once", st23);

    // Then it is paid at the moment its sale is cut to zero: the cut waits, and takes the paid line back.
    const r23b = await hold(
      refDoor(owner, "settle", { line_ids: [line], total: 200 }),
      `reset role;
       insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, amount, corrects_row_id, reason,
                                        business_date, request_key, created_by)
       select r.tenant_id, r.branch_id, r.job_id, r.bill_id, 'correction', -r.amount, r.id, 'Race', current_date,
              gen_random_uuid(), r.created_by
       from public.invoice_rows r join public.jobs j on j.id = r.job_id where j.job_number = 'PD-960018' and r.row_kind = 'invoice';`,
    );
    check(
      r23b.blocked && !r23b.bErr,
      "race 23: a cut of the sale waits for the payment",
      r23b.bErr?.message ?? "",
    );
    const back = await one(
      `select string_agg(line_kind || ' ' || amount || ' ' || status, ', ' order by line_kind) from public.promoter_pay_lines
       where id = '${line}' or takes_back_line_id = '${line}';`,
    );
    check(
      back === "pay 200.00 settled, take_back -200.00 approved",
      "and the pay is taken back once, from the next payment",
      back,
    );
  }

  // Race 20 (Phase 4): two Super admins switch each other off at the same moment. The second waits,
  // then finds it is no longer a Super admin, so one active Super admin always remains.
  const sa1 = "5a000000-0000-4000-8000-000000000001";
  const sa2 = "5a000000-0000-4000-8000-0000000000c2";
  const off = (session, target) =>
    `select public.platform_user_action('${session}'::uuid, '198.51.100.9'::inet, 'deactivate', '${target}'::uuid) ->> 'outcome';`;
  const r20 = await hold(
    off("5a5e0000-0000-4000-8000-000000000001", sa2),
    off("5a5e0000-0000-4000-8000-000000000002", sa1),
  );
  check(r20.blocked, "the second switch-off waits for the first");
  check(
    /42501|Only a HomeDesk super admin/.test(r20.bErr?.message ?? ""),
    "and is then refused: its caller is no longer a super admin",
    r20.bErr?.message ?? "the second switch-off was accepted",
  );
  const active18 = await one(
    `select string_agg(user_id::text, ',') from public.platform_admins where is_active and platform_role = 'super_admin';`,
  );
  check(active18 === sa1, "exactly one super admin is still active", active18);

  // Race 21 (Phase 4): one platform set-up link used twice at the same moment.
  const redeem = (pw) =>
    `select public.auth_redeem_platform_link('race-link-0123456789012345678901234567890123', '${pw}', '198.51.100.9'::inet) ->> 'outcome';`;
  const r21 = await hold(redeem("RaceFirst2026"), redeem("RaceSecond2026"));
  check(r21.blocked, "the second use of a link waits for the first");
  const used19 = await one(
    `select count(*) from app_auth.platform_links where token_hash = app.auth_hash_token('race-link-0123456789012345678901234567890123') and used_at is not null;`,
  );
  check(used19 === "1", "the link is used once", used19);
  const pw19 = await one(
    `select extensions.crypt('RaceFirst2026', password_hash) = password_hash from app_auth.credentials where user_id = '5a000000-0000-4000-8000-000000000002';`,
  );
  check(pw19 === "t", "the first password is the one kept", pw19);

  // Phase 3 step 14: SMS options. The door locks the job (cancel with a code) and the request key
  // (a link SMS), so two at once run one after the other.
  const optDoor = (sessionId, action, args) =>
    `select public.sms_options_action('${sessionId}'::uuid, '198.51.100.9'::inet, '${action}', '${JSON.stringify(args)}'::jsonb) is not null;`;

  // Race 24: two cancels with the same checked customer code at the same moment.
  const rc24 = await jobId("RC-790101");
  const rcCustomer = await one(`select customer_id from public.jobs where id = '${rc24}';`);
  const cancelCode = JSON.parse(
    await one(
      `select app.sms_otp_start('${tenantA}', 'cancel', (select mobile from public.customers where id = '${rcCustomer}'),
         '${key()}', null, '${rc24}', '${rcCustomer}')::text;`,
    ),
  );
  const cancelRight = /([0-9]{6})/.exec(cancelCode.text)[1];
  const checked = await one(
    `select public.sms_otp_verify('${tenantA}', '${cancelCode.otp_id}', 'cancel', '${cancelRight}', '${rcCustomer}', '${rc24}');`,
  );
  check(checked === "ok", "race 24: the server checks the customer's code", checked);
  const cancelWithCode = optDoor(manager, "cancel_with_code", {
    job_id: rc24,
    otp_id: cancelCode.otp_id,
    reason: "customer_cancelled",
  });
  const r24 = await hold(cancelWithCode, cancelWithCode);
  check(r24.blocked, "a second cancel with the same code waits for the first");
  check(
    /otp_used|job_ended/.test(r24.bErr?.message ?? ""),
    "and is then refused: the code is used and the job closed",
    r24.bErr?.message ?? "the second cancel was accepted",
  );
  const n24 = await one(
    `select count(*) from public.activity_log where record_id = '${rc24}' and action = 'jobs.job.cancel_customer_code';`,
  );
  check(n24 === "1", "the job is cancelled once with the code", n24);

  // Race 25: the same rating link SMS sent twice with one request key (a double click).
  const rc25 = await jobId("RC-790102");
  const k25 = key();
  const before25 = await smsBalance(tenantA);
  const ratingSms = optDoor(manager, "rating_sms", {
    job_id: rc25,
    request_key: k25,
    link_base: "https://homedesk.example",
  });
  const r25 = await hold(ratingSms, ratingSms);
  check(r25.blocked, "a repeated rating SMS waits for the first one");
  check(!r25.bErr, "and is then answered as a repeat, not refused", r25.bErr?.message ?? "");
  const n25 = await one(`select count(*) from public.sms_log where request_key = '${k25}';`);
  check(n25 === "1", "one rating SMS, not two", n25);
  const live25 = await one(
    `select count(*) from public.rating_links where job_id = '${rc25}' and revoked_at is null;`,
  );
  check(live25 === "1", "one live rating link: the one texted was not replaced", live25);
  const after25 = await smsBalance(tenantA);
  check(
    Number(before25) - Number(after25) === 1,
    "one credit taken, not two",
    `${before25} -> ${after25}`,
  );

  // Race 26 (standard 1.3, step 10): the same first entry sent twice at once with one one-time key
  // (a double tap on a weak signal). The second waits for the first, then gets the first answer.
  const k26 = key();
  const entry26 = {
    entry: {
      branch_id: "d1b00000-0000-4000-8000-000000000001",
      workspace_ids: ["d1a00000-0000-4000-8000-000000000001"],
      mobile: "9811100926",
      customer_name: "Race Key",
      order_source: "phone",
      needs_text: "Race key request",
      new_address: { address_text: "26 Race Road", pin_code: "682020" },
    },
  };
  const keyedEntry = `select public.keyed_action('jobs_action', '${manager}'::uuid, '198.51.100.26'::inet,
    'create_first_entry', '${JSON.stringify(entry26)}'::jsonb, '${k26}') is not null;`;
  const r26 = await hold(keyedEntry, keyedEntry);
  check(r26.blocked, "race 26: a repeated save with the same one-time key waits for the first");
  check(
    !r26.bErr,
    "and is then answered with the first answer, not refused",
    r26.bErr?.message ?? "",
  );
  const n26 = await one(
    `select count(*) from public.jobs j join public.customers c on c.id = j.customer_id where c.mobile = '+919811100926';`,
  );
  check(n26 === "1", "one job saved, not two", n26);
  const k26rows = await one(
    `select count(*) from public.request_keys where request_key = '${k26}';`,
  );
  check(k26rows === "1", "one key record", k26rows);

  // Race 27 (DL-5419): two walk-ins to one place turn out to be the same known customer, who has no
  // address yet, at the same moment. Both orders keep the address, saved once.
  const known27 = await one(
    `insert into public.customers (tenant_id, name, mobile) values ('${tenantA}', 'Race Known', '+919811100927') returning id;`,
  );
  const walkIn = async (number) => {
    const id = await one(
      `insert into public.customers (tenant_id, name) values ('${tenantA}', 'Race Walk-in ${number}') returning id;`,
    );
    const job = await one(
      `insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, is_number_pending, order_source,
         needs_text, requested_on, stage_id, created_by, first_entry_by)
       select '${tenantA}', 'd1b00000-0000-4000-8000-000000000001', s.workspace_id, 'PD-${number}', '${id}', true, 'phone', 'Race',
         app.tenant_today('${tenantA}'), s.id, 'd1c00000-0000-4000-8000-000000000003', 'd1c00000-0000-4000-8000-000000000003'
       from public.workspace_stages s
       where s.workspace_id = 'd1a00000-0000-4000-8000-000000000001' and s.tag = 'new' order by s.sort_order limit 1
       returning id;`,
    );
    await main.send(
      `insert into public.customer_addresses (tenant_id, customer_id, address_text, pin_code) values ('${tenantA}', '${id}', '27 Race Road', '682020');
       update public.jobs set address_id = (select a.id from public.customer_addresses a where a.customer_id = '${id}') where id = '${job}';`,
    );
    return job;
  };
  const w1 = await walkIn(950271);
  const w2 = await walkIn(950272);
  const number27 = (job) =>
    jobsDoor(manager, "set_job_mobile", { job_id: job, mobile: "9811100927" });
  const r27 = await hold(number27(w1), number27(w2));
  check(r27.blocked, "race 27: the same number on a second order waits for the first");
  check(!r27.bErr, "and is saved, not refused", r27.bErr?.message ?? "");
  const n27 = await one(
    `select count(distinct a.id) || ' ' || count(*) from public.jobs j join public.customer_addresses a on a.id = j.address_id
     where j.id in ('${w1}', '${w2}') and a.customer_id = '${known27}';`,
  );
  check(n27 === "1 2", "both orders have the one saved address", n27);

  // Race 28 (DL-5419): the known customer is joined to another one at that moment. The order goes to
  // the one that is kept, never to the record that is gone.
  const kept28 = await one(
    `insert into public.customers (tenant_id, name) values ('${tenantA}', 'Race Kept') returning id;`,
  );
  const w3 = await walkIn(950281);
  const r28 = await hold(
    `reset role; update public.customers set status = 'merged', merged_into_customer_id = '${kept28}' where id = '${known27}';`,
    number27(w3),
  );
  check(r28.blocked, "race 28: adding a number waits while its customer is joined to another");
  check(!r28.bErr, "and is saved", r28.bErr?.message ?? "");
  const n28 = await one(
    `select (j.customer_id = '${kept28}' and a.customer_id = j.customer_id)::text from public.jobs j
     join public.customer_addresses a on a.id = j.address_id where j.id = '${w3}';`,
  );
  check(n28 === "true", "the order and its address are with the customer that is kept", n28);

  // Races 29 and 30 (DL-5419): the customer answers a location link, which holds the link and the address and
  // then needs the order, while staff save the same order. The answer is never refused.
  await main.send(
    `update public.tenant_settings set is_location_link_on = true where tenant_id = '${tenantA}';`,
  );
  const link29 = async (code, job = w3) => {
    await main.send(
      `insert into public.location_requests (tenant_id, branch_id, job_id, address_id, customer_id, token_hash, channel, expires_at, attached_at)
       select tenant_id, branch_id, id, address_id, customer_id, extensions.digest('${code}', 'sha256'), 'copy', now() + interval '1 hour', now()
       from public.jobs where id = '${job}';`,
    );
    return `select public.locate_capture('${code}', '198.51.100.29'::inet, '{"latitude": 9.91, "longitude": 76.21}'::jsonb) ->> 'state';`;
  };
  const point29 = (code) =>
    one(
      `select captured_latitude::text from public.location_requests where token_hash = extensions.digest('${code}', 'sha256');`,
    );

  // 29: the driver completes with a note, which writes the order twice.
  const code29 = "29".repeat(22);
  const capture29 = await link29(code29);
  const pid29 = await b.send("select pg_backend_pid();");
  let err29 = null;
  await a.send("begin;");
  await a.send(`select 1 from public.jobs where id = '${w3}' for update;`);
  await a.send(`update public.jobs set proof_note = 'Left at the gate' where id = '${w3}';`);
  const answer29 = b.send(capture29).catch((e) => (err29 = e));
  check(await waitsOnLock(pid29), "race 29: the customer's answer waits for the driver's save");
  let driver29 = null;
  await a
    .send(`update public.jobs set needs_text = needs_text || '.' where id = '${w3}';`)
    .catch((e) => (driver29 = e));
  await a.send(driver29 ? "rollback;" : "commit;");
  await answer29;
  check(!driver29 && !err29, "and both are saved", (driver29 ?? err29)?.message ?? "");
  check((await point29(code29)) === "9.910000", "with the customer's point");

  // 30: the answer has the link and does not have the order yet when the desk sends a new link, changes the
  // address, sets the point or adds the number. Taking the order and then waiting for the link would end in a deadlock.
  // The number is a known customer's, so the order's address and its open link go to that customer.
  const w4 = await walkIn(950301);
  const deskActions = {
    "sends a new link": `select public.locate_action('${manager}'::uuid, '198.51.100.9'::inet, 'new_link', '${JSON.stringify({ job_id: w4 })}'::jsonb) is not null;`,
    "changes the address": jobsDoor(manager, "update_job_request", {
      job_id: w4,
      patch: { new_address: { address_text: "30 Race Road", pin_code: "682020" } },
    }),
    "sets the point": `select public.locate_action('${manager}'::uuid, '198.51.100.9'::inet, 'set_point', '${JSON.stringify({ job_id: w4, source: "pin", latitude: 9.92, longitude: 76.22 })}'::jsonb) is not null;`,
    "adds the number": jobsDoor(manager, "set_job_mobile", { job_id: w4, mobile: "9811100927" }),
  };
  await b.send("select set_config('role', 'service_role', false);");
  for (const [n30, [what, sql]] of Object.entries(deskActions).entries()) {
    const code30 = `3${n30}`.repeat(22);
    const capture30 = await link29(code30, w4);
    await a.send("begin;");
    await a.send(
      `select 1 from public.location_requests where token_hash = extensions.digest('${code30}', 'sha256') for update;`,
    );
    let desk30 = null;
    let answer30 = null;
    const desk = b.send(sql).catch((e) => (desk30 = e));
    await sleep(400);
    await a.send(capture30).catch((e) => (answer30 = e));
    await a.send(answer30 ? "rollback;" : "commit;");
    await desk;
    check(
      !desk30 && !answer30,
      `race 30: the desk ${what} while the customer answers, and both are saved`,
      (answer30 ?? desk30)?.message ?? "",
    );
    check((await point29(code30)) === "9.910000", "with the customer's point");
  }
  await b.send("reset role;");

  // 64 (M10): a trip is dispatched from two of its orders at the same second (DL-6414). Each save takes the orders of
  // the trip in one fixed order, so a save that waits for the first order does not hold the second one yet.
  // Holding it would make the two saves wait for each other, and one of them would fail.
  const trip64 = await one(
    `insert into public.trips (tenant_id, branch_id) values ('${tenantA}', 'd1b00000-0000-4000-8000-000000000001') returning id;`,
  );
  const jobs64 = [await walkIn(950371), await walkIn(950372)].sort();
  await main.send(
    `update public.jobs set trip_id = '${trip64}' where id in ('${jobs64[0]}', '${jobs64[1]}');`,
  );
  const transport64 = await one(
    `select id from public.transport_options where tenant_id = '${tenantA}' and is_active and not is_external and not needs_driver order by sort_order limit 1;`,
  );
  const dispatch64 = (id) =>
    jobsDoor(manager, "set_job_dispatch", {
      job_id: id,
      dispatch: {
        assigned_staff_id: "d1c00000-0000-4000-8000-000000000006",
        transport_option_id: transport64,
      },
    });
  const pid64 = await b.send("select pg_backend_pid();");
  let err64 = null;
  await a.send("begin;");
  await a.send(`select 1 from public.jobs where id = '${jobs64[0]}' for update;`);
  await b.send("select set_config('role', 'service_role', false);");
  const save64 = b.send(dispatch64(jobs64[1])).catch((e) => (err64 = e));
  check(await waitsOnLock(pid64), "race 64: the dispatch waits for the first order of the trip");
  let free64 = null;
  await a
    .send(`select 1 from public.jobs where id = '${jobs64[1]}' for update nowait;`)
    .catch((e) => (free64 = e));
  check(!free64, "and does not hold the second one while it waits", free64?.message ?? "");
  await a.send(free64 ? "rollback;" : "commit;");
  await save64;
  check(!err64, "then it is saved", err64?.message ?? "");
  check(
    (await one(
      `select count(*) from public.job_assignments where job_id in ('${jobs64[0]}', '${jobs64[1]}') and removed_at is null;`,
    )) === "2",
    "for both orders of the trip",
  );
  await b.send("reset role;");

  // Race 33 (standard 8.1 section 24.4): a first screen and an authenticator code of the same Product
  // Admin at the same moment. Both take their turn before they touch any row, so neither fails.
  await main.send(`select app.console_add_product_admin('Race Admin', 'race.admin@test.invalid');
    update app_auth.console_accounts set password_hash = extensions.crypt('Race-Password-1', extensions.gen_salt('bf', 4)),
      totp_secret_enc = repeat('x', 30), set_up_at = now() where email = 'race.admin@test.invalid';
    insert into app_auth.console_sessions (user_id, token_hash, step)
    select user_id, repeat('a', 64), 'app' from app_auth.console_accounts where email = 'race.admin@test.invalid';`);
  const bPid33 = await b.send("select pg_backend_pid();");
  await a.send("begin;");
  await a.send(
    "select app.console_one_at_a_time(app.auth_hash_token('race.admin@test.invalid'), '198.51.100.27') is null;",
  );
  const code33 = b
    .send(
      `select public.console_auth('second_step', repeat('a', 64), '198.51.100.27', 'Race', '{"totp_step": 7, "new_hash": "${"b".repeat(64)}"}') ->> 'outcome';`,
    )
    .catch((e) => e.message);
  check(await waitsOnLock(bPid33), "race 33: the code waits for its turn");
  const first33 = await a
    .send(
      `select public.console_auth('sign_in', null, '198.51.100.27', 'Race', jsonb_build_object('email', 'race.admin@test.invalid',
         'password', 'Race-Password-1', 'new_hash', repeat('c', 64),
         'product_hash', (select app.auth_hash_token(product_id) from public.product_identity))) ->> 'outcome';`,
    )
    .catch((e) => e.message);
  check(first33.endsWith("ok"), "the first screen is answered meanwhile", first33);
  await a.send("commit;");
  const second33 = await code33;
  check(second33.endsWith("ok"), "and so is the code", second33);

  // Race 34 (standard 8.1 section 1.7): one console form sent twice at the same moment.
  await main.send(`insert into app_auth.sessions (session_id, user_id, kind, needs_code, code_verified_at)
    select 'ace00000-0000-4000-8000-000000000028', user_id, 'platform', true, now() from app_auth.console_accounts where email = 'race.admin@test.invalid';
    insert into app_auth.console_sessions (user_id, token_hash, step, opened_at, second_step_at, session_id)
    select user_id, repeat('d', 64), 'open', now(), now(), 'ace00000-0000-4000-8000-000000000028' from app_auth.console_accounts where email = 'race.admin@test.invalid';
    select app.create_tenant('ace00000-0000-4000-8000-000000000029', 'Race Terms Ltd', 'Race Terms', 'INR', 'Asia/Kolkata', '+91');`);
  const console34 = (action, values) =>
    `select public.console_action(repeat('d', 64), '198.51.100.28', 'Race', '${action}',
       (select organisation_id from public.tenants where id = 'ace00000-0000-4000-8000-000000000029'), ${values}) ->> 'outcome';`;
  const price34 = console34(
    "set_sms_default",
    `'{"price": "28.28", "request_key": "ace00000-0000-4000-8000-0000000000aa"}'`,
  );
  await a.send("begin;");
  const one34 = await a.send(price34);
  const two34 = b.send(price34).catch((e) => e.message);
  check(await waitsOnLock(bPid33), "race 34: the second press waits for the first");
  await a.send("commit;");
  check(one34.endsWith("ok") && (await two34).endsWith("ok"), "both are told it is saved");
  const rows34 = await main.send(
    "select (select count(*) from public.sms_price_defaults where price_per_credit = 28.28) || ' ' || (select count(*) from public.platform_activity_log where action = 'platform.sms_default.set' and new_values ->> 'price' = '28.2800');",
  );
  check(rows34.endsWith("1 1"), "one price and one line in the log", rows34);

  // Race 35 (DL-5607): a term is cancelled while a payment for it is being recorded.
  const add35 = await main.send(
    console34(
      "add_term",
      `'{"term_start": "2027-01-01", "term_end": "2027-12-31", "reason": "Race"}'`,
    ),
  );
  check(add35.endsWith("ok"), "race 35: a term", add35);
  await a.send("begin;");
  const cancel35 = await a.send(
    console34(
      "cancel_term",
      `(select jsonb_build_object('term_id', id, 'reason', 'Race') from public.subscription_terms where tenant_id = 'ace00000-0000-4000-8000-000000000029')`,
    ),
  );
  const pay35 = b
    .send(
      console34(
        "record_payment",
        `'{"amount": "5", "paid_on": "2026-12-01", "method": "UPI", "period_from": "2027-01-01", "period_to": "2027-01-31", "request_key": "ace00000-0000-4000-8000-0000000000ab"}'`,
      ),
    )
    .catch((e) => e.message);
  check(await waitsOnLock(bPid33), "the payment waits for the cancelling");
  await a.send("commit;");
  check(cancel35.endsWith("ok") && (await pay35).endsWith("ok"), "both are saved", await pay35);
  const terms35 = await main.send(
    "select string_agg(t.status || ' ' || t.term_end || ' ' || (select count(*) from public.subscription_payments p where p.term_id = t.id), ', ' order by t.created_at) from public.subscription_terms t where t.tenant_id = 'ace00000-0000-4000-8000-000000000029';",
  );
  check(
    terms35.endsWith("cancelled 2027-12-31 0, active 2027-01-31 1"),
    "the payment has a term of its own, never the cancelled one",
    terms35,
  );

  // Race 36 (standard 8.1 section 24.5): two Product Admins reset each other's sign-in at the same
  // moment, and one is reset while typing a code. One comes first; nobody gets a database error.
  await main.send(`select app.console_add_product_admin('Race Two', 'race.two@test.invalid');
    insert into app_auth.sessions (session_id, user_id, kind, needs_code, code_verified_at)
    select 'ace00000-0000-4000-8000-000000000030', user_id, 'platform', true, now() from app_auth.console_accounts where email = 'race.two@test.invalid';`);
  const open36 = `update app_auth.console_accounts set password_hash = 'x', totp_secret_enc = repeat('x', 30), set_up_at = now() where email like 'race.%';
    insert into app_auth.console_sessions (user_id, token_hash, step, opened_at, second_step_at, session_id)
    select user_id, repeat('e', 64), 'open', now(), now(), 'ace00000-0000-4000-8000-000000000030' from app_auth.console_accounts where email = 'race.two@test.invalid';`;
  await main.send(open36);
  const reset36 = (token, email) =>
    `select public.console_action(repeat('${token}', 64), '198.51.100.30', 'Race', 'reset_admin', null,
       (select jsonb_build_object('admin', user_id, 'reason', 'Lost phone') from app_auth.console_accounts where email = '${email}')) ->> 'outcome';`;
  await a.send("begin;");
  const first36 = await a.send(reset36("d", "race.two@test.invalid"));
  const second36 = b.send(reset36("e", "race.admin@test.invalid")).catch((e) => e.message);
  check(await waitsOnLock(bPid33), "race 36: the second reset waits");
  const why36 = await main.send(
    `select wait_event from pg_stat_activity where pid = ${bPid33.trim().split("\n").pop()};`,
  );
  check(why36.endsWith("advisory"), "for its turn, before it holds anything", why36);
  await a.send("commit;");
  check(first36.endsWith("ok"), "the first is done", first36);
  check((await second36).endsWith("signed_out"), "and ends the other's session", await second36);
  await main.send(open36.replace("repeat('e', 64)", "repeat('f', 64)"));
  await a.send("begin;");
  await a.send(
    "select count(*) from (select 1 from app_auth.console_sessions where token_hash = repeat('f', 64) for update) x;",
  );
  const third36 = b.send(reset36("d", "race.two@test.invalid")).catch((e) => e.message);
  check(await waitsOnLock(bPid33), "a reset waits for a code being checked");
  const code36 = await a
    .send(
      "update app_auth.console_accounts set totp_last_step = 5 where email = 'race.two@test.invalid' returning 'checked';",
    )
    .catch((e) => e.message);
  check(code36.endsWith("checked"), "which goes on undisturbed", code36);
  await a.send("commit;");
  check((await third36).endsWith("ok"), "then the reset is done", await third36);

  // Race 37 (DL-5256): mobile sign-in is switched while it is switched elsewhere or a number is saved.
  const receptionist37 = "d1c00000-0000-4000-8000-000000000003";
  const setNumber37 = (id, mobile) =>
    `update public.staff_profiles set mobile = '${mobile}' where id = '${id}';`;
  const switch37 = (on) =>
    `select 'on=' || (r ->> 'is_mobile_sign_in_on') || ' people=' || coalesce(jsonb_array_length(r -> 'must_change'), 0)
       from public.sign_in_action('${owner}'::uuid, '198.51.100.37'::inet, 'mobile_sign_in', '{"on": ${on}}') r;`;
  await main.send(`update public.tenant_settings set is_mobile_sign_in_on = (tenant_id <> '${tenantA}');
    with n as (select id, row_number() over (order by id) as i from public.staff_profiles)
    update public.staff_profiles s set mobile = '+9198333' || lpad(n.i::text, 5, '0') from n where n.id = s.id;`);
  const used37 = await one(
    `select s.mobile from public.staff_profiles s where s.tenant_id <> '${tenantA}' and s.status = 'active' order by s.id limit 1;`,
  );
  const own37 = await one(
    `select mobile from public.staff_profiles where id = '${receptionist37}';`,
  );
  /** A runs `first` and holds it; B runs `second` meanwhile and must wait; B's answer or error. */
  const pair37 = async (first, second) => {
    await a.send("begin;");
    const one37 = await a.send(first);
    const two37 = b.send(second).catch((e) => e.message);
    const waited = await waitsOnLock(bPid33);
    await a.send("commit;");
    return { one: one37, two: await two37, waited };
  };
  const save37 = await pair37(setNumber37(receptionist37, used37), switch37(true));
  check(save37.waited, "race 37: the switch waits for a number being saved", save37.two);
  check(save37.two.endsWith("on=false people=1"), "and then lists that person", save37.two);
  await main.send(setNumber37(receptionist37, own37));
  const on37 = await pair37(switch37(true), setNumber37(receptionist37, used37));
  check(on37.one.endsWith("on=true people=0"), "with a number each it goes on", on37.one);
  check(on37.waited, "a number saved meanwhile waits for the switch", on37.two);
  check(
    on37.two.includes("cannot be used for sign-in here"),
    "and is refused under the new setting",
    on37.two,
  );
  await main.send(
    `update public.staff_profiles set mobile = '${own37}' where id = 'd1c00000-0000-4000-8000-000000000006';`,
  );
  const tabs37 = await pair37(switch37(false), switch37(true));
  check(tabs37.waited, "on in one tab waits for off in another", tabs37.two);
  check(
    tabs37.two.endsWith("on=false people=2"),
    "and is asked about the shared number",
    tabs37.two,
  );
  const self37 = await pair37(
    `select count(*) from (select 1 from public.staff_profiles where id = 'd1c00000-0000-4000-8000-000000000001' for update) x;
     ${setNumber37("d1c00000-0000-4000-8000-000000000001", "+919833399999")}`,
    switch37(true),
  );
  check(self37.waited, "the switch waits for the Super Admin's own number being saved");
  check(self37.two.endsWith("on=false people=2"), "and is then answered", self37.two);

  // Race 72 (M7): two people change the same recurring order. The second waits, then is told, and
  // nothing of the first is lost.
  const plan = (n) => `d7400000-0000-4000-8000-0000000000${n}`;
  const planDoor = (who, action, args) =>
    `select public.recurring_action('${who}'::uuid, '198.51.100.72'::inet, '${action}', '${JSON.stringify(args)}'::jsonb) is not null;`;
  const change72 = (needs) =>
    planDoor(manager, "edit", {
      plan_id: plan(72),
      edits: 0,
      reason: "Race change",
      needs_text: needs,
    });
  const r72 = await hold(change72("Changed first"), change72("Changed second"));
  check(r72.blocked, "race 72: the second person's change waits for the first");
  check(
    /Somebody else changed/.test(r72.bErr?.message ?? ""),
    "and is told that somebody else changed it",
    r72.bErr?.message ?? "saved",
  );
  const says72 = await one(
    `select needs_text || ' ' || edits from public.recurring_plans where id = '${plan(72)}';`,
  );
  check(says72 === "Changed first 1", "the first change stands", says72);

  // Race 73: somebody pauses an order that is due while the run is at work. The run does not wait
  // for them, and does not make the order.
  // Race 71: a second run at the same moment leaves the company to the first: one order, not two.
  const runs = "select app.run_recurring_orders();";
  // The database's own every-minute job stays away: b holds the run's lock from before the two orders
  // are due until its own run is saved, and what that job did this hour is forgotten.
  await b.send("begin;");
  await b.send(
    "select pg_advisory_xact_lock(hashtextextended('homedesk-recurring-orders', 0)) is null;",
  );
  await main.send(
    `update public.recurring_plans set due_on = next_on where id in ('${plan(71)}', '${plan(73)}');
     delete from app.recurring_runs;`,
  );
  await a.send("begin;");
  await a.send("select set_config('role', 'service_role', true);");
  await a.send(planDoor(manager, "pause", { plan_id: plan(73), reason: "Race pause" }));
  const made71 = (await b.send(runs)).split("\n").pop();
  check(made71 === "1", "race 73: the run passes by the order somebody is changing", made71);
  await a.send("commit;");
  const second71 = await one(runs);
  check(second71 === "0", "race 71: a second run at the same moment makes nothing", second71);
  await b.send("commit;");
  await one(runs);
  const n71 = await one(
    `select string_agg(right(p.id::text, 2) || ':' || (select count(*) from public.jobs j where j.recurring_plan_id = p.id), ' ' order by p.id)
     from public.recurring_plans p where p.id in ('${plan(71)}', '${plan(73)}');`,
  );
  check(n71 === "71:1 73:0", "one order for the one, none for the paused one", n71);

  // Race 38: two people each start an order of one trip. Starting is about one order: the second never waits
  // for the first, so they cannot end up waiting for each other (DL-5910). Sending out takes them all.
  const field = await session("d1c00000-0000-4000-8000-000000000007");
  const trip38 = JSON.parse(
    await one(
      `select ${jobsDoor(manager, "create_first_entry", {
        entry: {
          branch_id: "d1b00000-0000-4000-8000-000000000001",
          workspace_ids: [
            "d1a00000-0000-4000-8000-000000000001",
            "d1a00000-0000-4000-8000-000000000002",
          ],
          mobile: "9811100937",
          customer_name: "Asha Example",
          order_source: "phone",
          needs_text: "Two boxes",
          new_address: { address_text: "37 Race Road", pin_code: "682020" },
        },
      })
        .replace(/^select /, "")
        .replace(/ is not null;$/, "")} #> '{data,jobs}';`,
    ),
  )
    .map((x) => x.id)
    .sort();
  // A product order leaves only with its bill, or with the mark "No invoice" (DL-5701).
  for (const job of trip38)
    await one(
      `select public.money_action('${manager}'::uuid, '198.51.100.9'::inet, 'mark_no_invoice',
         '${JSON.stringify({ job_id: job, reason: "Race", request_key: crypto.randomUUID() })}'::jsonb) is not null;`,
    );
  for (const job of trip38)
    await one(
      `update public.jobs set is_pending_lead = false, stage_id = (select s.id from public.workspace_stages s
         where s.workspace_id = jobs.workspace_id and s.tag = 'dispatched' and not s.is_hidden order by s.sort_order limit 1),
         dispatched_at = now() where id = '${job}' returning id;`,
    );
  await one(`insert into public.job_assignments (tenant_id, job_id, staff_id, assignment_role)
             select '${tenantA}', j, 'd1c00000-0000-4000-8000-000000000007', 'assigned' from unnest(array['${trip38.join("','")}']::uuid[]) j returning job_id;`);
  await main.send(`insert into public.job_custom_values (tenant_id, job_id, field_id, value_text, value_number, value_date, value_bool)
             select j.tenant_id, j.id, f.id, case when f.field_type not in ('number', 'money', 'date', 'toggle') then 'Race' end,
                    case when f.field_type in ('number', 'money') then 1 end, case when f.field_type = 'date' then current_date end,
                    case when f.field_type = 'toggle' then true end
             from public.jobs j join public.workspace_custom_fields f on f.workspace_id = j.workspace_id and f.is_active
               and f.required_before_stage_id is not null
             where j.id in ('${trip38.join("','")}');`);
  const start = (job) =>
    `select public.field_action('${field}'::uuid, '198.51.100.9'::inet, 'start', '${JSON.stringify({ job_id: job })}'::jsonb) is not null;`;
  await a.send("begin;");
  await a.send(`select 1 from public.jobs where id = '${trip38[0]}' for update;`);
  await b.send("select set_config('role', 'service_role', false);");
  await b.send("set lock_timeout = '3s';");
  let err38 = null;
  await b.send(start(trip38[1])).catch((e) => (err38 = e));
  check(!err38, "race 38: starting one order of a trip does not wait for another", err38?.message);
  await a.send(start(trip38[0])).catch((e) => (err38 = e));
  await a.send(err38 ? "rollback;" : "commit;");
  check(!err38, "and both orders are started", err38?.message ?? "");
  await b.send("reset lock_timeout;");
  await b.send("reset role;");
  // Races 41 to 46 (DL-6200 to DL-6208): disputes, corrections and payments of incentives through the
  // door. Every one of them locks the order first and the line after it.
  const person = await session("d1c00000-0000-4000-8000-000000000006");
  const lineOf = async (num) => JSON.parse(await lineIds(await jobId(num)))[0];
  const dispute = (id, reason) => door(person, "dispute_line", { line_id: id, reason });
  const pay = (ids, total) => door(cashier, "settle_lines", { line_ids: ids, total });

  const l41 = await lineOf("IV-790031");
  const r41 = await hold(dispute(l41, "First"), dispute(l41, "Second"));
  check(r41.blocked, "race 41: a second dispute of the same line waits");
  check(/disputed/i.test(r41.bErr?.message ?? ""), "and is refused", r41.bErr?.message ?? "");
  const open41 = await one(
    `select count(*) from public.incentive_disputes where line_id = '${l41}';`,
  );
  check(open41 === "1", "one dispute is kept", open41);

  // The decision gives 50 more; the bill grows by 200 at the same moment (10% of it is 20).
  const id41 = await one(
    `select id from public.incentive_disputes where line_id = '${l41}' and status = 'open';`,
  );
  const j41 = await jobId("IV-790031");
  const blocked42 = await race(
    j41,
    door(manager, "decide_dispute", {
      dispute_id: id41,
      decision: "change",
      new_amount: "150",
      note: "Fifty more",
    }),
  );
  check(blocked42, "race 42: the recalculation waits for the decision");
  const sum42 = await one(
    `select sum(app.incentive_to_pay(l)) || ' ' || sum(cardinality(l.by_hand_staff_ids))
     from public.incentive_lines l where l.job_id = '${j41}' and l.status <> 'rejected';`,
  );
  check(sum42 === "170.00 1", "and the 50 given by hand stays on top of 120", sum42);

  // One amount to take back, two payments at once.
  const l43 = await lineOf("IV-790032");
  await main.send("select set_config('role', 'service_role', false);");
  await main.send(pay([l43], 100));
  await main.send(
    door(manager, "correct_line", { line_id: l43, amount: "-40", reason: "Too much" }),
  );
  await main.send("reset role;");
  const r43 = await hold(
    pay([await lineOf("IV-790033")], 60),
    pay([await lineOf("IV-790034")], 60),
  );
  check(r43.blocked && !!r43.bErr, "race 43: the second payment waits and shows the new figure");
  check(/has changed/.test(r43.bErr?.message ?? ""), "it is not paid", r43.bErr?.message ?? "");
  const taken = await one(
    `select count(*) || ' ' || sum(amount) from public.incentive_lines
     where corrects_line_id = '${l43}' and status = 'settled';`,
  );
  check(taken === "1 -40.00", "the 40 is taken off once", taken);

  const l44 = await lineOf("IV-790033");
  const back = (amount) =>
    door(manager, "correct_line", { line_id: l44, amount, reason: "Taken back" });
  const r44 = await hold(back("-70"), back("-70"));
  check(
    /more can be taken back than was paid/.test(r44.bErr?.message ?? ""),
    "race 44: two people cannot take back more than was paid",
    r44.bErr?.message ?? "",
  );

  const l45 = await lineOf("IV-790035");
  const r45 = await hold(dispute(l45, "Before payday"), pay([l45], 100));
  check(
    r45.blocked && /disputed/.test(r45.bErr?.message ?? ""),
    "race 45: a payment waits for the dispute, and is refused",
    r45.bErr?.message ?? "",
  );
  // 100 comes with the 70 that waits to be taken off.
  const l45b = await lineOf("IV-790036");
  const r45b = await hold(pay([l45b], 30), dispute(l45b, "Too late"));
  check(
    r45b.blocked && !!r45b.bErr,
    "a dispute waits for the payment, and is refused",
    r45b.bErr?.message ?? "",
  );

  const l46 = await lineOf("IV-790037");
  const j46 = await jobId("IV-790037");
  const r46 = await hold(
    door(manager, "correct_team", {
      job_id: j46,
      assigned_staff_id: "d1c00000-0000-4000-8000-000000000007",
      accompanying_staff_ids: [],
      reason: "Swapped",
    }),
    pay([l46], 100),
  );
  check(
    r46.blocked && !!r46.bErr,
    "race 46: a payment waits for the team correction, and the wrong person is not paid",
    r46.bErr?.message ?? "",
  );
  const after46 = await lines(j46);
  check(after46 === "earning 100.00 pending_approval", "the right person has the line", after46);

  const l47 = await lineOf("IV-790038");
  const r47 = await hold(
    pay([l47], 100),
    door(manager, "correct_team", {
      job_id: await jobId("IV-790038"),
      assigned_staff_id: "d1c00000-0000-4000-8000-000000000007",
      accompanying_staff_ids: [],
      reason: "Swapped",
    }),
  );
  check(
    r47.blocked && !r47.bErr,
    "a team correction waits for the payment",
    r47.bErr?.message ?? "",
  );
  const after47 = await one(
    `select string_agg(line_kind || ' ' || amount || ' ' || status, '; ' order by amount desc, status)
     from public.incentive_lines where job_id = '${await jobId("IV-790038")}' and status <> 'rejected';`,
  );
  check(
    after47 ===
      "earning 100.00 pending_approval; earning 100.00 settled; correction -100.00 approved",
    "what was paid is taken back in the next payment",
    after47,
  );

  // Race 48 (DL-6211): two orders of one recurring order are finished at the same moment. Only one of
  // them is the first.
  await main.send(`insert into public.incentive_rules (tenant_id, rule_name, workspace_ids, who_earns, basis, first_amount, later_amount, earning_window, active_from, created_by)
    values ('${tenantA}', 'Race recurring rule', array['d1a00000-0000-4000-8000-000000000001']::uuid[], 'plan_signer', 'plan_orders', 50, 20, 'plan', '2020-01-01', 'd1c00000-0000-4000-8000-000000000001');`);
  const made48 = JSON.parse(
    await one(
      `select jsonb_agg(app.recurring_place(p, p.first_on + n, p.first_on + n)) from public.recurring_plans p, generate_series(7, 14, 7) n where p.id = '${plan(72)}';`,
    ),
  );
  const finish48 = (job) =>
    `reset role; update public.jobs j set completed_at = now(), completed_by = 'd1c00000-0000-4000-8000-000000000002', stage_changed_at = now(),
       stage_id = (select s.id from public.workspace_stages s where s.workspace_id = j.workspace_id and s.tag = 'completed' order by s.sort_order limit 1)
     where j.id = '${job}';`;
  const r48 = await hold(finish48(made48[0]), finish48(made48[1]));
  check(r48.blocked && !r48.bErr, "race 48: the second order of the plan waits", r48.bErr?.message);
  const sum48 = await one(
    `select string_agg(amount || ' ' || (calc ->> 'place'), ', ' order by amount desc) from public.incentive_lines where job_id = any (array['${made48.join("','")}']::uuid[]);`,
  );
  check(sum48 === "50.00 first, 20.00 later", "and only one of them is the first", sum48);

  // Race 49 (DL-6043): a driver's payment is corrected while the desk receives all the cash the driver holds.
  const owner49 = await session("d1c00000-0000-4000-8000-000000000001");
  const driver49 = "d1f10000-0000-4000-8000-000000000001";
  const money49 = (action, args) =>
    `select set_config('role', 'service_role', true);
     select public.money_action('${owner49}'::uuid, '198.51.100.9'::inet, '${action}',
       jsonb_build_object('request_key', gen_random_uuid()) || '${JSON.stringify(args)}'::jsonb) is not null;`;
  const held49 = () => one(`select app.money_driver_cash('${tenantA}', '${driver49}');`);
  const pay49 = async (num) => {
    await main.send(`insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, requested_on, needs_text, is_pending_lead,
        stage_id, external_driver_id, first_entry_by, created_by)
      select tenant_id, branch_id, workspace_id, '${num}', customer_id, requested_on, 'Cash race', false, stage_id, null, created_by, created_by
      from public.jobs where id = '${j1}';`);
    return one(`insert into public.payments (tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
        collected_by_external_driver_id, is_desk_collection, business_date, request_key, created_by)
      select j.tenant_id, j.branch_id, j.id, j.id, 'advance', m.id, true, 1000, '${driver49}', false, current_date, gen_random_uuid(), j.created_by
      from public.jobs j join public.payment_modes m on m.tenant_id = j.tenant_id and m.base_key = 'cash'
      where j.job_number = '${num}' returning id;`);
  };
  const p49 = await pay49("IV-790049");
  const all49 = await held49();
  const receive49 = (amount) =>
    money49("record_driver_handover", {
      branch_id: "d1b00000-0000-4000-8000-000000000001",
      external_driver_id: driver49,
      amount,
    });
  const less49 = (id) =>
    money49("correct_payment", {
      payment_id: id,
      direction: "minus",
      amount: "1000",
      reason: "Typed twice",
    });
  const r49 = await hold(less49(p49), receive49(all49));
  check(
    r49.blocked && /more_than_in_hand|not that much|more than/.test(r49.bErr?.message ?? ""),
    "race 49: the desk waits for the correction, and does not receive cash that is not there",
    r49.bErr?.message ?? "",
  );
  const p49b = await pay49("IV-790050");
  const r49b = await hold(receive49(await held49()), less49(p49b));
  check(
    r49b.blocked && !!r49b.bErr,
    "a correction waits for the desk, and is refused",
    r49b.bErr?.message ?? "",
  );
  check(Number(await held49()) === 0, "a driver's cash never goes below zero", await held49());

  // Race 50 (DL-6048): the details of a customer are removed while an order of that customer is being saved.
  const claims50 = JSON.stringify({
    sub: "d1c00000-0000-4000-8000-000000000001",
    role: "authenticated",
    session_id: owner49,
  });
  const customer50 = (mobile) =>
    one(`insert into public.customers (tenant_id, mobile, name, preferred_branch_id)
      values ('${tenantA}', '${mobile}', 'Race Fifty', 'd1b00000-0000-4000-8000-000000000001') returning id;`);
  const order50 = (num, customer) =>
    `reset role; insert into public.jobs (tenant_id, branch_id, workspace_id, job_number, customer_id, requested_on, needs_text, is_pending_lead,
        stage_id, first_entry_by, created_by)
      select tenant_id, branch_id, workspace_id, '${num}', '${customer}', requested_on, 'Two boxes', false, stage_id, created_by, created_by
      from public.jobs where id = '${j1}';`;
  const remove50 = (customer) =>
    `select set_config('role', 'authenticated', true), set_config('request.jwt.claims', '${claims50}', false);
     select public.anonymise_customer('${customer}', 'Asked to be forgotten', 'REMOVE') is not null;`;
  const state50 = (customer) =>
    one(`select c.status || ' ' || count(j.id) from public.customers c left join public.jobs j on j.customer_id = c.id
      where c.id = '${customer}' group by c.status;`);
  const c50 = await customer50("+919822350001");
  const r50 = await hold(order50("IV-790051", c50), remove50(c50));
  check(
    r50.blocked && /open work: IV-790051/.test(r50.bErr?.message ?? ""),
    "race 50: the removal waits for an order that is being saved, and is then refused",
    r50.bErr?.message ?? "",
  );
  check((await state50(c50)) === "active 1", "the customer stays", await state50(c50));
  const c50b = await customer50("+919822350002");
  const r50b = await hold(remove50(c50b), order50("IV-790052", c50b));
  check(
    r50b.blocked && /customer was removed/.test(r50b.bErr?.message ?? ""),
    "an order waits for the removal, and is then refused",
    r50b.bErr?.message ?? "",
  );
  check(
    (await state50(c50b)) === "anonymised 0",
    "a removed customer has no new order",
    await state50(c50b),
  );
  for (const c of [a, b]) await c.send("select set_config('request.jwt.claims', '', false);");

  // Race 51 (DL-6049): two managers take in the cash of the same person who left.
  const gone51 = await one(`select collected_by_staff_id from public.payments
      where tenant_id = '${tenantA}' and is_cash_like and not is_desk_collection and collected_by_staff_id is not null
        and branch_id = 'd1b00000-0000-4000-8000-000000000001'
      group by 1 having (app.money_staff_cash('${tenantA}', collected_by_staff_id)).cash_in_hand_amount > 1 limit 1;`);
  await main.send(
    `update public.staff_profiles set status = 'disabled', disabled_at = now() where id = '${gone51}';`,
  );
  const held51 = () =>
    one(`select cash_in_hand_amount from app.money_staff_cash('${tenantA}', '${gone51}');`);
  const all51 = await held51();
  const take51 = (amount) =>
    money49("receive_left_staff", {
      branch_id: "d1b00000-0000-4000-8000-000000000001",
      from_staff_id: gone51,
      counted_amount: amount,
      reason: "Left suddenly",
    });
  const r51 = await hold(take51(all51), take51(all51));
  check(
    r51.blocked && /no cash to hand over/.test(r51.bErr?.message ?? ""),
    "race 51: the second manager waits, and finds nothing left to take in",
    r51.bErr?.message ?? "",
  );
  check(Number(await held51()) === 0, "the cash was taken in once", await held51());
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
