"use client";

import { BrandMark } from "@/core/ui/BrandMark";
import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { t } from "@/core/i18n";
import { LegalLinks } from "@/modules/legal/LegalLinks";
import { formatPhone, isValidPhone } from "@/core/phone";
import { PhoneInput } from "@/core/phone/PhoneInput";
import type {
  FreeSlot,
  PageState,
  PublicView,
  RecentJob,
  SendState,
  SessionInfo,
  SubmitState,
  VerifyState,
} from "../model";
import { addDays, todayIn } from "../model";
import { BookingPhotos, PhotosSent, sendPhotos, type PickedPhoto } from "./BookingPhotos";
import "./booking.css";
import { useFormats } from "@/core/regional/RegionalProvider";

type Step = "mobile" | "code" | "form" | "thanks" | "limit" | "call" | "off" | "not_found";

async function post<T>(code: string, action: string, body: Record<string, unknown>): Promise<T> {
  try {
    const res = await fetch(`/api/b/${code}/${action}`, {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify(body),
      cache: "no-store",
      credentials: "same-origin",
    });
    return (await res.json().catch(() => ({ state: "failed" }))) as T;
  } catch {
    return { state: "failed" } as T;
  }
}

const NEW_ADDRESS = "new";

interface Done {
  job: string;
  day: string;
  slot: string | null;
  /** The request had arrived before the last changes to it, so it does not have them (DL-6233). */
  isWithoutChanges: boolean;
  photos: { requestKey: string; sent: number; left: PickedPhoto[] };
}

/** What is sent for one booking. */
type BookingRequest = Record<string, unknown> & { name: string | null };

/**
 * The customer's "request a job" page (Phase 3 section 9.1). A phone page: one main action per
 * screen, big buttons at thumb height. 1. the branch's trade name and workspaces, mobile number;
 * 2. the one-time code; 3. name, address (saved or new, "Use my current location"), pin code,
 * workspace, date or slot, notes; 4. thank you. With no SMS possible it says "Please call" with the
 * branch's number. HomeDesk is always shown; nothing is white-labelled.
 */
