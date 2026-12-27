import { describe, expect, it } from "vitest";
import {
  badPlaceholder,
  canAddCustomField,
  canAddQuickEntry,
  isPhone,
  isVehicleNumber,
  moveStage,
  movableStages,
  normaliseVehicleNumber,
  sortStages,
  vehicleKey,
} from "./validation";
import type { CustomField, QuickEntryButton, Stage } from "./types";

const stage = (id: string, tag: Stage["tag"], sort_order: number): Stage => ({
  id,
  workspace_id: "w",
  name: id,
  tag,
  colour: "blue",
  sort_order,
  is_hidden: false,
});

describe("message placeholders", () => {
  it("accepts the listed placeholders", () => {
    expect(badPlaceholder("Hi {customer name}, {job number} on {date} at {time}")).toBeNull();
  });
  it("refuses unknown and unclosed ones", () => {
    expect(badPlaceholder("Hi {customer nam}")).toBe("{customer nam}");
    expect(badPlaceholder("Hi {date")).toBe("{");
    expect(badPlaceholder("Hi date}")).toBe("}");
  });
  it("knows that a points reminder is about a customer, not about an order (DL-6418)", () => {
    const text = "Hello {customer name}, {points} points end on {expiry date}. {branch phone}";
    expect(badPlaceholder(text, "points_expiring")).toBeNull();
    expect(badPlaceholder("Order {job number}", "points_expiring")).toBe("{job number}");
    expect(badPlaceholder(text, "custom")).toBe("{points}");
    expect(badPlaceholder(text)).toBe("{points}");
  });
  it("a recurring order message has its own placeholders, and an order message does not take them (DL-6109)", () => {
    const text = "Hi {customer name}, {how often}, next {next date}, until {end date}";
    expect(badPlaceholder(text, "plan_confirmed")).toBeNull();
    expect(badPlaceholder("Hi {job number}", "plan_ended")).toBe("{job number}");
    expect(badPlaceholder(text, "job_received")).toBe("{how often}");
  });
});

describe("vehicle numbers", () => {
  it("normalises and compares ignoring spaces and dashes", () => {
    expect(normaliseVehicleNumber("  kl 07   ab 1234 ")).toBe("KL 07 AB 1234");
    expect(vehicleKey("KL 07-AB 1234")).toBe(vehicleKey("kl07ab1234"));
    expect(isVehicleNumber("kl 07 ab 1234")).toBe(true);
    expect(isVehicleNumber("x")).toBe(false);
  });
  it("checks phone numbers", () => {
    expect(isPhone("+919876543210")).toBe(true);
    expect(isPhone("9876543210")).toBe(false);
    expect(isPhone("98 76")).toBe(false);
  });
});

describe("limits", () => {
  it("allows 15 custom fields switched on, not 16", () => {
    const fields = (n: number, active = true) =>
      Array.from(
        { length: n },
        (_, i) => ({ id: String(i), workspace_id: "w", is_active: active }) as CustomField,
      );
    expect(canAddCustomField(fields(14), "w")).toBe(true);
    expect(canAddCustomField(fields(15), "w")).toBe(false);
    expect(canAddCustomField(fields(15, false), "w")).toBe(true);
  });
  it("allows 3 Quick Entry buttons switched on, not 4", () => {
    const b = (n: number) =>
      Array.from(
        { length: n },
        (_, i) => ({ id: String(i), workspace_id: "w", is_active: true }) as QuickEntryButton,
      );
    expect(canAddQuickEntry(b(2), "w")).toBe(true);
    expect(canAddQuickEntry(b(3), "w")).toBe(false);
  });
});

describe("stages", () => {
  const stages = [
    stage("cancelled", "cancelled", 1000000),
    stage("done", "completed", 999999),
    stage("new", "new", 0),
    stage("b", "dispatched", 20),
    stage("a", "ready", 10),
    stage("verify", "verification", 5),
  ];
  it("sorts into flow order", () => {
    expect(sortStages(stages).map((s) => s.id)).toEqual([
      "new",
      "verify",
      "a",
      "b",
      "done",
      "cancelled",
    ]);
  });
  it("lets people move only their own stages", () => {
    expect(movableStages(stages).map((s) => s.id)).toEqual(["a", "b"]);
    expect(moveStage(stages, "b", -1)).toEqual(["b", "a"]);
    expect(moveStage(stages, "a", -1)).toEqual(["a", "b"]);
    expect(moveStage(stages, "new", 1)).toEqual(["a", "b"]);
  });
  it("needs no minimum of in-between stages", () => {
    const two = [
      stage("new", "new", 0),
      stage("done", "completed", 999999),
      stage("x", "cancelled", 1000000),
    ];
    expect(movableStages(two)).toEqual([]);
  });
});
