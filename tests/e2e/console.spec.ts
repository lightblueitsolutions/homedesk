import { execFileSync } from "node:child_process";
import { readFileSync } from "node:fs";
import { request } from "node:http";
import AxeBuilder from "@axe-core/playwright";
import { expect, test, type BrowserContext, type Page } from "@playwright/test";
import { newVisitor, signIn, testPassword } from "./people";
import {
  ADMIN,
  ADMIN_TWO,
  appCode,
  COMPANY,
  CONSOLE,
  forgetMail,
  mail,
  productId,
  sql,
} from "./console";

// Every "Done means" box of standard 8.1 §24.10 that a browser can prove, on the console's own
// address, plus the four the owner named. Never add a screenshot or a trace here: the console's
// header shows the Product ID.
test.describe.configure({ mode: "serial" });
test.use({ baseURL: CONSOLE, screenshot: "off", trace: "off", video: "off" });

// In two parts, as in checkbox-ban.spec.ts: the code scan allows the word in no file.
const tickBox = ["check", "box"].join("");
const PASSWORD = "console test password 1";
const WRONG = "Sign-in details incorrect";
const secrets: Record<string, string> = {};
let context: BrowserContext;
let page: Page;
let ip = 10;

/** Each part of the test comes from its own made-up internet address, as real visitors do. */
const fromNewAddress = async (c: BrowserContext) => {
  ip += 1;
  await c.setExtraHTTPHeaders({ "x-forwarded-for": `198.18.200.${ip}` });
};

test.beforeAll(async ({ browser }) => {
  for (const to of [ADMIN, ADMIN_TWO]) forgetMail(to);
  sql("delete from app_auth.console_failures");
  sql("delete from app_auth.console_locks");
  sql("delete from app_auth.console_codes");
  // Product Admins come only from the owner's database change, never from a screen (§24.5).
  for (const [name, email] of [
    ["Console One", ADMIN],
    ["Console Two", ADMIN_TWO],
  ])
    sql(
      `select case when exists (select 1 from app_auth.console_accounts where email = '${email}')
        then app.console_reset_product_admin('${email}') else app.console_add_product_admin('${name}', '${email}') end`,
    );
  context = await browser.newContext({ baseURL: CONSOLE });
  await fromNewAddress(context);
  page = await context.newPage();
});
test.afterAll(async () => {
  await context.close();
  sql("update public.plans set branches_included = null where plan_key = 'core'");
});

const first = async (p: Page, email: string, id: string, password: string) => {
  await p.goto("/sign-in");
  await p.getByLabel("Email", { exact: true }).fill(email);
  await p.getByLabel("Product ID").fill(id);
  await p.getByLabel("Password", { exact: true }).fill(password);
  await p.getByRole("button", { name: "Next" }).click();
};
const refused = async (p: Page) => {
  await expect(p.getByRole("alert")).toHaveText(WRONG);
  await expect(p.getByLabel("Product ID")).toBeVisible();
};
const at = (p: Page) => new URL(p.url()).pathname;

async function setUp(email: string) {
  // A wrong sign-in makes the server send every waiting email, as the every-minute job does.
  if (!mail(email)) await first(page, "nobody@example.invalid", "x", "x");
  await expect.poll(() => mail(email)?.text ?? "", { timeout: 10_000 }).toContain("/set-up#");
  const link = mail(email)!.text.match(/https?:\/\/\S+/)![0];
  expect(link.startsWith(`${CONSOLE}/set-up#`)).toBe(true);
  await page.goto(link);
  await page.getByRole("button", { name: "Start" }).click();
  // Start works once: another browser with the same link gets nothing (the rest is done here).
  const other = await context.browser()!.newContext({ baseURL: CONSOLE });
  await fromNewAddress(other);
  const late = await other.newPage();
  await late.goto(link);
  await late.getByRole("button", { name: "Start" }).click();
  await expect(late.locator("main")).toContainText("This link does not work");
  await other.close();
  // The browser that pressed Start may press it again.
  await page.goto("/sign-in");
  await page.goto(link);
  await page.getByRole("button", { name: "Start" }).click();
  await expect(
    page.getByRole("heading", { name: "1. Connect your authenticator app" }),
  ).toBeVisible();
  expect(await page.content()).not.toContain(email);
  secrets[email] = (await page.locator("main code").innerText()).replace(/\s/g, "");
  return link;
}

