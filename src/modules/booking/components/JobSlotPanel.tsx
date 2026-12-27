"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";

import { useEffect, useState } from "react";
import { Button, Field, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import type { BookingErrorKey, FreeSlot, JobAppointment } from "../model";
import { bookJobSlot, freeJobSlot, loadFreeSlots } from "../server/actions";
import "./booking.css";

/**
 * The job sheet's appointment panel (Phase 3 section 9.2), shown only when the job's workspace uses
 * time slots at its branch. Shows the booked slot; staff who may change the job pick another free
 * slot (full slots are not listed) or free it. A cancelled job frees its slot by itself.
 */
export function JobSlotPanel({
  jobId,
  initial,
  today,
  canChange,
}: {
  jobId: string;
  initial: JobAppointment;
  today: string;
  canChange: boolean;
}) {
  const formats = useFormats();
  const [slot, setSlot] = useState(initial.slot);
  const [day, setDay] = useState(initial.slot?.day ?? today);
  const query = `${day}|${slot?.starts_at ?? ""}`;
  const [answer, setAnswer] = useState<{
    q: string;
    free: Array<FreeSlot & { free: number }> | null;
  } | null>(null);
  const now = answer?.q === query ? answer : null;
  const free = now?.free ?? null;
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<BookingErrorKey | null>(null);
  const editable = canChange && initial.is_open;

  useEffect(() => {
    if (!editable) return;
    let live = true;
    void loadFreeSlots(initial.branch_id, initial.workspace_id, day)
      .catch(() => null)
      .then((s) => live && setAnswer({ q: query, free: s }));
    return () => {
      live = false;
    };
  }, [editable, initial.branch_id, initial.workspace_id, day, query]);

  const book = async (startsAt: string) => {
    setBusy(true);
    setError(null);
    const r = await keyedAnswer(bookJobSlot, "JobSlotPanel.bookJobSlot")(jobId, startsAt);
    setBusy(false);
    if (r.ok) setSlot({ starts_at: r.data.starts_at, label: r.data.label, day });
    else setError(r.error);
  };
  const release = async () => {
    setBusy(true);
    setError(null);
    const r = await keyedAnswer(freeJobSlot, "JobSlotPanel.freeJobSlot")(jobId);
    setBusy(false);
    if (r.ok) setSlot(null);
    else setError(r.error);
  };

  return (
    <div className="bk-slotpanel">
      <p className="bk-label">
        {slot
          ? t("booking.job.booked", { day: formats.day(slot.day), slot: slot.label })
          : t("booking.job.noSlot")}
      </p>
      {editable ? (
        <>
          <div className="bk-grid">
            <Field id={`bk-job-day-${jobId}`} label={t("booking.job.day")}>
              <Input
                id={`bk-job-day-${jobId}`}
                type="date"
                min={today}
                value={day}
                onChange={(e) => setDay(e.target.value)}
              />
            </Field>
          </div>
          {now && free === null ? (
            <p className="bk-error" role="alert">
              {t("booking.job.slotsFailed")}
            </p>
          ) : free === null ? (
            <p className="bk-muted">{t("booking.public.form.slotsLoading")}</p>
          ) : free.length === 0 ? (
            <p className="bk-muted">{t("booking.public.form.noSlots")}</p>
          ) : (
            <div
              className="bk-choices bk-choices--slots"
              role="group"
              aria-label={t("booking.job.pick")}
            >
              {free.map((s) => (
                <button
                  key={s.starts_at}
                  type="button"
                  className="bk-choice"
                  aria-pressed={slot?.starts_at === s.starts_at}
                  disabled={busy}
                  onClick={() => void book(s.starts_at)}
                >
                  {s.label}
                  <br />
                  <small>{t("booking.job.free", { n: s.free })}</small>
                </button>
              ))}
            </div>
          )}
          {slot ? (
            <div className="bk-row">
              <Button
                actsAtOnce
                type="button"
                variant="ghost"
                disabled={busy}
                onClick={() => void release()}
              >
                {t("booking.job.release")}
              </Button>
            </div>
          ) : null}
        </>
      ) : null}
      <p className="bk-status" role="status" aria-live="polite">
        {error ? <span className="bk-error">{t(`booking.errors.${error}`)}</span> : null}
      </p>
    </div>
  );
}
