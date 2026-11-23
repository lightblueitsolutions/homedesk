import { t } from "@/core/i18n";
import type { HasId, SettingsRepository, SettingsTable } from "./repository";

/** The browser side of the settings door: every call goes to /api/settings, which acts as the signed-in person. */
export function createHttpSettingsRepository(): SettingsRepository {
  async function call(payload: Record<string, unknown>): Promise<Record<string, unknown>> {
    let res: Response;
    try {
      res = await fetch("/api/settings", {
        method: "POST",
        headers: { "content-type": "application/json" },
        body: JSON.stringify(payload),
      });
    } catch {
      throw new Error(t("settings.errors.save"));
    }
    const data = (await res.json().catch(() => ({}))) as { error?: string; message?: string };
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
