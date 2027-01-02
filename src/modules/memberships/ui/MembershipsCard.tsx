"use client";

import { useOnce } from "@/core/idempotency/use-once";
import { useRouter } from "next/navigation";
import { useState } from "react";
import { Badge, Button, Input, Select } from "@/core/ui";
import { t } from "@/core/i18n";
import { Field } from "@/modules/customers/components/Field";
import {
  isDay,
  linesTotal,
  type CustomerMemberships,
  type MembershipErrorKey,
  type MembershipResult,
  type SoldMembership,
} from "../model";
import { MembershipErrors } from "./Feedback";
import "./memberships.css";
import { useFormats } from "@/core/regional/RegionalProvider";

type Action<T> = (input: unknown) => Promise<MembershipResult<T>>;
export interface MembershipActions {
  sell: Action<{ id: string; ends_on: string }> | null;
  extend: Action<{ ends_on: string }> | null;
  cancelSale: Action<{ given_back: number }> | null;
  share: Action<{ url: string; whatsApp: string | null }> | null;
}

/** "Sell membership": the package, the branch, and up to four payment lines that add up to the price. */
function SellForm({
  customerId,
  data,
  currency,
  sell,
}: {
  customerId: string;
  data: CustomerMemberships;
  currency: string;
  sell: NonNullable<MembershipActions["sell"]>;
}) {
  const formats = useFormats();
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [pkgId, setPkgId] = useState("");
  const [branchId, setBranchId] = useState(
    data.branches.length === 1 ? (data.branches[0]?.id ?? "") : "",
  );
  const [lines, setLines] = useState([{ modeId: data.modes[0]?.id ?? "", amount: "" }]);
  const once = useOnce();
  const [errors, setErrors] = useState<MembershipErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const pkg = data.packages.find((p) => p.id === pkgId) ?? null;
  if (!open)
    return (
      <div className="mbr-actions">
        <Button variant="secondary" size="sm" onClick={() => setOpen(true)}>
          {t("memberships.sell.open")}
        </Button>
      </div>
    );
  const choose = (id: string) => {
    setPkgId(id);
    const p = data.packages.find((x) => x.id === id);
    // One line for the whole price to start with; the person splits it if paid in two modes.
    if (p) setLines([{ modeId: lines[0]?.modeId ?? "", amount: String(p.price) }]);
  };
  const submit = async () => {
    const local: MembershipErrorKey[] = [];
    if (!pkg) local.push("not_found");
    if (!branchId) local.push("branch_invalid");
    if (pkg && linesTotal(lines) !== Number(pkg.price)) local.push("membership_lines_total");
    if (local.length) return setErrors(local);
    setBusy(true);
    const r = await once(sell, {
      customerId,
      packageId: pkgId,
      branchId,
      // A free package has no payment lines.
      lines: Number(pkg?.price) === 0 ? [] : lines,
      price: Number(pkg?.price),
    });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    setOpen(false);
    router.refresh();
  };
  return (
    <form
      className="mbr-form"
      aria-label={t("memberships.sell.title")}
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <h3 className="mbr-title">{t("memberships.sell.title")}</h3>
      <Field label={t("memberships.sell.package")}>
        <Select
          value={pkgId}
          onChange={(e) => choose(e.target.value)}
          options={[
            { value: "", label: t("memberships.sell.choose") },
            ...data.packages.map((p) => ({
              value: p.id,
              label: `${p.name} · ${formats.money(p.price, currency)}`,
            })),
          ]}
        />
      </Field>
      {pkg ? (
        <p className="mbr-muted">
          {[
            pkg.visits !== null ? t("memberships.common.visits", { n: String(pkg.visits) }) : null,
            pkg.prepaid_amount !== null
              ? t("memberships.common.balanceOf", {
                  amount: formats.money(pkg.prepaid_amount, currency),
                })
              : null,
            t("memberships.common.forDays", { days: String(pkg.valid_days) }),
          ]
            .filter(Boolean)
            .join(" · ")}
        </p>
      ) : null}
      {data.branches.length > 1 ? (
        <Field label={t("memberships.sell.branch")}>
          <Select
            value={branchId}
            onChange={(e) => setBranchId(e.target.value)}
            options={[
              { value: "", label: t("memberships.sell.choose") },
              ...data.branches.map((b) => ({ value: b.id, label: b.name })),
            ]}
          />
        </Field>
      ) : null}
      {pkg && Number(pkg.price) > 0
        ? lines.map((l, i) => (
            <div key={i} className="mbr-form mbr-form--row">
              <Field label={t("memberships.sell.mode")}>
                <Select
                  value={l.modeId}
                  onChange={(e) =>
                    setLines((ls) =>
                      ls.map((x, j) => (j === i ? { ...x, modeId: e.target.value } : x)),
                    )
                  }
                  options={data.modes.map((m) => ({ value: m.id, label: m.name }))}
                />
              </Field>
              <Field label={t("memberships.sell.amount")}>
                <Input
                  inputMode="decimal"
                  value={l.amount}
                  onChange={(e) =>
                    setLines((ls) =>
                      ls.map((x, j) => (j === i ? { ...x, amount: e.target.value } : x)),
                    )
                  }
                />
              </Field>
            </div>
          ))
        : null}
      {pkg && Number(pkg.price) > 0 ? (
        <div className="mbr-actions">
          {lines.length < 4 ? (
            <Button
              variant="ghost"
              size="sm"
              onClick={() =>
                setLines((ls) => [...ls, { modeId: data.modes[0]?.id ?? "", amount: "" }])
              }
            >
              {t("memberships.sell.addLine")}
            </Button>
          ) : null}
          {lines.length > 1 ? (
            <Button variant="ghost" size="sm" onClick={() => setLines((ls) => ls.slice(0, -1))}>
              {t("memberships.sell.removeLine")}
            </Button>
          ) : null}
          <span className="mbr-muted">
            {t("memberships.sell.total", {
              total: formats.money(linesTotal(lines), currency),
              price: formats.money(pkg.price, currency),
            })}
          </span>
        </div>
      ) : null}
      <div className="mbr-actions">
        <Button type="submit" variant="primary" disabled={busy || !pkg}>
          {t("memberships.sell.save")}
        </Button>
        <Button variant="ghost" onClick={() => setOpen(false)}>
          {t("memberships.common.cancel")}
        </Button>
      </div>
      <MembershipErrors errors={errors} />
    </form>
  );
}

