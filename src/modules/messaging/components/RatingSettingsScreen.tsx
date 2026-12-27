"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useState } from "react";
import {
  ActionButton,
  Input,
  PageHeader,
  SectionSave,
  Select,
  Toggle,
  ToggleList,
} from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import type { MessagingErrorKey, MessagingResult } from "../model";
import type { RatingSettings } from "../server/data";
import type { RatingSettingsInput } from "../server/actions";
import "./messaging.css";

function Errors({ errors }: { errors: MessagingErrorKey[] }) {
  if (!errors.length) return null;
  return (
    <div className="msg-errors" role="alert">
      {errors.map((e) => (
        <p key={e}>{t(`messaging.errors.${e}`)}</p>
      ))}
    </div>
  );
}

function BranchLink({
  branch,
  canEdit,
  save,
}: {
  branch: RatingSettings["branches"][number];
  canEdit: boolean;
  save: WithKey<(input: { branchId: string; link: string }) => Promise<MessagingResult<null>>>;
}) {
  const [value, setValue] = useState(branch.googleReviewLink ?? "");
  const [errors, setErrors] = useState<MessagingErrorKey[]>([]);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);
  return (
    <div style={{ display: "grid", gap: "var(--space-2)" }}>
      <div className="msg-link-row">
        <Field label={t("messaging.settings.linkLabel", { branch: branch.name })}>
          <Input
            type="url"
            inputMode="url"
            value={value}
            maxLength={500}
            disabled={!canEdit}
            placeholder="https://"
            onChange={(e) => {
              setValue(e.target.value);
              setSaved(false);
            }}
          />
        </Field>
        {canEdit ? (
          <ActionButton
            doneLabel={false}
            variant="secondary"
            disabled={busy}
            onAction={async () => {
              setBusy(true);
              setErrors([]);
              const r = await keyedAnswer(
                save,
                "BranchLink.save",
              )({ branchId: branch.id, link: value });
              setBusy(false);
              if (r.ok) setSaved(true);
              else setErrors(r.errors);
            }}
          >
            {t("messaging.settings.saveLink")}
          </ActionButton>
        ) : null}
      </div>
      <Errors errors={errors} />
      {saved ? (
        <p className="msg-note" role="status">
          {t("messaging.settings.linkSaved")}
        </p>
      ) : null}
    </div>
  );
}

