"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";

import { useState } from "react";
import { useRouter } from "next/navigation";
import { ActionButton, Input, Toggle, ToggleList } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { AnnouncementErrorKey, Audience } from "../model";
import { sendAnnouncement } from "../server/actions";
import { Errors } from "./AnnouncementList";
import "./announcements.css";

/**
 * The sender's form (section 11): title, message, who it is for (branch and role toggle lists;
 * none switched on means everyone), must acknowledge, and when it shows. A person who may not see
 * every branch picks from their own branches and must pick at least one.
 */
export function ComposeForm({ audience, timeZone }: { audience: Audience; timeZone: string }) {
  const router = useRouter();
  const [title, setTitle] = useState("");
  const [message, setMessage] = useState("");
  const [branches, setBranches] = useState<Set<string>>(() => new Set());
  const [roles, setRoles] = useState<Set<string>>(() => new Set());
  const [must, setMust] = useState(false);
  const [from, setFrom] = useState("");
  const [until, setUntil] = useState("");
  const [busy, setBusy] = useState(false);
  const [errors, setErrors] = useState<AnnouncementErrorKey[]>([]);
  const [sent, setSent] = useState<{ repeat: boolean } | null>(null);

  const toggle = (set: Set<string>, id: string, next: boolean) => {
    const copy = new Set(set);
    if (next) copy.add(id);
    else copy.delete(id);
    return copy;
  };
  const needBranch = !audience.allBranches && branches.size === 0;
  const ready = title.trim() !== "" && message.trim() !== "" && !needBranch;

  const submit = async () => {
    setBusy(true);
    setErrors([]);
    setSent(null);
    const r = await keyedAnswer(
      sendAnnouncement,
      "ComposeForm.sendAnnouncement",
    )({
      title,
      message,
      branchIds: [...branches],
      roleIds: [...roles],
      mustAcknowledge: must,
      showFrom: from,
      showUntil: until,
    });
    setBusy(false);
    if (!r.ok) {
      setErrors(r.errors);
      return;
    }
    setSent({ repeat: r.data.repeat });
    setTitle("");
    setMessage("");
    setBranches(new Set());
    setRoles(new Set());
    setMust(false);
    setFrom("");
    setUntil("");
    router.refresh();
  };

  return (
    <section className="ann-panel" aria-labelledby="ann-compose-title">
      <h2 id="ann-compose-title" className="ann-panel__title">
        {t("announcements.compose.title")}
      </h2>
      <div className="ann-form">
        <Field label={t("announcements.compose.titleLabel")}>
          <Input value={title} maxLength={120} onChange={(e) => setTitle(e.target.value)} />
        </Field>
        <Field label={t("announcements.compose.messageLabel")}>
          <textarea
            className="ann-textarea"
            rows={5}
            maxLength={4000}
            value={message}
            onChange={(e) => setMessage(e.target.value)}
          />
        </Field>
        <div>
          <h3 className="ann-card__title">{t("announcements.compose.branches")}</h3>
          <p className="ann-muted">
            {audience.allBranches
              ? t("announcements.compose.branchesHintAll")
              : t("announcements.compose.branchesHintOwn")}
          </p>
          <ToggleList
            items={audience.branches.map((b) => ({
              id: b.id,
              label: b.name,
              checked: branches.has(b.id),
            }))}
            onChange={(id, next) => setBranches((s) => toggle(s, id, next))}
            onSetAll={(next) =>
              setBranches(next ? new Set(audience.branches.map((b) => b.id)) : new Set())
            }
          />
        </div>
        <div>
          <h3 className="ann-card__title">{t("announcements.compose.roles")}</h3>
          <p className="ann-muted">{t("announcements.compose.rolesHint")}</p>
          <ToggleList
            items={audience.roles.map((r) => ({
              id: r.id,
              label: r.name,
              checked: roles.has(r.id),
            }))}
            onChange={(id, next) => setRoles((s) => toggle(s, id, next))}
            onSetAll={(next) =>
              setRoles(next ? new Set(audience.roles.map((r) => r.id)) : new Set())
            }
          />
        </div>
        <Toggle
          checked={must}
          onChange={setMust}
          label={t("announcements.compose.must")}
          hint={t("announcements.compose.mustHint")}
        />
        <div className="ann-dates">
          <Field label={t("announcements.compose.from")} hint={t("announcements.compose.fromHint")}>
            <input
              type="datetime-local"
              className="ann-datetime"
              value={from}
              onChange={(e) => setFrom(e.target.value)}
            />
          </Field>
          <Field
            label={t("announcements.compose.until")}
            hint={t("announcements.compose.untilHint")}
          >
            <input
              type="datetime-local"
              className="ann-datetime"
              value={until}
              onChange={(e) => setUntil(e.target.value)}
            />
          </Field>
        </div>
        <p className="ann-muted">{t("announcements.compose.zone", { zone: timeZone })}</p>
        {needBranch ? <p className="ann-muted">{t("announcements.compose.needBranch")}</p> : null}
        <Errors errors={errors} />
        {sent ? (
          <p className="ann-note" role="status">
            {sent.repeat ? t("announcements.compose.repeat") : t("announcements.compose.sent")}
          </p>
        ) : null}
        <div className="ann-card__actions">
          <ActionButton
            doneLabel={false}
            variant="primary"
            disabled={busy || !ready}
            onAction={() => submit()}
          >
            {t("announcements.compose.send")}
          </ActionButton>
        </div>
      </div>
    </section>
  );
}
