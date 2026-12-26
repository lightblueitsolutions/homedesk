"use client";

import Link from "next/link";
import { useCallback, useEffect, useState, type ReactNode } from "react";
import { ActionButton, Badge, Card, SkeletonList } from "@/core/ui";
import { t as plain } from "@/core/i18n";
import { useFormats } from "@/core/regional/RegionalProvider";
import { useCustomers, useLabelled } from "./CustomersProvider";
import { errorText } from "./format";
import { changedFields, paymentKind } from "../lib/history";
import type { CustomerHistory, HistoryChange, HistoryOrder, HistoryRating } from "../types";

const STEP = 25;
/** The database gives no more at once (public.customer_history). */
const MOST = 500;

/**
 * Jobs and history (Phase 1 section 6.1, DL-5913): open and past orders, payments, the ratings the
 * customer gave, and who changed what. The database sends only what this person may see.
 */
export function HistoryTab({ customerId }: { customerId: string }) {
  const { repo } = useCustomers();
  const t = useLabelled();
  const formats = useFormats();
  const [limit, setLimit] = useState(STEP);
  const [data, setData] = useState<CustomerHistory | null | undefined>(undefined);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(
    async (upTo: number) => {
      try {
        const next = await repo.history(customerId, upTo);
        setData(next);
        setLimit(upTo);
        setError(null);
      } catch (e) {
        setError(errorText(e));
        setData((d) => d ?? null);
      }
    },
    [repo, customerId],
  );
  useEffect(() => {
    // eslint-disable-next-line react-hooks/set-state-in-effect -- the first read of this tab
    load(STEP);
  }, [load]);

  if (data === undefined)
    return (
      <Card title={t("customers.history.orders")}>
        <SkeletonList rows={4} />
      </Card>
    );
  if (data === null)
    return (
      <Card title={t("customers.history.orders")}>
        <p className="cust-error" role="alert">
          {error ?? t("customers.history.failed")}
        </p>
        <ActionButton variant="secondary" doneLabel={false} onAction={() => load(limit)}>
          {t("customers.history.again")}
        </ActionButton>
      </Card>
    );

  const { orders, payments, ratings, changes } = data;
  const more = (shown: number, total: number) =>
    shown < total ? (
      <div className="cust-more">
        <span className="cust-muted">
          {t(limit < MOST ? "customers.history.shown" : "customers.history.newestOnly", {
            shown,
            total,
          })}
        </span>
        {limit < MOST ? (
          <ActionButton
            variant="secondary"
            size="sm"
            doneLabel={false}
            onAction={() => load(Math.min(limit * 4, MOST))}
          >
            {t("customers.history.more")}
          </ActionButton>
        ) : null}
      </div>
    ) : null;

  return (
    <>
      {error ? (
        <p className="cust-error" role="alert">
          {error}
        </p>
      ) : null}
      <Card title={t("customers.history.orders")}>
        {orders.total === 0 ? (
          <p className="cust-muted">{t("customers.history.ordersNone")}</p>
        ) : (
          <>
            <p className="cust-muted">
              {t("customers.history.openCount", { count: orders.open, total: orders.total })}
            </p>
            <ul className="cust-list" data-testid="customer-orders">
              {orders.rows.map((o) => (
                <OrderRow key={o.id} order={o} />
              ))}
            </ul>
            {more(orders.rows.length, orders.total)}
          </>
        )}
      </Card>

      <Card title={t("customers.history.payments")}>
        {payments.count === 0 ? (
          <p className="cust-muted">{t("customers.history.paymentsNone")}</p>
        ) : (
          <>
            <dl className="cust-dl">
              <dt>{t("customers.history.paidTotal")}</dt>
              <dd>
                <strong>{formats.money(payments.total)}</strong>
              </dd>
            </dl>
            <p className="cust-muted">{t("customers.history.paidTotalHint")}</p>
            <ul className="cust-list" data-testid="customer-payments">
              {payments.rows.map((p) => (
                <Row
                  key={p.id}
                  title={
                    <>
                      <strong>{formats.money(p.amount)}</strong>
                      <span>{t(`customers.history.kind.${paymentKind(p)}`)}</span>
                      <OrderLink id={p.job_id} number={p.job_number} />
                    </>
                  }
                  note={[
                    formats.dateTime(p.at),
                    p.is_pay_later ? null : p.mode,
                    p.by ? t("customers.history.takenBy", { name: p.by }) : null,
                  ]}
                />
              ))}
            </ul>
            {more(payments.rows.length, payments.count)}
          </>
        )}
      </Card>

      {ratings ? (
        <Card title={t("customers.history.ratings")}>
          {ratings.count === 0 ? (
            <p className="cust-muted">{t("customers.history.ratingsNone")}</p>
          ) : (
            <>
              <ul className="cust-list" data-testid="customer-ratings">
                {ratings.rows.map((r) => (
                  <RatingRow key={r.id} rating={r} />
                ))}
              </ul>
              {more(ratings.rows.length, ratings.count)}
            </>
          )}
        </Card>
      ) : null}

      <Card title={t("customers.history.record")}>
        <p className="cust-muted">
          {data.created_by
            ? t("customers.history.createdBy", {
                time: formats.dateTime(data.created_at),
                name: data.created_by,
              })
            : t("customers.history.createdOn", { time: formats.dateTime(data.created_at) })}
        </p>
        <ul className="cust-list" data-testid="customer-changes">
          {changes.rows.map((c) => (
            <Row
              key={c.id}
              title={<ChangeText change={c} />}
              note={[
                formats.dateTime(c.at),
                c.by ?? t(c.is_system ? "customers.history.system" : "customers.history.someone"),
              ]}
            />
          ))}
        </ul>
        {more(changes.rows.length, changes.count)}
      </Card>
    </>
  );
}

