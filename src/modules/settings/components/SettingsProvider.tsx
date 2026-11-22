"use client";

import { createContext, useContext, useMemo, type ReactNode } from "react";
import { t } from "@/core/i18n";
import { createMemorySettingsRepository, sampleSettingsStore } from "../data/memory";
import type { SettingsRepository } from "../data/repository";

const Ctx = createContext<SettingsRepository | null>(null);

/**
 * Gives the screens their data door. Until the sign-in module supplies a real database client,
 * development and preview builds use a neutral in-browser sample; the live site shows a notice.
 * To connect: pass `createSupabaseSettingsRepository(client)` as `repository`.
 */
export function SettingsProvider({
  devData,
  repository,
  children,
}: {
  devData: boolean;
  repository?: SettingsRepository;
  children: ReactNode;
}) {
  const repo = useMemo(
    () => repository ?? (devData ? createMemorySettingsRepository(sampleSettingsStore()) : null),
    [repository, devData],
  );
  if (!repo) return <p className="app-empty">{t("settings.unavailable")}</p>;
  return <Ctx.Provider value={repo}>{children}</Ctx.Provider>;
}

export function useSettingsRepository(): SettingsRepository {
  const repo = useContext(Ctx);
  if (!repo) throw new Error("SettingsProvider is missing.");
  return repo;
}