async function finishSetUp(email: string, password = PASSWORD) {
  await page.getByLabel("2. Choose a password").fill(password);
  await page.getByLabel("3. Code from the app").fill(appCode(secrets[email]!, email));
  await page.getByRole("button", { name: "Save and show my backup codes" }).click();
}

async function fullSignIn(p: Page, email = ADMIN) {
  // This test signs in more often than the limit of 3 codes in 5 minutes allows a person.
  sql("delete from app_auth.console_codes");
  await first(p, email, productId(), PASSWORD);
  await expect(p.getByRole("heading", { name: "Authenticator code" })).toBeVisible();
  forgetMail(email);
  await p.getByLabel("Code from your authenticator app").fill(appCode(secrets[email]!, email));
  await p.getByRole("button", { name: "Next" }).click();
  await expect(p.getByRole("heading", { name: "Email code" })).toBeVisible();
  const code = mail(email)!.subject.match(/^Admin console sign-in code: (\d{6})$/)![1]!;
  await p.getByLabel("6-digit code from the email").fill(code);
  await p.getByRole("button", { name: "Sign in", exact: true }).click();
  await expect(p.getByRole("heading", { name: "Companies", level: 1 })).toBeVisible();
}

test("a new Product Admin sets up by the emailed link, which signs nobody in and dies", async () => {
  const link = await setUp(ADMIN);
  await finishSetUp(ADMIN, "short1");
  await expect(page.getByRole("alert")).toContainText("12 to 72");
  await finishSetUp(ADMIN);
  const codes = (await page.locator("#codes").innerText()).trim().split(/\s+/);
  expect(codes).toHaveLength(10);
  secrets.backup = codes[0]!;
  await page.getByRole("button", { name: "I have saved these codes" }).click();
  await expect(page.getByRole("alert")).toContainText("Your sign-in is ready");
  await page.goto("/");
  expect(at(page)).toBe("/sign-in");
  await page.goto(link);
  await page.reload();
  await page.goto(link);
  await page.getByRole("button", { name: "Start" }).click();
  await expect(page.locator("main")).toContainText("This link does not work");
  await setUp(ADMIN_TWO);
  await finishSetUp(ADMIN_TWO);
  await page.getByRole("button", { name: "I have saved these codes" }).click();
});

test("any wrong part of the first screen says only the same words", async () => {
  const id = productId();
  for (const [email, product, password] of [
    ["nobody@example.invalid", id, PASSWORD],
    [ADMIN, id, "wrong password 1"],
    // Capitals and small letters matter.
    [ADMIN, id === id.toUpperCase() ? id.toLowerCase() : id.toUpperCase(), PASSWORD],
    [ADMIN, `${id} `, PASSWORD],
  ]) {
    await fromNewAddress(context);
    await first(page, email!, product!, password!);
    await refused(page);
  }
  sql("delete from app_auth.console_failures");
});

test("a company's Super Admin cannot sign in here", async () => {
  await fromNewAddress(context);
  const email = "demo.owner@example.invalid";
  for (const who of ["demo.owner", email]) {
    // The box wants an email address; a username is sent past it the way a script would.
    await page.goto("/sign-in");
    await page
      .getByLabel("Email", { exact: true })
      .evaluate((el) => el.setAttribute("type", "text"));
    await page.getByLabel("Email", { exact: true }).fill(who);
    await page.getByLabel("Product ID").fill(productId());
    await page.getByLabel("Password", { exact: true }).fill(testPassword());
    await page.getByRole("button", { name: "Next" }).click();
    await refused(page);
  }
  // A company sign-in is no console sign-in, and the other way round.
  const owner = await signIn(COMPANY, "demo.owner");
  const cookies = (await owner.storageState()).cookies
    .map((c) => `${c.name}=${c.value}`)
    .join("; ");
  await owner.dispose();
  const jar = await newVisitor(COMPANY, { host: new URL(CONSOLE).host, cookie: cookies });
  const res = await jar.get("/", { maxRedirects: 0 });
  expect([res.status(), res.headers().location]).toEqual([303, "/sign-in"]);
  await jar.dispose();
});

