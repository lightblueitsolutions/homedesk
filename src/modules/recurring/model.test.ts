import { describe, expect, it } from "vitest";
import {
  addMonths,
  dayOfMonth,
  editedFields,
  inputProblems,
  isDay,
  previewDates,
  problemText,
  recurringErrorKeys,
  repeatText,
  startInput,
  whatsAppLink,
  type FormData,
  type PlanInput,
} from "./model";
import { form, plan, person, place } from "./sample";

const dates = (p: Partial<PlanInput>) =>
  previewDates(
    { repeat_every: "1", repeat_unit: "month", day_of_month: "1", first_on: "", ends_on: "", ...p },
    12,
  );

describe("the dates of a recurring order", () => {
  // The same cases as supabase/tests/database/99_m7_plans.test.sql: the form shows what the
  // database will make.
  it("counts like the database", () => {
    expect(dates({ day_of_month: "28", first_on: "2027-01-28", ends_on: "2027-06-30" })).toEqual([
      "2027-01-28",
      "2027-02-28",
      "2027-03-28",
      "2027-04-28",
      "2027-05-28",
      "2027-06-28",
    ]);
    expect(dates({ day_of_month: "5", first_on: "2027-01-10", ends_on: "2027-04-05" })).toEqual([
      "2027-02-05",
      "2027-03-05",
      "2027-04-05",
    ]);
    expect(
      dates({
        repeat_every: "3",
        day_of_month: "5",
        first_on: "2027-01-10",
        ends_on: "2027-12-31",
      }),
    ).toEqual(["2027-02-05", "2027-05-05", "2027-08-05", "2027-11-05"]);
    expect(
      dates({
        repeat_every: "2",
        repeat_unit: "week",
        first_on: "2027-12-20",
        ends_on: "2028-01-31",
      }),
    ).toEqual(["2027-12-20", "2028-01-03", "2028-01-17", "2028-01-31"]);
    expect(
      dates({
        repeat_every: "10",
        repeat_unit: "day",
        first_on: "2028-02-19",
        ends_on: "2028-03-10",
      }),
    ).toEqual(["2028-02-19", "2028-02-29", "2028-03-10"]);
  });

  it("shows nothing for a form that is not finished, and never more than asked", () => {
    expect(dates({ first_on: "2027-01-01", ends_on: "" })).toEqual([]);
    expect(dates({ first_on: "2027-01-01", ends_on: "2027-12-31", repeat_every: "0" })).toEqual([]);
    expect(dates({ first_on: "2027-01-01", ends_on: "2027-12-31", day_of_month: "31" })).toEqual(
      [],
    );
    const daily = { repeat_unit: "day" as const, first_on: "2027-01-01", ends_on: "2027-12-31" };
    expect(dates(daily).length).toBe(12);
  });

  it("knows a real day, the end of a short month and the day a month starts with", () => {
    expect(isDay("2027-02-28")).toBe(true);
    expect(isDay("2027-02-30")).toBe(false);
    expect(isDay("28-02-2027")).toBe(false);
    expect(addMonths("2027-01-31", 1)).toBe("2027-02-28");
    expect(addMonths("2027-11-30", 12)).toBe("2028-11-30");
    expect(dayOfMonth("2027-01-31")).toBe(28);
    expect(dayOfMonth("2027-01-07")).toBe(7);
  });

  it("says how often in words", () => {
    expect(repeatText({ repeat_every: 1, repeat_unit: "month", day_of_month: 5 })).toBe(
      "Every month on day 5",
    );
    expect(repeatText({ repeat_every: 2, repeat_unit: "week", day_of_month: null })).toBe(
      "Every 2 weeks",
    );
  });
});

