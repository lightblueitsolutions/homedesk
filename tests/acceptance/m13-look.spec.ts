import { expect, test, type Page } from "@playwright/test";
import {
  W,
  contextAs,
  expectNoSidewaysScroll,
  fillAddress,
  firstEntry,
  freshMobile,
  phone,
  sql,
} from "./helpers";
import { DEMO_TENANT, signIn } from "../e2e/people";
import { untilLive } from "../e2e/live";
import { routes } from "../e2e/routes";

// What each screen was promised to look and behave like (M13, docs/feature-ledger.md): the letter
// type, the switches, the menu, the sounds, the slip, the plan. Each test names the rows it proves.
test.use({ actionTimeout: 15_000 });

const desk = { viewport: { width: 1280, height: 900 } };
const id = (q: string) => sql(q).split("\n")[0]!;

/** The pending lead alert may drop over the top of a page at any moment: close it when it does. */
const closeAlerts = (page: Page) =>
  page.addLocatorHandler(page.getByRole("button", { name: "Dismiss" }).first(), (b) => b.click());

/** The first colour in a computed style, as red, green and blue. */
const rgb = (text: string) =>
  (text.match(/rgba?\(([^)]+)\)/)?.[1] ?? "").split(",").slice(0, 3).map(Number) as [
    number,
    number,
    number,
  ];

test("C1-004, C1-009, C1-010, C1-012, C1-026: one name, one letter type, light, with Back, Refresh and the logo on every screen", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(120_000);
  // The person's own computer prefers dark: the product still opens light.
  const ctx = await contextAs(browser, baseURL!, "demo.owner", { ...desk, colorScheme: "dark" });
  const page = await ctx.newPage();
  for (const path of [
    "/customers",
    "/leads",
    "/money/cash",
    "/reports",
    // The Settings address leads on to its first page by itself.
    "/settings/company",
    `/jobs/new?w=${W.pharmacy}`,
  ]) {
    await page.goto(path);
    await expect(page).toHaveTitle(/HomeDesk$/);
    const bar = page.locator(".app-topbar");
    await expect(bar.getByRole("button", { name: "Back" })).toBeVisible();
    await expect(bar.getByRole("button", { name: "Refresh" })).toBeVisible();
    const look = await page.evaluate(async () => {
      await document.fonts.ready;
      const odd = [...document.querySelectorAll("main *, nav *")]
        .filter((el) => el.textContent?.trim())
        .map((el) => getComputedStyle(el).fontFamily)
        .filter((f) => !/^"?Inter/i.test(f));
      return {
        odd: [...new Set(odd)],
        loaded: [...document.fonts].some(
          (f) => /^"?Inter"?$/i.test(f.family) && f.status === "loaded",
        ),
        paper: getComputedStyle(document.body).backgroundColor,
      };
    });
    expect(look.odd, path).toEqual([]);
    expect(look.loaded, path).toBe(true);
    expect(Math.min(...rgb(look.paper).slice(0, 3)), path).toBeGreaterThan(220);
  }
  await page.goto("/customers");
  await page.getByRole("link", { name: "Go to my landing page" }).click();
  await expect(page).toHaveURL(/\/$/);
  await ctx.close();
});