/** "Extend" (the Owner): a later end date and the reason. */
function ExtendForm({
  m,
  extend,
}: {
  m: SoldMembership;
  extend: NonNullable<MembershipActions["extend"]>;
}) {
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [to, setTo] = useState("");
  const [reason, setReason] = useState("");
  const once = useOnce();
  const [errors, setErrors] = useState<MembershipErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  if (!open)
    return (
      <Button variant="ghost" size="sm" onClick={() => setOpen(true)}>
        {t("memberships.extend.open")}
      </Button>
    );
  const submit = async () => {
    const local: MembershipErrorKey[] = [];
    if (!isDay(to) || to <= m.ends_on) local.push("extend_date_invalid");
    if (!reason.trim()) local.push("reason_required");
    if (local.length) return setErrors(local);
    setBusy(true);
    const r = await once(extend, { membershipId: m.id, newEndsOn: to, reason });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    setOpen(false);
    router.refresh();
  };
  return (
    <form
      className="mbr-form"
      aria-label={t("memberships.extend.title")}
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <div className="mbr-form mbr-form--row">
        <Field label={t("memberships.extend.to")}>
          <Input type="date" min={m.ends_on} value={to} onChange={(e) => setTo(e.target.value)} />
        </Field>
        <Field label={t("memberships.common.reason")}>
          <Input maxLength={300} value={reason} onChange={(e) => setReason(e.target.value)} />
        </Field>
      </div>
      <div className="mbr-actions">
        <Button type="submit" variant="primary" size="sm" disabled={busy}>
          {t("memberships.extend.save")}
        </Button>
        <Button variant="ghost" size="sm" onClick={() => setOpen(false)}>
          {t("memberships.common.cancel")}
        </Button>
      </div>
      <MembershipErrors errors={errors} />
    </form>
  );
}

/** "Cancel this sale" (the Owner): what was paid is recorded as given back, and the package stops. */
function CancelSaleForm({
  m,
  currency,
  cancelSale,
}: {
  m: SoldMembership;
  currency: string;
  cancelSale: NonNullable<MembershipActions["cancelSale"]>;
}) {
  const formats = useFormats();
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [reason, setReason] = useState("");
  const once = useOnce();
  const [errors, setErrors] = useState<MembershipErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  if (!open)
    return (
      <Button variant="ghost" size="sm" onClick={() => setOpen(true)}>
        {t("memberships.cancelSale.open")}
      </Button>
    );
  const submit = async () => {
    if (!reason.trim()) return setErrors(["reason_required"]);
    setBusy(true);
    const r = await once(cancelSale, { membershipId: m.id, reason });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    setOpen(false);
    router.refresh();
  };
  return (
    <form
      className="mbr-form"
      aria-label={t("memberships.cancelSale.title")}
      onSubmit={(e) => {
        e.preventDefault();
        void submit();
      }}
    >
      <p className="mbr-muted">
        {Number(m.price) > 0
          ? t("memberships.cancelSale.explain", { amount: formats.money(m.price, currency) })
          : t("memberships.cancelSale.explainFree")}
      </p>
      {m.paid?.length ? (
        <p>
          {t("memberships.cancelSale.paid", {
            lines: m.paid.map((l) => `${l.mode} ${formats.money(l.amount, currency)}`).join(", "),
            place: m.branch ?? "",
          })}
        </p>
      ) : null}
      <Field label={t("memberships.common.reason")}>
        <Input maxLength={300} value={reason} onChange={(e) => setReason(e.target.value)} />
      </Field>
      <div className="mbr-actions">
        <Button type="submit" variant="danger" size="sm" disabled={busy}>
          {t("memberships.cancelSale.save")}
        </Button>
        <Button variant="ghost" size="sm" onClick={() => setOpen(false)}>
          {t("memberships.cancelSale.keep")}
        </Button>
      </div>
      <MembershipErrors errors={errors} />
    </form>
  );
}