function Row({
  title,
  note,
  children,
}: {
  title: ReactNode;
  note: (string | null)[];
  children?: ReactNode;
}) {
  return (
    <li className="cust-list__item">
      <div className="cust-list__main">
        <span className="cust-list__title">{title}</span>
        {children}
        <span className="cust-muted">{note.filter(Boolean).join(" · ")}</span>
      </div>
    </li>
  );
}

function OrderLink({ id, number }: { id: string | null; number: string | null }) {
  return id && number ? (
    <Link className="cust-number" href={`/jobs/${id}`}>
      {number}
    </Link>
  ) : null;
}

function OrderRow({ order: o }: { order: HistoryOrder }) {
  const t = useLabelled();
  const formats = useFormats();
  const status = o.is_cancelled
    ? { tone: "danger" as const, text: plain("jobs.sheet.cancelled") }
    : o.is_completed
      ? { tone: "brand" as const, text: plain("jobs.sheet.completed") }
      : o.is_pending_lead
        ? { tone: "warn" as const, text: plain("jobs.sheet.pendingLead") }
        : { tone: "info" as const, text: o.stage_name ?? "" };
  return (
    <Row
      title={
        <>
          <OrderLink id={o.id} number={o.job_number} />
          <span className="cust-muted">{o.workspace_name}</span>
          <Badge tone={status.tone} dot={false}>
            {status.text}
          </Badge>
        </>
      }
      note={[
        o.requested_on
          ? t("customers.history.asked", { day: formats.day(o.requested_on) })
          : t("customers.history.entered", { day: formats.date(o.created_at) }),
        o.branch_name,
      ]}
    >
      {o.needs_text ? <span className="cust-history__need">{o.needs_text}</span> : null}
    </Row>
  );
}

function RatingRow({ rating: r }: { rating: HistoryRating }) {
  const formats = useFormats();
  const stars = [
    [plain("messaging.panel.ratingProduct"), r.product_stars],
    [plain("messaging.panel.ratingDriver"), r.driver_stars],
    [plain("messaging.panel.ratingService"), r.service_stars],
  ] as const;
  return (
    <Row
      title={
        <>
          <OrderLink id={r.job_id} number={r.job_number} />
          {stars.map(([label, n]) =>
            n === null ? null : (
              <span key={label}>
                {label} {plain("messaging.panel.stars", { n })}
              </span>
            ),
          )}
          {r.lowest_stars <= 2 ? (
            <Badge tone="danger" dot={false}>
              {plain("messaging.ratings.low")}
            </Badge>
          ) : null}
        </>
      }
      note={[formats.dateTime(r.at)]}
    >
      <span className="cust-history__need">
        {r.comment ?? plain("messaging.ratings.noComment")}
      </span>
    </Row>
  );
}

function ChangeText({ change: c }: { change: HistoryChange }) {
  const t = useLabelled();
  const fields = changedFields(c)
    .map((f) => t(`customers.history.field.${f}`))
    .join(", ");
  return (
    <span>{t(`customers.history.line.${c.part}.${c.what}`, { fields, name: c.name ?? "" })}</span>
  );
}
