import { describe, expect, it } from "vitest";
import jobs from "@/locales/en/jobs.json";
import {
  CANCEL_REASONS,
  DEFER_REASONS,
  ERROR_KEYS,
  ORDER_SOURCES,
  addressChoice,
  duplicatesFrom,
  errorKeysFrom,
  formatElapsed,
  formatTimeOfDay,
  boardView,
  groupBoard,
  isDelayed,
  parseTimeOfDay,
  stageMoves,
  type Board,
  type SheetStage,
} from "./model";

describe("formatElapsed", () => {
  it.each([
    [0, "0s"],
    [-5000, "0s"],
    [45_000, "45s"],
    [12 * 60_000 + 5000, "12m 05s"],
    [3 * 3600_000 + 4 * 60_000 + 9000, "3h 04m 09s"],
    [2 * 86400_000 + 3 * 3600_000 + 4 * 60_000, "2d 03h 04m"],
  ])("%i ms reads %s", (ms, text) => expect(formatElapsed(ms)).toBe(text));
});

describe("parseTimeOfDay (Ibrahim: any time format)", () => {
  it.each([
    ["3", "03:00"],
    ["3am", "03:00"],
    ["3 AM", "03:00"],
    ["3:00 a.m.", "03:00"],
    ["03:00", "03:00"],
    ["12 am", "00:00"],
    ["12pm", "12:00"],
    ["3.30pm", "15:30"],
    ["15:30", "15:30"],
    ["1530", "15:30"],
    ["noon", "12:00"],
    ["midnight", "00:00"],
    ["03:00:00", "03:00"],
  ])("%s reads %s", (input, out) => expect(parseTimeOfDay(input)).toBe(out));
  it.each(["", "25:00", "13pm", "3:75", "soon", "0am"])("%s is refused", (input) =>
    expect(parseTimeOfDay(input)).toBeNull(),
  );
  it("shows a stored time in 12-hour style", () => {
    expect(formatTimeOfDay("03:00:00")).toBe("3:00 AM");
    expect(formatTimeOfDay("15:30")).toBe("3:30 PM");
    expect(formatTimeOfDay("00:05")).toBe("12:05 AM");
  });
});

describe("errorKeysFrom", () => {
  it("reads several completion reasons at once", () =>
    expect(errorKeysFrom({ hint: "mobile_pending,proof_needed" })).toEqual([
      "mobile_pending",
      "proof_needed",
    ]));
  it("never passes raw database text through", () =>
    expect(errorKeysFrom({ hint: "select * from secrets" })).toEqual(["failed"]));
  it("treats a permission refusal as not allowed", () =>
    expect(errorKeysFrom({ code: "42501" })).toEqual(["not_allowed"]));
  it("explains a busy vehicle when a stage move would send it out (field N14)", () =>
    expect(errorKeysFrom({ hint: "vehicle_clash", code: "23514" })).toEqual(["vehicle_clash"]));
});

describe("duplicatesFrom (duplicate guard)", () => {
  const job = { id: "d1e00000-0000-4000-8000-000000000001", job_number: "LS-000004" };
  it("reads the open jobs the database listed", () => {
    expect(duplicatesFrom({ hint: "duplicate_open_job", details: JSON.stringify([job]) })).toEqual([
      job,
    ]);
  });
  it("keeps warning without links when the person may not open those jobs", () => {
    expect(duplicatesFrom({ hint: "duplicate_open_job", details: "[]" })).toEqual([]);
  });
  it("ignores anything else", () => {
    expect(duplicatesFrom({ hint: "not_allowed", details: JSON.stringify([job]) })).toBeUndefined();
    expect(duplicatesFrom({ hint: "duplicate_open_job", details: "not json" })).toBeUndefined();
    expect(
      duplicatesFrom({ hint: "duplicate_open_job", details: JSON.stringify({ a: 1 }) }),
    ).toBeUndefined();
    expect(
      duplicatesFrom({
        hint: "duplicate_open_job",
        details: JSON.stringify([{ id: "x", job_number: "<b>" }]),
      }),
    ).toEqual([]);
    expect(duplicatesFrom(null)).toBeUndefined();
  });
});

