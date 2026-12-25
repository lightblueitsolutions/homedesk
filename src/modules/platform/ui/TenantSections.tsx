import { t } from "@/core/i18n";
import { formatShortDate } from "@/core/dates";
import { formatMoney } from "@/modules/money/model";
import type { ModuleState } from "../model";
import type { PaymentRow, SmsPrice, StatusChange, Subscription, TenantData } from "../server/data";
import "./platform-console.css";
import { isBuiltModule } from "@/core/modules/built";

// Read-only blocks of the tenant detail page (Phase 4 section 3.2). They show; they never change
// anything. Changes come through the Super admin's own doors (plans and overrides in step 6, states
// and payments in step 7, SMS price in step 8), each checked again in the database.

const day = (d: string | null) => (d ? formatShortDate(new Date(`${d}T00:00:00Z`), "UTC") : "-");

export function SubscriptionCard({
  sub,
  timeZone,
}: {
  sub: Subscription | null;
  timeZone: string;
}) {
  return (
    <section className="pc-card" aria-labelledby="sub-h">
      <h2 id="sub-h" className="platform-h2">
        {t("platform.tenant.subscriptionTitle")}
      </h2>
      {!sub ? (
        <p className="pc-muted">{t("platform.tenant.noSubscription")}</p>
      ) : (
        <dl className="pc-dl">
          <dt>{t("platform.tenants.plan")}</dt>
          <dd>{sub.planName ?? "-"}</dd>
          <dt>{t("platform.tenant.cycle")}</dt>
          <dd>{t(`platform.cycle.${sub.billingCycle}`)}</dd>
          <dt>{t("platform.tenant.allowedBranches")}</dt>
          <dd>{sub.allowedBranches}</dd>
          <dt>{t("platform.tenants.paidUntil")}</dt>
          <dd>{sub.paidUntil ? day(sub.paidUntil) : t("platform.tenants.notSet")}</dd>
          <dt>{t("platform.tenants.status")}</dt>
          <dd>
            {t(`platform.status.${sub.status}`)}
            <div className="pc-muted">
              {t("platform.tenant.since", {
                date: formatShortDate(new Date(sub.statusChangedAt), timeZone),
              })}
            </div>
          </dd>
          <dt>{t("platform.tenant.appointments")}</dt>
          <dd>{sub.hasAppointmentsAddon ? t("core.toggle.on") : t("core.toggle.off")}</dd>
          {sub.pendingPlanName ? (
            <>
              <dt>{t("platform.tenant.pendingPlan")}</dt>
              <dd>
                {t("platform.tenant.pendingPlanFrom", {
                  plan: sub.pendingPlanName,
                  date: day(sub.pendingPlanFrom),
                })}
              </dd>
            </>
          ) : null}
        </dl>
      )}
    </section>
  );
}

export function ModulesCard({ modules }: { modules: ModuleState[] }) {
  return (
    <section className="pc-card" aria-labelledby="mod-h">
      <h2 id="mod-h" className="platform-h2">
        {t("platform.tenant.modulesTitle")}
      </h2>
      <ul className="pc-list" aria-labelledby="mod-h">
        {modules
          .filter((m) => isBuiltModule(m.moduleKey))
          .map((m) => (
            <li key={m.moduleKey} className="pc-list__item">
              <span>
                <strong>{t(`platform.modules.${m.moduleKey}`)}</strong>
                <div className="pc-muted">
                  {t("platform.tenant.fromPlan", {
                    state: m.fromPlan ? t("core.toggle.on") : t("core.toggle.off"),
                  })}
                  {m.overrideState !== "from_plan"
                    ? ` · ${t(`platform.tenant.override.${m.overrideState}`)}`
                    : ""}
                  {m.isRequired ? ` · ${t("platform.tenant.required")}` : ""}
                </div>
              </span>
              <span className={m.isOn ? "pc-ok" : "pc-muted"}>
                {m.isOn ? t("core.toggle.on") : t("core.toggle.off")}
              </span>
            </li>
          ))}
      </ul>
    </section>
  );
}

