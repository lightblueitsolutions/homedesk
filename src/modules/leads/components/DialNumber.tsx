"use client";

import { Phone } from "lucide-react";
import { t } from "@/core/i18n";
import { formatDialNumber, telHref } from "@/modules/jobs/model";

/** The number in large print to dial from any phone; on a phone, tapping it dials (as pending leads). */
export function DialNumber({ mobile, countryCode }: { mobile: string; countryCode: string }) {
  return (
    <a
      className="leads-dial hd-focusable"
      href={telHref(mobile, countryCode)}
      aria-label={t("leads.call.dial", { number: formatDialNumber(mobile) })}
    >
      <Phone size={22} aria-hidden="true" />
      <span className="leads-dial__number">{formatDialNumber(mobile)}</span>
    </a>
  );
}
