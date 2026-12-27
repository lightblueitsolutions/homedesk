"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { Field, SavedSignal, Select } from "@/core/ui";
import { t } from "@/core/i18n";

/** My profile: the screen the logo and sign-in open, for this person on every device. */
export function LandingPagePicker({
  initial,
  options,
  save,
}: {
  initial: string;
  options: { value: string; label: string }[];
  save: WithKey<(key: string) => Promise<boolean>>;
}) {
  const router = useRouter();
  const [value, setValue] = useState(initial);
  const [state, setState] = useState<"idle" | "busy" | "saved" | "failed">("idle");
  const change = async (next: string) => {
    const before = value;
    setValue(next);
    setState("busy");
    const ok = await keyed(save, "LandingPagePicker.save")(next).catch(() => false);
    if (!ok) {
      setValue(before);
      setState("failed");
      return;
    }
    setState("saved");
    router.refresh();
  };
  return (
    <div className="app-stack">
      <Field label={t("shell.landing.label")} hint={t("shell.landing.hint")}>
        <Select
          value={value}
          aria-label={t("shell.landing.label")}
          disabled={state === "busy"}
          options={[{ value: "", label: t("shell.landing.usual") }, ...options]}
          onChange={(e) => void change(e.target.value)}
        />
      </Field>
      {state === "failed" ? (
        <p role="alert" className="app-rail-tone-error">
          {t("shell.landing.failed")}
        </p>
      ) : null}
      <SavedSignal show={state === "saved"} message={t("shell.landing.saved")} />
    </div>
  );
}