describe("language file", () => {
  const text = (path: string) =>
    path.split(".").reduce<unknown>((n, p) => (n as Record<string, unknown>)?.[p], jobs);
  it("has a sentence for every refusal", () => {
    for (const k of ERROR_KEYS) expect(typeof text(`errors.${k}`), k).toBe("string");
  });
  it("names every reason, source and history event", () => {
    for (const k of CANCEL_REASONS) expect(typeof text(`cancelReason.${k}`)).toBe("string");
    for (const k of ["pending_not_confirmed", "verification_rejected"])
      expect(typeof text(`cancelReason.${k}`)).toBe("string");
    for (const k of DEFER_REASONS) expect(typeof text(`defer.${k}`)).toBe("string");
    for (const k of [...ORDER_SOURCES, "quick_entry"])
      expect(typeof text(`source.${k}`)).toBe("string");
    for (const k of [
      "entered",
      "pending_entered",
      "confirmed",
      "moved",
      "cancel_requested",
      "cancel_rejected",
      "cancelled",
      "auto_cancelled",
      "verification_approved",
      "verification_rejected",
      "auto_closed",
      "auto_close_skipped",
      "team_corrected",
    ])
      expect(typeof text(`event.${k}`)).toBe("string");
  });
});

const job = (id: string, over: Partial<Board["jobs"][number]> = {}): Board["jobs"][number] => ({
  id,
  job_number: `PD-00000${id}`,
  branch_id: "b",
  stage_id: "s1",
  is_pending_lead: false,
  is_number_pending: false,
  is_deferred: false,
  call_back_on: null,
  trip_id: null,
  cancel_requested: false,
  needs_text: "x",
  requested_on: "2026-11-22",
  requested_window: null,
  order_source: "phone",
  entered_at: "2026-11-22T10:00:00Z",
  stage_changed_at: "2026-11-22T10:00:00Z",
  customer_name: "A",
  holder_name: null,
  customer_mobile: "9847012345",
  location_kind: "typed",
  has_location_link: false,
  assigned_name: null,
  ...over,
});

describe("groupBoard", () => {
  it("puts pending leads first, oldest on top, and every stage in order", () => {
    const board: Board = {
      server_time: "2026-11-22T11:00:00Z",
      completed_today: 0,
      stages: [
        { id: "s1", name: "New", tag: "new", colour: null },
        { id: "s2", name: "Packing", tag: "ready", colour: null },
      ],
      jobs: [
        job("1", { is_pending_lead: true, stage_id: null, entered_at: "2026-11-22T10:05:00Z" }),
        job("2", { is_pending_lead: true, stage_id: null, entered_at: "2026-11-22T10:01:00Z" }),
        job("3", { stage_id: "s2" }),
      ],
    };
    const g = groupBoard(board);
    expect(g.pending.map((j) => j.id)).toEqual(["2", "1"]);
    expect(g.columns.map((c) => [c.stage.name, c.jobs.length])).toEqual([
      ["New", 0],
      ["Packing", 1],
    ]);
  });
});

describe("workspace board view (Ibrahim, 1 Dec 2026)", () => {
  const NOW = new Date("2026-12-01T12:00:00Z").getTime();
  const min = (m: number) => new Date(NOW - m * 60_000).toISOString();
  const board: Board = {
    server_time: "2026-12-01T12:00:00Z",
    completed_today: 1,
    me_staff_id: "me",
    is_delivered_column_on: true,
    stages: [
      { id: "s1", name: "New", tag: "new", colour: null },
      { id: "s2", name: "Packing", tag: "ready", colour: null },
    ],
    delivered: [{ id: "s9", name: "Delivered", tag: "completed", colour: null }],
    jobs: [
      job("1", {
        stage_id: "s1",
        assigned_staff_id: "me",
        delay_started_at: min(10),
        delay_limit_minutes: 30,
      }),
      job("2", {
        stage_id: "s1",
        assigned_staff_id: "other",
        delay_started_at: min(45),
        delay_limit_minutes: 30,
      }),
      job("3", {
        stage_id: "s2",
        assigned_staff_id: "me",
        delay_started_at: min(90),
        delay_limit_minutes: 60,
      }),
      job("4", { is_pending_lead: true, stage_id: null }),
    ],
    delivered_jobs: [job("5", { stage_id: "s9", assigned_staff_id: "me" })],
  };
  const off = { delayedOnly: false, myOnly: false };

  it("a job is delayed only when its clock has run past its limit", () => {
    expect(isDelayed(board.jobs[0]!, NOW)).toBe(false);
    expect(isDelayed(board.jobs[1]!, NOW)).toBe(true);
    expect(isDelayed(board.delivered_jobs![0]!, NOW)).toBe(false);
  });

  it("marks the first stage and puts the Delivered column last", () => {
    const v = boardView(board, off, NOW);
    expect(v.columns.map((c) => [c.stage.name, c.kind, c.jobs.length])).toEqual([
      ["New", "first", 2],
      ["Packing", "middle", 1],
      ["Delivered", "delivered", 1],
    ]);
    // Delayed first inside a column.
    expect(v.columns[0]!.jobs.map((j) => j.id)).toEqual([board.jobs[1]!.id, board.jobs[0]!.id]);
    expect(v.delayedCount).toBe(2);
  });

  it("leaves the Delivered column out when the Owner has switched it off", () => {
    const v = boardView({ ...board, is_delivered_column_on: false, delivered_jobs: [] }, off, NOW);
    expect(v.columns.map((c) => c.kind)).toEqual(["first", "middle"]);
  });

  it("Delayed only and My orders only narrow the columns, never the pending leads", () => {
    const delayed = boardView(board, { delayedOnly: true, myOnly: false }, NOW);
    expect(delayed.columns.map((c) => c.jobs.length)).toEqual([1, 1, 0]);
    expect(delayed.pending).toHaveLength(1);
    const mine = boardView(board, { delayedOnly: false, myOnly: true }, NOW);
    expect(mine.columns.map((c) => c.jobs.length)).toEqual([1, 1, 1]);
    const both = boardView(board, { delayedOnly: true, myOnly: true }, NOW);
    expect(both.columns.map((c) => c.jobs.length)).toEqual([0, 1, 0]);
    expect(both.pending).toHaveLength(1);
  });

  it("My orders only shows nothing when the person is unknown", () => {
    const v = boardView({ ...board, me_staff_id: null }, { delayedOnly: false, myOnly: true }, NOW);
    expect(v.columns.every((c) => c.jobs.length === 0)).toBe(true);
  });
});

