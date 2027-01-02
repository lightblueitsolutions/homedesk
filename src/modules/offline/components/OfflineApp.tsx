"use client";

import { useCallback, useEffect, useRef, useState, useMemo } from "react";
import { fitPhoto, PHOTO_LIMIT } from "@/core/files/fit-photo";
import { t } from "@/core/i18n";
import { Button, Dialog, Field, Input, Select } from "@/core/ui";
import { jobMapsUrl, telUrl } from "@/modules/field/model";
import "@/modules/field/components/field.css";
import {
  isStale,
  newChangeId,
  offlineCan,
  packFormats,
  paymentCheck,
  paymentKind,
  pendingFor,
  proofMissing,
  reasonKey,
  shownStage,
  type OfflineJob,
  type OfflinePack,
  type QueueItem,
  type SyncResult,
} from "../model";
import { clearResults, enqueue, listQueue, listResults, loadPack } from "../store";
import { flush, queueOf, refreshPack, warmShell, type PhotoSender } from "../sync";
import { OutcomeList, PendingList } from "./OfflineLists";
import { useOnline } from "./useOnline";
import "./offline.css";
import { bindFormats } from "@/core/regional/bound";
import { RegionalProvider, useFormats } from "@/core/regional/RegionalProvider";

/**
 * The offline screen (Phase 3 section 15). Shown by the page script when a field page cannot load,
 * and reachable from the field bar. Everything comes from the phone's own store: today's jobs as
 * last saved, and the changes waiting to be sent. Allowed here, and nothing else: start a job,
 * complete it, record a payment, add the proof note and proof photos. Phone-first: one column,
 * big buttons, one main action pinned at the bottom.
 */
