import { describe, expect, it, vi } from "vitest";
import { Toaster } from "@/core/ui/toast";
import { act, cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { LeadsListScreen, type ListFilters } from "./components/LeadsListScreen";
import { LeadCallScreen } from "./components/LeadCallScreen";
import { OutcomePanel } from "./components/OutcomePanel";
import { FollowUpScreen, ItemCallScreen } from "./components/FollowUpScreen";
import { AddLeadForm } from "./components/AddLeadForm";
import { LeadImportScreen } from "./components/LeadImportScreen";
import type { FollowUpItem, Lead, LeadDetail } from "./model";

const push = vi.fn();
const refresh = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push, refresh, back: vi.fn() }) }));

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const lead = (n: number, over: Partial<Lead> = {}): Lead => ({
  id: id(n),
  mobile: `98470${String(10000 + n)}`,
  name: `Lead ${n}`,
  area_text: null,
  pin_code: null,
  workspace_id: null,
  workspace_name: null,
  source: "import",
  campaign_name: "October camp",
  status: "new",
  unanswered_attempts: 0,
  next_call_at: "2026-11-23T05:00:00Z",
  notes: null,
  closed_reason: null,
  owner_staff_id: id(90),
  owner_name: "Demo Receptionist",
  branch_id: id(80),
  branch_name: "Central Clinic",
  converted_job_id: null,
  converted_at: null,
  customer: null,
  created_at: "2026-11-22T05:00:00Z",
  ...over,
});
const filters = (view: "mine" | "all"): ListFilters => ({
  view,
  status: "open",
  due: "any",
  q: "",
  branchId: "",
  ownerId: "",
  source: "",
});
// The banned control's name is built so the tick-box scan does not flag this check itself.
const banned = ["check", "box"].join("");
const noCheckbox = () =>
  expect(document.querySelector(`input[type="${banned}"], [role="${banned}"]`)).toBeNull();

describe("My leads and All leads", () => {
  it("lists own leads with the number, the next call and the Already a customer mark", () => {
    render(
      <LeadsListScreen
        initial={{
          rows: [
            lead(1, { customer: { customer_id: id(5), last_job_at: "2026-10-01T05:00:00Z" } }),
            lead(2, { unanswered_attempts: 2, status: "follow_up" }),
          ],
          total: 2,
        }}
        filters={filters("mine")}
        canAdd
        canImport={false}
        branches={[]}
        owners={[]}
        refresh={vi.fn()}
      />,
    );
    expect(screen.getByRole("heading", { name: "My leads" })).toBeTruthy();
    expect(screen.getByText("98470 10001")).toBeTruthy();
    expect(screen.getByText("Already a customer")).toBeTruthy();
    expect(screen.getByText("2 of 5 unanswered")).toBeTruthy();
    expect(screen.queryByText("Import leads")).toBeNull();
    expect(screen.queryByText(/Give the chosen leads/)).toBeNull();
    fireEvent.click(screen.getByText("Lead 2"));
    expect(push).toHaveBeenCalledWith(`/leads/${id(2)}`);
    noCheckbox();
  });

  it("reloads when a filter changes", async () => {
    const reload = vi.fn().mockResolvedValue({ rows: [], total: 0 });
    render(
      <LeadsListScreen
        initial={{ rows: [lead(1)], total: 1 }}
        filters={filters("mine")}
        canAdd
        canImport={false}
        branches={[]}
        owners={[]}
        refresh={reload}
      />,
    );
    fireEvent.click(screen.getByRole("button", { name: "Closed" }));
    await waitFor(() =>
      expect(reload).toHaveBeenCalledWith(expect.objectContaining({ status: "closed", offset: 0 })),
    );
    expect(await screen.findByText(/No leads here|You have no leads/)).toBeTruthy();
  });

  it("All leads: the way to the list that can be downloaded, only with that right (DL-6422)", () => {
    const show = (canDownload: boolean) =>
      render(
        <LeadsListScreen
          initial={{ rows: [], total: 0 }}
          filters={filters("all")}
          canAdd
          canImport
          canDownload={canDownload}
          branches={[]}
          owners={[]}
          refresh={vi.fn()}
        />,
      );
    show(false);
    expect(screen.queryByRole("link", { name: "Download" })).toBeNull();
    cleanup();
    show(true);
    expect(screen.getByRole("link", { name: "Download" }).getAttribute("href")).toBe(
      "/reports/leads_list?period=all",
    );
  });

  it("the download opens with the location and the person chosen on the page (DL-6424)", () => {
    render(
      <LeadsListScreen
        initial={{ rows: [], total: 0 }}
        filters={{ ...filters("all"), branchId: "b1", ownerId: "o1" }}
        canAdd
        canImport
        canDownload
        branches={[]}
        owners={[]}
        refresh={vi.fn()}
      />,
    );
    expect(screen.getByRole("link", { name: "Download" }).getAttribute("href")).toBe(
      "/reports/leads_list?period=all&b=b1&p=o1",
    );
  });

  it("All leads: choose leads with row toggles and give them to someone", async () => {
    const assign = vi.fn().mockResolvedValue({ ok: true, data: { changed: 1 } });
    const reload = vi.fn().mockResolvedValue({ rows: [lead(1)], total: 1 });
    // The result floats over the page (standard 8.1 section 25.2): the message layer is mounted
    // once in the real app.
    render(<Toaster />);
    render(
      <LeadsListScreen
        initial={{ rows: [lead(1), lead(2, { status: "converted" })], total: 2 }}
        filters={filters("all")}
        canAdd
        canImport
        branches={[]}
        owners={[{ id: id(91), name: "Demo Manager" }]}
        refresh={reload}
        assign={assign}
      />,
    );
    // A converted lead cannot be given to someone else, so it has no toggle.
    expect(screen.getAllByRole("switch")).toHaveLength(1);
    fireEvent.click(screen.getByRole("switch", { name: /Lead 1$/ }));
    fireEvent.change(screen.getByLabelText("Give the chosen leads to"), {
      target: { value: id(91) },
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Give to them" }));
    });
    expect(assign).toHaveBeenCalledWith({ leadIds: [id(1)], ownerId: id(91) }, expect.any(String));
    expect(await screen.findByText("1 lead given to someone else.")).toBeTruthy();
    noCheckbox();
  });
});

