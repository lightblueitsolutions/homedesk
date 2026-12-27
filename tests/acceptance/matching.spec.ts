import { readFile, writeFile } from "node:fs/promises";
import { expect, test, type Page } from "@playwright/test";
import { makeXlsx } from "../../src/core/files/test-zip";
import { contextAs, expectNoSidewaysScroll, sql, W } from "./helpers";
import { DEMO_TENANT, staffIds } from "../e2e/people";
import { untilLive } from "../e2e/live";

// Bill matching (M6, DL-6000): a real Excel file through the real page, by the people who may.
const NORTH = "d1b00000-0000-4000-8000-000000000001";
// A month of its own, long before the demo company's orders.
const FROM = "2024-03-01";
const TO = "2024-03-31";
const BILLS = [
  ["MT-1", "100.00"],
  ["MT 2", "250.50"],
  ["MT-3", "75.00"],
] as const;

const billsNow = () =>
  sql(
    `select md5(string_agg(i::text, '|' order by i.id)) from public.invoice_rows i where i.tenant_id = '${DEMO_TENANT}'`,
  );

test.beforeAll(() => {
  // The business day of a bill is written by the product, so these are placed directly.
  sql(`begin; set local session_replication_role = replica;
    delete from public.invoice_rows where business_date between '${FROM}' and '${TO}';
    insert into public.jobs (id, tenant_id, branch_id, workspace_id, job_number, customer_id, order_source, requested_on, needs_text, stage_id, first_entry_by, created_by)
    select ('d1e0a600-0000-4000-8000-00000000000' || g)::uuid, '${DEMO_TENANT}', '${NORTH}', '${W.pharmacy}', 'PD-9860' || lpad(g::text, 2, '0'),
           'd1d00000-0000-4000-8000-000000000001', 'phone', '${FROM}', 'Matching test',
           (select id from public.workspace_stages where workspace_id = '${W.pharmacy}' and tag = 'new' limit 1), '${staffIds["demo.reception"]}', '${staffIds["demo.reception"]}'
    from generate_series(1, 3) g on conflict (id) do nothing;
    insert into public.invoice_rows (tenant_id, branch_id, job_id, bill_id, row_kind, invoice_number, amount, business_date, request_key, created_by)
    select '${DEMO_TENANT}', '${NORTH}', j, j, 'invoice', v.number, v.amount, '2024-03-15', gen_random_uuid(), '${staffIds["demo.reception"]}'
    from (values ${BILLS.map(([n, a], i) => `(('d1e0a600-0000-4000-8000-00000000000' || ${i + 1})::uuid, '${n}', ${a})`).join(", ")}) v(j, number, amount);
    commit;`);
});

const s = (ref: string, text: string) => `<c r="${ref}" t="inlineStr"><is><t>${text}</t></is></c>`;
const n = (ref: string, v: number, style = 0) => `<c r="${ref}" s="${style}"><v>${v}</v></c>`;
// 45366 is 15 March 2024.
const line = (r: number, bill: string, amount: number, day = 45366) =>
  `<row r="${r}">${s(`A${r}`, bill)}${s(`B${r}`, "Someone")}${n(`C${r}`, amount)}${n(`D${r}`, day, 1)}</row>`;
const workbook = Buffer.from(
  makeXlsx(
    [
      {
        name: "Sales",
        data:
          `<row r="1">${s("A1", "Sales register")}</row>` +
          `<row r="3">${s("A3", "Bill No")}${s("B3", "Party")}${s("C3", "Net Amount")}${s("D3", "Bill Date")}</row>` +
          line(4, "mt-1", 100) +
          line(5, "MT2", 260.5) +
          line(6, "MT-9", 40) +
          line(7, "MT-10", 5) +
          line(8, "MT-10", 5) +
          line(9, "MT-4", 9, 45290),
      },
    ],
    {
      styles: '<styleSheet><cellXfs><xf numFmtId="0"/><xf numFmtId="14"/></cellXfs></styleSheet>',
    },
  ),
);

async function choose(page: Page) {
  await page.goto("/money/matching");
  const file = page.getByLabel("Bill list from the billing software");
  await untilLive(file);
  const place = page.getByRole("combobox", { name: /Branch/ });
  if (await place.isVisible()) await place.selectOption(NORTH);
  await file.setInputFiles({
    name: "march.xlsx",
    mimeType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
    buffer: workbook,
  });
  await expect(page.getByText("Check the columns")).toBeVisible();
}

