"use client";

import Link from "next/link";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyedAnswer, type WithKey } from "@/core/idempotency/keyed";
import type { Mark } from "../model";
import "@/modules/access/ui/admin/admin.css";

/**
 * The switch for the set-up steps on the company profile (standard 2.5, DL-5867). It is on while the
 * company is being set up, and the database keeps it on until the needed steps are done.
 */
export function SetupSwitch({ shown, mark }: { shown: boolean; mark: WithKey<Mark> }) {
  const router = useRouter();
  const [on, setOn] = useState(shown);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const change = async (next: boolean) => {
    setBusy(true);
    setError(null);
    setOn(next);
    const r = await keyedAnswer(mark, "SetupSwitch.mark")(null, next ? "show" : "finish");
    setBusy(false);
    if (!r.ok) {
      setOn(!next);
      setError(t(`setup.errors.${r.error ?? "unavailable"}`));
      return;
    }
    router.refresh();
  };

  return (
    <section className="adm-panel" aria-labelledby="setup-switch-title">
      <h2 className="adm-panel__title" id="setup-switch-title">
        {t("setup.switch.title")}
      </h2>
      <Toggle
        label={t("setup.switch.label")}
        hint={t("setup.switch.hint")}
        checked={on}
        disabled={busy}
        onChange={(v) => void change(v)}
      />
      {on ? (
        <div className="adm-buttons">
          <Link className="adm-link-button adm-link-button--secondary" href="/setup">
            {t("setup.switch.open")}
          </Link>
        </div>
      ) : null}
      {error ? (
        <p role="alert" className="adm-errors">
          {error}
        </p>
      ) : null}
    </section>
  );
}