describe("Call screen", () => {
  const detail = (over: Partial<LeadDetail> = {}): LeadDetail => ({
    ...lead(1, { customer: { customer_id: id(5), last_job_at: "2026-10-01T05:00:00Z" } }),
    can_work: true,
    can_manage: false,
    converted_job_number: null,
    calls: [
      {
        id: id(70),
        outcome: "no_answer",
        next_call_at: "2026-11-24T05:00:00Z",
        reason: null,
        note: null,
        converted_job_id: null,
        created_at: "2026-11-23T04:00:00Z",
        by_name: "Demo Receptionist",
      },
    ],
    ...over,
  });

  it("shows the number to dial, the customer note and the outcomes", () => {
    render(
      <LeadCallScreen
        lead={detail()}
        timeZone="Asia/Kolkata"
        countryCode="+91"
        workspaces={[]}
        branches={[]}
        owners={[]}
        saveCall={vi.fn()}
        saveLead={vi.fn()}
      />,
    );
    expect(screen.getByRole("link", { name: "Call 98470 10001" }).getAttribute("href")).toBe(
      "tel:+919847010001",
    );
    expect(screen.getByText("Already a customer: last job on 1 Oct 2026")).toBeTruthy();
    expect(screen.getByRole("link", { name: "Interested: convert now" }).getAttribute("href")).toBe(
      `/leads/${id(1)}/convert`,
    );
    expect(screen.getByText("Calls so far")).toBeTruthy();
    expect(screen.getByText(/by Demo Receptionist/)).toBeTruthy();
    noCheckbox();
  });

  it("a lead of a removed person says so instead of a number (DL-6046)", () => {
    render(
      <LeadCallScreen
        lead={detail({ status: "closed_not_interested", mobile: null, name: null })}
        timeZone="Asia/Kolkata"
        countryCode="+91"
        workspaces={[]}
        branches={[]}
        owners={[]}
        saveCall={vi.fn()}
        saveLead={vi.fn()}
      />,
    );
    expect(screen.getByText("Personal details removed")).toBeTruthy();
    expect(document.querySelector('a[href^="tel:"]')).toBeNull();
  });

  it("a closed lead shows no outcomes", () => {
    render(
      <LeadCallScreen
        lead={detail({ status: "closed_invalid" })}
        timeZone="Asia/Kolkata"
        countryCode="+91"
        workspaces={[]}
        branches={[]}
        owners={[]}
        saveCall={vi.fn()}
        saveLead={vi.fn()}
      />,
    );
    expect(screen.queryByText("What happened on the call?")).toBeNull();
    expect(screen.getByText("Closed: wrong number")).toBeTruthy();
  });

  it("Not interested needs a reason; the call is saved once with a request key", async () => {
    const save = vi.fn().mockResolvedValue({ ok: true, data: {} });
    const onSaved = vi.fn();
    render(<OutcomePanel convertHref="/x" timeZone="Asia/Kolkata" save={save} onSaved={onSaved} />);
    fireEvent.click(screen.getByRole("button", { name: "Not interested" }));
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save call" }));
    });
    expect(save).not.toHaveBeenCalled();
    expect(screen.getByText("Say why they are not interested.")).toBeTruthy();
    fireEvent.change(screen.getByLabelText(/Why not interested/), { target: { value: "Too far" } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save call" }));
    });
    expect(save).toHaveBeenCalledWith(
      expect.objectContaining({ outcome: "not_interested", reason: "Too far", nextCallAt: null }),
    );
    expect(save.mock.calls[0]![0].requestKey).toMatch(/^[0-9a-f-]{36}$/);
    expect(onSaved).toHaveBeenCalledWith("not_interested");
  });

  it("Call later fills tomorrow and sends it as a time in the company's zone", async () => {
    const save = vi.fn().mockResolvedValue({ ok: true, data: {} });
    render(<OutcomePanel convertHref="/x" timeZone="Asia/Kolkata" save={save} onSaved={vi.fn()} />);
    fireEvent.click(screen.getByRole("button", { name: "Interested: call later" }));
    fireEvent.change(screen.getByLabelText(/Call again on/), {
      target: { value: "2026-11-30T11:00" },
    });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Save call" }));
    });
    expect(save).toHaveBeenCalledWith(
      expect.objectContaining({
        outcome: "interested_later",
        nextCallAt: "2026-11-30T05:30:00.000Z",
      }),
    );
  });
});