test("C1-012: no page has another letter type", async ({ browser, baseURL }) => {
  test.setTimeout(400_000);
  const signedIn = { owner: "demo.owner", staff: "demo.owner", field: "demo.field1" } as const;
  const wrong: string[] = [];
  for (const who of ["owner", "staff", "field"] as const) {
    const ctx = await contextAs(browser, baseURL!, signedIn[who], desk);
    const page = await ctx.newPage();
    for (const route of routes.filter((r) => r.as === who)) {
      await page.goto(route.path);
      // Codes that are read letter by letter have figures of one width on purpose.
      const odd = await page.evaluate(() =>
        [...document.querySelectorAll("body *")]
          .filter((el) => el.textContent?.trim() && el.getClientRects().length > 0)
          .filter((el) => !/^("?Inter|ui-monospace)/i.test(getComputedStyle(el).fontFamily))
          .map((el) => `${el.tagName}.${el.className}`),
      );
      if (odd.length) wrong.push(`${route.path}: ${[...new Set(odd)].join(", ")}`);
    }
    await ctx.close();
  }
  expect(wrong).toEqual([]);
});

test("C1-015: a switch is green and right when on, grey and left when off, and says so", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const page = await ctx.newPage();
  await page.goto("/jobs/new?w=" + W.pharmacy);
  await untilLive(page.getByRole("button", { name: "Save entry" }));
  const one = page.getByRole("switch", { name: "Mobile number pending" });
  const look = () =>
    one.evaluate((el) => {
      const track = el.querySelector(".hd-toggle__track")!;
      const knob = track.querySelector(".hd-toggle__thumb")!;
      return {
        colour: getComputedStyle(track).backgroundColor,
        image: getComputedStyle(track).backgroundImage,
        knob: knob.getBoundingClientRect().x - track.getBoundingClientRect().x,
        text: el.textContent ?? "",
      };
    });
  await expect(one).toHaveAttribute("aria-checked", "false");
  const off = await look();
  await one.click();
  await expect(one).toHaveAttribute("aria-checked", "true");
  await page.waitForTimeout(500);
  const on = await look();
  const [r, g, b] = rgb(on.image === "none" ? on.colour : on.image);
  expect(g).toBeGreaterThan(Math.max(r, b));
  const grey = rgb(off.colour).slice(0, 3);
  expect(Math.max(...grey) - Math.min(...grey)).toBeLessThan(25);
  expect(on.knob).toBeGreaterThan(off.knob);
  expect(off.text).toContain("Off");
  expect(on.text).toContain("On");
  await ctx.close();
});

test("C1-018, C1-019, C1-020, C1-021: the menu names each screen once, each workspace has its row, and Settings has its own page with a search", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const page = await ctx.newPage();
  await page.goto("/customers");
  const menu = page.getByRole("navigation", { name: "Main menu" });
  await untilLive(menu.getByRole("button", { name: "Directory" }));
  const folded = menu.getByRole("button", { expanded: false });
  while ((await folded.count()) > 0) await folded.first().click();
  const names = (await menu.locator("li button").allTextContents()).map((x) =>
    x.replace(/\d+$/, "").trim(),
  );
  expect(names.length).toBeGreaterThan(20);
  expect(names.filter((n, i) => names.indexOf(n) !== i)).toEqual([]);
  for (const w of ["Pharmacy delivery", "Lab sample collection", "Injection visit"])
    expect(names.filter((n) => n === w)).toHaveLength(1);
  expect(await menu.locator(":scope > div > div > ul > li > button:not(:has(svg))").count()).toBe(
    0,
  );
  await menu.getByRole("button", { name: "Settings", exact: true }).click();
  await expect(page).toHaveURL(/\/settings/);
  const find = page.locator("main").getByRole("searchbox").first();
  await untilLive(find);
  await find.fill("sound");
  await expect(page.locator("main").getByRole("link", { name: /sound/i }).first()).toBeVisible();
  await ctx.close();
});

test("C1-025: a button answers the mouse", async ({ browser, baseURL }) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const page = await ctx.newPage();
  await page.goto("/customers");
  const button = page.getByRole("button", { name: "Refresh" }).first();
  await untilLive(button);
  const look = () =>
    button.evaluate((el) => {
      const s = getComputedStyle(el);
      return [s.backgroundColor, s.backgroundImage, s.boxShadow, s.transform, s.color].join("|");
    });
  const before = await look();
  await button.hover();
  await expect.poll(look).not.toBe(before);
  await ctx.close();
});