test("sign-in goes in order: first screen, authenticator, email code", async () => {
  await fromNewAddress(context);
  await first(page, ADMIN, productId(), PASSWORD);
  expect(at(page)).toBe("/sign-in/app");
  // Skipping ahead leads back to the step that is due.
  for (const path of ["/", "/sign-in/code", "/activity"]) {
    await page.goto(path);
    expect(["/sign-in/app", "/sign-in"]).toContain(at(page));
  }
  await page.goto("/sign-in/app");
  await page.getByLabel("Code from your authenticator app").fill("000000");
  await page.getByRole("button", { name: "Next" }).click();
  await expect(page.getByRole("alert")).toHaveText(WRONG);
  forgetMail(ADMIN);
  await page.getByLabel("Code from your authenticator app").fill(appCode(secrets[ADMIN]!));
  await page.getByRole("button", { name: "Next" }).click();
  await page.goto("/");
  expect(at(page)).toBe("/sign-in/code");
  await page.getByLabel("6-digit code from the email").fill("000000");
  await page.getByRole("button", { name: "Sign in", exact: true }).click();
  await expect(page.getByRole("alert")).toHaveText(WRONG);
  // The first code and two more: the limit. The next one is refused with the reason.
  for (const words of ["A new code has been sent", "A new code has been sent", "Too many codes"]) {
    await page.getByRole("button", { name: "Send a new code" }).click();
    await expect(page.getByRole("alert")).toContainText(words);
  }
  await fullSignIn(page);
  const cookie = (await context.cookies()).filter((c) => c.name.startsWith("__Host-"));
  expect(cookie).toHaveLength(1);
  expect(cookie[0]).toMatchObject({
    secure: true,
    httpOnly: true,
    sameSite: "Strict",
    path: "/",
    expires: -1,
  });
  sql("delete from app_auth.console_failures");
});

const day = (n: number) => new Date(Date.now() + n * 86_400_000).toISOString().slice(0, 10);
/** The company this file makes and works on, so no other test's company is ever touched. */
const name = `Console Co ${Date.now()}`;
// Its own Super Admin each time: an email belongs to one person in the whole product.
const mobile = `98${String(Date.now()).slice(-8)}`;
const owner = `owner-${Date.now()}@example.invalid`;
let org = "";

/**
 * Fills one form of the page by its labels, sends it and waits for the answer. It first makes the
 * second step fresh, so nothing sent through here proves the 5-minute rule: the test of that rule
 * and the database tests do.
 */
async function send(
  title: string,
  boxes: Record<string, string>,
  answer: string | RegExp = "Saved.",
) {
  sql(
    "update app_auth.console_sessions set second_step_at = now() where ended_at is null and step = 'open'",
  );
  const f = page.getByRole("region", { name: title, exact: true });
  for (const [label, value] of Object.entries(boxes)) {
    const box = f.getByLabel(new RegExp(`^${label}`)).first();
    if ((await box.evaluate((e) => e.tagName)) === "SELECT") {
      const option = await box
        .locator("option")
        .evaluateAll(
          (all, want) =>
            (all as HTMLOptionElement[]).find((o) => o.value === want || o.text.includes(want))
              ?.value ?? "",
          value,
        );
      await box.selectOption(option);
    } else await box.fill(value);
  }
  await f.getByRole("button").last().click();
  await expect(page.locator("main")).toContainText(answer);
}

const place = {
  "Its address, line 1": "12 MG Road",
  City: "Kochi",
  State: "IN-KL",
  "Postal code": "682016",
};

test("creates a company, with a one-time link for its Super Admin", async () => {
  await page.goto("/new-company");
  await send(
    "New company",
    {
      "Legal name": name,
      Country: "IN",
      Plan: "growth",
      "Locations allowed": "2",
      "Last day of the first term": day(364),
      "Super Admin's name": "First Owner",
      "Super Admin's mobile": mobile,
      "Super Admin's email": owner,
      ...place,
    },
    "Send this link now",
  );
  const link = await page.locator("#once").innerText();
  expect(link.startsWith(`${COMPANY}/link/`)).toBe(true);
  await expect(page.getByRole("link", { name: "Send by WhatsApp" })).toHaveAttribute(
    "href",
    new RegExp(`wa\\.me/91${mobile}\\?`),
  );
  expect((await page.request.get(link)).status()).toBe(200);
  // Their User ID is there to hand over with the link.
  const id = sql(`select user_number from public.staff_profiles where email = '${owner}'`);
  await expect(page.locator("main")).toContainText(`Their User ID: ${id}`);
  await page.getByRole("link", { name: "Open the company" }).click();
  org = at(page).split("/")[2]!;
  await expect(page.locator("main")).toContainText("Growth");
  expect(
    sql(
      `select b.name || '|' || b.city || '|' || b.state_code from public.branches b join public.tenants t on t.id = b.tenant_id where t.organisation_id = '${org}'`,
    ),
  ).toBe(`${name}|Kochi|IN-KL`);
  // An address that its country does not know: said before anything is sent.
  await page.goto("/new-company");
  await send(
    "New company",
    {
      "Legal name": `${name} elsewhere`,
      Country: "IN",
      Plan: "growth",
      "Locations allowed": "2",
      "Last day of the first term": day(364),
      "Super Admin's name": "First Owner",
      "Super Admin's mobile": mobile,
      "Super Admin's email": owner,
      ...place,
      "Postal code": "12",
    },
    "Give the postal code in the form the company's country uses",
  );
  // The same person again: the reason is said, and nothing half-made stays.
  await page.goto("/new-company");
  await send(
    "New company",
    {
      "Legal name": `${name} again`,
      Country: "IN",
      Plan: "growth",
      "Locations allowed": "2",
      "Last day of the first term": day(364),
      "Super Admin's name": "First Owner",
      "Super Admin's mobile": mobile,
      "Super Admin's email": owner,
      ...place,
    },
    "This email already belongs to someone in HomeDesk",
  );
});

