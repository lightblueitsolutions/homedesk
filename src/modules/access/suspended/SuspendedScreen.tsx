"use client";

import { useState } from "react";
import { LogOut } from "lucide-react";
import { Button } from "@/core/ui";
import { t } from "@/core/i18n";
import { postJson } from "@/modules/access/ui/post";
import type { SuspendedPage } from "./model";
import "./suspended.css";

/** The body of the "Subscription suspended" page: what happened, what to do, and Sign out. */
export function SuspendedScreen({ page }: { page: SuspendedPage }) {
  const [stays, setStays] = useState(false);
  async function signOut() {
    setStays(false);
    const r = await postJson("/api/auth/sign-out", { reason: "signed_out" });
    // Not through (no connection): still signed in, and the page says so (DL-6237).
    if (r.status === 0 || r.status >= 500) return setStays(true);
    window.location.replace("/sign-in?reason=signed_out");
  }
  return (
    <div className="auth-form">
      <p className="auth-note" role="status">
        {t("access.suspended.intro", { company: page.company })}
      </p>
      {page.suspendedOn ? (
        <p className="auth-help">{t("access.suspended.since", { date: page.suspendedOn })}</p>
      ) : null}
      <p className="auth-help">
        {page.keptUntil
          ? t("access.suspended.keptUntil", { date: page.keptUntil })
          : t("access.suspended.keptPlain")}
      </p>
      {page.isSuperAdmin ? (
        <section className="suspended-sub" aria-labelledby="suspended-sub-title">
          <h2 id="suspended-sub-title">{t("access.suspended.subscriptionTitle")}</h2>
          <dl>
            <div>
              <dt>{t("access.suspended.plan")}</dt>
              <dd>{page.planName ?? t("access.suspended.notSet")}</dd>
            </div>
            <div>
              <dt>{t("access.suspended.cycle")}</dt>
              <dd>
                {page.billingCycle
                  ? t(`access.suspended.${page.billingCycle}`)
                  : t("access.suspended.notSet")}
              </dd>
            </div>
            <div>
              <dt>{t("access.suspended.paidUntil")}</dt>
              <dd>{page.paidUntil ?? t("access.suspended.notSet")}</dd>
            </div>
          </dl>
          <p className="auth-help">{t("access.suspended.adminHelp")}</p>
        </section>
      ) : (
        <p className="auth-help">{t("access.suspended.staffHelp")}</p>
      )}
      {stays ? (
        <p className="auth-note" role="alert">
          {t("access.session.stillSignedIn")}
        </p>
      ) : null}
      <Button variant="ghost" icon={<LogOut size={18} />} onClick={signOut}>
        {t("access.suspended.signOut")}
      </Button>
    </div>
  );
}
