// Whether the company hides phone numbers on screen: only the answer, apart from mask.ts, because every
// page needs it and only some need the rules of all countries' phone numbers (DL-5751).
import * as React from "react";

const createContext = (React as unknown as Record<string, unknown>)["createContext"] as
  (<T>(value: T) => React.Context<T>) | undefined;

/** Given by PhoneMaskProvider to the client components under it. */
export const PhoneMaskContext =
  typeof createContext === "function" ? createContext<boolean>(false) : null;

let browserMask = false;

/** Browser only: called by PhoneMaskProvider before its children render. */
export function setBrowserPhoneMask(on: boolean): void {
  if (typeof window !== "undefined") browserMask = on;
}

/** Whether the company hides phone numbers on screen right now. */
export function isPhoneMaskOn(): boolean {
  if (typeof window !== "undefined") return browserMask;
  if (!PhoneMaskContext) return false;
  try {
    // eslint-disable-next-line react-hooks/rules-of-hooks
    return React.use(PhoneMaskContext);
  } catch {
    return false;
  }
}