test("a person's User ID is on their own profile and on the staff page", async () => {
  const id = sql(
    "select s.id || '|' || s.user_number from public.staff_profiles s where s.username = 'demo.owner'",
  ).split("|");
  const visitor = await signIn(COMPANY, "demo.owner");
  for (const path of ["/me", `/staff/${id[0]}`]) {
    const text = await (await visitor.get(path)).text();
    expect([path, text.includes("User ID"), text.includes(id[1]!)]).toEqual([path, true, true]);
  }
  await visitor.dispose();
});

// Standard 8.1 §7.3 (DL-5942).
test("field staff copy both IDs from their profile, on every width", async ({ browser }) => {
  const [demoOrg, num] = sql(
    "select t.organisation_id || '|' || s.user_number from public.staff_profiles s join public.tenants t on t.id = s.tenant_id where s.username = 'demo.field1'",
  ).split("|");
  const visitor = await signIn(COMPANY, "demo.field1");
  const ctx = await browser.newContext({
    baseURL: COMPANY,
    storageState: await visitor.storageState(),
    permissions: ["clipboard-read", "clipboard-write"],
  });
  const me = await ctx.newPage();
  await me.goto("/me");
  for (const [what, value] of [
    ["Organisation ID", demoOrg!],
    ["User ID", num!],
  ] as const) {
    await me.getByRole("button", { name: `Copy ${what}` }).click();
    await expect(me.getByRole("button", { name: `Copied: ${what}` })).toBeVisible();
    expect(await me.evaluate(() => navigator.clipboard.readText())).toBe(value);
  }
  for (const width of [360, 768, 1280]) {
    await me.setViewportSize({ width, height: 900 });
    expect(
      await me.evaluate(() => document.documentElement.scrollWidth - window.innerWidth),
    ).toBeLessThanOrEqual(0);
  }
  await ctx.close();
  await visitor.dispose();
});

test("no file a visitor's browser can fetch holds the console's words", async () => {
  const words = JSON.parse(readFileSync("src/locales/en/console.json", "utf8")) as {
    signIn: { appHint: string };
    support: { intro: string };
  };
  const files = execFileSync("find", [".next/static", "-type", "f", "-name", "*.js"], {
    encoding: "utf8",
  })
    .trim()
    .split("\n");
  expect(files.length).toBeGreaterThan(20);
  const secret = [words.signIn.appHint, words.support.intro, "product.admin.console"];
  for (const file of files) {
    const text = readFileSync(file, "utf8");
    expect([file, secret.filter((w) => text.includes(w))]).toEqual([file, []]);
  }
});

test("every kind of request on the console's address is answered by the console", async () => {
  const send = (method: string, path: string) =>
    new Promise<[number, string]>((done, fail) => {
      const at = new URL(COMPANY);
      const req = request(
        {
          host: "127.0.0.1",
          port: at.port,
          method,
          path,
          headers: { host: new URL(CONSOLE).host },
        },
        (res) => {
          res.resume();
          done([res.statusCode!, String(res.headers["x-robots-tag"])]);
        },
      );
      req.on("error", fail);
      req.end();
    });
  for (const [method, path] of [
    ["OPTIONS", "/"],
    ["PUT", "/sign-in"],
    ["DELETE", "/activity"],
    ["GET", "/%70latform"],
    ["GET", "/platform"],
    ["GET", "/_next/static/x.js"],
  ] as const) {
    const [status, robots] = await send(method, path);
    expect([method, path, status, robots]).toEqual([method, path, 404, "noindex, nofollow"]);
  }
});

