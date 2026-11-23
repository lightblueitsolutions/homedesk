"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { Toggle } from "@/core/ui";
import { t } from "@/core/i18n";

/** My profile: "Light left menu" on or off, for this person on every device (DL-325). */
export function RailToneSwitch({
  initial,
  save,
}: {
  initial: "dark" | "light";
  save: (tone: "dark" | "light") => Promise<boolean>;
}) {
  const router = useRouter();
  const [light, setLight] = useState(initial === "light");
  const [busy, setBusy] = useState(false);
  const [failed, setFailed] = useState(false);
  const change = async (on: boolean) => {
    setBusy(true);
    setFailed(false);
    setLight(on);
    const ok = await save(on ? "light" : "dark").catch(() => false);
    setBusy(false);
    if (!ok) {
      setLight(!on);
      setFailed(true);
      return;
    }
    router.refresh();
  };
  return (
    <div className="app-stack">
      <Toggle
        checked={light}
        disabled={busy}
        onChange={(on) => void change(on)}
        label={t("shell.railTone.label")}
        hint={t("shell.railTone.hint")}
      />
      {failed ? (
        <p role="alert" className="app-rail-tone-error">
          {t("shell.railTone.failed")}
        </p>
      ) : null}
    </div>
  );
}
