import { expect, test, type Page } from "@playwright/test";
import { SEPT_TENANT_ID, W, contextAs, firstEntry, freshMobile, phone, sql } from "./helpers";

// Phase 1 acceptance (T12): the company switches Ibrahim asked for, tried in the separation-test
// company so Demo Healthcare's settings never change. Every switch is put back at the end.
test.describe.configure({ mode: "serial" });
test.use({ actionTimeout: 15_000 });

const ws = W.septDeliveries;
const stageTag = (id: string) =>
  sql(
    `select coalesce(s.tag, 'pending') from public.jobs j left join public.workspace_stages s on s.id = j.stage_id where j.id = '${id}'`,
  );

async function setPendingLeads(page: Page, on: boolean) {
  await page.goto("/settings/workspaces");
  const sw = page.getByRole("switch", { name: /Test deliveries: Pending leads/ });
  if ((await sw.getAttribute("aria-checked")) !== String(on)) await sw.click();
  await expect
    .poll(() => sql(`select is_pending_leads_on from public.workspaces where id = '${ws}'`))
    .toBe(on ? "t" : "f");
}

async function jobSettings(page: Page, input: { time?: string; assignedOnly?: boolean }) {
  await page.goto("/settings/jobs");
  // Each section has its own Save (DL-4722).
  if (input.time) {
    await page.getByRole("textbox", { name: "Time" }).fill(input.time);
    // The Save button itself reads "Saved" once the server has saved (DL-5140).
    const save = await page.getByRole("button", { name: "Save cancel time" }).elementHandle();
    await save!.click();
    await expect.poll(() => save!.getAttribute("data-state")).toBe("done");
  }
  if (input.assignedOnly !== undefined) {
    const sw = page.getByRole("switch", { name: "Only the assigned field person" });
    if ((await sw.getAttribute("aria-checked")) !== String(input.assignedOnly)) {
      await sw.click();
      await expect(sw).toHaveAttribute("aria-checked", String(input.assignedOnly));
    }
    const save = await page.getByRole("button", { name: "Save completion rule" }).elementHandle();
    await save!.click();
    await expect.poll(() => save!.getAttribute("data-state")).toBe("done");
  }
}

test("R2/R6: pending leads switch per workspace, and the daily auto-cancel at the company's time", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(240_000);
  const ctx = await contextAs(browser, baseURL!, "sept.owner", {
    viewport: { width: 1366, height: 900 },
  });
  const page = await ctx.newPage();
  try {
    await test.step("switch off: a first entry goes straight to the first stage", async () => {
      await setPendingLeads(page, false);
      const { id } = await firstEntry(page, ws, {
        mobile: freshMobile(),
        name: "Straight In",
        needs: "Box",
      });
      expect(stageTag(id)).toBe("new");
    });

    let leadId = "";
    await test.step("switch on: a first entry waits as a pending lead", async () => {
      await setPendingLeads(page, true);
      const r = await firstEntry(page, ws, {
        mobile: freshMobile(),
        name: "Waits As Lead",
        needs: "Box",
      });
      leadId = r.id;
      expect(stageTag(leadId)).toBe("pending");
      await page.goto(`/jobs?w=${ws}`);
      await expect(page.locator(".jobs-pending .jobs-lead")).not.toHaveCount(0);
    });

    await test.step("R6: at the company's auto-cancel time the waiting lead is cancelled and leaves the board", async () => {
      // One minute from now in the company's time zone; the database scheduler runs every minute.
      const next = sql(
        `select to_char((now() at time zone time_zone) + interval '1 minute', 'HH24:MI') from public.tenant_settings where tenant_id = '${SEPT_TENANT_ID}'`,
      );
      await jobSettings(page, { time: next });
      expect(
        sql(
          `select to_char(pending_auto_cancel_at, 'HH24:MI') from public.tenant_settings where tenant_id = '${SEPT_TENANT_ID}'`,
        ),
      ).toBe(next);
      await expect
        .poll(() => sql(`select cancel_reason from public.jobs where id = '${leadId}'`), {
          timeout: 180_000,
          intervals: [5000],
        })
        .toBe("pending_not_confirmed");
      expect(stageTag(leadId)).toBe("cancelled");
      await page.goto(`/jobs?w=${ws}`);
      await expect(page.locator(".jobs-pending").getByRole("link", { name: /TD-/ })).toHaveCount(0);
    });
  } finally {
    await jobSettings(page, { time: "3:00 AM" });
    await setPendingLeads(page, false);
    await ctx.close();
  }
  expect(
    sql(
      `select to_char(pending_auto_cancel_at, 'HH24:MI') from public.tenant_settings where tenant_id = '${SEPT_TENANT_ID}'`,
    ),
  ).toBe("03:00");
});

