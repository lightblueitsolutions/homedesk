"use client";

import { createContext, useContext, useMemo, type ReactNode } from "react";
import { createHttpSettingsRepository } from "../data/http";
import type { SettingsRepository } from "../data/repository";

const Ctx = createContext<SettingsRepository | null>(null);

/**
 * Gives the screens their data door: the signed-in person's own session, through /api/settings,
 * so the database rules decide what is read and changed. Tests pass a stand-in as `repository`.
 */
export function SettingsProvider({
  repository,
  children,
}: {
  repository?: SettingsRepository;
  children: ReactNode;
}) {
  const repo = useMemo(() => repository ?? createHttpSettingsRepository(), [repository]);
  return <Ctx.Provider value={repo}>{children}</Ctx.Provider>;
}

export function useSettingsRepository(): SettingsRepository {
  const repo = useContext(Ctx);
  if (!repo) throw new Error("SettingsProvider is missing.");
  return repo;
}
