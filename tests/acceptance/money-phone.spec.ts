import { randomUUID } from "node:crypto";
import { expect, test } from "@playwright/test";
import { contextAs, sql } from "./helpers";

// Cash in hand on a phone, with cash that is overdue (DL-5412). The overdue line is the longest text
// on the page, so without it the page looks fine at every width.
const TENANT = "d1000000-0000-4000-8000-000000000000";
const payment = randomUUID();
// Payments can never be changed or removed in the product. On this test database only, the row is
// written with its true age and taken out again with the rules off.
const raw = (statement: string) =>
  sql(`begin; set local session_replication_role = replica; ${statement}; commit;`);

test.beforeAll(() => {
  raw(`insert into public.payments (id, tenant_id, branch_id, job_id, bill_id, kind, payment_mode_id, is_cash_like, amount,
         collected_by_staff_id, is_desk_collection, business_date, request_key, created_at, created_by)
       select '${payment}', j.tenant_id, j.branch_id, j.id, gen_random_uuid(), 'final', m.id, true, 123456.75, s.id, false,
              current_date - 6, gen_random_uuid(), now() - interval '6 days', s.id
       from (select id, tenant_id, branch_id from public.jobs where tenant_id = '${TENANT}' order by job_number limit 1) j
       cross join (select id from public.payment_modes where tenant_id = '${TENANT}' and is_cash_like limit 1) m
       cross join (select id from public.staff_profiles where tenant_id = '${TENANT}' and username = 'demo.field2') s`);
});
test.afterAll(() => {
  raw(`delete from public.payments where id = '${payment}'`);
});

test("cash in hand never moves sideways, also with overdue cash", async ({ browser, baseURL }) => {
  const context = await contextAs(browser, baseURL!, "demo.field2", {
    viewport: { width: 360, height: 740 },
    hasTouch: true,
    isMobile: true,
  });
  const page = await context.newPage();
  await page.goto("/field/cash");
  await expect(page.getByText(/1,23,456\.75 held for more than/)).toBeVisible();
  for (const width of [320, 360, 768]) {
    await page.setViewportSize({ width, height: 740 });
    // Nothing is wider than the screen, whether or not a parent cuts it off.
    const wide = await page.evaluate(() =>
      [...document.querySelectorAll("main *, main")]
        .filter((e) => {
          const box = e.getBoundingClientRect();
          return (
            box.width > 0 &&
            (box.right > document.documentElement.clientWidth + 0.5 || box.left < -0.5)
          );
        })
        .map((e) => `${e.tagName}.${e.className}`),
    );
    expect(wide, `at ${width}`).toEqual([]);
    const over = await page.evaluate(
      () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
    );
    expect(over, `sideways at ${width}`).toBeLessThanOrEqual(0);
  }
  await context.close();
});
