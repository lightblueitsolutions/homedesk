import { describe, expect, it, vi } from "vitest";
import { type PaymentModesStore, StoreError, paymentModeActions } from "./actions";
import { type PaymentMode, BUILT_IN_KEYS, fromRow } from "./model";
import en from "@/locales/en/paymentModes.json";

const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;

function mode(n: number, over: Partial<PaymentMode> = {}): PaymentMode {
  return {
    id: id(n),
    name: `Mode ${n}`,
    baseKey: null,
    isBuiltIn: false,
    isCashLike: false,
    isActive: true,
    isLocked: false,
    isUsed: false,
    sortOrder: 100,
    ...over,
  };
}

const builtIns: PaymentMode[] = [
  mode(1, { name: "Cash", baseKey: "cash", isBuiltIn: true, isCashLike: true, sortOrder: 10 }),
  mode(2, { name: "UPI", baseKey: "upi", isBuiltIn: true, sortOrder: 20 }),
  mode(4, {
    name: "Loyalty Points",
    baseKey: "loyalty_points",
    isBuiltIn: true,
    isActive: false,
    isLocked: true,
  }),
  mode(5, {
    name: "Pay Later",
    baseKey: "pay_later",
    isBuiltIn: true,
    isActive: false,
    isLocked: true,
  }),
];
const cheque = mode(10, { name: "Cheque", isCashLike: true });
const usedTransfer = mode(11, { name: "Bank transfer", isUsed: true });

function setup(allowed = true, modes: PaymentMode[] = [...builtIns, cheque, usedTransfer]) {
  const store: PaymentModesStore = {
    list: vi.fn(async () => modes),
    insert: vi.fn(async () => {}),
    update: vi.fn(async () => {}),
    remove: vi.fn(async () => {}),
  };
  const hasPermission = vi.fn(async (key: string) => allowed && key === "access.manage_settings");
  return { store, hasPermission, actions: paymentModeActions({ store, hasPermission }) };
}

const writes = (s: PaymentModesStore) =>
  [s.insert, s.update, s.remove].reduce(
    (n, f) => n + (f as ReturnType<typeof vi.fn>).mock.calls.length,
    0,
  );

describe("payment mode actions: permission", () => {
  it("refuses every action without Manage settings, before reading or writing anything", async () => {
    const { actions, store } = setup(false);
    const results = await Promise.all([
      actions.add({ name: "Cheque 2", isCashLike: true }),
      actions.setActive({ id: cheque.id, isActive: false }),
      actions.setCashLike({ id: cheque.id, isCashLike: false }),
      actions.rename({ id: cheque.id, name: "Cheques" }),
      actions.remove({ id: cheque.id, reason: "Not used" }),
    ]);
    for (const r of results) expect(r).toEqual({ ok: false, errorKey: "notAllowed" });
    expect(store.list).not.toHaveBeenCalled();
    expect(writes(store)).toBe(0);
  });
});