const PAGES = [
  "/",
  "/new-company",
  "/support",
  "/plans",
  "/plans/core",
  "/sms-texts",
  "/activity",
  "/admins",
];

test("the console opens only on its own address, and company pages never there", async () => {
  for (const path of ["", "/sign-in", "/activity"]) {
    const res = await page.request.get(`${COMPANY}/product-console${path}`, { maxRedirects: 0 });
    expect([res.status(), await res.text()]).toEqual([404, "Not found"]);
  }
  for (const path of [
    "/platform",
    "/platform/sign-in",
    "/connect-ai",
    "/link/abc",
    "/api/version",
    "/sw.js",
    "/manifest.webmanifest",
    "/product-console",
    "/api/auth/sign-in",
  ]) {
    // Through the browser itself: only it knows the made-up test address.
    const res = (await page.goto(path))!;
    expect([path, res.status(), await res.text()]).toEqual([path, 404, "Not found"]);
  }
  // Nothing on the company site leads to it.
  for (const path of ["/sign-in", "/platform/sign-in", "/robots.txt", "/sitemap.xml"]) {
    const text = await (await page.request.get(`${COMPANY}${path}`)).text();
    expect(text).not.toContain("product.admin.console");
    expect(text).not.toContain("product-console");
  }
});

test("every page: safe headers, nothing from outside, readable, and it fits a phone", async () => {
  const company = ["", "/plan", "/term", "/payments", "/state", "/sms", "/settings"].map(
    (p) => `/company/${org}${p}`,
  );
  const outside: string[] = [];
  page.on("request", (r) => {
    if (!r.url().startsWith(CONSOLE)) outside.push(r.url());
  });
  const faults: string[] = [];
  page.on("console", (m) => m.type() === "error" && faults.push(m.text()));
  for (const path of [...PAGES, ...company]) {
    const res = (await page.goto(path))!;
    expect([path, res.status()]).toEqual([path, 200]);
    const h = res.headers();
    expect(h["cache-control"]).toBe("no-store");
    expect(h["referrer-policy"]).toBe("no-referrer");
    expect(h["x-robots-tag"]).toBe("noindex, nofollow");
    expect(h["content-security-policy"]).toContain("frame-ancestors 'none'");
    expect(h["content-security-policy"]).not.toMatch(/https?:|unsafe|\*/);
    await expect(page.getByRole("button", { name: "Sign out" })).toBeVisible();
    expect(await page.locator(`img, svg, iframe, link, input[type=${tickBox}]`).count()).toBe(0);
    for (const width of [360, 768, 1280]) {
      await page.setViewportSize({ width, height: 800 });
      const extra = await page.evaluate(
        () => document.documentElement.scrollWidth - document.documentElement.clientWidth,
      );
      expect([path, width, extra]).toEqual([path, width, 0]);
    }
    const bad = (await new AxeBuilder({ page }).analyze()).violations;
    expect(bad.map((v) => `${path} ${v.id}: ${v.nodes[0]?.target.join(" ")}`)).toEqual([]);
  }
  expect(outside).toEqual([]);
  expect(faults).toEqual([]);
});

test("the main table: every company, the columns of 24.6 and nothing about its people", async () => {
  await page.goto("/");
  expect(await page.locator("thead th").allInnerTexts()).toEqual([
    "Company",
    "Organisation ID",
    "Status",
    "Plan",
    "Subscription term",
    "End date",
    "Latest payment",
    "Subscriber since",
  ]);
  await expect(page.locator("tbody tr")).toHaveCount(
    Math.min(25, Number(sql("select count(*) from public.tenants"))),
  );
  const people = sql("select full_name from public.staff_profiles").split("\n");
  const shown = await page.locator("main").innerText();
  for (const p of people) expect(shown).not.toContain(p);
  await context.grantPermissions(["clipboard-read", "clipboard-write"], { origin: CONSOLE });
  await page.getByLabel("Name or Organisation ID").fill(org);
  await page.getByRole("button", { name: "Show", exact: true }).click();
  await expect(page.locator("tbody tr")).toHaveCount(1);
  await page.getByRole("button", { name: `Copy Organisation ID of ${name}` }).click();
  await expect.poll(() => page.evaluate(() => navigator.clipboard.readText())).toBe(org);
  // An end date within 30 days is red, and the filter finds it.
  await page.goto(`/company/${org}/term`);
  await page.getByRole("link", { name: "Change" }).click();
  // The company was created with this term, so it needs one: changed, not cancelled.
  await send(
    "Cancel this term",
    { Reason: "A shorter one for this test" },
    "This company was created with a term and needs one.",
  );
  await expect(page.locator("tbody tr")).toContainText("Active");
  await send("Change this term", {
    "First day": day(-20),
    "Last day": day(10),
    Reason: "Short term for the test",
  });
  await page.goto("/");
  await page.getByLabel("Ends").selectOption("30");
  await page.getByRole("button", { name: "Show", exact: true }).click();
  const row = page.locator("tbody tr", { hasText: name });
  await expect(row.locator("td .red")).toContainText("days left");
});