/** Company rating settings and each branch's Google review link (Owner only). */
export function RatingSettingsScreen({
  initial,
  canEdit,
  save,
  saveLink,
}: {
  initial: RatingSettings;
  canEdit: boolean;
  save: WithKey<(input: RatingSettingsInput) => Promise<MessagingResult<null>>>;
  saveLink: WithKey<(input: { branchId: string; link: string }) => Promise<MessagingResult<null>>>;
}) {
  const [on, setOn] = useState(initial.isRatingRequestSent);
  const [after, setAfter] = useState(initial.googleReviewPromptAfter);
  const [visibility, setVisibility] = useState(initial.ratingVisibility);
  const [viewers, setViewers] = useState(
    () => new Map(initial.staff.map((s) => [s.id, s.isViewer])),
  );
  // What the server holds now: each section saves on its own over these (DL-4721), so a change
  // left in one section is neither sent nor lost when another section is saved.
  const [base, setBase] = useState(() => ({
    on: initial.isRatingRequestSent,
    after: initial.googleReviewPromptAfter,
    visibility: initial.ratingVisibility,
    viewers: new Map(initial.staff.map((s) => [s.id, s.isViewer])),
  }));
  type Sec = "ratings" | "google" | "visibility";
  const [status, setStatus] = useState<
    Record<Sec, { busy: boolean; saved: boolean; errors: MessagingErrorKey[] }>
  >({
    ratings: { busy: false, saved: false, errors: [] },
    google: { busy: false, saved: false, errors: [] },
    visibility: { busy: false, saved: false, errors: [] },
  });
  const setOne = (id: Sec, next: Partial<(typeof status)[Sec]>) =>
    setStatus((st) => ({ ...st, [id]: { ...st[id], ...next } }));
  const viewersDiffer = [...viewers].some(([id, on]) => (base.viewers.get(id) ?? false) !== on);
  const dirty: Record<Sec, boolean> = {
    ratings: on !== base.on,
    google: after !== base.after,
    visibility: visibility !== base.visibility || viewersDiffer,
  };

  const submit = async (id: Sec) => {
    setOne(id, { busy: true, saved: false, errors: [] });
    const next = {
      on: id === "ratings" ? on : base.on,
      after: id === "google" ? after : base.after,
      visibility: id === "visibility" ? visibility : base.visibility,
      viewers: id === "visibility" ? new Map(viewers) : base.viewers,
    };
    const r = await keyedAnswer(
      save,
      "RatingSettingsScreen.save",
    )({
      isRatingRequestSent: next.on,
      googleReviewPromptAfter: next.after,
      ratingVisibility: next.visibility,
      viewers: [...next.viewers].map(([staffId, isEnabled]) => ({ staffId, isEnabled })),
    });
    if (r.ok) {
      setBase(next);
      setOne(id, { busy: false, saved: true });
    } else setOne(id, { busy: false, errors: r.errors });
  };
  const saveRow = (id: Sec) =>
    canEdit ? (
      <SectionSave
        label={t(`messaging.settings.saveSection.${id}`)}
        onSave={() => void submit(id)}
        busy={status[id].busy}
        saved={status[id].saved}
        dirty={dirty[id]}
        errors={<Errors errors={status[id].errors} />}
      />
    ) : null;

  return (
    <div className="app-stack">
      <PageHeader title={t("messaging.settings.title")} breadcrumbs={[t("settings.nav.group")]} />
      <section className="msg-panel">
        <h2 className="msg-panel__title">{t("messaging.settings.ratingsTitle")}</h2>
        <Toggle
          checked={on}
          disabled={!canEdit}
          onChange={setOn}
          label={t("messaging.settings.ratingsOn")}
          hint={t("messaging.settings.ratingsOnHint")}
        />
        <p className="msg-muted">{t("messaging.settings.templatesNote")}</p>
        {saveRow("ratings")}
      </section>
      <section className="msg-panel">
        <h2 className="msg-panel__title">{t("messaging.settings.googleTitle")}</h2>
        <Field label={t("messaging.settings.googleAfter")}>
          <Select
            value={after}
            disabled={!canEdit}
            onChange={(e) =>
              setAfter(e.target.value === "any_rating" ? "any_rating" : "five_stars")
            }
            options={[
              { value: "five_stars", label: t("messaging.settings.googleFive") },
              { value: "any_rating", label: t("messaging.settings.googleAny") },
            ]}
          />
        </Field>
        {saveRow("google")}
      </section>
      <section className="msg-panel">
        <h2 className="msg-panel__title">{t("messaging.settings.visibilityTitle")}</h2>
        <Field label={t("messaging.settings.visibility")} hint={t("messaging.settings.namedHint")}>
          <Select
            value={visibility}
            disabled={!canEdit}
            onChange={(e) =>
              setVisibility(e.target.value === "by_named_users" ? "by_named_users" : "by_role")
            }
            options={[
              { value: "by_role", label: t("messaging.settings.byRole") },
              { value: "by_named_users", label: t("messaging.settings.byNamed") },
            ]}
          />
        </Field>
        {visibility === "by_named_users" ? (
          <ToggleList
            items={initial.staff.map((s) => ({
              id: s.id,
              label: s.name,
              checked: viewers.get(s.id) ?? false,
              disabled: !canEdit,
            }))}
            onChange={(id, next) => setViewers((m) => new Map(m).set(id, next))}
          />
        ) : null}
        {saveRow("visibility")}
      </section>
      {canEdit ? null : <p className="msg-muted">{t("messaging.settings.ownerOnly")}</p>}
      <section className="msg-panel">
        <h2 className="msg-panel__title">{t("messaging.settings.linksTitle")}</h2>
        <p className="msg-muted">{t("messaging.settings.linksHint")}</p>
        {initial.branches.map((b) => (
          <BranchLink key={b.id} branch={b} canEdit={canEdit} save={saveLink} />
        ))}
      </section>
    </div>
  );
}