describe("payment mode actions: rules", () => {
  it("adds a custom mode with a cleaned-up name", async () => {
    const { actions, store } = setup();
    expect(await actions.add({ name: "  Bank   cheque ", isCashLike: true })).toEqual({ ok: true });
    expect(store.insert).toHaveBeenCalledWith({ name: "Bank cheque", isCashLike: true });
  });

  it("refuses duplicate, empty, too long and malformed names", async () => {
    const { actions, store } = setup();
    expect(await actions.add({ name: "cash", isCashLike: false })).toEqual({
      ok: false,
      errorKey: "nameTaken",
    });
    expect(await actions.add({ name: "   ", isCashLike: false })).toEqual({
      ok: false,
      errorKey: "nameRequired",
    });
    expect(await actions.add({ name: "x".repeat(41), isCashLike: false })).toEqual({
      ok: false,
      errorKey: "nameTooLong",
    });
    expect(await actions.add({ name: 5, isCashLike: false })).toEqual({
      ok: false,
      errorKey: "invalid",
    });
    expect(await actions.add({ name: "Ok", isCashLike: "yes" })).toEqual({
      ok: false,
      errorKey: "invalid",
    });
    expect(await actions.add(null)).toEqual({ ok: false, errorKey: "invalid" });
    expect(writes(store)).toBe(0);
  });

  it("never switches on Loyalty Points or Pay Later", async () => {
    const { actions, store } = setup();
    expect(await actions.setActive({ id: id(4), isActive: true })).toEqual({
      ok: false,
      errorKey: "locked",
    });
    expect(await actions.setActive({ id: id(5), isActive: true })).toEqual({
      ok: false,
      errorKey: "locked",
    });
    expect(writes(store)).toBe(0);
  });

  it("switches modes off and on, including built-in and used ones", async () => {
    const { actions, store } = setup();
    expect(await actions.setActive({ id: id(1), isActive: false })).toEqual({ ok: true });
    expect(await actions.setActive({ id: usedTransfer.id, isActive: false })).toEqual({ ok: true });
    expect(store.update).toHaveBeenCalledWith(id(1), { isActive: false });
  });

  it("keeps built-in names and cash-like flags fixed", async () => {
    const { actions, store } = setup();
    expect(await actions.rename({ id: id(2), name: "Online" })).toEqual({
      ok: false,
      errorKey: "builtInFixed",
    });
    expect(await actions.setCashLike({ id: id(1), isCashLike: false })).toEqual({
      ok: false,
      errorKey: "builtInFixed",
    });
    expect(writes(store)).toBe(0);
  });

  it("fixes the cash-like flag once a mode has payments", async () => {
    const { actions, store } = setup();
    expect(await actions.setCashLike({ id: usedTransfer.id, isCashLike: true })).toEqual({
      ok: false,
      errorKey: "usedCashLikeFixed",
    });
    expect(await actions.setCashLike({ id: cheque.id, isCashLike: false })).toEqual({ ok: true });
    expect(store.update).toHaveBeenCalledTimes(1);
  });

  it("renames a custom mode, but not to another mode's name", async () => {
    const { actions, store } = setup();
    expect(await actions.rename({ id: cheque.id, name: "UPI" })).toEqual({
      ok: false,
      errorKey: "nameTaken",
    });
    expect(await actions.rename({ id: cheque.id, name: "cheque" })).toEqual({ ok: true });
    expect(store.update).toHaveBeenCalledWith(cheque.id, { name: "cheque" });
  });

  it("deletes only unused custom modes, and only with a reason", async () => {
    const { actions, store } = setup();
    expect(await actions.remove({ id: id(2), reason: "Never used" })).toEqual({
      ok: false,
      errorKey: "cannotDelete",
    });
    expect(await actions.remove({ id: usedTransfer.id, reason: "Typo" })).toEqual({
      ok: false,
      errorKey: "cannotDelete",
    });
    expect(await actions.remove({ id: cheque.id, reason: " a " })).toEqual({
      ok: false,
      errorKey: "reasonRequired",
    });
    expect(await actions.remove({ id: cheque.id, reason: "Added by mistake" })).toEqual({
      ok: true,
    });
    expect(store.remove).toHaveBeenCalledWith(cheque.id, "Added by mistake");
    expect(store.remove).toHaveBeenCalledTimes(1);
  });

  it("refuses unknown or malformed ids", async () => {
    const { actions } = setup();
    expect(await actions.setActive({ id: "not-a-uuid", isActive: true })).toEqual({
      ok: false,
      errorKey: "invalid",
    });
    expect(await actions.setActive({ id: id(99), isActive: true })).toEqual({
      ok: false,
      errorKey: "notFound",
    });
  });

  it("turns database refusals into plain messages", async () => {
    const { actions, store } = setup();
    vi.mocked(store.insert).mockRejectedValueOnce(new StoreError("23505", "duplicate"));
    expect(await actions.add({ name: "Wallet", isCashLike: false })).toEqual({
      ok: false,
      errorKey: "nameTaken",
    });
    vi.mocked(store.update).mockRejectedValueOnce(new StoreError("42501", "guard"));
    expect(await actions.setActive({ id: cheque.id, isActive: false })).toEqual({
      ok: false,
      errorKey: "notAllowed",
    });
    vi.mocked(store.update).mockRejectedValueOnce(new Error("network"));
    expect(await actions.setActive({ id: cheque.id, isActive: false })).toEqual({
      ok: false,
      errorKey: "failed",
    });
  });
});

describe("payment mode model", () => {
  it("reads database rows; a mode with a first payment is used", () => {
    const m = fromRow({
      id: id(1),
      name: "Cash",
      base_key: "cash",
      is_built_in: true,
      is_cash_like: true,
      is_active: true,
      is_locked: false,
      first_used_at: "2026-11-22T10:00:00Z",
      sort_order: 10,
    });
    expect(m).toMatchObject({ baseKey: "cash", isUsed: true, isCashLike: true });
  });

  it("has a message for every error and a name for every built-in mode", () => {
    const keys = [
      "notAllowed",
      "invalid",
      "notFound",
      "nameRequired",
      "nameTooLong",
      "nameTaken",
      "locked",
      "builtInFixed",
      "usedCashLikeFixed",
      "cannotDelete",
      "reasonRequired",
      "failed",
    ];
    for (const k of keys) expect(typeof (en.error as Record<string, string>)[k]).toBe("string");
    for (const k of BUILT_IN_KEYS)
      expect(typeof (en.builtIn as Record<string, string>)[k]).toBe("string");
  });
});