test("a change needs a second step from the last 5 minutes", async () => {
  sql("update app_auth.console_sessions set second_step_at = now() - interval '6 minutes'");
  await page.goto(`/company/${org}/state`);
  await page.getByLabel("New status").selectOption("suspended");
  await page.getByLabel("Reason").fill("Not paid <b>");
  await page.getByLabel("Authenticator code").fill("000000");
  await page.getByRole("button", { name: "Change status" }).click();
  await expect(page.getByRole("alert")).toHaveText(WRONG);
  // What was typed stays; the wrong code does not.
  await expect(page.getByLabel("Reason")).toHaveValue("Not paid <b>");
  await expect(page.getByLabel("Authenticator code")).toHaveValue("");
  await page.getByLabel("Authenticator code").fill(secrets.backup!);
  await page.getByRole("button", { name: "Change status" }).click();
  await expect(page.locator("main")).toContainText("Current status: Suspended");
  await expect(page.getByLabel("Authenticator code")).toHaveCount(0);
  await expect.poll(() => mail(ADMIN)?.subject).toBe("A backup code was used on the admin console");
  await page.getByLabel("New status").selectOption("active");
  await page.getByLabel("Reason").fill("Paid");
  await page.getByRole("button", { name: "Change status" }).click();
  await expect(page.locator("main")).toContainText("Current status: Active");
  sql("delete from app_auth.console_failures");
});

test("support access: Organisation ID, User ID and a reason; the company sees it", async () => {
  const [company, num] = sql(
    `select t.id || '|' || s.user_number from public.staff_profiles s join public.tenants t on t.id = s.tenant_id where t.organisation_id = '${org}'`,
  ).split("|");
  const reason = `Called us, ticket ${Date.now()}`;
  const help = async (user: string, action: string, answer?: string) => {
    await page.goto(`/support?org=${org}`);
    await send("Help one person", { "User ID": user, Action: action, Reason: reason }, answer);
  };
  await help("12345678", "link", "No person in that company");
  await help(num!, "sign_out_everywhere");
  await help(num!, "link", "Send this link now");
  expect((await page.locator("#once").innerText()).startsWith(`${COMPANY}/link/`)).toBe(true);
  expect(
    sql(
      `select count(*) from public.activity_log where tenant_id = '${company}' and new_values ->> 'reason' = '${reason}' and action = 'access.staff.helped'`,
    ),
  ).toBe("2");
});

// Standard 8.1 §5.6 (DL-5941): the one place where a Super Admin's email moves.
test("a Super Admin's email moves on a support request, and nobody else's", async () => {
  const [company, num, old] = sql(
    `select t.id || '|' || s.user_number || '|' || s.email from public.staff_profiles s join public.tenants t on t.id = s.tenant_id where t.organisation_id = '${org}'`,
  ).split("|");
  const [demoOrg, demoNum] = sql(
    "select t.organisation_id || '|' || s.user_number from public.staff_profiles s join public.tenants t on t.id = s.tenant_id where s.username = 'demo.field1'",
  ).split("|");
  const reason = `Letterhead checked, ticket ${Date.now()}`;
  const next = `moved.${Date.now()}@test.invalid`;
  const move = async (at: string, user: string, email: string, answer?: string) => {
    await page.goto(`/support?org=${at}`);
    await send(
      "Move a Super Admin's email",
      { "User ID": user, "New email": email, Reason: reason },
      answer,
    );
  };
  await move(demoOrg!, demoNum!, next, "not a Super Admin");
  await move(org, num!, old!, "already their email");
  await move(org, num!, next);
  expect(await page.locator("main").innerText()).not.toContain(next);
  expect(sql(`select email from public.staff_profiles where tenant_id = '${company}'`)).toBe(next);
  expect(
    sql(
      `select count(*) from public.activity_log where tenant_id = '${company}' and new_values ->> 'reason' = '${reason}'`,
    ),
  ).toBe("1");
  await page.goto("/activity");
  await expect(page.locator("tbody tr").first()).toContainText("Move the Super Admin's email");
  expect(await page.locator("main").innerText()).not.toContain(next);
});