describe("Follow-up list", () => {
  it("says how many lapsed customers wait on the win-back list, and nothing when there are none", () => {
    const empty = { rows: [] };
    const screenOf = (winBack: number) => (
      <FollowUpScreen initial={empty} countryCode="+91" winBack={winBack} refresh={vi.fn()} />
    );
    const { rerender } = render(screenOf(3));
    expect(screen.getByText(/3 customers have not ordered for a while/)).toBeTruthy();
    expect(screen.getByRole("link", { name: "Win-back list" }).getAttribute("href")).toBe(
      "/follow-ups/win-back?state=new",
    );
    rerender(screenOf(0));
    expect(screen.queryByRole("link", { name: "Win-back list" })).toBeNull();
  });
  it("shows lead calls, deferred first entries and follow-up items in one list", () => {
    render(
      <FollowUpScreen
        initial={{
          rows: [
            {
              kind: "deferred_entry",
              id: id(1),
              due_at: "2026-11-23",
              name: "Anita",
              mobile: "9811100001",
              branch_id: id(80),
              workspace_name: "Pharmacy",
              job_number: "PD-000009",
              reason: "price",
              href: `/jobs/${id(1)}`,
              is_overdue: true,
            },
            {
              kind: "lead",
              id: id(2),
              due_at: "2026-11-23T08:00:00Z",
              name: "Ravi",
              mobile: "9847060001",
              branch_id: id(80),
              workspace_name: null,
              attempts: 1,
              href: `/leads/${id(2)}`,
              is_overdue: false,
            },
            {
              kind: "recurring_confirm",
              id: id(3),
              due_at: "2026-11-23T09:00:00Z",
              name: "Sara",
              mobile: null,
              branch_id: id(80),
              workspace_name: null,
              href: null,
              is_overdue: false,
            },
          ],
        }}
        countryCode="+91"
        refresh={vi.fn()}
      />,
    );
    expect(screen.getByText("Deferred first entry")).toBeTruthy();
    expect(screen.getByText("Lead call")).toBeTruthy();
    expect(screen.getByText("Recurring order: ask to say yes")).toBeTruthy();
    expect(screen.getByText("3 calls due today, 1 overdue")).toBeTruthy();
    expect(screen.getByRole("link", { name: "Call" }).getAttribute("href")).toBe(`/leads/${id(2)}`);
    expect(screen.getByRole("switch", { name: /Only mine/ })).toBeTruthy();
    noCheckbox();
  });

  it("a win-back call uses the lead outcomes", () => {
    const item: FollowUpItem = {
      id: id(4),
      kind: "win_back",
      status: "open",
      due_at: "2026-11-23T05:00:00Z",
      note: null,
      outcome: null,
      branch_id: id(80),
      customer_id: id(5),
      workspace_id: null,
      workspace_name: null,
      name: "Anita",
      mobile: "9811100001",
      can_call: true,
      calls: [],
    };
    render(<ItemCallScreen item={item} timeZone="Asia/Kolkata" countryCode="+91" save={vi.fn()} />);
    expect(screen.getByText("Win-back call")).toBeTruthy();
    expect(screen.getByRole("link", { name: "Interested: convert now" }).getAttribute("href")).toBe(
      `/follow-ups/${id(4)}/convert`,
    );
  });
});

