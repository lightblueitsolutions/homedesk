"use client";

import { useRouter } from "next/navigation";
import { useState, type FormEvent } from "react";
import { ActionButton, Button, Field, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { formatClockTime, formatShortDate } from "@/core/dates";
import { errorKey, postJson } from "@/modules/access/ui/post";
import {
  PLATFORM_ROLES,
  newUserProblems,
  type NewPlatformUser,
  type PlatformRoleKey,
  type PlatformUserRow,
} from "../model";
import "./platform-console.css";

const when = (iso: string | null) =>
  iso ? `${formatShortDate(new Date(iso))}, ${formatClockTime(new Date(iso))}` : "-";

/** The set-up link, shown once, with a copy button and an email button. */
function LinkBox({ link, email, name }: { link: string; email: string; name: string }) {
  const [copied, setCopied] = useState(false);
  const mail = `mailto:${encodeURIComponent(email)}?subject=${encodeURIComponent(
    t("platform.users.mailSubject"),
  )}&body=${encodeURIComponent(t("platform.users.mailBody", { name, link }))}`;
  return (
    <div className="pc-link-box" role="status">
      <span>{t("platform.users.linkReady")}</span>
      <span>{link}</span>
      <div className="pc-actions">
        <Button
          type="button"
          variant="secondary"
          size="sm"
          onClick={() => {
            void navigator.clipboard?.writeText(link).then(() => setCopied(true));
          }}
        >
          {copied ? t("platform.users.copied") : t("platform.users.copy")}
        </Button>
        <a className="platform-back" href={mail}>
          {t("platform.users.sendEmail")}
        </a>
      </div>
    </div>
  );
}

function AddForm({
  onLink,
}: {
  onLink: (l: { link: string; email: string; name: string }) => void;
}) {
  const router = useRouter();
  const [v, setV] = useState<NewPlatformUser>({
    fullName: "",
    username: "",
    email: "",
    role: "support",
  });
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    const problems = newUserProblems(v);
    if (problems.length) return setError(t(`platform.users.errors.${problems[0]}`));
    setBusy(true);
    setError(null);
    const res = await postJson("/api/platform/users/add", {
      full_name: v.fullName,
      username: v.username.trim().toLowerCase(),
      email: v.email,
      role: v.role,
    });
    setBusy(false);
    if (!res.ok) return setError(t(`platform.users.errors.${errorKey(res.data)}`));
    onLink({ link: String(res.data.link ?? ""), email: v.email.trim(), name: v.fullName.trim() });
    setV({ fullName: "", username: "", email: "", role: "support" });
    router.refresh();
  }

  return (
    <form className="platform-form pc-card" onSubmit={submit} noValidate aria-labelledby="add-h">
      <h2 id="add-h" className="platform-h2 platform-form__wide">
        {t("platform.users.addTitle")}
      </h2>
      <Field label={t("platform.users.fullName")} id="pu-name">
        <Input
          id="pu-name"
          value={v.fullName}
          maxLength={120}
          onChange={(e) => setV({ ...v, fullName: e.target.value })}
        />
      </Field>
      <Field
        label={t("platform.users.username")}
        hint={t("platform.users.usernameHint")}
        id="pu-user"
      >
        <Input
          id="pu-user"
          value={v.username}
          maxLength={30}
          autoCapitalize="none"
          spellCheck={false}
          onChange={(e) => setV({ ...v, username: e.target.value.toLowerCase() })}
        />
      </Field>
      <Field label={t("platform.users.email")} hint={t("platform.users.emailHint")} id="pu-email">
        <Input
          id="pu-email"
          type="email"
          value={v.email}
          maxLength={254}
          onChange={(e) => setV({ ...v, email: e.target.value })}
        />
      </Field>
      <Field label={t("platform.users.role")} hint={t("platform.users.roleHint")} id="pu-role">
        <Select
          id="pu-role"
          value={v.role}
          onChange={(e) => setV({ ...v, role: e.target.value as PlatformRoleKey })}
          options={PLATFORM_ROLES.map((r) => ({ value: r, label: t(`platform.roles.${r}`) }))}
        />
      </Field>
      {error ? (
        <p className="pc-error platform-form__wide" role="alert">
          {error}
        </p>
      ) : null}
      <div className="platform-form__actions platform-form__wide">
        <ActionButton busy={busy} doneLabel={false} type="submit" variant="primary">
          {t("platform.users.addSubmit")}
        </ActionButton>
      </div>
    </form>
  );
}

