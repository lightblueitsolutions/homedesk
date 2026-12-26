"use client";

import { createContext, useContext, type ReactNode } from "react";
import { t } from "@/core/i18n";
import "./may-change.css";

const Ctx = createContext(true);

/**
 * A settings screen for somebody who may look at it and not change it (DL-6226): one line says so, and
 * no button offers what the database would refuse. Screens that leave their buttons out ask
 * `useMayChange()`; `still` switches off everything inside a screen that is only one form.
 */
export function MayChange({
  ok,
  still = false,
  children,
}: {
  ok: boolean;
  still?: boolean;
  children: ReactNode;
}) {
  const outside = useContext(Ctx);
  // A part with a right of its own inside such a screen, for example the stages of a workspace.
  if (ok) return <Ctx.Provider value>{children}</Ctx.Provider>;
  return (
    <Ctx.Provider value={false}>
      {outside ? (
        <p className="look-only__note" role="note">
          {t("core.lookOnly")}
        </p>
      ) : null}
      {still ? <Still>{children}</Still> : children}
    </Ctx.Provider>
  );
}

/** Everything inside is switched off for who may only look, for example below a choice of workspace. */
export function Still({ children }: { children: ReactNode }) {
  if (useContext(Ctx)) return children;
  return (
    <fieldset className="look-only" disabled>
      {children}
    </fieldset>
  );
}

/** May the person at the screen change what it shows? Yes, unless the page says otherwise. */
export const useMayChange = () => useContext(Ctx);
