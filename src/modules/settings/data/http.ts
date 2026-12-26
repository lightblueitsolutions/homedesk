import { t } from "@/core/i18n";
import { takeKey } from "@/core/idempotency/keyed";
import type { HasId, SettingsRepository, SettingsTable } from "./repository";

const KEYED_OPS = ["reorder", "payment_default_all", "insert", "update"];

/** The browser side of the settings door: every call goes to /api/settings, which acts as the signed-in person. */
export function createHttpSettingsRepository(): SettingsRepository {
  async function call(payload: Record<string, unknown>): Promise<Record<string, unknown>> {
    // A change carries a one-time key, kept until an answer arrives (standard 1.3, DL-2402).
    const one = KEYED_OPS.includes(payload.op as string)
      ? takeKey(`settings:${String(payload.op)}`, payload)
      : null;
    let res: Response;
    try {
      res = await fetch("/api/settings", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(one ? { ...payload, requestKey: one.key } : payload),
      });
    } catch {
      // No answer at all (connection dropped): say so instead of blaming the details (DL-5102).
      throw new Error(t("settings.errors.offline"));
    }
    const data = (await res.json().catch(() => ({}))) as { error?: string; message?: string };
    one?.answered({ status: res.status, error: data.error });
    if (res.ok) return data as Record<string, unknown>;
    if (res.status === 401) {
      window.location.reload();
      throw new Error(t("settings.errors.signedOut"));
    }
    if (data.error === "forbidden") throw new Error(t("settings.errors.notAllowed"));
    if (data.error === "duplicate") throw new Error(t("settings.errors.duplicate"));
    throw new Error(
      data.error === "refused" && data.message ? data.message : t("settings.errors.save"),
    );
  }

  return {
    async list<R extends HasId>(table: SettingsTable, filter?: Record<string, string>) {
      const data = await call({ op: "list", table, filter: filter ?? {} });
      return data.rows as R[];
    },
    async insert<R extends HasId>(table: SettingsTable, row: Record<string, unknown>) {
      return (await call({ op: "insert", table, row })).row as R;
    },
    async update<R extends HasId>(
      table: SettingsTable,
      id: string,
      patch: Record<string, unknown>,
    ) {
      return (await call({ op: "update", table, id, patch })).row as R;
    },
    async reorderStages(workspaceId: string, stageIds: string[]) {
      await call({ op: "reorder", workspaceId, stageIds });
    },
    async setPaymentDefaultAll(isAdvance: boolean) {
      await call({ op: "payment_default_all", isAdvance });
    },
  };
}