export function BookingPage({
  code,
  state,
  view,
  timeZone,
}: {
  code: string;
  state: PageState;
  view: Partial<PublicView>;
  timeZone: string;
}) {
  const formats = useFormats();
  const initial: Step = state === "open" ? (view.sms_ready ? "mobile" : "call") : state;
  const [step, setStep] = useState<Step>(initial);
  const [mobile, setMobile] = useState("");
  const [otpId, setOtpId] = useState<string | null>(null);
  const [typed, setTyped] = useState("");
  const [note, setNote] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [honey, setHoney] = useState("");
  const [info, setInfo] = useState<SessionInfo | null>(null);
  const [done, setDone] = useState<Done | null>(null);
  // The code was right, so another press only asks for the form again.
  const [isProved, setProved] = useState(false);
  // What was filled in stays when the session ends on the way: the form waits, hidden, for the same
  // number, and starts empty for another number or another request.
  const [round, setRound] = useState(0);
  const [session, setSession] = useState(0);
  const [formFor, setFormFor] = useState("");
  const lost = useRef(false);

  const trade = view.trade_name ?? "";
  const phone = formatPhone(view.branch_phone ?? "");

  const sendCode = async () => {
    setBusy(true);
    setNote(null);
    const r = await post<{ state: SendState; otpId?: string }>(code, "send", {
      mobile,
      request_key: crypto.randomUUID(),
      website: honey,
    });
    setBusy(false);
    if (r.state === "sent" && r.otpId) {
      setOtpId(r.otpId);
      setTyped("");
      setProved(false);
      setStep("code");
    } else if (r.state === "call_branch") setStep("call");
    else if (r.state === "limit_reached") setStep("limit");
    else if (r.state === "off" || r.state === "not_found") setStep(r.state);
    else setNote(t(`booking.public.send.${r.state in SEND_NOTES ? r.state : "failed"}`));
  };

  const loadInfo = useCallback(async () => {
    setNote(null);
    const r = await post<SessionInfo | { state: "failed" }>(code, "info", {});
    if (r.state === "open") {
      setInfo(r);
      setFormFor(mobile);
      setSession((n) => n + 1);
      // A booking that was sent without an answer may be the one that used up the day: sent again, it
      // is found and shown.
      const isLost = lost.current && formFor === mobile;
      setStep(r.requests_left === 0 && !isLost ? "limit" : "form");
    } else if (r.state === "call_branch") setStep("call");
    else if (r.state === "expired") {
      setStep("mobile");
      setNote(t("booking.public.expired"));
    } else setNote(t("booking.public.notLoaded"));
  }, [code, mobile, formFor]);

  // One function for the form's life, so that the times are not asked for again at every key press.
  const onExpired = useCallback(() => {
    setStep("mobile");
    setNote(t("booking.public.expiredKept"));
  }, []);

  const verify = async () => {
    setBusy(true);
    setNote(null);
    const r = isProved
      ? { state: "ok" as const }
      : await post<{ state: VerifyState }>(code, "verify", { otp_id: otpId, code: typed });
    if (r.state === "ok") {
      setProved(true);
      await loadInfo();
    }
    setBusy(false);
    if (r.state === "ok") return;
    if (r.state === "off" || r.state === "not_found") setStep(r.state);
    else setNote(t(`booking.public.verify.${r.state in VERIFY_NOTES ? r.state : "failed"}`));
  };

  return (
    <div className="bk-page">
      <header className="bk-head">
        {trade ? <p className="bk-trade">{trade}</p> : null}
        <p className="bk-sub">{t("booking.public.heading")}</p>
      </header>

      <main className="bk-main" id="main">
        {step === "mobile" ? (
          <section className="bk-step" aria-labelledby="bk-mobile-title">
            <h1 id="bk-mobile-title" className="bk-title">
              {t("booking.public.mobileTitle")}
            </h1>
            {view.workspaces?.length ? (
              <p className="bk-muted">
                {t("booking.public.offers", {
                  list: view.workspaces.map((w) => w.name).join(", "),
                })}
              </p>
            ) : null}
            <label className="bk-label" htmlFor="bk-mobile">
              {t("booking.public.mobileLabel")}
            </label>
            <PhoneInput
              id="bk-mobile"
              inputClassName="bk-input"
              size="lg"
              value={mobile}
              defaultCode={view.phone_code ?? ""}
              onChange={setMobile}
            />
            <input
              className="bk-honey"
              tabIndex={-1}
              autoComplete="off"
              aria-hidden="true"
              name="website"
              value={honey}
              onChange={(e) => setHoney(e.target.value)}
            />
            <p className="bk-muted">{t("booking.public.mobileHint")}</p>
            <Note text={note} />
            <button
              type="button"
              className="bk-primary"
              disabled={busy || !isValidPhone(mobile, "mobile")}
              aria-busy={busy}
              onClick={() => void sendCode()}
            >
              {busy ? t("booking.public.sending") : t("booking.public.sendCode")}
            </button>
          </section>
        ) : null}

        {step === "code" ? (
          <section className="bk-step" aria-labelledby="bk-code-title">
            <h1 id="bk-code-title" className="bk-title">
              {t("booking.public.codeTitle")}
            </h1>
            <p className="bk-muted">{t("booking.public.codeHint", { mobile })}</p>
            <label className="bk-label" htmlFor="bk-code">
              {t("booking.public.codeLabel")}
            </label>
            <input
              id="bk-code"
              className="bk-input bk-input--code"
              inputMode="numeric"
              autoComplete="one-time-code"
              maxLength={7}
              value={typed}
              onChange={(e) => setTyped(e.target.value)}
            />
            <Note text={note} />
            <button
              type="button"
              className="bk-primary"
              disabled={busy || typed.replace(/\s/g, "").length !== 6}
              aria-busy={busy}
              onClick={() => void verify()}
            >
              {busy ? t("core.feel.working") : t("booking.public.verify.button")}
            </button>
            <button
              type="button"
              className="bk-link"
              onClick={() => {
                setStep("mobile");
                setNote(null);
              }}
            >
              {t("booking.public.changeNumber")}
            </button>
          </section>
        ) : null}

        {info && (step === "form" || ((step === "mobile" || step === "code") && formFor)) ? (
          <div hidden={step !== "form"}>
            <BookingForm
              key={`${round}:${formFor}`}
              code={code}
              info={info}
              session={session}
              timeZone={timeZone}
              onExpired={onExpired}
              onDone={(d) => {
                setDone(d);
                // Only a form that was really open is kept.
                setFormFor("");
                lost.current = false;
                setRound((n) => n + 1);
                setStep("thanks");
              }}
              onLost={() => (lost.current = true)}
              onLimit={() => setStep("limit")}
              onCall={() => setStep("call")}
            />
          </div>
        ) : null}

        {step === "thanks" && done ? (
          <section className="bk-step" role="status">
            <h1 className="bk-title">{t("booking.public.thanksTitle")}</h1>
            <p>{t("booking.public.thanksText")}</p>
            <p className="bk-ref">
              {t("booking.public.reference", { job: done.job })}
              <br />
              {done.slot
                ? t("booking.public.whenSlot", { day: formats.day(done.day), slot: done.slot })
                : t("booking.public.whenDay", { day: formats.day(done.day) })}
            </p>
            {done.isWithoutChanges ? (
              <>
                <p>{t("booking.public.withoutChanges")}</p>
                {phone ? (
                  <a className="bk-secondary bk-call" href={`tel:${phone.replace(/[^0-9+]/g, "")}`}>
                    {t("booking.public.callButton", { phone })}
                  </a>
                ) : null}
              </>
            ) : null}
            <PhotosSent code={code} {...done.photos} />
            <Note text={note} />
            {info && (info.requests_left ?? 0) > 1 ? (
              <button type="button" className="bk-secondary" onClick={() => void loadInfo()}>
                {t("booking.public.another")}
              </button>
            ) : null}
          </section>
        ) : null}

        {step === "call" ? (
          <section className="bk-step" role="status">
            <h1 className="bk-title">{t("booking.public.callTitle")}</h1>
            {phone ? (
              <a className="bk-primary bk-call" href={`tel:${phone.replace(/[^0-9+]/g, "")}`}>
                {t("booking.public.callButton", { phone })}
              </a>
            ) : (
              <p>{t("booking.public.callNoPhone")}</p>
            )}
          </section>
        ) : null}

        {step === "limit" ? (
          <section className="bk-step" role="status">
            <h1 className="bk-title">{t("booking.public.limitTitle")}</h1>
            <p>{t("booking.public.limitText")}</p>
            {phone ? (
              <a className="bk-secondary bk-call" href={`tel:${phone.replace(/[^0-9+]/g, "")}`}>
                {t("booking.public.callButton", { phone })}
              </a>
            ) : null}
          </section>
        ) : null}

        {step === "off" ? (
          <section className="bk-step" role="status">
            <h1 className="bk-title">{t("booking.public.offTitle")}</h1>
            <p>{t("booking.public.offText")}</p>
          </section>
        ) : null}

        {step === "not_found" ? (
          <section className="bk-step" role="status">
            <h1 className="bk-title">{t("booking.public.notFoundTitle")}</h1>
            <p>{t("booking.public.notFoundText")}</p>
          </section>
        ) : null}
      </main>

      <footer className="bk-foot">
        <BrandMark size={16} />
        <span>{t("booking.public.poweredBy")}</span>
        <LegalLinks forCustomer />
      </footer>
    </div>
  );
}