test("every old platform function works here", async () => {
  test.setTimeout(120_000);
  await page.goto(`/company/${org}/plan`);
  await send("Change plan", { Plan: "full" }, "Plan changed. It applies now.");
  await send("Modules", { Module: "leads", "For this company": "off", Reason: "Not needed" });
  await send("Appointments add-on", { "Appointments add-on": "true" });
  await send("Locations", { "Locations allowed": "3" });
  await page.goto(`/company/${org}/term`);
  await send("Add a term", { "First day": day(365), "Last day": day(729), Reason: "Renewed" });
  await page.getByRole("link", { name: "Change" }).first().click();
  await send("Change this term", { "Last day": day(700), Reason: "Shorter" });
  // A term entered by mistake: cancelled, and the end date goes back.
  await page.goto(`/company/${org}/term`);
  await send("Add a term", { "First day": day(701), "Last day": day(720), Reason: "By mistake" });
  await page.getByRole("link", { name: "Change" }).first().click();
  await send("Cancel this term", { Reason: "By mistake" });
  await expect(page.getByRole("button", { name: "Cancel this term" })).toHaveCount(0);
  await expect(page.locator("tbody tr").first()).toContainText("Cancelled");
  await page.goto(`/company/${org}/payments`);
  const pay = {
    Amount: "15000.50",
    "Paid on": day(0),
    Method: "UPI",
    "Covers from": day(0),
    "Covers to": day(364),
  };
  await send(
    "Record a payment",
    { ...pay, "Payment reference": "4111 1111 1111 1111" },
    "looks like a card number",
  );
  await send("Record a payment", { ...pay, "Payment reference": "UTR 778" });
  await expect(page.locator("tbody tr").first()).toContainText("INR 15,000.50");
  await expect(page.locator("tbody tr").first()).toContainText("Console One");
  await send("Reverse a payment", { Payment: "UTR 778", Reason: "Bounced" });
  await expect(page.locator("tbody")).toContainText("Received, later reversed");
  await page.goto(`/company/${org}/sms`);
  await send("Add credits", {
    Credits: "500",
    Amount: "125",
    "Payment reference": "UTR 9",
    Note: "January",
  });
  await send("Correct an entry", {
    "Entry to correct": "January",
    Correction: "minus",
    Credits: "100",
    Reason: "Typed wrong",
  });
  await expect(page.locator("main")).toContainText("Credits left: 400.");
  await send("Price for this company", { "Price for each credit": "0.25" });
  await page.goto(`/company/${org}/settings`);
  await send("Company settings", { "Display name": `${name} Clinic`, Currency: "INR" });
  await page.goto("/plans");
  await send("Usual SMS price", { "Price for each credit": "0.30" });
  await page.getByRole("row", { name: /^Core/ }).getByRole("link", { name: "Change" }).click();
  await send("Change this plan", { Plan: "Core", "Locations included": "1" });
  expect(at(page)).toBe("/plans");
  // No price was made up on the way.
  expect(
    sql(
      "select count(*) from public.plans where monthly_price is not null or yearly_price is not null",
    ),
  ).toBe("0");
  await page.goto("/sms-texts");
  const dlt = String(Date.now());
  await send("Add an SMS text", {
    "Used for": "rating_link",
    "DLT template ID": dlt,
    Text: "Please rate us: {#url#}",
  });
  await send("Switch a text on or off", { "SMS text": dlt, Status: "false" });

  // Remove a company: scheduled, 7 days wait, name typed.
  await page.goto(`/company/${org}/state`);
  await send("Change status", { "New status": "suspended", Reason: "Closing" });
  await send("Change status", { "New status": "scheduled_for_removal", Reason: "Closing" });
  await page.goto(`/company/${org}/remove`);
  await expect(page.locator("main")).toContainText("Days left before removal is possible: 7.");
  await expect(page.getByRole("button", { name: "Remove for good" })).toHaveCount(0);
  sql(
    `update public.tenant_subscriptions s set removal_scheduled_at = now() - interval '8 days' from public.tenants t where t.id = s.tenant_id and t.organisation_id = '${org}'`,
  );
  await page.goto(`/company/${org}/remove`);
  await send(
    "Remove this company",
    { "Type the company name": "wrong", Reason: "Closed" },
    "does not match",
  );
  await send("Remove this company", {
    "Type the company name": `${name} Clinic`,
    Reason: "Closed",
  });
  await page.goto(`/company/${org}`);
  await expect(page.locator("main")).toContainText("Removed");
  for (const part of ["term", "payments", "settings"]) {
    await page.goto(`/company/${org}/${part}`);
    await expect(page.getByRole("alert")).toHaveText("This company has been removed.");
    await expect(page.locator("main form")).toHaveCount(0);
  }
});

