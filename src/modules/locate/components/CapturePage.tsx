"use client";

import { BrandMark } from "@/core/ui/BrandMark";
import { useCallback, useEffect, useRef, useState } from "react";
import { t } from "@/core/i18n";
import { LegalLinks } from "@/modules/legal/LegalLinks";
import type { CaptureState, PageState } from "../model";
import "./locate.css";

type Step =
  | "intro"
  | "asking"
  | "sending"
  | "saved"
  | "denied"
  | "unavailable"
  | "error"
  | Exclude<PageState, "ready">;

/**
 * The customer's location page (DL-1201). No sign-in. It shows only the company's trade name,
 * HomeDesk, and a plain sentence on what is shared and why. On opening it asks the browser for the
 * location once (the browser shows its own question); the button asks again. When the point is
 * saved the page tries to close itself; browsers that do not allow that show a thank-you. When
 * location is blocked, it says how to allow it, and offers pasting a Google Maps link instead.
 */
export function CapturePage({
  code,
  state,
  branch,
}: {
  code: string;
  state: PageState;
  branch: string | null;
}) {
  const [step, setStep] = useState<Step>(state === "ready" ? "intro" : state);
  const [link, setLink] = useState("");
  const [sendingLink, setSendingLink] = useState(false);
  const [linkNote, setLinkNote] = useState<string | null>(null);
  const asked = useRef(false);

  const send = useCallback(
    async (body: Record<string, unknown>): Promise<CaptureState> => {
      try {
        const res = await fetch(`/api/l/${code}`, {
          method: "POST",
          headers: { "Content-Type": "application/json" },
          body: JSON.stringify(body),
          cache: "no-store",
        });
        const json = (await res.json().catch(() => ({}))) as { state?: CaptureState };
        return json.state ?? "failed";
      } catch {
        return "failed";
      }
    },
    [code],
  );

  const finish = useCallback((s: CaptureState) => {
    if (s === "saved") {
      setStep("saved");
      // Only a tab opened by a script may close itself; otherwise the thank-you stays.
      window.setTimeout(() => window.close(), 1200);
    } else if (s === "used" || s === "expired" || s === "off" || s === "not_found") setStep(s);
    else setStep("error");
  }, []);

  const ask = useCallback(() => {
    if (typeof navigator === "undefined" || !navigator.geolocation) {
      setStep("unavailable");
      return;
    }
    setStep("asking");
    navigator.geolocation.getCurrentPosition(
      async (pos) => {
        setStep("sending");
        finish(
          await send({
            latitude: pos.coords.latitude,
            longitude: pos.coords.longitude,
            accuracy: pos.coords.accuracy,
          }),
        );
      },
      (err) => setStep(err.code === err.PERMISSION_DENIED ? "denied" : "unavailable"),
      { enableHighAccuracy: true, timeout: 20_000, maximumAge: 0 },
    );
  }, [finish, send]);

  // Ask once on opening, as Ibrahim asked ("the customer clicks it and gives location access").
  useEffect(() => {
    if (state !== "ready" || asked.current) return;
    asked.current = true;
    ask();
  }, [ask, state]);

  const sendLink = async () => {
    setLinkNote(null);
    setSendingLink(true);
    const s = await send({ link: link.trim() });
    setSendingLink(false);
    if (s === "invalid") setLinkNote(t("locate.page.linkInvalid"));
    else if (s === "no_point") setLinkNote(t("locate.page.linkNoPoint"));
    else finish(s);
  };

  const canShare =
    step === "intro" ||
    step === "asking" ||
    step === "denied" ||
    step === "unavailable" ||
    step === "error";

  return (
    <div className="locate-page">
      <header className="locate-page__head">
        {branch ? <p className="locate-page__branch">{branch}</p> : null}
      </header>

      <main className="locate-page__main" id="main">
        {step === "saved" ? (
          <>
            <h1 className="locate-page__title">{t("locate.page.savedTitle")}</h1>
            <p>{t("locate.page.savedText")}</p>
          </>
        ) : null}
        {step === "used" ? <h1 className="locate-page__title">{t("locate.page.used")}</h1> : null}
        {step === "expired" ? (
          <h1 className="locate-page__title">{t("locate.page.expired")}</h1>
        ) : null}
        {step === "off" || step === "not_found" ? (
          <h1 className="locate-page__title">{t("locate.page.notFound")}</h1>
        ) : null}

        {canShare ? (
          <>
            <h1 className="locate-page__title">{t("locate.page.title")}</h1>
            <p>{t("locate.page.why", { branch: branch ?? t("shell.product.name") })}</p>
            <p className="locate-muted">{t("locate.page.privacy")}</p>
            <LegalLinks forCustomer />
            <button
              type="button"
              className="locate-page__share"
              onClick={ask}
              disabled={step === "asking"}
            >
              {step === "asking" ? t("locate.page.asking") : t("locate.page.share")}
            </button>
          </>
        ) : null}
        {step === "sending" ? (
          <p className="locate-page__title" role="status">
            {t("locate.page.sending")}
          </p>
        ) : null}

        <p role="status" aria-live="polite" className="locate-page__note">
          {step === "denied" ? t("locate.page.denied") : null}
          {step === "unavailable" ? t("locate.page.unavailable") : null}
          {step === "error" ? t("locate.page.error") : null}
        </p>

        {step === "denied" || step === "unavailable" || step === "error" ? (
          <section className="locate-page__fallback" aria-labelledby="locate-fallback">
            <h2 id="locate-fallback" className="locate-page__sub">
              {t("locate.page.fallbackTitle")}
            </h2>
            <p className="locate-muted">{t("locate.page.fallbackSteps")}</p>
            <label className="locate-page__label" htmlFor="locate-link">
              {t("locate.page.linkLabel")}
            </label>
            <input
              id="locate-link"
              className="locate-page__input"
              type="url"
              inputMode="url"
              autoComplete="off"
              maxLength={2000}
              value={link}
              onChange={(e) => setLink(e.target.value)}
            />
            <button
              type="button"
              className="locate-page__share locate-page__share--secondary"
              disabled={sendingLink || !link.trim()}
              aria-busy={sendingLink}
              onClick={() => void sendLink()}
            >
              {t(sendingLink ? "locate.page.sending" : "locate.page.sendLink")}
            </button>
            {linkNote ? (
              <p className="locate-error" role="alert">
                {linkNote}
              </p>
            ) : null}
          </section>
        ) : null}
      </main>

      <footer className="locate-page__foot">
        <BrandMark size={20} />
        <span>{t("locate.page.poweredBy")}</span>
      </footer>
    </div>
  );
}
