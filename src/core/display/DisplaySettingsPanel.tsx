"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { keyed, type WithKey } from "@/core/idempotency/keyed";
import type { CompanyDisplayInput } from "./actions";
import "@/modules/access/ui/admin/admin.css";

/**
 * Company screen display (Owner only): the switches that change how every screen of the company
 * looks, such as the date beside the clock (standard 9.4). Each switch saves at once.
 */
export function DisplaySettingsPanel({
  initial,
  save,
}: {
  initial: CompanyDisplayInput;
  save: WithKey<(input: CompanyDisplayInput) => Promise<boolean>>;
}) {
  const router = useRouter();
  const [value, setValue] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);

  const change = async (next: CompanyDisplayInput) => {
    const before = value;
    setBusy(true);
    setFailed(false);
    setValue(next);
    const ok = await keyed(save, "DisplaySettingsPanel.save")(next).catch(() => false);
    setBusy(false);
    if (!ok) {
      setValue(before);
      setFailed(true);
      return;
    }
    // The top bar redraws with the new setting; typed input elsewhere on the page is kept.
    router.refresh();
  };

  return (
    <section className="adm-panel" aria-labelledby="display-settings-title">
      <h2 className="adm-panel__title" id="display-settings-title">
        {t("shell.display.title")}
      </h2>
      <p className="adm-muted">{t("shell.display.hint")}</p>
      <Toggle
        label={t("shell.display.clockDate")}
        hint={t("shell.display.clockDateHint")}
        checked={value.clockShowDate}
        disabled={busy}
        onChange={(on) => void change({ ...value, clockShowDate: on })}
      />
      <Toggle
        label={t("shell.display.maskPhones")}
        hint={t("shell.display.maskPhonesHint")}
        checked={value.maskPhones}
        disabled={busy}
        onChange={(on) => void change({ ...value, maskPhones: on })}
      />
      {failed ? (
        <p role="alert" className="adm-errors">
          {t("shell.display.failed")}
        </p>
      ) : null}
    </section>
  );
}