/** "Share wallet": a 7-day link to a read-only page the customer opens; sent by the person. */
function ShareWallet({
  customerId,
  share,
}: {
  customerId: string;
  share: NonNullable<MembershipActions["share"]>;
}) {
  const [link, setLink] = useState<{ url: string; whatsApp: string | null } | null>(null);
  const [errors, setErrors] = useState<MembershipErrorKey[]>([]);
  const [busy, setBusy] = useState(false);
  const once = useOnce();
  const make = async () => {
    setBusy(true);
    const r = await once(share, { customerId });
    setBusy(false);
    if (!r.ok) return setErrors(r.errors);
    setErrors([]);
    setLink(r.data);
  };
  return (
    <div className="mbr-form">
      {link ? (
        <>
          <p className="mbr-muted">{t("memberships.share.ready")}</p>
          <p className="mbr-link">{link.url}</p>
          <div className="mbr-actions">
            {link.whatsApp ? (
              <a
                className="hd-focusable"
                href={`${link.whatsApp}?text=${encodeURIComponent(
                  t("memberships.share.message", { url: link.url }),
                )}`}
                target="_blank"
                rel="noreferrer"
              >
                {t("memberships.share.whatsApp")}
              </a>
            ) : null}
            <Button
              variant="ghost"
              size="sm"
              onClick={() => void navigator.clipboard?.writeText(link.url)}
            >
              {t("memberships.share.copy")}
            </Button>
          </div>
        </>
      ) : (
        <div className="mbr-actions">
          <Button variant="secondary" size="sm" disabled={busy} onClick={() => void make()}>
            {t("memberships.share.open")}
          </Button>
          <span className="mbr-muted">{t("memberships.share.hint")}</span>
        </div>
      )}
      <MembershipErrors errors={errors} />
    </div>
  );
}

/**
 * Customer 360, Memberships and prepaid balance (section 6.2): the balance, each package sold with
 * its visits and balance left and end date, and what this person may do.
 */
export function MembershipsCard({
  customerId,
  data,
  currency,
  actions,
}: {
  customerId: string;
  data: CustomerMemberships;
  currency: string;
  actions: MembershipActions;
}) {
  const formats = useFormats();
  return (
    <section className="mbr-panel" aria-labelledby="mbr-card-title">
      <h2 id="mbr-card-title" className="mbr-title">
        {t("memberships.card.title")}
      </h2>
      <dl className="mbr-facts">
        <div>
          <dt>{t("memberships.card.prepaid")}</dt>
          <dd>{formats.money(data.prepaid_balance, currency)}</dd>
        </div>
      </dl>
      {data.memberships.length === 0 ? (
        <p className="mbr-muted">{t("memberships.card.none")}</p>
      ) : (
        <ul className="mbr-list" aria-label={t("memberships.card.list")}>
          {data.memberships.map((m) => (
            <li key={m.id} className="mbr-item">
              <div className="mbr-row">
                <strong>{m.name}</strong>
                <Badge tone={m.is_live ? "brand" : "neutral"}>
                  {m.is_live
                    ? t("memberships.card.live")
                    : m.cancelled_at
                      ? t("memberships.card.cancelled")
                      : t("memberships.card.ended")}
                </Badge>
              </div>
              <dl className="mbr-facts">
                {m.visits !== null ? (
                  <div>
                    <dt>{t("memberships.card.visitsLeft")}</dt>
                    <dd>
                      {t("memberships.card.ofVisits", {
                        left: String(m.visits_left ?? 0),
                        all: String(m.visits),
                      })}
                    </dd>
                  </div>
                ) : null}
                {m.prepaid_amount !== null ? (
                  <div>
                    <dt>{t("memberships.card.balanceLeft")}</dt>
                    <dd>{formats.money(m.prepaid_left ?? 0, currency)}</dd>
                  </div>
                ) : null}
                <div>
                  <dt>{t("memberships.card.ends")}</dt>
                  <dd>{formats.day(m.ends_on)}</dd>
                </div>
              </dl>
              {m.workspaces.length ? (
                <p className="mbr-muted">
                  {t("memberships.card.covers", { list: m.workspaces.join(", ") })}
                </p>
              ) : null}
              {m.cancelled_at ? (
                <p className="mbr-muted">
                  {t("memberships.card.cancelledOn", {
                    date: formats.dateTime(m.cancelled_at),
                    reason: m.cancel_reason ?? "",
                  })}
                </p>
              ) : null}
              {actions.extend && m.is_live ? <ExtendForm m={m} extend={actions.extend} /> : null}
              {actions.cancelSale && m.is_live && m.is_unused ? (
                <CancelSaleForm m={m} currency={currency} cancelSale={actions.cancelSale} />
              ) : null}
            </li>
          ))}
        </ul>
      )}
      {actions.sell && data.may_sell && data.packages.length ? (
        <SellForm customerId={customerId} data={data} currency={currency} sell={actions.sell} />
      ) : null}
      {actions.share && data.may_share ? (
        <ShareWallet customerId={customerId} share={actions.share} />
      ) : null}
    </section>
  );
}
