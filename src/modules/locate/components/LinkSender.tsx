"use client";

import { useId, useState } from "react";
import { Copy, Mail, MessageCircle, Phone } from "lucide-react";
import { Button, Field, Input } from "@/core/ui";
import { t } from "@/core/i18n";
import { fullNumber, isEmail, whatsappTo, type LocateErrorKey, type NewLink } from "../model";
import { postLocate } from "./client";

type Target = { jobId: string } | { branchId: string };

/**
 * Sends the customer a one-time location link (DL-1201): on WhatsApp to the number already typed
 * (free: opens WhatsApp with the message ready), to a different number, by email, or copied. A new
 * link stops the order's previous one. `onLink` hears about each link made.
 */
export function LinkSender({
  target,
  mobile,
  countryCode,
  onLink,
  disabled,
}: {
  target: Target;
  /** The number typed in the entry or saved on the customer (digits, no country code). */
  mobile: string | null;
  countryCode: string;
  onLink: (link: NewLink) => void;
  disabled?: boolean;
}) {
  const otherId = useId();
  const emailId = useId();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<LocateErrorKey | null>(null);
  const [note, setNote] = useState<string | null>(null);
  const [mode, setMode] = useState<"none" | "other" | "email">("none");
  const [other, setOther] = useState("");
  const [email, setEmail] = useState("");
  const [lastUrl, setLastUrl] = useState<string | null>(null);

  const number = mobile ? fullNumber(countryCode, mobile) : null;
  const otherNumber = other.trim() ? fullNumber(countryCode, other) : null;

  const make = async (
    channel: "whatsapp" | "email" | "copy",
    extra: Record<string, unknown> = {},
  ) => {
    setBusy(true);
    setError(null);
    setNote(null);
    const r = await postLocate<{ link: NewLink }>("new_link", { ...target, channel, ...extra });
    setBusy(false);
    if (!r.ok) {
      setError(r.error);
      return null;
    }
    setLastUrl(r.data.link.url);
    onLink(r.data.link);
    return r.data.link;
  };

  const message = (link: NewLink) =>
    t("locate.message", { branch: link.tradeName || t("shell.product.name"), url: link.url });

  // WhatsApp opens in a new tab. The tab is opened at the tap (so the browser allows it) and sent
  // to WhatsApp once the link is ready; if the browser still blocks it, the link stays to copy.
  const sendWhatsApp = async (to: string | null) => {
    if (!to) return;
    const tab = window.open("", "_blank");
    const link = await make("whatsapp");
    const wa = link ? whatsappTo(to, message(link)) : null;
    if (tab && wa) {
      tab.opener = null;
      tab.location.href = wa;
    } else {
      tab?.close();
      if (wa) setNote(t("locate.send.blocked"));
    }
    if (link) setNote((n) => n ?? t("locate.send.sentWhatsApp"));
  };

  const sendEmail = async () => {
    if (!isEmail(email.trim())) {
      setError("email_invalid");
      return;
    }
    const link = await make("email", { email: email.trim() });
    if (link) {
      setNote(t("locate.send.sentEmail", { email: email.trim() }));
      setMode("none");
    }
  };

  const copy = async () => {
    const link = await make("copy");
    if (!link) return;
    try {
      await navigator.clipboard.writeText(message(link));
      setNote(t("locate.send.copied"));
    } catch {
      setNote(t("locate.send.copyByHand"));
    }
  };

  return (
    <div className="locate-sender">
      <div className="locate-sender__buttons">
        <Button
          type="button"
          variant="primary"
          icon={<MessageCircle size={16} aria-hidden="true" />}
          disabled={disabled || busy || !number}
          onClick={() => void sendWhatsApp(number)}
        >
          {t("locate.send.whatsapp")}
        </Button>
        <Button
          type="button"
          variant="secondary"
          icon={<Phone size={16} aria-hidden="true" />}
          disabled={disabled || busy}
          onClick={() => setMode(mode === "other" ? "none" : "other")}
        >
          {t("locate.send.otherNumber")}
        </Button>
        <Button
          type="button"
          variant="secondary"
          icon={<Mail size={16} aria-hidden="true" />}
          disabled={disabled || busy}
          onClick={() => setMode(mode === "email" ? "none" : "email")}
        >
          {t("locate.send.email")}
        </Button>
        <Button
          type="button"
          variant="ghost"
          icon={<Copy size={16} aria-hidden="true" />}
          disabled={disabled || busy}
          onClick={() => void copy()}
        >
          {t("locate.send.copy")}
        </Button>
      </div>
      {!number && mode === "none" ? (
        <p className="locate-muted">{t("locate.send.noNumber")}</p>
      ) : null}

      {mode === "other" ? (
        <div className="locate-inline">
          <Field id={otherId} label={t("locate.send.otherLabel")} hint={t("locate.send.otherHint")}>
            <Input
              id={otherId}
              type="tel"
              inputMode="tel"
              autoComplete="off"
              value={other}
              maxLength={20}
              onChange={(e) => setOther(e.target.value)}
            />
          </Field>
          <Button
            type="button"
            variant="primary"
            disabled={busy || !otherNumber}
            onClick={() => void sendWhatsApp(otherNumber)}
          >
            {t("locate.send.sendThere")}
          </Button>
        </div>
      ) : null}

      {mode === "email" ? (
        <div className="locate-inline">
          <Field id={emailId} label={t("locate.send.emailLabel")} hint={t("locate.send.emailHint")}>
            <Input
              id={emailId}
              type="email"
              autoComplete="off"
              value={email}
              maxLength={254}
              onChange={(e) => setEmail(e.target.value)}
            />
          </Field>
          <Button
            type="button"
            variant="primary"
            disabled={busy || !email.trim()}
            onClick={() => void sendEmail()}
          >
            {t("locate.send.sendEmail")}
          </Button>
        </div>
      ) : null}

      <p className="locate-status" role="status" aria-live="polite">
        {error ? <span className="locate-error">{t(`locate.errors.${error}`)}</span> : note}
      </p>
      {lastUrl && (note === t("locate.send.blocked") || note === t("locate.send.copyByHand")) ? (
        <p className="locate-url">{lastUrl}</p>
      ) : null}
    </div>
  );
}
