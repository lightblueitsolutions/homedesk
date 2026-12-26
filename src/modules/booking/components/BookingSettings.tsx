"use client";
import { keyedAnswer } from "@/core/idempotency/keyed";

import { useState, useSyncExternalStore } from "react";
import { ActionButton, Button, Field, Input, SavedSignal, Toggle, ToggleList } from "@/core/ui";
import { t } from "@/core/i18n";
import type { BookingErrorKey, BookingSettings as Settings, BranchBookingSettings } from "../model";
import {
  newLinkCode,
  saveBranchLink,
  saveCompanySwitches,
  saveSlotSettings,
} from "../server/actions";
import "./booking.css";
import { useFormats } from "@/core/regional/RegionalProvider";

function Status({ error, saved }: { error: BookingErrorKey | null; saved: boolean }) {
  return (
    <p className="bk-status" role="status" aria-live="polite">
      {error ? (
        <span className="bk-error">{t(`booking.errors.${error}`)}</span>
      ) : saved ? (
        <span className="hd-sr-only">{t("booking.settings.saved")}</span>
      ) : null}
      <SavedSignal show={saved && !error} quiet />
    </p>
  );
}

const noSubscribe = () => () => {};
const asInt = (v: string) => (/^\d{1,4}$/.test(v) ? Number(v) : NaN);

/**
 * Booking link and Appointments settings (Phase 3 section 9). The company switches are the
 * Owner's; each branch's link (on or off, which workspaces, how far ahead, requests per mobile per
 * day, a new code) and its time slots per workspace are for anyone with "Manage settings" for that
 * branch. The database checks again.
 */
export function BookingSettings({ initial }: { initial: Settings }) {
  const [linkOn, setLinkOn] = useState(initial.booking_link_on);
  const [apptOn, setApptOn] = useState(initial.appointments_on);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<BookingErrorKey | null>(null);
  const [saved, setSaved] = useState(false);

  const saveCompany = async (nextLink: boolean, nextAppt: boolean) => {
    setBusy(true);
    setError(null);
    setSaved(false);
    const r = await keyedAnswer(
      saveCompanySwitches,
      "BookingSettings.saveCompanySwitches",
    )({
      bookingLinkOn: nextLink,
      appointmentsOn: nextAppt,
    });
    setBusy(false);
    if (r.ok) {
      setLinkOn(nextLink);
      setApptOn(nextAppt);
      setSaved(true);
    } else setError(r.error);
  };

  return (
    <div className="bk-settings">
      <div className="bk-branch">
        <h2 className="bk-branch__title">{t("booking.settings.companyTitle")}</h2>
        {!initial.is_owner ? <p className="bk-muted">{t("booking.settings.ownerOnly")}</p> : null}
        <Toggle
          checked={linkOn}
          disabled={!initial.is_owner || busy}
          onChange={(v) => void saveCompany(v, apptOn)}
          label={t("booking.settings.linkOn")}
          hint={t("booking.settings.linkOnHint")}
        />
        <Toggle
          checked={apptOn}
          disabled={!initial.is_owner || busy}
          onChange={(v) => void saveCompany(linkOn, v)}
          label={t("booking.settings.apptOn")}
          hint={t("booking.settings.apptOnHint")}
        />
        <p className="bk-muted">{t("booking.settings.smsNote")}</p>
        <Status error={error} saved={saved} />
      </div>
      {initial.branches.map((b) => (
        <BranchCard key={b.id} branch={b} appointmentsOn={apptOn} />
      ))}
    </div>
  );
}

