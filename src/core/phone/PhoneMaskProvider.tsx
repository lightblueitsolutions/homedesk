"use client";

import type { ReactNode } from "react";
import { PhoneMaskContext, setBrowserPhoneMask } from "./mask-state";

/** Tells every screen under it whether the company hides phone numbers (standard 6.1 section 12.6). */
export function PhoneMaskProvider({ masked, children }: { masked: boolean; children: ReactNode }) {
  setBrowserPhoneMask(masked);
  const Ctx = PhoneMaskContext!;
  return <Ctx.Provider value={masked}>{children}</Ctx.Provider>;
}