for (const [who, width] of [
  ["demo.cashier", 360],
  ["demo.manager", 768],
  ["demo.owner", 1280],
] as const) {
  test(`${who} matches a file at ${width}px, and no bill changes`, async ({ browser, baseURL }) => {
    test.setTimeout(90_000);
    const ctx = await contextAs(browser, baseURL!, who, { viewport: { width, height: 900 } });
    const page = await ctx.newPage();
    const errors: string[] = [];
    page.on("pageerror", (e) => errors.push(e.message));
    const before = billsNow();
    try {
      await choose(page);
      await expect(page.getByLabel(/^First bill date/)).toHaveValue("2023-12-30");
      await page.getByLabel(/^First bill date/).fill(FROM);
      await page.getByLabel(/^Last bill date/).fill(TO);
      await expect(page.getByText("1 line is outside these dates")).toBeVisible();
      for (const w of [360, 768, 1280]) await expectNoSidewaysScroll(page, w, "the columns step");
      await page.setViewportSize({ width, height: 900 });
      await page.getByRole("button", { name: "Match", exact: true }).click();
      await page.waitForURL(/\/money\/matching\/[0-9a-f-]{36}/);

      const tabs = page.getByRole("navigation", { name: "Results" });
      await expect(tabs.getByRole("link", { name: /^Match 1/ })).toBeVisible();
      await expect(tabs.getByRole("link", { name: /^Amount differs 1/ })).toHaveAttribute(
        "aria-current",
        "page",
      );
      const main = page.getByRole("main");
      await expect(main).toContainText("Written MT 2 in HomeDesk");
      await expect(main).toContainText("₹10.00");
      await expect(main).toContainText("1 line of the file outside these dates was left out.");
      for (const w of [360, 768, 1280]) await expectNoSidewaysScroll(page, w, "the result");
      await page.setViewportSize({ width, height: 900 });

      // The whole result as a file: only with "Download all reports" as well, which the Owner has.
      const excel = page.getByRole("button", { name: "Excel", exact: true });
      if (who === "demo.owner") {
        for (const [name, start] of [
          ["PDF", "%PDF-"],
          ["Excel", "PK"],
          ["CSV", "\uFEFF"],
        ] as const) {
          const [file] = await Promise.all([
            page.waitForEvent("download"),
            page.getByRole("button", { name, exact: true }).click(),
          ]);
          expect(file.suggestedFilename()).toMatch(
            /^bill-matching-2024-03-01-to-2024-03-31\.(pdf|xlsx|csv)$/,
          );
          const text = await readFile(await file.path(), "utf8");
          expect(text.startsWith(start)).toBe(true);
          if (name === "CSV")
            for (const part of ["MT2,MT 2,", ",260.50,250.50,10.00,PD-986002", "MT-9,", "MT-3,"])
              expect(text).toContain(part);
        }
      } else {
        await expect(excel).toHaveCount(0);
        const id = page.url().split("/").pop()!.split("?")[0];
        const refused = await page.evaluate(
          async (at) =>
            (
              await fetch(at, {
                method: "POST",
                headers: { "Content-Type": "application/json" },
                body: '{"format":"csv"}',
              })
            ).status,
          `/api/matching/${id}/file`,
        );
        expect(refused).toBe(403);
      }

      await tabs.getByRole("link", { name: /^Only in HomeDesk 1/ }).click();
      await page.waitForURL(/show=homedesk_only/);
      await expect(main).toContainText("MT-3");
      await tabs.getByRole("link", { name: /^Only in billing 1/ }).click();
      await page.waitForURL(/show=billing_only/);
      await expect(main).toContainText("MT-9");
      await tabs.getByRole("link", { name: /^Repeated in the file 1/ }).click();
      await page.waitForURL(/show=duplicate/);
      await expect(main).toContainText("7, 8");
      await tabs.getByRole("link", { name: /^Amount differs 1/ }).click();
      await page.waitForURL(/show=amount_differs/);
      await main.getByRole("link", { name: "PD-986002" }).click();
      await page.waitForURL(/\/jobs\/d1e0a600/);
      await expect(page.getByRole("main")).toContainText("PD-986002");

      // The result is kept, and the columns are known the next time.
      await page.goto("/money/matching");
      await expect(page.getByRole("link", { name: /march\.xlsx/ }).first()).toContainText(
        "4 to look at",
      );
      await choose(page);
      await expect(page.getByText("Filled in from last time.")).toBeVisible();
      expect(billsNow()).toBe(before);
      expect(errors).toEqual([]);
    } finally {
      await ctx.close();
    }
  });
}

test("a file that is refused can be repaired and chosen again under its own name", async ({
  browser,
  baseURL,
}, info) => {
  const ctx = await contextAs(browser, baseURL!, "demo.manager");
  const page = await ctx.newPage();
  await page.goto("/money/matching");
  const file = page.getByLabel("Bill list from the billing software");
  await untilLive(file);
  const path = info.outputPath("bills.csv");
  await writeFile(path, "<html><table></table></html>");
  await file.setInputFiles(path);
  await expect(page.getByRole("alert").filter({ hasText: "web page" })).toBeVisible();
  await writeFile(path, "Bill No,Net\nS-1,5\n");
  await file.setInputFiles(path);
  await expect(page.getByText("1 line · total ₹5.00")).toBeVisible();
  await expect(page.getByRole("group", { name: "Check the columns" })).toBeFocused();
  await ctx.close();
});

test("who may not match has no menu row and no page, and a result is not theirs to open", async ({
  browser,
  baseURL,
}) => {
  const id = sql(
    `select id from public.reconciliation_uploads where tenant_id = '${DEMO_TENANT}' order by created_at desc limit 1`,
  );
  for (const who of ["demo.reception", "demo.field1"]) {
    const ctx = await contextAs(browser, baseURL!, who, { viewport: { width: 1280, height: 900 } });
    const page = await ctx.newPage();
    for (const path of ["/money/matching", `/money/matching/${id}`]) {
      await page.goto(path);
      // The loading frame shows first, then the person is sent to their own first page.
      await page.waitForURL((u) => !u.pathname.includes("matching"));
      await expect(page.getByText("Check the columns")).toHaveCount(0);
      await expect(page.locator('a[href="/money/matching"]')).toHaveCount(0);
    }
    await ctx.close();
  }
  const other = await contextAs(browser, baseURL!, "sept.owner");
  const page = await other.newPage();
  await page.goto(`/money/matching/${id}`);
  await expect(page.getByText("This result does not exist, or you may not see it.")).toBeVisible();
  await other.close();
});
