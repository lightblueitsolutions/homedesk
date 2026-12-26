import { beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("server-only", () => ({}));
const answers: Record<string, unknown> = {};
vi.mock("./server/door", () => ({
  auth: vi.fn(),
  hash: (v: string) => v,
  read: (_v: unknown, what: string) =>
    Promise.resolve({ status: "open", ...(answers[what] as object) }),
}));
import type { Field, FormSpec } from "./forms";
import { findPage } from "./server/pages";
import { errorText, form } from "./view";

const ORG = "4829137560";
const COMPANY = {
  name: "Test Co",
  organisation_id: ORG,
  status: "active",
  plan: "Old plan",
  plan_key: "old",
  billing_cycle: "monthly",
  today: "2026-12-26",
  end_date: "2027-01-10",
  currency_code: "XAF",
  phone_country_code: "+237",
  time_zone: "Africa/Douala",
  terms: [
    { id: "t1", plan: "Old plan", term_start: "2026-01-11", term_end: "2027-01-10" },
    { id: "t2", plan: "Core", term_start: "2025-01-11", term_end: "2026-01-10" },
  ].map((x) => ({ ...x, status: x.id === "t1" ? "active" : "cancelled" })),
  modules: [],
  sms: { entries: [] },
};

async function open(path: string, query = "") {
  const found = findPage(path.split("/"))!;
  return (await found.load(
    { visitor: {} as never, query: new URLSearchParams(query), site: "https://www.x.test" },
    found.part,
  ))!;
}
const formOf = (page: { forms?: FormSpec[] }, id: string) => page.forms!.find((f) => f.id === id)!;
const box = (f: FormSpec, name: string): Field => f.fields.find((x) => x.name === name)!;

beforeEach(() => {
  answers.company = {
    company: COMPANY,
    plans: [
      { key: "core", name: "Core", is_active: true },
      { key: "old", name: "Old plan", is_active: false },
    ],
  };
  answers.lists = {
    plans: [{ key: "core", name: "Core" }],
    countries: [
      ["IN", "+91", "INR", true, "^[1-9][0-9]{5}$"],
      ["QA", "+974", "QAR", false, null],
    ].map(([code, phone_code, currency_code, has_states, postal_pattern]) => ({
      code,
      phone_code,
      currency_code,
      has_states,
      postal_pattern,
      time_zone: "Asia/Kolkata",
    })),
    states: [{ code: "IN-KL", country: "IN", name: "Kerala" }],
    time_zones: ["Asia/Kolkata"],
  };
  answers.payments = { company: { name: "Test Co" }, payments: [] };
  answers.plans = { plans: [], sms_price: null };
  answers.sms_texts = { texts: [] };
});

describe("what a form offers", () => {
  it("keeps the company's plan in the list, marked, when it is no longer offered", async () => {
    const plan = box(formOf(await open(`company/${ORG}/plan`), "change_plan"), "plan_key");
    expect(plan.value).toBe("old");
    expect(plan.options).toEqual([
      ["core", "Core"],
      ["old", "Old plan (no longer offered)"],
    ]);
  });

  it("keeps a currency, phone code and time zone that are on no list", async () => {
    const settings = formOf(await open(`company/${ORG}/settings`), "save_settings");
    for (const name of ["currency_code", "phone_country_code", "time_zone"]) {
      const f = box(settings, name);
      expect([name, f.options!.some(([v]) => v === f.value)]).toEqual([name, true]);
    }
  });

  it("asks for days of this century only", async () => {
    for (const [path, id] of [
      [`company/${ORG}/payments`, "record_payment"],
      [`company/${ORG}/term`, "add_term"],
      ["new-company", "onboard"],
    ]) {
      const text = form(formOf(await open(path!), id!), { fresh: true }).text;
      const days = text.match(/type="date"/g)!.length;
      expect(text.match(/min="2000-01-01"\s+max="2100-12-31"/g)).toHaveLength(days);
    }
  });

  it("gives a form that adds a row its own key, so sending it twice adds one", async () => {
    expect(box(formOf(await open("plans"), "set_sms_default"), "request_key").value).toMatch(/-/);
    expect(box(formOf(await open("sms-texts"), "add_template"), "request_key").value).toMatch(/-/);
  });

  it("lets a chosen term be cancelled, with a reason", async () => {
    expect((await open(`company/${ORG}/term`)).forms!.map((f) => f.id)).toEqual(["add_term"]);
    const page = await open(`company/${ORG}/term`, "term=t1");
    const f = formOf(page, "cancel_term");
    expect([f.action, box(f, "term_id").value, f.fields.length]).toEqual(["cancel_term", "t1", 2]);
    expect(f.next?.({})).toBe(`/company/${ORG}/term`);
  });

  it("says what shortening a term does not do, and why a term is refused", async () => {
    const page = await open(`company/${ORG}/term`, "term=t1");
    expect(formOf(page, "change_term").intro).toContain("To stop the company, suspend it.");
    expect(errorText("running_first")).toContain("Enter the term that runs now first");
    expect(errorText("first_term")).toContain("Change its days instead");
  });
});

describe("what a page says", () => {
  it("keeps a cancelled term in the list, marked, with nothing left to change", async () => {
    for (const path of [`company/${ORG}`, `company/${ORG}/term`]) {
      const text = (await open(path)).top!.text.replace(/\s+/g, " ");
      expect(text).toContain("11 Jan 2025 to 10 Jan 2026");
      expect(text.match(/<td>Cancelled<\/td>/g)).toHaveLength(1);
      expect([text.includes("term=t1"), text.includes("term=t2")]).toEqual([true, false]);
    }
    // The cancel form sent a second time is still known, so it is answered as saved; it is not shown.
    const forms = (await open(`company/${ORG}/term`, "term=t2")).forms!;
    expect(forms.map((f) => [f.id, Boolean(f.unseen)])).toEqual([
      ["cancel_term", true],
      ["add_term", false],
    ]);
  });

  it("offers no form for a company that has been removed", async () => {
    answers.company = { company: { ...COMPANY, status: "removed" }, plans: [] };
    answers.payments = { company: { name: "Test Co", status: "removed" }, payments: [] };
    for (const part of ["plan", "term", "payments", "state", "sms", "settings"]) {
      const page = await open(`company/${ORG}/${part}`);
      expect([part, page.forms ?? []]).toEqual([part, []]);
      expect(page.top!.text).toContain("This company has been removed.");
    }
  });

  it("shows the same end date on the company's page as on the main table", async () => {
    answers.home = {
      total: 1,
      page: 1,
      page_size: 25,
      plans: [],
      rows: [{ ...COMPANY, term_start: "2020-01-01", term_end: "2020-12-31" }],
    };
    for (const path of ["", `company/${ORG}`])
      expect((await open(path)).top!.text).toContain("10 Jan 2027, 15 days left");
  });

  it("shows a day it cannot count from instead of failing", async () => {
    answers.company = { company: { ...COMPANY, end_date: "infinity" }, plans: [] };
    expect((await open(`company/${ORG}`)).top!.text).toContain("infinity");
  });

  it("asks for the first location with a new company, by the address rules of its country", async () => {
    const f = formOf(await open("new-company"), "onboard");
    expect(box(f, "location_state").options).toContainEqual(["IN-KL", "Kerala, India"]);
    expect(f.fields.filter((x) => x.name.startsWith("location_") && !x.optional)).toHaveLength(2);
    const typed = {
      country: "IN",
      location_address_line1: "12 MG Road",
      location_address_line2: "",
      location_address_line3: "",
      location_city: "Kochi",
      location_state: "IN-KL",
      location_postal_code: "682 016",
    };
    expect(f.values!(typed)).toMatchObject({
      location_city: "Kochi",
      location_state: "IN-KL",
      location_postal_code: "682016",
    });
    const wrong = (o: object) => f.values!({ ...typed, ...o });
    expect(wrong({ location_state: "" })).toEqual({ problem: "address_state_invalid" });
    expect(wrong({ location_postal_code: "12" })).toEqual({ problem: "address_postal_invalid" });
    // A state of another country does not count; a country without a list needs none.
    expect(wrong({ country: "QA", location_postal_code: "" })).toMatchObject({
      location_state: "",
      phone_country_code: "+974",
    });
    for (const key of [
      "address_state_invalid",
      "address_postal_invalid",
      "location_address",
      "location_phone",
      "location_email",
      "location_name",
    ])
      expect(errorText(key)).not.toBe(errorText("invalid"));
  });

  it("tells the new Super Admin their User ID, in the message and on the page", async () => {
    const f = formOf(await open("new-company"), "onboard");
    const out = {
      outcome: "ok",
      organisation_id: ORG,
      token: "tok",
      company: "New Co",
      user_number: "48210937",
    };
    const text = f.result!(out, {
      owner_name: "A",
      owner_email: "a@b.test",
      owner_mobile: "98",
      country: "IN",
    })!.text;
    expect(text.replace(/\s+/g, " ")).toContain("User ID: <code>48210937</code");
    expect(text.match(/48210937/g)!.length).toBeGreaterThanOrEqual(3);
  });

  // Standard 8.1 §5.6 (DL-5941).
  it("moves a Super Admin's email in a form of its own, never from the list of helps", async () => {
    const page = await open("support", `org=${ORG}`);
    expect(
      box(formOf(page, "support"), "do").options!.some(([value]) => value === "change_email"),
    ).toBe(false);
    const move = formOf(page, "move_email");
    expect(move.fields.map((f) => f.name)).toEqual(["org", "user_number", "new_email", "reason"]);
    expect(box(move, "org").value).toBe(ORG);
    expect(move.action).toBe("support");
    expect(move.values!({ new_email: "a@b.test", reason: "Ticket 31" })).toMatchObject({
      do: "change_email",
      new_email: "a@b.test",
    });
    for (const [outcome, words] of [
      ["not_super_admin", "not a Super Admin"],
      ["reason_no_email", "out of the reason"],
      ["email_same", "already their email"],
      ["email_in_use", "already belongs to someone"],
      ["email_invalid", "valid email address"],
      ["person_not_found", "No person in that company"],
    ] as const)
      expect(errorText(outcome)).toContain(words);
  });

  it("puts every saved detail of the log in words", async () => {
    const line = async (details: object) => {
      answers.activity = { total: 1, page: 1, page_size: 50, entries: [{ action: "x", details }] };
      return (await open("activity")).top!.text.replace(/\s+/g, " ");
    };
    expect(await line({ monthly_price: null, modules: { leads: false, money: true } })).toContain(
      "Monthly price: Not set. Modules: Leads and follow-ups: Off, Money: On",
    );
    expect(
      await line({
        event_key: "rating_link",
        language: "en",
        dlt_template_id: "110",
        is_active: true,
      }),
    ).toContain("Used for: Rating link. Language: English. DLT template ID: 110. On: Yes");
    expect(
      await line({
        sign_in_method: "email_otp",
        billing_cycle: "yearly",
        direction: "minus",
        corrects: "40, 2026-12-26, Diwali",
      }),
    ).toContain(
      "Sign-in method: Email code only. Billing cycle: Yearly. Correction: Take credits off. Corrects: 40, 2026-12-26, Diwali",
    );
  });
});
