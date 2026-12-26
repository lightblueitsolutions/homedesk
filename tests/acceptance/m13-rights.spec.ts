import { expect, test } from "@playwright/test";
import { contextAs, sql } from "./helpers";

// Final checks (M13): the rights that only open a screen of the Settings. Everything else a right does is
// tried in supabase/tests/database/99_m13_permission_walk.test.sql, which names these twelve.

const SCREENS: Array<[right: string, path: string]> = [
  ["settings.complaint_rules.view", "/settings/complaints"],
  ["settings.custom_fields.view", "/settings/custom-fields"],
  ["settings.customer_flags.view", "/customers/flags"],
  ["settings.delay_alerts.view", "/settings/delay-alerts"],
  ["settings.order_uploads.view", "/settings/uploads"],
  // Every person of the company sees the payment modes (Phase 1 section 5.5), so "without" is not asked.
  ["settings.payment_modes.view", "/settings/payment-modes"],
  ["settings.photo_checklist.view", "/settings/photo-checklist"],
  ["settings.quick_entry.view", "/settings/quick-entry"],
  ["settings.staff_document_types.view", "/settings/staff-document-types"],
  ["settings.stages.view", "/settings/stages"],
  ["settings.templates.view", "/settings/message-templates"],
  ["settings.transport.view", "/settings/transport"],
  // Their other rights are in the walk; here only what a person sees who may look and not change.
  ["settings.external_drivers.view", "/settings/external-drivers"],
  ["settings.workspaces.view", "/settings/workspaces"],
  ["settings.loyalty.view", "/settings/loyalty"],
  ["settings.vehicles.view", "/settings/vehicles"],
  ["settings.referrals.view", "/settings/referrals"],
  ["settings.booking_rules.view", "/settings/booking-link"],
  ["settings.vouchers.view", "/settings/vouchers"],
  ["settings.delivery_offers.view", "/settings/delivery-offers"],
  ["settings.memberships.view", "/settings/memberships"],
];
const TENANT = "d1000000-0000-4000-8000-000000000000";
const ROLE = "d1e00000-0000-4000-8000-0000000007c1";
const PERSON = "d1c00000-0000-4000-8000-000000000005";

test("a screen of the Settings opens with its own right, only to look, and not without it", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(240_000);
  const roleBefore = sql(`select role_id from public.staff_profiles where id = '${PERSON}'`);
  const setRole = (id: string) =>
    sql(`begin; set local session_replication_role = replica;
         update public.staff_profiles set role_id = '${id}' where id = '${PERSON}'; commit`);
  sql(`insert into public.roles (id, tenant_id, name) values ('${ROLE}', '${TENANT}', 'One screen')
       on conflict (id) do nothing;
       insert into public.role_permissions (tenant_id, role_id, permission_key, scope, is_granted)
       select '${TENANT}', '${ROLE}', key, 'full', false from public.permission_keys
       on conflict do nothing`);
  setRole(ROLE);
  try {
    const ctx = await contextAs(browser, baseURL!, "demo.verifier");
    const page = await ctx.newPage();
    const wrong: string[] = [];
    for (const [right, path] of SCREENS) {
      for (const has of [false, true]) {
        // The kinds of customer flags sit in the customers area, which asks for its own right first.
        const also = path === "/customers/flags" ? "customers.view" : "";
        sql(`update public.role_permissions
             set is_granted = permission_key = '${also}' or (${has} and permission_key = '${right}')
             where role_id = '${ROLE}'`);
        await page.goto(path);
        await page.waitForLoadState("networkidle").catch(() => {});
        const at = new URL(page.url()).pathname;
        if ((at === path) !== has && (has || path !== "/settings/payment-modes"))
          wrong.push(`${path} ${has ? "with" : "without"} it: ${at}`);
        if (has) {
          // Every button, switch and box that would change something, in the page and its top bar.
          const change = page
            .locator("main, header")
            .locator("button, [role=switch], input, textarea")
            .filter({ visible: true });
          const n = await change.evaluateAll(
            (all) =>
              all.filter(
                (e) =>
                  !e.matches(":disabled, [aria-disabled=true]") &&
                  (e.matches("[role=switch], input:not([type=search]), textarea") ||
                    /^(Save|Add|New|Edit|Deactivate|Remove|Delete)\b/.test(
                      (e.getAttribute("aria-label") ?? e.getAttribute("title") ?? "") ||
                        (e as HTMLElement).innerText.trim(),
                    )),
              ).length,
          );
          if (n) wrong.push(`${path}: ${n} ways to change something`);
        }
      }
    }
    await ctx.close();
    expect(wrong, wrong.join("\n")).toEqual([]);
  } finally {
    setRole(roleBefore);
  }
});