describe("stageMoves", () => {
  const s = (id: string, tag: SheetStage["tag"], sort: number, hidden = false): SheetStage => ({
    id,
    name: id,
    tag,
    colour: null,
    sort_order: sort,
    is_hidden: hidden,
  });
  const stages = [
    s("new", "new", 1),
    s("pack", "ready", 2),
    s("old", "ready", 3, true),
    s("verify", "verification", 4),
    s("go", "dispatched", 5),
    s("hold", "on_hold", 6),
    s("done", "completed", 7),
    s("cancel", "cancelled", 8),
  ];
  it("offers forward stages up to Verification, never past it, and skips hidden stages", () => {
    const m = stageMoves(stages, "new");
    expect(m.forward.map((x) => x.id)).toEqual(["pack", "verify"]);
    expect(m.back).toBeNull();
    expect(m.onHold?.id).toBe("hold");
  });
  it("from Verification offers only the next stage, and one step back", () => {
    const m = stageMoves(stages, "verify");
    expect(m.forward.map((x) => x.id)).toEqual(["go"]);
    expect(m.back?.id).toBe("pack");
  });
  it("never offers Cancelled as a move", () => {
    expect(stageMoves(stages, "go").forward.map((x) => x.id)).toEqual(["done"]);
  });
  const ids = (m: ReturnType<typeof stageMoves>) => [m.forward.map((x) => x.id), m.back?.id];
  it("from On hold goes back to where the order was held first, then on as from there (DL-5948)", () => {
    expect(ids(stageMoves(stages, "hold", "pack"))).toEqual([["pack", "verify"], "new"]);
    expect(ids(stageMoves(stages, "hold", "go"))).toEqual([["go", "done"], "verify"]);
    expect(ids(stageMoves(stages, "hold", "verify"))).toEqual([["verify"], "pack"]);
    expect(ids(stageMoves(stages, "hold", "new"))).toEqual([["new", "pack", "verify"], undefined]);
    expect(stageMoves(stages, "hold", "pack").onHold).toBeNull();
  });
  it("an On hold stage between two others is no step on the way back", () => {
    const early = stages.map((x) => (x.id === "hold" ? { ...x, sort_order: 4.5 } : x));
    expect(stageMoves(early, "go").back?.id).toBe("verify");
  });
});

describe("a saved address in a list", () => {
  it("tells two doors at one address apart", () => {
    const door = (
      landmark: string | null,
      label: "home" | "work" | "other" | null = null,
      label_text: string | null = null,
    ) =>
      addressChoice({
        address_text: "5 Hill Road",
        pin_code: "682001",
        landmark,
        label,
        label_text,
      });
    expect(door("Gate A")).toBe("5 Hill Road · 682001 · Gate A");
    expect(door("Gate B", "other", "Mother")).toBe("5 Hill Road · 682001 · Gate B · Mother");
    expect(door(null, "home")).toBe("5 Hill Road · 682001 · Home");
    expect(door(null, "work")).toBe("5 Hill Road · 682001 · Work");
    expect(door(null)).toBe("5 Hill Road · 682001");
  });
});
