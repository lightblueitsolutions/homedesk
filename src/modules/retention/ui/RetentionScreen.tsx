"use client";
import { answered, keyedAnswer } from "@/core/idempotency/keyed";
import type { WithKey } from "@/core/idempotency/keyed";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { ActionButton, Button, Dialog, Input, SavedSignal } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  LOCATION_DAYS_RANGE,
  PHOTO_MONTHS_RANGE,
  retentionProblems,
  wholeNumber,
  type RetentionCounts,
  type RetentionErrorKey,
  type RetentionPatch,
  type RetentionResult,
  type RetentionSettings,
} from "../model";
import "./retention.css";
import { useFormats } from "@/core/regional/RegionalProvider";

type Action = (patch: RetentionPatch) => Promise<RetentionResult>;

/**
 * Retention clean-up (Phase 3 section 16): the Owner sets how long job and proof photos and staff
 * location history are kept. Shortening a limit first shows what the next nightly run would remove and
 * asks once, because removed photos cannot be brought back.
 */
export function RetentionScreen({
  initial,
  lastRunText,
  preview,
  save,
}: {
  initial: RetentionSettings;
  lastRunText: string | null;
  preview: Action;
  save: WithKey<Action>;
}) {
  const formats = useFormats();
  const router = useRouter();
  const [months, setMonths] = useState(String(initial.photoMonths));
  const [days, setDays] = useState(String(initial.locationHistoryDays));
  const [errors, setErrors] = useState<RetentionErrorKey[]>([]);
  const [counts, setCounts] = useState<RetentionCounts | null>(null);
  const [confirm, setConfirm] = useState<RetentionCounts | null>(null);
  const [saved, setSaved] = useState(false);
  const [busy, setBusy] = useState(false);

  const patch = (): RetentionPatch => ({
    photoMonths: wholeNumber(months),
    locationHistoryDays: wholeNumber(days),
  });

  const check = async (p: RetentionPatch): Promise<RetentionCounts | null> => {
    const problems = retentionProblems(p);
    if (problems.length) {
      setErrors(problems);
      return null;
    }
    setBusy(true);
    setErrors([]);
    const r = await answered(() => preview(p));
    setBusy(false);
    if (!r.ok) {
      setErrors(r.errors);
      return null;
    }
    setCounts(r.counts);
    return r.counts;
  };

  const store = async (p: RetentionPatch) => {
    setBusy(true);
    setErrors([]);
    const r = await keyedAnswer(save, "RetentionScreen.save")(p);
    setBusy(false);
    setConfirm(null);
    if (!r.ok) {
      setErrors(r.errors);
      return;
    }
    setCounts(r.counts);
    setSaved(true);
    router.refresh();
  };

  const submit = async () => {
    setSaved(false);
    const p = patch();
    const shorter =
      p.photoMonths < initial.photoMonths || p.locationHistoryDays < initial.locationHistoryDays;
    if (!shorter) {
      const problems = retentionProblems(p);
      if (problems.length) {
        setErrors(problems);
        return;
      }
      await store(p);
      return;
    }
    const c = await check(p);
    if (!c) return;
    if (c.photos > 0 || c.locationRows > 0) setConfirm(c);
    else await store(p);
  };

  return (
    <div className="rt-screen">
      <header className="rt-head">
        <h1 className="rt-title">{t("retention.title")}</h1>
        <p className="rt-muted">{t("retention.hint")}</p>
      </header>
      <form
        className="rt-card"
        aria-label={t("retention.title")}
        onSubmit={(e) => {
          e.preventDefault();
          void submit();
        }}
      >
        <div className="rt-limits">
          <Field
            label={t("retention.photoMonths")}
            hint={t("retention.photoHint", {
              min: PHOTO_MONTHS_RANGE[0],
              max: PHOTO_MONTHS_RANGE[1],
            })}
          >
            <Input inputMode="numeric" value={months} onChange={(e) => setMonths(e.target.value)} />
          </Field>
          <Field
            label={t("retention.locationDays")}
            hint={t("retention.locationHint", {
              min: LOCATION_DAYS_RANGE[0],
              max: LOCATION_DAYS_RANGE[1],
            })}
          >
            <Input inputMode="numeric" value={days} onChange={(e) => setDays(e.target.value)} />
          </Field>
        </div>
        <p className="rt-muted">{t("retention.kept")}</p>
        <p className="rt-muted">
          {lastRunText ? t("retention.lastRun", { when: lastRunText }) : t("retention.neverRun")}
        </p>
        {errors.length ? (
          <div className="rt-errors" role="alert">
            {errors.map((e) => (
              <p key={e}>{t(`retention.errors.${e}`)}</p>
            ))}
          </div>
        ) : null}
        {counts ? (
          <p className="rt-note" role="status">
            {t("retention.preview", {
              photos: formats.count(counts.photos),
              rows: formats.count(counts.locationRows),
            })}
          </p>
        ) : null}
        {saved ? (
          <p className="rt-note" role="status">
            {t("retention.saved")}
          </p>
        ) : null}
        {/* The words say more than "Saved", so they stay; the green tick shows too. */}
        <SavedSignal show={saved} quiet />
        <div className="rt-buttons">
          <ActionButton
            busyLabel={t("core.feel.working")}
            doneLabel={false}
            type="button"
            disabled={busy}
            onAction={() => check(patch())}
          >
            {t("retention.check")}
          </ActionButton>
          <ActionButton busy={busy} doneLabel={false} variant="primary" type="submit">
            {t("retention.save")}
          </ActionButton>
        </div>
      </form>
      <Dialog
        open={confirm !== null}
        title={t("retention.confirmTitle")}
        description={
          confirm
            ? t("retention.confirmBody", {
                photos: formats.count(confirm.photos),
                rows: formats.count(confirm.locationRows),
              })
            : undefined
        }
        onClose={() => setConfirm(null)}
        footer={
          <div className="rt-buttons">
            <Button type="button" onClick={() => setConfirm(null)}>
              {t("retention.cancel")}
            </Button>
            <ActionButton
              doneLabel={false}
              variant="primary"
              type="button"
              disabled={busy}
              onAction={() => store(patch())}
            >
              {t("retention.confirm")}
            </ActionButton>
          </div>
        }
      />
    </div>
  );
}