test("C1-031, C1-042: a first entry is short, and a pasted map link shows on a good-sized map", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.reception", desk);
  const page = await ctx.newPage();
  await page.goto(`/jobs/new?w=${W.pharmacy}`);
  await untilLive(page.getByRole("button", { name: "Save entry" }));
  const tall = await page.evaluate(() => {
    const main = document.querySelector("main")!;
    return Math.max(main.scrollHeight, document.documentElement.scrollHeight) / innerHeight;
  });
  expect(tall).toBeLessThan(2);
  await page.getByRole("button", { name: "Google Maps link", exact: true }).click();
  await page
    .getByRole("textbox", { name: /Google Maps link/ })
    .fill("https://www.google.com/maps?q=9.931200,76.267300");
  const map = page.locator(".leaflet-container").first();
  await expect(map).toBeVisible();
  const size = (await map.boundingBox())!;
  expect(size.width).toBeGreaterThan(280);
  expect(size.height).toBeGreaterThan(180);
  for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "entry map");
  await ctx.close();
});

test("C1-048, C1-078, C1-079, P1A-190: a pending lead is dialled from the board, and its slip tells an outside driver everything", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const page = await ctx.newPage();
  const mobile = freshMobile();
  const order = await firstEntry(page, W.pharmacy, { mobile, name: "Slip Person", needs: "Box" });
  await page.goto(`/jobs?w=${W.pharmacy}`);
  const call = page
    .locator(`main a[href="tel:+91${mobile}"]`)
    .first()
    .locator(".jobs-dial__number");
  await expect(call).toBeVisible();
  expect(
    await call.evaluate((el) => parseFloat(getComputedStyle(el).fontSize)),
  ).toBeGreaterThanOrEqual(17);
  await page.goto(`/jobs/${order.id}/slip`);
  const slip = page.locator("main");
  for (const text of ["Slip Person", mobile.slice(0, 5), "12 Acceptance Street", "Box"])
    await expect(slip).toContainText(text);
  await expect(slip).toContainText(/PAID|COLLECT|AMOUNT NOT ENTERED/);
  await expect(slip).toContainText(id(`select job_number from public.jobs where id='${order.id}'`));
  await ctx.close();
});

test("C1-052, C1-053, C2-112: at least ten sounds, and pressing one makes a sound", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const page = await ctx.newPage();
  // Counts the notes that the browser's own sound machine really starts.
  await page.addInitScript(() => {
    const w = window as unknown as { notes: number };
    w.notes = 0;
    const start = OscillatorNode.prototype.start;
    OscillatorNode.prototype.start = function (...a) {
      if (this.context.state === "running") w.notes += 1;
      return start.apply(this, a);
    };
  });
  await page.goto("/settings/lead-sound");
  const pick = page.getByRole("combobox", { name: /Sound$/ }).first();
  await untilLive(pick);
  const sounds = await pick.locator("option").allTextContents();
  expect(new Set(sounds).size).toBeGreaterThanOrEqual(10);
  await pick.selectOption({ index: 3 });
  await page.getByRole("button", { name: `Play ${sounds[3]}` }).click();
  await expect
    .poll(() => page.evaluate(() => (window as unknown as { notes: number }).notes))
    .toBeGreaterThan(0);
  await expect(
    page.getByRole("switch", { name: /Play a sound for new pending leads/ }).first(),
  ).toBeVisible();
  await ctx.close();
});

test("C2-042, C2-043: the sign-in page has its form beside a green panel with the logo", async ({
  browser,
}) => {
  const ctx = await browser.newContext({ ...desk, storageState: { cookies: [], origins: [] } });
  const page = await ctx.newPage();
  await page.goto("/sign-in");
  const form = (await page.locator("form").first().boundingBox())!;
  const panel = page.locator(".auth-panel");
  await expect(panel).toBeVisible();
  const side = (await panel.boundingBox())!;
  expect(side.x).toBeGreaterThanOrEqual(form.x + form.width);
  const paint = (one: string) =>
    page.locator(one).evaluate((el) => getComputedStyle(el).backgroundImage);
  const [r, g, b] = rgb(await paint(".auth-panel"));
  expect(g).toBeGreaterThan(Math.max(r, b));
  await expect(panel.locator(".auth-frame svg, .auth-frame img").first()).toBeVisible();
  await ctx.close();
});

