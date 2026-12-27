"use client";
import { keyed } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import { ActionButton } from "@/core/ui";
import { readOrSay } from "@/core/ui/no-connection";
import { t } from "@/core/i18n";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { Field } from "@/modules/customers/components/Field";
import { cleanMobile, type ReferrerMatch } from "../model";
import "./referrals.css";

/**
 * "Referred by" (Phase 3 section 7): type the referrer's mobile, find the customer or promoter with
 * that exact number, and tap one. Only the name comes back; there is no browsing (DL-1409).
 */
export function ReferredByPicker({
  value,
  onChange,
  find,
  disabled,
  countryCode,
}: {
  /** The company's phone country code for the number box (standard 12.4). */
  countryCode: string;
  value: ReferrerMatch | null;
  onChange: (m: ReferrerMatch | null) => void;
  find: WithKey<(mobile: string) => Promise<ReferrerMatch[]>>;
  disabled?: boolean;
}) {
  const [mobile, setMobile] = useState("");
  const [matches, setMatches] = useState<ReferrerMatch[] | null>(null);
  const [busy, setBusy] = useState(false);
  const valid = cleanMobile(mobile) !== null;

  const search = async () => {
    if (!valid) return;
    setBusy(true);
    const found = await readOrSay(keyed(find, "ReferredByPicker.find")(mobile));
    setBusy(false);
    setMatches(found);
    onChange(found?.length === 1 ? (found[0] ?? null) : null);
  };

  return (
    <div className="ref-stack">
      <div className="ref-pick">
        <Field label={t("referrals.picker.mobile")} hint={t("referrals.picker.hint")}>
          <PhoneInput
            value={mobile}
            defaultCode={countryCode}
            disabled={disabled}
            onChange={(v) => {
              setMobile(v);
              setMatches(null);
              onChange(null);
            }}
            onKeyDown={(e) => {
              if (e.key === "Enter") {
                e.preventDefault();
                void search();
              }
            }}
          />
        </Field>
        <ActionButton
          busyLabel={t("core.feel.working")}
          variant="secondary"
          disabled={disabled || busy || !valid}
          onAction={() => search()}
          doneLabel={false}
        >
          {t("referrals.picker.find")}
        </ActionButton>
      </div>
      {matches && !matches.length ? (
        <p className="ref-muted ref-small" role="status">
          {t("referrals.picker.noMatch")}
        </p>
      ) : null}
      {matches && matches.length ? (
        <div className="ref-stack" role="group" aria-label={t("referrals.picker.choose")}>
          {matches.map((m) => (
            <button
              key={`${m.kind}-${m.id}`}
              type="button"
              className="ref-match hd-focusable"
              aria-pressed={value?.id === m.id && value.kind === m.kind}
              disabled={disabled}
              onClick={() => onChange(m)}
            >
              <span>{m.name || t("referrals.picker.noName")}</span>
              <span className="ref-muted ref-small">{t(`referrals.picker.kind.${m.kind}`)}</span>
            </button>
          ))}
        </div>
      ) : null}
    </div>
  );
}
