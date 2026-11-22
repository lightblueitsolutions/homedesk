"use client";

import { useCallback, useEffect, useState } from "react";
import { t } from "@/core/i18n";
import type { HasId, SettingsTable } from "../data/repository";
import { useSettingsRepository } from "./SettingsProvider";

/** Loads the rows of a table (optionally filtered) and reloads on demand. */
export function useRows<R extends HasId>(table: SettingsTable, filter?: Record<string, string>) {
  const repo = useSettingsRepository();
  const [rows, setRows] = useState<R[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const key = JSON.stringify(filter ?? {});

  const [tick, setTick] = useState(0);
  const reload = useCallback(async () => setTick((n) => n + 1), []);

  useEffect(() => {
    let current = true;
    repo
      .list<R>(table, JSON.parse(key) as Record<string, string>)
      .then((list) => {
        if (!current) return;
        setRows(list);
        setError(null);
      })
      .catch(() => current && setError(t("settings.errors.load")))
      .finally(() => current && setLoading(false));
    return () => {
      current = false;
    };
  }, [repo, table, key, tick]);

  return { rows, loading, error, reload };
}

/** The message to show for a failed save: the database's plain-English reason when it gave one. */
export function saveError(e: unknown): string {
  return e instanceof Error && e.message ? e.message : t("settings.errors.save");
}
