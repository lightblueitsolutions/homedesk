"use client";

import { createContext, useContext, useMemo, type ReactNode } from "react";
import { bindFormats, FALLBACK_REGIONAL, type Formats } from "./bound";
import type { RegionalSettings } from "./formats";

const RegionalContext = createContext<Formats>(bindFormats(FALLBACK_REGIONAL));

/**
 * Gives every client screen under it the company's formats. The staff and field frames set the
 * company's; a page about one branch's record wraps its content again with that branch's settings
 * (getRegionalSettings(tenantId, branchId)), so the branch's own format wins there.
 */
export function RegionalProvider({
  settings,
  children,
}: {
  settings: RegionalSettings | null;
  children: ReactNode;
}) {
  const formats = useMemo(() => bindFormats(settings ?? FALLBACK_REGIONAL), [settings]);
  return <RegionalContext.Provider value={formats}>{children}</RegionalContext.Provider>;
}

/** Dates, times, numbers and amounts in the company's own style. */
export const useFormats = (): Formats => useContext(RegionalContext);
