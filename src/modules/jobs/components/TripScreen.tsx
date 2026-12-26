"use client";

import Link from "next/link";
import type { ReactNode } from "react";
import { t } from "@/core/i18n";
import { displayPhone, telHref } from "@/core/phone";
import { useFormats } from "@/core/regional/RegionalProvider";
import { Badge, Icon, PageHeader } from "@/core/ui";
import { MoneyLine } from "@/modules/money/components/shared";
import { tripDispatchFrom, type TripOrder, type TripSheet } from "../trip";

/**
 * One trip (Phase 1 sections 7.1 and 7.5, DL-5911): the orders of one visit, who goes, and one
 * total. "Dispatch" sends out every order that is still here.
 */
export function TripScreen({ trip, currency }: { trip: TripSheet; currency: string }) {
  const formats = useFormats();
  const start = tripDispatchFrom(trip);
  const money = (n: number) => formats.money(n, currency);
  const { bill, customer, address } = trip;
  return (
    <div className="app-stack jobs-sheet">
      <PageHeader
        title={t("jobs.trip.heading", { count: trip.orders.length })}
        breadcrumbs={[t("jobs.nav.group"), trip.branch_name]}
        meta={
          trip.closed_at ? (
            <Badge tone="brand" glyph={<Icon name="check" size={12} />}>
              {t("jobs.trip.closed")}
            </Badge>
          ) : undefined
        }
      />
      <div className="jobs-actions">
        {start ? (
          <Link className="jobs-link-button" href={`/jobs/${start}/dispatch`}>
            <Icon name="truck" size={16} />
            <span>{t("jobs.trip.dispatch")}</span>
          </Link>
        ) : null}
      </div>

      <Panel title={t("jobs.trip.customer")}>
        <p>
          {customer?.name ?? ""}
          {customer?.mobile ? (
            <>
              {" · "}
              <a className="jobs-number" href={telHref(customer.mobile)}>
                {displayPhone(customer.mobile)}
              </a>
            </>
          ) : null}
        </p>
        {address ? (
          <p className="jobs-muted">
            {[address.address_text, address.landmark, address.pin_code].filter(Boolean).join(", ")}
          </p>
        ) : null}
      </Panel>

      <Panel title={t("jobs.trip.orders")}>
        <ul className="jobs-trip" data-testid="trip-orders">
          {trip.orders.map((o) => (
            <TripRow key={o.id} order={o} />
          ))}
        </ul>
      </Panel>

      {bill ? (
        <Panel title={t("jobs.trip.total")}>
          <div className="money-totals">
            <MoneyLine label={t("money.panel.invoiceTotal")} value={money(bill.invoice)} />
            <MoneyLine label={t("money.panel.deliveryFee")} value={money(bill.delivery_fee)} />
            <MoneyLine label={t("money.panel.grandTotal")} value={money(bill.grand_total)} strong />
            <MoneyLine label={t("money.panel.paid")} value={money(bill.paid)} />
            <MoneyLine
              label={bill.balance_due < 0 ? t("money.panel.owedBack") : t("money.panel.balanceDue")}
              value={money(Math.abs(bill.balance_due))}
              strong
            />
          </div>
          <div className="jobs-actions">
            <Link
              className="jobs-link-button jobs-link-button--quiet"
              href={`/jobs/${bill.job_id}`}
            >
              {t("jobs.trip.openBill")}
            </Link>
          </div>
        </Panel>
      ) : null}
    </div>
  );
}

function TripRow({ order: o }: { order: TripOrder }) {
  const formats = useFormats();
  const status = o.is_cancelled
    ? { tone: "danger" as const, text: t("jobs.sheet.cancelled") }
    : o.is_completed
      ? { tone: "brand" as const, text: t("jobs.sheet.completed") }
      : o.is_pending_lead
        ? { tone: "warn" as const, text: t("jobs.sheet.pendingLead") }
        : { tone: "info" as const, text: o.stage_name ?? "" };
  const note = o.is_cancel_requested
    ? t("jobs.card.cancelRequested")
    : o.is_deferred
      ? t("jobs.card.deferred", { date: formats.day(o.call_back_on) })
      : o.state === "verify" ||
          o.state === "details" ||
          o.state === "bill" ||
          o.state === "verified"
        ? t(`jobs.trip.state.${o.state}`)
        : null;
  const crew = [...o.people, o.driver].filter(Boolean).join(", ");
  return (
    <li className="jobs-trip__row">
      <div className="jobs-trip__head">
        <Link href={`/jobs/${o.id}`} className="jobs-number">
          {o.job_number}
        </Link>
        <span className="jobs-muted">{o.workspace_name}</span>
        <Badge tone={status.tone} glyph={<Icon name="orders" size={12} />}>
          {status.text}
        </Badge>
        {note ? (
          <Badge tone="warn" glyph={<Icon name="alert" size={12} />}>
            {note}
          </Badge>
        ) : null}
      </div>
      {o.needs_text ? <p>{o.needs_text}</p> : null}
      <p className="jobs-muted">
        {[
          o.requested_on ? formats.day(o.requested_on) : null,
          o.requested_window,
          crew || t("jobs.trip.nobody"),
          o.transport,
          o.dispatched_at
            ? t("jobs.trip.leftAt", { time: formats.dateTime(o.dispatched_at) })
            : null,
        ]
          .filter(Boolean)
          .join(" · ")}
      </p>
    </li>
  );
}

function Panel({ title, children }: { title: string; children: ReactNode }) {
  return (
    <section className="jobs-panel">
      <h2 className="jobs-panel__title">{title}</h2>
      {children}
    </section>
  );
}
