// Server-side payment mode actions. Every action checks the permission on the server, validates
// its input, applies the same rules the database enforces, then writes as the signed-in user so
// row level security and the database guard check it all again (Playbook 10.2).
// Framework-free on purpose: the route wires it to the signed-in user's database connection.
import {
  type PaymentMode,
  REASON_MAX,
  REASON_MIN,
  canChangeCashLike,
  canDelete,
  canRename,
  canSwitchOn,
  isLoyaltyMode,
  isPayLaterMode,
  isUuid,
  nameError,
  normaliseName,
} from "./model";

export const MANAGE_PERMISSION = "access.manage_settings";

export type ErrorKey =
  | "notAllowed"
  | "invalid"
  | "notFound"
  | "nameRequired"
  | "nameTooLong"
  | "nameTaken"
  | "locked"
  | "payLaterSwitch"
  | "loyaltySwitch"
  | "builtInFixed"
  | "usedCashLikeFixed"
  | "cannotDelete"
  | "reasonRequired"
  | "failed";

export type ActionResult = { ok: true } | { ok: false; errorKey: ErrorKey };

/** A database refusal, carrying the Postgres error code. */
export class StoreError extends Error {
  constructor(
    public readonly code: string,
    message: string,
  ) {
    super(message);
  }
}

export interface PaymentModesStore {
  list(): Promise<PaymentMode[]>;
  insert(input: { name: string; isCashLike: boolean }): Promise<void>;
  update(
    id: string,
    patch: { name?: string; isCashLike?: boolean; isActive?: boolean },
  ): Promise<void>;
  remove(id: string, reason: string): Promise<void>;
}

export interface PaymentModeDeps {
  store: PaymentModesStore;
  hasPermission: (key: string) => Promise<boolean>;
}

const fail = (errorKey: ErrorKey): ActionResult => ({ ok: false, errorKey });

function fromStoreError(e: unknown): ActionResult {
  if (e instanceof StoreError) {
    if (e.code === "23505") return fail("nameTaken");
    if (e.code === "23514") return fail("invalid");
    if (e.code === "22023") return fail("reasonRequired");
    if (e.code === "42501") return fail("notAllowed");
  }
  return fail("failed");
}

const asRecord = (v: unknown): Record<string, unknown> | null =>
  v && typeof v === "object" && !Array.isArray(v) ? (v as Record<string, unknown>) : null;

export function paymentModeActions({ store, hasPermission }: PaymentModeDeps) {
  /** Permission, input shape and the current mode, or the reason to stop. */
  async function load(
    input: unknown,
  ): Promise<
    | { ok: false; result: ActionResult }
    | { ok: true; args: Record<string, unknown>; modes: PaymentMode[]; mode: PaymentMode | null }
  > {
    if (!(await hasPermission(MANAGE_PERMISSION))) return { ok: false, result: fail("notAllowed") };
    const args = asRecord(input);
    if (!args) return { ok: false, result: fail("invalid") };
    const modes = await store.list();
    if (args.id === undefined) return { ok: true, args, modes, mode: null };
    if (!isUuid(args.id)) return { ok: false, result: fail("invalid") };
    const mode = modes.find((m) => m.id === args.id) ?? null;
    if (!mode) return { ok: false, result: fail("notFound") };
    return { ok: true, args, modes, mode };
  }

  async function run(write: () => Promise<void>): Promise<ActionResult> {
    try {
      await write();
      return { ok: true };
    } catch (e) {
      return fromStoreError(e);
    }
  }

  return {
    async add(input: unknown): Promise<ActionResult> {
      const l = await load(input);
      if (!l.ok) return l.result;
      const { name, isCashLike } = l.args;
      if (typeof name !== "string" || typeof isCashLike !== "boolean" || l.args.id !== undefined) {
        return fail("invalid");
      }
      const err = nameError(name, l.modes);
      if (err) return fail(err);
      return run(() => store.insert({ name: normaliseName(name), isCashLike }));
    },

    async setActive(input: unknown): Promise<ActionResult> {
      const l = await load(input);
      if (!l.ok) return l.result;
      if (!l.mode || typeof l.args.isActive !== "boolean") return fail("invalid");
      if (l.args.isActive && !canSwitchOn(l.mode)) return fail("locked");
      if (isPayLaterMode(l.mode)) return fail("payLaterSwitch");
      if (isLoyaltyMode(l.mode)) return fail("loyaltySwitch");
      return run(() => store.update(l.mode!.id, { isActive: l.args.isActive as boolean }));
    },

    async setCashLike(input: unknown): Promise<ActionResult> {
      const l = await load(input);
      if (!l.ok) return l.result;
      if (!l.mode || typeof l.args.isCashLike !== "boolean") return fail("invalid");
      if (l.mode.isBuiltIn) return fail("builtInFixed");
      if (!canChangeCashLike(l.mode)) return fail("usedCashLikeFixed");
      return run(() => store.update(l.mode!.id, { isCashLike: l.args.isCashLike as boolean }));
    },

    async rename(input: unknown): Promise<ActionResult> {
      const l = await load(input);
      if (!l.ok) return l.result;
      if (!l.mode || typeof l.args.name !== "string") return fail("invalid");
      if (!canRename(l.mode)) return fail("builtInFixed");
      const err = nameError(l.args.name, l.modes, l.mode.id);
      if (err) return fail(err);
      return run(() => store.update(l.mode!.id, { name: normaliseName(l.args.name as string) }));
    },

    async remove(input: unknown): Promise<ActionResult> {
      const l = await load(input);
      if (!l.ok) return l.result;
      if (!l.mode || typeof l.args.reason !== "string") return fail("invalid");
      const reason = l.args.reason.trim();
      if (reason.length < REASON_MIN || reason.length > REASON_MAX) return fail("reasonRequired");
      if (!canDelete(l.mode)) return fail("cannotDelete");
      return run(() => store.remove(l.mode!.id, reason));
    },
  };
}

export type PaymentModeActions = ReturnType<typeof paymentModeActions>;
