import { fitPhoto } from "@/core/files/fit-photo";
import { t } from "@/core/i18n";
import type { CustomersRepository } from "./repository";
import { CustomersError, NOT_FOUND } from "../types";
import { omit } from "../lib/omit";
import { takeKey } from "@/core/idempotency/keyed";
import { needsRequestKey } from "../server/handler";

/**
 * The browser side of the customers door: every call goes to /api/customers, which acts as the
 * signed-in person, so the database rules decide what is read and changed. Files go straight to
 * storage through a one-time upload link the server makes after adding the file record.
 */
export function createHttpCustomersRepository(): CustomersRepository {
  async function call<T = Record<string, unknown>>(payload: Record<string, unknown>): Promise<T> {
    // A change carries a one-time key, kept until an answer arrives (standard 1.3, DL-2402).
    const one = needsRequestKey(payload)
      ? takeKey(`customers:${String(payload.op)}`, payload)
      : null;
    let res: Response;
    try {
      res = await fetch("/api/customers", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(one ? { ...payload, requestKey: one.key } : payload),
      });
    } catch {
      throw new CustomersError(t("customers.errors.network"), null);
    }
    const data = (await res.json().catch(() => ({}))) as {
      error?: string;
      message?: string;
      existingId?: string | null;
    };
    one?.answered({ status: res.status, error: data.error });
    if (res.ok) return data as T;
    if (res.status === 401) {
      window.location.reload();
      throw new CustomersError(t("customers.errors.signedOut"), "401");
    }
    if (data.error === NOT_FOUND) throw new CustomersError(t("customers.errors.gone"), NOT_FOUND);
    if (data.error === "forbidden")
      throw new CustomersError(data.message ?? t("customers.errors.notAllowed"), "42501");
    if (data.error === "duplicate")
      throw new CustomersError(
        data.message ?? t("customers.errors.duplicate"),
        "23505",
        data.existingId ?? null,
      );
    if (data.error === "refused" && data.message) throw new CustomersError(data.message, "22023");
    throw new CustomersError(t("customers.errors.save"), null);
  }

  return {
    async find(params) {
      return (await call<{ rows: never }>({ op: "find", params })).rows;
    },
    async listExtras(ids) {
      return (await call<{ extras: never }>({ op: "listExtras", ids })).extras;
    },
    async byMobile(mobile) {
      return (await call<{ card: never }>({ op: "byMobile", mobile })).card;
    },
    async history(id, limit) {
      return (await call<{ history: never }>({ op: "history", id, limit })).history;
    },
    async get(id) {
      return (await call<{ detail: never }>({ op: "get", id })).detail;
    },
    async create(input) {
      return call({ op: "create", input });
    },
    async update(id, patch) {
      await call({ op: "update", id, patch });
    },
    async addAddress(customerId, input) {
      const rest = omit(input, "latitude", "longitude");
      return (await call<{ address: never }>({ op: "addAddress", customerId, input: rest }))
        .address;
    },
    async updateAddress(id, patch) {
      const rest = omit(patch, "latitude", "longitude");
      await call({ op: "updateAddress", id, patch: rest });
    },
    async deleteAddress(id, reason) {
      await call({ op: "deleteAddress", id, reason });
    },
    async addNote(customerId, body) {
      return (await call<{ note: never }>({ op: "addNote", customerId, body })).note;
    },
    async editNote(id, body) {
      await call({ op: "editNote", id, body });
    },
    async deleteNote(id, reason) {
      await call({ op: "deleteNote", id, reason });
    },
    async addFlag(customerId, flagTypeId) {
      await call({ op: "addFlag", customerId, flagTypeId });
    },
    async removeFlag(id, reason) {
      await call({ op: "removeFlag", id, reason });
    },
    async addPhoto(customerId, picked) {
      const file = await fitPhoto(picked);
      const { attachment, uploadUrl } = await call<{
        attachment: never;
        uploadUrl: string;
      }>({
        op: "startPhoto",
        customerId,
        file: { name: file.name, type: file.type, size: file.size },
      });
      let uploaded = false;
      try {
        const res = await fetch(uploadUrl, {
          method: "PUT",
          headers: { "content-type": file.type, "x-upsert": "false" },
          body: file,
        });
        uploaded = res.ok;
      } catch {
        uploaded = false;
      }
      if (!uploaded) {
        await call({ op: "abandonPhoto", id: (attachment as { id: string }).id }).catch(() => {});
        throw new CustomersError(t("customers.errors.upload"), null);
      }
      return attachment;
    },
    async deletePhoto(id, reason) {
      await call({ op: "deletePhoto", id, reason });
    },
    async photoUrl(attachment) {
      if (attachment.erased_at) return null;
      return (await call<{ url: string | null }>({ op: "photoUrl", id: attachment.id })).url;
    },
    async flagTypes() {
      return (await call<{ rows: never }>({ op: "flagTypes" })).rows;
    },
    async saveFlagType(input) {
      await call({ op: "saveFlagType", input });
    },
    async branches() {
      return (await call<{ rows: never }>({ op: "branches" })).rows;
    },
    async changeMobile(id, mobile, reason) {
      await call({ op: "changeMobile", id, mobile, reason });
    },
    async mergePreview(keepId, mergeId) {
      return (await call<{ preview: never }>({ op: "mergePreview", keepId, mergeId })).preview;
    },
    async merge(keepId, mergeId, reason) {
      return (await call<{ moved: never }>({ op: "merge", keepId, mergeId, reason })).moved;
    },
    async openWork(customerId) {
      return (await call<{ open: never }>({ op: "openWork", customerId })).open;
    },
    async anonymise(id, reason, confirm) {
      await call({ op: "anonymise", id, reason, confirm });
    },
    async fileRemovals(customerId) {
      return (await call<{ waiting: never }>({ op: "fileRemovals", customerId })).waiting;
    },
    async retryFileRemovals(customerId) {
      return (await call<{ waiting: never }>({ op: "retryFileRemovals", customerId })).waiting;
    },
    async importRows(rows, dryRun, branchId) {
      return (await call<{ result: never }>({ op: "importRows", rows, dryRun, branchId })).result;
    },
  };
}