test("C2-116: a filter keeps the place and the typing", async ({ browser, baseURL }) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const page = await ctx.newPage();
  await page.goto("/customers");
  await closeAlerts(page);
  const find = page.locator("main").getByRole("searchbox").first();
  await untilLive(find);
  await page.evaluate(() => {
    (window as unknown as { same: boolean }).same = true;
  });
  await find.pressSequentially("Anita", { delay: 60 });
  await expect(page.locator("main")).toContainText("Anita Varghese");
  await expect(find).toHaveValue("Anita");
  await expect(find).toBeFocused();
  expect(await page.evaluate(() => (window as unknown as { same?: boolean }).same)).toBe(true);
  await ctx.close();
});

test("P1B-177: one of a few options is chosen with buttons side by side", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const page = await ctx.newPage();
  await page.goto(
    `/customers/${id(`select id from public.customers where tenant_id='${DEMO_TENANT}' and name='Anita Varghese'`)}`,
  );
  const first = (await page.getByRole("button", { name: "Male", exact: true }).boundingBox())!;
  const second = (await page.getByRole("button", { name: "Female", exact: true }).boundingBox())!;
  expect(second.y).toBeCloseTo(first.y, 0);
  expect(second.x).toBeGreaterThan(first.x);
  await ctx.close();
});

test("P1B-227: the day's list prints on plain paper, without the menu", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const page = await ctx.newPage();
  await page.goto("/today/sheet");
  await expect(page.locator("main")).toBeVisible();
  await page.emulateMedia({ media: "print" });
  await expect(page.getByRole("navigation", { name: "Main menu" })).toBeHidden();
  await expect(page.locator(".app-topbar")).toBeHidden();
  // A4 at 96 dots to the inch, less the edges.
  await page.setViewportSize({ width: 718, height: 1000 });
  expect(
    await page.evaluate(
      () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
    ),
  ).toBeLessThanOrEqual(0);
  const file = await page.pdf({ format: "A4" });
  expect(file.subarray(0, 4).toString()).toBe("%PDF");
  await ctx.close();
});

test("P3-016, P3-111: the Owner sees the SMS balance and shares, copies and changes a booking link", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", {
    ...desk,
    permissions: ["clipboard-read", "clipboard-write"],
  });
  const page = await ctx.newPage();
  await page.goto("/settings/sms");
  await expect(page.locator("main")).toContainText(/credits/i);
  await page.goto("/settings/booking-link");
  await closeAlerts(page);
  const on = page.getByRole("switch", { name: "This branch's link" }).first();
  await untilLive(on);
  if ((await on.getAttribute("aria-checked")) !== "true") await on.click();
  await page.getByRole("button", { name: "Save", exact: true }).first().click();
  const fresh = page.getByRole("button", { name: "Make a new link" }).first();
  await fresh.click();
  await page.getByRole("button", { name: "Yes, make a new link" }).click();
  await expect(page.getByRole("button", { name: "Yes, make a new link" })).toHaveCount(0);
  const copy = page.getByRole("button", { name: "Copy link" }).first();
  await copy.click();
  const link = await page.evaluate(() => navigator.clipboard.readText());
  expect(link).toMatch(/^https?:\/\/.+\/\S{8,}$/);
  await expect(page.getByRole("link", { name: "Share on WhatsApp" }).first()).toHaveAttribute(
    "href",
    /^https:\/\/wa\.me\//,
  );
  const visitor = await browser.newContext({
    ...phone,
    storageState: { cookies: [], origins: [] },
  });
  const open = await visitor.newPage();
  await open.goto(new URL(new URL(link).pathname, baseURL!).toString());
  await expect(open.locator("body")).toContainText("HomeDesk");
  await visitor.close();
  await ctx.close();
});