export function PaymentsCard({ payments, currency }: { payments: PaymentRow[]; currency: string }) {
  return (
    <section className="pc-card" aria-labelledby="pay-h">
      <h2 id="pay-h" className="platform-h2">
        {t("platform.tenant.paymentsTitle")}
      </h2>
      <p className="pc-muted">{t("platform.tenant.paymentsHint")}</p>
      {payments.length === 0 ? (
        <p className="pc-muted">{t("platform.tenant.noPayments")}</p>
      ) : (
        <ul className="pc-list" aria-labelledby="pay-h">
          {payments.map((p) => (
            <li key={p.id} className="pc-list__item">
              <span>
                <strong>{formatMoney(p.signedAmount, currency)}</strong>{" "}
                {p.kind === "reversal" ? t("platform.tenant.reversal") : null}
                <div className="pc-muted">
                  {t("platform.tenant.paymentLine", {
                    date: day(p.paidOn),
                    method: p.method,
                    from: day(p.periodFrom),
                    to: day(p.periodTo),
                  })}
                </div>
                {p.reference ? <div className="pc-muted">{p.reference}</div> : null}
                {p.note ? <div className="pc-muted">{p.note}</div> : null}
              </span>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

export function HistoryCard({ history, timeZone }: { history: StatusChange[]; timeZone: string }) {
  return (
    <section className="pc-card" aria-labelledby="hist-h">
      <h2 id="hist-h" className="platform-h2">
        {t("platform.tenant.historyTitle")}
      </h2>
      <ul className="pc-list" aria-labelledby="hist-h">
        {history.map((h, i) => (
          <li key={`${h.at}-${i}`} className="pc-list__item">
            <span>
              <strong>{t(`platform.status.${h.toStatus}`)}</strong>
              <div className="pc-muted">{h.reason}</div>
            </span>
            <span className="pc-muted">
              {formatShortDate(new Date(h.at), timeZone)} · {t(`platform.tenant.by.${h.byKind}`)}
            </span>
          </li>
        ))}
      </ul>
    </section>
  );
}

export function SmsPriceCard({ price, currency }: { price: SmsPrice; currency: string }) {
  const show = (v: number | null) =>
    v === null ? t("platform.plans.notSet") : formatMoney(v, currency);
  return (
    <section className="pc-card" aria-labelledby="smsp-h">
      <h2 id="smsp-h" className="platform-h2">
        {t("platform.tenant.smsPriceTitle")}
      </h2>
      <dl className="pc-dl">
        <dt>{t("platform.tenant.smsPriceTenant")}</dt>
        <dd>
          {price.tenantPrice === null ? t("platform.tenant.usesDefault") : show(price.tenantPrice)}
        </dd>
        <dt>{t("platform.tenant.smsPriceDefault")}</dt>
        <dd>{show(price.defaultPrice)}</dd>
      </dl>
    </section>
  );
}

export function TenantDataCard({ data, timeZone }: { data: TenantData; timeZone: string }) {
  return (
    <section className="pc-card" aria-labelledby="data-h">
      <h2 id="data-h" className="platform-h2">
        {t("platform.tenant.dataTitle")}
      </h2>
      <p className="pc-muted">{t("platform.tenant.dataHint")}</p>
      <dl className="pc-dl">
        <dt>{t("platform.tenant.customers")}</dt>
        <dd>{data.customers}</dd>
        <dt>{t("platform.tenants.branches")}</dt>
        <dd>{data.branches.filter((b) => b.isActive).length}</dd>
      </dl>
      <h3 className="platform-h2">{t("platform.tenants.branches")}</h3>
      <ul className="pc-list">
        {data.branches.map((b) => (
          <li key={b.id} className="pc-list__item">
            <span>
              <strong>{b.name}</strong>
              <div className="pc-muted">{b.tradeName}</div>
            </span>
            <span className="pc-muted">
              {b.isActive ? t("platform.tenant.branchOn") : t("platform.tenant.branchOff")}
            </span>
          </li>
        ))}
      </ul>
      <h3 className="platform-h2">{t("platform.tenant.recentJobs")}</h3>
      {data.recentJobs.length === 0 ? (
        <p className="pc-muted">{t("platform.tenant.noJobs")}</p>
      ) : (
        <ul className="pc-list">
          {data.recentJobs.map((j) => (
            <li key={j.id} className="pc-list__item">
              <span className="platform-code">{j.jobNumber}</span>
              <span className="pc-muted">
                {formatShortDate(new Date(`${j.requestedOn}T00:00:00Z`), "UTC")} ·{" "}
                {j.isClosed ? t("platform.tenant.jobClosed") : t("platform.tenant.jobOpen")}
              </span>
            </li>
          ))}
        </ul>
      )}
      <p className="pc-muted">{t("platform.tenant.timesIn", { zone: timeZone })}</p>
    </section>
  );
}