describe("what the form starts with", () => {
  it("is every month from the first day, for the longest time, 2 days ahead, offered by me", () => {
    expect(startInput(form())).toEqual({
      plan_type: "standing_order",
      branch_id: place.south,
      workspace_id: place.home,
      person_id: "",
      address_id: place.office,
      repeat_every: "1",
      repeat_unit: "month",
      day_of_month: "10",
      first_on: "2027-01-10",
      ends_on: "2028-01-10",
      days_ahead: "2",
      needs_text: "",
      expected_amount: "",
      signed_by_staff_id: person.me,
      approval_note: "",
    });
  });

  it("takes over what a finished order had, and asks again for what is gone", () => {
    const f = form();
    f.start = {
      ...f.start,
      branch_id: place.north,
      workspace_id: place.home,
      address_id: place.homeAddress,
      person_id: "gone",
      needs_text: "Ten boxes",
      from_job: "HD-1",
    };
    const i = startInput(f);
    expect([i.branch_id, i.address_id, i.person_id, i.needs_text]).toEqual([
      place.north,
      place.homeAddress,
      "",
      "Ten boxes",
    ]);
  });

  it("for a change shows what is agreed, and leaves an address that is gone empty", () => {
    const f = form({ plan: plan({ address_id: "gone", expected_amount: 250 }) });
    const i = startInput(f);
    expect([i.address_id, i.expected_amount, i.needs_text]).toEqual(["", "250", "Ten boxes"]);
    expect(inputProblems(i, f)).toEqual(["address_required"]);
  });
});

describe("what is missing in the form", () => {
  const problems = (patch: Partial<PlanInput>, more?: Partial<FormData>) => {
    const f = form(more);
    return inputProblems({ ...startInput(f), needs_text: "Ten boxes", ...patch }, f);
  };
  it("accepts a filled form", () => expect(problems({})).toEqual([]));
  it.each([
    [{ needs_text: "  " }, "needs_required"],
    [{ repeat_every: "0" }, "repeat_invalid"],
    [{ repeat_every: "1.5" }, "repeat_invalid"],
    [{ day_of_month: "29" }, "day_of_month_invalid"],
    [{ days_ahead: "" }, "days_ahead_invalid"],
    [{ days_ahead: "31" }, "days_ahead_invalid"],
    [{ first_on: "2027-01-01", ends_on: "2027-06-01" }, "first_date_past"],
    [{ ends_on: "" }, "end_date_required"],
    [{ ends_on: "2027-01-09" }, "end_before_first"],
    [{ ends_on: "2028-01-11" }, "plan_too_long"],
    [{ day_of_month: "5", ends_on: "2027-02-01" }, "no_dates"],
    [{ address_id: "" }, "address_required"],
    [{ expected_amount: "ten" }, "amount_invalid"],
    [{ signed_by_staff_id: "" }, "signer_invalid"],
    [{ workspace_id: "" }, "workspace_closed"],
  ] as Array<[Partial<PlanInput>, string]>)("%j gives %s", (patch, key) => {
    expect(problems(patch)).toEqual([key]);
  });
  it("needs no address for a reminder call", () => {
    expect(problems({ plan_type: "reminder", address_id: "" })).toEqual([]);
  });
  it("lets an older one keep its last day after the company made the longest time shorter", () => {
    const f = form({ max_months: 1, plan: plan({ ends_on: "2027-12-05" }) });
    expect(inputProblems(startInput(f), f)).toEqual([]);
    expect(inputProblems({ ...startInput(f), ends_on: "2027-12-06" }, f)).toEqual([
      "plan_too_long",
    ]);
  });
});

describe("small things", () => {
  it("turns a refusal of the database into a known key", () => {
    expect(recurringErrorKeys({ hint: "date_closed" })).toEqual(["date_closed"]);
    expect(recurringErrorKeys({ hint: "nonsense", code: "42501" })).toEqual(["not_allowed"]);
    expect(recurringErrorKeys({ code: "22023" })).toEqual(["value_invalid"]);
    expect(recurringErrorKeys(null)).toEqual(["failed"]);
  });
  it("writes the WhatsApp link with only digits in the number", () => {
    const link = whatsAppLink({
      text: "Hello & welcome",
      number: "+91 90000 00001",
      empty: [],
      template_name: "x",
    });
    expect(link).toBe("https://wa.me/919000000001?text=Hello%20%26%20welcome");
  });
  it("says a problem in words and keeps a person's own note", () => {
    expect(problemText("late")).toBe("The date had passed before the order could be made.");
    expect(problemText("Call the son")).toBe("Call the son");
    expect(problemText(null)).toBeNull();
  });
  it("names only the parts that changed", () => {
    expect(
      editedFields({ needs_text: ["a", "b"], something: 1 } as Record<string, unknown>),
    ).toEqual(["needs_text"]);
  });
});
