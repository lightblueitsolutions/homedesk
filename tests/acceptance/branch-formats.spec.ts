import { expect, test } from "@playwright/test";
import { W, contextAs, expectNoSidewaysScroll, firstEntry, freshMobile, sql } from "./helpers";
import { untilLive } from "../e2e/live";

// Pages about one record print on the clock of the record's own branch (DL-5410), and the page of
// who read an announcement opens: it printed with a browser-only function from a server page.
const TENANT = "d1000000-0000-4000-8000-000000000000";
const CHILD = "d1b00000-0000-4000-8000-000000000002";
const OWNER = "d1c00000-0000-4000-8000-000000000001";

test("an order, a lead and the job sheet follow their branch; who has read opens", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(90_000);
  const ctx = await contextAs(browser, baseURL!, "demo.owner", {
    viewport: { width: 1280, height: 900 },
  });
  const page = await ctx.newPage();
  const mobile = freshMobile();
  const { id } = await firstEntry(page, W.pharmacy, {
    mobile,
    name: "Branch Clock",
    needs: "One box",
  });
  const lead = sql(
    `insert into public.leads (tenant_id, branch_id, owner_staff_id, mobile, name, next_call_at)
     values ('${TENANT}', '${CHILD}', '${OWNER}', '+91${freshMobile()}', 'Branch Clock Lead', '2027-01-15 08:05+00')
     returning id`,
  );
  const note = sql(
    `insert into public.announcements (tenant_id, title, message, show_from, show_until, created_by)
     values ('${TENANT}', 'Branch clock', 'Test', now() - interval '2 days', now() - interval '1 day', '${OWNER}')
     returning id`,
  );
  try {
    // The order is moved to the second branch, which keeps its own time zone and clock.
    sql(`begin; set local session_replication_role = replica;
      update public.jobs set branch_id = '${CHILD}', is_pending_lead = false,
        stage_id = coalesce(stage_id, (select s.id from public.workspace_stages s where s.workspace_id = '${W.pharmacy}' and s.tag = 'new' order by s.sort_order limit 1)),
        created_at = '2026-12-01 20:05+00', stage_changed_at = '2026-12-01 20:05+00' where id = '${id}';
      update public.branches set uses_own_format = true, override_time_zone = 'Asia/Dubai', override_time_format = '24h' where id = '${CHILD}';
      commit;`);
    await page.goto(`/jobs/${id}`);
    const main = page.getByRole("main");
    await expect(main.getByRole("heading", { level: 1 })).toBeVisible();
    await expect(main).not.toContainText(/\d:\d\d [AP]M/);

    await page.goto(`/leads/${lead}`);
    await expect(main).toContainText("12:05");
    await expect(main).not.toContainText(/\d:\d\d [AP]M/);
    // The box for the next call shows the same moment as the text.
    const edit = main.getByRole("button", { name: "Edit lead details" });
    await untilLive(edit);
    await edit.click();
    await expect(page.locator('input[type="datetime-local"]').last()).toHaveValue(
      "2027-01-15T12:05",
    );

    await page.goto(`/today/sheet?b=${CHILD}`);
    await expect(main.getByRole("heading", { level: 1 })).toBeVisible();
    await expect(main).not.toContainText(/\d:\d\d [AP]M/);

    await page.goto(`/announcements/${note}`);
    await expect(page.getByRole("heading", { name: /Branch clock/ })).toBeVisible();
    for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "who read");
  } finally {
    sql(
      `update public.branches set uses_own_format = false, override_time_zone = null, override_time_format = null where id = '${CHILD}'`,
    );
    sql(`begin; set local session_replication_role = replica;
      delete from public.leads where id = '${lead}';
      delete from public.announcements where id = '${note}'; commit;`);
    await ctx.close();
  }
});