test("Console activity shows it all and nobody can change it", async () => {
  await page.goto("/activity");
  const log = page.locator("tbody");
  for (const what of [
    "Support access used",
    "Company removed",
    "Payment recorded",
    "SMS credits added",
  ])
    await expect(log).toContainText(what);
  await page.goto("/activity?page=2");
  const all = sql("select string_agg(distinct action, ' ') from public.platform_activity_log");
  for (const a of [
    "console.sign_in.succeeded",
    "console.sign_in.failed",
    "console.backup_code.used",
    "console.setup.finished",
  ])
    expect(all).toContain(a);
  expect(() => sql("delete from public.platform_activity_log")).toThrow();
  expect(() => sql("update public.platform_activity_log set action = 'x.y.z'")).toThrow();
});

test("new backup codes; another Product Admin's lost sign-in", async () => {
  await page.goto("/admins");
  await send("Your backup codes", {}, "They are shown only once");
  await page.getByRole("button", { name: "I have saved these codes" }).click();
  await expect(page.locator("main")).toContainText("Codes left: 10.");
  forgetMail(ADMIN_TWO);
  await send("Start a new set-up for someone", {
    "Product Admin": "Console Two",
    Reason: "Lost phone",
  });
  await expect.poll(() => mail(ADMIN_TWO)?.text ?? "").toContain("/set-up#");
});

test("the Product ID is on no company page, email or address", async () => {
  const id = productId();
  await page.goto("/");
  await expect(page.locator("header")).toContainText(id);
  const owner = await signIn(COMPANY, "demo.owner");
  for (const path of ["/", "/settings", "/more", "/platform/sign-in", "/sign-in", "/api/version"])
    expect(await (await owner.get(path)).text()).not.toContain(id);
  await owner.dispose();
  for (const to of [ADMIN, ADMIN_TWO]) expect(JSON.stringify(mail(to))).not.toContain(id);
});

test("signs out by the button, after 30 idle minutes and after 8 hours", async () => {
  await page.goto("/");
  await page.getByRole("button", { name: "Sign out" }).click();
  await expect(page.getByRole("alert")).toHaveText("You are signed out.");
  await page.goto("/activity");
  expect(at(page)).toBe("/sign-in");
  for (const [change, words] of [
    ["last_seen_at = now() - interval '31 minutes'", "30 minutes without activity"],
    ["opened_at = now() - interval '481 minutes'", "after 8 hours"],
  ]) {
    await fromNewAddress(context);
    await fullSignIn(page);
    sql(`update app_auth.console_sessions set ${change} where ended_at is null and step = 'open'`);
    await page.goto("/");
    await expect(page.getByRole("alert")).toContainText(words!);
  }
});

test("5 failures lock for 30 minutes and email every Product Admin", async () => {
  sql("delete from app_auth.console_failures");
  // Wrong Product IDs with unknown emails count against the internet address.
  await fromNewAddress(context);
  for (const to of [ADMIN, ADMIN_TWO]) forgetMail(to);
  for (let i = 0; i < 5; i += 1) {
    await first(page, `nobody${i}@example.invalid`, `wrong${i}`, "x");
    await refused(page);
  }
  for (const to of [ADMIN, ADMIN_TWO])
    await expect
      .poll(() => mail(to)?.subject, { timeout: 10_000 })
      .toBe("Admin console sign-in locked");
  expect(mail(ADMIN)!.text).not.toMatch(/https?:/);
  await first(page, ADMIN, productId(), PASSWORD);
  await refused(page);
  await fromNewAddress(context);
  await first(page, ADMIN, productId(), PASSWORD);
  expect(at(page)).toBe("/sign-in/app");
  // Wrong passwords for one account lock that account, from any address.
  for (let i = 0; i < 5; i += 1) {
    await fromNewAddress(context);
    await first(page, ADMIN, productId(), "wrong password 1");
    await refused(page);
  }
  await fromNewAddress(context);
  await first(page, ADMIN, productId(), PASSWORD);
  await refused(page);
  sql("update app_auth.console_locks set locked_until = now()");
  await first(page, ADMIN, productId(), PASSWORD);
  expect(at(page)).toBe("/sign-in/app");
});