function UserRow({
  u,
  isMe,
  onLink,
}: {
  u: PlatformUserRow;
  isMe: boolean;
  onLink: (l: { link: string; email: string; name: string }) => void;
}) {
  const router = useRouter();
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function act(action: string, extra: Record<string, unknown> = {}) {
    setBusy(true);
    setError(null);
    const res = await postJson(`/api/platform/users/${action}`, { user_id: u.userId, ...extra });
    setBusy(false);
    if (!res.ok) return setError(t(`platform.users.errors.${errorKey(res.data)}`));
    if (res.data.link) onLink({ link: String(res.data.link), email: u.email, name: u.fullName });
    router.refresh();
  }

  const state = !u.isActive
    ? t("platform.users.state.off")
    : u.isLocked
      ? t("platform.users.state.locked")
      : !u.hasPassword
        ? t("platform.users.state.noPassword")
        : t("platform.users.state.on");
  const otherRole: PlatformRoleKey = u.role === "super_admin" ? "support" : "super_admin";

  return (
    <li className="pc-user-row">
      <div>
        <div className="platform-row__title">
          {u.fullName}
          {isMe ? <span className="pc-muted"> · {t("platform.users.you")}</span> : null}
        </div>
        <div className="platform-row__muted">
          {u.username} · {u.email}
        </div>
      </div>
      <div>
        <span className="platform-label">{t("platform.users.role")}</span>
        {t(`platform.roles.${u.role}`)}
      </div>
      <div className="platform-row__muted">
        <span className="platform-label">{t("platform.users.status")}</span>
        {state}
        <div>{t("platform.users.lastSignIn", { time: when(u.lastSignedInAt) })}</div>
        {u.linkExpiresAt ? (
          <div>{t("platform.users.linkOpen", { time: when(u.linkExpiresAt) })}</div>
        ) : null}
      </div>
      <div className="pc-actions">
        {isMe ? null : u.isActive ? (
          <>
            <ActionButton
              actsAtOnce
              busyLabel={t("core.feel.working")}
              doneLabel={false}
              type="button"
              variant="secondary"
              size="sm"
              disabled={busy}
              onAction={() => act("set_role", { role: otherRole })}
            >
              {t(`platform.users.makeRole.${otherRole}`)}
            </ActionButton>
            <ActionButton
              actsAtOnce
              busyLabel={t("core.feel.working")}
              doneLabel={false}
              type="button"
              variant="secondary"
              size="sm"
              disabled={busy}
              onAction={() => act("new_link")}
            >
              {t("platform.users.newLink")}
            </ActionButton>
            <ActionButton
              actsAtOnce
              busyLabel={t("core.feel.working")}
              doneLabel={false}
              type="button"
              variant="danger"
              size="sm"
              disabled={busy}
              onAction={() => act("deactivate")}
            >
              {t("platform.users.switchOff")}
            </ActionButton>
          </>
        ) : (
          <ActionButton
            actsAtOnce
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            type="button"
            variant="secondary"
            size="sm"
            disabled={busy}
            onAction={() => act("reactivate")}
          >
            {t("platform.users.switchOn")}
          </ActionButton>
        )}
        {error ? (
          <p className="pc-error" role="alert">
            {error}
          </p>
        ) : null}
      </div>
    </li>
  );
}

/** Super admin: platform users, the add form and each person's actions. */
export function PlatformUsersScreen({
  users,
  myUserId,
}: {
  users: PlatformUserRow[];
  myUserId: string;
}) {
  const [link, setLink] = useState<{ link: string; email: string; name: string } | null>(null);
  return (
    <>
      {link ? <LinkBox {...link} /> : null}
      <ul className="platform-list" aria-label={t("platform.users.title")}>
        {users.map((u) => (
          <UserRow key={u.userId} u={u} isMe={u.userId === myUserId} onLink={setLink} />
        ))}
      </ul>
      <AddForm onLink={setLink} />
    </>
  );
}
