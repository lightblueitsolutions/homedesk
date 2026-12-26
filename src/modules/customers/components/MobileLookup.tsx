"use client";

import { useEffect, useState } from "react";
import { Field } from "./Field";
import { useCustomers, useLabelled } from "./CustomersProvider";
import { FlagChips } from "./FlagChips";
import { PhoneInput } from "@/core/phone/PhoneInput";
import { isCompleteMobile, normalisePhone } from "../lib/phone";
import type { CustomerCard } from "../types";
import { useFormats } from "@/core/regional/RegionalProvider";
import { displayPhone } from "@/core/phone";

/**
 * The mobile box of the first-entry and quick-create forms. As soon as a complete number is typed,
 * the existing customer card (flags, addresses, last job) appears, so duplicates are not created.
 * Reused by the jobs module's first-entry form.
 */
export function MobileLookup({
  value,
  onChange,
  onFound,
  autoFocus,
  required = true,
  error,
}: {
  value: string;
  onChange: (v: string) => void;
  onFound: (card: CustomerCard | null) => void;
  autoFocus?: boolean;
  required?: boolean;
  /** What is wrong with the number, shown under the box in place of the hint. */
  error?: string;
}) {
  const { repo, viewer } = useCustomers();
  const t = useLabelled();
  const digits = normalisePhone(value, viewer.countryCode);
  const complete = isCompleteMobile(digits, viewer.countryCode);
  // The number last looked up; "checking" while the typed number has not been answered yet.
  const [answered, setAnswered] = useState<string | null>(null);
  const checking = complete && answered !== digits;

  useEffect(() => {
    if (!complete || !digits) return;
    let live = true;
    repo
      .byMobile(digits)
      .then((card) => live && onFound(card))
      .catch(() => live && onFound(null))
      .finally(() => live && setAnswered(digits));
    return () => {
      live = false;
    };
    // onFound is a setter from the parent; the lookup reruns only when the number changes.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [repo, digits, complete]);

  const change = (v: string) => {
    onChange(v);
    // A number that is no longer complete no longer matches any customer.
    if (!isCompleteMobile(normalisePhone(v, viewer.countryCode), viewer.countryCode)) onFound(null);
  };

  return (
    <Field
      label={t("customers.fields.mobile")}
      required={required}
      error={error}
      hint={checking ? t("customers.lookup.checking") : t("customers.lookup.hint")}
    >
      <PhoneInput
        autoFocus={autoFocus}
        value={value}
        defaultCode={viewer.countryCode}
        invalid={Boolean(error)}
        onChange={change}
        aria-label={t("customers.fields.mobile")}
      />
    </Field>
  );
}

export function ExistingCustomerCard({
  card,
  action,
}: {
  card: CustomerCard;
  action?: React.ReactNode;
}) {
  const formats = useFormats();
  const t = useLabelled();
  const def = card.addresses.find((a) => a.is_default) ?? card.addresses[0];
  return (
    <div className="cust-existing" role="status">
      <div className="cust-existing__head">
        <strong>{t("customers.lookup.existing")}</strong>
        {action}
      </div>
      <div className="cust-existing__name">{card.name}</div>
      <div className="cust-muted">{displayPhone(card.mobile)}</div>
      {card.found_through_merged_id ? (
        <div className="cust-muted">{t("customers.lookup.viaMerged")}</div>
      ) : null}
      <FlagChips flags={card.flags} />
      {def ? <div>{`${def.address_text} · ${def.pin_code ?? ""}`}</div> : null}
      <div className="cust-muted">
        {card.last_job_at
          ? t("customers.lookup.lastJob", { date: formats.date(card.last_job_at) })
          : t("customers.lookup.noJobs")}
      </div>
    </div>
  );
}
