"use client";

import Link from "next/link";
import { useState } from "react";
import { t } from "@/core/i18n";
import { ActionButton, Input } from "@/core/ui";
import { readOrSay } from "@/core/ui/no-connection";
import { EmptyState } from "@/modules/campaign-reports/components/ReportParts";
import { Field } from "@/modules/customers/components/Field";
import { reportHref, toCell, type Words } from "../model";
import { findPeople } from "../server/actions";
import "./reports.css";

type Found = Awaited<ReturnType<typeof findPeople>>;

/** Finds the person a report is about, by name or phone number. */
export function CustomerPicker({ words }: { words: Words }) {
  const [q, setQ] = useState("");
  const [found, setFound] = useState<Found | null>(null);
  const [busy, setBusy] = useState(false);
  const find = async () => {
    setBusy(true);
    setFound(await readOrSay(findPeople(q)));
    setBusy(false);
  };
  return (
    <section className="cr-panel">
      <form
        className="cr-filters__form"
        onSubmit={(e) => {
          e.preventDefault();
          if (q.trim().length >= 3 && !busy) void find();
        }}
      >
        <Field label={t("reports.customer.choose", { ...words })} hint={t("reports.customer.hint")}>
          <Input type="search" value={q} maxLength={40} onChange={(e) => setQ(e.target.value)} />
        </Field>
        <div className="cr-filters__go">
          <ActionButton
            type="submit"
            variant="primary"
            busy={busy}
            busyLabel={t("core.feel.loading")}
            doneLabel={false}
            disabled={q.trim().length < 3}
          >
            {t("reports.customer.find")}
          </ActionButton>
        </div>
      </form>
      {found?.length === 0 ? <EmptyState>{t("reports.customer.none")}</EmptyState> : null}
      {found && found.length > 0 ? (
        <ul className="rp-list">
          {found.map((p) => (
            <li key={p.id}>
              <Link className="rp-item" href={reportHref("customer_360", { customer_id: p.id })}>
                <strong>{p.name ?? words.Customer}</strong>
                <span>{toCell(p.phone, { key: "phone", type: "phone" }, words) ?? ""}</span>
              </Link>
            </li>
          ))}
        </ul>
      ) : null}
    </section>
  );
}