test("P3-072: the customer's page shows points, prepaid money, Pay Later, visits and free delivery together", async ({
  browser,
  baseURL,
}) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const page = await ctx.newPage();
  sql(`update public.loyalty_settings set is_loyalty_on = true where tenant_id = '${DEMO_TENANT}';
    update public.tenant_settings set is_pay_later_on = true where tenant_id = '${DEMO_TENANT}';
    insert into public.membership_packages (tenant_id, name, kind, visit_workspace_ids, visits, price_amount)
    values ('${DEMO_TENANT}', 'Ten visits ${Date.now()}', 'visit_bundle', array['${W.pharmacy}']::uuid[], 10, 900)`);
  await page.goto(
    `/customers/${id(`select id from public.customers where tenant_id='${DEMO_TENANT}' and name='Anita Varghese'`)}`,
  );
  for (const part of [
    /points/i,
    /prepaid/i,
    /Pay Later/,
    /visits left|memberships?/i,
    /free delivery/i,
  ])
    await expect(page.locator("main")).toContainText(part);
  for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "customer page");
  await ctx.close();
});

test("P3-091: an urgent order comes first and is red", async ({ browser, baseURL }) => {
  const ctx = await contextAs(browser, baseURL!, "demo.owner", desk);
  const page = await ctx.newPage();
  const order = await firstEntry(page, W.pharmacy, {
    mobile: freshMobile(),
    name: "Urgent Person",
    needs: "Now",
  });
  sql(
    `set session_replication_role = replica; update public.jobs set is_urgent = true, is_pending_lead = false, stage_id = (select s.id from public.workspace_stages s where s.workspace_id = '${W.pharmacy}' and s.tag = 'new') where id = '${order.id}'`,
  );
  await page.goto(`/jobs?w=${W.pharmacy}`);
  const card = page.locator(".jobs-card[data-urgent='true']").first();
  await expect(card).toBeVisible();
  const column = card.locator("xpath=ancestor::ul[1]");
  // A late order still stands before it: late first, then urgent, then by age.
  await expect(column.locator(".jobs-card:not([data-delayed])").first()).toHaveAttribute(
    "data-urgent",
    "true",
  );
  const badge = card.getByText("Urgent", { exact: true });
  const [r, g] = rgb(await badge.evaluate((el) => getComputedStyle(el).color));
  expect(r).toBeGreaterThan(g + 40);
  await ctx.close();
});