function BranchCard({
  branch,
  appointmentsOn,
}: {
  branch: BranchBookingSettings;
  appointmentsOn: boolean;
}) {
  const formats = useFormats();
  const [on, setOn] = useState(branch.link?.is_on ?? false);
  // The code is never read back: HomeDesk keeps only its hash (DL-2501). It is known here only
  // right after this page made the link or a new code, and is shown that once.
  const [code, setCode] = useState<string | null>(null);
  const [hasLink, setHasLink] = useState(branch.link !== null);
  const [madeAt, setMadeAt] = useState(branch.link?.code_made_at ?? null);
  const [wsIds, setWsIds] = useState<string[]>(branch.link?.workspace_ids ?? []);
  const [ahead, setAhead] = useState(String(branch.link?.booking_ahead_days ?? 14));
  const [photosOn, setPhotosOn] = useState(branch.link?.photos_on ?? false);
  const [limit, setLimit] = useState(String(branch.link?.daily_limit_per_mobile ?? 3));
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<BookingErrorKey | null>(null);
  const [saved, setSaved] = useState(false);
  const [copied, setCopied] = useState(false);
  // A new link stops the old one everywhere it was shared or printed, so it takes a second press.
  const [confirming, setConfirming] = useState(false);

  const origin = useSyncExternalStore(
    noSubscribe,
    () => window.location.origin,
    () => "",
  );

  const a = asInt(ahead);
  const l = asInt(limit);
  const aheadBad = !(a >= 0 && a <= 90);
  const limitBad = !(l >= 1 && l <= 20);
  const url = code && origin ? `${origin}/b/${code}` : null;

  const save = async () => {
    if (aheadBad || limitBad) return;
    setBusy(true);
    setError(null);
    setSaved(false);
    const r = await keyedAnswer(
      saveBranchLink,
      "BranchCard.saveBranchLink",
    )({
      branchId: branch.id,
      isOn: on,
      workspaceIds: wsIds,
      aheadDays: a,
      dailyLimit: l,
      photosOn,
    });
    setBusy(false);
    if (r.ok) {
      if (r.data.link_code) setCode(r.data.link_code);
      setMadeAt(r.data.code_made_at);
      setHasLink(true);
      setSaved(true);
    } else setError(r.error);
  };

  const renew = async () => {
    setBusy(true);
    setError(null);
    setSaved(false);
    const r = await keyedAnswer(newLinkCode, "BranchCard.newLinkCode")(branch.id);
    setBusy(false);
    setConfirming(false);
    if (r.ok) {
      setCode(r.data.link_code);
      setMadeAt(r.data.code_made_at);
      setHasLink(true);
      setCopied(false);
      setSaved(true);
    } else setError(r.error);
  };

  const copy = async () => {
    if (!url) return;
    try {
      await navigator.clipboard.writeText(url);
      setCopied(true);
    } catch {
      setCopied(false);
    }
  };

  const renewConfirm = confirming ? (
    <div className="bk-group" role="group" aria-label={t("booking.settings.newCodeSure")}>
      <p className="bk-label">{t("booking.settings.newCodeSure")}</p>
      <div className="bk-row">
        <ActionButton
          busyLabel={t("core.feel.working")}
          doneLabel={false}
          type="button"
          variant="primary"
          disabled={busy}
          onAction={() => renew()}
        >
          {t("booking.settings.newCodeYes")}
        </ActionButton>
        <Button type="button" variant="ghost" disabled={busy} onClick={() => setConfirming(false)}>
          {t("booking.settings.newCodeNo")}
        </Button>
      </div>
    </div>
  ) : null;

  return (
    <section className="bk-branch" aria-labelledby={`bk-b-${branch.id}`}>
      <h2 className="bk-branch__title" id={`bk-b-${branch.id}`}>
        {branch.name}
      </h2>
      <Toggle
        checked={on}
        disabled={busy}
        onChange={setOn}
        label={t("booking.settings.branchOn")}
        hint={t("booking.settings.branchOnHint")}
      />
      <Toggle
        checked={photosOn}
        disabled={busy}
        onChange={setPhotosOn}
        label={t("booking.settings.photosOn")}
        hint={t("booking.settings.photosOnHint")}
      />
      <div className="bk-group">
        <p className="bk-label">{t("booking.settings.workspaces")}</p>
        <p className="bk-muted">{t("booking.settings.workspacesHint")}</p>
        <ToggleList
          items={branch.workspaces.map((w) => ({
            id: `${branch.id}-${w.id}`,
            label: w.name,
            checked: wsIds.includes(w.id),
            disabled: busy,
          }))}
          onChange={(id, next) => {
            const wsId = id.slice(branch.id.length + 1);
            setWsIds((cur) =>
              next ? [...new Set([...cur, wsId])] : cur.filter((x) => x !== wsId),
            );
          }}
          onSetAll={(next) => setWsIds(next ? branch.workspaces.map((w) => w.id) : [])}
        />
      </div>
      <div className="bk-grid">
        <Field
          id={`bk-ahead-${branch.id}`}
          label={t("booking.settings.ahead")}
          hint={t("booking.settings.aheadHint")}
          error={aheadBad ? t("booking.settings.aheadBad") : undefined}
        >
          <Input
            id={`bk-ahead-${branch.id}`}
            type="number"
            inputMode="numeric"
            min={0}
            max={90}
            value={ahead}
            disabled={busy}
            onChange={(e) => setAhead(e.target.value)}
          />
        </Field>
        <Field
          id={`bk-limit-${branch.id}`}
          label={t("booking.settings.limit")}
          hint={t("booking.settings.limitHint")}
          error={limitBad ? t("booking.settings.limitBad") : undefined}
        >
          <Input
            id={`bk-limit-${branch.id}`}
            type="number"
            inputMode="numeric"
            min={1}
            max={20}
            value={limit}
            disabled={busy}
            onChange={(e) => setLimit(e.target.value)}
          />
        </Field>
      </div>
      <div className="bk-row">
        <ActionButton
          doneLabel={false}
          type="button"
          variant="primary"
          disabled={busy || aheadBad || limitBad}
          onAction={() => save()}
        >
          {t("booking.settings.save")}
        </ActionButton>
      </div>
      {url ? (
        <div className="bk-group">
          <p className="bk-label">{t("booking.settings.linkTitle")}</p>
          <p className="bk-url">{url}</p>
          <div className="bk-row">
            <ActionButton
              busyLabel={t("core.feel.working")}
              doneLabel={false}
              type="button"
              variant="secondary"
              onAction={() => copy()}
            >
              {copied ? t("booking.settings.copied") : t("booking.settings.copy")}
            </ActionButton>
            <a
              className="bk-secondary"
              style={{ width: "auto", minHeight: 40 }}
              href={`https://wa.me/?text=${encodeURIComponent(url)}`}
              target="_blank"
              rel="noopener noreferrer"
            >
              {t("booking.settings.whatsapp")}
            </a>
            <Button
              type="button"
              variant="ghost"
              disabled={busy || confirming}
              onClick={() => setConfirming(true)}
            >
              {t("booking.settings.newCode")}
            </Button>
          </div>
          <p className="bk-muted">{t("booking.settings.copyNow")}</p>
          {renewConfirm}
          <p className="bk-muted">{t("booking.settings.newCodeHint")}</p>
        </div>
      ) : hasLink ? (
        <div className="bk-group">
          <p className="bk-label">{t("booking.settings.linkTitle")}</p>
          <p className="bk-muted">
            {madeAt
              ? t("booking.settings.linkMadeOn", { date: formats.date(madeAt) })
              : t("booking.settings.linkMade")}{" "}
            {t("booking.settings.linkHidden")}
          </p>
          <div className="bk-row">
            <Button
              type="button"
              variant="secondary"
              disabled={busy || confirming}
              onClick={() => setConfirming(true)}
            >
              {t("booking.settings.newCode")}
            </Button>
          </div>
          {renewConfirm}
          <p className="bk-muted">{t("booking.settings.newCodeHint")}</p>
        </div>
      ) : null}
      <Status error={error} saved={saved} />

      {appointmentsOn ? (
        <div className="bk-group">
          <p className="bk-label">{t("booking.settings.slotsTitle")}</p>
          {branch.workspaces.map((w) => (
            <SlotRow key={w.id} branchId={branch.id} ws={w} />
          ))}
        </div>
      ) : null}
    </section>
  );
}