const SEND_NOTES: Record<string, true> = {
  wait: true,
  busy: true,
  mobile_invalid: true,
  invalid: true,
  failed: true,
};
const VERIFY_NOTES: Record<string, true> = {
  wrong: true,
  expired: true,
  too_many_tries: true,
  used: true,
  busy: true,
  invalid: true,
  failed: true,
};

function Note({ text }: { text: string | null }) {
  return (
    <p className="bk-note" role="status" aria-live="polite">
      {text}
    </p>
  );
}

function BookingForm({
  code,
  info,
  session,
  timeZone,
  onExpired,
  onDone,
  onLost,
  onLimit,
  onCall,
}: {
  code: string;
  info: SessionInfo;
  /** Goes up each time the customer proves the number: what was asked before is asked again. */
  session: number;
  timeZone: string;
  onExpired: () => void;
  onDone: (d: Done) => void;
  /** Sent without an answer: it may have arrived all the same. */
  onLost: () => void;
  onLimit: () => void;
  onCall: () => void;
}) {
  const workspaces = info.workspaces ?? [];
  const addresses = info.addresses ?? [];
  const recent = info.recent ?? [];
  const today = useMemo(() => todayIn(timeZone), [timeZone]);
  const [name, setName] = useState(info.name ?? "");
  const [wsId, setWsId] = useState(workspaces.length === 1 ? workspaces[0]!.id : "");
  const [day, setDay] = useState(addDays(today, 1));
  const [addressId, setAddressId] = useState(addresses[0]?.id ?? NEW_ADDRESS);
  const [addressText, setAddressText] = useState("");
  const [landmark, setLandmark] = useState("");
  const [pin, setPin] = useState("");
  const [point, setPoint] = useState<{ latitude: number; longitude: number } | null>(null);
  const [locNote, setLocNote] = useState<string | null>(null);
  const [notes, setNotes] = useState("");
  const [busy, setBusy] = useState(false);
  const [note, setNote] = useState<string | null>(null);
  const [key] = useState(() => crypto.randomUUID());
  const [photos, setPhotos] = useState<PickedPhoto[]>([]);
  const [sending, setSending] = useState(0);
  const [reload, setReload] = useState(0);
  // What was sent without an answer: it may have arrived all the same.
  const unanswered = useRef<BookingRequest[]>([]);

  const ws = workspaces.find((w) => w.id === wsId) ?? null;
  const maxDay = addDays(today, ws?.ahead_days ?? info.booking_ahead_days ?? 14);

  // Free slots for the chosen workspace and day, kept with the query they answer, so a change of
  // day or workspace shows "loading" until its own answer arrives (and a picked slot is cleared).
  const slotQuery = ws?.slots ? `${ws.id}|${day}|${reload}|${session}` : null;
  const [slotAnswer, setSlotAnswer] = useState<{ q: string; slots: FreeSlot[] | "failed" } | null>(
    null,
  );
  const slots = slotQuery && slotAnswer?.q === slotQuery ? slotAnswer.slots : null;
  const [slotPick, setSlotPick] = useState<{ q: string; at: string } | null>(null);
  const slot = slotQuery && slotPick?.q === slotQuery ? slotPick.at : null;
  const setSlot = (at: string) => slotQuery && setSlotPick({ q: slotQuery, at });

  useEffect(() => {
    if (!slotQuery || !ws) return;
    let live = true;
    void post<{ state: string; slots?: FreeSlot[] }>(code, "slots", {
      workspace_id: ws.id,
      day,
    }).then((r) => {
      if (!live) return;
      if (r.state === "expired") onExpired();
      else
        // Only an answer of the calendar is an answer: anything else is times that are not known.
        setSlotAnswer({ q: slotQuery, slots: r.state === "open" ? (r.slots ?? []) : "failed" });
    });
    return () => {
      live = false;
    };
  }, [code, slotQuery, ws, day, onExpired]);

  const bookAgain = (r: RecentJob) => {
    setWsId(r.workspace_id);
    setNotes(r.needs_text);
    if (r.address_id && addresses.some((a) => a.id === r.address_id)) setAddressId(r.address_id);
  };

  const useLocation = () => {
    setLocNote(null);
    if (!navigator.geolocation) {
      setLocNote(t("booking.public.form.locationUnavailable"));
      return;
    }
    setLocNote(t("booking.public.form.locationAsking"));
    navigator.geolocation.getCurrentPosition(
      (p) => {
        setPoint({
          latitude: Math.round(p.coords.latitude * 1e6) / 1e6,
          longitude: Math.round(p.coords.longitude * 1e6) / 1e6,
        });
        setLocNote(t("booking.public.form.locationGot"));
      },
      (e) =>
        setLocNote(
          t(
            e.code === e.PERMISSION_DENIED
              ? "booking.public.form.locationDenied"
              : "booking.public.form.locationUnavailable",
          ),
        ),
      { enableHighAccuracy: true, timeout: 20_000, maximumAge: 0 },
    );
  };

  const isNew = addressId === NEW_ADDRESS;
  const ready =
    !!ws &&
    (!!info.name || name.trim().length > 0) &&
    day >= today &&
    day <= maxDay &&
    (!ws.slots || !!slot) &&
    (!isNew || addressText.trim().length >= 5) &&
    (!isNew || !info.needs_pin || pin.trim().length >= 3);

  const submit = async () => {
    if (!ws) return;
    setBusy(true);
    setNote(null);
    const request = {
      request_key: key,
      workspace_id: ws.id,
      requested_on: day,
      slot_starts_at: ws.slots ? slot : null,
      name: info.name ? null : name,
      notes: notes.trim() || null,
      ...(isNew
        ? {
            new_address: {
              address_text: addressText,
              landmark: landmark.trim() || null,
              pin_code: pin.trim() || null,
              latitude: point?.latitude ?? null,
              longitude: point?.longitude ?? null,
            },
          }
        : { address_id: addressId }),
    };
    const r = await post<{
      state: SubmitState;
      repeat?: boolean;
      job_number?: string;
      requested_on?: string;
      slot?: string | null;
    }>(code, "submit", { request });
    if (r.state === "failed") {
      unanswered.current.push(request);
      onLost();
    }
    // The booking that arrived may have made this person a customer, whose name is not asked again.
    const words = (b: BookingRequest) => JSON.stringify(info.name ? { ...b, name: null } : b);
    if (r.state === "thanks" && r.job_number) {
      // The request is in; its photos follow. One that fails is offered again on the next screen.
      const left = await sendPhotos(code, key, photos, setSending);
      onDone({
        job: r.job_number,
        day: r.requested_on ?? day,
        slot: r.slot ?? null,
        isWithoutChanges:
          r.repeat === true && unanswered.current.some((b) => words(b) !== words(request)),
        photos: { requestKey: key, sent: photos.length - left.length, left },
      });
      return;
    }
    setBusy(false);
    if (r.state === "expired") onExpired();
    else if (r.state === "limit_reached") onLimit();
    else if (r.state === "call_branch") onCall();
    else {
      setNote(t(`booking.public.submit.${r.state in SUBMIT_NOTES ? r.state : "failed"}`));
      // The slot was just taken: show the free slots again.
      if (r.state === "slot_full") setReload((n) => n + 1);
    }
  };

  return (
    <section className="bk-step" aria-labelledby="bk-form-title">
      <h1 id="bk-form-title" className="bk-title">
        {info.name
          ? t("booking.public.form.hello", { name: info.name })
          : t("booking.public.form.title")}
      </h1>
      <p className="bk-muted">
        {t("booking.public.form.signedAs", { end: info.mobile_end ?? "" })}
      </p>

      {recent.length ? (
        <div className="bk-group">
          <p className="bk-label">{t("booking.public.form.bookAgain")}</p>
          <div className="bk-chips">
            {recent.map((r, i) => (
              <button key={i} type="button" className="bk-chip" onClick={() => bookAgain(r)}>
                <span className="bk-chip__ws">{r.workspace_name}</span>
                <span className="bk-chip__text">{r.needs_text}</span>
              </button>
            ))}
          </div>
        </div>
      ) : null}

      {!info.name ? (
        <div className="bk-group">
          <label className="bk-label" htmlFor="bk-name">
            {t("booking.public.form.name")}
          </label>
          <input
            id="bk-name"
            className="bk-input"
            autoComplete="name"
            maxLength={100}
            value={name}
            onChange={(e) => setName(e.target.value)}
          />
        </div>
      ) : null}

      <div className="bk-group">
        <p className="bk-label" id="bk-ws-label">
          {t("booking.public.form.workspace")}
        </p>
        <div className="bk-choices" role="group" aria-labelledby="bk-ws-label">
          {workspaces.map((w) => (
            <button
              key={w.id}
              type="button"
              className="bk-choice"
              aria-pressed={w.id === wsId}
              onClick={() => setWsId(w.id)}
            >
              {w.name}
            </button>
          ))}
        </div>
      </div>

      <div className="bk-group">
        <label className="bk-label" htmlFor="bk-day">
          {t("booking.public.form.date")}
        </label>
        <input
          id="bk-day"
          className="bk-input"
          type="date"
          min={today}
          max={maxDay}
          value={day}
          onChange={(e) => setDay(e.target.value)}
        />
      </div>

      {ws?.slots ? (
        <div className="bk-group">
          <p className="bk-label" id="bk-slot-label">
            {t("booking.public.form.slot")}
          </p>
          {slots === null ? (
            <p className="bk-muted">{t("booking.public.form.slotsLoading")}</p>
          ) : slots === "failed" ? (
            <>
              <p className="bk-note" role="status">
                {t("booking.public.form.slotsFailed")}
              </p>
              <button
                type="button"
                className="bk-secondary"
                onClick={() => setReload((n) => n + 1)}
              >
                {t("booking.public.form.slotsAgain")}
              </button>
            </>
          ) : slots.length === 0 ? (
            <p className="bk-muted">{t("booking.public.form.noSlots")}</p>
          ) : (
            <div
              className="bk-choices bk-choices--slots"
              role="group"
              aria-labelledby="bk-slot-label"
            >
              {slots.map((s) => (
                <button
                  key={s.starts_at}
                  type="button"
                  className="bk-choice"
                  aria-pressed={s.starts_at === slot}
                  onClick={() => setSlot(s.starts_at)}
                >
                  {s.label}
                </button>
              ))}
            </div>
          )}
        </div>
      ) : null}

      <div className="bk-group">
        <label className="bk-label" htmlFor="bk-address">
          {t("booking.public.form.address")}
        </label>
        {addresses.length ? (
          <select
            id="bk-address"
            className="bk-input"
            value={addressId}
            onChange={(e) => setAddressId(e.target.value)}
          >
            {addresses.map((a) => (
              <option key={a.id} value={a.id}>
                {[a.label_text, a.address_text, a.pin_code].filter(Boolean).join(", ")}
              </option>
            ))}
            <option value={NEW_ADDRESS}>{t("booking.public.form.newAddress")}</option>
          </select>
        ) : null}
        {isNew ? (
          <div className="bk-new">
            <textarea
              id={addresses.length ? "bk-address-text" : "bk-address"}
              aria-label={t("booking.public.form.addressText")}
              className="bk-input bk-textarea"
              rows={3}
              maxLength={300}
              autoComplete="street-address"
              placeholder={t("booking.public.form.addressText")}
              value={addressText}
              onChange={(e) => setAddressText(e.target.value)}
            />
            <input
              className="bk-input"
              aria-label={t("booking.public.form.landmark")}
              placeholder={t("booking.public.form.landmark")}
              maxLength={120}
              value={landmark}
              onChange={(e) => setLandmark(e.target.value)}
            />
            <input
              className="bk-input"
              aria-label={t("booking.public.form.pin")}
              placeholder={t("booking.public.form.pin")}
              inputMode="numeric"
              autoComplete="postal-code"
              maxLength={10}
              value={pin}
              onChange={(e) => setPin(e.target.value)}
            />
            <button type="button" className="bk-secondary" onClick={useLocation}>
              {t("booking.public.form.useLocation")}
            </button>
            <p className="bk-muted" role="status" aria-live="polite">
              {locNote}
            </p>
          </div>
        ) : null}
      </div>

      <div className="bk-group">
        <label className="bk-label" htmlFor="bk-notes">
          {t("booking.public.form.notes")}
        </label>
        <textarea
          id="bk-notes"
          className="bk-input bk-textarea"
          rows={3}
          maxLength={1000}
          value={notes}
          onChange={(e) => setNotes(e.target.value)}
        />
      </div>

      {info.photos ? (
        <BookingPhotos
          photos={photos}
          setPhotos={setPhotos}
          tradeName={info.trade_name ?? ""}
          disabled={busy}
        />
      ) : null}

      <Note text={note} />
      <div className="bk-bar">
        <button
          type="button"
          className="bk-primary"
          disabled={busy || !ready}
          aria-busy={busy}
          onClick={() => void submit()}
        >
          {sending
            ? t("booking.public.photos.sending", { n: sending, total: photos.length })
            : busy
              ? t("booking.public.form.sending")
              : t("booking.public.form.submit")}
        </button>
      </div>
    </section>
  );
}

const SUBMIT_NOTES: Record<string, true> = {
  workspace_invalid: true,
  date_invalid: true,
  slot_required: true,
  slot_invalid: true,
  slot_full: true,
  name_required: true,
  address_required: true,
  address_invalid: true,
  pin_required: true,
  pin_invalid: true,
  area_not_served: true,
  location_invalid: true,
  invalid: true,
  busy: true,
  failed: true,
};