test("P4-020, P4-021, P4-026, P4-069, P3-003: a new company is made, its Owner picks a username, sets it up later from Settings and sees the plan", async ({
  browser,
  baseURL,
}) => {
  test.setTimeout(120_000);
  const jar = await signIn(baseURL!, "test.admin", "platform");
  const admin = await browser.newContext({
    baseURL: baseURL!,
    storageState: await jar.storageState(),
    ...desk,
  });
  await jar.dispose();
  const page = await admin.newPage();
  const name = `Setup Works ${Date.now()}`;
  await page.goto("/platform/onboard");
  const legal = page.getByRole("textbox", { name: "Company legal name" });
  await untilLive(legal);
  await legal.fill(name);
  await page.getByRole("textbox", { name: "Owner name" }).fill("First Owner");
  await page.getByRole("textbox", { name: "Owner mobile" }).fill(freshMobile());
  await page.getByRole("textbox", { name: "Owner email" }).fill(`own${Date.now()}@example.invalid`);
  await page.getByLabel("Paid until").fill("2030-12-31");
  await fillAddress(page, "1 First Road");
  await page.getByRole("button", { name: "Create company and set-up link" }).click();
  await expect(page.getByText(`${name} is ready.`, { exact: false })).toBeVisible();
  const chat = await page.getByRole("link", { name: "Send by WhatsApp" }).getAttribute("href");
  const mail = await page.getByRole("link", { name: "Send by email" }).getAttribute("href");
  expect(chat).toMatch(/^https:\/\/wa\.me\/91\d{10}\?text=/);
  expect(mail).toMatch(/^mailto:own\d+%40example\.invalid\?/);
  const link = decodeURIComponent(chat!).match(/https?:\/\/\S+\/link\/\S+/)![0];
  await page.goto("/platform/sms");
  await expect(page.locator("main")).toContainText(/Malayalam/);
  await admin.close();

  const own = await browser.newContext({
    baseURL: baseURL!,
    ...desk,
    storageState: { cookies: [], origins: [] },
  });
  const op = await own.newPage();
  await op.goto(new URL(link).pathname);
  const user = `own${Date.now().toString(36)}`;
  const choose = op.getByRole("textbox", { name: "Choose your username" });
  await untilLive(choose);
  await choose.fill(user);
  await op.getByLabel("New password", { exact: true }).fill("Owner2026x");
  await op.getByLabel("Type the password again", { exact: true }).fill("Owner2026x");
  await op.getByRole("button", { name: "Save password" }).click();
  await op.getByRole("link", { name: "Go to sign-in" }).click();
  await op.getByRole("textbox", { name: /username/i }).fill(user);
  await op.locator('input[type="password"]').fill("Owner2026x");
  await op.getByRole("button", { name: "Sign in", exact: true }).click();
  await expect(op.getByRole("heading", { name: "Set up HomeDesk" })).toBeVisible({
    timeout: 15_000,
  });
  await op.goto("/settings/subscription");
  await expect(op.locator("main")).toContainText(/Paid until/i);
  await expect(op.locator(".sub-facts")).toContainText(/of/);
  // Until the set-up is finished, every page says so and leads back to its steps.
  await expect(op.getByText("Your set-up is not finished yet.")).toBeVisible();
  await op.getByRole("link", { name: "Back to the set-up steps" }).click();
  await expect(op).toHaveURL(/\/setup$/);
  await own.close();
});

test("P4-051: a company behind with its subscription reads a banner and can still look", async ({
  browser,
  baseURL,
}) => {
  const tenant = "e2000000-0000-4000-8000-000000000000";
  const was = id(`select status from public.tenant_subscriptions where tenant_id = '${tenant}'`);
  sql(`update public.tenant_subscriptions set status = 'read_only' where tenant_id = '${tenant}'`);
  try {
    const ctx = await contextAs(browser, baseURL!, "sept.owner", desk);
    const page = await ctx.newPage();
    await page.goto("/customers");
    await expect(page.getByText("Subscription overdue.")).toBeVisible();
    await expect(page.locator("main")).toBeVisible();
    for (const width of [360, 768, 1280]) await expectNoSidewaysScroll(page, width, "read only");
    await ctx.close();
  } finally {
    sql(`update public.tenant_subscriptions set status = '${was}' where tenant_id = '${tenant}'`);
  }
});

test("C1-038: the location link can go by email", async ({ browser, baseURL }) => {
  const ctx = await contextAs(browser, baseURL!, "demo.reception", desk);
  const page = await ctx.newPage();
  await page.goto(`/jobs/new?w=${W.pharmacy}`);
  await untilLive(page.getByRole("button", { name: "Save entry" }));
  await page.getByRole("textbox", { name: "Mobile", exact: true }).fill(freshMobile());
  await page.getByRole("textbox", { name: "Name", exact: true }).fill("Mail Person");
  await fillAddress(page, "9 Mail Street");
  await page.getByRole("button", { name: "Will send on WhatsApp" }).click();
  await page.getByRole("textbox", { name: /What is needed/ }).fill("Box");
  await page.getByRole("button", { name: "Save entry" }).click();
  await page.waitForURL(/\/jobs\/[0-9a-f-]{36}/);
  await closeAlerts(page);
  await page.getByRole("button", { name: /email/i }).first().click();
  await page.getByRole("textbox", { name: /email/i }).fill("person@example.invalid");
  await page.getByRole("button", { name: /^Send/ }).last().click();
  await expect(page.getByText(/person@example\.invalid/)).toBeVisible();
  await ctx.close();
});
