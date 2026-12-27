"use client";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { ActionButton, Field, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { isValidPhone } from "@/core/phone";
import { keyed } from "@/core/idempotency/keyed";
import type { AdminResult } from "../admin-model";

export interface MyDetails {
  fullName: string;
  mobile: string;
}

/** My profile: my own name and mobile number, corrected without asking anyone (DL-5933). */
export function MyDetailsForm({
  initial,
  countryCode,
  save,
}: {
  initial: MyDetails;
  countryCode: string;
  save: (
    input: MyDetails,
    requestKey: string,
  ) => Promise<AdminResult<{ full_name: string; mobile: string }>>;
}) {
  const router = useRouter();
  const [fullName, setFullName] = useState(initial.fullName);
  const [mobile, setMobile] = useState(initial.mobile);
  const [saved, setSaved] = useState(initial);
  const [done, setDone] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const name = fullName.trim();
  const changed = name !== saved.fullName || mobile !== saved.mobile;

  async function submit() {
    setError(null);
    setDone(false);
    const res = await keyed(
      save,
      "MyDetailsForm.save",
    )({ fullName: name, mobile }).catch(() => null);
    if (!res?.ok) {
      setError(t(`access.admin.errors.${res?.errors[0] ?? "failed"}`));
      return;
    }
    // The database tidies spaces and the number; the boxes show what was saved.
    setFullName(res.data.full_name);
    setMobile(res.data.mobile);
    setSaved({ fullName: res.data.full_name, mobile: res.data.mobile });
    setDone(true);
    router.refresh();
  }

  return (
    <div className="app-stack">
      <Field label={t("access.profile.name")} id="my-name">
        <Input
          id="my-name"
          value={fullName}
          autoComplete="name"
          maxLength={120}
          onChange={(e) => {
            setFullName(e.target.value);
            setDone(false);
          }}
        />
      </Field>
      <Field
        label={t("access.profile.mobile")}
        hint={t("access.profile.mobileHint")}
        id="my-mobile"
      >
        <PhoneInput
          id="my-mobile"
          value={mobile}
          defaultCode={countryCode}
          onChange={(v) => {
            setMobile(v);
            setDone(false);
          }}
        />
      </Field>
      {error ? (
        <p className="auth-error" role="alert">
          {error}
        </p>
      ) : null}
      <div>
        <ActionButton
          variant="secondary"
          onAction={submit}
          done={done}
          disabled={!changed || name.length < 2 || !isValidPhone(mobile)}
        >
          {t("access.profile.detailsSave")}
        </ActionButton>
      </div>
    </div>
  );
}
