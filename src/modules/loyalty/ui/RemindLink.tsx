"use client";

import { useRouter } from "next/navigation";
import { useState } from "react";
import { t } from "@/core/i18n";
import { newRequestKey } from "@/core/idempotency/key";
import { useFormats } from "@/core/regional/RegionalProvider";
import type { PointsExpiring, PointsResult } from "../model";
import "./loyalty.css";

export type Remind = (input: unknown) => Promise<PointsResult<unknown>>;

/**
 * Opens WhatsApp with the reminder typed in, for the person to send (DL-6418). HomeDesk notes that it
 * was opened, so that the next person sees who reminded the customer and when.
 */
export function RemindLink({
  customerId,
  name,
  expiring,
  whatsApp,
  remind,
}: {
  customerId: string;
  /** Said to a screen reader where several customers are listed. */
  name?: string;
  expiring: PointsExpiring;
  whatsApp: string | null;
  remind: Remind | null;
}) {
  const formats = useFormats();
  const router = useRouter();
  const [key] = useState(newRequestKey);
  const text =
    expiring.text ??
    t("loyalty.card.reminderText", {
      points: formats.points(expiring.points),
      date: formats.day(expiring.on),
    });
  const note = async () => {
    if (!remind) return;
    // The message is the person's to send either way: a note that fails changes nothing for them.
    const r = await remind({ customerId, requestKey: key }).catch(() => null);
    if (r?.ok) router.refresh();
  };
  if (expiring.no_contact)
    return <span className="pts-muted">{t("loyalty.ending.noContact")}</span>;
  return (
    <>
      {whatsApp ? (
        <a
          className="hd-btn hd-btn--secondary hd-btn--sm hd-focusable"
          href={`https://wa.me/${whatsApp}?text=${encodeURIComponent(text)}`}
          target="_blank"
          rel="noreferrer"
          aria-label={name ? t("loyalty.ending.remindName", { name }) : undefined}
          onClick={() => void note()}
        >
          {t("loyalty.card.remind")}
        </a>
      ) : null}
      {expiring.reminded_at ? (
        <span className="pts-muted">
          {t(expiring.reminded_by ? "loyalty.ending.remindedBy" : "loyalty.ending.reminded", {
            time: formats.dateTime(expiring.reminded_at),
            name: expiring.reminded_by ?? "",
          })}
        </span>
      ) : null}
    </>
  );
}