function SlotRow({
  branchId,
  ws,
}: {
  branchId: string;
  ws: BranchBookingSettings["workspaces"][number];
}) {
  const [on, setOn] = useState(ws.is_slots_on ?? false);
  const [minutes, setMinutes] = useState(String(ws.slot_minutes ?? 60));
  const [perSlot, setPerSlot] = useState(String(ws.jobs_per_slot ?? 2));
  const [ahead, setAhead] = useState(String(ws.booking_ahead_days ?? 14));
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<BookingErrorKey | null>(null);
  const [saved, setSaved] = useState(false);
  const m = asInt(minutes);
  const p = asInt(perSlot);
  const a = asInt(ahead);
  const bad = !(m >= 10 && m <= 480) || !(p >= 1 && p <= 100) || !(a >= 0 && a <= 90);

  const save = async () => {
    if (bad) return;
    setBusy(true);
    setError(null);
    setSaved(false);
    const r = await keyedAnswer(
      saveSlotSettings,
      "SlotRow.saveSlotSettings",
    )({
      branchId,
      workspaceId: ws.id,
      isOn: on,
      slotMinutes: m,
      jobsPerSlot: p,
      aheadDays: a,
    });
    setBusy(false);
    if (r.ok) setSaved(true);
    else setError(r.error);
  };

  return (
    <div className="bk-ws">
      <p className="bk-ws__name">{ws.name}</p>
      <Toggle
        checked={on}
        disabled={busy}
        onChange={setOn}
        label={t("booking.settings.useSlots")}
      />
      <Field id={`bk-min-${branchId}-${ws.id}`} label={t("booking.settings.slotMinutes")}>
        <Input
          id={`bk-min-${branchId}-${ws.id}`}
          type="number"
          inputMode="numeric"
          min={10}
          max={480}
          value={minutes}
          disabled={busy}
          onChange={(e) => setMinutes(e.target.value)}
        />
      </Field>
      <Field id={`bk-per-${branchId}-${ws.id}`} label={t("booking.settings.jobsPerSlot")}>
        <Input
          id={`bk-per-${branchId}-${ws.id}`}
          type="number"
          inputMode="numeric"
          min={1}
          max={100}
          value={perSlot}
          disabled={busy}
          onChange={(e) => setPerSlot(e.target.value)}
        />
      </Field>
      <Field id={`bk-sa-${branchId}-${ws.id}`} label={t("booking.settings.ahead")}>
        <Input
          id={`bk-sa-${branchId}-${ws.id}`}
          type="number"
          inputMode="numeric"
          min={0}
          max={90}
          value={ahead}
          disabled={busy}
          onChange={(e) => setAhead(e.target.value)}
        />
      </Field>
      <div className="bk-row">
        <ActionButton
          doneLabel={false}
          type="button"
          variant="secondary"
          disabled={busy || bad}
          onAction={() => save()}
        >
          {t("booking.settings.saveSlots")}
        </ActionButton>
      </div>
      <Status error={bad ? "value_invalid" : error} saved={saved} />
    </div>
  );
}
