"use client";
import { answered } from "@/core/idempotency/keyed";

import { useState } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import { ActionButton, Field, Input, Toggle } from "@/core/ui";
import { t } from "@/core/i18n";
import { displayPhone } from "@/core/phone";
import type { AdminResult, MobileSignInAnswer, MobileSignInClash } from "../admin-model";

/** My profile: change my own username (standard 6.1 §5.1). */
export function MyUsernameForm({
  initial,
  save,
}: {
  initial: string;
  save: (username: string) => Promise<AdminResult<{ username: string }>>;
}) {
  const router = useRouter();
  const [value, setValue] = useState(initial);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ ok: boolean; text: string } | null>(null);

  async function submit() {
    setBusy(true);
    setMessage(null);
    const res = await answered(() => save(value));
    setBusy(false);
    setMessage(
      res.ok
        ? { ok: true, text: t("access.profile.usernameSaved") }
        : { ok: false, text: t(`access.admin.errors.${res.errors[0] ?? "failed"}`) },
    );
    if (res.ok) {
      setValue(res.data.username);
      router.refresh();
    }
  }

  return (
    <div className="app-stack">
      <Field
        label={t("access.profile.username")}
        hint={t("access.profile.usernameHint")}
        id="my-username"
      >
        <Input
          id="my-username"
          value={value}
          autoComplete="username"
          maxLength={30}
          onChange={(e) => setValue(e.target.value.toLowerCase())}
        />
      </Field>
      {message ? (
        <p className={message.ok ? "adm-note" : "auth-error"} role="status">
          {message.text}
        </p>
      ) : null}
      <div>
        <ActionButton
          doneLabel={false}
          variant="secondary"
          onAction={submit}
          disabled={busy || value.trim() === initial || value.trim().length < 3}
        >
          {t("access.profile.usernameChange")}
        </ActionButton>
      </div>
    </div>
  );
}

/**
 * The Super Admin's switch for sign-in with a mobile number (standard 6.1 §5.3). It stays off while a
 * number cannot be a sign-in name, and lists this company's people who need another one (DL-5256).
 */
export function MobileSignInToggle({
  initial,
  save,
}: {
  initial: boolean;
  save: (on: boolean) => Promise<AdminResult<MobileSignInAnswer>>;
}) {
  const [on, setOn] = useState(initial);
  const [error, setError] = useState<string | null>(null);
  const [people, setPeople] = useState<MobileSignInClash[]>([]);
  async function change(next: boolean) {
    setError(null);
    setPeople([]);
    const res = await answered(() => save(next));
    if (!res.ok) {
      setError(t(`access.admin.errors.${res.errors[0] ?? "failed"}`));
      return;
    }
    setOn(res.data.is_mobile_sign_in_on);
    const clashes = res.data.must_change ?? [];
    setPeople(clashes);
    if (clashes.length > 0) setError(t("access.signInRules.mobileStillOff"));
  }
  return (
    <>
      <Toggle
        actsAtOnce
        checked={on}
        onChange={change}
        label={t("access.signInRules.mobileToggle")}
        hint={t("access.signInRules.mobileHint")}
      />
      {error ? (
        <div className="adm-errors" role="alert">
          <p>{error}</p>
        </div>
      ) : null}
      {people.length > 0 ? (
        <ul className="adm-list" aria-label={t("access.signInRules.mobileMustChange")}>
          {people.map((p) => (
            <li key={p.id} className="adm-row">
              <Link className="adm-row__title" href={`/staff/${p.id}`}>
                {p.name}
              </Link>
              <span className="adm-row__sub">
                {displayPhone(p.mobile)} · {t(`access.signInRules.mobileWhy.${p.why}`)}
              </span>
            </li>
          ))}
        </ul>
      ) : null}
    </>
  );
}
