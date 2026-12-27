// The customers door on the server. Checks the request's shape and the person's permission for
// the screen, then runs the call as the signed-in person (the repository is built on their own
// session), so row level security and the database rules check everything again (Playbook 10.2).
// Framework-free so it can be tested without a browser.
import type { CustomersServer } from "../data/supabase";
import { CustomersError, LAST_JOB_FILTERS, NOT_FOUND, SORTS } from "../types";
import { MAX_IMPORT_ROWS, type ImportRow } from "../lib/csv";
import { maySetting } from "@/core/permissions/settings-access";

export interface Who {
  tenantId: string;
  isOwner: boolean;
  permissions: Record<string, string>;
  /** The person's own locations; the row rules may also name others, for orders only (DL-5923). */
  branchIds?: readonly string[];
}

export type Outcome = { status: number; body: Record<string, unknown> };
const out = (status: number, body: Record<string, unknown>): Outcome => ({ status, body });
const bad = () => out(400, { error: "bad_request" });

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const isId = (v: unknown): v is string => typeof v === "string" && uuid.test(v);
const text = (v: unknown, max: number): v is string => typeof v === "string" && v.length <= max;
const obj = (v: unknown): v is Record<string, unknown> =>
  !!v && typeof v === "object" && !Array.isArray(v);

/** Only these fields may be sent; tenant, status, merge and removal fields never are. */
const CUSTOMER_FIELDS = [
  "name",
  "alternate_phone",
  "gender",
  "date_of_birth",
  "preferred_branch_id",
  "source",
];
const ADDRESS_FIELDS = [
  "label",
  "label_text",
  "address_text",
  "address_line1",
  "address_line2",
  "address_line3",
  "city",
  "state_code",
  "country_code",
  "map_link",
  "landmark",
  "pin_code",
  "is_default",
];
const FLAG_TYPE_FIELDS = ["id", "name", "tone", "is_active", "sort_order"];

function pick(v: unknown, fields: string[]): Record<string, unknown> | null {
  if (!obj(v)) return null;
  const clean: Record<string, unknown> = {};
  for (const [k, val] of Object.entries(v)) {
    if (!fields.includes(k)) return null; // an unknown field refuses the whole request
    if (val !== null && typeof val === "string" && val.length > 2000) return null;
    clean[k] = val;
  }
  return clean;
}

function allowed(who: Who, key: string, full = false): boolean {
  if (who.isOwner) return true;
  const scope = who.permissions[key];
  return full ? scope === "full" : scope !== undefined;
}

/** A person-readable reason. Raw database wording is replaced by a plain message. */
export function failure(e: unknown): Outcome {
  if (!(e instanceof CustomersError)) return out(400, { error: "invalid" });
  if (e.code === NOT_FOUND) return out(404, { error: NOT_FOUND });
  if (e.code === "42501") return out(403, { error: "forbidden", message: e.message });
  if (e.code === "23505")
    return out(409, { error: "duplicate", message: e.message, existingId: e.hint ?? null });
  const own = ["22023", "23514", "P0002", "HD001"].includes(e.code ?? "");
  const technical = /violates|constraint|duplicate key|syntax|relation|column/i.test(e.message);
  return out(
    400,
    own && !technical ? { error: "refused", message: e.message } : { error: "invalid" },
  );
}

/** Every change carries the screen's one-time key (standard 1.3); reads and a trial import do not. */
export const KEYED_OPS = [
  "create",
  "update",
  "addAddress",
  "updateAddress",
  "deleteAddress",
  "deleteNote",
  "deletePhoto",
  "removeFlag",
  "addNote",
  "editNote",
  "addFlag",
  "startPhoto",
  "abandonPhoto",
  "saveFlagType",
  "changeMobile",
  "merge",
  "anonymise",
  "importRows",
];

/** Does this request change something, so that it must carry a one-time key? */
export function needsRequestKey(body: Record<string, unknown>): boolean {
  return (
    KEYED_OPS.includes(body.op as string) && !(body.op === "importRows" && body.dryRun === true)
  );
}