export function OfflineApp({ photos }: { photos?: PhotoSender }) {
  const [pack, setPack] = useState<OfflinePack | null | undefined>(undefined);
  const [queue, setQueue] = useState<QueueItem[]>([]);
  const [results, setResults] = useState<SyncResult[]>([]);
  const [left, setLeft] = useState(0);
  const online = useOnline();
  const [sending, setSending] = useState(false);
  const [openId, setOpenId] = useState<string | null>(null);
  const [now, setNow] = useState(() => new Date());

  const reload = useCallback(async (p?: OfflinePack | null) => {
    const current = p === undefined ? await loadPack() : p;
    setPack(current);
    if (current?.enabled) {
      setQueue(await queueOf(current.staff_id, current.tenant_id));
      setResults((await listResults()).filter((r) => r.ownerStaffId === current.staff_id));
    } else {
      setQueue([]);
      setResults([]);
      // No jobs saved (signed out, or the company is suspended), but changes still wait here.
      setLeft((await listQueue()).length);
    }
  }, []);

  // A change made while others are being sent goes out in a round of its own, right after them.
  const round = useRef<"idle" | "sending" | "once more">("idle");
  const sendNow = useCallback(async () => {
    if (round.current !== "idle") {
      round.current = "once more";
      return;
    }
    round.current = "sending";
    setSending(true);
    try {
      for (;;) {
        const current = await loadPack();
        if (!current?.enabled) break;
        await flush({ staffId: current.staff_id, tenantId: current.tenant_id }, photos);
        if ((round.current as string) !== "once more") {
          await reload((await refreshPack()) ?? undefined);
          if ((round.current as string) !== "once more") break;
        }
        round.current = "sending";
      }
    } finally {
      round.current = "idle";
      setSending(false);
    }
  }, [photos, reload]);

  useEffect(() => {
    const on = () => void sendNow();
    // Read the phone's store after the first paint (the page shows "Opening…" meanwhile).
    const first = window.setTimeout(() => {
      void reload().then(async () => {
        if (navigator.onLine === false) return;
        // Keep this screen ready for the next time there is no connection.
        if ((await loadPack())?.enabled) void warmShell();
        void sendNow();
      });
    }, 0);
    window.addEventListener("online", on);
    const tick = window.setInterval(() => setNow(new Date()), 60_000);
    return () => {
      window.removeEventListener("online", on);
      window.clearTimeout(first);
      window.clearInterval(tick);
    };
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const settings = useMemo(() => packFormats(pack), [pack]);
  const formats = useMemo(() => bindFormats(settings), [settings]);

  if (pack === undefined) return <p className="field-hint">{t("offline.loading")}</p>;
  if (!pack || !pack.enabled) {
    return (
      <div className="offline">
        <h1 className="field-title">{t("offline.title")}</h1>
        {left ? (
          <p className="field-note field-note--warn">{t("offline.kept.signIn", { count: left })}</p>
        ) : null}
        <p className="field-note field-note--warn">{t("offline.nothingSaved")}</p>
        <a className="field-button" href="/field">
          {t("offline.backToField")}
        </a>
      </div>
    );
  }

  const stale = isStale(pack.savedAt, now, settings.timeZone);
  const savedAt = formats.dateTime(pack.savedAt);
  const jobs = pack.jobs ?? [];
  const open = jobs.find((j) => j.job.id === openId) ?? null;

  const add = async (item: Omit<QueueItem, "id" | "ownerStaffId" | "tenantId" | "at">) => {
    await enqueue({
      ...item,
      id: newChangeId(),
      ownerStaffId: pack.staff_id,
      tenantId: pack.tenant_id,
      at: new Date().toISOString(),
    } as QueueItem);
    setQueue(await queueOf(pack.staff_id, pack.tenant_id));
    if (navigator.onLine !== false) void sendNow();
  };

  return (
    <RegionalProvider settings={settings}>
      <div className="offline">
        <div
          className={`offline-banner ${online ? "offline-banner--on" : ""}`}
          role="status"
          aria-live="polite"
        >
          <strong>{online ? t("offline.banner.online") : t("offline.banner.offline")}</strong>
          <span>
            {!online
              ? t("offline.banner.offlineHint")
              : queue.some((q) => q.status === "stopped")
                ? t("offline.banner.keptHint")
                : t("offline.banner.onlineHint")}
          </span>
        </div>
        <p className={stale ? "field-note field-note--warn" : "field-hint"}>
          {t(stale ? "offline.savedStale" : "offline.savedAt", { time: savedAt })}
        </p>

        {queue.length ? (
          <section className="field-section" aria-labelledby="off-waiting">
            <h2 id="off-waiting" className="field-section__title">
              {t("offline.waiting.title", { count: queue.length })}
            </h2>
            <PendingList items={queue} />
            {online ? (
              <button type="button" className="field-button" onClick={sendNow} disabled={sending}>
                {sending ? t("offline.sending") : t("offline.sendNow")}
              </button>
            ) : null}
          </section>
        ) : null}

        {results.length ? (
          <section className="field-section" aria-labelledby="off-results">
            <h2 id="off-results" className="field-section__title">
              {t("offline.results.title")}
            </h2>
            <OutcomeList results={results} />
            <button
              type="button"
              className="field-button"
              onClick={async () => {
                await clearResults(pack.staff_id);
                setResults([]);
              }}
            >
              {t("offline.results.clear")}
            </button>
          </section>
        ) : null}

        {open ? (
          <OfflineJobView
            key={open.job.id}
            item={open}
            pack={pack}
            queue={queue}
            onBack={() => setOpenId(null)}
            add={add}
          />
        ) : (
          <section className="field-section" aria-labelledby="off-jobs">
            <h2 id="off-jobs" className="field-section__title">
              {t("offline.jobs.title")}
            </h2>
            {jobs.length ? (
              <ul className="offline-jobs">
                {jobs.map((j) => {
                  const stage = shownStage(j, queue);
                  return (
                    <li key={j.job.id}>
                      <button
                        type="button"
                        className="offline-job"
                        onClick={() => setOpenId(j.job.id)}
                      >
                        <span className="offline-job__top">
                          <strong>{t("field.job.title", { number: j.job.job_number })}</strong>
                          <span className="offline-job__stage">
                            {stage === "saved"
                              ? (j.job.stage?.name ?? "")
                              : t(`offline.stage.${stage}`)}
                          </span>
                        </span>
                        <span>{j.job.customer?.name}</span>
                        <span className="field-hint">
                          {j.job.address?.address_text ?? t("field.job.atBranch")}
                        </span>
                        {pendingFor(queue, j.job.id).length ? (
                          <span className="offline-job__pending">
                            {t("offline.jobs.pending", {
                              count: pendingFor(queue, j.job.id).length,
                            })}
                          </span>
                        ) : null}
                      </button>
                    </li>
                  );
                })}
              </ul>
            ) : (
              <p className="field-hint">{t("offline.jobs.none")}</p>
            )}
            <a className="field-button" href="/field">
              {t("offline.backToField")}
            </a>
          </section>
        )}
      </div>
    </RegionalProvider>
  );
}

type Add = (item: Omit<QueueItem, "id" | "ownerStaffId" | "tenantId" | "at">) => Promise<void>;

function OfflineJobView({
  item,
  pack,
  queue,
  onBack,
  add,
}: {
  item: OfflineJob;
  pack: OfflinePack;
  queue: QueueItem[];
  onBack: () => void;
  add: Add;
}) {
  const formats = useFormats();
  const job = item.job;
  const can = offlineCan(item, queue);
  const stage = shownStage(item, queue);
  const kind = paymentKind(item);
  const [amount, setAmount] = useState("");
  const [modeId, setModeId] = useState(pack.modes?.[0]?.id ?? "");
  const [reference, setReference] = useState("");
  const [note, setNote] = useState("");
  const [proofNote, setProofNote] = useState("");
  const [confirming, setConfirming] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const fileInput = useRef<HTMLInputElement>(null);
  const call = telUrl(pack.country_code ?? "", job.customer?.mobile ?? null);
  const maps = jobMapsUrl(job.address, job.location_link);
  const mine = pendingFor(queue, job.id);
  const missing = proofMissing(item, queue, proofNote);

  const save = async (fn: () => Promise<void>, done: string) => {
    setBusy(true);
    setError(null);
    setNotice(null);
    try {
      await fn();
      setNotice(t(done));
    } catch {
      setError(t("offline.reasons.storage"));
    }
    setBusy(false);
  };
  const base = { jobId: job.id, jobNumber: job.job_number };
  const start = () =>
    save(
      () => add({ ...base, kind: "start", baseStageChangedAt: job.stage_changed_at }),
      "offline.saved.start",
    );
  const complete = () =>
    save(async () => {
      await add({
        ...base,
        kind: "complete",
        baseStageChangedAt: job.stage_changed_at,
        proofNote: proofNote.trim() || null,
      });
      setConfirming(false);
    }, "offline.saved.complete");
  const pay = () => {
    const problem = paymentCheck(item, queue, amount);
    const mode = pack.modes?.find((m) => m.id === modeId);
    if (problem || !kind || !mode) {
      setError(t(reasonKey(problem ?? "mode_invalid")));
      return;
    }
    return save(async () => {
      await add({
        ...base,
        kind: "payment",
        payment: {
          kind,
          amount: amount.trim().replace(/,/g, ""),
          modeId: mode.id,
          modeName: mode.name,
          reference: reference.trim() || null,
        },
      });
      setAmount("");
      setReference("");
    }, "offline.saved.payment");
  };
  const saveNote = () => {
    if (!note.trim()) return;
    return save(async () => {
      await add({ ...base, kind: "note", note: note.trim(), baseNote: job.proof_note });
      setNote("");
    }, "offline.saved.note");
  };
  const addPhoto = async (taken: File | undefined) => {
    if (!taken) return;
    // Nothing else is pressed meanwhile: the photo goes before the step that follows it.
    setBusy(true);
    const file = await fitPhoto(taken);
    setBusy(false);
    if (file.size > PHOTO_LIMIT) {
      setError(t("offline.reasons.photo_too_big"));
      return;
    }
    return save(async () => {
      await add({
        ...base,
        kind: "photo",
        photo: { blob: file, name: file.name || "photo.jpg", type: file.type || "image/jpeg" },
      });
      if (fileInput.current) fileInput.current.value = "";
    }, "offline.saved.photo");
  };
  const due = item.money ? Number(item.money.balance_due) : 0;
  const errorNote = (
    <p className="field-note field-note--error" role="alert">
      {error}
    </p>
  );

  return (
    <section className="offline-job-view" aria-labelledby="off-job-title">
      <button type="button" className="field-back" onClick={onBack}>
        {t("offline.jobs.back")}
      </button>
      <div className="field-job__head">
        <h2 id="off-job-title" className="field-title">
          {t("field.job.title", { number: job.job_number })}
        </h2>
        <span className="offline-job__stage">
          {stage === "saved" ? (job.stage?.name ?? "") : t(`offline.stage.${stage}`)}
        </span>
      </div>
      <p className="field-hint">
        {job.workspace.name} · {t("field.job.requested")} {formats.day(job.requested_on)}
        {job.requested_window ? ` · ${job.requested_window}` : ""}
      </p>
      {error && !confirming ? errorNote : null}
      {notice ? (
        <p className="field-note field-note--ok" role="status">
          {notice}
        </p>
      ) : null}

      <div className="field-section">
        <h3 className="field-section__title">{t("field.job.customer")}</h3>
        <p className="field-big">{job.customer?.name}</p>
        {call ? (
          <div className="field-buttons">
            <a className="field-button" href={call}>
              {t("field.job.call")}
            </a>
          </div>
        ) : null}
      </div>
      <div className="field-section">
        <h3 className="field-section__title">{t("field.job.address")}</h3>
        <p className="field-text">
          {job.address
            ? [job.address.address_text, job.address.landmark, job.address.pin_code]
                .filter(Boolean)
                .join(", ")
            : t("field.job.atBranch")}
        </p>
        {maps ? (
          <div className="field-buttons">
            <a className="field-button" href={maps} target="_blank" rel="noopener noreferrer">
              {t("field.job.openMaps")}
            </a>
          </div>
        ) : null}
      </div>
      <div className="field-section">
        <h3 className="field-section__title">{t("field.job.needs")}</h3>
        <p className="field-text field-text--pre">{job.needs_text}</p>
      </div>

      {mine.length ? (
        <div className="field-section">
          <h3 className="field-section__title">{t("offline.waiting.onJob")}</h3>
          <PendingList items={mine} />
        </div>
      ) : null}

      {can.payment && kind ? (
        <div className="field-section">
          <h3 className="field-section__title">
            {t(kind === "final" ? "offline.pay.titleFinal" : "offline.pay.titleAdvance")}
          </h3>
          {kind === "final" ? (
            <p className="field-hint">{t("offline.pay.due", { amount: formats.money(due) })}</p>
          ) : (
            <p className="field-hint">{t("offline.pay.noInvoice")}</p>
          )}
          <Field label={t("offline.pay.amount")} id="off-amount" required>
            <Input
              id="off-amount"
              inputMode="decimal"
              autoComplete="off"
              value={amount}
              onChange={(e) => setAmount(e.target.value)}
            />
          </Field>
          <Field label={t("offline.pay.mode")} id="off-mode" required>
            <Select
              id="off-mode"
              value={modeId}
              onChange={(e) => setModeId(e.target.value)}
              options={(pack.modes ?? []).map((m) => ({ value: m.id, label: m.name }))}
            />
          </Field>
          <Field
            label={t("offline.pay.reference")}
            id="off-ref"
            hint={t("offline.pay.referenceHint")}
          >
            <Input
              id="off-ref"
              maxLength={80}
              autoComplete="off"
              value={reference}
              onChange={(e) => setReference(e.target.value)}
            />
          </Field>
          <button
            type="button"
            className="field-button"
            onClick={pay}
            disabled={busy || !amount.trim()}
          >
            {t("offline.pay.save")}
          </button>
        </div>
      ) : null}

      {can.note ? (
        <div className="field-section">
          <Field label={t("field.job.proofNote")} hint={t("offline.note.hint")} id="off-note">
            <textarea
              id="off-note"
              className="field-textarea"
              rows={3}
              maxLength={1000}
              value={note}
              onChange={(e) => setNote(e.target.value)}
            />
          </Field>
          <div className="field-buttons field-buttons--stack">
            <button
              type="button"
              className="field-button"
              onClick={saveNote}
              disabled={busy || !note.trim()}
            >
              {t("offline.note.save")}
            </button>
            {can.photo ? (
              <>
                <button
                  type="button"
                  className="field-button"
                  onClick={() => fileInput.current?.click()}
                  disabled={busy}
                >
                  {t("field.job.addProof")}
                </button>
                <input
                  ref={fileInput}
                  type="file"
                  accept="image/jpeg,image/png,image/webp,image/heic"
                  capture="environment"
                  hidden
                  onChange={(e) => void addPhoto(e.target.files?.[0])}
                />
              </>
            ) : null}
          </div>
        </div>
      ) : null}

      {!can.start && !can.complete && !can.note ? (
        <p className="field-hint">{t("field.job.nothingToDo")}</p>
      ) : null}

      {can.start || can.complete ? (
        <div className="field-actionbar">
          <button
            type="button"
            className="field-main"
            disabled={busy}
            onClick={
              can.start
                ? start
                : () => {
                    setError(null);
                    setConfirming(true);
                  }
            }
          >
            {can.start
              ? job.workspace.type === "product_delivery"
                ? t("field.job.deliver")
                : t("field.job.start")
              : t("field.job.complete")}
          </button>
        </div>
      ) : null}

      <Dialog
        open={confirming}
        title={t("field.job.completeTitle")}
        description={t("offline.completeHint")}
        onClose={() => setConfirming(false)}
        footer={
          <div className="field-dialog-actions">
            <Button variant="secondary" onClick={() => setConfirming(false)}>
              {t("field.job.cancel")}
            </Button>
            <Button variant="primary" onClick={complete} disabled={busy || missing !== null}>
              {t("field.job.confirmComplete")}
            </Button>
          </div>
        }
      >
        {error ? errorNote : null}
        {missing ? (
          <p className="field-note field-note--warn">
            {t(missing === "photo" ? "offline.completeProof" : "offline.completeProofOrNote")}
          </p>
        ) : null}
        {missing && can.photo ? (
          <button
            type="button"
            className="field-button"
            onClick={() => fileInput.current?.click()}
            disabled={busy}
          >
            {t("field.job.addProof")}
          </button>
        ) : null}
        {kind === "final" && due > 0 ? (
          <p className="field-note field-note--warn">{t("offline.completeMoney")}</p>
        ) : null}
        <Field
          label={t("field.job.proofNote")}
          hint={t("field.job.proofNoteHint")}
          id="off-proof-note"
        >
          <textarea
            id="off-proof-note"
            className="field-textarea"
            rows={3}
            maxLength={1000}
            value={proofNote}
            onChange={(e) => setProofNote(e.target.value)}
          />
        </Field>
      </Dialog>
    </section>
  );
}