test("R7: 'Only the assigned field person' stops the desk completing, and lets the field person complete", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(150_000);
  const ctx = await contextAs(browser, baseURL!, "sept.owner", {
    viewport: { width: 1366, height: 900 },
  });
  const page = await ctx.newPage();
  try {
    await jobSettings(page, { assignedOnly: true });
    const { id } = await firstEntry(page, ws, {
      mobile: freshMobile(),
      name: "Assigned Only",
      needs: "Box",
    });
    // Nothing leaves without its bill or "No invoice" (DL-5701).
    await page.goto(`/jobs/${id}`);
    await page.getByRole("button", { name: "No invoice for this job" }).click();
    // Bug found by this run: the reason was labelled optional, but it is required.
    await page
      .getByRole("dialog")
      .getByRole("textbox", { name: "Reason" })
      .fill("Free replacement");
    await page.getByRole("dialog").getByRole("button", { name: "Mark as no invoice" }).click();
    await expect(page.getByRole("dialog")).toHaveCount(0);
    await expect(page.locator("section.money-panel")).toContainText("No invoice");

    await page.goto(`/jobs/${id}/dispatch`);
    await page
      .getByRole("combobox", { name: "Assigned staff" })
      .selectOption({ label: "Test Field" });
    await page.getByRole("button", { name: "Dispatch", exact: true }).click();
    await expect(page.getByRole("status").filter({ hasText: "Dispatch saved" })).toBeVisible();

    await page.goto(`/jobs/${id}`);
    // The Owner (not on the job) is refused, on the server.
    await page.getByRole("button", { name: "Move to Completed" }).click();
    await expect(page.getByText("Only the assigned field person can do this.")).toBeVisible();
    expect(stageTag(id)).toBe("dispatched");

    // The assigned field person completes it on the phone.
    const field = await contextAs(browser, baseURL!, "sept.field1", phone);
    const fp = await field.newPage();
    await fp.goto(`/field/jobs/${id}`);
    await fp.getByRole("button", { name: /Deliver this order|Start job/ }).click();
    await fp.getByRole("button", { name: "Complete", exact: true }).click();
    await fp.getByRole("button", { name: "Yes, complete" }).click();
    await expect(fp.getByText("This job is completed.")).toBeVisible();
    expect(stageTag(id)).toBe("completed");
    await field.close();
  } finally {
    await jobSettings(page, { assignedOnly: false });
    await ctx.close();
  }
  expect(
    sql(
      `select is_completion_assigned_only from public.tenant_settings where tenant_id = '${SEPT_TENANT_ID}'`,
    ),
  ).toBe("f");
});

test("R7: whether drivers may record payments is the role's own Record payments permission (DL-013)", () => {
  // Built-in Delivery driver role in Demo Healthcare: a driver role, with Record payments at "own".
  const row = sql(
    `select r.is_driver || ':' || coalesce(rp.scope, 'none') from public.roles r
     left join public.role_permissions rp on rp.role_id = r.id and rp.permission_key = 'money.record_payment' and rp.is_granted
     where r.tenant_id = 'd1000000-0000-4000-8000-000000000000' and r.name = 'Delivery driver'`,
  );
  expect(row).toBe("true:own");
});

test("R2: a company can add any number of its own stages, and the board shows them", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "sept.owner", {
    viewport: { width: 1366, height: 900 },
  });
  const page = await ctx.newPage();
  const name = `Packed ${Date.now() % 100000}`;
  await page.goto("/settings/stages");
  await page.getByRole("button", { name: "Add stage" }).click();
  const d = page.getByRole("dialog");
  await d.getByRole("textbox", { name: "Stage name" }).fill(name);
  await d.getByRole("button", { name: "Save" }).click();
  await expect(page.getByRole("cell", { name, exact: true })).toBeVisible();
  await page.goto(`/jobs?w=${ws}`);
  await expect(page.getByRole("region", { name: new RegExp(`^${name}`) })).toBeVisible();
  // Put it back: stages are never deleted, only hidden.
  await page.goto("/settings/stages");
  await page.getByRole("switch", { name: `Select row: ${name}: Shown` }).click();
  await expect
    .poll(() => sql(`select is_hidden from public.workspace_stages where name = '${name}'`))
    .toBe("t");
  await ctx.close();
});