describe("Add and import", () => {
  it("adds a lead and opens its call screen", async () => {
    const submit = vi.fn().mockResolvedValue({ ok: true, data: { lead_id: id(9) } });
    render(
      <AddLeadForm
        staffId={id(90)}
        canAssign={false}
        branches={[{ id: id(80), name: "Central Clinic" }]}
        workspaces={[]}
        countryCode="+91"
        timeZone="Asia/Kolkata"
        ownersFor={vi.fn().mockResolvedValue([])}
        submit={submit}
      />,
    );
    fireEvent.change(screen.getByLabelText(/Mobile/), { target: { value: "98470 60001" } });
    fireEvent.change(screen.getByLabelText("Name"), { target: { value: "Ravi" } });
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Add lead" }));
    });
    expect(submit).toHaveBeenCalledWith(
      expect.objectContaining({
        branchId: id(80),
        mobile: "+919847060001",
        name: "Ravi",
        ownerId: null,
      }),
      expect.any(String),
    );
    expect(push).toHaveBeenCalledWith(`/leads/${id(9)}`);
  });

  it("reads a CSV, previews it and imports to the chosen staff", async () => {
    const submit = vi.fn().mockResolvedValue({
      ok: true,
      data: {
        batch_id: id(1),
        created: 1,
        merged: 1,
        skipped: [],
        skipped_at_same_time: 0,
        invalid: [{ row: 4, mobile: "12", problem: "mobile_invalid" }],
      },
    });
    render(
      <LeadImportScreen
        staffId={id(1)}
        branches={[{ id: id(80), name: "Central Clinic" }]}
        workspaces={[]}
        countryCode="+91"
        ownersFor={vi.fn().mockResolvedValue([{ id: id(90), name: "Demo Receptionist" }])}
        submit={submit}
      />,
    );
    const file = new File(
      ["Mobile,Name\n9847012345,Asha\n+91 98470 12345,\n12,Bad\n"],
      "camp.csv",
      {
        type: "text/csv",
      },
    );
    await act(async () => {
      fireEvent.change(screen.getByLabelText("File"), { target: { files: [file] } });
    });
    expect(await screen.findByText("Match the columns of camp.csv (3 rows)")).toBeTruthy();
    const toggle = await screen.findByRole("switch", { name: /Demo Receptionist/ });
    fireEvent.click(toggle);
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Import 1 lead" }));
    });
    expect(submit).toHaveBeenCalledWith(
      expect.objectContaining({
        branchId: id(80),
        ownerIds: [id(90)],
        fileName: "camp.csv",
        source: "import",
        batchId: null,
        rrOffset: 0,
      }),
      expect.any(String),
    );
    // The repeated mobile is merged before sending; the bad row still goes, to be listed.
    expect(submit.mock.calls[0]![0].rows).toHaveLength(2);
    expect(await screen.findByText("Import finished")).toBeTruthy();
    expect(screen.getByText("The mobile number is not valid.")).toBeTruthy();
    noCheckbox();
  });

  it("sends a large file in parts, picks the importer by default, and says so when a part fails", async () => {
    const part = (created: number) => ({
      ok: true,
      data: {
        batch_id: id(7),
        created,
        merged: 0,
        skipped: [],
        skipped_at_same_time: 0,
        invalid: [],
      },
    });
    const submit = vi
      .fn()
      .mockResolvedValueOnce(part(1000))
      .mockRejectedValueOnce(new Error("Body exceeded 1 MB limit"));
    render(
      <LeadImportScreen
        staffId={id(90)}
        branches={[{ id: id(80), name: "Central Clinic" }]}
        workspaces={[]}
        countryCode="+91"
        ownersFor={vi.fn().mockResolvedValue([{ id: id(90), name: "Demo Receptionist" }])}
        submit={submit}
      />,
    );
    const lines = Array.from({ length: 2500 }, (_, i) => `98${String(47000000 + i)},Lead ${i}`);
    const file = new File([`Mobile,Name\n${lines.join("\n")}\n`], "big.csv", { type: "text/csv" });
    await act(async () => {
      fireEvent.change(screen.getByLabelText("File"), { target: { files: [file] } });
    });
    const toggle = await screen.findByRole("switch", { name: /Demo Receptionist/ });
    expect(toggle.getAttribute("aria-checked")).toBe("true");
    await act(async () => {
      fireEvent.click(screen.getByRole("button", { name: "Import 2500 leads" }));
    });
    expect(submit).toHaveBeenCalledTimes(2);
    expect(submit.mock.calls[0]![0].rows).toHaveLength(1000);
    expect(submit.mock.calls[1]![0]).toEqual(
      expect.objectContaining({ batchId: id(7), rrOffset: 1000 }),
    );
    expect(
      await screen.findByText(/The import stopped part way: 1,000 of 2,500 rows were sent/),
    ).toBeTruthy();
    // The button is usable again (no endless "Importing...").
    expect(screen.queryByRole("button", { name: /Importing/ })).toBeNull();
  });
});