export async function handleCustomers(
  who: Who,
  repo: CustomersServer,
  body: Record<string, unknown>,
): Promise<Outcome> {
  const op = body.op;
  const view = allowed(who, "customers.view");
  const edit = allowed(who, "customers.edit", true);
  try {
    switch (op) {
      case "find": {
        if (!view) return out(403, { error: "forbidden" });
        const p = obj(body.params) ? body.params : {};
        const q = p.query;
        if (q !== undefined && !text(q, 100)) return bad();
        if (p.branchId !== undefined && p.branchId !== null && !isId(p.branchId)) return bad();
        if (p.flagTypeId !== undefined && p.flagTypeId !== null && !isId(p.flagTypeId))
          return bad();
        if (
          p.lastJob !== undefined &&
          !(LAST_JOB_FILTERS as readonly unknown[]).includes(p.lastJob)
        )
          return bad();
        if (p.sort !== undefined && !(SORTS as readonly unknown[]).includes(p.sort)) return bad();
        const limit = typeof p.limit === "number" ? Math.min(Math.max(1, p.limit), 200) : 50;
        const offset = typeof p.offset === "number" ? Math.max(0, Math.floor(p.offset)) : 0;
        const rows = await repo.find({
          query: q as string | undefined,
          branchId: (p.branchId as string | null | undefined) ?? undefined,
          flagTypeId: (p.flagTypeId as string | null | undefined) ?? undefined,
          lastJob: p.lastJob as (typeof LAST_JOB_FILTERS)[number] | undefined,
          sort: p.sort as (typeof SORTS)[number] | undefined,
          limit,
          offset,
        });
        return out(200, { rows });
      }
      case "listExtras": {
        if (!view) return out(403, { error: "forbidden" });
        const ids = body.ids;
        if (!Array.isArray(ids) || ids.length > 200 || !ids.every(isId)) return bad();
        return out(200, { extras: await repo.listExtras(ids) });
      }
      case "byMobile":
        if (!view) return out(403, { error: "forbidden" });
        if (!text(body.mobile, 30)) return bad();
        return out(200, { card: await repo.byMobile(body.mobile) });
      case "get":
        if (!view) return out(403, { error: "forbidden" });
        if (!isId(body.id)) return bad();
        return out(200, { detail: await repo.get(body.id) });
      case "history": {
        if (!view) return out(403, { error: "forbidden" });
        const limit = Number(body.limit);
        if (!isId(body.id) || !Number.isInteger(limit) || limit < 1 || limit > 500) return bad();
        return out(200, { history: await repo.history(body.id, limit) });
      }
      case "create": {
        if (!edit) return out(403, { error: "forbidden" });
        const input = body.input;
        if (!obj(input) || !text(input.mobile, 30) || !text(input.name, 200)) return bad();
        const extra = pick(
          Object.fromEntries(
            Object.entries(input).filter(([k]) => !["mobile", "name", "address"].includes(k)),
          ),
          CUSTOMER_FIELDS,
        );
        if (!extra) return bad();
        const address =
          input.address === undefined || input.address === null
            ? null
            : pick(input.address, ADDRESS_FIELDS);
        if (input.address && !address) return bad();
        const r = await repo.create({
          ...(extra as object),
          mobile: input.mobile,
          name: input.name,
          source: (extra.source as never) ?? "phone",
          address: address as never,
        });
        return out(200, r);
      }
      case "update": {
        if (!edit) return out(403, { error: "forbidden" });
        const patch = pick(body.patch, CUSTOMER_FIELDS);
        if (!isId(body.id) || !patch) return bad();
        await repo.update(body.id, patch as never);
        return out(200, { ok: true });
      }
      case "addAddress": {
        if (!edit) return out(403, { error: "forbidden" });
        const input = pick(body.input, ADDRESS_FIELDS);
        if (!isId(body.customerId) || !input) return bad();
        return out(200, { address: await repo.addAddress(body.customerId, input as never) });
      }
      case "updateAddress": {
        if (!edit) return out(403, { error: "forbidden" });
        const patch = pick(body.patch, ADDRESS_FIELDS);
        if (!isId(body.id) || !patch) return bad();
        await repo.updateAddress(body.id, patch as never);
        return out(200, { ok: true });
      }
      case "deleteAddress":
      case "deleteNote":
      case "deletePhoto":
      case "removeFlag": {
        if (!isId(body.id) || !text(body.reason, 300) || !body.reason.trim()) return bad();
        if (op === "deleteAddress") {
          if (!edit) return out(403, { error: "forbidden" });
          await repo.deleteAddress(body.id, body.reason);
        } else if (op === "deleteNote") await repo.deleteNote(body.id, body.reason);
        else if (op === "deletePhoto") await repo.deletePhoto(body.id, body.reason);
        else {
          if (!allowed(who, "customers.remove_flag")) return out(403, { error: "forbidden" });
          await repo.removeFlag(body.id, body.reason);
        }
        return out(200, { ok: true });
      }
      case "addNote":
        if (!view) return out(403, { error: "forbidden" });
        if (!isId(body.customerId) || !text(body.body, 4000) || !body.body.trim()) return bad();
        return out(200, { note: await repo.addNote(body.customerId, body.body) });
      case "editNote":
        if (!isId(body.id) || !text(body.body, 4000) || !body.body.trim()) return bad();
        await repo.editNote(body.id, body.body);
        return out(200, { ok: true });
      case "addFlag":
        if (!view) return out(403, { error: "forbidden" });
        if (!isId(body.customerId) || !isId(body.flagTypeId)) return bad();
        await repo.addFlag(body.customerId, body.flagTypeId);
        return out(200, { ok: true });
      case "startPhoto": {
        if (!view) return out(403, { error: "forbidden" });
        const f = body.file;
        if (
          !isId(body.customerId) ||
          !obj(f) ||
          !text(f.name, 300) ||
          !text(f.type, 100) ||
          typeof f.size !== "number"
        )
          return bad();
        return out(
          200,
          await repo.startPhoto(body.customerId, { name: f.name, type: f.type, size: f.size }),
        );
      }
      case "abandonPhoto":
        if (!isId(body.id)) return bad();
        await repo.abandonPhoto(body.id);
        return out(200, { ok: true });
      case "photoUrl":
        if (!view) return out(403, { error: "forbidden" });
        if (!isId(body.id)) return bad();
        return out(200, { url: await repo.photoUrl(body.id) });
      case "flagTypes":
        return out(200, { rows: await repo.flagTypes() });
      case "saveFlagType": {
        if (!maySetting(who, "customer_flags", "manage")) return out(403, { error: "forbidden" });
        const input = pick(body.input, FLAG_TYPE_FIELDS);
        if (!input || !text(input.name, 60) || (input.id !== undefined && !isId(input.id)))
          return bad();
        await repo.saveFlagType(input as never);
        return out(200, { ok: true });
      }
      case "branches":
        return out(200, {
          rows: (await repo.branches()).filter(
            (b) => !who.branchIds || who.branchIds.includes(b.id),
          ),
        });
      case "changeMobile":
        if (!allowed(who, "customers.change_mobile")) return out(403, { error: "forbidden" });
        if (!isId(body.id) || !text(body.mobile, 30) || !text(body.reason, 300)) return bad();
        await repo.changeMobile(body.id, body.mobile, body.reason);
        return out(200, { ok: true });
      case "mergePreview":
      case "merge":
        if (!allowed(who, "customers.merge")) return out(403, { error: "forbidden" });
        if (!isId(body.keepId) || !isId(body.mergeId)) return bad();
        if (op === "mergePreview")
          return out(200, { preview: await repo.mergePreview(body.keepId, body.mergeId) });
        if (!text(body.reason, 300)) return bad();
        return out(200, { moved: await repo.merge(body.keepId, body.mergeId, body.reason) });
      case "openWork":
        if (!allowed(who, "customers.anonymise")) return out(403, { error: "forbidden" });
        if (!isId(body.customerId)) return bad();
        return out(200, { open: await repo.openWork(body.customerId) });
      case "anonymise":
        if (!allowed(who, "customers.anonymise")) return out(403, { error: "forbidden" });
        if (!isId(body.id) || !text(body.reason, 300) || !text(body.confirm, 20)) return bad();
        await repo.anonymise(body.id, body.reason, body.confirm);
        // The details are removed. If the waiting list cannot be read now, the screen reads it
        // again; this is not an error (R5).
        return out(200, { waiting: await repo.fileRemovals(body.id).catch(() => null) });
      case "fileRemovals":
      case "retryFileRemovals":
        if (!allowed(who, "customers.anonymise")) return out(403, { error: "forbidden" });
        if (!isId(body.customerId)) return bad();
        return out(200, {
          waiting:
            op === "fileRemovals"
              ? await repo.fileRemovals(body.customerId)
              : await repo.retryFileRemovals(body.customerId),
        });
      case "importRows": {
        if (!allowed(who, "customers.import")) return out(403, { error: "forbidden" });
        const rows = body.rows;
        if (!Array.isArray(rows) || rows.length > MAX_IMPORT_ROWS || !rows.every(obj)) return bad();
        if (typeof body.dryRun !== "boolean") return bad();
        const branchId = body.branchId ?? null;
        if (branchId !== null && !isId(branchId)) return bad();
        return out(200, {
          result: await repo.importRows(rows as unknown as ImportRow[], body.dryRun, branchId),
        });
      }
      default:
        return bad();
    }
  } catch (e) {
    return failure(e);
  }
}
